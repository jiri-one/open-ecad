// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/assistant_service.dart';

void main() {
  final project = DemoProject.create();
  final assistant = AssistantService();
  AssistantProposal propose(Map<String, Object?> action) =>
      assistant.fromActions(
        [action],
        project: project,
        sheetId: project.pages.first.id,
        selectedDeviceIds: {'dev_coil'},
      );

  Map<String, Object?> field(String op, String key) {
    final properties =
        AssistantActions.schemas[op]!['properties'] as Map<String, Object?>;
    return properties[key]! as Map<String, Object?>;
  }

  test('folds symbol names without inventing an ASCII designation', () {
    String designation(String suffix) {
      final result = assistant.propose(
        'Vlož ci\u0301vku rele\u0301 $suffix',
        project: project,
        sheetId: project.pages.first.id,
      );
      expect(result.canApply, isTrue, reason: result.message);
      return result.preview(project).components.last.designation!;
    }

    expect(designation('l97'), '-L97');
    expect(designation('Ł97'), isNot('-L97'));
  });

  test('blank names and ratings fail both the schema and the assistant', () {
    for (final (op, key) in [
      ('rename_selected', 'designation'),
      ('motor_branch', 'rating'),
    ]) {
      final spec = field(op, key);
      final pattern = RegExp(spec['pattern']! as String);
      final forbidden = RegExp(
        (spec['not']! as Map<String, Object?>)['pattern']! as String,
      );
      for (final text in [
        '   ',
        '\u00a0\u0085\ufeff',
        'X\n',
        '\tX',
        'X\u0000',
      ]) {
        expect(pattern.hasMatch(text) && !forbidden.hasMatch(text), isFalse);
        expect(propose({'op': op, key: text}).supported, isFalse);
      }
      expect(pattern.hasMatch(''), key == 'rating');
      expect(pattern.hasMatch(' K1 '), isTrue);
    }
    expect(
      propose({'op': 'rename_selected', 'designation': ' K2 '}).supported,
      isTrue,
    );
  });

  test('duplicate count defaults only when absent and accepts 1.0', () {
    const op = 'duplicate_selected';
    final count = field(op, 'count');
    expect(count['type'], 'integer');
    expect(count['default'], 1);
    expect(AssistantActions.schemas[op]!['required'], ['op']);
    for (final action in [
      {'op': op},
      {'op': op, 'count': 1},
      {'op': op, 'count': 1.0},
    ]) {
      final proposal = propose(action);
      expect(proposal.supported, isTrue, reason: proposal.message);
      expect(proposal.commands.whereType<AddDevice>(), hasLength(1));
    }
    for (final value in [null, 0, 1.5, 21, '1', true, double.infinity]) {
      expect(
        propose({'op': op, 'count': value}).supported,
        isFalse,
        reason: '$value',
      );
    }
  });

  test('invalid coordinates keep a specific localized diagnostic', () {
    final original = Languages.current;
    addTearDown(() => Languages.current = original);
    for (final language in ['cs', 'en']) {
      Languages.current = language;
      final proposal = propose({
        'op': 'insert_device',
        'kind': 'fuse',
        'x': 0,
        'y': 10001,
      });
      expect(proposal.code, 'invalid_action_value');
      expect(
        proposal.message,
        language == 'cs'
            ? 'Souřadnice musí být konečná čísla v rozsahu od −10 000 do 10 000.'
            : 'Coordinates must be finite numbers between −10,000 and 10,000.',
      );
    }
  });

  test('coordinates come in pairs on symbols and every waypoint', () {
    const insert = {'op': 'insert_device', 'kind': 'fuse'};
    const connect = {'op': 'connect', 'from': 'K1:A1', 'to': 'K1:A2'};
    expect(AssistantActions.schemas['insert_device']!['dependentRequired'], {
      'x': ['y'],
      'y': ['x'],
    });
    for (final point in [
      {'x': 20},
      {'y': 30},
      {'x': 10, 'y': 10001},
      {'x': 10, 'y': 10, 'z': 20},
    ]) {
      expect(
        () => AssistantActions.decode({...insert, ...point}),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => AssistantActions.decode({
          ...connect,
          'via': [point],
        }),
        throwsA(isA<EcadException>()),
      );
    }
    const point = {'x': -10000, 'y': 10000.0};
    final command = AssistantActions.decode({
      ...connect,
      'via': [point],
    });
    expect(command['via'], [const Vec2(-10000, 10000)]);
    expect(AssistantActions.decode({...insert, ...point})['x'], isA<double>());
  });

  test('operation and kind must match their exact schema values', () {
    expect(propose({'op': ' validate '}).supported, isFalse);
    expect(
      propose({'op': 'insert_device', 'kind': ' fuse '}).supported,
      isFalse,
    );
  });
}
