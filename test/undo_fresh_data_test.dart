// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft openecraft/src/app/commands_ui/tests.rs (MIT),
// 7161e099a33c281091e9a100e5ff5dd0612219a3. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/device_hover_info.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/wire_route_description.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/properties_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tooltip_finder.dart';

const _sheetId = 'sheet_main';
const _sourceId = 'dev_source';
const _loadId = 'dev_load';
const _sourceComponentId = 'comp_source';
const _loadComponentId = 'comp_load';
const _sourceOutPort = TerminalRef(deviceId: _sourceId, portId: 'out');
const _loadInPort = TerminalRef(deviceId: _loadId, portId: 'in');
const _manualWireId = 'wire_main';
const _insertPos = Vec2(300, 320);
const _upperWirePos = Vec2(300, 230);
const _lowerWirePos = Vec2(300, 410);
const _hoverDelay = Duration(milliseconds: 350);

class _MemoryPersistence extends ProjectPersistence {
  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async => 'memory';
}

EcadProject _syntheticProject({required bool automaticWire}) {
  final source = createBuiltinComponent(
    componentId: _sourceComponentId,
    deviceId: _sourceId,
    kind: DeviceKind.breaker,
    designation: '-Q1',
    position: const Vec2(300, 150),
    articleId: 'art_breaker',
  );
  final load = createBuiltinComponent(
    componentId: _loadComponentId,
    deviceId: _loadId,
    kind: DeviceKind.contactor,
    designation: '-K1',
    position: const Vec2(300, 500),
    articleId: 'art_contactor',
  );
  return EcadProject(
    id: 'undo_fresh_data',
    name: 'Synthetic wire split undo',
    articles: const [
      Article(
        id: 'art_breaker',
        name: 'Synthetic breaker',
        manufacturer: 'Synthetic',
        partNumber: 'BRK-1',
        unit: QuantityUnit.piece,
      ),
      Article(
        id: 'art_contactor',
        name: 'Synthetic contactor',
        manufacturer: 'Synthetic',
        partNumber: 'CNT-1',
        unit: QuantityUnit.piece,
      ),
    ],
    components: [source.component, load.component],
    pages: [
      Sheet(
        id: _sheetId,
        name: 'Power',
        number: '01',
        showFrame: false,
        devices: [source.device, load.device],
        wires: [
          if (!automaticWire)
            Wire(id: _manualWireId, from: _sourceOutPort, to: _loadInPort),
        ],
      ),
    ],
  );
}

Future<EditorController> _mountWorkspace(
  WidgetTester tester,
  EcadProject project,
) async {
  tester.view.physicalSize = const Size(1700, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = EditorController(
    initialProject: project,
    persistence: _MemoryPersistence(),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await tester.pumpAndSettle();
  // Keep the Devices tab visible so BOM/resolver-backed panes render every frame.
  await tester.tap(find.text(l10n.devices).first);
  await tester.pumpAndSettle();
  app.viewport.fit();
  await tester.pump();
  app.viewport.focus();
  await tester.pump();
  return app;
}

Future<void> _unmount(WidgetTester tester) async {
  expect(tester.takeException(), isNull);
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 500));
}

Offset _screenPoint(WidgetTester tester, EditorController app, Vec2 world) =>
    tester.getTopLeft(find.byType(SchematicCanvas)) +
    app.viewport.worldToLocal(world)!;

Future<void> _sendShortcut(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

Future<void> _hoverAt(
  WidgetTester tester,
  TestGesture mouse,
  EditorController app,
  Vec2 world,
) async {
  final target = _screenPoint(tester, app, world);
  await mouse.moveTo(target - const Offset(1, 0));
  await tester.pump();
  await mouse.moveTo(target);
  await tester.pump();
  await tester.pump(_hoverDelay);
}

String _terminalId(EcadProject project, String deviceId, String portId) =>
    terminalIdFor(project.sheetById(_sheetId)!.deviceById(deviceId)!, portId)!;

class _SplitExpectation {
  _SplitExpectation({
    required this.originalWireId,
    required this.automaticWire,
    required this.sourceOutTerminalId,
    required this.loadInTerminalId,
    required this.initialFindings,
    required this.queries,
  });

  final String originalWireId;
  final bool automaticWire;
  final String sourceOutTerminalId;
  final String loadInTerminalId;
  final ProjectFindings initialFindings;
  ProjectQueries queries;
  ConnectivityIndex? previousConnectivity;
  ProjectFindings? previousFindings;

  String? originalNetId;
  String? splitOnlyNetId;
  String? placedDeviceId;
  String? placedComponentId;
  String? placedInTerminalId;
  String? placedOutTerminalId;
  String? firstWireId;
  String? secondWireId;

  void recordInserted(EcadProject project) {
    final sheet = project.sheetById(_sheetId)!;
    final placed = sheet.devices.singleWhere(
      (d) => d.id != _sourceId && d.id != _loadId,
    );
    placedDeviceId = placed.id;
    placedComponentId = placed.componentId;
    placedInTerminalId = _terminalId(project, placed.id, 'in');
    placedOutTerminalId = _terminalId(project, placed.id, 'out');
    final wires = AutoConnect.wires(sheet);
    expect(wires, hasLength(2));
    final first = wires.singleWhere(
      (w) => w.joins(
        _sourceOutPort,
        TerminalRef(deviceId: placed.id, portId: 'in'),
      ),
    );
    final second = wires.singleWhere(
      (w) =>
          w.joins(TerminalRef(deviceId: placed.id, portId: 'out'), _loadInPort),
    );
    firstWireId = first.id;
    secondWireId = second.id;
    expect(firstWireId, isNot(secondWireId));
    expect(firstWireId, isNot(originalWireId));
    expect(secondWireId, isNot(originalWireId));
  }

  void verifyDerivedData(EditorController app, {required bool split}) {
    final project = app.project;
    final sheet = app.sheet;
    expect(app.diagnosticsVisible, previousFindings != null);
    if (app.findings.current case final result?) {
      expect(result.findings.revision, project.revision);
      expect(result.findings.items, hasLength(split ? 3 : 2));
    }

    final priorQueries = queries;
    queries = queries.updated(project);
    if (previousFindings != null) {
      expect(identical(queries, priorQueries), isFalse);
    }
    final freshQueries = ProjectQueries(project);
    expect(queries.revision, project.revision);
    expect(freshQueries.revision, project.revision);

    final resolver = app.resolver;
    final connectivity = ConnectivityIndex.build(project);
    if (previousConnectivity case final prev?) {
      expect(identical(connectivity, prev), isFalse);
    }
    previousConnectivity = connectivity;

    final sourceOutNode = ElectricalNode.terminal(
      _sourceComponentId,
      sourceOutTerminalId,
    );
    final loadInNode = ElectricalNode.terminal(
      _loadComponentId,
      loadInTerminalId,
    );

    final resolvedWires = resolver.wires(sheet);
    final autoWires = AutoConnect.wires(sheet);
    expect(
      resolvedWires.map((w) => w.id),
      orderedEquals(autoWires.map((w) => w.id)),
    );
    expect(
      connectivity.wires.map((w) => w.id),
      unorderedEquals(autoWires.map((w) => w.id)),
    );
    for (final wire in resolvedWires) {
      expect(resolver.wirePath(sheet, wire).length, greaterThanOrEqualTo(2));
    }

    final findings = ProjectFindings(project);
    expect(findings.isValid, isTrue);
    expect(findings.revision, project.revision);

    if (!split) {
      expect(sheet.devices.map((d) => d.id), [_sourceId, _loadId]);
      expect(
        app.bom.components.map((r) => r.component.id),
        unorderedEquals([_sourceComponentId, _loadComponentId]),
      );
      expect(resolvedWires.map((w) => w.id), [originalWireId]);
      if (automaticWire) {
        expect(sheet.wires, isEmpty);
        expect(resolvedWires.single.isAutomatic, isTrue);
      } else {
        expect(sheet.wires.map((w) => w.id), [originalWireId]);
      }
      expect(resolvedWires.single.joins(_sourceOutPort, _loadInPort), isTrue);
      expect(connectivity.connected(sourceOutNode, loadInNode), isTrue);
      expect(
        () => resolver.endpointByDesignation(_sheetId, '-F1:1'),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'invalid_port'),
        ),
      );

      for (final q in [queries, freshQueries]) {
        expect(
          q.components().items.map((c) => c.componentId),
          unorderedEquals([_sourceComponentId, _loadComponentId]),
        );
        final sourceOut = q
            .terminals(_sourceComponentId)
            .items
            .singleWhere((t) => t.terminalId == sourceOutTerminalId);
        final loadIn = q
            .terminals(_loadComponentId)
            .items
            .singleWhere((t) => t.terminalId == loadInTerminalId);
        expect(sourceOut.netId, isNotNull);
        expect(loadIn.netId, sourceOut.netId);
        final netId = sourceOut.netId!;
        originalNetId ??= netId;
        expect(netId, originalNetId);
        expect(
          q.netTerminals(netId).items.map((t) => t.terminalId),
          unorderedEquals([sourceOutTerminalId, loadInTerminalId]),
        );
        expect(
          q
              .netTerminals(netId, exceptTerminalId: sourceOutTerminalId)
              .items
              .map((t) => t.terminalId),
          [loadInTerminalId],
        );
        final netWires = q.netWires(netId).items;
        expect(netWires.map((w) => w.wireId), [originalWireId]);
        expect(netWires.single.automatic, automaticWire);
        expect(
          q
              .netWires(netId, terminalId: loadInTerminalId)
              .items
              .map((w) => w.wireId),
          [originalWireId],
        );
        if (splitOnlyNetId case final staleNet?) {
          expect(q.netTerminals(staleNet).items, isEmpty);
          expect(q.netWires(staleNet).items, isEmpty);
        }
        if (placedComponentId case final removedId?) {
          expect(q.components(componentId: removedId).items, isEmpty);
          expect(q.occurrences(removedId).items, isEmpty);
          expect(q.terminals(removedId).items, isEmpty);
          expect(q.ports(removedId).items, isEmpty);
        }
      }
      if (placedComponentId case final removedId?) {
        expect(resolver.components.containsKey(removedId), isFalse);
        expect(resolver.mainOccurrence(removedId), isNull);
        expect(
          resolver.nodeFor(
            sheet,
            TerminalRef(deviceId: placedDeviceId!, portId: 'in'),
          ),
          isNull,
        );
        expect(
          connectivity.wiredNodes.any((n) => n.componentId == removedId),
          isFalse,
        );
      }

      expect(
        findings.items.map((f) => f.key.code),
        unorderedEquals(['unconnected_port', 'unconnected_port']),
      );
      final vsInitial = findings.changesSince(initialFindings);
      expect(vsInitial.comparable, isTrue);
      expect(vsInitial.introduced, isEmpty);
      expect(vsInitial.resolved, isEmpty);
      expect(vsInitial.persisting, hasLength(2));
      if (previousFindings case final prev?) {
        final delta = findings.changesSince(prev);
        expect(delta.comparable, isTrue);
        expect(delta.introduced, isEmpty);
        expect(delta.resolved, hasLength(1));
        expect(delta.resolved.single.key.code, 'unassigned_article');
        expect(delta.resolved.single.componentId, placedComponentId);
      }
    } else {
      final deviceId = placedDeviceId!;
      final componentId = placedComponentId!;
      final inTerminalId = placedInTerminalId!;
      final outTerminalId = placedOutTerminalId!;
      final inNode = ElectricalNode.terminal(componentId, inTerminalId);
      final outNode = ElectricalNode.terminal(componentId, outTerminalId);

      expect(
        sheet.devices.map((d) => d.id),
        unorderedEquals([_sourceId, _loadId, deviceId]),
      );
      expect(
        app.bom.components.map((r) => r.component.id),
        unorderedEquals([_sourceComponentId, _loadComponentId, componentId]),
      );
      expect(
        resolvedWires.map((w) => w.id),
        unorderedEquals([firstWireId!, secondWireId!]),
      );
      if (automaticWire) {
        expect(sheet.wires, isEmpty);
        expect(resolvedWires.every((w) => w.isAutomatic), isTrue);
      } else {
        expect(
          sheet.wires.map((w) => w.id),
          unorderedEquals([firstWireId!, secondWireId!]),
        );
      }
      expect(resolver.components.containsKey(componentId), isTrue);
      expect(resolver.mainOccurrence(componentId)?.device.id, deviceId);
      expect(
        resolver.endpointByDesignation(_sheetId, '-F1:1'),
        TerminalRef(deviceId: deviceId, portId: 'in'),
      );
      expect(
        resolver.endpointByDesignation(_sheetId, '-F1:2'),
        TerminalRef(deviceId: deviceId, portId: 'out'),
      );
      expect(
        resolver.nodeFor(sheet, TerminalRef(deviceId: deviceId, portId: 'in')),
        inNode,
      );
      expect(
        resolver.nodeFor(sheet, TerminalRef(deviceId: deviceId, portId: 'out')),
        outNode,
      );
      expect(connectivity.connected(sourceOutNode, loadInNode), isFalse);
      expect(connectivity.connected(inNode, outNode), isFalse);
      expect(connectivity.connected(sourceOutNode, inNode), isTrue);
      expect(connectivity.connected(outNode, loadInNode), isTrue);

      for (final q in [queries, freshQueries]) {
        expect(
          q.components().items.map((c) => c.componentId),
          unorderedEquals([_sourceComponentId, _loadComponentId, componentId]),
        );
        expect(q.occurrences(componentId).items.single.deviceId, deviceId);
        final ports = q.ports(componentId).items;
        expect(ports, hasLength(2));
        expect(ports.every((p) => p.wired), isTrue);

        final sourceOut = q
            .terminals(_sourceComponentId)
            .items
            .singleWhere((t) => t.terminalId == sourceOutTerminalId);
        final loadIn = q
            .terminals(_loadComponentId)
            .items
            .singleWhere((t) => t.terminalId == loadInTerminalId);
        final placedIn = q
            .terminals(componentId)
            .items
            .singleWhere((t) => t.terminalId == inTerminalId);
        final placedOut = q
            .terminals(componentId)
            .items
            .singleWhere((t) => t.terminalId == outTerminalId);

        expect(sourceOut.netId, isNotNull);
        expect(loadIn.netId, isNotNull);
        expect(sourceOut.netId, isNot(loadIn.netId));
        expect(placedIn.netId, sourceOut.netId);
        expect(placedOut.netId, loadIn.netId);

        final upperNet = sourceOut.netId!;
        final lowerNet = loadIn.netId!;
        splitOnlyNetId ??= upperNet == originalNetId ? lowerNet : upperNet;
        expect(
          q.netTerminals(upperNet).items.map((t) => t.terminalId),
          unorderedEquals([sourceOutTerminalId, inTerminalId]),
        );
        expect(
          q
              .netTerminals(upperNet, exceptTerminalId: sourceOutTerminalId)
              .items
              .map((t) => t.terminalId),
          [inTerminalId],
        );
        expect(
          q.netTerminals(lowerNet).items.map((t) => t.terminalId),
          unorderedEquals([outTerminalId, loadInTerminalId]),
        );
        final upperWires = q.netWires(upperNet).items;
        final lowerWires = q.netWires(lowerNet).items;
        expect(upperWires.map((w) => w.wireId), [firstWireId!]);
        expect(lowerWires.map((w) => w.wireId), [secondWireId!]);
        expect(upperWires.single.automatic, automaticWire);
        expect(lowerWires.single.automatic, automaticWire);
        expect(
          q
              .netWires(lowerNet, terminalId: outTerminalId)
              .items
              .map((w) => w.wireId),
          [secondWireId!],
        );
      }

      expect(
        findings.items.map((f) => f.key.code),
        unorderedEquals([
          'unconnected_port',
          'unconnected_port',
          'unassigned_article',
        ]),
      );
      final articleFinding = findings.items.singleWhere(
        (f) => f.key.code == 'unassigned_article',
      );
      expect(articleFinding.componentId, componentId);
      final vsInitial = findings.changesSince(initialFindings);
      expect(vsInitial.comparable, isTrue);
      expect(vsInitial.introduced, [articleFinding]);
      expect(vsInitial.resolved, isEmpty);
      if (previousFindings case final prev?) {
        final delta = findings.changesSince(prev);
        expect(delta.comparable, isTrue);
        expect(delta.introduced, [articleFinding]);
        expect(delta.resolved, isEmpty);
      }
    }

    previousFindings = findings;
  }

  Future<void> verifyCanvasAndUi(
    WidgetTester tester,
    TestGesture mouse,
    EditorController app, {
    required bool split,
  }) async {
    expect(tester.takeException(), isNull);
    expect(app.mode, CanvasMode.select);
    expect(app.viewport.totalPrimitiveCount, split ? 5 : 3);
    expect(app.viewport.visiblePrimitiveCount, split ? 5 : 3);
    expect(
      find.text(l10n.devicesWires(split ? 3 : 2, split ? 2 : 1)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(InventoryPanel),
        matching: find.text('-F1'),
      ),
      split ? findsOneWidget : findsNothing,
    );

    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(
        find.semantics.byLabel(RegExp(r'^-F1,')),
        split ? findsOneWidget : findsNothing,
      );
    } finally {
      semantics.dispose();
    }

    if (!split && placedDeviceId != null) {
      expect(
        app.viewport.revealDevice(
          documentIdentity: app,
          sheetId: _sheetId,
          deviceId: placedDeviceId!,
          zoom: 1,
        ),
        isFalse,
      );
    }

    // Open live diagnostics before hover checks so panel resize does not clear
    // the hover bubble that stays open into the next undo/redo transition.
    app.validate();
    await tester.pump();
    expect(app.diagnosticsVisible, isTrue);
    expect(app.diagnostics, hasLength(split ? 3 : 2));
    expect(tester.takeException(), isNull);

    app.select({_sourceId});
    await tester.pump();
    await tester.tapAt(_screenPoint(tester, app, _upperWirePos));
    await tester.pump();
    expect(app.selectedIds, {split ? firstWireId! : originalWireId});
    expect(app.viewport.hitIds(_lowerWirePos), [
      split ? secondWireId! : originalWireId,
    ]);

    app.select({_sourceId});
    await tester.pump();
    await tester.tapAt(_screenPoint(tester, app, _insertPos));
    await tester.pump();
    expect(app.selectedIds, {split ? placedDeviceId! : originalWireId});
    expect(
      find.descendant(
        of: find.byType(PropertiesPanel),
        matching: find.text('-F1'),
      ),
      split ? findsOneWidget : findsNothing,
    );

    final originalWireInfo =
        split
            ? null
            : resolveWireRouteHoverInfo(
              resolver: app.resolver,
              sheet: app.sheet,
              wireId: originalWireId,
            )!;
    final upperWireInfo =
        split
            ? resolveWireRouteHoverInfo(
              resolver: app.resolver,
              sheet: app.sheet,
              wireId: firstWireId!,
            )!
            : null;
    final lowerWireInfo =
        split
            ? resolveWireRouteHoverInfo(
              resolver: app.resolver,
              sheet: app.sheet,
              wireId: secondWireId!,
            )!
            : null;
    final deviceInfo =
        split
            ? resolveDeviceHoverInfo(
              resolver: app.resolver,
              sheetId: _sheetId,
              deviceId: placedDeviceId!,
            )!
            : null;

    await _hoverAt(tester, mouse, app, _upperWirePos);
    if (split) {
      expect(upperWireInfo!.label, '-Q1:2 → -F1:1');
      expect(find.text(upperWireInfo.tooltip), findsOneWidget);
      expect(find.textContaining('-Q1:2 → -K1:1'), findsNothing);
    } else {
      expect(originalWireInfo!.label, '-Q1:2 → -K1:1');
      expect(find.text(originalWireInfo.tooltip), findsOneWidget);
      expect(find.textContaining('-F1:'), findsNothing);
    }

    await _hoverAt(tester, mouse, app, _lowerWirePos);
    if (split) {
      expect(lowerWireInfo!.label, '-F1:2 → -K1:1');
      expect(find.text(lowerWireInfo.tooltip), findsOneWidget);
      expect(find.textContaining('-Q1:2 → -K1:1'), findsNothing);
    } else {
      expect(find.text(originalWireInfo!.tooltip), findsOneWidget);
      expect(find.textContaining('-F1:'), findsNothing);
    }

    await _hoverAt(tester, mouse, app, _insertPos);
    if (split) {
      expect(deviceInfo!.label, '-F1');
      expect(find.text(deviceInfo.tooltip), findsOneWidget);
      expect(find.textContaining('-Q1:2 → -K1:1'), findsNothing);
    } else {
      expect(find.text(originalWireInfo!.tooltip), findsOneWidget);
      expect(find.textContaining('-F1'), findsNothing);
    }

    await tester.pump();
    expect(tester.takeException(), isNull);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'undo and redo of a wire-splitting device keep queries, findings, hit tests and rendering fresh',
    (tester) async {
      final initial = _syntheticProject(automaticWire: false);
      final app = await _mountWorkspace(tester, initial);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      final checks = _SplitExpectation(
        originalWireId: _manualWireId,
        automaticWire: false,
        sourceOutTerminalId: _terminalId(initial, _sourceId, 'out'),
        loadInTerminalId: _terminalId(initial, _loadId, 'in'),
        initialFindings: ProjectFindings(initial),
        queries: ProjectQueries(initial),
      );

      checks.verifyDerivedData(app, split: false);
      await checks.verifyCanvasAndUi(tester, mouse, app, split: false);

      app.setMode(CanvasMode.place, kind: DeviceKind.fuse);
      await tester.pump();
      final insertScreen = _screenPoint(tester, app, _insertPos);
      await mouse.moveTo(insertScreen);
      await tester.pump();
      expect(find.text(l10n.clickToInsertIntoWire), findsOneWidget);
      await mouse.down(insertScreen);
      await mouse.up();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(tester.takeException(), isNull);

      checks.recordInserted(app.project);
      checks.verifyDerivedData(app, split: true);
      await checks.verifyCanvasAndUi(tester, mouse, app, split: true);

      final staleDeviceTooltip =
          resolveDeviceHoverInfo(
            resolver: app.resolver,
            sheetId: _sheetId,
            deviceId: checks.placedDeviceId!,
          )!.tooltip;
      expect(find.text(staleDeviceTooltip), findsOneWidget);
      await _sendShortcut(tester, LogicalKeyboardKey.keyZ);
      checks.verifyDerivedData(app, split: false);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text(staleDeviceTooltip), findsNothing);
      await checks.verifyCanvasAndUi(tester, mouse, app, split: false);

      final staleWireTooltip =
          resolveWireRouteHoverInfo(
            resolver: app.resolver,
            sheet: app.sheet,
            wireId: _manualWireId,
          )!.tooltip;
      expect(find.text(staleWireTooltip), findsOneWidget);
      await _sendShortcut(tester, LogicalKeyboardKey.keyY);
      checks.verifyDerivedData(app, split: true);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text(staleWireTooltip), findsNothing);
      await checks.verifyCanvasAndUi(tester, mouse, app, split: true);

      await tester.tap(findTooltip(l10n.editHistory));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.historyAction(l10n.undo, 1)));
      checks.verifyDerivedData(app, split: false);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      await checks.verifyCanvasAndUi(tester, mouse, app, split: false);

      await tester.tap(findTooltip(l10n.editHistory));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.historyAction(l10n.redo, 1)));
      checks.verifyDerivedData(app, split: true);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      await checks.verifyCanvasAndUi(tester, mouse, app, split: true);

      await tester.tapAt(_screenPoint(tester, app, _upperWirePos));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(app.sheet.wires.map((w) => w.id), [checks.secondWireId!]);

      await _unmount(tester);
    },
  );

  testWidgets(
    'automatic wire split refreshes cached auto-connections and placement preview after undo and redo',
    (tester) async {
      final initial = _syntheticProject(automaticWire: true);
      final originalAutoWire = AutoConnect.wires(initial.pages.single).single;
      final app = await _mountWorkspace(tester, initial);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      final checks = _SplitExpectation(
        originalWireId: originalAutoWire.id,
        automaticWire: true,
        sourceOutTerminalId: _terminalId(initial, _sourceId, 'out'),
        loadInTerminalId: _terminalId(initial, _loadId, 'in'),
        initialFindings: ProjectFindings(initial),
        queries: ProjectQueries(initial),
      );

      checks.verifyDerivedData(app, split: false);
      await checks.verifyCanvasAndUi(tester, mouse, app, split: false);

      app.setMode(CanvasMode.place, kind: DeviceKind.fuse);
      await tester.pump();
      final insertScreen = _screenPoint(tester, app, _insertPos);
      await mouse.moveTo(insertScreen);
      await tester.pump();
      await mouse.down(insertScreen);
      await mouse.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
      checks.recordInserted(app.project);
      checks.verifyDerivedData(app, split: true);

      // Undo while still in placement mode so cached occupancy and placement
      // seed must drop the undone device before hovering the midpoint again.
      app.viewport.focus();
      await tester.pump();
      await _sendShortcut(tester, LogicalKeyboardKey.keyZ);
      checks.verifyDerivedData(app, split: false);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        nextLocalDesignation(
          app.project,
          app.sheet.structure,
          definitionFor(DeviceKind.fuse).prefix,
        ),
        'F1',
      );
      await mouse.moveTo(insertScreen - const Offset(1, 0));
      await tester.pump();
      await mouse.moveTo(insertScreen);
      await tester.pump();
      expect(find.text(l10n.clickToInsertIntoWire), findsOneWidget);
      expect(find.text(l10n.occupiedChooseAClearPosition), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await checks.verifyCanvasAndUi(tester, mouse, app, split: false);

      await _sendShortcut(tester, LogicalKeyboardKey.keyY);
      checks.verifyDerivedData(app, split: true);
      await tester.pump();
      await checks.verifyCanvasAndUi(tester, mouse, app, split: true);

      await tester.tap(findTooltip(l10n.editHistory));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.historyAction(l10n.undo, 1)));
      checks.verifyDerivedData(app, split: false);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      await checks.verifyCanvasAndUi(tester, mouse, app, split: false);

      await tester.tap(findTooltip(l10n.editHistory));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.historyAction(l10n.redo, 1)));
      checks.verifyDerivedData(app, split: true);
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      await checks.verifyCanvasAndUi(tester, mouse, app, split: true);

      await _unmount(tester);
    },
  );
}
