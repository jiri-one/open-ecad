// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/occurrence_dialog.dart';
import 'package:open_ecad/widgets/unplaced_functions.dart';

import 'tooltip_finder.dart';

class _MemoryPersistence extends ProjectPersistence {
  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async => 'memory';
}

EditorController _controller(EcadProject project) {
  final app = EditorController(
    initialProject: project,
    persistence: _MemoryPersistence(),
  );
  addTearDown(app.dispose);
  return app;
}

EcadProject _assembly({bool childFirst = false}) {
  final parent = createBuiltinComponent(
    componentId: 'parent',
    deviceId: 'parent-symbol',
    kind: DeviceKind.coil,
    designation: '-K1',
    position: const Vec2(200, 200),
  );
  final child = createBuiltinComponent(
    componentId: 'child',
    deviceId: 'child-symbol',
    kind: DeviceKind.coil,
    designation: '-K2',
    position: const Vec2(400, 200),
  );
  return EcadProject(
    id: 'project',
    name: 'Synthetic assembly',
    components: [
      parent.component,
      child.component.copyWith(
        procurement: const Procurement(
          source: ProcurementSource.included,
          includedInComponentId: 'parent',
        ),
      ),
    ],
    pages: [
      Sheet(
        id: 'sheet',
        name: 'Assembly',
        number: '01',
        devices:
            childFirst
                ? [child.device, parent.device]
                : [parent.device, child.device],
      ),
    ],
  );
}

EcadProject _sharedTerminalProject({String designation = 'OLD'}) => EcadProject(
  id: 'project',
  name: 'Synthetic shared electrical terminal',
  components: [
    Component(
      id: 'component',
      designation: '-A1',
      electrical: ElectricalModel(
        terminals: [
          ComponentTerminal(id: 'terminal', designation: designation),
        ],
        functions: [
          ComponentFunction(
            id: 'function',
            name: 'Block',
            terminalIds: ['terminal'],
          ),
        ],
      ),
    ),
  ],
  pages: [
    Sheet(
      id: 'sheet',
      name: 'Ports',
      number: '01',
      devices: [
        Device(
          id: 'device',
          componentId: 'component',
          functionId: 'function',
          position: const Vec2(200, 200),
          symbol: PortBlockSpec(
            width: 80,
            height: 60,
            ports: const [
              BlockPort(
                id: 'left',
                terminalId: 'terminal',
                side: PortSide.left,
                fraction: .5,
              ),
              BlockPort(
                id: 'right',
                terminalId: 'terminal',
                side: PortSide.right,
                fraction: .5,
              ),
            ],
          ),
        ),
      ],
      continuations: const [
        ContinuationMarker(
          id: 'marker',
          linkId: 'link',
          position: Vec2(40, 200),
        ),
      ],
      wires: [
        Wire(
          id: 'wire',
          from: const ContinuationRef(markerId: 'marker'),
          to: const TerminalRef(deviceId: 'device', portId: 'left'),
        ),
      ],
    ),
  ],
  continuationLinks: const [ContinuationLink(id: 'link', label: 'SIGNAL')],
);

EcadProject _poles({bool join = false, bool lock = false}) {
  const ids = ['a', 'b', 'c', 'd'];
  final device = Device(
    id: 'block',
    componentId: 'piece',
    functionId: 'function',
    position: const Vec2(400, 300),
    symbol: PortBlockSpec(
      width: 100,
      height: 140,
      ports: [
        for (final id in join ? ['d', 'a', 'b', 'c'] : ids)
          BlockPort(
            id: id,
            terminalId: 'pin_$id',
            side: PortSide.left,
            fraction: join && id == 'd' ? .25 : .5,
          ),
      ],
    ),
    labels: DeviceLabels(pins: const {'a': PinLabel(anchor: Vec2(-120, -30))}),
  );
  return EcadProject(
    id: 'p',
    name: 'Poles',
    components: [
      Component(
        id: 'piece',
        designation: '-A2',
        electrical: ElectricalModel(
          terminals: [
            for (final (i, id) in ids.indexed)
              ComponentTerminal(id: 'pin_$id', designation: '${i + 1}'),
          ],
          functions: [
            ComponentFunction(
              id: 'function',
              name: 'Block',
              terminalIds: [for (final id in ids) 'pin_$id'],
            ),
          ],
        ),
      ),
    ],
    pages: [
      Sheet(id: 'editable', number: '1', name: 'First', devices: [device]),
      if (lock)
        Sheet(
          id: 'locked',
          number: '2',
          name: 'Second',
          locked: true,
          devices: [
            device.copyWith(
              id: 'copy',
              mode: OccurrenceMode.reference,
              labels: DeviceLabels(pins: const {'a': PinLabel(hidden: true)}),
            ),
          ],
        ),
    ],
  );
}

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

EcadProject _labelledBlock() {
  final project = _sharedTerminalProject();
  final sheet = project.pages.single;
  final device = sheet.devices.single;
  final block = device.symbol as PortBlockSpec;
  return project.copyWith(
    pages: [
      sheet.copyWith(
        devices: [
          device.copyWith(
            symbol: block.copyWith(
              ports: [
                block.ports.first.copyWith(labelSide: PortSide.top),
                block.ports.last.copyWith(labelSide: PortSide.bottom),
              ],
            ),
            manualPorts: ManualPorts(['left', 'right']),
            labels: DeviceLabels(
              pins: const {
                'left': PinLabel(anchor: Vec2(-35, -20)),
                'right': PinLabel(side: PortSide.bottom),
              },
            ),
          ),
        ],
      ),
    ],
  );
}

Future<void> _openEditor(
  WidgetTester tester,
  EditorController app, {
  bool addOccurrence = false,
}) async {
  tester.view.physicalSize = const Size(1500, 1500);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder:
              (context) => TextButton(
                onPressed:
                    () =>
                        addOccurrence
                            ? showOccurrenceDialog(
                              context,
                              app,
                              component: app.project.components.single,
                            )
                            : editPorts(context, app, app.sheet.devices.first),
                child: const Text('Open'),
              ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  await tester.tap(find.text('Uložit'));
  await tester.pumpAndSettle();
  expect(find.text('Funkce a skutečné vývody'), findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'a block cutout cannot grow terminals and moving a row retains its port identity',
    (tester) async {
      final p = _poles();
      final app = _controller(p);
      final piece = p.components.single;
      expect(
        app.addOccurrence(
          piece,
          functionId: 'function',
          blockTerminals: {'pin_a', 'pin_d'},
          position: const Vec2(700, 300),
        ),
        isTrue,
        reason: app.status,
      );
      final cut = app.sheet.devices.last;
      final original = (cut.symbol as PortBlockSpec).ports;
      expect(original.map((p) => p.terminalId), ['pin_a', 'pin_d']);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => editPorts(context, app, cut),
                    child: const Text('Open'),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.addTerminalPort), findsNothing);
      expect(find.text(l10n.blockCutoutHint), findsOneWidget);
      final down = findTooltip(l10n.movePortLater).first;
      await tester.ensureVisible(down);
      await tester.tap(down);
      await tester.pumpAndSettle();
      await _save(tester);
      final ports = (app.sheet.devices.last.symbol as PortBlockSpec).ports;
      expect(
        ports.map((p) => (p.id, p.terminalId)),
        original.reversed.map((p) => (p.id, p.terminalId)),
      );
      expect(app.project.components.single.electrical!.terminals, hasLength(4));
      app.undo();
      expect(app.sheet.devices.last, same(cut));
    },
  );
  testWidgets(
    'unplaced functions offer the catalog symbol without positional guesses',
    (tester) async {
      final p = _assembly();
      final app = _controller(
        p.copyWith(pages: [p.pages.first.copyWith(devices: [])]),
      );
      final piece = app.project.components.first,
          f = piece.electrical!.functions.single;
      expect(
        app.addOccurrence(piece, functionId: f.id, kind: DeviceKind.lamp),
        isFalse,
      );
      expect(app.sheet.devices, isEmpty);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => showUnplacedFunctions(context, app),
                    child: const Text('Open'),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.withoutWiringImage), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('unplaced-${f.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, l10n.apply));
      await tester.pumpAndSettle();
      expect(app.sheet.devices.single.kind, DeviceKind.coil);
      expect(app.sheet.devices.single.functionId, f.id);
      expect(app.resolver.unplacedFunctions().single.component.id, 'child');
    },
  );

  for (final join in [false, true]) {
    testWidgets(
      'a shared label stays at its point when a port ${join ? "joins" : "leaves"}',
      (tester) async {
        final original = _poles(join: join);
        final app = _controller(original);
        final center =
            layoutPortAnnotations(
              app.resolver,
              app.sheet.devices.single,
            ).singleWhere((l) => l.manual).bounds.center;
        await _openEditor(tester, app);
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('a')),
            matching: findTooltip(l10n.removePort),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          _field(l10n.edgeFraction01).first,
          join ? '0,5' : '0,75',
        );
        await _save(tester);
        final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
        final block = saved.pages.single.devices.single;
        final labels = layoutPortAnnotations(ProjectResolver(saved), block);
        final manual = labels.singleWhere((l) => l.manual);
        expect(manual.bounds.center, center);
        expect(manual.text, join ? '4/2/3' : '3/4');
        expect(block.labels.pins.keys, [join ? 'd' : 'c']);
        if (!join) expect(labels.singleWhere((l) => !l.manual).text, '2');
        expect(app.undoHistory, hasLength(1));
        app.undo();
        expect(app.project.sameContent(original), isTrue);
        app.redo();
        expect(app.project.sameContent(saved), isTrue);
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets(
    'a locked copy protects exported text and permits hidden pin changes',
    (tester) async {
      final original = _poles(lock: true);
      final app = _controller(original);
      String export() =>
          ProjectExportService().svg(app.project, sheetId: 'locked');
      final before = export();
      expect(before, contains('· Block</text>'));
      await _openEditor(tester, app);
      await tester.enterText(_field(l10n.functionName), 'Renamed');
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
      expect(find.text(Msg.lockedSheetPrint('2').render()), findsOneWidget);
      expect(app.project, same(original));
      expect(app.undoHistory, isEmpty);
      expect(export(), before);
      await tester.enterText(_field(l10n.functionName), 'Block');
      await tester.enterText(_field(l10n.terminalLabel).at(1), 'NEW');
      await tester.enterText(_field(l10n.signalLabel).first, '24V');
      await _save(tester);
      final copy = app.project.pages.last.devices.single;
      expect(app.resolver.port(copy, 'b')!.label, 'NEW');
      expect(app.resolver.port(copy, 'a')!.signal, '24V');
      expect(layoutPortAnnotations(app.resolver, copy), isEmpty);
      expect(export(), before);
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(original), isTrue);
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('choose an existing function by usage and place its block once', (
    tester,
  ) async {
    final project = _sharedTerminalProject();
    final piece = project.components.single;
    final model = piece.electrical!;
    final extra = model.functions.single.copyWith(id: 'free');
    final app = _controller(
      project.copyWith(
        components: [
          piece.copyWith(
            electrical: model.copyWith(functions: [...model.functions, extra]),
          ),
        ],
      ),
    );
    await _openEditor(tester, app, addOccurrence: true);
    final function = find.byWidgetPredicate(
      (w) =>
          w is DropdownButtonFormField<String> &&
          w.decoration.labelText == 'Elektrická funkce',
    );
    await tester.tap(function);
    await tester.pumpAndSettle();
    expect(find.text('Zapojovací zobrazení 1 · Odkazy 0 · OLD'), findsWidgets);
    await tester.tap(find.text('Bez výskytu · OLD').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Použít'));
    await tester.pumpAndSettle();
    expect(app.sheet.devices, hasLength(2), reason: app.status);
    final added = app.sheet.devices.last;
    expect(added.componentId, piece.id);
    expect(added.functionId, extra.id);
    expect(added.mode, OccurrenceMode.wiring);
    expect((added.symbol as PortBlockSpec).ports.single.terminalId, 'terminal');
    expect(app.project.components.single.electrical!.functions, hasLength(2));
    expect(app.resolver.functionsOf(piece.id).last.wiringOccurrences, 1);
    expect(app.sheet.wires.single.to, project.pages.single.wires.single.to);
    app.undo();
    expect(app.canUndo, isFalse);
    expect(app.sheet.devices.single.id, 'device');
    expect(app.resolver.functionsOf(piece.id).last.wiringOccurrences, 0);
    app.redo();
    expect(app.sheet.devices.last.id, added.id);
  });

  testWidgets('adding a port keeps the other pins and their wire in place', (
    tester,
  ) async {
    final original = _labelledBlock();
    final app = _controller(original);
    await _openEditor(tester, app);
    await tester.enterText(_field('Vývod').first, 'X9');
    await tester.tap(find.text('Přidat vývod / port'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(_field('Vývod').last).controller!.text,
      'X10',
    );
    await _save(tester);
    final device = app.sheet.devices.single;
    final block = device.symbol as PortBlockSpec;
    final before = original.pages.single.devices.single;
    final old = before.symbol as PortBlockSpec;
    expect(block.height, old.height);
    expect(
      block.ports.take(2).map((p) => p.toJson()),
      old.ports.map((p) => p.toJson()),
    );
    expect(block.ports.last.fraction, .25);
    expect(device.labels.toJson(), before.labels.toJson());
    expect(device.manualPorts.ids, before.manualPorts.ids);
    expect(app.sheet.wires.single, same(original.pages.single.wires.single));
    final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
    final ports = ProjectResolver(
      saved,
    ).ports(saved.pages.single.devices.single);
    expect(ports.map((p) => p.label), ['X9', 'X9', 'X10']);
    expect(ports.map((p) => p.node).toSet(), hasLength(2));
    expect(ProjectExportService().svg(saved), contains('>X10</text>'));
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.project.sameContent(original), isTrue);
    app.redo();
    expect(app.project.sameContent(saved), isTrue);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'a replacement terminal leaves the old designation available to its original owner',
    (tester) async {
      final source = _sharedTerminalProject(designation: 'X9');
      final project = source.copyWith(
        pages: [source.pages.single.copyWith(wires: [])],
      );
      final app = _controller(project);
      await _openEditor(tester, app);
      await tester.tap(findTooltip('Odstranit port').last);
      await tester.pumpAndSettle();
      await tester.enterText(_field('Vývod'), 'X8');
      final binding = find.byWidgetPredicate(
        (w) =>
            w is DropdownButtonFormField<String> &&
            w.decoration.labelText == 'Identita vývodu',
      );
      await tester.tap(binding);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nový vývod').last);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(_field('Vývod')).controller!.text, 'X10');
      await _save(tester);
      final device = app.sheet.devices.single;
      final terminal = (device.symbol as PortBlockSpec).ports.single.terminalId;
      final electrical = app.componentFor(device).electrical!;
      expect(electrical.terminalById('terminal')!.designation, 'X9');
      expect(electrical.terminalById(terminal)!.designation, 'X10');
      app.undo();
      expect(app.project.sameContent(project), isTrue);
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('removing a wired port refuses the whole edit', (tester) async {
    final original = _labelledBlock();
    final app = _controller(original);
    await _openEditor(tester, app);
    await tester.enterText(_field('Vývod').first, 'EDIT');
    await tester.tap(findTooltip('Odstranit port').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uložit'));
    await tester.pumpAndSettle();
    expect(find.text('Funkce a skutečné vývody'), findsOneWidget);
    expect(app.project, same(original));
    expect(app.canUndo, isFalse);
    await tester.tap(find.text('Zrušit'));
    await tester.pumpAndSettle();
  });

  testWidgets('removing a free port clears only its local settings', (
    tester,
  ) async {
    final project = _labelledBlock();
    final app = _controller(project);
    await _openEditor(tester, app);
    await tester.tap(findTooltip('Odstranit port').last);
    await tester.pumpAndSettle();
    await _save(tester);
    final device = app.sheet.devices.single;
    expect(device.manualPorts.ids, {'left'});
    expect(device.labels.pins.keys, ['left']);
    expect(device.labels.pins['left']!.anchor, const Vec2(-35, -20));
    expect(
      (device.symbol as PortBlockSpec).ports.single.labelSide,
      PortSide.top,
    );
    expect(
      app.componentFor(device).electrical!.terminals.single.id,
      'terminal',
    );
    expect(
      app.sheet.wires.single.to,
      const TerminalRef(deviceId: 'device', portId: 'left'),
    );
    app.undo();
    expect(app.project.sameContent(project), isTrue);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('removing a shared label owner keeps the wired pin anchored', (
    tester,
  ) async {
    final seed = _sharedTerminalProject();
    final component = seed.components.single;
    final electrical = component.electrical!;
    final sheet = seed.pages.single;
    final device = sheet.devices.single;
    final block = device.symbol as PortBlockSpec;
    const label = PinLabel(anchor: Vec2(-35, -20), side: PortSide.top);
    final original = seed.copyWith(
      components: [
        component.copyWith(
          electrical: electrical.copyWith(
            terminals: [
              ...electrical.terminals,
              const ComponentTerminal(id: 'extra', designation: 'A2'),
            ],
            functions: [
              electrical.functions.single.copyWith(
                terminalIds: ['terminal', 'extra'],
              ),
            ],
          ),
        ),
      ],
      pages: [
        sheet.copyWith(
          devices: [
            device.copyWith(
              symbol: block.copyWith(
                ports: [
                  block.ports.last.copyWith(
                    side: PortSide.left,
                    terminalId: 'extra',
                  ),
                  block.ports.first,
                ],
              ),
              labels: DeviceLabels(pins: const {'right': label}),
              manualPorts: ManualPorts(['left', 'right']),
            ),
          ],
        ),
      ],
    );
    final app = _controller(original);
    expect(app.sheet.devices.single.pinLabelId('left'), 'right');
    await _openEditor(tester, app);
    await tester.tap(findTooltip('Odstranit port').first);
    await tester.pumpAndSettle();
    await _save(tester);
    final saved = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
    final survivor = saved.pages.single.devices.single;
    expect(survivor.labels.pins.keys, ['left']);
    expect(survivor.labels.pins['left']!.toJson(), label.toJson());
    expect(survivor.manualPorts.ids, {'left'});
    expect(ProjectResolver(saved).ports(survivor).single.label, 'OLD');
    expect(saved.pages.single.wires.single.to, sheet.wires.single.to);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.project.sameContent(original), isTrue);
    app.redo();
    expect(app.project.sameContent(saved), isTrue);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an invalid fraction identifies the affected port', (
    tester,
  ) async {
    final original = _labelledBlock();
    final app = _controller(original);
    await _openEditor(tester, app);
    for (final value in ['abc', 'NaN', 'Infinity']) {
      await tester.enterText(_field(l10n.edgeFraction01).last, value);
      await tester.tap(find.text('Uložit'));
      await tester.pumpAndSettle();
      expect(
        find.text(Msg.invalidBlockPortPosition('right').render()),
        findsOneWidget,
      );
      expect(app.project, same(original));
      expect(app.canUndo, isFalse);
    }
    await tester.enterText(_field(l10n.edgeFraction01).last, '0,75');
    await _save(tester);
    expect(
      (app.sheet.devices.single.symbol as PortBlockSpec).ports.last.fraction,
      .75,
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a stale block editor cannot overwrite a more recent change', (
    tester,
  ) async {
    final app = _controller(_labelledBlock());
    await _openEditor(tester, app);
    await tester.enterText(_field('Šířka bloku'), '180');
    final device = app.sheet.devices.single;
    final symbol = device.symbol as PortBlockSpec;
    expect(
      app.execute([
        UpdateDevice(
          app.sheet.id,
          device.copyWith(symbol: symbol.copyWith(width: 120)),
        ),
      ], 'Resize'),
      isTrue,
    );
    final current = app.project;
    await tester.tap(find.text('Uložit'));
    await tester.pumpAndSettle();
    expect(
      find.text('Funkce nebo zobrazení se změnily. Otevřete editor znovu.'),
      findsOneWidget,
    );
    expect(app.project, same(current));
    expect(app.undoHistory, hasLength(1));
    await tester.tap(find.text('Zrušit'));
    await tester.pumpAndSettle();
  });

  for (final childFirst in [false, true]) {
    test(
      'each duplicated assembly retains its own parent, child first: $childFirst',
      () {
        final project = _assembly(childFirst: childFirst);
        final proposal = AssistantService().propose(
          'duplicate 2 times',
          project: project,
          sheetId: 'sheet',
          selectedDeviceIds: {'parent-symbol', 'child-symbol'},
        );
        expect(proposal.canApply, isTrue, reason: proposal.message);
        final engine = ProjectEngine(project);
        engine.execute(proposal.commands);
        final added =
            engine.project.components
                .where((c) => c.id != 'parent' && c.id != 'child')
                .toList();
        final parents =
            added
                .where(
                  (c) => c.procurement.source != ProcurementSource.included,
                )
                .toList();
        final children =
            added
                .where(
                  (c) => c.procurement.source == ProcurementSource.included,
                )
                .toList();
        expect(parents, hasLength(2));
        expect(
          children.map((c) => c.procurement.includedInComponentId).toSet(),
          parents.map((c) => c.id).toSet(),
        );
        for (final child in children) {
          final parent = parents.singleWhere(
            (c) => c.id == child.procurement.includedInComponentId,
          );
          final symbols = engine.project.pages.single.devices;
          final parentSymbol = symbols.singleWhere(
            (d) => d.componentId == parent.id,
          );
          final childSymbol = symbols.singleWhere(
            (d) => d.componentId == child.id,
          );
          expect(childSymbol.position.x - parentSymbol.position.x, 200);
          expect(
            buildBom(engine.project).components
                .singleWhere((r) => r.component.id == child.id)
                .includedInDesignation,
            ProjectResolver(engine.project).fullDesignation(parent),
          );
        }
        expect(engine.undo(), isTrue);
        expect(engine.project.components.map((c) => c.id).toSet(), {
          'parent',
          'child',
        });
        expect(engine.redo(), isTrue);
        expect(engine.project.components, hasLength(6));
      },
    );
  }

  test('duplicating a child alone preserves its external parent', () {
    final project = _assembly();
    final app = _controller(project);
    app.select({'child-symbol'});
    app.duplicateSelection();
    expect(app.sheet.devices, hasLength(3), reason: app.status);
    expect(
      app.project.components.last.procurement.includedInComponentId,
      'parent',
    );
  });

  for (final suffixOccupied in [false, true]) {
    test(
      'new function reserves terminal names case insensitively, suffix occupied: $suffixOccupied',
      () {
        final seed = createBuiltinComponent(
          componentId: 'component',
          deviceId: 'device',
          kind: DeviceKind.coil,
          designation: '-K1',
          position: const Vec2(200, 200),
        );
        final component = seed.component.copyWith(
          electrical: seed.component.electrical!.copyWith(
            terminals: [
              for (final t in seed.component.electrical!.terminals)
                t.copyWith(designation: t.designation.toLowerCase()),
              if (suffixOccupied) ...const [
                ComponentTerminal(id: 'extra-a1', designation: 'a1.2'),
                ComponentTerminal(id: 'extra-a2', designation: 'a2.2'),
              ],
            ],
          ),
        );
        final app = _controller(
          EcadProject(
            id: 'project',
            name: 'Synthetic functions',
            components: [component],
            pages: [
              Sheet(
                id: 'sheet',
                name: 'Functions',
                number: '01',
                devices: [seed.device],
              ),
            ],
          ),
        );
        expect(
          app.addOccurrence(
            component,
            kind: DeviceKind.coil,
            position: const Vec2(500, 200),
          ),
          isTrue,
          reason: app.status,
        );
        final electrical = app.project.components.single.electrical!;
        expect(
          electrical.terminals.map((t) => t.designation),
          containsAll(suffixOccupied ? ['A1.3', 'A2.3'] : ['A1.2', 'A2.2']),
        );
        expect(electrical.functions, hasLength(2));
        expect(app.bom.articles.single.requiredTotal.knownBaseUnits, 1);
        app.undo();
        expect(
          app.project.components.single.electrical!.functions,
          hasLength(1),
        );
        expect(app.sheet.devices, hasLength(1));
      },
    );
  }

  for (final alias in [0, 1]) {
    testWidgets(
      'editing alias $alias updates one electrical terminal and preserves its wire',
      (tester) async {
        final app = _controller(_sharedTerminalProject());
        final originalWire = app.sheet.wires.single;
        await _openEditor(tester, app);
        await tester.enterText(_field('Vývod').at(alias), 'NEW');
        await tester.enterText(_field('Signál').at(alias), '24V');
        for (var index = 0; index < 2; index++) {
          expect(
            tester
                .widget<TextField>(_field('Vývod').at(index))
                .controller!
                .text,
            'NEW',
          );
          expect(
            tester
                .widget<TextField>(_field('Signál').at(index))
                .controller!
                .text,
            '24V',
          );
        }
        await _save(tester);
        final terminal =
            app.project.components.single.electrical!.terminals.single;
        expect(terminal.id, 'terminal');
        expect(terminal.designation, 'NEW');
        expect(terminal.signal, '24V');
        expect(
          app.resolver
              .ports(app.sheet.devices.single)
              .map((p) => p.node)
              .toSet(),
          hasLength(1),
        );
        expect(app.sheet.wires.single, same(originalWire));
        app.undo();
        expect(
          app
              .project
              .components
              .single
              .electrical!
              .terminals
              .single
              .designation,
          'OLD',
        );
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }

  testWidgets(
    'a port rebound to a shared identity adopts its pending metadata',
    (tester) async {
      final project = _sharedTerminalProject();
      final old = project.components.single;
      final device = project.pages.single.devices.single;
      final block = device.symbol as PortBlockSpec;
      final app = _controller(
        project.copyWith(
          components: [
            old.copyWith(
              electrical: old.electrical!.copyWith(
                terminals: [
                  ...old.electrical!.terminals,
                  const ComponentTerminal(id: 'other', designation: 'OTHER'),
                ],
                functions: [
                  old.electrical!.functions.single.copyWith(
                    terminalIds: ['terminal', 'other'],
                  ),
                ],
              ),
            ),
          ],
          pages: [
            project.pages.single.copyWith(
              devices: [
                device.copyWith(
                  symbol: block.copyWith(
                    ports: [
                      block.ports.first,
                      block.ports.last.copyWith(terminalId: 'other'),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      await _openEditor(tester, app);
      await tester.enterText(_field('Vývod').first, 'NEW');
      await tester.enterText(_field('Signál').first, '24V');
      final binding =
          find
              .byWidgetPredicate((w) => w is DropdownButtonFormField<String>)
              .last;
      await tester.tap(binding);
      await tester.pumpAndSettle();
      await tester.tap(find.text('OLD').last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(_field('Vývod').last).controller!.text,
        'NEW',
      );
      expect(
        tester.widget<TextField>(_field('Signál').last).controller!.text,
        '24V',
      );
      await _save(tester);
      final electrical = app.project.components.single.electrical!;
      expect(electrical.terminalById('terminal')!.designation, 'NEW');
      expect(electrical.terminalById('other')!.designation, 'OTHER');
      expect(
        app.resolver.ports(app.sheet.devices.single).map((p) => p.node).toSet(),
        hasLength(1),
      );
    },
  );

  testWidgets(
    'terminal connection point names remain independent on a common node',
    (tester) async {
      final seed = createTerminalComponent(
        componentId: 'component',
        deviceId: 'device',
        stripId: 'strip',
        position: const Vec2(200, 200),
      );
      final app = _controller(
        EcadProject(
          id: 'project',
          name: 'Synthetic through terminal',
          terminalStrips: [
            TerminalStrip(
              id: 'strip',
              reference: ComponentReference(localDesignation: 'X1'),
            ),
          ],
          components: [seed.component],
          pages: [
            Sheet(
              id: 'sheet',
              name: 'Terminals',
              number: '01',
              devices: [seed.device],
            ),
          ],
        ),
      );
      await _openEditor(tester, app);
      final fields = _field('Vývod');
      expect(fields, findsNWidgets(2));
      final unchanged = tester.widget<TextField>(fields.last).controller!.text;
      await tester.enterText(fields.first, 'IN');
      expect(tester.widget<TextField>(fields.last).controller!.text, unchanged);
      await tester.enterText(fields.last, 'OUT');
      await tester.enterText(_field('Signál uzlu'), '24V');
      await _save(tester);
      final component = app.project.components.single;
      expect(
        component.terminal!.connectionPoints.values,
        containsAll(['IN', 'OUT']),
      );
      expect(component.electrical!.terminals, hasLength(1));
      expect(
        app.resolver
            .ports(app.sheet.devices.single)
            .map((p) => p.signal)
            .toSet(),
        {'24V'},
      );
      expect(
        app.resolver.ports(app.sheet.devices.single).map((p) => p.node).toSet(),
        hasLength(1),
      );
    },
  );
}
