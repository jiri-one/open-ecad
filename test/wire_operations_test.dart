// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-analysis/tests/it/design_crate/routing.rs: off-grid insertion and wire cuts.
// openecraft-canvas/src/editor/tests.rs: rotated symbols, arrows and dragging. See THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/wire_hover_info.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/junction_scene.dart' as junction;
import '../packages/ecad_core/test/support.dart' show blockedAttachmentProject;
import 'connection_corner_ui_test.dart' as ui;
import 'model_fixtures.dart';

EcadProject _project({bool blocked = false, double x = 500}) => testProject(
  id: 'p',
  name: 'Wiring',
  pages: [
    Sheet(
      id: 's',
      name: 'Sheet',
      number: '1',
      showFrame: false,
      devices: [
        testBuiltin(
          id: 'q',
          kind: DeviceKind.breaker,
          designation: '-Q1',
          position: const Vec2(300, 150),
        ),
        testBuiltin(
          id: 'k',
          kind: DeviceKind.breaker,
          designation: '-K1',
          position: Vec2(x, 500),
        ),
        if (blocked)
          testBuiltin(
            id: 'f',
            kind: DeviceKind.fuse,
            designation: '-F1',
            position: const Vec2(400, 300),
          ),
      ],
    ),
  ],
);

EditorController _editor(EcadProject project) {
  final app = EditorController(
    initialProject: project,
    persistence: ui.MemoryPersistence(),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  return app;
}

Future<void> _mount(WidgetTester tester, EditorController app) async {
  tester.view.physicalSize = const Size(1100, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: ListenableBuilder(
        listenable: app,
        builder:
            (context, _) => SchematicCanvas(
              sheet: app.sheet,
              project: app.project,
              selectedIds: app.selectedIds,
              mode: app.mode,
              showGrid: false,
              palette: const CanvasPalette(
                background: Colors.white,
                paper: Colors.white,
                ink: Colors.black,
                muted: Colors.black,
                grid: Colors.grey,
                selection: Colors.blue,
                wire: Colors.black,
                sheetBorder: Colors.black,
              ),
              controller: app.viewport,
              onSelectionChanged: app.select,
              onMoveDevices: app.moveDevices,
              onMoveSelection: app.moveSelection,
              onPlaceDevice: app.placeDevice,
              placingDevice: app.placingDevice,
              onMoveIntoWire: app.confirmWireMove,
              onConnect: app.connect,
              onDeleteWire: app.deleteWire,
              onEditWire: app.editWire,
              onMakeWireManual: app.makeWireManual,
              onPlacementError: app.reportLocalized,
            ),
      ),
    ),
  );
  app.viewport.reset();
  await tester.pump();
}

Future<Offset> _mountWorkspace(
  WidgetTester tester,
  EditorController app,
) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await tester.pumpAndSettle();
  return tester.getTopLeft(find.byType(SchematicCanvas));
}

const _connect = {
  'op': 'connect',
  'from': '-Q1:2',
  'to': '-K1:1',
  'via': [
    {'x': 300, 'y': 300},
    {'x': 500, 'y': 300},
  ],
};
const _a = TerminalRef(deviceId: 'q', portId: 'out');
const _b = TerminalRef(deviceId: 'k', portId: 'in');
const _via = [Vec2(300, 300), Vec2(500, 300)];

void _routingTest(
  String description,
  Future<void> Function(WidgetTester, bool english) run,
) {
  for (final language in ['cs', 'en']) {
    testWidgets('$description ($language)', (tester) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      await run(tester, language == 'en');
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  _routingTest(
    'properties show both local branch targets of the selected lead',
    (tester, english) async {
      final source = junction.scene(crossing: false);
      final engine = ProjectEngine(source)
        ..execute(JunctionPlacement(source, 'diagram', junction.tee).choices());
      final app = _editor(engine.project);
      await _mountWorkspace(tester, app);
      final lead = AutoConnect.automaticWires(app.sheet).single;
      app.select({lead.id});
      app.setPanel(SidePanel.properties);
      await tester.pumpAndSettle();
      expect(
        find.text(
          english
              ? 'Physical endpoints on this sheet'
              : 'Fyzické konce na listu',
        ),
        findsOneWidget,
      );
      for (final ref in [junction.left, junction.top, junction.right]) {
        final label =
            describeWireHoverEndpoint(
              resolver: app.resolver,
              sheet: app.sheet,
              endpoint: ref,
            ).label;
        final from = (lead.from == junction.top) == (ref == junction.top);
        expect(
          find.text(from ? l10n.labelFrom(label) : l10n.to(label)),
          findsOneWidget,
        );
      }
      expect(app.canUndo, isFalse);
    },
  );

  _routingTest(
    'each same-name branch target opens its own continuation marker',
    (tester, english) async {
      final sheet = Sheet(
        id: 'diagram',
        number: '1',
        name: 'Branch',
        corners: const [
          ConnectionCorner(
            id: 'tee',
            position: Vec2(300, 240),
            kind: JunctionKind.tee,
          ),
        ],
        continuations: const [
          ContinuationMarker(
            id: 'leftMark',
            linkId: 'signal',
            position: Vec2(120, 240),
            direction: PortSide.right,
          ),
          ContinuationMarker(
            id: 'rightMark',
            linkId: 'signal',
            position: Vec2(480, 240),
          ),
          ContinuationMarker(
            id: 'feedMark',
            linkId: 'supply',
            position: Vec2(300, 400),
            direction: PortSide.top,
          ),
        ],
        wires: [
          for (final (id, arm) in [
            ('feed', 'branch'),
            ('left', 'inlet'),
            ('right', 'outlet'),
          ])
            Wire(
              id: id,
              from: ContinuationRef(markerId: '${id}Mark'),
              to: CornerRef(cornerId: 'tee', portId: arm),
            ),
        ],
      );
      final app = _editor(
        EcadProject(
          id: 'project',
          name: 'Branch',
          pages: [sheet],
          continuationLinks: const [
            ContinuationLink(id: 'signal', label: 'SIGNAL'),
            ContinuationLink(id: 'supply', label: 'SUPPLY'),
          ],
        ),
      );
      await _mountWorkspace(tester, app);
      app.setPanel(SidePanel.properties);
      for (final id in ['leftMark', 'rightMark']) {
        app.select({'feed'});
        await tester.pumpAndSettle();
        final row = find.ancestor(
          of: find.textContaining(id),
          matching: find.byType(ListTile),
        );
        expect(
          find.descendant(
            of: row,
            matching: find.text(l10n.to(l10n.continuation('SIGNAL'))),
          ),
          findsOneWidget,
        );
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(app.selectedMarkers.single.id, id);
        expect(app.canUndo, isFalse);
      }
    },
  );

  _routingTest('a closed ring has no terminal labels in properties', (
    tester,
    english,
  ) async {
    const points = [
      Vec2(100, 150),
      Vec2(400, 150),
      Vec2(400, 380),
      Vec2(100, 380),
    ];
    final page = Sheet(
      id: 'sheet',
      number: '1',
      name: 'Loop',
      corners: [
        for (final (i, position) in points.indexed)
          ConnectionCorner(
            id: 'c$i',
            position: position,
            orientation: CornerOrientation.values[i],
          ),
      ],
      wires: [
        for (var i = 0; i < points.length; i++)
          Wire(
            id: 'w$i',
            from: CornerRef(cornerId: 'c$i', portId: 'a'),
            to: CornerRef(cornerId: 'c${(i + 1) % points.length}', portId: 'b'),
          ),
      ],
    );
    final app = _editor(EcadProject(id: 'p', name: 'Ring', pages: [page]));
    await _mountWorkspace(tester, app);
    app.select({'w1'});
    app.setPanel(SidePanel.properties);
    await tester.pumpAndSettle();
    expect(
      find.text(
        english ? 'Closed loop without terminals' : 'Uzavřený okruh bez vývodů',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(l10n.routeWithoutAConnectedDeviceTerminal),
      findsNothing,
    );
    expect(app.canUndo, isFalse);
  });

  _routingTest('idle Shift+R keeps the automatic tee drop connected', (
    tester,
    english,
  ) async {
    final source = junction.scene(crossing: false);
    final prepared = ProjectEngine(source)
      ..execute(JunctionPlacement(source, 'diagram', junction.tee).choices());
    final app = _editor(prepared.project);
    await _mountWorkspace(tester, app);
    final original = app.sheet;
    final origin = original.deviceById('north')!.position;
    final drop = AutoConnect.wires(
      original,
    ).singleWhere((wire) => wire.isAutomatic);
    final expected = moveSchematicSelection(original, {
      'north': origin,
    }, quarterTurns: -1);
    app.select({'north'});
    app.viewport.focus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(app.undoHistory, hasLength(1), reason: app.status);
    expect(app.sheet.toJson(), expected.toJson());
    expect(app.sheet.deviceById('north')!.rotation, 270);
    final retained = app.sheet.wires.singleWhere(
      (w) => w.joins(drop.from, drop.to),
    );
    expect(SheetRouting(app.sheet).route(retained).problem, isNull);
    app.undo();
    expect(app.sheet.toJson(), original.toJson());
    app.redo();
    expect(app.sheet.toJson(), expected.toJson());
    await tester.pumpAndSettle();
  });

  _routingTest('Enter only completes a wire at another terminal', (
    tester,
    english,
  ) async {
    final original = _project();
    final app = _editor(original)..setMode(CanvasMode.wire);
    await _mount(tester, app);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(60, 40));
    app.viewport.focus();
    await tester.pump();
    Future<void> confirm(Vec2 point) async {
      await mouse.moveTo(app.viewport.worldToLocal(point)!);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await tester.pump();
      expect(app.viewport.keyboardPoint, point);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }

    final ports = SheetRouting(app.sheet).ports;
    await confirm(ports[_a]!.point);
    await confirm(_via.first);
    expect(app.sheet.wires, isEmpty);
    expect(app.project, same(original));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(app.canUndo, isFalse);
    await confirm(ports[_a]!.point);
    for (final point in _via) {
      await confirm(point);
      expect(app.project, same(original));
    }
    await confirm(ports[_b]!.point);
    await mouse.removePointer();
    final wire = app.sheet.wires.single;
    expect((wire.from, wire.to), (_a, _b));
    expect(wire.waypoints, _via);
    expect(app.undoHistory, hasLength(1));
    expect(app.status, english ? 'Wire connected' : 'Připojen vodič');
  });

  _routingTest(
    'an automatic wire requires explicit conversion before dragging',
    (tester, english) async {
      final base = _project(x: 300);
      final app = _editor(base);
      final origin = await _mountWorkspace(tester, app);
      Offset at(Vec2 p) => origin + app.viewport.worldToLocal(p)!;
      final automatic = AutoConnect.wires(app.sheet).single;
      const start = Vec2(300, 300);
      const end = Vec2(360, 330);
      Future<void> pull() async {
        final gesture = await tester.startGesture(
          at(start),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveTo(at(end));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await pull();
      expect(app.selectedIds, {automatic.id});
      expect(app.project, same(base));
      expect(app.canUndo, isFalse);
      final convert =
          english ? 'Convert to manual wire' : 'Převést na ruční vodič';
      await tester.tapAt(at(start), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text(convert).last);
      await tester.pumpAndSettle();
      final manual = app.sheet.wires.single;
      expect(app.selectedIds, {manual.id});
      expect(manual.joins(automatic.from, automatic.to), isTrue);
      expect(manual.isAutomatic, isFalse);
      expect(app.undoHistory, hasLength(1));
      await pull();
      final changed = app.sheet.wires.single;
      expect(changed.waypoints.map((p) => p.x), [360, 360]);
      expect(changed.id, manual.id);
      expect(app.undoHistory, hasLength(2));
      app.setPanel(SidePanel.properties);
      await tester.pumpAndSettle();
      final straighten = find.text(
        english ? 'Straighten wire' : 'Narovnat vodič',
      );
      await tester.ensureVisible(straighten);
      await tester.pumpAndSettle();
      await tester.tap(straighten);
      await tester.pumpAndSettle();
      expect(app.sheet.wires.single.toJson(), manual.toJson());
      expect(app.undoHistory, hasLength(3));
      app.undo();
      expect(app.sheet.wires.single.toJson(), changed.toJson());
      app.undo();
      app.undo();
      await tester.pumpAndSettle();
      expect(app.sheet.wires, isEmpty);
      expect(AutoConnect.wires(app.sheet).single.id, automatic.id);
      app.select({automatic.id});
      await tester.pumpAndSettle();
      expect(find.text(convert), findsOneWidget);
    },
  );

  _routingTest('editing menu distributes three selected origins vertically', (
    tester,
    english,
  ) async {
    final original = _project(blocked: true);
    final app = _editor(original);
    await _mountWorkspace(tester, app);
    app.select({'q', 'k', 'f'});
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.toolGroup));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (w) =>
            w is CheckedPopupMenuItem &&
            w.child is Text &&
            (w.child as Text).data == l10n.editing,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.toolGroup));
    await tester.pumpAndSettle();
    final distribute = find.text(l10n.distributeVertically);
    await tester.ensureVisible(distribute);
    await tester.pumpAndSettle();
    await tester.tap(distribute);
    await tester.pumpAndSettle();
    expect(
      app.sheet.devices.singleWhere((d) => d.id == 'f').position,
      const Vec2(400, 325),
    );
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pumpAndSettle();
    expect(app.sheet.toJson(), original.pages.single.toJson());
  });

  _routingTest(
    'a turn while dragging re-evaluates the exact split before consent',
    (tester, english) async {
      final original = _project(blocked: true, x: 300);
      final app = _editor(original);
      final widgetOrigin = await _mountWorkspace(tester, app);
      Offset at(Vec2 p) => widgetOrigin + app.viewport.worldToLocal(p)!;
      final drag = await tester.startGesture(at(const Vec2(400, 300)));
      await drag.moveTo(at(const Vec2(300, 300)));
      await tester.pump();
      expect(find.text(l10n.moveIntoWire), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      expect(find.text(l10n.moveIntoWire), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      expect(find.text(l10n.moveIntoWire), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(app.project, same(original));
      expect(app.canUndo, isFalse);
      await tester.tap(find.widgetWithText(FilledButton, l10n.splitWire));
      await tester.pumpAndSettle();
      expect(app.sheet.deviceById('f')!.rotation, 180, reason: app.status);
      final wires = AutoConnect.wires(app.sheet);
      expect(wires, hasLength(2));
      expect(
        wires.any(
          (w) => w.joins(_a, const TerminalRef(deviceId: 'f', portId: 'out')),
        ),
        isTrue,
      );
      expect(
        wires.any(
          (w) => w.joins(_b, const TerminalRef(deviceId: 'f', portId: 'in')),
        ),
        isTrue,
      );
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.sheet, same(original.pages.single));
    },
  );

  _routingTest('a rotated group snaps the new pin, and right drag still pans', (
    tester,
    english,
  ) async {
    final base = _project(blocked: true);
    final s = base.pages.single;
    final original = base.copyWith(
      pages: [
        s.copyWith(
          devices: [
            s.devices.first.copyWith(position: const Vec2(303.5, 150)),
            s.devices[1].copyWith(position: const Vec2(617.5, 473.5)),
            s.devices.last,
          ],
        ),
      ],
    );
    final app = _editor(original)..select({'f', 'k'});
    await _mount(tester, app);
    const origin = Vec2(400, 300);
    final at = app.viewport.worldToLocal(origin)!;
    final pan = await tester.startGesture(
      at,
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await pan.moveBy(const Offset(40, 25));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await pan.up();
    await tester.pump();
    final start = app.viewport.worldToLocal(origin)!;
    expect(start, at + const Offset(40, 25));
    expect(app.project, same(original));
    final drag = await tester.startGesture(start);
    await drag.moveBy(const Offset(-106.6, 20));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(app.project, same(original));
    await drag.up();
    await tester.pump();
    final fuse = app.sheet.deviceById('f')!;
    expect(fuse.rotation, 90, reason: app.status);
    expect(fuse.position, const Vec2(293.5, 320));
    expect(worldPortPosition(fuse, 'in').x, 303.5);
    expect(app.sheet.deviceById('k')!.position, const Vec2(511, 493.5));
    expect(
      app.undoLabel,
      english ? 'Move and rotate selection' : 'Přesunutí a otočení výběru',
    );
    expect(app.undoHistory, hasLength(1));
  });

  testWidgets('R rotates the next placement even with a selection', (
    tester,
  ) async {
    final base = _project();
    final app =
        _editor(base)
          ..select({'q'})
          ..setMode(CanvasMode.place, kind: DeviceKind.fuse);
    final origin = await _mountWorkspace(tester, app);
    final at = origin + app.viewport.worldToLocal(const Vec2(750, 300))!;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at);
    app.viewport.focus();
    await tester.pump();
    expect(app.selectedIds, {'q'});
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(app.placingDevice!.rotation, 90);
    expect(app.sheet.deviceById('q')!.rotation, 0);
    expect(app.project, same(base));
    expect(app.canUndo, isFalse);
    await mouse.down(at);
    await mouse.up();
    await tester.pumpAndSettle();
    final placed = app.sheet.devices.last;
    expect(app.selectedIds, {placed.id});
    expect(placed.rotation, 90);
    expect(placed.position, const Vec2(750, 300));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(app.placingDevice!.rotation, 180);
    expect(app.sheet.devices.last, same(placed));
    expect(app.project.revision, base.revision + 1);
    expect(app.undoHistory, hasLength(1));
    await mouse.removePointer();
  });

  testWidgets('cancelling a press abandons the placement and any cut', (
    tester,
  ) async {
    final base = _project(x: 300);
    final app = _editor(base)..setMode(CanvasMode.place, kind: DeviceKind.fuse);
    await _mount(tester, app);
    for (final at in [const Offset(750, 300), const Offset(300, 300)]) {
      final gesture = await tester.startGesture(at);
      await tester.pump();
      expect(app.project, same(base));
      await gesture.cancel();
      await tester.pump();
      expect(app.viewport.hasActiveGesture, isFalse);
      expect(app.project, same(base));
      expect(app.canUndo, isFalse);
    }
    final press = await tester.startGesture(const Offset(750, 300));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await press.up();
    await tester.pump();
    expect(app.project, same(base));
    await tester.tapAt(const Offset(750, 300));
    await tester.pump();
    expect(app.sheet.devices, hasLength(3));
    expect(app.project.revision, base.revision + 1);
    expect(app.undoHistory, hasLength(1));
  });

  _routingTest('a blocked attachment rejects a split before drop', (
    tester,
    _,
  ) async {
    final base = blockedAttachmentProject();
    final app = _editor(base);
    await _mount(tester, app);
    final drag = await tester.startGesture(const Offset(300, 450));
    await drag.moveTo(const Offset(300, 240));
    await tester.pump();
    expect(find.text(l10n.connectionChangeRejected), findsOneWidget);
    expect(find.text(l10n.connectionsProposed), findsNothing);
    expect(find.text(l10n.moveIntoWire), findsNothing);
    await drag.up();
    await tester.pump();
    expect(find.text(l10n.splitWire), findsNothing);
    expect(app.project, same(base));
    expect(app.canUndo, isFalse);
  });

  testWidgets('Tab out of the canvas and Escape invalidate a pending cut', (
    tester,
  ) async {
    final base = _project(blocked: true, x: 300);
    final app = _editor(base);
    final origin = await _mountWorkspace(tester, app);
    final start = origin + app.viewport.worldToLocal(const Vec2(400, 300))!;
    final end = origin + app.viewport.worldToLocal(const Vec2(300, 300))!;
    await tester.dragFrom(start, end - start);
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, l10n.splitWire);
    final stale = tester.widget<FilledButton>(button).onPressed!;
    bool inCanvas() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<SchematicCanvas>() !=
        null;
    expect(inCanvas(), isTrue);
    for (var i = 0; i < 10 && inCanvas(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(inCanvas(), isFalse);
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>(),
      isNull,
    );
    expect(button, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    stale();
    await tester.pump();
    expect(app.viewport.hasActiveGesture, isFalse);
    expect(app.project, same(base));
    expect(app.canUndo, isFalse);
  });

  testWidgets('leaving a split invalidates its confirmation after returning', (
    tester,
  ) async {
    final project = _project(blocked: true, x: 300);
    final base = project.copyWith(
      pages: [...project.pages, Sheet(id: 'other', number: '2', name: 'Other')],
    );
    final app = _editor(base);
    await _mount(tester, app);
    final button = find.widgetWithText(FilledButton, l10n.splitWire);
    Future<void> checkExit(Future<void> Function() leave) async {
      await tester.dragFrom(const Offset(400, 300), const Offset(-100, 0));
      await tester.pumpAndSettle();
      final stale = tester.widget<FilledButton>(button).onPressed!;
      await leave();
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      stale();
      await tester.pump();
      expect(app.viewport.hasActiveGesture, isFalse);
      expect(app.project, same(base));
      expect(app.canUndo, isFalse);
    }

    await checkExit(() async => app.cancelTool());
    await checkExit(() async {
      final context = tester.element(find.byType(SchematicCanvas));
      final navigator = Navigator.of(context);
      final closed = showDialog<void>(
        context: context,
        requestFocus: false,
        builder: (_) => const AlertDialog(),
      );
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();
      await closed;
    });
    await checkExit(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    await checkExit(() async {
      for (final state in [ViewFocusState.unfocused, ViewFocusState.focused]) {
        tester.binding.handleViewFocusChanged(
          ViewFocusEvent(
            viewId: tester.view.viewId,
            state: state,
            direction: ViewFocusDirection.undefined,
          ),
        );
        await tester.pump();
      }
    });
    await checkExit(() async {
      app.setSheet('other', fitViewport: false);
      await tester.pump();
      app.setSheet('s', fitViewport: false);
    });
  });

  testWidgets('a rotated placement and its drag align pins on different axes', (
    tester,
  ) async {
    final base = _project().pages.single;
    final sheet = base.copyWith(
      devices: [
        base.devices.first.copyWith(position: const Vec2(303.5, 150)),
        base.devices.last.copyWith(position: const Vec2(506.5, 500)),
      ],
    );
    final project = testProject(
      id: 'rotated',
      name: 'Rotation',
      pages: [sheet],
    );
    final app = _editor(project)
      ..setMode(CanvasMode.place, kind: DeviceKind.fuse);
    await _mount(tester, app);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(310, 298));
    const at = Offset(293.4, 303);
    await mouse.moveTo(at);
    await tester.pump();
    app.rotateSelection();
    await tester.pump();
    expect(app.project, same(project));
    await mouse.down(at);
    await mouse.up();
    await tester.pump();
    final symbol = app.sheet.devices.last;
    expect(symbol.rotation, 90);
    expect(symbol.position, const Vec2(293.5, 300));
    expect(worldPortPosition(symbol, 'in'), const Vec2(303.5, 300));
    app.setMode(CanvasMode.select);
    await tester.pump();
    await mouse.down(const Offset(293.5, 300));
    await mouse.moveTo(const Offset(496.3, 302));
    await tester.pump();
    expect(app.sheet.devices.last, same(symbol));
    await mouse.up();
    await tester.pump();
    final moved = app.sheet.deviceById(symbol.id)!;
    expect(moved.position, const Vec2(496.5, 300));
    expect(worldPortPosition(moved, 'in'), const Vec2(506.5, 300));
    expect(app.undoHistory, hasLength(2));
    app.undo();
    expect(app.sheet.devices.last, same(symbol));
    app.undo();
    await mouse.removePointer();
    await tester.pump();
    expect(app.sheet, same(sheet));
  });

  testWidgets('a document change withdraws a pending split even when undone', (
    tester,
  ) async {
    final base = _project(blocked: true, x: 300);
    final app = _editor(base);
    await _mount(tester, app);
    await tester.dragFrom(const Offset(400, 300), const Offset(-100, 0));
    await tester.pump();
    expect(find.text(l10n.splitWire), findsOneWidget);
    expect(app.execute([const RenameProject('Renamed')], 'Rename'), isTrue);
    await tester.pump();
    expect(find.text(l10n.splitWire), findsNothing);
    app.undo();
    await tester.pump();
    expect(find.text(l10n.splitWire), findsNothing);
    expect(app.sheet, same(base.pages.single));
    expect(app.canUndo, isFalse);
  });

  _routingTest(
    'an off-grid placement previews its actual pins before a click',
    (tester, english) async {
      final source = _project();
      final sheet = source.pages.single;
      final original = source.copyWith(
        pages: [
          sheet.copyWith(
            devices: [
              sheet.devices.first.copyWith(position: const Vec2(303.5, 150)),
              sheet.devices.last,
            ],
          ),
        ],
      );
      final app = _editor(original)
        ..setMode(CanvasMode.place, kind: DeviceKind.fuse);
      await _mount(tester, app);
      final seed = app.placingDevice!;
      app.viewport.focus();
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(310, 298));
      const at = Offset(303.3, 302);
      await mouse.moveTo(at);
      await tester.pump();
      expect(
        find.text(english ? 'Proposed connections' : 'Navržené spoje'),
        findsOneWidget,
      );
      expect(find.text(l10n.moveNewConnections(1)), findsOneWidget);
      expect(app.project, same(original));
      expect(app.canUndo, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const ValueKey('move-preview')), findsNothing);
      expect(app.project, same(original));
      await mouse.moveTo(at + const Offset(.1, 0));
      await tester.pump();
      expect(find.text(l10n.moveNewConnections(1)), findsOneWidget);
      await mouse.down(at);
      await mouse.up();
      await tester.pump();
      final placed = app.sheet.deviceById(seed.id)!;
      expect(placed.position, const Vec2(303.5, 300));
      final branch = AutoConnect.wires(app.sheet).single;
      expect(
        branch.joins(_a, TerminalRef(deviceId: placed.id, portId: 'in')),
        isTrue,
      );
      expect(SheetRouting(app.sheet).route(branch).points, const [
        Vec2(303.5, 160),
        Vec2(303.5, 290),
      ]);
      expect(app.sheet.wires, isEmpty);
      expect(app.undoHistory, hasLength(1));
      app.undo();
      await mouse.removePointer();
      await tester.pump();
      expect(app.sheet, same(original.pages.single));
    },
  );

  _routingTest('drag and arrow previews reject the same net merge', (
    tester,
    english,
  ) async {
    final original = _project(x: 310);
    final app = _editor(original);
    await _mount(tester, app);
    final drag = await tester.startGesture(const Offset(300, 150));
    await drag.moveTo(const Offset(310, 150));
    await tester.pump();
    void rejected() {
      expect(
        find.text(
          english ? 'Connection change rejected' : 'Změna spojů zamítnuta',
        ),
        findsOneWidget,
      );
      expect(find.text(l10n.moveNewConnections(1)), findsOneWidget);
      expect(app.project, same(original));
      expect(app.canUndo, isFalse);
    }

    rejected();
    await drag.up();
    await tester.pump();
    final message = app.status;
    expect(
      message,
      contains(
        english ? 'would merge separate nets' : 'by propojila oddělené sítě',
      ),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    rejected();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(app.status, message);
    expect(app.project, same(original));
    expect(app.canUndo, isFalse);
    expect(find.byKey(const ValueKey('move-preview')), findsNothing);
  });

  testWidgets('cursor and nudge keep rotation in the active gesture', (
    tester,
  ) async {
    final original = _project();
    final app = _editor(original)..select({'q'});
    await _mountWorkspace(tester, app);
    app.viewport.focus();
    await tester.pumpAndSettle();
    Future<void> reverse() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    const right = LogicalKeyboardKey.arrowRight;
    await tester.sendKeyDownEvent(right);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(app.project, same(original));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(right);
    await tester.pumpAndSettle();
    expect(app.project, same(original));
    expect(app.undoHistory, isEmpty);
    app.select({'q'});
    app.viewport.focus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(right);
    await reverse();
    await tester.sendKeyRepeatEvent(right);
    await tester.pump();
    final rotated = app.viewport.selectionBounds('q');
    expect(app.viewport.keyboardPoint, isNull);
    expect(app.project, same(original));
    await tester.sendKeyUpEvent(right);
    await tester.pumpAndSettle();
    expect(app.sheet.deviceById('q')!.rotation, 270);
    expect(app.sheet.deviceById('q')!.position, const Vec2(320, 150));
    expect(app.viewport.selectionBounds('q'), rotated);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pumpAndSettle();
    expect(app.sheet, same(original.pages.single));
    app.select({'q'});
    app.viewport.focus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pump();
    final cursor = app.viewport.keyboardPoint!;
    await tester.sendKeyEvent(right);
    await reverse();
    expect(app.viewport.keyboardPoint, cursor + const Vec2(10, 0));
    expect(app.sheet.deviceById('q')!.position, const Vec2(300, 150));
    expect(app.sheet.deviceById('q')!.rotation, 270);
    expect(app.undoHistory, hasLength(1));
  });

  _routingTest('a keyboard split needs Enter and Escape leaves no edit', (
    tester,
    english,
  ) async {
    final original = _project(blocked: true, x: 300);
    final app = _editor(original);
    await _mountWorkspace(tester, app);
    final confirm = find.text(english ? 'Split wire' : 'Rozdělit vodič');
    Future<void> offer() async {
      app.select({'f'});
      app.viewport.focus();
      await tester.pumpAndSettle();
      const left = LogicalKeyboardKey.arrowLeft;
      await tester.sendKeyDownEvent(left);
      for (var i = 1; i < 10; i++) {
        await tester.sendKeyRepeatEvent(left);
      }
      await tester.pump();
      expect(find.text(l10n.moveIntoWire), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      expect(find.text(l10n.moveIntoWire), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(left);
      await tester.pumpAndSettle();
      expect(confirm, findsOneWidget, reason: app.status);
      expect(app.project, same(original));
      expect(app.undoHistory, isEmpty);
    }

    await offer();
    final stale =
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, l10n.splitWire),
            )
            .onPressed!;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(app.project, same(original));
    expect(app.canUndo, isFalse);
    await offer();
    stale();
    await tester.pumpAndSettle();
    expect(app.project, same(original));
    expect(confirm, findsOneWidget);
    await tester.sendKeyEvent(
      english ? LogicalKeyboardKey.numpadEnter : LogicalKeyboardKey.enter,
    );
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(app.undoHistory, hasLength(1), reason: app.status);
    expect(app.project.revision, original.revision + 1);
    expect(app.sheet.deviceById('f')!.position, const Vec2(300, 300));
    expect(app.sheet.deviceById('f')!.rotation, 180);
    expect(AutoConnect.wires(app.sheet), hasLength(2));
    app.undo();
    expect(app.sheet, same(original.pages.single));
  });

  testWidgets('a held arrow commits one edit and Escape cancels it', (
    tester,
  ) async {
    final original = _project();
    final app = _editor(original)..select({'q'});
    await _mount(tester, app);
    app.viewport.focus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    expect(app.project, same(original));
    expect(app.canUndo, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(app.project, same(original));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(app.sheet.deviceById('q')!.position, const Vec2(320, 150));
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pump();
    expect(app.sheet, same(original.pages.single));
  });

  for (final manual in [true, false]) {
    _routingTest('confirm a moved off-grid fuse on a wire, manual $manual', (
      tester,
      english,
    ) async {
      final original = testProject(
        id: 'wire',
        name: 'Split',
        pages: [
          Sheet(
            id: 's',
            number: '1',
            name: 'Sheet',
            showFrame: false,
            devices: [
              for (final (id, point) in const [
                ('q', Vec2(303.5, 150)),
                ('k', Vec2(303.5, 500)),
                ('f', Vec2(550, 300)),
              ])
                testBuiltin(
                  id: id,
                  kind: DeviceKind.fuse,
                  designation: '-F${id.toUpperCase()}',
                  position: point,
                ),
            ],
            wires: [
              if (manual)
                Wire(
                  id: 'target',
                  from: _a,
                  to: _b,
                  waypoints: const [Vec2(303.5, 220), Vec2(303.5, 420)],
                ),
            ],
          ),
        ],
      );
      final app = _editor(original);
      await _mount(tester, app);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(555, 310));
      final confirm = find.text(english ? 'Split wire' : 'Rozdělit vodič');
      Future<void> offer() async {
        const start = Offset(550, 300);
        await mouse.moveTo(start);
        await mouse.down(start);
        await mouse.moveTo(const Offset(303.4, 301));
        await tester.pump();
        expect(find.text(l10n.moveIntoWire), findsOneWidget);
        expect(find.textContaining(l10n.moveNewConnections(2)), findsOneWidget);
        expect(
          find.textContaining(l10n.moveLostConnections(1)),
          findsOneWidget,
        );
        expect(confirm, findsNothing);
        await mouse.up();
        await tester.pump();
        expect(confirm, findsOneWidget, reason: app.status);
        expect(find.text(l10n.confirmWireSplit), findsOneWidget);
        expect(app.project, same(original));
        expect(app.canUndo, isFalse);
      }

      await offer();
      await tester.tap(find.text(l10n.cancel));
      await tester.pump();
      expect(confirm, findsNothing);
      await offer();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(confirm, findsNothing);
      await offer();
      await tester.tapAt(const Offset(800, 550));
      await tester.pump();
      expect(confirm, findsNothing);
      await offer();
      await tester.tap(confirm);
      await tester.pump();
      expect(confirm, findsNothing);
      expect(app.undoHistory, hasLength(1), reason: app.status);
      expect(app.project.revision, original.revision + 1);
      expect(app.sheet.deviceById('f')!.position, const Vec2(303.5, 300));
      void check(EcadProject project) {
        final page = project.pages.single;
        expect(page.wires, hasLength(manual ? 2 : 0));
        final wires = AutoConnect.wires(page);
        expect(wires, hasLength(2));
        final first = wires.singleWhere(
          (w) => w.joins(_a, const TerminalRef(deviceId: 'f', portId: 'in')),
        );
        final second = wires.singleWhere(
          (w) => w.joins(_b, const TerminalRef(deviceId: 'f', portId: 'out')),
        );
        expect(first.waypoints, manual ? const [Vec2(303.5, 220)] : isEmpty);
        expect(second.waypoints, manual ? const [Vec2(303.5, 420)] : isEmpty);
        final nets = ConnectivityIndex.build(project);
        expect(
          nets.connected(nets.portNodes[_a]!, nets.portNodes[_b]!),
          isFalse,
        );
      }

      check(app.project);
      check(EcadProject.fromJson(jsonDecode(jsonEncode(app.project))));
      app.undo();
      await tester.pump();
      expect(app.sheet, same(original.pages.single));
      app.redo();
      await tester.pump();
      check(app.project);
      await mouse.removePointer();
    });
  }

  for (final item in ['device', 'continuation', 'corner']) {
    _routingTest(
      'a $item drag marks both automatic changes before a refused drop',
      (tester, english) async {
        final original = testProject(
          id: 'p',
          name: 'Preview',
          pages: [
            Sheet(
              id: 's',
              number: '1',
              name: 'Sheet',
              showFrame: false,
              devices: [
                if (item == 'device')
                  testBuiltin(
                    id: 'm',
                    kind: DeviceKind.breaker,
                    designation: '-Q1',
                    position: const Vec2(300, 150),
                  ),
                testBuiltin(
                  id: 'b',
                  kind: DeviceKind.breaker,
                  designation: '-Q2',
                  position: const Vec2(300, 500),
                ),
                testBuiltin(
                  id: 'c',
                  kind: DeviceKind.breaker,
                  designation: '-Q3',
                  position: const Vec2(600, 500),
                ),
              ],
              continuations: [
                if (item == 'continuation')
                  const ContinuationMarker(
                    id: 'm',
                    linkId: 'link',
                    direction: PortSide.bottom,
                    position: Vec2(300, 150),
                  ),
              ],
              corners: [
                if (item == 'corner')
                  const ConnectionCorner(id: 'm', position: Vec2(300, 150)),
              ],
            ),
          ],
        ).copyWith(
          continuationLinks: [
            if (item == 'continuation')
              const ContinuationLink(id: 'link', label: 'L'),
          ],
        );
        final app = _editor(original);
        await _mount(tester, app);
        final pointer = await tester.startGesture(const Offset(300, 150));
        await pointer.moveTo(const Offset(600, 150));
        await tester.pump();
        expect(
          find.textContaining(
            english ? '− Lost connections (1)' : '− Zanikající spoje (1)',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            english ? '+ New connections (1)' : '+ Nové spoje (1)',
          ),
          findsOneWidget,
        );
        final added = <Rect>[], removed = <Rect>[];
        expect(
          find
              .descendant(
                of: find.byType(SchematicCanvas),
                matching: find.byType(CustomPaint),
              )
              .first,
          paints..everything((method, args) {
            if (method == #drawPath) {
              final color = (args.last as Paint).color.toARGB32();
              final path = args.first as Path;
              if (color == 0xffc62828) removed.add(path.getBounds());
              if (color == 0xff008362) added.add(path.getBounds());
            }
            return true;
          }),
        );
        expect(removed.length, greaterThan(1));
        expect(removed.map((r) => r.left), everyElement(300));
        expect(added.single.left, 600);
        expect(added.single.bottom, 490);
        expect(app.project, same(original));
        expect(app.canUndo, isFalse);
        await pointer.up();
        await tester.pump();
        const en = 'would break an existing connection';
        const cs = 'přerušila stávající spojení';
        expect(app.status, contains(english ? en : cs));
        Languages.current = english ? 'cs' : 'en';
        expect(app.status, contains(english ? cs : en));
        expect(app.project, same(original));
        expect(app.canUndo, isFalse);
        expect(find.byKey(const ValueKey('move-preview')), findsNothing);
      },
    );
  }

  _routingTest(
    'the preview and the refused drop explain an unintended net merge',
    (tester, english) async {
      final original = _project();
      final app = _editor(original);
      await _mount(tester, app);
      final pointer = await tester.startGesture(const Offset(300, 150));
      await pointer.moveTo(const Offset(500, 150));
      await tester.pump();
      expect(
        find.text(english ? '+ New connections (1)' : '+ Nové spoje (1)'),
        findsOneWidget,
      );
      await pointer.up();
      await tester.pump();
      expect(
        app.status,
        contains(
          english ? 'would merge separate nets' : 'by propojila oddělené sítě',
        ),
      );
      expect(app.project, same(original));
      expect(app.canUndo, isFalse);
    },
  );

  testWidgets(
    'a group drag keeps the gap between the corner and the moved wire',
    (tester) async {
      final source = _project().pages.single;
      final sheet = source.copyWith(
        devices: [
          source.devices.first.copyWith(
            position: const Vec2(100, 200),
            rotation: 270,
          ),
          source.devices.last.copyWith(
            position: const Vec2(500, 200),
            rotation: 270,
          ),
        ],
        corners: const [ConnectionCorner(id: 'turn', position: Vec2(330, 250))],
        wires: [Wire(id: 'manual', from: _a, to: _b)],
      );
      final project = testProject(id: 'p', name: 'Group move', pages: [sheet]);
      final app = _editor(project)..select({'q', 'k', 'turn'});
      await _mount(tester, app);
      final drag = await tester.startGesture(const Offset(100, 200));
      await drag.moveTo(const Offset(100, 150));
      await tester.pump();
      expect(
        find.textContaining('Roh by přerušil původní vodič'),
        findsNothing,
      );
      expect(find.textContaining('Zanikající spoje'), findsNothing);
      expect(find.textContaining('Nové spoje'), findsNothing);
      expect(app.project, same(project));
      await drag.up();
      await tester.pump();
      expect(app.project.revision, 1, reason: app.status);
      expect(app.sheet.devices.map((d) => d.position), const [
        Vec2(100, 150),
        Vec2(500, 150),
      ]);
      expect(app.sheet.corners.single.position, const Vec2(330, 200));
      expect(app.sheet.wires.single.joins(_a, _b), isTrue);
      final nets = ConnectivityIndex.build(app.project);
      expect(nets.connected(nets.portNodes[_a]!, nets.portNodes[_b]!), isTrue);
      expect(
        SheetRouting(app.sheet).route(app.sheet.wires.single).points,
        const [Vec2(110, 150), Vec2(490, 150)],
      );
    },
  );

  for (final ambiguous in [false, true]) {
    _routingTest(
      'unverified route warnings select an empty path only on a unique hit, ambiguous $ambiguous',
      (tester, english) async {
        final source = _project(x: 300, blocked: true).pages.single;
        final sheet = source.copyWith(
          devices: [
            source.devices.first,
            source.devices[1].copyWith(position: const Vec2(300, 900000)),
            source.devices.last.copyWith(
              position: const Vec2(300, 300),
              mode: OccurrenceMode.reference,
            ),
            if (ambiguous) ...[
              testBuiltin(
                id: 'left',
                kind: DeviceKind.breaker,
                designation: '-Q2',
                position: const Vec2(100, 300),
                rotation: 270,
              ),
              testBuiltin(
                id: 'right',
                kind: DeviceKind.breaker,
                designation: '-Q3',
                position: const Vec2(900000, 300),
                rotation: 270,
              ),
            ],
          ],
          wires: [
            Wire(id: 'long', from: _a, to: _b),
            if (ambiguous)
              Wire(
                id: 'cross',
                from: const TerminalRef(deviceId: 'left', portId: 'out'),
                to: const TerminalRef(deviceId: 'right', portId: 'in'),
              ),
          ],
        );
        final project = testProject(id: 'p', name: 'Warning', pages: [sheet]);
        final app = _editor(project);
        await _mount(tester, app);
        for (final wire in sheet.wires) {
          final route = SheetRouting(sheet).route(wire);
          expect(route.points, isEmpty);
          expect(route.conflict, const Vec2(300, 300));
        }
        await tester.tapAt(const Offset(300, 230));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.pump();
        expect(app.project, same(project));
        await tester.tapAt(const Offset(306, 300));
        await tester.pump();
        expect(app.selectedIds, isEmpty);
        if (ambiguous) {
          expect(
            app.status,
            contains(english ? 'Several wires' : 'více vodičů'),
          );
          expect(
            app.status,
            contains(english ? 'exclamation mark' : 'vykřičníku'),
          );
          Languages.current = english ? 'cs' : 'en';
          expect(
            app.status,
            contains(english ? 'vykřičníku' : 'exclamation mark'),
          );
        } else {
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('select-long')));
          await tester.pumpAndSettle();
          expect(app.selectedIds, {'long'});
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.pump();
        if (ambiguous) {
          expect(app.project, same(project));
        } else {
          expect(app.sheet.wires, isEmpty);
          expect(app.sheet.devices, hasLength(3));
          app.undo();
          expect(app.sheet.wires.single.id, 'long');
        }
      },
    );
  }

  _routingTest('a long detour is marked as unverified only during the drag', (
    tester,
    english,
  ) async {
    final source = _project(x: 300, blocked: true);
    final sheet = source.pages.single;
    final project = source.copyWith(
      pages: [
        sheet.copyWith(
          devices: [
            sheet.devices.first,
            sheet.devices[1].copyWith(position: const Vec2(300, 14000)),
            sheet.devices.last.copyWith(position: const Vec2(300, 7000)),
          ],
          wires: [Wire(id: 'long', from: _a, to: _b)],
        ),
      ],
    );
    final app = _editor(project);
    await _mount(tester, app);
    final pointer = await tester.startGesture(const Offset(300, 150));
    await pointer.moveTo(const Offset(300, 180));
    await tester.pump();
    final hint =
        english
            ? 'Unverified route · Release to finish checking'
            : 'Neověřená trasa · Ověří se po puštění';
    expect(find.text(hint), findsOneWidget);
    expect(app.project, same(project));
    await pointer.up();
    await tester.pump();
    expect(find.textContaining(hint), findsNothing);
    expect(app.project.revision, 1, reason: app.status);
    final route = SheetRouting(app.sheet).route(app.sheet.wires.single);
    expect(route.conflict, isNull);
    expect(route.unverified, isFalse);
    expect(route.points.length, greaterThan(2));
  });

  testWidgets('dragging back clears the warning before release', (
    tester,
  ) async {
    final app = _editor(_project(x: 300));
    await _mount(tester, app);
    final pointer = await tester.startGesture(const Offset(300, 150));
    await pointer.moveTo(const Offset(460, 150));
    await tester.pump();
    expect(find.textContaining('Zanikající spoje'), findsOneWidget);
    expect(find.textContaining('Nové spoje'), findsNothing);
    await pointer.moveTo(const Offset(300, 210));
    await tester.pump();
    expect(find.byKey(const ValueKey('move-preview')), findsNothing);
    await pointer.up();
    await tester.pump();
    expect(app.sheet.devices.first.position, const Vec2(300, 210));
    expect(AutoConnect.automaticWires(app.sheet).single.joins(_a, _b), isTrue);
    expect(app.undoHistory, hasLength(1));
  });

  test('assistant resolves terminal names and reports the nets in preview', () {
    final project = _project();
    final assistant = AssistantService();
    final proposal = assistant.fromActions(
      [_connect],
      project: project,
      sheetId: 's',
    );
    expect(proposal.canApply, isTrue, reason: proposal.message);
    expect(proposal.message, contains('Spojí se sítě [-Q1:2] a [-K1:1]'));
    final preview = proposal.preview(project);
    final wire = preview.pages.single.wires.single;
    expect((wire.from, wire.to), (_a, _b));
    expect(wire.waypoints, _via);
    final engine = ProjectEngine(project)..execute(proposal.commands);
    expect(engine.project.toJson(), preview.toJson());
    final again = assistant.propose(
      'Propoj -K1:1 a -Q1:2',
      project: preview,
      sheetId: 's',
    );
    expect(again.code, 'duplicate_connection');
    expect(again.canApply, isFalse);
  });

  test('local commands preserve distinct accented designations', () {
    final base = _project(x: 300);
    final project = base.copyWith(
      components: [
        base.components.first.copyWith(designation: '-Ž1'),
        base.components.last.copyWith(designation: '-Z1'),
      ],
    );
    final assistant = AssistantService();
    for (final prompt in [
      'Prosím propoj -Ž1:2 a -Z1:1',
      'Přidej pojistku do vodiče mezi -Ž1:2 a -Z1:1',
    ]) {
      final result = assistant.propose(prompt, project: project, sheetId: 's');
      expect(result.canApply, isTrue, reason: result.message);
      final command = result.commands.last;
      final ends = switch (command) {
        Connect(:final wire) => (wire.from, wire.to),
        InsertIntoWire(:final from, :final to) => (from, to),
        _ => fail('Missing connection or insertion'),
      };
      expect(ends, (_a, _b));
    }
  });

  test('assistant, wire preview and editor take the same detour', () {
    final project = _project(blocked: true);
    final proposal = AssistantService().fromActions(
      [_connect],
      project: project,
      sheetId: 's',
    );
    expect(proposal.canApply, isTrue, reason: proposal.message);
    final preview = proposal.preview(project);
    final sheet = preview.pages.single;
    final wire = sheet.wires.single;
    final route = SheetRouting(sheet).route(wire);
    expect(route.conflict, isNull);
    expect(route.points.length, greaterThan(4));
    expect(wire.waypoints, _via);
    final transient = SheetRouting.previewConnection(
      project.pages.single,
      _a,
      const Vec2(500, 490),
      to: _b,
      via: _via,
    );
    expect(transient.unverified, isFalse);
    expect(transient.points, route.points);
    final engine = ProjectEngine(project)..execute(proposal.commands);
    expect(engine.project.toJson(), preview.toJson());
    final app = _editor(project)..connect(_a, _b, _via);
    expect(
      app.resolver.wirePath(app.sheet, app.sheet.wires.single),
      route.points,
    );
    expect(app.undoHistory, hasLength(1));
  });

  test('assistant and editor reject the same blocked waypoint', () {
    final project = _project(blocked: true);
    const via = [Vec2(300, 300), Vec2(400, 300), Vec2(500, 300)];
    final proposal = AssistantService().fromActions(
      [
        {
          ..._connect,
          'via': [for (final p in via) p.toJson()],
        },
      ],
      project: project,
      sheetId: 's',
    );
    expect(proposal.code, 'no_route');
    expect(proposal.message, contains('Posuňte přístroj'));
    expect(proposal.preview(project), same(project));
    final app = _editor(project)..connect(_a, _b, via);
    expect(app.status, proposal.message);
    expect(app.project, same(project));
    expect(app.canUndo, isFalse);
  });

  testWidgets(
    'intermediate clicks preview one wire and Escape discards every point',
    (tester) async {
      final app = _editor(_project())..setMode(CanvasMode.wire);
      await _mount(tester, app);
      final before = app.project;
      Future<void> start() async {
        for (final point in const [
          Offset(300, 160),
          Offset(302, 298),
          Offset(501, 301),
        ]) {
          await tester.tapAt(point);
          await tester.pump();
        }
      }

      await start();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(500, 460));
      await mouse.moveTo(const Offset(500, 480));
      await tester.pump();
      final bounds = <Rect>[];
      expect(
        find
            .descendant(
              of: find.byType(SchematicCanvas),
              matching: find.byType(CustomPaint),
            )
            .first,
        paints..everything((method, args) {
          if (method == #drawPath &&
              ((args.last as Paint).strokeWidth - 1.6).abs() < .001) {
            bounds.add((args.first as Path).getBounds());
          }
          return true;
        }),
      );
      final preview = bounds.reduce((a, b) => a.expandToInclude(b));
      expect(preview.top, 160);
      expect(preview.bottom, greaterThan(474));
      expect(preview.left, 300);
      expect(preview.right, 500);
      await mouse.removePointer();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(app.project, same(before));
      await start();
      await tester.tapAt(const Offset(500, 490));
      await tester.pump();
      expect(app.sheet.wires.single.waypoints, _via);
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.sheet.wires, isEmpty);
      await tester.pump();
    },
  );
  const insert = {
    'op': 'insert_into_wire',
    'kind': 'fuse',
    'from': '-Q1:2',
    'to': '-K1:1',
  };
  for (final manual in [true, false]) {
    testWidgets(
      'a highlighted ${manual ? 'manual' : 'automatic'} run accepts one click and one undo',
      (tester) async {
        final app = _editor(_project(x: 300));
        if (manual) {
          app.connect(_a, _b);
          app.connect(_b, _a);
          expect(app.sheet.wires, hasLength(1));
        }
        final original = app.sheet;
        final history = app.undoHistory.length;
        app.setTerminalTool({PortSide.top, PortSide.bottom}, strip: null);
        await _mount(tester, app);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(298, 290));
        await mouse.moveTo(const Offset(300, 300));
        await tester.pump();
        expect(find.text('Klik vloží do vodiče'), findsOneWidget);
        final highlights = <Path>[];
        expect(
          find
              .descendant(
                of: find.byType(SchematicCanvas),
                matching: find.byType(CustomPaint),
              )
              .first,
          paints..everything((method, args) {
            if (method == #drawPath && (args.last as Paint).strokeWidth == 2) {
              highlights.add(args.first as Path);
            }
            return true;
          }),
        );
        expect(
          highlights.any(
            (p) => p.getBounds() == const Rect.fromLTRB(300, 160, 300, 490),
          ),
          isTrue,
        );
        expect(app.sheet, same(original));
        await mouse.down(const Offset(300, 300));
        await mouse.up();
        await tester.pump();
        expect(app.sheet.devices, hasLength(3), reason: app.status);
        final terminal = app.sheet.devices.last;
        final top = TerminalRef(deviceId: terminal.id, portId: 'top'),
            bottom = TerminalRef(deviceId: terminal.id, portId: 'bottom');
        final wires = app.resolver.wires(app.sheet);
        expect(wires, hasLength(2));
        expect(wires.any((w) => w.joins(_a, top)), isTrue);
        expect(wires.any((w) => w.joins(_b, bottom)), isTrue);
        expect(app.sheet.wires, hasLength(manual ? 2 : 0));
        expect(app.undoHistory, hasLength(history + 1));
        final svg = app.exporter.svg(app.project);
        expect(svg, contains('points="300,160 300,290"'));
        expect(svg, contains('points="300,310 300,490"'));
        expect(svg, isNot(contains('points="300,160 300,490"')));
        app.undo();
        await mouse.removePointer();
        await tester.pump();
        expect(app.sheet, same(original));
        expect(app.project.terminalStrips, isEmpty);
      },
    );

    test(
      'assistant inserts a fuse into a ${manual ? 'manual' : 'derived'} run',
      () {
        final app = _editor(_project(x: 300));
        if (manual) app.connect(_a, _b);
        final before = app.project;
        for (final proposal in [
          app.assistant.fromActions([insert], project: before, sheetId: 's'),
          app.assistant.propose(
            'Vlož pojistku do vodiče mezi -Q1:2 a -K1:1',
            project: before,
            sheetId: 's',
          ),
          app.assistant.fromActions(
            [
              {...insert, 'x': 300, 'y': 250, 'from': '-K1:1', 'to': '-Q1:2'},
            ],
            project: before,
            sheetId: 's',
          ),
        ]) {
          expect(proposal.canApply, isTrue, reason: proposal.message);
          final candidate = proposal.preview(before);
          expect(candidate.toJson(), proposal.preview(before).toJson());
          final sheet = candidate.pages.single;
          expect(sheet.wires, hasLength(manual ? 2 : 0));
          expect(AutoConnect.wires(sheet), hasLength(2));
          final device = sheet.devices.last;
          expect(device.kind, DeviceKind.fuse);
          expect(device.position.x, 300);
          expect(device.position.y, inInclusiveRange(250, 340));
          final index = ConnectivityIndex.build(candidate);
          expect(
            index.connected(index.portNodes[_a]!, index.portNodes[_b]!),
            isFalse,
          );
          expect(app.project, same(before));
        }
      },
    );
  }

  test(
    'network and insertion details of one proposal follow the interface',
    () {
      final language = Languages.current;
      addTearDown(() => Languages.current = language);
      Languages.current = 'en';
      final proposal = AssistantService().fromActions(
        [
          _connect,
          {...insert, 'x': 400, 'y': 300},
        ],
        project: _project(),
        sheetId: 's',
      );
      expect(proposal.canApply, isTrue, reason: proposal.message);
      final english = proposal.message;
      final label = proposal.label;
      expect(english, contains('Nets [-Q1:2] and [-K1:1] will be joined.'));
      expect(english, contains('into wire -Q1:2 – -K1:1 at (400.0, 300.0)'));
      Languages.current = 'cs';
      expect(proposal.label, isNot(label));
      expect(proposal.message, contains('Spojí se sítě [-Q1:2] a [-K1:1]'));
      expect(proposal.message, contains('Vložení do vodiče -Q1:2 – -K1:1'));
      expect(proposal.message, contains('bod (x = 400,0, y = 300,0)'));
      Languages.current = 'en';
      expect(proposal.message, english);
    },
  );

  test('assistant can cut the middle run of its own new connection', () {
    final project = _project();
    final proposal = AssistantService().fromActions(
      [
        _connect,
        {...insert, 'x': 400, 'y': 300},
      ],
      project: project,
      sheetId: 's',
    );
    expect(proposal.canApply, isTrue, reason: proposal.message);
    final sheet = proposal.preview(project).pages.single;
    final f = sheet.devices.last;
    expect(f.position, const Vec2(400, 300));
    expect(f.rotation, 270);
    expect(sheet.wires.first.waypoints, const [Vec2(300, 300)]);
    expect(sheet.wires.last.waypoints, const [Vec2(500, 300)]);
    expect(
      sheet.wires.first.id,
      (proposal.commands.last as InsertIntoWire).firstWireId,
    );
    expect(
      sheet.wires.last.id,
      (proposal.commands.last as InsertIntoWire).secondWireId,
    );
  });

  test(
    'a wrong coordinate never falls back to another point or ordinary placement',
    () {
      final project = _project(x: 300);
      final assistant = AssistantService();
      for (final action in [
        {...insert, 'x': 330, 'y': 250},
        {...insert, 'x': 300},
        {...insert, 'kind': 'threePoleBreaker'},
        {...insert, 'to': '-K1:2'},
        {...insert, 'from': '-Q100:2'},
        {...insert, 'unexpected': true},
      ]) {
        final proposal = assistant.fromActions(
          [action],
          project: project,
          sheetId: 's',
        );
        expect(proposal.canApply, isFalse, reason: action.toString());
        expect(proposal.preview(project), same(project));
      }
    },
  );

  test(
    'automatic placement skips an occupied crossing and explicit placement rejects it',
    () {
      final base = _project(x: 300);
      final s = base.pages.single;
      final project = base.copyWith(
        continuationLinks: const [
          ContinuationLink(id: 'l', label: 'L'),
          ContinuationLink(id: 'r', label: 'R'),
        ],
        pages: [
          s.copyWith(
            continuations: const [
              ContinuationMarker(
                id: 'left',
                linkId: 'l',
                position: Vec2(100, 330),
                direction: PortSide.right,
              ),
              ContinuationMarker(
                id: 'right',
                linkId: 'r',
                position: Vec2(700, 330),
                direction: PortSide.left,
              ),
            ],
          ),
        ],
      );
      expect(AutoConnect.wires(project.pages.single), hasLength(2));
      final assistant = AssistantService();
      final explicit = assistant.fromActions(
        [
          {...insert, 'x': 300, 'y': 330},
        ],
        project: project,
        sheetId: 's',
      );
      expect(explicit.canApply, isFalse);
      final proposal = assistant.fromActions(
        [insert],
        project: project,
        sheetId: 's',
      );
      expect(proposal.canApply, isTrue, reason: proposal.message);
      final sheet = proposal.preview(project).pages.single;
      expect((sheet.devices.last.position.y - 330).abs(), greaterThan(10));
      final after = AutoConnect.wires(sheet);
      expect(after, hasLength(3));
      expect(
        after.any(
          (w) => w.joins(
            const ContinuationRef(markerId: 'left'),
            const ContinuationRef(markerId: 'right'),
          ),
        ),
        isTrue,
      );
    },
  );

  testWidgets('an unsuitable device on a run stays blocked', (tester) async {
    final app = _editor(_project(x: 300))
      ..setMode(CanvasMode.place, kind: DeviceKind.threePoleBreaker);
    final before = app.project;
    await _mount(tester, app);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(300, 280));
    await mouse.moveTo(const Offset(300, 300));
    await tester.pump();
    expect(find.text('Klik vloží do vodiče'), findsNothing);
    await tester.tapAt(const Offset(300, 300));
    expect(app.project, same(before));
    expect(app.status, contains('obsazené'));
    await mouse.removePointer();
  });
}
