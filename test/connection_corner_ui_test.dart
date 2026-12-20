// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/app/workspace_controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/editor/drawing_cursor.dart';
import 'package:open_ecad/widgets/drawing_cursor_dialog.dart';
import 'package:open_ecad/editor/wire_hover_overlay.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'wiring_fixtures.dart';
import 'tooltip_finder.dart';

class MemoryPersistence extends ProjectPersistence {
  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async => 'memory';
}

void screen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1700, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Offset at(WidgetTester tester, Vec2 point) =>
    tester.getRect(find.byType(SchematicCanvas)).center +
    Offset(point.x - 550, point.y - 390);

Future<void> shortcut(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  EditorController emptyEditor() {
    final app = EditorController(
      initialProject: EcadProject(
        id: 'p',
        name: 'Wiring',
        pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
      ),
      persistence: MemoryPersistence(),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  testWidgets('a shared port point cannot start or finish a wire', (
    tester,
  ) async {
    screen(tester);
    final app = emptyEditor();
    for (final point in const [
      Vec2(400, 300),
      Vec2(400, 320),
      Vec2(400, 150),
      Vec2(400, 500),
      Vec2(700, 300),
    ]) {
      app.placeTerminal(point);
    }
    final before = app.project;
    expect(app.sheet.devices, hasLength(5));
    expect(AutoConnect.automaticWires(app.sheet), hasLength(3));
    await tester.pumpWidget(OpenEcadApp(controller: app));
    app.viewport.reset();
    await tester.pumpAndSettle();
    app.setMode(CanvasMode.wire);
    await tester.pump();
    for (final point in const [
      Vec2(400, 310),
      Vec2(700, 290),
      Vec2(400, 310),
    ]) {
      app.reportStatus('Vodič');
      await tester.tapAt(at(tester, point));
      await tester.pump();
      expect(app.project, same(before));
      if (point == const Vec2(400, 310)) {
        expect(app.status, contains('více vývodů'));
      }
    }
    expect(app.sheet.wires, isEmpty);
    expect(AutoConnect.automaticWires(app.sheet), hasLength(3));
    await tester.pumpAndSettle();
  });

  testWidgets('a crossing cannot select a wire for deletion or take a corner', (
    tester,
  ) async {
    screen(tester);
    final app = emptyEditor();
    app.setTerminalTool({PortSide.right, PortSide.left}, strip: null);
    app.placeTerminal(const Vec2(200, 300));
    app.placeTerminal(const Vec2(600, 300));
    app.setTerminalTool({PortSide.top, PortSide.bottom}, strip: null);
    app.placeTerminal(const Vec2(400, 100));
    app.placeTerminal(const Vec2(400, 500));
    TerminalRef port(int i, String id) =>
        TerminalRef(deviceId: app.sheet.devices[i].id, portId: id);
    const crossing = Vec2(400, 300);
    void rejectCorner() {
      final before = app.project;
      app.placeCorner(crossing);
      expect(app.status, contains('více vodičů'));
      expect(app.project, same(before));
    }

    rejectCorner();
    app.connect(port(0, 'right'), port(1, 'left'));
    rejectCorner();
    app.connect(port(2, 'bottom'), port(3, 'top'));
    expect(app.sheet.wires, hasLength(2));
    rejectCorner();
    final before = app.project;
    app.setMode(CanvasMode.wire);
    await tester.pumpWidget(OpenEcadApp(controller: app));
    app.viewport.reset();
    await tester.pumpAndSettle();
    app.reportStatus('Vodič');
    await tester.tapAt(at(tester, crossing));
    await tester.pump();
    expect(app.status, contains('více vodičů'));
    app.setMode(CanvasMode.select);
    await tester.pump();
    await tester.tapAt(at(tester, const Vec2(300, 300)));
    await tester.pump();
    app.reportStatus('Výběr');
    await tester.tapAt(at(tester, crossing));
    await tester.pump();
    expect(app.status, contains('více vodičů'));
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();
    expect(app.project, same(before));
    app.undo();
    expect(app.sheet.wires, hasLength(1));
    expect(AutoConnect.wires(app.sheet), hasLength(2));
    await tester.pumpAndSettle();
  });

  test('a second corner cannot replace two automatic connections', () {
    final app = EditorController(
      initialProject: wiringScene(),
      persistence: MemoryPersistence(),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    const position = Vec2(400, 300);
    app.placeCorner(position);
    final connected = app.project;
    expect(AutoConnect.automaticWires(app.sheet), hasLength(2));
    app.placeCorner(position);
    expect(app.status, contains('už je spojovací roh'));
    expect(app.project, same(connected));
    expect(app.sheet.corners, hasLength(1));
    expect(AutoConnect.automaticWires(app.sheet), hasLength(2));
    app.undo();
    expect(app.sheet.corners, isEmpty);
    expect(AutoConnect.wires(app.sheet), isEmpty);
  });

  for (final orientation in CornerOrientation.values) {
    testWidgets(
      'menu inserts ${orientation.glyph}, edits a real connection and reopens it',
      (tester) async {
        screen(tester);
        final app = EditorController(
          initialProject: wiringScene(orientation: orientation),
          persistence: MemoryPersistence(),
        );
        addTearDown(app.dispose);
        await tester.pumpWidget(OpenEcadApp(controller: app));
        app.viewport.reset();
        await tester.pumpAndSettle();
        await tester.tap(findTooltip('Spojovací roh'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Spojovací roh ${orientation.glyph}'));
        await tester.pumpAndSettle();
        await tester.tapAt(at(tester, const Vec2(402, 302)));
        await tester.pump();
        final corner = app.sheet.corners.single;
        expect(corner.position, const Vec2(400, 300));
        expect(corner.orientation, orientation);
        expect(app.sheet.wires, isEmpty);
        expect(AutoConnect.wires(app.sheet), hasLength(2));
        final r = ProjectResolver(app.project);
        expect(
          ConnectivityIndex.build(app.project).connected(
            r.nodeFor(
              app.sheet,
              const TerminalRef(deviceId: 'a', portId: 'p'),
            )!,
            r.nodeFor(
              app.sheet,
              const TerminalRef(deviceId: 'b', portId: 'p'),
            )!,
          ),
          isTrue,
        );
        expect(app.project.components, hasLength(2));
        final reopened = EcadProject.fromJson(
          jsonDecode(jsonEncode(app.project.toJson())),
        );
        expect(AutoConnect.wires(reopened.pages.single), hasLength(2));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(app.mode, CanvasMode.select);
        await tester.tapAt(at(tester, const Vec2(400, 300)));
        final before = app.project;
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pump();
        expect(app.status, contains('přerušila stávající spojení'));
        expect(app.project, same(before));
        for (final wire in AutoConnect.automaticWires(app.sheet)) {
          app.connect(wire.from, wire.to);
        }
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pump();
        expect(app.sheet.corners.single.orientation, orientation.rotated);
        await shortcut(tester, LogicalKeyboardKey.keyZ);
        expect(app.sheet.corners.single.orientation, orientation);
        final drag = await tester.startGesture(
          at(tester, const Vec2(400, 300)),
        );
        await drag.moveBy(const Offset(30, 20));
        await tester.pump();
        await drag.up();
        await tester.pump();
        expect(app.sheet.corners.single.position, const Vec2(430, 320));
        expect(app.sheet.wires, hasLength(2));
        await shortcut(tester, LogicalKeyboardKey.keyZ);
        expect(app.sheet.corners.single.position, corner.position);
        await shortcut(tester, LogicalKeyboardKey.keyY);
        expect(app.sheet.corners.single.position, const Vec2(430, 320));
        expect(app.sheet.wires, hasLength(2));
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.pump();
        expect(app.sheet.corners, isEmpty);
        await shortcut(tester, LogicalKeyboardKey.keyZ);
        expect(app.sheet.corners.single.id, corner.id);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpWidget(const SizedBox());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'automatic wire hover follows a corner and clears across same-ID documents',
    (tester) async {
      screen(tester);
      final first = EditorController(
        initialProject: wiringScene(withCorner: true),
        persistence: MemoryPersistence(),
      );
      final second = EditorController(
        initialProject: wiringScene(),
        persistence: MemoryPersistence(),
      );
      final workspace = WorkspaceController(first);
      workspace.add(second, owned: false);
      workspace.openSheet(first, 's');
      addTearDown(() {
        workspace.dispose();
        first.dispose();
        second.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: buildEcadTheme(EcadAppearance.paper),
          home: ListenableBuilder(
            listenable: workspace,
            builder:
                (context, _) => EditorWorkspace(
                  controller: workspace.active,
                  workspace: workspace,
                ),
          ),
        ),
      );
      first.viewport.reset();
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(tester, const Vec2(470, 300)));
      await mouse.moveTo(at(tester, const Vec2(471, 300)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('-A:1'), findsOneWidget);
      final overlay = tester.widget<WireHoverOverlay>(
        find.byType(WireHoverOverlay),
      );
      expect(overlay.info!.label, anyOf('-A:1 → -B:1', '-B:1 → -A:1'));
      first.setMode(CanvasMode.wire);
      await tester.pump();
      await tester.tapAt(at(tester, const Vec2(540, 300)));
      second.setMode(CanvasMode.wire);
      workspace.openSheet(second, 's');
      await tester.pumpAndSettle();
      second.viewport.reset();
      await tester.pump();
      expect(
        tester.widget<WireHoverOverlay>(find.byType(WireHoverOverlay)).info,
        isNull,
      );
      await tester.tapAt(at(tester, const Vec2(400, 440)));
      expect(second.sheet.wires, isEmpty);
      await tester.tapAt(at(tester, const Vec2(540, 300)));
      expect(second.sheet.wires, hasLength(1));
      expect(first.sheet.wires, isEmpty);
      await mouse.removePointer();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'workspace cursor settings control the deepest canvas region without editing the document',
    (tester) async {
      screen(tester);
      final app = EditorController(
        initialProject: wiringScene(),
        persistence: MemoryPersistence(),
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      final snapshot = app.project;
      final canvas = find.byType(SchematicCanvas);
      Iterable<MouseRegion> regions() => tester.widgetList<MouseRegion>(
        find.descendant(of: canvas, matching: find.byType(MouseRegion)),
      );
      expect(find.byType(DrawingCursorRegion), findsOneWidget);
      expect(regions().any((r) => r.cursor == SystemMouseCursors.none), isTrue);
      await tester.tap(findTooltip('Nastavení programu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kreslicí kurzor…'));
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCursorDialog), findsOneWidget);
      expect(
        regions().any((r) => r.cursor == SystemMouseCursors.none),
        isFalse,
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.tap(
        find.descendant(
          of: find.byType(DrawingCursorDialog),
          matching: find.text('Uložit'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DrawingCursorDialog), findsNothing);
      expect(
        regions().any((r) => r.cursor == SystemMouseCursors.none),
        isFalse,
      );
      expect(app.project, same(snapshot));
      expect(app.canUndo, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
