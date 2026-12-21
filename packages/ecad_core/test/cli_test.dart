// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cli_support.dart';
import 'single_line_fixture.dart';
import 'support.dart';

final _terminalControls = RegExp(r'[\x00-\x09\x0b-\x1f\x7f-\x9f]');
const _linkSkip =
    'Creating symbolic links on Windows requires developer mode or elevation.';

void main() {
  final cli = CompiledCli();
  setUpAll(cli.compile);
  tearDownAll(cli.dispose);

  late Directory directory;
  late File projectFile;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('ecad_core_cli_');
    projectFile = File('${directory.path}/project.ecad.json');
    await projectFile.writeAsString(jsonEncode(DemoProject.create().toJson()));
  });
  tearDown(() => directory.delete(recursive: true));

  Future<ProcessResult> run(List<String> args, {String language = 'en'}) =>
      cli.run(['--lang', language, ...args]);

  test('the CLI guide contains valid JSON and executable command examples', () {
    final guide = File('README.md').readAsStringSync();
    final examples = [
      for (final match in RegExp(r'```json\s+([\s\S]*?)```').allMatches(guide))
        jsonDecode(match[1]!) as Map<String, Object?>,
      for (final match in RegExp(r'`(\{"[^`]+\})`').allMatches(guide))
        jsonDecode(match[1]!) as Map<String, Object?>,
    ];
    expect(examples, hasLength(greaterThanOrEqualTo(4)));
    final template = examples.singleWhere((e) => e.containsKey('literals'));
    expect(BlockTextTemplate.fromJson(template).original, r'Pump ${V} V');
    for (final example in examples) {
      if (example['commands'] case final List<Object?> commands) {
        for (final operation in commands) {
          EcadCommand.fromJson(operation);
        }
      } else if (example.containsKey('type')) {
        EcadCommand.fromJson(example);
      }
    }
  });

  (EcadProject, BlockDefinition) fixture() {
    final seed = createBuiltinComponent(
      componentId: 'coil',
      deviceId: 'pin',
      kind: DeviceKind.coil,
      designation: '-K1',
      position: const Vec2(200, 200),
    );
    final source = EcadProject(
      id: 'p',
      name: 'P',
      components: [seed.component],
      pages: [
        Sheet(id: 's', number: '1', name: 'S', devices: [seed.device]),
      ],
    );
    final d = BlockDefinition.capture(
      source,
      source.pages.single,
      {'pin'},
      name: 'Pump',
      variant: 'A',
      parameters: const [BlockParameter('V', BlockValue.number, initial: '12')],
      templates: {
        'coil': BlockTextTemplate(['Pump ', ' V'], ['V']),
      },
    );
    return (source, d);
  }

  test(
    'historical imports are idempotent and reject a different payload under the same ID',
    () async {
      final (source, d) = fixture();
      final commands = File('${directory.path}/commands.json');
      final output = File('${directory.path}/output.json');
      final history = d.revise();
      final historical = DefineBlock(
        d,
        historical: true,
        basedOn: history.revisionId,
      );
      await commands.writeAsString(jsonEncode([historical]));
      var active = source.copyWith(blockDefinitions: [history]);
      for (var attempt = 0; attempt < 2; attempt++) {
        await projectFile.writeAsString(jsonEncode(active));
        final result = await run([
          'apply',
          projectFile.path,
          commands.path,
          output.path,
          '--expected-revision',
          '${active.revision}',
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        active = EcadProject.fromJson(jsonDecode(await output.readAsString()));
        await output.delete();
        expect(active.revision, 1);
        expect(active.blockDefinitions.map((v) => v.revisionId), [
          d.revisionId,
          history.revisionId,
        ]);
      }
      await projectFile.writeAsString(jsonEncode(active));
      await commands.writeAsString(
        jsonEncode([
          DefineBlock(
            d.revise(name: 'Changed', revisionId: d.revisionId),
            historical: true,
            basedOn: history.revisionId,
          ),
        ]),
      );
      final conflict = await run([
        'apply',
        projectFile.path,
        commands.path,
        output.path,
        '--expected-revision',
        '${active.revision}',
      ]);
      expect(conflict.exitCode, 2);
      expect(conflict.stderr, contains('block_name_conflict'));
      expect(output.existsSync(), isFalse);
    },
  );

  test('apply can report a local block edit but cannot approve it', () async {
    final (source, d) = fixture();
    final engine = ProjectEngine(source.copyWith(blockDefinitions: [d]));
    engine.execute([
      InsertBlock(
        's',
        d.revisionId,
        const SymbolTransform(origin: Vec2(500, 200)),
      ),
    ], confirmBlockText: (effect) => effect.confirm());
    final b = engine.project.pages.single.blocks.single;
    final id = b.ids['coil']!;
    engine.execute([
      UpdateComponent(
        engine.project.componentById(id)!.copyWith(description: 'Pump 12e-3 V'),
      ),
    ], confirmBlockText: (effect) => effect.confirm());
    final original = jsonEncode(engine.project);
    final commands = File('${directory.path}/commands.json');
    final output = File('${directory.path}/output.json');
    final save = SaveBlock('s', b.id);
    final edited = engine.project;
    final local = edited.componentById(id)!;
    final published = d.revise(
      source: BlockDefinition.withText(d.source, {
        'coil': BlockTextTemplate([local.description], []),
      }),
      templates: {},
    );
    final unbound = d.revise(templates: {});
    final literal = source.copyWith(blockDefinitions: [unbound]);
    final pinned = ProjectEngine(literal)..execute([
      InsertBlock(
        's',
        unbound.revisionId,
        const SymbolTransform(origin: Vec2(500, 200)),
      ),
    ]);
    final stale = pinned.project.copyWith(blockDefinitions: [unbound, d]);
    final seeded = d.revise(initialOverrides: {'coil': 'Pump 12 V'});
    final independent = unbound.revise(
      name: 'Other',
      familyId: 'other',
      variantId: 'independent',
      source: BlockDefinition.withText(unbound.source, {
        'coil': BlockTextTemplate([local.description], []),
      }),
    );
    await projectFile.writeAsString(original);
    await commands.writeAsString(jsonEncode([DefineBlock(independent)]));
    final result = await run([
      'apply',
      projectFile.path,
      commands.path,
      output.path,
      '--expected-revision',
      '${edited.revision}',
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(
      EcadProject.fromJson(
        jsonDecode(await output.readAsString()),
      ).blockDefinitions.last.name,
      'Other',
    );
    await output.delete();
    for (final (project, command) in <(EcadProject, EcadCommand)>[
      (edited, UpdateComponent(local.copyWith(description: r'Local ${V}'))),
      (edited, UpdateComponent(local.copyWith(description: 'Pump 12 V'))),
      (edited, UpdateBlock([b.id], restoreText: {'coil'})),
      (stale, UpdateBlock([stale.pages.single.blocks.single.id])),
      (
        source.copyWith(blockDefinitions: [seeded]),
        DefineBlock(
          seeded.revise(initialOverrides: {}),
          basedOn: seeded.revisionId,
        ),
      ),
      (edited, DefineBlock(published, basedOn: d.revisionId)),
      (literal, DefineBlock(d, basedOn: unbound.revisionId)),
      (source, DefineBlock(d)),
    ]) {
      await projectFile.writeAsString(jsonEncode(project));
      await commands.writeAsString(jsonEncode([command]));
      final result = await run([
        'apply',
        projectFile.path,
        commands.path,
        output.path,
        '--expected-revision',
        '${project.revision}',
      ]);
      expect(result.exitCode, 2, reason: result.stderr.toString());
      expect(result.stderr, contains('block_editor_required'));
      expect(output.existsSync(), isFalse);
      expect(await projectFile.readAsString(), jsonEncode(project));
    }
    await projectFile.writeAsString(original);
    for (final input in [
      '1,25e-325',
      '1e309',
      '9007199254740991',
      '1.25e-325',
    ]) {
      await commands.writeAsString(
        jsonEncode([
          InsertBlock(
            's',
            d.revisionId,
            const SymbolTransform(origin: Vec2(700, 300)),
            values: {'V': input},
          ),
        ]),
      );
      final result = await run([
        'apply',
        projectFile.path,
        commands.path,
        output.path,
        '--expected-revision',
        '${engine.project.revision}',
      ]);
      expect(result.exitCode, 2);
      expect(result.stderr, contains('block_decimal'));
      expect(output.existsSync(), isFalse);
    }
    for (final choice in [
      null,
      'preserveText',
      'literalText',
      'templates',
      'decisions',
    ]) {
      await commands.writeAsString(
        jsonEncode([
          {
            ...save.toJson(),
            if (choice != null)
              choice: choice == 'templates' ? {id: 'Pump 12e-3 V'} : [id],
          },
        ]),
      );
      final result = await run([
        'apply',
        projectFile.path,
        commands.path,
        output.path,
        '--expected-revision',
        '${engine.project.revision}',
      ]);
      expect(result.exitCode, 2);
      expect(
        result.stderr,
        contains(choice == null ? 'block_text_conflict' : 'invalid_schema'),
      );
      expect(output.existsSync(), isFalse);
      expect(await projectFile.readAsString(), original);
    }
  });

  test(
    'library commands require a revision and a custom replacement uses its snapshot',
    () async {
      final seed = createBuiltinComponent(
        componentId: 'coil',
        deviceId: 'pin',
        kind: DeviceKind.coil,
        designation: '-K1',
        position: const Vec2(200, 200),
      );
      final symbol = CustomSymbol(
        key: 'library-coil',
        name: 'Local',
        revision: 1,
        drawing: definitionFor(DeviceKind.coil),
      );
      final sheet = Sheet(
        id: 's',
        name: 'S',
        number: '1',
        devices: [seed.device],
      );
      final project = EcadProject(
        id: 'p',
        name: 'P',
        revision: 7,
        components: [seed.component],
        pages: [sheet],
        customSymbols: [symbol],
      );
      final block = BlockDefinition.capture(
        project,
        sheet,
        {'pin'},
        name: 'Pump',
        variant: 'A',
      );
      final commands = File('${directory.path}/commands.json');
      final output = File('${directory.path}/updated.ecad.json');
      final args = ['apply', projectFile.path, commands.path, output.path];
      await projectFile.writeAsString(jsonEncode(project));
      for (final change in [
        DefineBlock(block),
        const RemoveSymbol('library-coil'),
        InsertBlock('s', 'missing', const SymbolTransform()),
        ReplaceSymbols('s', ['pin'], DeviceKind.coil, snapshot: symbol),
      ]) {
        await commands.writeAsString(jsonEncode([change]));
        final missing = await run(args);
        expect(missing.exitCode, 2);
        expect(missing.stderr, contains('missing_revision'));
        final stale = await run([...args, '--expected-revision', '6']);
        expect(stale.stderr, contains('stale_revision'));
        expect(output.existsSync(), isFalse);
      }
      final applied = await run([...args, '--expected-revision', '7']);
      expect(applied.exitCode, 0, reason: applied.stderr.toString());
      final copy = EcadProject.fromJson(
        jsonDecode(await output.readAsString()),
      );
      expect(copy.pages.single.devices.single.snapshot!.same(symbol), isTrue);
      await commands.writeAsString(
        jsonEncode({
          'expectedRevision': 7,
          'commands': [DefineBlock(block)],
        }),
      );
      final defined = await run(args);
      expect(defined.exitCode, 0, reason: defined.stderr.toString());
      final updated = EcadProject.fromJson(
        jsonDecode(await output.readAsString()),
      );
      expect(updated.revision, 8);
      expect(updated.blockDefinitions.single.same(block), isTrue);
      await projectFile.writeAsString(
        jsonEncode(project.copyWith(pages: [sheet.copyWith(locked: true)])),
      );
      await commands.writeAsString(
        jsonEncode([
          DefineBlock(block),
          ReplaceSymbols('s', ['pin'], DeviceKind.coil, snapshot: symbol),
        ]),
      );
      final locked = await run([...args, '--expected-revision', '7']);
      expect(locked.exitCode, 2);
      expect(locked.stderr, contains('locked_sheet'));
      expect(
        EcadProject.fromJson(
          jsonDecode(await output.readAsString()),
        ).sameContent(updated),
        isTrue,
      );
    },
  );

  test('strip report includes bridge ends and paired pins', () async {
    final p = contactProject(linked: true);
    await projectFile.writeAsString(jsonEncode(p));
    final output = await run(['terminal-strips', projectFile.path]);
    expect(output.exitCode, 0, reason: output.stderr.toString());
    final doc = jsonDecode(output.stdout as String);
    expect(doc['bridges'].single['b']['componentId'], 'component_b');
    expect(doc['connectorPins'].first['counterpartId'], 'F');
  });

  test('terminal strips show physical bodies and per-level contacts', () async {
    final p = terminalProject(const {'a': Vec2(300, 150), 'b': Vec2(300, 350)});
    await projectFile.writeAsString(jsonEncode(p));
    final output = await run(['terminal-strips', projectFile.path]);
    expect(output.exitCode, 0, reason: output.stderr.toString());
    final strips = jsonDecode(output.stdout as String)['strips'] as List;
    expect(strips.single['bodies'], 2);
    expect(strips.single['wireEnds'], 2);
    expect(
      strips.single['rows'],
      TerminalStripIndex(p).layouts.single.rows.toList(),
    );
  });

  test(
    'single-line previews produce a reversible apply transaction without rewriting the input',
    () async {
      for (final source in ['m', 's']) {
        final p = feederViews(single: source == 's', multi: source == 'm');
        await projectFile.writeAsString(jsonEncode(p));
        final preview = await run([
          'single-line',
          projectFile.path,
          '--preview',
          source,
        ]);
        expect(preview.exitCode, 0, reason: preview.stderr.toString());
        final result = jsonDecode(preview.stdout as String);
        expect(result['views'], hasLength(3));
        expect(result['issues'], isEmpty);
        final commands = File('${directory.path}/commands.json');
        await commands.writeAsString(jsonEncode(result['transaction']));
        final output = File('${directory.path}/projected.oecad');
        final applied = await run([
          'apply',
          projectFile.path,
          commands.path,
          output.path,
        ]);
        expect(applied.exitCode, 0, reason: applied.stderr.toString());
        final after = EcadProject.fromJson(
          jsonDecode(await output.readAsString()),
        );
        expect(after.revision, p.revision + 1);
        expect(after.pages.last.graphics, hasLength(source == 's' ? 6 : 2));
        final read = await run(['single-line', output.path]);
        final rows = jsonDecode(read.stdout as String)['views'] as List;
        expect(rows.map((r) => r['status']), everyElement('paired'));
        expect(await projectFile.readAsString(), jsonEncode(p));
        final retry = await run([
          'single-line',
          output.path,
          '--preview',
          source,
        ]);
        expect(retry.exitCode, 2);
        expect(retry.stderr, contains('no_projection'));
      }
    },
  );

  test(
    'sample and validate produce machine-readable portable projects',
    () async {
      final sample = await run(['sample']);
      expect(sample.exitCode, 0, reason: sample.stderr.toString());
      final project = EcadProject.fromJson(jsonDecode(sample.stdout as String));
      expect(project.pages, hasLength(5));
      final validation = await run(['validate', projectFile.path, '--json']);
      expect(validation.exitCode, 0, reason: validation.stderr.toString());
      final result =
          jsonDecode(validation.stdout as String) as Map<String, dynamic>;
      expect(result['valid'], isTrue);
      expect(result['diagnostics'], isNotEmpty);
    },
  );

  test(
    'apply writes a single revision and rejects stale edits without changing output',
    () async {
      final commands = File('${directory.path}/commands.json');
      await commands.writeAsString(
        jsonEncode({
          'expectedRevision': 0,
          'commands': [const RenameProject('CLI edit').toJson()],
        }),
      );
      final output = File('${directory.path}/updated.ecad.json');
      final applied = await run([
        'apply',
        projectFile.path,
        commands.path,
        output.path,
      ]);
      expect(applied.exitCode, 0, reason: applied.stderr.toString());
      final saved = await output.readAsString();
      final project = EcadProject.fromJson(jsonDecode(saved));
      expect(project.name, 'CLI edit');
      expect(project.revision, 1);
      final stale = await run([
        'apply',
        output.path,
        commands.path,
        output.path,
      ]);
      expect(stale.exitCode, 2);
      expect(stale.stderr.toString(), contains('stale_revision'));
      expect(await output.readAsString(), saved);
      expect(
        directory.listSync().where((file) => file.path.endsWith('.tmp')),
        isEmpty,
      );
    },
  );

  test(
    'apply rejects reversed sheet duplicates and overlapping moves before writing',
    () async {
      final wire = Wire(
        id: 'wire',
        from: const TerminalRef(deviceId: 'a', portId: 'bottom'),
        to: const TerminalRef(deviceId: 'b', portId: 'top'),
      );
      final project = terminalProject(
        const {'a': Vec2(100, 100), 'b': Vec2(100, 300)},
        wires: [wire],
      );
      final sheet = project.pages.single;
      final original = jsonEncode(project.toJson());
      await projectFile.writeAsString(original);
      final commands = File('${directory.path}/commands.json');
      for (final (command, code) in [
        (
          UpdateSheet(
            sheet.copyWith(
              wires: [
                wire,
                wire.copyWith(id: 'reversed', from: wire.to, to: wire.from),
              ],
            ),
          ),
          'duplicate_connection',
        ),
        (
          MoveDevices(sheet.id, {'b': sheet.devices.first.position}),
          'symbol_overlap',
        ),
      ]) {
        await commands.writeAsString(jsonEncode([command.toJson()]));
        final result = await run([
          'apply',
          projectFile.path,
          commands.path,
          projectFile.path,
        ]);
        expect(result.exitCode, 2);
        expect(result.stderr, startsWith('$code: '));
        expect(await projectFile.readAsString(), original);
      }
    },
  );

  test(
    'CLI localizes a blocked route without rewriting its coordinates',
    () async {
      final project = terminalProject(
        const {
          'a': Vec2(100, 100),
          'b': Vec2(300, 300),
          'block': Vec2(200.5, 200),
        },
        wires: [
          Wire(
            id: 'W1',
            from: const TerminalRef(deviceId: 'a', portId: 'bottom'),
            to: const TerminalRef(deviceId: 'b', portId: 'top'),
            waypoints: const [Vec2(100, 200), Vec2(200.5, 200), Vec2(300, 200)],
          ),
        ],
      );
      await projectFile.writeAsString(jsonEncode(project));
      for (final (language, text) in [
        ('cs', 'Vodič W1 v bodě (x = 200,5, y = 200,0) nemá volnou trasu.'),
        ('en', 'Wire W1 has no clear route at (x = 200.5, y = 200.0).'),
      ]) {
        final result = await run([
          'validate',
          projectFile.path,
          '--json',
        ], language: language);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        final data =
            jsonDecode(result.stdout as String) as Map<String, dynamic>;
        final issue = (data['diagnostics'] as List)
            .cast<Map<String, dynamic>>()
            .singleWhere((d) => d['code'] == 'no_route');
        expect(issue['message'], startsWith(text));
        expect(issue['messageKey'], 'blockedWire');
        expect(issue['parameters'], {'wireId': 'W1', 'x': 200.5, 'y': 200});
      }
    },
  );

  test(
    'apply accepts connect with via and never saves a blocked route',
    () async {
      final project = terminalProject(const {
        'a': Vec2(100, 100),
        'b': Vec2(300, 300),
        'other': Vec2(200, 200),
      });
      final source = jsonEncode(project);
      await projectFile.writeAsString(source);
      final file = File('${directory.path}/connect.json');
      for (final y in [200, 160]) {
        final command = {
          'type': 'connect',
          'sheetId': 'sheet',
          'wireId': 'connection',
          'from': const TerminalRef(deviceId: 'a', portId: 'bottom').toJson(),
          'to': const TerminalRef(deviceId: 'b', portId: 'top').toJson(),
          'via': [
            {'x': 100, 'y': y},
            if (y == 200) {'x': 200, 'y': y},
            {'x': 300, 'y': y},
          ],
        };
        await file.writeAsString(jsonEncode([command]));
        final result = await run([
          'apply',
          projectFile.path,
          file.path,
          projectFile.path,
        ]);
        final saved = await projectFile.readAsString();
        if (y == 200) {
          expect(result.exitCode, 2);
          expect(result.stderr, startsWith('no_route: '));
          expect(saved, source);
        } else {
          expect(result.exitCode, 0, reason: result.stderr.toString());
          final wire =
              EcadProject.fromJson(jsonDecode(saved)).pages.single.wires.single;
          expect(wire.id, 'connection');
          expect(wire.waypoints, const [Vec2(100, 160), Vec2(300, 160)]);
        }
      }
    },
  );

  test(
    'frame command codec applies a shared template and editable fields through CLI',
    () async {
      final template = FrameTemplateCodec.decode(
        FrameTemplateCodec.encode(FrameTemplates.builtin),
      ).copyWith(id: 'cli_frame');
      final commands = File('${directory.path}/frame-commands.json');
      await commands.writeAsString(
        jsonEncode({
          'expectedRevision': 0,
          'commands':
              [
                AddFrameTemplate(template),
                UpdateFrameTemplate(template.copyWith(name: 'CLI frame')),
                const SetProjectFrame(
                  FrameChoice.template('cli_frame', zones: false),
                ),
                const SetSheetFrame(
                  'sheet_control',
                  FrameChoice.inherit(titleBlock: false),
                ),
                SetProjectDocumentFields({
                  'drawingRevision': 'D',
                  'drawnBy': 'Author',
                }),
                SetSheetDocumentFields('sheet_control', {'drawnBy': ''}),
                const DeleteFrameTemplate(FrameTemplates.builtinId),
              ].map((c) => c.toJson()).toList(),
        }),
      );
      final output = File('${directory.path}/framed.json');
      final result = await run([
        'apply',
        projectFile.path,
        commands.path,
        output.path,
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final project = EcadProject.fromJson(
        jsonDecode(await output.readAsString()),
      );
      requireValidProject(project);
      expect(project.revision, 1);
      expect(project.frameTemplates.single.name, 'CLI frame');
      expect(project.documentFields['drawingRevision'], 'D');
      final sheet = project.sheetById('sheet_control')!;
      expect(sheet.documentFields['drawnBy'], '');
      final resolved = resolveSheetFrame(project, sheet)!;
      expect(resolved.titleBlock, isFalse);
      expect(resolved.zones, isFalse);
      expect((await run(['validate', output.path, '--json'])).exitCode, 0);
    },
  );

  test('plain text escapes terminal controls taken from input files', () async {
    final demo = DemoProject.create();
    const port = 'x\u001b[2J\u009b31m\nerror: forged';
    final hostile = demo.copyWith(
      name: 'Řídicí panel\u001b]0;title\u0007\u001b[31m\r',
      pages: [
        demo.pages.first.copyWith(
          wires: [
            ...demo.pages.first.wires,
            Wire(
              id: 'odd_wire',
              from: const TerminalRef(deviceId: 'dev_coil', portId: 'a1'),
              to: const TerminalRef(deviceId: 'dev_coil', portId: port),
            ),
          ],
        ),
        ...demo.pages.skip(1),
      ],
    );
    final hostileFile = File('${directory.path}/hostile.ecad.json');
    await hostileFile.writeAsString(jsonEncode(hostile.toJson()));

    final plain = await run(['validate', hostileFile.path]);
    expect(plain.exitCode, 1);
    final lines = (plain.stdout as String).split('\n');
    expect(lines, everyElement(isNot(contains(_terminalControls))));
    expect(
      lines.first,
      r'Řídicí panel\x1b]0;title\x07\x1b[31m\x0d · Sheets: 5 · Revision: 0',
    );
    expect(
      lines,
      contains(
        r'error: Wire odd_wire references unknown port "x\x1b[2J\x9b31m\x0aerror: forged".',
      ),
    );
    expect(lines.where((line) => line.startsWith('error: forged')), isEmpty);

    // Machine-readable output keeps the exact text in valid JSON.
    final json = await run(['validate', hostileFile.path, '--json']);
    expect(json.stdout as String, isNot(contains(RegExp(r'[\x7f-\x9f]'))));
    final report = jsonDecode(json.stdout as String) as Map<String, dynamic>;
    expect([
      for (final diagnostic in report['diagnostics'] as List)
        (diagnostic as Map)['message'],
    ], contains('Wire odd_wire references unknown port "$port".'));

    final commands = File('${directory.path}/commands.json');
    await commands.writeAsString(
      jsonEncode([
        const RenameProject('Nový\u009b název').toJson(),
        const RenameSheet('sheet\u001b]0;x\u0007', 'Nový').toJson(),
      ]),
    );
    for (final (input, message) in [
      (
        hostileFile,
        r'invalid_port: Wire odd_wire references unknown port "x\x1b[2J\x9b31m\x0aerror: forged".',
      ),
      (projectFile, r'missing_sheet: Sheet sheet\x1b]0;x\x07 does not exist.'),
    ]) {
      final rejected = await run(['apply', input.path, commands.path, '-']);
      expect(rejected.exitCode, 2);
      expect(rejected.stderr, '$message\n');
    }
    await commands.writeAsString(
      jsonEncode([const RenameProject('Nový\u009b název').toJson()]),
    );
    final applied = await run(['apply', projectFile.path, commands.path, '-']);
    expect(applied.exitCode, 0, reason: applied.stderr.toString());
    expect(applied.stdout as String, isNot(contains(RegExp(r'[\x7f-\x9f]'))));
    expect(
      EcadProject.fromJson(jsonDecode(applied.stdout as String)).name,
      'Nový\u009b název',
    );
  });

  test(
    'stdin input is read completely and stays within the size limit',
    () async {
      Future<(int, String, String)> pipe(
        List<String> args,
        Stream<List<int>> input,
      ) async {
        final process = await cli.start(['--lang', 'en', ...args]);
        final output = process.stdout.transform(utf8.decoder).join();
        final errors = process.stderr.transform(utf8.decoder).join();
        process.stdin.done.ignore();
        try {
          await process.stdin.addStream(input);
          await process.stdin.close();
        } on Object {
          // Oversized input is rejected before it has all been written.
        }
        return (await process.exitCode, await output, await errors);
      }

      final project = await projectFile.readAsBytes();
      final validated = await pipe(['validate', '-'], Stream.value(project));
      expect(validated.$1, 0, reason: validated.$3);
      expect(
        validated.$2,
        startsWith('${DemoProject.create().name} · Sheets: 5'),
      );

      final commands = File('${directory.path}/commands.json');
      await commands.writeAsString(
        jsonEncode([const RenameProject('Ze vstupu').toJson()]),
      );
      final output = File('${directory.path}/from_stdin.ecad.json');
      // Chunked input exercises the buffering across reads.
      final applied = await pipe(
        ['apply', '-', commands.path, output.path],
        Stream.fromIterable([
          for (var i = 0; i < project.length; i += 1000)
            project.sublist(i, i + 1000 < project.length ? i + 1000 : null),
        ]),
      );
      expect(applied.$1, 0, reason: applied.$3);
      final saved = EcadProject.fromJson(
        jsonDecode(await output.readAsString()),
      );
      expect((saved.name, saved.revision), ('Ze vstupu', 1));

      final megabyte = Uint8List(1 << 20)..fillRange(0, 1 << 20, 0x20);
      final oversized = await pipe(
        ['validate', '-'],
        Stream.fromIterable(
          List.filled(
            ProjectLimits.maxFileBytes ~/ megabyte.length + 1,
            megabyte,
          ),
        ),
      );
      expect(oversized.$1, 2);
      expect(oversized.$3, contains('limit_exceeded'));
    },
  );

  test('saving through symbolic links replaces the final target', () async {
    final store = await Directory('${directory.path}/store').create();
    final target = await projectFile.copy('${store.path}/project.ecad.json');
    final current = Link('${directory.path}/current.ecad.json')
      ..createSync('store/project.ecad.json');
    final alias = Link('${directory.path}/alias.ecad.json')
      ..createSync('current.ecad.json');
    final commands = File('${directory.path}/commands.json');
    await commands.writeAsString(
      jsonEncode([const RenameProject('Přes odkaz').toJson()]),
    );
    final result = await run(['apply', alias.path, commands.path, alias.path]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    expect(alias.targetSync(), 'current.ecad.json');
    expect(current.targetSync(), 'store/project.ecad.json');
    final saved = EcadProject.fromJson(jsonDecode(await target.readAsString()));
    expect((saved.name, saved.revision), ('Přes odkaz', 1));
    expect(
      directory.listSync(recursive: true).map((entity) => entity.path),
      everyElement(isNot(endsWith('.tmp'))),
    );
  }, skip: Platform.isWindows ? _linkSkip : false);

  test('in-place CLI edits preserve restricted file permissions', () async {
    for (final mode in ['600', '640']) {
      final permissions = await Process.run('/bin/chmod', [
        mode,
        projectFile.path,
      ]);
      expect(permissions.exitCode, 0);
      final commands = File('${directory.path}/commands.json');
      await commands.writeAsString(
        jsonEncode([RenameProject('Mode $mode').toJson()]),
      );
      final result = await run([
        'apply',
        projectFile.path,
        commands.path,
        projectFile.path,
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(
        (await projectFile.stat()).mode & 0xfff,
        int.parse(mode, radix: 8),
      );
      expect(
        EcadProject.fromJson(jsonDecode(await projectFile.readAsString())).name,
        'Mode $mode',
      );
      expect(directory.listSync().whereType<Directory>(), isEmpty);
    }
  }, skip: Platform.isWindows ? 'POSIX permissions' : false);

  test('a symbolic link without a target file is left unchanged', () async {
    final dangling = Link('${directory.path}/dangling.ecad.json')
      ..createSync('missing/project.ecad.json');
    final commands = File('${directory.path}/commands.json');
    await commands.writeAsString(
      jsonEncode([const RenameProject('Nikam').toJson()]),
    );
    final result = await run([
      'apply',
      projectFile.path,
      commands.path,
      dangling.path,
    ]);
    expect(result.exitCode, 2);
    expect(result.stderr, contains('file_error'));
    expect(
      FileSystemEntity.typeSync(dangling.path, followLinks: false),
      FileSystemEntityType.link,
    );
    expect(dangling.targetSync(), 'missing/project.ecad.json');
    expect(Directory('${directory.path}/missing').existsSync(), isFalse);
    expect(
      directory.listSync(recursive: true).map((entity) => entity.path),
      everyElement(isNot(endsWith('.tmp'))),
    );
  }, skip: Platform.isWindows ? _linkSkip : false);

  test('malformed command batches never create an output file', () async {
    final commands = File('${directory.path}/commands.json');
    await commands.writeAsString(
      jsonEncode([
        const RenameProject('Not committed').toJson(),
        const DeleteWire('sheet_control', 'does_not_exist').toJson(),
      ]),
    );
    final output = File('${directory.path}/absent.ecad.json');
    final result = await run([
      'apply',
      projectFile.path,
      commands.path,
      output.path,
    ]);
    expect(result.exitCode, 2);
    expect(result.stderr.toString(), contains('missing_wire'));
    expect(await output.exists(), isFalse);
  });
}
