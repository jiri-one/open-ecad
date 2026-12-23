// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/ecad_services.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/keyboard_shortcuts.dart';

import '../packages/ecad_core/test/junction_scene.dart' as junction;
import '../packages/ecad_core/test/support.dart' show block;
import 'connection_rendering_test.dart' show expectExportedGridRoute;
import 'model_fixtures.dart';
import 'wiring_feedback_regression_test.dart' show mountWiring;

const _palette = CanvasPalette(
  background: Colors.white,
  paper: Colors.white,
  ink: Colors.black,
  muted: Colors.black,
  grid: Colors.black,
  selection: Colors.black,
  wire: Colors.black,
  sheetBorder: Colors.black,
  highContrast: true,
);

// Invented layout: a motor protective-earth terminal wired by hand to a
// terminal above it, with a route that first runs right, past the motor.
final _sheet = Sheet(
  id: 'sheet',
  name: 'Routing',
  number: '01',
  devices: [
    testBuiltin(
      id: 'm',
      kind: DeviceKind.motor,
      designation: '-M7',
      position: Vec2(300, 370),
      rotation: 90,
    ),
    testBuiltin(
      id: 'x',
      kind: DeviceKind.terminal,
      designation: '-X7',
      position: Vec2(520, 300),
    ),
  ],
  wires: [
    Wire(
      id: 'w',
      from: const TerminalRef(deviceId: 'm', portId: 'pe'),
      to: const TerminalRef(deviceId: 'x', portId: 'top'),
      waypoints: const [Vec2(450, 400), Vec2(450, 260), Vec2(520, 260)],
    ),
  ],
);

EcadProject _project() =>
    testProject(id: 'routing', name: 'Routing', pages: [_sheet]);

Map<String, Device> _devices(Sheet sheet) => {
  for (final device in sheet.devices) device.id: device,
};

class _MemoryPersistence extends ProjectPersistence {
  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async => 'memory';
}

List<Path> _paintedWires(WidgetTester tester, {bool selected = false}) {
  final paths = <Path>[];
  expect(
    find
        .descendant(
          of: find.byType(SchematicCanvas),
          matching: find.byType(CustomPaint),
        )
        .first,
    paints..everything((method, arguments) {
      if (method == #drawPath) {
        final paint = arguments[1] as Paint;
        // Paint stores widths as 32-bit floats.
        if (paint.style == PaintingStyle.stroke &&
            (paint.strokeWidth - (selected ? 2 : 1.35)).abs() < 1e-3 &&
            (!selected || paint.color.toARGB32() == Colors.blue.toARGB32())) {
          paths.add(arguments[0] as Path);
        }
      }
      return true;
    }),
  );
  return paths;
}

/// The painted path has exactly the vertices of [route], in order.
void _expectPainted(Path path, List<Vec2> route) {
  final metrics = path.computeMetrics().toList();
  expect(metrics, hasLength(1));
  var distance = 0.0;
  for (var i = 0; i < route.length; i++) {
    if (i > 0) distance += route[i].distanceTo(route[i - 1]);
    final point = metrics.single.getTangentForOffset(distance)!.position;
    expect(point.dx, moreOrLessEquals(route[i].x, epsilon: 1e-3));
    expect(point.dy, moreOrLessEquals(route[i].y, epsilon: 1e-3));
  }
  expect(metrics.single.length, moreOrLessEquals(distance, epsilon: 1e-3));
}

void _expectClearOfBodies(List<Vec2> route, Wire wire, Sheet sheet) {
  final devices = _devices(sheet);
  final start =
      WireRouter.terminal(devices['m']!, (wire.from as TerminalRef).portId)!;
  final end =
      WireRouter.terminal(devices['x']!, (wire.to as TerminalRef).portId)!;
  expect(route.first, start.point);
  expect(route.last, end.point);
  final first = route[1] - route[0];
  expect(first.x / first.length, moreOrLessEquals(start.direction.x));
  expect(first.y / first.length, moreOrLessEquals(start.direction.y));
  for (var i = 1; i < route.length; i++) {
    expect(start.body!.crosses(route[i - 1], route[i]), isFalse);
    expect(end.body!.crosses(route[i - 1], route[i]), isFalse);
  }
}

Future<(ProjectEngine, SchematicViewportController)> _mountDrag(
  WidgetTester tester,
  EcadProject project,
) async {
  tester.view.physicalSize = const Size(1100, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final engine = ProjectEngine(project);
  final page = project.pages.single;
  final controller = SchematicViewportController();
  var selection = <String>{};
  await tester.pumpWidget(
    MaterialApp(
      home: StatefulBuilder(
        builder:
            (context, setState) => SchematicCanvas(
              project: engine.project,
              documentIdentity: engine,
              sheet: engine.project.pages.single,
              selectedIds: selection,
              mode: CanvasMode.select,
              showGrid: true,
              palette: _palette,
              controller: controller,
              onSelectionChanged: (ids) => setState(() => selection = ids),
              onMoveDevices: (positions) {
                final move = SchematicPreview(engine.project, page.id, [
                  MoveDevices(page.id, positions),
                ]);
                setState(() => move.commit(engine));
              },
              onPlaceDevice: (_, _) {},
              onConnect: (_, _, _) {},
              onDeleteWire: (_) {},
            ),
      ),
    ),
  );
  expect(
    controller.revealDevice(
      documentIdentity: engine,
      sheetId: page.id,
      deviceId: page.devices.first.id,
      zoom: 1,
    ),
    isTrue,
  );
  await tester.pumpAndSettle();
  return (engine, controller);
}

const _freePin = TerminalRef(deviceId: 'free', portId: 'top');
const _start = Vec2(200, 400), _target = Vec2(200, 300);

EcadProject _neighbouringPin(double endX) => testProject(
  id: 'neighbour',
  name: 'Terminal clearance',
  pages: [
    Sheet(
      id: 'sheet',
      name: 'Terminals',
      number: '1',
      width: endX + 200,
      showFrame: false,
      devices: [
        for (final (id, position, rotation) in [
          ('a', _start, 270.0),
          ('b', Vec2(endX, 300), 270.0),
          ('free', const Vec2(400, 310), 0.0),
        ])
          testBuiltin(
            id: id,
            kind: DeviceKind.terminal,
            designation: '-X$id',
            position: position,
            rotation: rotation,
          ),
      ],
      wires: [
        Wire(
          id: 'jog',
          from: const TerminalRef(deviceId: 'a', portId: 'bottom'),
          to: const TerminalRef(deviceId: 'b', portId: 'top'),
        ),
      ],
    ),
  ],
);

Future<TestGesture> _dragTerminal(
  WidgetTester tester,
  SchematicViewportController view,
) async {
  final pointer = await tester.startGesture(view.worldToLocal(_start)!);
  await tester.pump();
  await pointer.moveTo(view.worldToLocal(_target)!);
  await tester.pump();
  return pointer;
}

void _expectJog(Sheet sheet, WireRoute route) {
  expect(route.unverified, isFalse);
  expect(route.conflict, isNull);
  expect(route.selfOverlap, isNull);
  final path = route.points;
  final ports = SheetRouting(sheet).ports;
  expect(path.first, const Vec2(210, 300));
  expect(path.last, ports[sheet.wires.single.to]!.point);
  final pin = ports[_freePin]!.point;
  expect(WireRouter.onSegment(path.first, path.last, pin), isTrue);
  for (var i = 1; i < path.length; i++) {
    expect(WireRouter.onSegment(path[i - 1], path[i], pin), isFalse);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  testWidgets(
    'a segment follows the final pointer, with no history on return or cancel',
    (tester) async {
      final page = junction.scene(crossing: false).pages.single;
      final app = await mountWiring(tester, page, {});
      final before = app.project;
      const start = Vec2(270, 240);
      const finish = Vec2(350, 310);
      final view = app.viewport;
      final path = SheetRouting(page).route(page.wires.single).points;
      final drag = WireSegmentDrag.pick(page, page.wires.single, start)!;
      final direct = drag.move(finish - start)!;
      final preview = direct.preview.routes.values.single.points;
      Future<TestGesture> begin() async {
        final gesture = await tester.startGesture(
          view.worldToLocal(start)!,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(app.selectedIds, {'rail'});
        for (final point in [
          const Vec2(210, 390),
          const Vec2(240, 190),
          finish,
        ]) {
          await gesture.moveTo(view.worldToLocal(point)!);
          await tester.pump();
        }
        expect(app.project, same(before));
        expect(app.canUndo, isFalse);
        _expectPainted(_paintedWires(tester, selected: true).single, preview);
        expect(view.hitIds(finish), contains('rail'));
        expect(view.hitIds(start), isNot(contains('rail')));
        return gesture;
      }

      for (final how in ['return', 'escape', 'cancel']) {
        final gesture = await begin();
        if (how == 'cancel') {
          await gesture.cancel();
        } else {
          if (how == 'return') {
            await gesture.moveTo(view.worldToLocal(start)!);
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          }
          await gesture.up();
        }
        await tester.pump();
        expect(view.hasActiveGesture, isFalse);
        expect(app.project, same(before));
        expect(app.canUndo, isFalse);
        _expectPainted(_paintedWires(tester, selected: true).single, path);
      }
      final gesture = await begin();
      await gesture.up();
      await tester.pump();
      expect(app.undoHistory, hasLength(1), reason: app.status);
      expect(app.project.revision, before.revision + 1);
      expect(app.sheet.wires.single.toJson(), direct.wire.toJson());
      _expectPainted(_paintedWires(tester, selected: true).single, preview);
      await tester.runAsync(
        () => expectExportedGridRoute(app.project, preview),
      );
      final saved = EcadProject.fromJson(app.project.toJson()).pages.single;
      expect(saved.wires.single.toJson(), direct.wire.toJson());
      expect(SheetRouting(saved).route(saved.wires.single).points, preview);
      app.undo();
      await tester.pump();
      expect(app.sheet.toJson(), page.toJson());
      app.redo();
      await tester.pump();
      expect(app.sheet.toJson(), saved.toJson());
      await tester.tapAt(
        view.worldToLocal(finish)!,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.straightenWire));
      await tester.pumpAndSettle();
      expect(app.sheet.wires.single.toJson(), page.wires.single.toJson());
      expect(app.undoHistory, hasLength(2));
      app.undo();
      await tester.pump();
      expect(app.sheet.toJson(), saved.toJson());
      app.redo();
      await tester.pump();
      final reopened = EcadProject.fromJson(app.project.toJson());
      expect(reopened.pages.single.toJson(), page.toJson());
    },
  );

  for (final (selected, offset) in [
    ('rail', Offset.zero),
    (null, Offset.zero),
    (null, const Offset(-.5, .5)),
    ('north', const Offset(.5, -.5)),
  ]) {
    testWidgets(
      'dragging a wire at the pin keeps its device and connection ($selected, $offset)',
      (tester) async {
        final page = junction.scene(crossing: false).pages.single;
        final app = await mountWiring(tester, page, {
          if (selected != null) selected,
        });
        if (offset != Offset.zero) {
          app.viewport.zoomOut();
          await tester.pump();
        }
        final wire = page.wires.single;
        final point = SheetRouting(page).ports[wire.from]!.point;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        final drag = await tester.startGesture(
          app.viewport.worldToLocal(point)! + offset,
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(15, 60) * app.viewport.zoom);
        await tester.pump();
        await drag.up();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pump();
        expect(app.undoHistory, hasLength(1), reason: app.status);
        final changed = app.sheet.wires.single;
        expect(
          (changed.id, changed.from, changed.to),
          (wire.id, wire.from, wire.to),
        );
        expect(changed.waypoints, const [Vec2(120, 300), Vec2(480, 300)]);
        expect(app.sheet.devices, page.devices);
        final plan = SheetRouting(app.sheet);
        final path = plan.route(changed).points;
        expect(path.first, point);
        expect(path.last, plan.ports[wire.to]!.point);
        for (var i = 1; i < path.length; i++) {
          expect(
            path[i].x == path[i - 1].x || path[i].y == path[i - 1].y,
            isTrue,
          );
        }
      },
    );
  }
  testWidgets('a drag at an ambiguous pin picks neither wire nor device', (
    tester,
  ) async {
    final page = junction.scene(crossing: false).pages.single;
    final sheet = page.copyWith(
      wires: [
        ...page.wires,
        Wire(
          id: 'branch',
          from: junction.left,
          to: junction.top,
          waypoints: const [Vec2(120, 240), Vec2(120, 120), Vec2(300, 120)],
        ),
      ],
    );
    final app = await mountWiring(tester, sheet, {});
    final original = app.project;
    final point = SheetRouting(sheet).ports[junction.left]!.point;
    expect(app.viewport.hitIds(point), containsAll(['west', 'rail', 'branch']));
    final drag = await tester.startGesture(
      app.viewport.worldToLocal(point)! + const Offset(.25, .25),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(10, 60));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(app.project, same(original));
    expect(app.selectedIds, isEmpty);
    expect(app.undoHistory, isEmpty);
  });

  testWidgets(
    'a blocked segment and an intervening edit leave no wire history',
    (tester) async {
      final base = junction.scene(crossing: false).pages.single;
      final page = base.copyWith(
        devices: [
          ...base.devices,
          block('wall', const Vec2(120, 340), PortSide.top),
        ],
      );
      final app = await mountWiring(tester, page, {'rail'});
      final before = app.project;
      final view = app.viewport;
      final gesture = await tester.startGesture(
        view.worldToLocal(const Vec2(300, 240))!,
      );
      await gesture.moveBy(const Offset(0, 100));
      await tester.pump();
      expect(find.byKey(const ValueKey('move-preview')), findsOneWidget);
      await gesture.up();
      await tester.pump();
      expect(app.project, same(before));
      expect(app.canUndo, isFalse);
      final moving = await tester.startGesture(
        view.worldToLocal(const Vec2(300, 240))!,
      );
      await moving.moveBy(const Offset(0, 60));
      await tester.pump();
      final stale =
          WireSegmentDrag.pick(
            page,
            page.wires.single,
            const Vec2(300, 240),
          )!.move(const Vec2(0, 60))!;
      app.updateDevice(
        page.deviceById('north')!.copyWith(position: const Vec2(320, 100)),
      );
      await tester.pump();
      final revised = app.project;
      expect(revised.revision, before.revision + 1);
      await moving.up();
      await tester.pump();
      app.editWire(before, stale);
      await tester.pump();
      expect(app.project, same(revised));
      expect(app.sheet.wires.single, same(page.wires.single));
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets(
    'a hidden crossing segment cannot take a drag from the visible wire',
    (tester) async {
      final page = junction.scene().pages.single.copyWith(
        jumpStyle: JumpStyle.gap,
        jumpWire: JumpWire.horizontal,
      );
      final app = await mountWiring(tester, page, {'rail'});
      final view = app.viewport;
      expect(view.hitIds(junction.center), ['drop']);
      final gesture = await tester.startGesture(
        view.worldToLocal(junction.center)!,
      );
      await gesture.moveBy(const Offset(50, 20));
      await tester.pump();
      expect(view.hitIds(const Vec2(350, 240)), ['drop']);
      expect(view.hitIds(junction.center), ['rail']);
      await gesture.up();
      await tester.pump();
      expect(app.sheet.wires.first, same(page.wires.first));
      expect(app.sheet.wires.last.waypoints.map((p) => p.x), [350, 350]);
      expect(view.hitIds(const Vec2(350, 240)), ['drop']);
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets('a newer revision wins even before the next canvas frame', (
    tester,
  ) async {
    final page = junction.scene(crossing: false).pages.single;
    final app = await mountWiring(tester, page, {'rail'});
    final gesture = await tester.startGesture(
      app.viewport.worldToLocal(const Vec2(220, 240))!,
    );
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    app.execute([
      const SetProjectDescription('Current revision'),
    ], 'Change title');
    final revised = app.project;
    expect(app.sheet, same(page));
    await gesture.up();
    await tester.pump();
    expect(app.project, same(revised));
    expect(app.undoHistory, hasLength(1));
    expect(app.sheet.wires.single, same(page.wires.single));
  });

  for (final reverse in [false, true]) {
    testWidgets(
      'a shortcut turns the dragged motor without ending its drag (reverse $reverse)',
      (tester) async {
        final shortcut =
            reverse ? LogicalKeyboardKey.keyJ : LogicalKeyboardKey.keyR;
        final shortcuts = const KeyboardShortcuts.defaults().withBindings(
          EditorCommand.rotate,
          [ShortcutBinding(key: shortcut)],
        );
        final app = await mountWiring(tester, _sheet, {
          'm',
        }, shortcuts: shortcuts);
        final before = app.project;
        final view = app.viewport;
        final drag = await tester.startGesture(
          view.worldToLocal(_sheet.devices.first.position)!,
        );
        await drag.moveTo(view.worldToLocal(const Vec2(370, 420))!);
        await tester.pump();
        if (reverse) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.sendKeyEvent(shortcut);
        if (reverse) {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.pump();
        expect(view.hasActiveGesture, isTrue);
        const position = Vec2(380, 460);
        await drag.moveTo(view.worldToLocal(position)!);
        await tester.pump();
        final preview = _paintedWires(tester).single;
        final bounds = view.selectionBounds('m');
        expect(app.project, same(before));
        expect(app.canUndo, isFalse);
        await drag.up();
        await tester.pump();
        expect(app.project.revision, 1, reason: app.status);
        expect(app.sheet.devices.first.position, position);
        expect(app.sheet.devices.first.rotation, reverse ? 0 : 180);
        expect(view.selectionBounds('m'), bounds);
        final wire = app.sheet.wires.single;
        final route = SheetRouting(app.sheet).route(wire);
        expect(route.problem, isNull);
        _expectPainted(preview, route.points);
        _expectPainted(_paintedWires(tester).single, route.points);
        expect(app.undoHistory, hasLength(1));
        app.undo();
        expect(app.sheet, same(_sheet));
      },
    );
  }

  testWidgets(
    'a refused turn leaves the lost automatic wire, position and history untouched',
    (tester) async {
      final sheet = _neighbouringPin(550).pages.single;
      final original = sheet.copyWith(
        devices: [
          sheet.devices.first.copyWith(
            rotation: 0,
            position: const Vec2(200, 100),
          ),
          sheet
              .deviceById('b')!
              .copyWith(rotation: 0, position: const Vec2(200, 400)),
        ],
        wires: [],
      );
      final app = await mountWiring(tester, original, {'a'});
      final before = app.project;
      final lead = AutoConnect.wires(original).single;
      final drag = await tester.startGesture(
        app.viewport.worldToLocal(original.devices.first.position)!,
      );
      await drag.moveBy(const Offset(0, 40));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      expect(find.textContaining('Zanikající spoje'), findsOneWidget);
      await drag.up();
      await tester.pump();
      expect(app.project, same(before));
      expect(app.canUndo, isFalse);
      expect(AutoConnect.wires(app.sheet).single.id, lead.id);
      expect(app.status, isNotEmpty);
    },
  );

  testWidgets(
    'a dragged terminal jogs around a free pin in preview, release and export',
    (tester) async {
      final before = _neighbouringPin(600);
      final (engine, view) = await _mountDrag(tester, before);
      final sheet = before.pages.single;
      final original = sheet.wires.single;
      final preview = MovePreview(sheet, const {'a': _target});
      expect(preview.unverified, isFalse);
      expect(preview.added, isEmpty);
      expect(preview.removed, isEmpty);
      _expectJog(sheet, preview.routes.values.single);
      final path = preview.routes.values.single.points;

      Future<TestGesture> startDrag() async {
        final pointer = await _dragTerminal(tester, view);
        _expectPainted(_paintedWires(tester).single, path);
        expect(engine.project, same(before));
        return pointer;
      }

      final cancelled = await startDrag();
      await cancelled.cancel();
      await tester.pump();
      expect(engine.project, same(before));
      expect(engine.canUndo, isFalse);
      final returned = await startDrag();
      await returned.moveTo(view.worldToLocal(_start)!);
      await returned.up();
      await tester.pump();
      expect(engine.project, same(before));
      expect(engine.canUndo, isFalse);
      final committed = await startDrag();
      await committed.up();
      await tester.pump();
      final released = engine.project;
      expect(released.revision, before.revision + 1);
      expect(engine.undoHistory, hasLength(1));
      final page = released.pages.single;
      expect(page.wires.single.toJson(), original.toJson());
      final route = SheetRouting(page).route(page.wires.single);
      expect(route.unverified, isFalse);
      expect(route.conflict, isNull);
      expect(route.points, path);
      _expectPainted(_paintedWires(tester).single, path);
      final nets = ConnectivityIndex.build(released);
      expect(nets.wires, hasLength(1));
      expect(
        nets.connected(
          nets.portNodes[original.from]!,
          nets.portNodes[original.to]!,
        ),
        isTrue,
      );
      expect(nets.wiredNodes, isNot(contains(nets.portNodes[_freePin]!)));
      await tester.runAsync(() => expectExportedGridRoute(released, path));
      expect(engine.undo(), isTrue);
      expect(engine.project.pages.single.toJson(), sheet.toJson());
      expect(engine.redo(), isTrue);
      final reopened =
          EcadProject.fromJson(engine.project.toJson()).pages.single;
      expect(SheetRouting(reopened).route(reopened.wires.single).points, path);
    },
  );

  testWidgets('editing the obstacle discards a pending detour', (tester) async {
    final before = _neighbouringPin(600);
    final (engine, view) = await _mountDrag(tester, before);
    final pointer = await _dragTerminal(tester, view);
    expect(view.hasActiveGesture, isTrue);
    final canvas = tester.widget<SchematicCanvas>(find.byType(SchematicCanvas));
    canvas.onMoveDevices(const {'free': Vec2(400, 250)});
    await tester.pump();
    expect(view.hasActiveGesture, isFalse);
    final edited = engine.project;
    await pointer.up();
    await tester.pump();
    expect(engine.project, same(edited));
    expect(edited.revision, before.revision + 1);
    expect(edited.pages.single.deviceById('a')!.position, _start);
    expect(engine.undoHistory, hasLength(1));
    expect(engine.undo(), isTrue);
    expect(engine.project.pages.single.toJson(), before.pages.single.toJson());
  });

  for (final (language, warning) in [
    ('cs', 'Neověřená trasa'),
    ('en', 'Unverified route'),
  ]) {
    testWidgets('the exhausted jog is checked again on release in $language', (
      tester,
    ) async {
      final previous = Languages.current;
      addTearDown(() => Languages.current = previous);
      Languages.current = language;
      final before = _neighbouringPin(13000);
      final (engine, view) = await _mountDrag(tester, before);
      final pointer = await _dragTerminal(tester, view);
      expect(find.textContaining(warning), findsOneWidget);
      expect(engine.project, same(before));
      await pointer.up();
      await tester.pump();
      expect(find.textContaining(warning), findsNothing);
      final page = engine.project.pages.single;
      final route = SheetRouting(page).route(page.wires.single);
      _expectJog(page, route);
      expect(
        page.wires.single.toJson(),
        before.pages.single.wires.single.toJson(),
      );
      expect(engine.undoHistory, hasLength(1));
    });
  }

  for (final (rotation, direction) in [
    (0.0, const Offset(0, -1)),
    (90.0, const Offset(1, 0)),
    (180.0, const Offset(0, 1)),
    (270.0, const Offset(-1, 0)),
  ]) {
    testWidgets(
      'wire clicks keep one connection and follow terminals at $rotation degrees',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final app = EditorController(
          initialProject: testProject(
            id: 'connections',
            name: 'Connections',
            pages: [
              Sheet(
                id: 'sheet',
                name: 'Connections',
                number: '1',
                showFrame: false,
                devices: [
                  testBuiltin(
                    id: 'k',
                    kind: DeviceKind.contactor,
                    designation: '-K1',
                    position: const Vec2(320, 350),
                    rotation: rotation,
                  ),
                  testBuiltin(
                    id: 'h',
                    kind: DeviceKind.lamp,
                    designation: '-H1',
                    position: const Vec2(620, 450),
                    rotation: rotation,
                  ),
                ],
              ),
            ],
          ),
          persistence: _MemoryPersistence(),
        );
        addTearDown(app.dispose);
        expect(app.resolver.wires(app.sheet), isEmpty);
        app.setMode(CanvasMode.wire);
        await tester.pumpWidget(
          MaterialApp(
            home: ListenableBuilder(
              listenable: app,
              builder:
                  (context, _) => SchematicCanvas(
                    project: app.project,
                    sheet: app.sheet,
                    selectedIds: app.selectedIds,
                    mode: app.mode,
                    showGrid: false,
                    palette: _palette,
                    controller: app.viewport,
                    onSelectionChanged: app.select,
                    onMoveDevices: app.moveDevices,
                    onPlaceDevice: app.placeDevice,
                    onConnect: app.connect,
                    onDeleteWire: app.deleteWire,
                  ),
            ),
          ),
        );
        app.viewport.reset();
        await tester.pump();
        final from = app.resolver.port(app.sheet.deviceById('k')!, 'in')!;
        final to = app.resolver.port(app.sheet.deviceById('h')!, 'in')!;
        final a = Offset(from.geometry.point.x, from.geometry.point.y);
        final b = Offset(to.geometry.point.x, to.geometry.point.y);
        Future<void> connect(Offset first, Offset second) async {
          await tester.tapAt(first);
          await tester.pump();
          await tester.tapAt(second);
          await tester.pump();
        }

        void expectConnection() {
          expect(app.sheet.wires, hasLength(1));
          final metric = _paintedWires(tester).single.computeMetrics().single;
          final start = metric.getTangentForOffset(0)!;
          final end = metric.getTangentForOffset(metric.length)!;
          expect(start.position, a);
          expect(end.position, b);
          expect(start.vector, direction);
          expect(end.vector, -direction);
          final route = app.resolver.wirePath(
            app.sheet,
            app.sheet.wires.single,
          );
          for (var i = 1; i < route.length; i++) {
            expect(
              from.geometry.body!.crosses(route[i - 1], route[i]),
              isFalse,
            );
            expect(to.geometry.body!.crosses(route[i - 1], route[i]), isFalse);
          }
        }

        await connect(a, b);
        expectConnection();
        final connected = app.project;
        for (final (first, second) in [(a, b), (b, a), (a, b)]) {
          await connect(first, second);
          expect(app.project, same(connected));
          expect(app.status, contains('již spojuje vodič'));
          expect(app.undoHistory, hasLength(1));
          expectConnection();
        }

        app.renameProject('Renamed');
        app.undo();
        await tester.pump();
        final beforeRetry = app.project;
        await connect(b, a);
        expect(app.project, same(beforeRetry));
        expect(app.canRedo, isTrue);
        app.undo();
        await tester.pump();
        expect(app.sheet.wires, isEmpty);
        expect(_paintedWires(tester), isEmpty);
        app.redo();
        await tester.pump();
        expectConnection();
        app.redo();
        expect(app.project.name, 'Renamed');
        final reopened = EcadProject.fromJson(app.project.toJson());
        expect(
          reopened.pages.single.wires.single.toJson(),
          app.sheet.wires.single.toJson(),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  }

  testWidgets('drag preview draws exactly the route the move commits', (
    tester,
  ) async {
    final (engine, view) = await _mountDrag(tester, _project());
    _expectPainted(
      _paintedWires(tester).single,
      WireRouter.path(_sheet.wires.single, _devices(_sheet)),
    );

    final pointer = await tester.startGesture(
      view.worldToLocal(const Vec2(300, 370))!,
    );
    await tester.pump();
    await pointer.moveTo(view.worldToLocal(const Vec2(600, 370))!);
    await tester.pump();
    final preview = _paintedWires(tester).single;
    expect(engine.project.revision, 0);
    expect(preview.getBounds().left, greaterThanOrEqualTo(520));

    await pointer.up();
    await tester.pump();
    final sheet = engine.project.pages.single;
    expect(sheet.deviceById('m')!.position, const Vec2(600, 370));
    final committed = WireRouter.path(sheet.wires.single, _devices(sheet));
    expect(committed, const [
      Vec2(620, 400),
      Vec2(630, 400),
      Vec2(630, 260),
      Vec2(520, 260),
      Vec2(520, 290),
    ]);
    _expectPainted(preview, committed);
    _expectPainted(_paintedWires(tester).single, committed);
    expect(tester.takeException(), isNull);
  });

  test('SVG export draws the committed route of a moved device', () {
    final engine = ProjectEngine(_project());
    engine.execute([
      MoveDevices('sheet', {'m': const Vec2(600, 370)}),
    ]);
    final svg = ProjectExportService().svg(engine.project);
    expect(
      svg,
      contains('<polyline points="620,400 630,400 630,260 520,260 520,290" '),
    );
    expect(svg, isNot(contains('450,400')));
  });

  test(
    'property moves and rotation keep the wire attached and are undoable',
    () {
      final app = EditorController(
        initialProject: _project(),
        persistence: _MemoryPersistence(),
      );
      addTearDown(app.dispose);
      final original = app.sheet.wires.single.toJson();
      final motor = app.sheet.deviceById('m')!;
      app.select({'m'});
      app.updateDevice(motor.copyWith(position: const Vec2(600, 370)));
      final moved = app.sheet.wires.single;
      _expectClearOfBodies(
        WireRouter.path(moved, _devices(app.sheet)),
        moved,
        app.sheet,
      );
      app.undo();
      expect(app.sheet.wires.single.toJson(), original);

      for (var turn = 1; turn <= 4; turn++) {
        app.rotateSelection();
        final wire = app.sheet.wires.single;
        _expectClearOfBodies(
          WireRouter.path(wire, _devices(app.sheet)),
          wire,
          app.sheet,
        );
      }
      for (var turn = 1; turn <= 4; turn++) {
        app.undo();
      }
      expect(app.sheet.wires.single.toJson(), original);
    },
  );
}
