// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'replay_test.dart' show replay;
import 'support.dart';

const _a = TerminalRef(deviceId: 'a', portId: 'a2');
const _b = TerminalRef(deviceId: 'b', portId: 'a1');
EcadProject _pair({bool manual = false, DeviceKind kind = DeviceKind.coil}) {
  final items = [
    for (final (i, id) in ['a', 'b'].indexed)
      createBuiltinComponent(
        componentId: 'c$id',
        deviceId: id,
        kind: kind,
        designation: '-K${i + 1}',
        position: Vec2(manual && i == 1 ? 400 : 200, 150 + i * 300.0),
      ),
  ];
  return EcadProject(
    id: 'p',
    name: 'Test',
    components: items.map((e) => e.component).toList(),
    pages: [
      Sheet(
        id: 's',
        name: 'Test',
        number: '1',
        devices: [
          items.first.device,
          items.last.device.copyWith(
            labels:
                kind == DeviceKind.coil
                    ? DeviceLabels(
                      pins: const {'a1': PinLabel(anchor: Vec2(10, -10))},
                    )
                    : null,
          ),
        ],
        wires: [
          if (manual)
            Wire(
              id: 'w',
              from: _a,
              to: _b,
              waypoints: const [Vec2(200, 300), Vec2(400, 300)],
            ),
        ],
      ),
    ],
  );
}

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test(
    'a copied open terminal stays manual when its symbol renames the port',
    () {
      final pair = _pair();
      final page = pair.pages.single;
      final selected = SchematicSelection.capture(pair, page, {'b'});
      final open = selected.sheet.devices.single;
      expect(open.manualPorts.ids, {'a1'});
      final project = pair.copyWith(
        pages: [
          page.copyWith(devices: [page.devices.first, open]),
        ],
      );
      expect(AutoConnect.wires(project.pages.single), isEmpty);
      final command = ReplaceSymbols('s', ['b'], DeviceKind.lamp);
      final replaced = replay(project, [command]).pages.single;
      expect(replaced.deviceById('b')!.manualPorts.ids, {'in'});
      expect(AutoConnect.wires(replaced), isEmpty);
      final engine = ProjectEngine(project)..execute([command]);
      expect(engine.undo(), isTrue);
      expect(engine.project.pages.single.deviceById('b')!.manualPorts.ids, {
        'a1',
      });
    },
  );

  test('reserved neutral pairs must coincide in both directions', () {
    for (final (source, target) in [
      (DeviceKind.rcbo3n, DeviceKind.rcbo4),
      (DeviceKind.rcbo4, DeviceKind.rcbo3n),
      (DeviceKind.rcbo1n, DeviceKind.rcbo2),
    ]) {
      final p = _pair(kind: source);
      final choices = symbolReplacements(p.pages.single, ['a', 'b']);
      expect(choices.map((d) => d.kind), isNot(contains(target)));
      final list = ProjectReadTools(p).call('list_symbol_replacements', {
        'sheetId': 's',
        'deviceIds': ['a', 'b'],
        'limit': 50,
      });
      expect(jsonEncode(list), isNot(contains('"kind":"${target.name}"')));
      final engine = ProjectEngine(p);
      expect(
        () => engine.execute([
          ReplaceSymbols('s', ['a', 'b'], target),
        ]),
        _fails('incompatible_symbol'),
      );
      expect(engine.project, same(p));
    }
  });

  for (final corner in [false, true]) {
    test(
      'new collision with a ${corner ? "corner" : "marker"} rolls back the batch',
      () {
        final p = _pair();
        final project = p.copyWith(
          continuationLinks: const [
            ContinuationLink(id: 'link', label: 'SIGNAL'),
          ],
          pages: [
            p.pages.single.copyWith(
              devices: [p.pages.single.devices.first],
              continuations: [
                if (!corner)
                  const ContinuationMarker(
                    id: 'm',
                    linkId: 'link',
                    position: Vec2(210, 130),
                    direction: PortSide.top,
                  ),
              ],
              corners: [
                if (corner)
                  const ConnectionCorner(
                    id: 'k',
                    position: Vec2(220, 130),
                    orientation: CornerOrientation.bottomRight,
                  ),
              ],
            ),
          ],
        );
        final engine =
            ProjectEngine(project)
              ..execute([const RenameProject('Saved')])
              ..undo();
        final before = engine.project;
        expect(
          () => engine.execute([
            const RenameProject('Uncommitted'),
            ReplaceSymbols('s', ['a'], DeviceKind.motor1TwoLeads),
          ]),
          _fails(corner ? 'ambiguous_port' : 'symbol_overlap'),
        );
        expect(engine.project, same(before));
        expect(engine.canUndo, isFalse);
        expect(engine.canRedo, isTrue);
      },
    );
  }

  test(
    'a wire connected before replacement keeps its explicit endpoints through a batch',
    () {
      final p = _pair(manual: true);
      final project = p.copyWith(pages: [p.pages.single.copyWith(wires: [])]);
      final engine = ProjectEngine(project)..execute([
        AddWire('s', p.pages.single.wires.single),
        ReplaceSymbols('s', ['b'], DeviceKind.lamp),
      ]);
      final wire = engine.project.pages.single.wires.single;
      expect(wire.to, const TerminalRef(deviceId: 'b', portId: 'in'));
      expect(wire.waypoints, p.pages.single.wires.single.waypoints);
      expect(engine.undo(), isTrue);
      expect(engine.project.pages.single.wires, isEmpty);
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'compatible choices use the full selection and exclude unsupported targets',
    () {
      final sheet = _pair().pages.single;
      final choices = symbolReplacements(sheet, ['a', 'b']).map((d) => d.kind);
      expect(choices, contains(DeviceKind.lamp));
      for (final kind in [
        DeviceKind.coil,
        DeviceKind.terminal,
        DeviceKind.termPe,
        DeviceKind.pot,
        DeviceKind.plcIn,
      ]) {
        expect(choices, isNot(contains(kind)));
      }
      expect(symbolReplacements(sheet, ['absent', 'b']), isEmpty);
      expect(symbolReplacements(sheet, []), isEmpty);
      final other = sheet.copyWith(
        devices: [
          sheet.devices.first,
          block('box', const Vec2(100, 300), PortSide.top),
        ],
      );
      expect(symbolReplacements(other, ['box']), isEmpty);
      final mixed =
          replay(_pair(), [
            ReplaceSymbols('s', ['a'], DeviceKind.lamp),
          ]).pages.single;
      expect(
        symbolReplacements(mixed, ['a', 'b']).map((d) => d.kind),
        containsAll([DeviceKind.coil, DeviceKind.lamp]),
      );
    },
  );
  for (final manual in [true, false]) {
    test(
      'replacing two coils keeps terminals, labels and wires in one undo step, manual $manual',
      () {
        final base = _pair(manual: manual);
        expect(SymbolCatalog.usage(base), {DeviceKind.coil: 2});
        final commands = [
          ReplaceSymbols('s', ['b', 'a'], DeviceKind.lamp),
        ];
        final expected = replay(base, commands);
        final engine = ProjectEngine(base)..execute(commands);
        final page = engine.project.pages.single;
        expect(SymbolCatalog.usage(engine.project), {DeviceKind.lamp: 2});
        expect(engine.project.components, base.components);
        expect(
          engine
              .project
              .components
              .first
              .electrical!
              .functions
              .single
              .functionKind,
          SymbolFunction.coil,
        );
        for (final (i, d) in page.devices.indexed) {
          final old = base.pages.single.devices[i];
          expect(d.kind, DeviceKind.lamp);
          expect(d.componentId, old.componentId);
          expect(d.functionId, old.functionId);
          expect(terminalIdFor(d, 'in'), terminalIdFor(old, 'a1'));
          expect(terminalIdFor(d, 'out'), terminalIdFor(old, 'a2'));
        }
        expect(page.devices.last.labels.pins.keys, ['in']);
        expect(
          page.devices.last.labels.pins['in']!.anchor,
          const Vec2(10, -10),
        );
        expect(
          AutoConnect.wires(page).single.joins(
            const TerminalRef(deviceId: 'a', portId: 'out'),
            const TerminalRef(deviceId: 'b', portId: 'in'),
          ),
          isTrue,
        );
        if (manual) {
          expect(page.wires.single.id, 'w');
          expect(
            page.wires.single.waypoints,
            base.pages.single.wires.single.waypoints,
          );
        } else {
          expect(page.wires, isEmpty);
        }
        expect(engine.undo(), isTrue);
        expect(engine.canUndo, isFalse);
        expect(engine.project.pages.single, same(base.pages.single));
        expect(SymbolCatalog.usage(engine.project), {DeviceKind.coil: 2});
        expect(engine.redo(), isTrue);
        expect(
          engine.project.pages.single.toJson(),
          expected.pages.single.toJson(),
        );
      },
    );
  }
  test(
    'a moved terminal retains the automatic connection as one deterministic wire',
    () {
      final base = _pair();
      final result = replay(base, [
        ReplaceSymbols('s', ['b'], DeviceKind.lamp),
        ReplaceSymbols('s', ['b'], DeviceKind.motor1TwoLeads),
      ]);
      final page = result.pages.single;
      expect(
        page.wires.single.joins(
          _a,
          const TerminalRef(deviceId: 'b', portId: '1'),
        ),
        isTrue,
      );
      expect(SheetRouting(page).route(page.wires.single).conflict, isNull);
      expect(AutoConnect.automaticWires(page), isEmpty);
    },
  );
  test(
    'rejects new automatic connections and invalid targets without partial edits',
    () {
      final base = _pair(kind: DeviceKind.plcIn);
      final engine = ProjectEngine(base);
      expect(AutoConnect.wires(base.pages.single), isEmpty);
      expect(
        () => engine.execute([
          ReplaceSymbols('s', ['a'], DeviceKind.plcOut),
        ]),
        _fails('net_merge'),
      );
      expect(
        () => engine.execute([
          ReplaceSymbols('s', ['a', 'b'], DeviceKind.lamp),
        ]),
        _fails('incompatible_symbol'),
      );
      expect(
        () => engine.execute([
          ReplaceSymbols('s', ['a'], DeviceKind.plcIn),
        ]),
        _fails('unchanged_symbol'),
      );
      expect(
        () => engine.execute([
          ReplaceSymbols('s', ['a', 'absent'], DeviceKind.plcAo),
        ]),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => ReplaceSymbols('s', ['a', 'a'], DeviceKind.plcAo),
        _fails('invalid_command'),
      );
      expect(engine.project, same(base));
      expect(engine.canUndo, isFalse);
    },
  );
  test(
    'a missing library symbol is an actionable diagnostic, even when wired',
    () {
      final json = jsonDecode(jsonEncode(_pair(manual: true).toJson()));
      json['pages'][0]['devices'][0]['symbol']['kind'] = 'unlisted';
      json['pages'][0]['devices'][0]['manualPorts'] = ['a1'];
      final project = EcadProject.fromJson(json);
      final error =
          validateProject(
            project,
          ).where((d) => d.severity == DiagnosticSeverity.error).single;
      expect(error.code, 'missing_symbol');
      expect(error.parameters['key'], 'unlisted');
      final resolver = ProjectResolver(project);
      expect(resolver.fullDesignation(project.components.first), '-K1');
      expect(resolver.fullDesignation(project.components.last), '-K2');
      expect(resolver.addressesReady, isFalse);
      expect(error.deviceId, 'a');
      expect(error.sheetId, 's');
      expect(error.position, const Vec2(200, 150));
      expect(error.severity, DiagnosticSeverity.error);
      expect(
        jsonEncode(ProjectReadTools(project).call('validate', {})),
        contains('missing_symbol'),
      );
      expect(() => ProjectEngine(project), _fails('missing_symbol'));
      expect(symbolReplacements(project.pages.single, ['a']), isEmpty);
      expect(jsonEncode(project.toJson()), contains('unlisted'));
    },
  );

  test('drafts protect their wiring and sheet lock during replacement', () {
    final base = _pair(manual: true);
    const draft = SheetProfile(
      id: 'draft',
      name: 'Draft',
      base: SheetType.multiLine,
      analysed: false,
    );
    final sheet = base.pages.single.copyWith(profileId: draft.id);
    final project = base.copyWith(sheetProfiles: [draft], pages: [sheet]);
    final engine = ProjectEngine(project);
    final replace = ReplaceSymbols('s', ['b'], DeviceKind.motor1TwoLeads);
    expect(
      () => engine.execute([UpdateSheet(sheet.copyWith(wires: [])), replace]),
      _fails('net_split'),
    );
    expect(engine.project, same(project));
    engine.execute([replace]);
    final current = engine.project;
    expect(ConnectivityIndex.build(current).wires, isEmpty);
    expect(
      ConnectivityIndex.forEditing(current).wires.single.to,
      const TerminalRef(deviceId: 'b', portId: '1'),
    );
    engine.undo();
    engine.execute([const SetSheetLocked('s', true)]);
    final locked = engine.project;
    expect(() => engine.execute([replace]), _fails('locked_sheet'));
    expect(engine.project, same(locked));
  });

  test('a manual lead follows a renamed port on a mirrored symbol', () {
    final base = _pair(manual: true);
    final original = base.pages.single;
    final sheet = original.copyWith(
      devices: [
        original.devices.first,
        original.devices.last.copyWith(mirrored: true, isMainFunction: true),
      ],
    );
    final project = base.copyWith(pages: [sheet]);
    final result = replay(project, [
      ReplaceSymbols('s', ['b'], DeviceKind.motor1TwoLeads),
    ]);
    final page = result.pages.single;
    final d = page.devices.last;
    expect(d.mirrored, isTrue);
    expect(d.isMainFunction, isTrue);
    expect(d.position, sheet.devices.last.position);
    final wire = page.wires.single;
    expect(wire.id, 'w');
    expect(wire.to, const TerminalRef(deviceId: 'b', portId: '1'));
    final route = SheetRouting(page).route(wire);
    expect(route.conflict, isNull);
    expect(route.points.last, worldPortPosition(d, '1'));
    expect(wire.waypoints, [const Vec2(200, 300), const Vec2(410, 300)]);
  });

  test('a rotated reference changes independently of its main occurrence', () {
    final base = _pair();
    final device = base.pages.single.devices.first.copyWith(
      id: 'ref',
      mode: OccurrenceMode.reference,
      rotation: 90,
      mirrored: true,
    );
    final other = Sheet(
      id: 'other',
      number: '2',
      name: 'Test',
      devices: [device],
    );
    final project = base.copyWith(pages: [...base.pages, other]);
    final changed = replay(project, [
      ReplaceSymbols('other', ['ref'], DeviceKind.contactNo),
    ]);
    final reference = changed.pages.last.devices.single;
    expect(reference.mode, OccurrenceMode.reference);
    expect(reference.rotation, 90);
    expect(reference.mirrored, isTrue);
    expect(reference.kind, DeviceKind.contactNo);
    expect(reference.componentId, device.componentId);
    expect(reference.functionId, device.functionId);
    expect(changed.pages.first, same(base.pages.first));
    expect(SymbolCatalog.usage(project), {DeviceKind.coil: 3});
    expect(SymbolCatalog.usage(changed), {
      DeviceKind.coil: 2,
      DeviceKind.contactNo: 1,
    });
  });

  test(
    'replacement cannot turn an ordinary occurrence into a net marker or a terminal',
    () {
      final engine = ProjectEngine(_pair());
      for (final kind in [
        DeviceKind.termPe,
        DeviceKind.terminal,
        DeviceKind.pot,
        DeviceKind.intr,
        DeviceKind.plugPair,
      ]) {
        expect(
          () => engine.execute([
            ReplaceSymbols('s', ['a'], kind),
          ]),
          _fails('incompatible_symbol'),
        );
      }
      expect(
        () => ReplaceSymbols('s', [], DeviceKind.lamp),
        _fails('invalid_command'),
      );
      expect(engine.canUndo, isFalse);
    },
  );

  test('reject a larger symbol obstructing an unrelated anchored run', () {
    final devices = [
      syntheticDevice(
        id: 'top',
        kind: DeviceKind.coil,
        position: const Vec2(200, 100),
      ),
      syntheticDevice(
        id: 'bottom',
        kind: DeviceKind.coil,
        position: const Vec2(200, 500),
      ),
      syntheticDevice(
        id: 'middle',
        kind: DeviceKind.coil,
        position: const Vec2(210, 300),
      ),
    ];
    final wire = Wire(
      id: 'w',
      from: const TerminalRef(deviceId: 'top', portId: 'a2'),
      to: const TerminalRef(deviceId: 'bottom', portId: 'a1'),
      waypoints: const [Vec2(200, 300)],
    );
    final sheet = Sheet(
      id: 's',
      name: 'Test',
      number: '1',
      devices: devices,
      wires: [wire],
    );
    final project = syntheticProject(id: 'p', name: 'Test', pages: [sheet]);
    expect(SheetRouting(sheet).route(wire).conflict, isNull);
    final engine = ProjectEngine(project);
    expect(
      () => engine.execute([
        ReplaceSymbols('s', ['middle'], DeviceKind.motor1TwoLeads),
      ]),
      _fails('no_route'),
    );
    expect(engine.project, same(project));
    expect(engine.canUndo, isFalse);
  });

  test('library usage separates potential presets, custom names and earth', () {
    final base = terminalProject(const {'a': Vec2(200, 150)});
    final project = base.copyWith(
      continuationLinks: const [
        ContinuationLink(id: 'ground', label: 'PE'),
        ContinuationLink(id: 'custom', label: 'SIGNAL'),
      ],
      pages: [
        base.pages.single.copyWith(
          continuations: const [
            ContinuationMarker(
              id: 'potential',
              linkId: 'ground',
              position: Vec2(400, 200),
              glyph: ContinuationGlyph.potential,
            ),
            ContinuationMarker(
              id: 'earth',
              linkId: 'ground',
              position: Vec2(500, 200),
              glyph: ContinuationGlyph.earth,
            ),
            ContinuationMarker(
              id: 'custom-potential',
              linkId: 'custom',
              position: Vec2(600, 200),
              glyph: ContinuationGlyph.potential,
            ),
            ContinuationMarker(
              id: 'arrow',
              linkId: 'custom',
              position: Vec2(700, 200),
            ),
          ],
        ),
      ],
    );
    requireValidProject(project);
    expect(SymbolCatalog.usage(project), {
      DeviceKind.terminal: 1,
      DeviceKind.potPe: 1,
      DeviceKind.earth: 1,
      DeviceKind.pot: 1,
      DeviceKind.intr: 1,
    });
  });

  test('missing symbol on an electrical function identifies the component', () {
    final json = jsonDecode(jsonEncode(_pair().toJson()));
    json['components'][0]['electrical']['functions'][0]['symbolName'] =
        'unlisted';
    final project = EcadProject.fromJson(json);
    final error =
        validateProject(
          project,
        ).where((e) => e.code == 'missing_symbol').single;
    expect(error.componentId, 'ca');
    expect(
      error.functionId,
      json['components'][0]['electrical']['functions'][0]['id'],
    );
    expect(error.toJson()['functionId'], error.functionId);
    expect(error.parameters['key'], 'unlisted');
    expect(() => ProjectEngine(project), _fails('missing_symbol'));
    final functions = json['components'][0]['electrical']['functions'] as List;
    functions.add({...functions.first as Map, 'id': 'another'});
    final damaged = EcadProject.fromJson(json);
    final diagnostics = validateProject(
      damaged,
    ).where((d) => d.code == 'missing_symbol');
    expect(diagnostics.map((d) => d.functionId), [error.functionId, 'another']);
    final inspection = ProjectEngine(damaged, allowMissingSymbols: true);
    expect(inspection.readOnly, isTrue);
    expect(
      () => inspection.execute([const RenameProject('Rejected')]),
      _fails('missing_symbol'),
    );
    expect(
      () =>
          ProjectEngine(damaged.copyWith(name: ''), allowMissingSymbols: true),
      throwsA(isA<EcadException>()),
    );
  });
  test(
    'command input accepts a compatible target but rejects arbitrary scale',
    () {
      final input = {
        'type': 'replaceSymbols',
        'sheetId': 's',
        'ids': ['a'],
        'kind': 'lamp',
      };
      expect(() => decodeCommands([input]), throwsA(isA<EcadException>()));
      input['wirePrefix'] = 'routed';
      final command = decodeCommands([input]).single;
      final batch = [
        {...input, 'kind': 'motor1TwoLeads'},
      ];
      final first = replay(_pair(), decodeCommands(batch));
      expect(first.pages.single.wires.single.id, startsWith('routed-'));
      final base = _pair();
      expect(
        replay(base, decodeCommands(batch)).toJson(),
        replay(base, decodeCommands(batch)).toJson(),
      );
      expect(
        replay(_pair(), [command]).pages.single.devices.first.kind,
        DeviceKind.lamp,
      );
      expect(
        () => decodeCommands([
          {...input, 'scale': 2},
        ]),
        throwsA(isA<EcadException>()),
      );
    },
  );
}
