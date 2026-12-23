// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-canvas/src/{editor,key_cursor,coords}/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/keyboard_shortcuts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mirror_test.dart' show mountEditor, screenPoint;
import 'navigation_hover_test.dart' show painter;
import 'shortcut_workspace_test.dart' as shortcuts show mount;
import 'workspace_isolation_test.dart' show MemoryPersistence, syntheticProject;

const _enter = LogicalKeyboardKey.enter;
const _right = LogicalKeyboardKey.arrowRight;
const _left = LogicalKeyboardKey.arrowLeft;
const _down = LogicalKeyboardKey.arrowDown;
const _show = LogicalKeyboardKey.f2;
const _dialog = LogicalKeyboardKey.f6;
const _escape = LogicalKeyboardKey.escape;
final _point = find.byKey(const ValueKey('coordinate-point'));
final _step = find.byKey(const ValueKey('coordinate-step'));

Future<void> _key(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String text, {String? step}) async {
  await _key(tester, _dialog);
  if (step != null) await tester.enterText(_step, step);
  await tester.enterText(_point, text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<EditorController> _mount(
  WidgetTester tester, {
  List<DrawingElement> graphics = const [],
  List<DrawingLayer> layers = const [],
}) => mountEditor(
  tester,
  EcadProject(
    id: 'draft',
    name: 'Page',
    pages: [
      Sheet(
        id: 'plan',
        number: '14',
        name: 'Plan',
        width: 840,
        height: 594,
        graphics: graphics,
        drawingLayers: layers,
      ),
      Sheet(id: 'other', number: '15', name: 'Other', width: 840, height: 594),
    ],
  ),
);

void _expectPreview(WidgetTester tester, EditorController app, Vec2 point) {
  final local = app.viewport.worldToLocal(point)!;
  final overlay = find.byKey(const ValueKey('drawing-cursor-overlay'));
  expect(overlay, paints..circle(x: local.dx, y: local.dy, radius: 4));
  final reading = l10n.cursorPositionReading(
    SheetCoordinates.shown(point.x / 2),
    SheetCoordinates.shown(point.y / 2),
    '',
  );
  expect(find.text(reading), findsOneWidget);
  if (app.mode == CanvasMode.place) {
    expect(painter(tester).placement.position, point);
  } else if (app.mode == CanvasMode.drawLine) {
    final line = painter(tester).drawingPreview as DrawingElement;
    expect(line.toSheet(line.geometry!.points.last), point);
  } else {
    expect(painter(tester).pointerWorld, Offset(point.x, point.y));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final mode in [
    CanvasMode.place,
    CanvasMode.corner,
    CanvasMode.drawLine,
  ]) {
    testWidgets('fit and zoom update the stationary ${mode.name} preview', (
      tester,
    ) async {
      final app = await _mount(tester);
      app.setMode(
        mode,
        kind: mode == CanvasMode.place ? DeviceKind.breaker : null,
      );
      app.viewport.zoomIn();
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final screen = screenPoint(tester, app, const Vec2(203, 124));
      await mouse.addPointer(location: Offset.zero);
      if (mode == CanvasMode.drawLine) {
        await mouse.down(screenPoint(tester, app, const Vec2(320, 220)));
      }
      await mouse.moveTo(screen);
      await tester.pumpAndSettle();
      const start = Vec2(200, 120);
      _expectPreview(tester, app, start);
      if (mode == CanvasMode.drawLine) {
        app.viewport.fit();
        await tester.pumpAndSettle();
      } else {
        await _key(tester, LogicalKeyboardKey.home);
      }
      final world =
          (screen - screenPoint(tester, app, Vec2.zero)) / app.viewport.zoom;
      final point = Vec2(
        world.dx,
        world.dy,
      ).snapped(SchematicCanvas.gridSpacing);
      expect(point, isNot(start));
      _expectPreview(tester, app, point);
      app.viewport.zoomIn();
      await tester.pumpAndSettle();
      _expectPreview(tester, app, start);
      if (mode == CanvasMode.drawLine) {
        await mouse.up();
      } else {
        await mouse.moveTo(Offset.zero);
        await tester.pump();
        await mouse.moveTo(screen);
        await _key(tester, LogicalKeyboardKey.home);
        _expectPreview(tester, app, point);
      }
      await mouse.removePointer();
    });
  }

  testWidgets('the wire preview snaps again after a middle button pan', (
    tester,
  ) async {
    final project = syntheticProject('Wire');
    final app = await mountEditor(
      tester,
      project.copyWith(
        pages: [project.pages.single.copyWith(width: 840, height: 594)],
      ),
    );
    app.setMode(CanvasMode.wire);
    await tester.pumpAndSettle();
    final from = worldPortPosition(app.sheet.deviceById('q')!, 'out');
    await tester.tapAt(screenPoint(tester, app, from));
    await tester.pumpAndSettle();
    expect(app.viewport.hasActiveGesture, isTrue);
    final mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    final raw = screenPoint(tester, app, const Vec2(203, 124));
    await mouse.addPointer(location: raw);
    await mouse.down(raw);
    await mouse.moveBy(const Offset(45, 37));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    _expectPreview(tester, app, const Vec2(200, 120));
    await mouse.removePointer();
  });

  testWidgets('first mouse hover after F2 moves the placement marker', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.place, kind: DeviceKind.breaker);
    await tester.pumpAndSettle();
    await _key(tester, _show);
    expect(app.viewport.keyboardPoint, isNotNull);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(screenPoint(tester, app, const Vec2(203, 124)));
    await tester.pumpAndSettle();
    expect(app.viewport.keyboardPoint, isNull);
    _expectPreview(tester, app, const Vec2(200, 120));
    final next = screenPoint(tester, app, const Vec2(208, 124));
    await mouse.moveTo(next);
    await mouse.down(next);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(app.sheet.devices.single.position, const Vec2(210, 120));
    await mouse.removePointer();
  });

  testWidgets('the snap marker, coordinates and line start agree', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.drawLine);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final raw = screenPoint(tester, app, const Vec2(203, 124));
    const start = Vec2(200, 120);
    final overlay = find.byKey(const ValueKey('drawing-cursor-overlay'));
    final snapped = app.viewport.worldToLocal(start)!;
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(raw);
    await tester.pump();
    expect(overlay, paints..circle(x: snapped.dx, y: snapped.dy, radius: 4));
    expect(find.text(localDecimal('X 100.00  Y 60.00 mm')), findsOneWidget);
    app.toggleGrid();
    await tester.pumpAndSettle();
    expect(overlay, paintsNothing);
    expect(find.text(localDecimal('X 101.50  Y 62.00 mm')), findsOneWidget);
    app.toggleGrid();
    await tester.pumpAndSettle();
    expect(overlay, paints..circle(x: snapped.dx, y: snapped.dy, radius: 4));
    await mouse.down(raw);
    await mouse.moveTo(screenPoint(tester, app, const Vec2(244, 152)));
    await mouse.up();
    await mouse.removePointer();
    await tester.pumpAndSettle();
    final line = app.sheet.graphics.single;
    expect(line.geometry!.points.map(line.toSheet), [
      start,
      const Vec2(240, 150),
    ]);
  });

  testWidgets('a rejected arc direction keeps the last accepted origin', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.drawArc);
    await tester.pumpAndSettle();
    await _type(tester, '45,60');
    await _type(tester, '65,60');
    await _type(tester, '85,60');
    expect(app.undoHistory, isEmpty);
    final status = app.status;
    await _type(tester, '@0,20');
    final arc = app.sheet.graphics.single;
    expect(arc.geometry!.points.map(arc.toSheet), [
      const Vec2(90, 120),
      const Vec2(130, 120),
      const Vec2(130, 160),
    ]);
    expect(status, l10n.drawingArcDirection);
    expect(app.undoHistory, hasLength(1));
  });

  testWidgets('a rejected mouse point cannot shift a typed offset', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.drawRectangle);
    await tester.pumpAndSettle();
    await _type(tester, '65,60');
    await tester.tapAt(screenPoint(tester, app, const Vec2(200, 120)));
    await tester.pumpAndSettle();
    expect(app.undoHistory, isEmpty);
    expect(app.status, l10n.drawingPositiveSize);
    await _type(tester, '@10,15');
    final rectangle = app.sheet.graphics.single;
    expect(rectangle.geometry!.points.map(rectangle.toSheet), [
      const Vec2(130, 120),
      const Vec2(150, 150),
    ]);
  });

  testWidgets('a wire waypoint is relative to the snapped terminal', (
    tester,
  ) async {
    final project = syntheticProject('Wire');
    final app = await mountEditor(
      tester,
      project.copyWith(
        pages: [project.pages.single.copyWith(width: 840, height: 594)],
      ),
    );
    final from = worldPortPosition(app.sheet.deviceById('q')!, 'out');
    final to = worldPortPosition(app.sheet.deviceById('k')!, 'in');
    app.setMode(CanvasMode.wire);
    await tester.pumpAndSettle();
    await _type(tester, '${from.x / 2 + 1},${from.y / 2}');
    await _type(tester, '@30,20');
    final via = from + const Vec2(60, 40);
    expect(app.viewport.keyboardPoint, via);
    await _type(tester, '${to.x / 2},${to.y / 2 - 1}');
    final wire = app.sheet.wires.single;
    expect(wire.from, const TerminalRef(deviceId: 'q', portId: 'out'));
    expect(wire.to, const TerminalRef(deviceId: 'k', portId: 'in'));
    expect(wire.waypoints, contains(via));
    expect(app.undoHistory, hasLength(1));
    expect(app.viewport.keyboardPoint, to);
  });

  testWidgets('the resize handle keeps arrow keys after F2 and cancelled F6', (
    tester,
  ) async {
    final app = await _mount(tester);
    final handle =
        find
            .byWidgetPredicate(
              (w) =>
                  w is FocusableActionDetector &&
                  w.mouseCursor == SystemMouseCursors.resizeLeftRight,
            )
            .first;
    final focus = tester.widget<FocusableActionDetector>(handle).focusNode!;
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    await _key(tester, _show);
    expect(focus.hasPrimaryFocus, isTrue);
    final position = app.viewport.keyboardPoint;
    expect(position, isNotNull);
    await _key(tester, _dialog);
    expect(_point, findsOneWidget);
    await _key(tester, _escape);
    expect(focus.hasPrimaryFocus, isTrue);
    final before = tester.getCenter(handle);
    await _key(tester, _right);
    expect(tester.getCenter(handle).dx, greaterThan(before.dx));
    expect(app.viewport.keyboardPoint, position);
  });

  testWidgets(
    'base picking with a hidden cursor consumes Enter before the polyline',
    (tester) async {
      final app = await _mount(tester);
      app.setMode(CanvasMode.drawPolyline);
      await tester.pumpAndSettle();
      await _type(tester, '45,60');
      await _type(tester, '65,60');
      await _key(tester, _show);
      expect(app.viewport.keyboardPoint, isNull);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(
        location: screenPoint(tester, app, const Vec2(200, 190)),
      );
      const base = Vec2(270, 220);
      await mouse.moveTo(screenPoint(tester, app, base));
      await tester.pumpAndSettle();
      await _key(tester, _dialog, shift: true);
      expect(app.viewport.pickingBase, isTrue);
      await _key(tester, _enter);
      await mouse.removePointer();
      expect(app.undoHistory, isEmpty);
      expect(app.viewport.basePoint, base);
      expect(app.viewport.pickingBase, isFalse);
      await _type(tester, '10,5');
      await _key(tester, _enter);
      final line = app.sheet.graphics.single;
      expect(line.geometry!.points.map(line.toSheet), [
        const Vec2(90, 120),
        const Vec2(130, 120),
        const Vec2(290, 230),
      ]);
    },
  );

  testWidgets(
    'returning to the first vertex previews the committed closed spline',
    (tester) async {
      final app = await _mount(tester);
      app.setMode(CanvasMode.drawClosedSpline);
      await tester.pumpAndSettle();
      await _type(tester, '60,45', step: '15');
      await _type(tester, '75,45');
      await _type(tester, '75,60');
      await _key(tester, _left);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(app.viewport.keyboardPoint, const Vec2(120, 90));
      final preview = painter(tester).drawingPreview as DrawingElement;
      await _key(tester, _enter);
      final spline = app.sheet.graphics.single;
      expect(spline.geometry!.points, hasLength(3));
      expect(
        preview.path.map((s) => s.toJson()),
        spline.path.map((s) => s.toJson()),
      );
      expect(preview.position, spline.position);
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets('a decimal comma round-trips through coordinate entry', (
    tester,
  ) async {
    final previous = Languages.current;
    addTearDown(() => Languages.current = previous);
    final app = await _mount(tester);
    Languages.current = 'cs';
    await _type(tester, '25,5 31,25', step: '1,25');
    expect(app.viewport.keyboardPoint, const Vec2(51, 62.5));
    expect(find.text('X 25,50  Y 31,25 mm'), findsOneWidget);
    await _key(tester, _right);
    expect(app.viewport.keyboardPoint, const Vec2(53.5, 62.5));
    await _key(tester, _dialog);
    expect(tester.widget<TextField>(_step).controller!.text, '1,25');
    expect(find.text('Základní bod  X 0,00  Y 0,00 mm'), findsOneWidget);
  });

  testWidgets(
    'a typed point uses millimetres and takes priority over grid and point snaps',
    (tester) async {
      final app = await _mount(tester);
      app.setMode(CanvasMode.drawLine);
      await tester.pumpAndSettle();
      await _type(tester, '25.5,31.25', step: '1.25');
      expect(app.viewport.keyboardPoint, const Vec2(51, 62.5));
      expect(app.sheet.graphics, isEmpty);
      await _type(tester, '@7.5,0');
      final line = app.sheet.graphics.single;
      expect(line.geometry!.points.map(line.toSheet), [
        const Vec2(51, 62.5),
        const Vec2(66, 62.5),
      ]);
      expect(app.undoHistory, hasLength(1));
      await _key(tester, _right);
      expect(app.viewport.keyboardPoint, const Vec2(68.5, 62.5));
      expect(app.sheet.graphics.single, same(line));
      app.undo();
      expect(app.sheet.graphics, isEmpty);
      app.redo();
      expect(app.sheet.graphics.single.id, line.id);
    },
  );

  testWidgets(
    'a base belongs to a sheet while the increment stays with the editor',
    (tester) async {
      final app = await _mount(tester);
      await _key(tester, _dialog, shift: true);
      expect(app.viewport.pickingBase, isTrue);
      await _type(tester, '18,17', step: '1.5');
      expect(app.viewport.basePoint, const Vec2(36, 34));
      expect(find.byKey(const ValueKey('sheet-base-point')), findsOneWidget);
      await _key(tester, _dialog, shift: true);
      await _type(tester, '3,4');
      expect(app.viewport.basePoint, const Vec2(42, 42));
      await _type(tester, '2,3');
      expect(app.viewport.keyboardPoint, const Vec2(46, 48));
      await _key(tester, _dialog, shift: true);
      app.setSheet('other');
      await tester.pumpAndSettle();
      expect(app.viewport.pickingBase, isFalse);
      expect(app.viewport.basePoint, isNull);
      expect(app.viewport.keyboardPoint, isNull);
      app.viewport.focus();
      await tester.pump();
      await _key(tester, _show);
      final initial = app.viewport.keyboardPoint!;
      await _key(tester, _right);
      expect(app.viewport.keyboardPoint, initial + const Vec2(3, 0));
      app.setSheet('plan');
      await tester.pumpAndSettle();
      expect(app.viewport.basePoint, const Vec2(42, 42));
      expect(app.viewport.keyboardPoint, isNull);
      expect(app.undoHistory, isEmpty);
      app.newProject();
      await tester.pumpAndSettle();
      expect(app.viewport.basePoint, isNull);
      expect(app.viewport.keyboardPoint, isNull);
    },
  );

  testWidgets(
    'arrows nudge a selection in one edit until the cursor takes over',
    (tester) async {
      final line = drawingFromPoints(
        'line',
        DrawingGeometry(DrawingShape.line, [
          const Vec2(100, 100),
          const Vec2(200, 100),
        ]),
      );
      final app = await _mount(tester, graphics: [line]);
      app.select({line.id});
      await tester.pumpAndSettle();
      await _type(tester, '', step: '2');
      await tester.sendKeyDownEvent(_right);
      await tester.sendKeyRepeatEvent(_right);
      await tester.sendKeyUpEvent(_right);
      await tester.pumpAndSettle();
      expect(app.viewport.keyboardPoint, isNull);
      expect(
        app.sheet.graphics.single.position,
        line.position + const Vec2(8, 0),
      );
      expect(app.undoHistory, hasLength(1));
      await _key(tester, _show);
      final initial = app.viewport.keyboardPoint!;
      await _key(tester, _down);
      expect(app.viewport.keyboardPoint, initial + const Vec2(0, 4));
      expect(app.undoHistory, hasLength(1));
      await _key(tester, _show);
      expect(app.viewport.keyboardPoint, isNull);
      app.select({});
      await tester.pumpAndSettle();
      await _key(tester, _left);
      expect(app.viewport.keyboardPoint, isNotNull);
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets(
    'an invalid entry stays in its field and submission does not also click',
    (tester) async {
      final app = await _mount(tester);
      app.setMode(CanvasMode.drawLine);
      await tester.pump();
      await _key(tester, _show);
      final before = app.viewport.keyboardPoint;
      await _type(tester, '12,5,4', step: '-1');
      expect(find.text(l10n.cursorBadPoint), findsOneWidget);
      expect(find.text(l10n.cursorBadIncrement), findsOneWidget);
      await _key(tester, _right, shift: true);
      await _key(tester, _show);
      expect(app.viewport.keyboardPoint, before);
      expect(_point, findsOneWidget);
      await tester.enterText(_step, '');
      await tester.enterText(_point, '8,7.5');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(app.viewport.keyboardPoint, const Vec2(16, 15));
      expect(app.sheet.graphics, isEmpty);
      await _key(tester, _right);
      await _key(tester, _enter);
      expect(app.sheet.graphics, hasLength(1));
    },
  );

  testWidgets(
    'Shift jumps between real spline points and skips a hidden text layer',
    (tester) async {
      const points = [Vec2(200, 170), Vec2(253, 184), Vec2(315, 160)];
      final curve = drawingFromPoints(
        'curve',
        DrawingGeometry(DrawingShape.spline, points),
      );
      final text = DrawingElement(
        id: 'secret',
        kind: DrawingKind.text,
        text: 'Note',
        position: const Vec2(220, 170),
        width: 50,
        height: 18,
        layerId: 'notes',
      );
      final app = await _mount(
        tester,
        graphics: [curve, text],
        layers: const [
          DrawingLayer(id: 'notes', name: 'Notes', visible: false),
        ],
      );
      await _type(tester, '80,85');
      for (final point in points) {
        await _key(tester, _right, shift: true);
        expect(app.viewport.keyboardPoint, point);
      }
      await _key(tester, _right, shift: true);
      expect(app.viewport.keyboardPoint, points.last);
      await _key(tester, _enter);
      expect(app.selectedIds, {'curve'});
      expect(app.undoHistory, isEmpty);
    },
  );

  testWidgets('picking a base consumes the click ahead of symbol placement', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.place, kind: DeviceKind.breaker);
    await tester.pumpAndSettle();
    await _key(tester, _dialog, shift: true);
    await tester.tapAt(screenPoint(tester, app, const Vec2(233, 224)));
    await tester.pumpAndSettle();
    expect(app.viewport.basePoint, const Vec2(230, 220));
    expect(app.sheet.devices, isEmpty);
    expect(app.undoHistory, isEmpty);
    await _type(tester, '2.5,5');
    final device = app.sheet.devices.single;
    expect(device.position, const Vec2(235, 230));
    expect(app.selectedIds, {device.id});
    expect(app.undoHistory, hasLength(1));
    app.setMode(CanvasMode.select);
    app.select({});
    await tester.pumpAndSettle();
    await _key(tester, _enter);
    expect(app.selectedIds, {device.id});
  });

  testWidgets(
    'a mouse move hides the keyboard cursor and a drag owns its keys',
    (tester) async {
      final line = drawingFromPoints(
        'line',
        DrawingGeometry(DrawingShape.line, [
          const Vec2(100, 100),
          const Vec2(200, 100),
        ]),
      );
      final app = await _mount(tester, graphics: [line]);
      await _key(tester, _show);
      expect(app.viewport.keyboardPoint, isNotNull);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final point = screenPoint(tester, app, const Vec2(140, 100));
      await mouse.addPointer(location: point + const Offset(5, 5));
      await mouse.moveTo(point);
      await tester.pumpAndSettle();
      expect(app.viewport.keyboardPoint, isNull);
      await mouse.down(point);
      await _key(tester, _right, shift: true);
      expect(app.viewport.keyboardPoint, isNull);
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      expect(app.sheet.graphics.single, same(line));
      expect(app.undoHistory, isEmpty);
    },
  );

  testWidgets(
    'changing sheets releases the held step and a remapped cursor key works',
    (tester) async {
      final keys = const KeyboardShortcuts.defaults().withBindings(
        EditorCommand.keyboardCursor,
        [const ShortcutBinding(key: LogicalKeyboardKey.f8)],
      );
      final app = await shortcuts.mount(tester, keys);
      await _key(tester, _show);
      expect(app.viewport.keyboardPoint, isNull);
      await _key(tester, LogicalKeyboardKey.f8);
      await tester.sendKeyDownEvent(_down);
      expect(app.viewport.keyboardPoint, isNotNull);
      app.setSheet('second');
      await tester.pumpAndSettle();
      app.viewport.focus();
      await tester.pump();
      await tester.sendKeyRepeatEvent(_down);
      await tester.sendKeyUpEvent(_down);
      await tester.pumpAndSettle();
      expect(app.viewport.keyboardPoint, isNull);
      await _key(tester, LogicalKeyboardKey.f8);
      expect(app.viewport.keyboardPoint, isNotNull);
    },
  );

  for (final mode in [
    CanvasMode.drawPolyline,
    CanvasMode.drawPolygon,
    CanvasMode.drawSpline,
    CanvasMode.drawClosedSpline,
    CanvasMode.drawArc,
    CanvasMode.drawSector,
    CanvasMode.drawAlignedDimension,
  ]) {
    testWidgets('a keyboard alone creates and commits $mode', (tester) async {
      final app = await _mount(tester);
      app.setMode(mode);
      await tester.pumpAndSettle();
      await _key(tester, _right);
      final a = app.viewport.keyboardPoint!;
      await _key(tester, _enter);
      await _key(tester, _right);
      final b = app.viewport.keyboardPoint!;
      await _key(tester, _enter);
      await _key(tester, _down);
      final c = app.viewport.keyboardPoint!;
      await _key(tester, _enter);
      if (mode.shape!.isChain) {
        expect(app.sheet.graphics, isEmpty);
        if (mode == CanvasMode.drawPolyline) {
          await _type(tester, '');
        } else {
          await _key(tester, _enter);
        }
      }
      final drawing = app.sheet.graphics.single;
      expect(drawing.geometry!.shape, mode.shape);
      expect(drawing.geometry!.points.map(drawing.toSheet), [a, b, c]);
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.sheet.graphics, isEmpty);
      app.redo();
      expect(app.sheet.graphics.single.id, drawing.id);
    });
  }

  testWidgets(
    'a typed wire end, picked base and jumped pin share the active route',
    (tester) async {
      final seed = syntheticProject('Pair');
      final app = await mountEditor(
        tester,
        seed.copyWith(
          pages: [seed.pages.single.copyWith(width: 840, height: 594)],
        ),
      );
      app.setMode(CanvasMode.wire);
      await tester.pumpAndSettle();
      final from = worldPortPosition(app.sheet.deviceById('q')!, 'out');
      final to = worldPortPosition(app.sheet.deviceById('k')!, 'in');
      await _type(tester, '${from.x / 2},${from.y / 2}');
      expect(app.viewport.hasActiveGesture, isTrue);
      await _key(tester, _dialog, shift: true);
      await _key(tester, _enter);
      expect(app.viewport.basePoint, from);
      expect(app.sheet.wires, isEmpty);
      expect(app.viewport.hasActiveGesture, isTrue);
      await _key(tester, _down, shift: true);
      expect(app.viewport.keyboardPoint, to);
      await _key(tester, _enter);
      expect(
        app.sheet.wires.single.from,
        const TerminalRef(deviceId: 'q', portId: 'out'),
      );
      expect(
        app.sheet.wires.single.to,
        const TerminalRef(deviceId: 'k', portId: 'in'),
      );
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets(
    'the drawing text field consumes its own keys and Enter inserts once',
    (tester) async {
      final app = await _mount(tester);
      app.setMode(CanvasMode.drawText);
      await tester.pump();
      await _type(tester, '34.5,50');
      final field = find.byKey(const ValueKey('drawing-text'));
      expect(field, findsOneWidget);
      await tester.enterText(field, 'S1');
      await _key(tester, _right, shift: true);
      await _key(tester, _dialog);
      await _key(tester, _show);
      expect(_point, findsNothing);
      expect(app.viewport.keyboardPoint, const Vec2(69, 100));
      await _key(tester, _enter);
      expect(field, findsNothing);
      expect(app.sheet.graphics.single.text, 'S1');
      expect(app.sheet.graphics.single.position, const Vec2(69, 100));
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets(
    'switching documents shares the step and discards a pending coordinate dialog',
    (tester) async {
      final app = await _mount(tester);
      await _key(tester, _dialog, shift: true);
      await _type(tester, '40,35', step: '1.25');
      await _key(tester, _dialog);
      await tester.enterText(_point, '250,180');
      final workspace =
          tester
              .widget<EditorWorkspace>(find.byType(EditorWorkspace))
              .workspace!;
      final second = EditorController(
        initialProject: app.project.copyWith(name: 'Other'),
        persistence: MemoryPersistence(),
      );
      workspace.add(second);
      await tester.pumpAndSettle();
      expect(_point, findsNothing);
      expect(second.viewport.basePoint, isNull);
      expect(second.viewport.keyboardPoint, isNull);
      second.viewport.focus();
      await tester.pump();
      await _key(tester, _show);
      final at = second.viewport.keyboardPoint!;
      await _key(tester, _down);
      expect(second.viewport.keyboardPoint, at + const Vec2(0, 2.5));
      workspace.openSheet(app, app.activeSheetId);
      await tester.pumpAndSettle();
      expect(app.viewport.basePoint, const Vec2(80, 70));
      expect(app.viewport.keyboardPoint, isNull);
      expect(app.undoHistory, isEmpty);
      expect(second.undoHistory, isEmpty);
    },
  );

  testWidgets(
    'the status bar edits a base and displays grid steps without changing input units',
    (tester) async {
      final app = await _mount(tester);
      final controls = find.byType(CoordinateControls);
      final coords = find.descendant(
        of: controls,
        matching: find.bySubtype<TextButton>(),
      );
      await tester.tap(coords);
      await tester.pumpAndSettle();
      await tester.enterText(_point, '40.5,50');
      await tester.tap(find.text(l10n.cursorGridUnits));
      await tester.tap(find.text(l10n.cursorBaseHere));
      await tester.pumpAndSettle();
      expect(app.viewport.basePoint, const Vec2(81, 100));
      await _type(tester, '10,5');
      expect(app.viewport.keyboardPoint, const Vec2(101, 110));
      expect(
        find.text(localDecimal('Δ X 2.00  Y 1.00 × 5.00 mm')),
        findsOneWidget,
      );
      await _key(tester, _dialog);
      await tester.tap(find.text(l10n.cursorBaseReset));
      await tester.pumpAndSettle();
      expect(app.viewport.basePoint, isNull);
      expect(app.undoHistory, isEmpty);
    },
  );

  testWidgets('a typed corner preserves a point outside the grid', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.corner);
    await tester.pumpAndSettle();
    await _type(tester, '73.5,121.25');
    expect(app.sheet.corners.single.position, const Vec2(147, 242.5));
    expect(app.undoHistory, hasLength(1));
  });

  testWidgets('a mouse drag and a typed offset use the same last point', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.drawLine);
    await tester.pumpAndSettle();
    final a = screenPoint(tester, app, const Vec2(120, 250));
    final b = screenPoint(tester, app, const Vec2(210, 330));
    await tester.dragFrom(a, b - a);
    await tester.pumpAndSettle();
    expect(app.sheet.graphics, hasLength(1));
    app.setMode(CanvasMode.drawRectangle);
    await tester.pumpAndSettle();
    await _type(tester, '@3.5,4');
    expect(app.viewport.keyboardPoint, const Vec2(217, 338));
    await tester.tapAt(screenPoint(tester, app, const Vec2(300, 430)));
    await tester.pumpAndSettle();
    expect(app.sheet.graphics, hasLength(2));
    final rectangle = app.sheet.graphics.last;
    expect(rectangle.geometry!.points.map(rectangle.toSheet), [
      const Vec2(217, 338),
      const Vec2(300, 430),
    ]);
    expect(app.undoHistory, hasLength(2));
  });

  testWidgets('Escape cancels picking first and the unfinished shape second', (
    tester,
  ) async {
    final app = await _mount(tester);
    app.setMode(CanvasMode.drawPolyline);
    await tester.pumpAndSettle();
    await _key(tester, _show);
    await _key(tester, _enter);
    await _key(tester, _dialog, shift: true);
    await _key(tester, _escape);
    expect(app.viewport.pickingBase, isFalse);
    expect(app.mode, CanvasMode.drawPolyline);
    await _key(tester, _escape);
    expect(app.mode, CanvasMode.drawPolyline);
    await _key(tester, _escape);
    expect(app.mode, CanvasMode.select);
    expect(app.undoHistory, isEmpty);
  });
}
