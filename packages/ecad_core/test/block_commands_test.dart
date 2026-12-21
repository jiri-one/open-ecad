// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:test/test.dart';

import 'block_command_fixture.dart';

void main() {
  test(
    'every command rejects forged consent and rolls back an unapproved override',
    () {
      final project = placedCommandBlocks();
      final samples = blockCommandSamples(project);
      final codec = File('lib/src/commands.dart').readAsStringSync();
      final types = RegExp(
        r"case '([^']+)':",
      ).allMatches(codec).map((m) => m[1]!);
      expect(samples.map((c) => c.toJson()['type']), unorderedEquals(types));
      final b = project.pages.last.blocks.last;
      final member = project.componentById(b.ids['coil']!)!;
      final edit = UpdateComponent(member.copyWith(description: r'Local ${V}'));
      final gated = <String>{};
      for (final sample in samples) {
        final json = jsonDecode(jsonEncode(sample)) as Map<String, dynamic>;
        final type = json['type'] as String;
        final command = EcadCommand.fromJson(json);
        final engine = ProjectEngine(project, prepareIndex: false);
        try {
          engine.execute([
            if (command is BlockOperation)
              ...expandBlock(project, command)
            else
              command,
            edit,
          ], expectedRevision: project.revision);
          fail('$type authorized a local override');
        } on EcadException catch (error) {
          if (error.code == 'block_editor_required') gated.add(type);
        }
        expect(engine.project, same(project), reason: type);
        expect(engine.canUndo, isFalse);
        for (final approval in _forgeries) {
          expect(
            () => EcadCommand.fromJson({...json, ...approval}),
            _schemaError,
            reason: type,
          );
        }
      }
      expect(
        gated,
        containsAll([
          'defineBlock',
          'updateComponent',
          'updateSheet',
          'insertBlock',
          'updateBlock',
          'saveBlock',
          'detachBlock',
          'renameProject',
        ]),
      );
    },
  );

  test(
    'live MCP cannot propose a revision switch that drops bindings',
    () async {
      final project = placedCommandBlocks();
      final d = project.blockDefinitions.single;
      final pinned = project.copyWith(
        blockDefinitions: [d, d.revise(templates: {})],
      );
      final engine = ProjectEngine(pinned);
      final session = McpSession(
        current: () => engine.project,
        busy: () => false,
        changed: () {},
      );
      addTearDown(session.close);
      final status = await session.call('editor_status', {});
      final sheet = pinned.pages.last;
      final edit = {
        'baseRevision': pinned.revision,
        'sheetId': sheet.id,
        'selectedDeviceIds': <String>[],
        'actions': [
          {'op': 'update_block', 'instanceId': sheet.blocks.first.id},
        ],
      };
      final preview = await session.call('preview_actions', edit);
      expect(preview['code'], 'block_editor_required');
      final proposal = await session.call('propose_actions', {
        ...edit,
        'documentId': status['documentId'],
        'sessionId': status['sessionId'],
        'requestId': 'refresh',
        'issuedAt': status['now'],
      });
      expect(proposal['code'], 'block_editor_required');
      expect(session.pending, isNull);
      expect(engine.project, same(pinned));
      expect(engine.canUndo, isFalse);
    },
  );

  test('every assistant and MCP action rejects serialized approvals', () {
    for (final entry in AssistantActions.schemas.entries) {
      final action = {
        'op': entry.key,
        for (final key in entry.value['required'] as List<String>)
          if (key != 'op')
            key: switch (key) {
              'kind' => 'coil',
              'template' => <String, Object>{},
              'priority' => 'multiLine',
              'x' || 'y' => 100,
              'xMm' || 'yMm' || 'lengthMm' || 'reserveMm' || 'loopMm' => 100,
              'axis' => 'horizontal',
              'hinge' => 'none',
              'wires' => [
                {'wireId': 'link'},
              ],
              'cores' => [
                {'position': 1, 'name': 'BN'},
              ],
              _ => 'K1',
            },
      };
      AssistantActions.decode(action);
      for (final approval in _forgeries) {
        expect(
          () => AssistantActions.decode({...action, ...approval}),
          _schemaError,
          reason: entry.key,
        );
      }
    }
  });
}

final _schemaError = throwsA(
  isA<EcadException>().having((e) => e.code, 'code', 'invalid_schema'),
);
final _forgeries = [
  for (final key in [
    'literalText',
    'decisions',
    'confirmBlockText',
    'approval',
    'preserveText',
  ])
    {
      key: {'instanceId': 'one', 'memberId': 'c1', 'revision': 1},
    },
];
