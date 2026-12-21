// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

EcadProject _blocks({bool automatic = false}) {
  Device device(String id, double x, PortSide side) => block(
    id,
    Vec2(x, 300),
    side,
  ).copyWith(
    symbol: PortBlockSpec(
      width: 100,
      height: 160,
      ports: [
        for (var i = 1; i <= 3; i++)
          BlockPort(
            id: 'p$i',
            terminalId: '${id}_$i',
            fraction: i / 4,
            side: side,
            labelSide: PortSide.top,
          ),
      ],
    ),
    labels: DeviceLabels(pins: const {'p3': PinLabel(anchor: Vec2(25, 30))}),
    manualPorts: ManualPorts(['p2']),
  );
  return syntheticProject(
    id: 'project',
    name: 'Blocks',
    pages: [
      Sheet(
        id: 'sheet',
        name: 'Circuit',
        number: '1',
        devices: [
          device('A1', 200, PortSide.right),
          device('A2', 600, PortSide.left),
        ],
        wires: [
          if (!automatic)
            for (final id in ['p1', 'p3'])
              Wire(
                id: 'w$id',
                from: TerminalRef(deviceId: 'A1', portId: id),
                to: TerminalRef(deviceId: 'A2', portId: id),
              ),
        ],
      ),
    ],
  );
}

EcadProject _reopen(EcadProject project) =>
    EcadProject.fromJson(jsonDecode(jsonEncode(project)));

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('a locked symbol protects its printed subtitle, not a masked name', () {
    final demo = DemoProject.create();
    final original = demo.copyWith(
      pages: [demo.pages.first.copyWith(locked: true), ...demo.pages.skip(1)],
    );
    final engine = ProjectEngine(original);
    final piece = original.components.first, model = piece.electrical!;
    engine.execute([
      UpdateComponent(
        piece.copyWith(
          electrical: model.copyWith(
            functions: [
              model.functions.first.copyWith(name: 'New coil name'),
              ...model.functions.skip(1),
            ],
          ),
        ),
      ),
    ]);
    final saved = engine.project;
    expect(
      () => engine.execute([
        UpdateArticle(original.articles.first.copyWith(specification: '')),
      ]),
      _fails('locked_sheet'),
    );
    expect(engine.project, same(saved));
  });

  test('hiding the pin label still leaves the address inside a symbol', () {
    final seed = createBuiltinComponent(
      componentId: 'plc',
      deviceId: 'input',
      kind: DeviceKind.plcIn,
      designation: '-A1',
      position: const Vec2(200, 200),
    );
    final d = seed.device.editPinLabel('io', (p) => p.copyWith(hidden: true));
    final project = EcadProject(
      id: 'project',
      name: 'Address',
      components: [seed.component],
      pages: [
        Sheet(
          id: 'sheet',
          name: 'PLC',
          number: '1',
          locked: true,
          devices: [d],
        ),
      ],
    );
    final engine = ProjectEngine(project);
    final resolver = ProjectResolver(project);
    expect(resolver.pinLabels(d), isEmpty);
    expect(resolver.embeddedAddress(d), 'I0.0');
    final model = seed.component.electrical!;
    expect(
      () => engine.execute([
        UpdateComponent(
          seed.component.copyWith(
            electrical: model.copyWith(
              terminals: [model.terminals.single.copyWith(designation: 'I7.3')],
            ),
          ),
        ),
      ]),
      _fails('locked_sheet'),
    );
    expect(engine.project, same(project));
  });

  for (final mode in OccurrenceMode.values) {
    test('a locked $mode block protects only its displayed terminals', () {
      final seed = _blocks();
      final device = seed.pages.single.devices.first;
      final block = device.symbol as PortBlockSpec;
      final locked = Sheet(
        id: 'locked',
        name: 'Other view',
        number: '2',
        locked: true,
        devices: [
          device.copyWith(
            id: 'copy',
            mode: mode,
            symbol: block.copyWith(ports: [block.ports.first]),
            manualPorts: ManualPorts([]),
            labels: const DeviceLabels.automatic(),
          ),
        ],
      );
      final original = seed.copyWith(pages: [...seed.pages, locked]);
      final engine = ProjectEngine(original);
      UpdateComponent change(String id, {String? name, String? signal}) {
        final piece = engine.project.componentById(device.componentId)!;
        final model = piece.electrical!;
        return UpdateComponent(
          piece.copyWith(
            electrical: model.copyWith(
              terminals: [
                for (final t in model.terminals)
                  t.id == id
                      ? t.copyWith(designation: name, signal: signal)
                      : t,
              ],
            ),
          ),
        );
      }

      for (final edit in [
        change('A1_1', name: 'X'),
        change('A1_1', signal: '24V'),
      ]) {
        expect(
          () => engine.execute([
            edit,
            UpdateDevice(
              'sheet',
              device.copyWith(symbol: block.copyWith(width: 120)),
            ),
          ]),
          _fails('locked_sheet'),
        );
        expect(engine.project, same(original));
        expect(engine.undoHistory, isEmpty);
      }
      engine.execute([change('A1_2', name: 'Y')]);
      expect(engine.project.sheetById('locked'), same(locked));
      engine.execute([const SetSheetLocked('locked', false)]);
      engine.execute([change('A1_1', name: 'X')]);
      expect(
        ProjectResolver(
          engine.project,
        ).ports(locked.devices.single).single.label,
        'X',
      );
      expect(engine.undo(), isTrue);
      expect(
        ProjectResolver(
          engine.project,
        ).ports(locked.devices.single).single.label,
        isNot('X'),
      );
    });
  }

  test(
    'functions use definition order, exact terminals and all drawing modes',
    () {
      final demo = DemoProject.create();
      final piece = demo.components.first;
      final model = piece.electrical!;
      final coil = model.functions.first;
      final free = coil.copyWith(
        id: 'free',
        terminalIds: coil.terminalIds.reversed.toList(),
      );
      final project = demo.copyWith(
        components: [
          piece.copyWith(
            electrical: model.copyWith(
              functions: [coil, free, model.functions.last],
            ),
          ),
          ...demo.components.skip(1),
        ],
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
        pages: [
          demo.pages.first.copyWith(profileId: 'draft'),
          ...demo.pages.skip(1),
        ],
      );
      final reads = ProjectQueries(_reopen(project));
      final all = reads.functions(piece.id).items;
      expect(
        all.map(
          (u) => (u.function.id, u.wiringOccurrences, u.referenceOccurrences),
        ),
        [('function_coil', 1, 1), ('free', 0, 0), ('function_contact', 1, 0)],
      );
      expect(all[1].function.name, all.first.function.name);
      expect(all[1].function.terminalIds, ['terminal_a2', 'terminal_a1']);
      expect(reads.functions(piece.id, represented: false).items, [all[1]]);
      final page = reads.functions(
        piece.id,
        represented: true,
        window: const QueryWindow(limit: 1),
      );
      expect(page.items, [all.first]);
      expect(page.nextOffset, 1);
      final next = reads.functions(
        piece.id,
        represented: true,
        window: const QueryWindow(offset: 1, limit: 1),
      );
      expect(next.items, [all.last]);
      expect(next.nextOffset, isNull);
      expect(reads.functions('missing').items, isEmpty);
      expect(reads.functions('material_run').items, isEmpty);
    },
  );

  test(
    'a reference counts until the last view is removed, including undo and redo',
    () {
      final engine = ProjectEngine(DemoProject.create());
      final reads = ProjectQueries(engine.project);
      const component = 'component_relay';
      List<FunctionUse> free() =>
          reads
              .updated(engine.project)
              .functions(component, represented: false)
              .items;
      expect(free(), isEmpty);
      engine.execute([
        DeleteDevices('sheet_control', {'dev_coil'}),
      ]);
      final remaining =
          reads
              .updated(engine.project)
              .functions(component, represented: true)
              .items
              .first;
      expect(remaining.function.id, 'function_coil');
      expect(remaining.wiringOccurrences, 0);
      expect(remaining.referenceOccurrences, 1);
      expect(free(), isEmpty);
      engine.execute([
        DeleteDevices('sheet_contact', {'dev_reference'}),
      ]);
      expect(free().single.function.id, 'function_coil');
      expect(engine.undo(), isTrue);
      expect(free(), isEmpty);
      expect(engine.redo(), isTrue);
      expect(free().single.function.id, 'function_coil');
      expect(reads.functions(component, represented: false).items, isEmpty);
    },
  );

  test(
    'new terminals continue the highest numeric suffix within the size limit',
    () {
      final next = ElectricalModel.nextTerminalDesignation;
      expect(next([]), '1');
      expect(next(['1', '2', 'L']), '3');
      expect(next(['X9', 'PE', '1', '+24V']), 'X10');
      expect(next(['1.9', '2']), '1.10');
      expect(next(['13', 'X3']), '14');
      expect(next(['1', '9' * 64]), '2');
      expect(next(['X9007199254740999']), 'X9007199254741000');
    },
  );

  test(
    'a new port fits the largest unused gap without redistributing the rest',
    () {
      expect(PortBlockSpec.freeFraction([]), .5);
      expect(PortBlockSpec.freeFraction([.75, .25, .75]), .5);
      expect(PortBlockSpec.freeFraction([.5, .25]), .75);
      expect(PortBlockSpec.freeFraction([double.nan, -.2, 1, .5]), .25);
    },
  );

  for (final automatic in [false, true]) {
    test(
      'terminal, function and port order do not change wiring (automatic $automatic)',
      () {
        final original = _blocks(automatic: automatic);
        final engine = ProjectEngine(original);
        final device = original.pages.single.devices.first;
        final piece = original.components.first;
        final model = piece.electrical!;
        final function = model.functions.single;
        final spec = device.symbol as PortBlockSpec;
        final originalIndex = ConnectivityIndex.build(original);
        final reads = ProjectQueries(original);
        final nets =
            reads
                .terminals(piece.id)
                .items
                .map((t) => t.netId)
                .nonNulls
                .toSet();
        expect(nets, hasLength(2));
        engine.execute([
          UpdateComponent(
            piece.copyWith(
              electrical: model.copyWith(
                terminals: [
                  for (final t in model.terminals.reversed)
                    t.id == 'A1_3' ? t.copyWith(signal: 'IN') : t,
                ],
                functions: [
                  function.copyWith(
                    terminalIds: function.terminalIds.reversed.toList(),
                  ),
                ],
              ),
            ),
          ),
          UpdateDevice(
            'sheet',
            device.copyWith(
              symbol: spec.copyWith(ports: spec.ports.reversed.toList()),
            ),
          ),
        ]);
        void check(EcadProject project) {
          final index = ConnectivityIndex.build(project);
          expect(index.portNodes, originalIndex.portNodes);
          final q = ProjectQueries(project);
          for (final net in nets) {
            expect(q.netTerminals(net).items, reads.netTerminals(net).items);
            expect(q.netWires(net).items, reads.netWires(net).items);
          }
          final current = project.pages.single.devices.first;
          expect(current.manualPorts.ids, {'p2'});
          expect(current.labels.pins['p3']!.anchor, const Vec2(25, 30));
          final port = ProjectResolver(project).port(current, 'p3')!;
          expect(port.node.terminalId, 'A1_3');
          expect(port.signal, 'IN');
          expect(port.geometry.point, const Vec2(250, 340));
        }

        check(_reopen(engine.project));
        expect(engine.undo(), isTrue);
        expect(engine.project.sameContent(original), isTrue);
        expect(engine.redo(), isTrue);
        check(engine.project);
      },
    );
  }

  test(
    'removing a middle port keeps both surviving endpoints and the terminal list',
    () {
      final project = _blocks();
      final engine = ProjectEngine(project);
      final original = project.pages.single;
      final device = original.devices.first;
      final block = device.symbol as PortBlockSpec;
      final nodes = ConnectivityIndex.build(project).portNodes;
      engine.execute([
        UpdateDevice(
          original.id,
          device.copyWith(
            symbol: block.copyWith(
              ports: [block.ports.first, block.ports.last],
            ),
            manualPorts: const ManualPorts.none(),
          ),
        ),
      ]);
      final saved = _reopen(engine.project);
      final index = ConnectivityIndex.build(saved);
      expect(saved.components.first.electrical!.functions.single.terminalIds, [
        'A1_1',
        'A1_2',
        'A1_3',
      ]);
      expect(
        index.portNodes,
        isNot(contains(const TerminalRef(deviceId: 'A1', portId: 'p2'))),
      );
      for (final wire in saved.pages.single.wires) {
        expect(index.portNodes[wire.from], nodes[wire.from]);
        expect(index.portNodes[wire.to], nodes[wire.to]);
      }
      expect(index.wires, hasLength(2));
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(project), isTrue);
    },
  );

  test('a second view can expose a subset without changing the piece', () {
    final project = _blocks();
    final device = project.pages.single.devices.first;
    final block = device.symbol as PortBlockSpec;
    final view = device.copyWith(
      id: 'view',
      mode: OccurrenceMode.reference,
      manualPorts: const ManualPorts.none(),
      symbol: block.copyWith(ports: [block.ports.last]),
    );
    final engine = ProjectEngine(project);
    engine.execute([
      AddSheet(Sheet(id: 'other', name: 'View', number: '2', devices: [view])),
    ]);
    final saved = _reopen(engine.project);
    expect(buildBom(saved).components.length, 2);
    final q = ProjectQueries(saved);
    expect(q.occurrences(device.componentId).items.length, 2);
    expect(q.terminals(device.componentId).items.length, 3);
    expect(
      q.ports(device.componentId).items.map((r) => r.ref.deviceId).toSet(),
      {device.id},
    );
    final port =
        ProjectResolver(saved).ports(saved.pages.last.devices.single).single;
    expect(port.connectable, isFalse);
    expect(port.label, 'p3');
    expect(port.node, const ElectricalNode.terminal('component_A1', 'A1_3'));
    final unknown = view.copyWith(
      symbol: block.copyWith(
        ports: [block.ports.last.copyWith(terminalId: 'A2_3')],
      ),
    );
    expect(
      () => engine.execute([UpdateDevice('other', unknown)]),
      _fails('invalid_port_binding'),
    );
    engine.undo();
    expect(engine.project.sameContent(project), isTrue);
  });

  test(
    'resizing follows the edge and refuses an overlap as one transaction',
    () {
      final project = _blocks();
      final device = project.pages.single.devices.first;
      final block = device.symbol as PortBlockSpec;
      final engine = ProjectEngine(project);
      UpdateDevice resize(double width) => UpdateDevice(
        'sheet',
        device.copyWith(symbol: block.copyWith(width: width)),
      );
      engine.execute([resize(160)]);
      final sheet = engine.project.pages.single;
      for (final wire in sheet.wires) {
        final port = wire.from as TerminalRef;
        expect(SheetRouting(sheet).ports[port]!.point.x, 280);
        expect(wire.to, TerminalRef(deviceId: 'A2', portId: port.portId));
      }
      engine.undo();
      final before = engine.project;
      expect(
        () => engine.execute([const RenameProject('Discard'), resize(800)]),
        _fails('symbol_overlap'),
      );
      expect(engine.project, same(before));
      expect(engine.redo(), isTrue);
      expect(engine.project.pages.single.toJson(), sheet.toJson());
    },
  );

  test('copies have their own terminals and keep the original port IDs', () {
    final project = _blocks();
    final sheet = project.pages.single;
    final selection = SchematicSelection.capture(project, sheet, {'A1', 'A2'});
    final copy =
        selection.prepareCopy(project, sheet, sameDocument: true).preview;
    requireValidProject(copy);
    final resolver = ProjectResolver(copy);
    for (final d in copy.pages.single.devices) {
      final piece = copy.componentById(d.componentId)!;
      expect(project.componentById(piece.id), isNull);
      final function = piece.electrical!.functionById(d.functionId)!;
      expect(
        resolver.ports(d).map((p) => p.node.terminalId),
        function.terminalIds,
      );
      expect(
        function.terminalIds.toSet().intersection({
          'A1_1',
          'A2_1',
          'A1_2',
          'A2_2',
          'A1_3',
          'A2_3',
        }),
        isEmpty,
      );
      expect(resolver.ports(d).map((p) => p.ref.portId), ['p1', 'p2', 'p3']);
    }
    final index = ConnectivityIndex.build(copy);
    expect(index.wires, hasLength(2));
    for (final wire in index.wires) {
      expect(
        index.portNodes[wire.from]!.componentId,
        copy.pages.single.devices.first.componentId,
      );
      expect(
        index.portNodes[wire.to]!.componentId,
        copy.pages.single.devices.last.componentId,
      );
    }
  });

  test(
    'port diagnostics distinguish an invalid ID, an edge and a repeated terminal',
    () {
      final project = _blocks();
      final sheet = project.pages.single;
      final device = sheet.devices.first;
      final block = device.symbol as PortBlockSpec;
      final pin = block.ports.first;
      final piece = project.components.first;
      final model = piece.electrical!;
      final bad = project.copyWith(
        components: [
          piece.copyWith(
            electrical: model.copyWith(
              terminals: [
                ...model.terminals,
                const ComponentTerminal(id: 'same', designation: ' P1 '),
              ],
            ),
          ),
          project.components.last,
        ],
        pages: [
          sheet.copyWith(
            devices: [
              device.copyWith(
                manualPorts: ManualPorts(['absent']),
                symbol: block.copyWith(
                  ports: [
                    ...block.ports,
                    pin.copyWith(id: 'repeated'),
                    pin.copyWith(id: 'edge', fraction: 0),
                    pin.copyWith(id: 'bad id', fraction: .9),
                  ],
                ),
              ),
              sheet.devices.last,
            ],
          ),
        ],
      );
      final issues =
          validateProject(
            bad,
          ).where((d) => d.severity == DiagnosticSeverity.error).toList();
      expect(issues.map((d) => d.parameters), [
        {'designation': 'P1', 'firstTerminalId': 'A1_1', 'terminalId': 'same'},
        {'terminalId': 'A1_1', 'firstPortId': 'p1', 'portId': 'repeated'},
        {'portId': 'edge'},
        {'portId': 'bad id'},
        {'portId': 'absent'},
      ]);
      for (final d in issues) {
        expect(d.componentId, piece.id);
        if (d.deviceId != null) expect(d.functionId, device.functionId);
        for (final lang in ['cs', 'en']) {
          for (final v in d.parameters.values) {
            expect(d.text.render(lang), contains(v.toString()));
          }
        }
      }
      final output = ProjectReadTools(bad).call('validate')['items'] as List;
      expect(
        output
            .where((d) => d['severity'] == 'error')
            .map((d) => d['parameters']),
        issues.map((d) => d.parameters),
      );
    },
  );
}
