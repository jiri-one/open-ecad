// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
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
import 'package:open_ecad/services/interface_preferences.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../packages/ecad_core/test/junction_scene.dart' as junction;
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

  const center = Vec2(400, 300);
  EditorController editor(EcadProject project) {
    final app = EditorController(
      initialProject: project,
      persistence: MemoryPersistence(),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  Future<void> start(
    WidgetTester tester,
    EditorController app,
    String item, {
    String tooltip = 'Spojovací roh',
  }) async {
    screen(tester);
    await tester.pumpWidget(OpenEcadApp(controller: app));
    app.viewport.reset();
    await tester.pumpAndSettle();
    await tester.tap(findTooltip(tooltip));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item));
    await tester.pumpAndSettle();
  }

  testWidgets('a blocked tee reports the same split before and after release', (
    tester,
  ) async {
    screen(tester);
    final original = junction.obstructedBranch();
    final app = editor(original);
    await tester.pumpWidget(OpenEcadApp(controller: app));
    app.viewport.reset();
    await tester.pumpAndSettle();
    final offset = tester.getTopLeft(find.byType(SchematicCanvas));
    Offset local(Vec2 p) => offset + app.viewport.worldToLocal(p)!;
    final drag = await tester.startGesture(local(const Vec2(300, 100)));
    await drag.moveTo(local(const Vec2(340, 100)));
    await tester.pump();
    final problem = find.textContaining(
      Msg.thisEditWouldBreakAnExistingConnection.render(),
    );
    expect(app.project, same(original));
    expect(problem, findsWidgets);
    await drag.up();
    await tester.pumpAndSettle();
    expect(problem, findsWidgets);
    expect(app.project, same(original));
    expect(app.canUndo, isFalse);
  });

  testWidgets('a direct hit in a gap selects only the visible wire', (
    tester,
  ) async {
    screen(tester);
    final base = wiringScene(rail: true, crossing: true);
    final app = editor(
      base.copyWith(
        pages: [
          base.pages.single.copyWith(
            jumpStyle: JumpStyle.gap,
            jumpWire: JumpWire.horizontal,
          ),
        ],
      ),
    );
    await tester.pumpWidget(OpenEcadApp(controller: app));
    app.viewport.reset();
    await tester.pumpAndSettle();
    expect(app.viewport.zoom, 1);
    expect(app.viewport.hitIds(center), ['drop']);
    expect(
      app.viewport.hitIds(center + const Vec2(6, 5)),
      unorderedEquals(['rail', 'drop']),
    );
    await tester.tapAt(at(tester, center));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('select-rail')), findsNothing);
    expect(app.selectedIds, {'drop'});
  });

  testWidgets('a rotated tee starts from the orientation under the pointer', (
    tester,
  ) async {
    final app = editor(
      wiringScene(rail: true, orientation: CornerOrientation.bottomLeft),
    );
    await start(tester, app, 'Odbočka T');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at(tester, center));
    await mouse.moveTo(at(tester, const Vec2(401, 301)));
    await tester.pumpAndSettle();
    final id = app.junctionId;
    for (final expected in [
      CornerOrientation.bottomLeft,
      ...CornerOrientation.values,
    ]) {
      expect(app.viewport.junctionOrientation, expected);
      expect(app.junctionId, id);
      if (expected != CornerOrientation.bottomLeft || app.alignJunction) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        await tester.pumpAndSettle();
      }
    }
    await tester.tapAt(at(tester, center));
    await tester.pumpAndSettle();
    expect(app.sheet.corners.single.orientation, CornerOrientation.bottomLeft);
    expect(app.sheet.corners.single.id, id);
    await mouse.removePointer();
  });

  testWidgets('a crossing on a single rail explains the rejection in English', (
    tester,
  ) async {
    final previous = Languages.current;
    addTearDown(() => Languages.current = previous);
    Languages.current = 'en';
    SharedPreferences.setMockInitialValues({
      InterfacePreferences.languageKey: 'en',
    });
    final app = editor(wiringScene(rail: true));
    await start(
      tester,
      app,
      'Connected crossing',
      tooltip: 'Connection corner',
    );
    final original = app.project;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at(tester, center));
    await mouse.moveTo(at(tester, const Vec2(401, 301)));
    await tester.pumpAndSettle();
    expect(find.text(Msg.crossingNeedsTwoWires.render('en')), findsWidgets);
    await tester.tapAt(at(tester, center));
    await tester.pumpAndSettle();
    expect(app.project, same(original));
    expect(app.canUndo, isFalse);
    expect(app.status, contains(Msg.crossingNeedsTwoWires.render('en')));
    await mouse.removePointer();
  });

  testWidgets(
    'dragging a free branch moves the tee in the preview and in one edit',
    (tester) async {
      final source = wiringScene(rail: true);
      final insert =
          JunctionPlacement(
            source,
            's',
            const ConnectionCorner(
              id: 'tee',
              position: center,
              kind: JunctionKind.tee,
            ),
          ).choices().single;
      final original = (ProjectEngine(source)..execute([insert])).project;
      final app = editor(original);
      screen(tester);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      app.viewport.reset();
      await tester.pumpAndSettle();
      final pointer = await tester.startGesture(
        at(tester, const Vec2(400, 450)),
      );
      await pointer.moveTo(at(tester, const Vec2(450, 450)));
      await tester.pump();
      expect(app.project, same(original));
      final paths = <Rect>[];
      expect(
        find
            .descendant(
              of: find.byType(SchematicCanvas),
              matching: find.byType(CustomPaint),
            )
            .first,
        paints..everything((method, args) {
          if (method == #drawPath &&
              ((args.last as Paint).strokeWidth - 1.8).abs() < .001) {
            paths.add((args.first as Path).getBounds());
          }
          return true;
        }),
      );
      expect(
        paths,
        containsAll([
          const Rect.fromLTRB(440, 300, 460, 300),
          const Rect.fromLTRB(450, 300, 450, 310),
        ]),
      );
      await pointer.up();
      await tester.pumpAndSettle();
      expect(app.sheet.corners.single.position, const Vec2(450, 300));
      expect(app.sheet.deviceById('b')!.position, const Vec2(450, 450));
      expect(AutoConnect.wires(app.sheet), hasLength(3));
      expect(app.project.revision, original.revision + 1);
      app.undo();
      expect(app.sheet.toJson(), original.pages.single.toJson());
      expect(app.canUndo, isFalse);
    },
  );

  test('the tool aligns a tee with the rail and its opposing free port', () {
    for (final orientation in CornerOrientation.values) {
      final app = editor(wiringScene(rail: true, orientation: orientation));
      app.setJunctionTool(JunctionKind.tee);
      final preview = app.prepareJunction(center).single;
      final command = preview.commands.single as InsertJunction;
      expect(command.corner.orientation, orientation);
      expect(preview.problem, isNull);
      expect(preview.added, hasLength(3));
      app.confirmJunction(preview);
      expect(app.sheet.corners.single.toJson(), command.corner.toJson());
      for (final entry in preview.routes.entries) {
        final wire = AutoConnect.wires(
          app.sheet,
        ).singleWhere((w) => w.id == entry.key.id);
        expect(wire.toJson(), entry.key.toJson());
        expect(SheetRouting(app.sheet).route(wire).points, entry.value.points);
      }
      final placed = app.project;
      app.rotateSelection();
      expect(app.project, same(placed));
      expect(app.sheet.corners.single.orientation, orientation);
      expect(app.junctionId, isNot(command.corner.id));
      app.undo();
      expect(app.sheet.corners, isEmpty);
      expect(app.canUndo, isFalse);
      app.redo();
      expect(app.sheet.corners.single.toJson(), command.corner.toJson());
    }
  });

  test('rotation visits each named arm once and refuses a mismatched rail', () {
    final app = editor(wiringScene(rail: true));
    app.setJunctionTool(JunctionKind.tee);
    final original = app.project;
    final seen = <CornerOrientation>{};
    final id = app.junctionId;
    for (var i = 0; i < 4; i++) {
      final proposal = app.prepareJunction(center).single;
      final node = (proposal.commands.single as InsertJunction).corner;
      expect(node.id, id);
      expect(seen.add(node.orientation), isTrue);
      if (i.isOdd) {
        expect(proposal.problem?.code, 'invalid_junction');
        app.confirmJunction(proposal);
        expect(app.project, same(original));
      }
      app.rotateSelection();
    }
    expect(app.cornerOrientation, CornerOrientation.topLeft);
    expect(app.junctionId, id);
    expect(app.canUndo, isFalse);
    final pending = app.prepareJunction(center).single;
    app.setJunctionTool(JunctionKind.cross);
    app.confirmJunction(pending);
    expect(app.project, same(original));
  });

  testWidgets(
    'a tee on crossing wires waits for a choice, supports cancellation and cuts only the selected wire',
    (tester) async {
      final app = editor(wiringScene(rail: true, crossing: true));
      await start(tester, app, 'Odbočka T');
      final before = app.project;
      await tester.tapAt(at(tester, center));
      await tester.pumpAndSettle();
      expect(find.text('Vyberte vodič pro odbočku'), findsOneWidget);
      expect(app.project, same(before));
      await tester.tap(find.text('Zrušit'));
      await tester.pumpAndSettle();
      expect(app.canUndo, isFalse);
      expect(app.sheet.corners, isEmpty);
      await tester.tapAt(at(tester, center));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Svislý vodič'));
      await tester.pumpAndSettle();
      expect(app.project, same(before));
      await tester.tap(find.text('Vložit uzel'));
      await tester.pumpAndSettle();
      expect(app.sheet.corners.single.orientation.a.x, 0);
      expect(app.sheet.wires.singleWhere((w) => w.to is! CornerRef).id, 'rail');
      expect(app.project.revision, before.revision + 1);
      expect(app.sheet.wires, hasLength(3));
      app.undo();
      expect(app.canUndo, isFalse);
      expect(app.sheet.wires, hasLength(2));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'the rotated cross preview and its four endpoints match one history step',
    (tester) async {
      final app = editor(wiringScene(rail: true, crossing: true));
      await start(tester, app, 'Vodivé křížení');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(tester, center));
      await mouse.moveTo(at(tester, const Vec2(401, 301)));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(app.cornerOrientation, CornerOrientation.topRight);
      final arms = <Offset>{};
      final strokes = <Rect>[];
      for (final layer in ['schematic-wires', 'schematic-overlay']) {
        expect(
          find.byKey(ValueKey(layer)),
          paints..everything((method, args) {
            if (method == #drawPath) {
              final width = (args.last as Paint).strokeWidth;
              final bounds = (args.first as Path).getBounds();
              if ((width - 1.8).abs() < .001) strokes.add(bounds);
              if (width == 2) {
                for (final p in [bounds.topLeft, bounds.bottomRight]) {
                  if ((p - const Offset(400, 300)).distance == 10) arms.add(p);
                }
              }
            }
            return true;
          }),
        );
      }
      expect(
        strokes,
        containsAll([
          const Rect.fromLTRB(390, 300, 410, 300),
          const Rect.fromLTRB(400, 290, 400, 310),
        ]),
      );
      expect(arms, hasLength(4));
      await mouse.down(at(tester, center));
      await tester.pump();
      expect(app.canUndo, isFalse);
      await mouse.up();
      await mouse.removePointer();
      await tester.pumpAndSettle();
      final cross = app.sheet.corners.single;
      expect(cross.kind, JunctionKind.cross);
      expect(cross.orientation, CornerOrientation.topRight);
      expect(
        cross.arms.map((id) {
          final p = cross.portPosition(id)!;
          return Offset(p.x, p.y);
        }),
        unorderedEquals(arms),
      );
      expect(app.sheet.wires, hasLength(4));
      final saved = app.sheet.toJson();
      app.undo();
      expect(app.canUndo, isFalse);
      expect(app.sheet.corners, isEmpty);
      app.redo();
      expect(app.sheet.toJson(), saved);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('cursor rotates only the new tee until Enter confirms', (
    tester,
  ) async {
    final app = editor(
      wiringScene(rail: true, orientation: CornerOrientation.bottomLeft),
    );
    await start(tester, app, 'Odbočka T');
    final before = app.project;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at(tester, center));
    await mouse.moveTo(at(tester, center));
    app.viewport.focus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pumpAndSettle();
    final initial = app.viewport.junctionOrientation!;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(app.viewport.junctionOrientation!.rotated, initial);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pumpAndSettle();
    expect(app.viewport.junctionOrientation, initial);
    expect(app.viewport.keyboardPoint, center);
    expect(app.project, same(before));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.sheet.corners.single.orientation, initial);
    expect(app.undoHistory, hasLength(1));
    await mouse.removePointer();
  });

  testWidgets('the keyboard cursor offers the same tee choice as the mouse', (
    tester,
  ) async {
    final app = editor(wiringScene(rail: true, crossing: true));
    await start(tester, app, 'Odbočka T');
    final before = app.project;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at(tester, center));
    await mouse.moveTo(at(tester, center));
    app.viewport.focus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pumpAndSettle();
    final cursor = app.viewport.keyboardPoint;
    expect(cursor, center);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Vyberte vodič pro odbočku'), findsOneWidget);
    expect(app.project, same(before));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(app.viewport.keyboardPoint, cursor);
    final vertical = find.widgetWithText(ChoiceChip, 'Svislý vodič');
    expect(tester.widget<ChoiceChip>(vertical).selected, isTrue);
    expect(app.project, same(before));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(app.sheet.corners.single.position, center);
    expect(app.sheet.corners.single.orientation.a.x, 0);
    expect(app.project.revision, before.revision + 1);
    await mouse.removePointer();
  });

  testWidgets('cancel and a changed sheet discard an unfinished junction', (
    tester,
  ) async {
    final app = editor(wiringScene(rail: true, crossing: true));
    await start(tester, app, 'Odbočka T');
    final press = await tester.startGesture(at(tester, center));
    await tester.pump();
    await press.cancel();
    await tester.pump();
    expect(app.canUndo, isFalse);
    expect(find.text('Vložit uzel'), findsNothing);
    final stale = app.prepareJunction(center).first;
    await tester.tapAt(at(tester, center));
    await tester.pumpAndSettle();
    expect(find.text('Vložit uzel'), findsOneWidget);
    app.executeEdit([
      UpdateSheet(app.sheet.copyWith(name: 'Changed')),
    ], () => 'Rename');
    await tester.pumpAndSettle();
    expect(find.text('Vložit uzel'), findsNothing);
    final changed = app.project;
    app.confirmJunction(stale);
    expect(app.project, same(changed));
    expect(app.sheet.corners, isEmpty);
    app.undo();
    expect(app.canUndo, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('sheet crossing style edits presentation in one step', (
    tester,
  ) async {
    final app = editor(wiringScene(rail: true, crossing: true));
    final before = app.sheet;
    await start(tester, app, 'Křížení a odbočky na listu');
    await tester.tap(find.text('Bez přeskoku').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mezera').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Použít'));
    await tester.pumpAndSettle();
    expect(app.sheet.jumpStyle, JumpStyle.gap);
    expect(
      app.sheet.wires.map((w) => w.toJson()),
      before.wires.map((w) => w.toJson()),
    );
    app.undo();
    expect(app.sheet.jumpStyle, JumpStyle.none);
    expect(app.canUndo, isFalse);
    await tester.pumpAndSettle();
  });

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
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(canvas) + const Offset(20, 45));
      await tester.pump();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.precise,
      );
      await mouse.removePointer();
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
      expect(regions().any((r) => r.cursor == SystemMouseCursors.none), isTrue);
      expect(app.project, same(snapshot));
      expect(app.canUndo, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
