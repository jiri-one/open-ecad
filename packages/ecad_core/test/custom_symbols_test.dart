// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

CustomSymbol coil({String key = 'local', String name = 'Local'}) =>
    CustomSymbol(
      key: key,
      name: name,
      revision: 1,
      drawing: definitionFor(DeviceKind.coil),
    );
EcadProject _source() {
  final devices = [
    for (var i = 0; i < 4; i++)
      createBuiltinComponent(
        componentId: 'c$i',
        deviceId: 'd$i',
        kind: DeviceKind.coil,
        designation: '-K${i + 1}',
        position: Vec2(200, 150 + (i % 2) * 300.0),
      ),
  ];
  return EcadProject(
    id: 'p',
    name: 'P',
    components: [for (final d in devices) d.component],
    pages: [
      for (var j = 0; j < 2; j++)
        Sheet(
          id: 's$j',
          name: 'S$j',
          number: '${j + 1}',
          devices: [devices[j * 2].device, devices[j * 2 + 1].device],
        ),
    ],
  );
}

Matcher code(String value) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', value));

void main() {
  test('a custom replacement of the same kind is previewed by library key', () {
    final custom = coil(key: 'library-coil');
    final project = _source().copyWith(customSymbols: [custom]);
    final tools = ProjectReadTools(project);
    final items =
        tools.call('list_symbol_replacements', {
              'sheetId': 's0',
              'deviceIds': ['d0'],
            })['items']
            as List;
    final row = items.singleWhere((s) => s['key'] == custom.key);
    expect(row['kind'], 'coil');
    final result = tools.call('preview_actions', {
      'baseRevision': project.revision,
      'sheetId': 's0',
      'selectedDeviceIds': ['d0'],
      'actions': [
        {'op': 'replace_selected_symbol', 'key': row['key']},
      ],
    });
    expect(result['valid'], isTrue);
    expect(result['newRevision'], 1);
    expect(project.pages.first.devices.first.snapshot, isNull);
    for (final changeFunction in [false, true]) {
      final preview = SymbolReplacementPreview(
        project,
        's0',
        ['d0'],
        custom.kind,
        snapshot: custom,
        changeFunction: changeFunction,
      );
      expect(preview.mappings.single.ports, {'a1': 'a1', 'a2': 'a2'});
      final engine = ProjectEngine(project)
        ..execute(preview.commands, expectedRevision: project.revision);
      final changed = engine.project.pages.first.devices;
      expect(changed.first.snapshot!.same(custom), isTrue);
      expect(changed.last.snapshot, isNull);
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(project), isTrue);
    }
  });

  test(
    'IEC drawings, functions, pin grid, text size and manual order survive a library file',
    () {
      final all = [
        for (final d in SymbolCatalog.definitions)
          if (!d.isLogical && d.kind != DeviceKind.terminal)
            CustomSymbol(
              key: 'copy-${d.key}',
              name: d.key,
              revision: 4,
              drawing: d,
              scale: 2,
            ),
      ];
      final decoded = CustomSymbol.decode(CustomSymbol.encode(all));
      for (final (i, s) in decoded.indexed) {
        expect(s.same(all[i]), isTrue, reason: s.key);
        expect(s.definition.function, s.kind.function);
        expect(
          s.definition.ports.map((p) => p.position),
          s.drawing.ports.map((p) => p.position * 2),
        );
        expect(
          s.definition.graphics.whereType<SymbolText>().map((t) => t.size),
          s.drawing.graphics.whereType<SymbolText>().map((t) => t.size),
        );
      }
      expect(() => coil().copyWith(scale: 0), code('invalid_symbol'));
      expect(
        () => CustomSymbol.decode(CustomSymbol.encode([coil(), coil()])),
        code('symbol_conflict'),
      );
    },
  );
  test(
    'install, move, keep and replace never implicitly change pinned drawings',
    () {
      final engine = ProjectEngine(_source());
      final a = coil(), b = coil(key: 'other', name: 'Other');
      engine.execute([
        ...symbolUpdate(engine.project, a, copyFrom: DeviceKind.coil),
        InstallSymbol(b),
      ], expectedRevision: 0);
      expect(engine.project.symbolUses(key: 'local').length, 4);
      engine.execute([const MoveSymbol('other', 0)], expectedRevision: 1);
      expect(engine.project.customSymbols.first.key, 'other');
      final before = engine.project;
      expect(
        () => engine.execute([
          InstallSymbol(
            a.copyWith(name: b.name),
            conflict: LibraryConflict.replace,
          ),
        ]),
        code('symbol_conflict'),
      );
      expect(engine.project, same(before));
      final changed = a.copyWith(scale: 2);
      expect(
        () => engine.execute([
          const RemoveSymbol('other'),
          InstallSymbol(changed),
        ]),
        code('symbol_conflict'),
      );
      expect(engine.project, same(before));
      engine.execute([InstallSymbol(changed, conflict: LibraryConflict.keep)]);
      expect(engine.project, same(before));
      engine.execute([
        InstallSymbol(changed, conflict: LibraryConflict.replace),
      ]);
      expect(engine.project.customSymbol('local')!.scale, 2);
      expect(
        engine.project
            .symbolUses(key: 'local')
            .every((u) => u.snapshot!.scale == 1),
        isTrue,
      );
      final plan = symbolUpdate(
        engine.project,
        changed,
        selected: {'d0', 'd2'},
      );
      expect(
        () => engine.execute(plan, expectedRevision: 2),
        code('stale_revision'),
      );
      engine.execute(
        plan
            .map((c) => EcadCommand.fromJson(jsonDecode(jsonEncode(c))))
            .toList(),
        expectedRevision: 3,
      );
      final reopened = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      expect(reopened.sameContent(engine.project), isTrue);
      for (final s in reopened.pages) {
        expect(s.devices.map((d) => d.snapshot!.scale), [2, 1]);
        expect(AutoConnect.wires(s), hasLength(1));
        expect(worldPortPosition(s.devices.first, 'a2').y, 170);
      }
      engine.undo();
      expect(
        engine.project
            .symbolUses(key: 'local')
            .every((u) => u.snapshot!.scale == 1),
        isTrue,
      );
      engine.redo();
      expect(engine.project.sameContent(reopened), isTrue);
      engine.execute([const RemoveSymbol('local')]);
      expect(
        validateProject(engine.project).where(
          (d) =>
              d.code == 'missing_project_symbol' &&
              d.severity == DiagnosticSeverity.warning,
        ),
        hasLength(4),
      );
      expect(engine.project.pages.first.devices.first.snapshot!.scale, 2);
    },
  );
  test(
    'connected pin rename needs an explicit map, also for automatic connections',
    () {
      final engine = ProjectEngine(_source());
      final a = coil();
      engine.execute(
        symbolUpdate(engine.project, a, copyFrom: DeviceKind.coil),
      );
      final before = engine.project;
      final raw = a.toJson();
      ((raw['ports'] as List).last as Map)['id'] = 'return';
      final next = CustomSymbol.fromJson(raw);
      List<EcadCommand> plan(Map<String, String> ports) => symbolUpdate(
        before,
        next,
        conflict: LibraryConflict.replace,
        ports: ports,
      );
      expect(() => engine.execute(plan({})), code('connected_pin'));
      expect(engine.project, same(before));
      engine.execute(plan({'a2': 'return'}));
      for (final s in engine.project.pages) {
        expect(
          terminalIdFor(s.devices.first, 'return'),
          terminalIdFor(before.sheetById(s.id)!.devices.first, 'a2'),
        );
        expect(AutoConnect.wires(s), hasLength(1));
      }
    },
  );
  test('locked sheet rolls back all pages and definition', () {
    final engine = ProjectEngine(_source())
      ..execute([const SetSheetLocked('s1', true)]);
    final before = engine.project;
    expect(
      () => engine.execute(
        symbolUpdate(before, coil(), copyFrom: DeviceKind.coil),
      ),
      code('locked_sheet'),
    );
    expect(engine.project, same(before));
  });

  test(
    'library order controls search and MCP independently of pinned drawings',
    () {
      final engine = ProjectEngine(_source());
      final a = coil().copyWith(library: 'A');
      final b = coil(name: 'Other', key: 'other').copyWith(library: 'B');
      final c = coil(name: 'Extra', key: 'extra').copyWith(library: 'A');
      final items = CustomSymbol.decode(CustomSymbol.encode([a, b, c]));
      engine.execute([for (final item in items) InstallSymbol(item)]);
      List<String> order() =>
          engine.project.symbols.take(3).map((s) => s.key).toList();
      expect(order(), ['local', 'extra', 'other']);
      final before = engine.project;
      engine.execute([
        EcadCommand.fromJson(const MoveSymbolLibrary('B', 0).toJson()),
        const MoveSymbol('extra', 0),
      ], expectedRevision: before.revision);
      expect(order(), ['other', 'extra', 'local']);
      expect(before.sameContent(engine.project), isFalse);
      final read = ProjectReadTools(engine.project);
      final rows = read.call('list_symbols', {'limit': 3})['items'] as List;
      expect(rows.map((s) => s['library']), ['B', 'A', 'A']);
      expect(rows.map((s) => s['key']), order());
      final preview = read.call('preview_actions', {
        'baseRevision': engine.project.revision,
        'sheetId': 's0',
        'actions': [
          {'op': 'insert_project_symbol', 'key': 'extra', 'x': 700, 'y': 200},
        ],
      });
      expect(preview['valid'], isTrue);
      expect(engine.project.symbolUses(key: 'extra'), isEmpty);
      engine.undo();
      expect(before.sameContent(engine.project), isTrue);
    },
  );
}
