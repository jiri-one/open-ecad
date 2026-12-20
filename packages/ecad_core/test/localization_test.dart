// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cli_support.dart';
import 'support.dart' show terminalProject;

void main() {
  final cli = CompiledCli();
  setUpAll(cli.compile);
  tearDownAll(cli.dispose);
  test('each device and category has its own entry in every catalogue', () {
    for (final language in Languages.supported) {
      final names =
          jsonDecode(
                File('lib/src/l10n/symbols_$language.arb').readAsStringSync(),
              )
              as Map;
      expect(names.keys.toSet(), {
        '@@locale',
        for (final kind in DeviceKind.values) kind.name,
        for (final category in SymbolCategory.values)
          'category_${category.name}',
      });
      for (final kind in DeviceKind.values) {
        final symbol = definitionFor(kind);
        expect(symbol.labelFor(language), names[kind.name]);
        expect(symbol.labelFor(language).trim(), isNotEmpty);
        expect(
          symbol.category.labelFor(language),
          names['category_${symbol.category.name}'],
        );
        expect(symbol.category.labelFor(language).trim(), isNotEmpty);
      }
    }
  });

  test(
    'schema errors translate context names and retain the same identifier',
    () {
      for (final (field, invalid, key, label) in [
        ('defaultFrame', 'invalid', 'schemaFrameChoice', 'volba rámečku'),
        (
          'frameTemplates',
          ['invalid'],
          'schemaFrameTemplate',
          'šablona rámečku',
        ),
      ]) {
        final json = DemoProject.create().toJson()..[field] = invalid;
        expect(
          () => EcadProject.fromJson(json),
          throwsA(
            isA<EcadException>()
                .having(
                  (e) => e.parameters['context'],
                  'context',
                  containsPair('key', key),
                )
                .having((e) => e.text.render('cs'), 'cs', contains(label))
                .having((e) => e.text.render('en'), 'en', contains('frame')),
          ),
        );
      }
    },
  );

  test(
    'project object errors use translated labels instead of class names',
    () {
      for (final (collection, field, key, cs, en) in [
        ('articles', null, 'schemaArticle', 'artikl', 'article'),
        (
          'components',
          'procurement',
          'schemaProcurement',
          'způsob pořízení',
          'procurement',
        ),
        ('pages', 'paperSizeMm', 'schemaSizeMm', 'velikost v mm', 'size in mm'),
      ]) {
        for (final invalid in <Object>[
          'malformed',
          {'unexpected': 0},
        ]) {
          final json = jsonDecode(jsonEncode(DemoProject.create()));
          final items = json[collection] as List;
          if (field == null) {
            items[0] = invalid;
          } else {
            items[0][field] = invalid;
          }
          expect(
            () => EcadProject.fromJson(json),
            throwsA(
              isA<EcadException>()
                  .having((e) => e.code, 'code', 'invalid_schema')
                  .having(
                    (e) => e.parameters['context'],
                    'context',
                    containsPair('key', key),
                  )
                  .having((e) => e.text.render('cs'), 'cs', contains('„$cs“'))
                  .having((e) => e.text.render('en'), 'en', contains('“$en”')),
            ),
          );
        }
      }
    },
  );

  test(
    'RCBO names distinguish overcurrent protection and state the pole count',
    () {
      for (final (kind, poles, neutral) in [
        (DeviceKind.rcbo1n, 1, true),
        (DeviceKind.rcbo2, 2, false),
        (DeviceKind.rcbo3n, 3, true),
        (DeviceKind.rcbo4, 4, false),
      ]) {
        final symbol = definitionFor(kind);
        expect(symbol.poles, poles + (neutral ? 1 : 0));
        expect(
          symbol.labelFor('en'),
          'RCBO, $poles-pole${neutral ? ' + N' : ''} (with integral overcurrent protection)',
        );
        expect(
          symbol.labelFor('cs'),
          'Proudový chránič s nadproudovou ochranou (RCBO) ${poles}P${neutral ? '+N' : ''}',
        );
      }
    },
  );

  test('potential and overload relay use standard unit and pole notation', () {
    for (final language in ['cs', 'en']) {
      expect(
        definitionFor(DeviceKind.pot0v).labelFor(language),
        endsWith('0 V'),
      );
    }
    expect(
      definitionFor(DeviceKind.ol3).labelFor('cs'),
      'Třípólové tepelné nadproudové relé',
    );
  });

  test('routing failures keep numeric coordinates in both languages', () {
    final language = Languages.current;
    addTearDown(() => Languages.current = language);
    const a = TerminalRef(deviceId: 'a', portId: 'bottom');
    const b = TerminalRef(deviceId: 'b', portId: 'top');
    const via = [Vec2(100, 200), Vec2(200.5, 200), Vec2(300, 200)];
    const positions = {
      'a': Vec2(100, 100),
      'b': Vec2(300, 300),
      'block': Vec2(200.5, 200),
    };
    final command = Connect('sheet', from: a, to: b, via: via, wireId: 'W1');
    final stored = terminalProject(positions, wires: [command.wire]);
    final warning = validateProject(
      stored,
    ).singleWhere((d) => d.code == 'no_route');
    expect(warning.parameters, {'wireId': 'W1', 'x': 200.5, 'y': 200.0});
    final shared = terminalProject(const {
      'a': Vec2(100, 100),
      'other': Vec2(100, 120),
      'b': Vec2(300, 300),
    });
    for (final (language, noRoute, ambiguous, x) in [
      ('cs', 'Pro vodič nelze najít volnou trasu.', 'více vývodů', 'x = 200,5'),
      ('en', 'No clear route for the wire.', 'Several terminals', 'x = 200.5'),
    ]) {
      Languages.current = language;
      final data = warning.toJson();
      expect(data['message'], contains(x));
      expect(
        data['message'],
        contains(language == 'cs' ? 'Vodič W1' : 'Wire W1'),
      );
      expect(data['parameters'], warning.parameters);
      expect(data['position'], via[1].toJson());
      expect(
        () => ProjectEngine(terminalProject(positions)).execute([command]),
        throwsA(
          isA<EcadException>()
              .having((e) => e.code, 'code', 'no_route')
              .having((e) => e.parameters, 'coordinates', {
                'x': 200.5,
                'y': 200.0,
              })
              .having((e) => e.message, 'message', startsWith(noRoute))
              .having(
                (e) => e.toJson()['message'],
                'localized point',
                contains(x),
              ),
        ),
      );
      for (final (from, to) in [(a, b), (b, a)]) {
        expect(
          () => ProjectEngine(
            shared,
          ).execute([Connect('sheet', from: from, to: to)]),
          throwsA(
            isA<EcadException>()
                .having((e) => e.code, 'code', 'ambiguous_port')
                .having((e) => e.parameters, 'coordinates', {
                  'x': 100.0,
                  'y': 110.0,
                })
                .having((e) => e.message, 'message', contains(ambiguous)),
          ),
        );
      }
    }
  });

  test('diagnostics retain typed values and do not cache translated text', () {
    final project = DemoProject.create();
    final duplicate = project.copyWith(
      pages: [project.pages.first, project.pages.first],
    );
    final problem = validateProject(
      duplicate,
    ).firstWhere((d) => d.code == 'duplicate_sheet_number');
    expect(problem.parameters.values, contains('01'));
    expect(problem.text.render('cs'), contains('Číslo listu'));
    expect(problem.text.render('en'), contains('Sheet number'));
    expect(problem.toJson(), containsPair('messageKey', problem.text.key));
    final engine = ProjectEngine(project);
    expect(
      () => engine.execute([const RenameProject('A')], expectedRevision: 4),
      throwsA(
        isA<EcadException>().having((e) => e.parameters, 'revisions', {
          'expected': 4,
          'actual': 0,
        }),
      ),
    );
  });

  test(
    'document language changes through commands without translating data',
    () {
      final project = DemoProject.create(
        language: 'en',
      ).copyWith(name: 'Š1 · X1.7');
      final engine = ProjectEngine(project);
      final command = EcadCommand.fromJson(
        const SetDocumentLanguage('cs').toJson(),
      );
      engine.execute([command]);
      final restored = EcadProject.fromJson(engine.project.toJson());
      expect(restored.documentLanguage, 'cs');
      expect(restored.name, project.name);
      expect(restored.pages.first.name, project.pages.first.name);
      final report = buildReport(restored, restored.sheetById('sheet_bom')!);
      expect(report.columns, contains('Výrobce'));
      expect(report.rows.expand((r) => r.cells), contains('2,75'));
      expect(
        () => engine.execute([const SetDocumentLanguage('zz')]),
        throwsA(isA<EcadException>()),
      );
      engine.undo();
      expect(engine.project.documentLanguage, 'en');
      expect(
        buildReport(
          engine.project,
          engine.project.sheetById('sheet_bom')!,
        ).columns,
        contains('Manufacturer'),
      );
    },
  );

  test(
    'CLI honours locale environment, explicit override and JSON errors',
    () async {
      Future<ProcessResult> run(List<String> args) =>
          cli.run(args, environment: {'LC_ALL': 'cs_CZ.UTF-8'});
      for (final args in [
        ['validate', '--json'],
        ['validate', 'sample.oecad', '--json', '--lang', 'xx'],
        ['unknown', '--json', '--lang', 'en'],
      ]) {
        final result = await run(args);
        expect(result.exitCode, 2);
        expect(result.stdout, isEmpty);
        final body = jsonDecode(result.stderr as String);
        expect(body['code'], 'invalid_usage');
        expect(body['parameters'], isEmpty);
        expect(
          body['message'],
          startsWith(args.contains('en') ? 'Invalid' : 'Neplatný'),
        );
      }
      final sample = await run(['sample']);
      expect(sample.exitCode, 0, reason: sample.stderr.toString());
      expect(jsonDecode(sample.stdout as String)['documentLanguage'], 'cs');
      final help = await run(['--lang', 'en', '--help']);
      expect(help.stdout, contains('Usage'));
      expect(help.stdout, isNot(contains('Použití')));
      expect((await run(['--lang', 'zz'])).exitCode, 2);
      final temp = await Directory.systemTemp.createTemp('ecad_lang_');
      addTearDown(() => temp.delete(recursive: true));
      final file = File('${temp.path}/sample.json');
      final missing = await run(['validate', file.path, '--json']);
      expect(missing.exitCode, 2);
      final failure = jsonDecode(missing.stderr as String);
      expect(failure['code'], 'file_error');
      expect(failure['parameters'], containsPair('path', file.path));
      await file.writeAsString(sample.stdout as String);
      for (final language in ['cs', 'en']) {
        final result = await run([
          'validate',
          file.path,
          '--json',
          '--lang',
          language,
        ]);
        final body = jsonDecode(result.stdout as String);
        final issue = (body['diagnostics'] as List).firstWhere(
          (d) => d['code'] == 'unconnected_port',
        );
        expect(issue['parameters'], isNotEmpty);
        expect(
          issue['message'],
          contains(language == 'en' ? 'unconnected' : 'není připojen'),
        );
      }
      await file.writeAsString('{}');
      final error = await run(['validate', file.path, '--json']);
      expect(error.exitCode, 2);
      final body = jsonDecode(error.stderr as String);
      expect(body['code'], isNotEmpty);
      expect(body['parameters'], isA<Map<String, dynamic>>());
      expect(body['message'], contains('Nepodporovaný'));
    },
  );
}
