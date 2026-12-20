// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/wire_route_description.dart';

import '../packages/ecad_core/test/drag_fixture.dart';
import '../packages/ecad_core/test/support.dart';

class _MemoryPersistence extends ProjectPersistence {
  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async => 'memory';
}

Device _block(String id, Vec2 at, PortSide side) => Device(
  id: id,
  componentId: 'component_$id',
  functionId: 'function_$id',
  position: at,
  symbol: PortBlockSpec(
    width: 20,
    height: 20,
    ports: [
      BlockPort(id: 'p', terminalId: 'terminal_$id', side: side, fraction: .5),
    ],
  ),
);

class _CountedSheet extends Sheet {
  _CountedSheet()
    : super(
        id: 'hidden',
        name: 'Unshown',
        number: '2',
        devices: [
          _block('hidden_a', const Vec2(100, 100), PortSide.right),
          _block('hidden_b', const Vec2(300, 100), PortSide.left),
        ],
      );

  int reads = 0;

  @override
  List<Device> get devices {
    reads++;
    return super.devices;
  }
}

const _palette = CanvasPalette(
  background: Colors.white,
  paper: Colors.white,
  ink: Colors.black,
  muted: Colors.black,
  grid: Colors.grey,
  selection: Colors.blue,
  wire: Colors.black,
  sheetBorder: Colors.black,
);

Future<EditorController> _mount(
  WidgetTester tester,
  Sheet sheet,
  Set<String> selected, {
  Size size = const Size(1100, 780),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final project = syntheticProject(
    id: 'synthetic',
    name: sheet.name,
    pages: [sheet],
  );
  final app = EditorController(
    initialProject: project,
    persistence: _MemoryPersistence(),
  );
  addTearDown(app.dispose);
  app.select(selected);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(splashFactory: InkRipple.splashFactory),
      home: ListenableBuilder(
        listenable: app,
        builder:
            (context, _) => SchematicCanvas(
              project: app.project,
              sheet: app.sheet,
              documentIdentity: app,
              selectedIds: app.selectedIds,
              mode: app.mode,
              placingDevice: app.placingDevice,
              onMoveIntoWire: app.confirmWireMove,
              showGrid: false,
              palette: _palette,
              controller: app.viewport,
              onSelectionChanged: app.select,
              onMoveDevices: app.moveDevices,
              onMoveSelection: app.moveSelection,
              onPlaceDevice: app.placeDevice,
              onConnect: app.connect,
              onDeleteWire: app.deleteWire,
              onPlacementError: app.reportLocalized,
            ),
      ),
    ),
  );
  app.viewport.reset();
  await tester.pump();

  return app;
}

void main() {
  testWidgets('placement, arrow and wire split previews skip distant anchors', (
    tester,
  ) async {
    final (original, wires) = anchoredSheet(distant: 240);
    final fuse = syntheticDevice(
      id: 'fuse',
      kind: DeviceKind.fuse,
      position: const Vec2(500, 240),
      rotation: 270,
    );
    final sheet = original.copyWith(devices: [...original.devices, fuse]);
    final app = await _mount(tester, sheet, {'fuse'});
    final view = app.viewport;
    view.revealDevice(
      documentIdentity: app,
      sheetId: sheet.id,
      deviceId: fuse.id,
      zoom: 1,
    );
    view.focus();
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final at = view.worldToLocal(fuse.position)!;
    final drop = view.worldToLocal(const Vec2(500, 160))!;
    await mouse.addPointer(location: at);
    for (final wire in wires.skip(80)) {
      wire.endpointReads = 0;
      wire.reads = 0;
    }
    void untouched() {
      expect(wires.skip(80).map((w) => w.endpointReads), everyElement(0));
      expect(wires.skip(80).map((w) => w.reads), everyElement(0));
      expect(app.canUndo, isFalse);
    }

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    untouched();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await mouse.down(at);
    await mouse.moveTo(drop);
    await tester.pump();
    expect(find.textContaining('Nové spoje (2)'), findsOneWidget);
    untouched();
    await mouse.cancel();
    await mouse.removePointer();
    app.select({});
    app.setMode(CanvasMode.place, kind: DeviceKind.fuse);
    app.rotateSelection();
    await tester.pump();
    final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await hover.addPointer(location: at);
    await hover.moveTo(drop);
    await tester.pump();
    expect(find.textContaining('Nové spoje (2)'), findsOneWidget);
    untouched();
    await hover.removePointer();
  });

  testWidgets('six dragged corners ignore 240 wires below the viewport', (
    tester,
  ) async {
    const measure = bool.fromEnvironment('ECAD_MEASURE_DRAG');
    for (final distant in measure ? const [0, 240, 0] : const [240]) {
      final (sheet, wires) = anchoredSheet(extraCorners: 5, distant: distant);
      expect(sheet.corners, hasLength(6));
      expect(wires, hasLength(80 + distant));
      final app = await _mount(tester, sheet, {
        'spare0',
        for (final c in sheet.corners) c.id,
      }, size: const Size(2200, 1100));
      final view = app.viewport;
      expect(
        view.revealDevice(
          documentIdentity: app,
          sheetId: sheet.id,
          deviceId: 'q_4_16',
          zoom: 1,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      final drag = await tester.startGesture(
        view.worldToLocal(sheet.corners.first.position)!,
      );
      await tester.pump();
      for (final w in wires) {
        w.endpointReads = 0;
        w.reads = 0;
      }
      final samples = <int>[];
      for (var i = 0; i < (measure ? 121 : 50); i++) {
        final next = view.worldToLocal(Vec2(9660 + 10.0 * (i % 7), 720))!;
        final watch = measure ? (Stopwatch()..start()) : null;
        await drag.moveTo(next);
        await tester.pump();
        if (watch != null && i >= 21) samples.add(watch.elapsedMicroseconds);
      }
      expect(wires[79].endpointReads, greaterThan(0));
      expect(wires.skip(80).map((w) => w.endpointReads), everyElement(0));
      expect(wires.skip(80).map((w) => w.reads), everyElement(0));
      await drag.cancel();
      await tester.pumpWidget(const SizedBox.shrink());
      if (measure) {
        samples.sort();
        debugPrint(
          'Distant wires $distant, median ${(samples[49] + samples[50]) / 2000} ms, '
          'p95 ${samples[94] / 1000} ms',
        );
      }
    }
  });

  testWidgets('a warning on another wire is ambiguous only on the line', (
    tester,
  ) async {
    final short = Wire(
      id: 'short',
      from: const TerminalRef(deviceId: 'c', portId: 'p'),
      to: const TerminalRef(deviceId: 'd', portId: 'p'),
      waypoints: const [Vec2(250, 200), Vec2(450, 200)],
    );
    final long = Wire(
      id: 'long',
      from: const TerminalRef(deviceId: 'a', portId: 'p'),
      to: const TerminalRef(deviceId: 'b', portId: 'p'),
    );
    final sheet = Sheet(
      id: 's',
      name: 'Warning',
      number: '1',
      showFrame: false,
      devices: [
        _block('a', const Vec2(100, 200), PortSide.right),
        _block('b', const Vec2(900000, 200), PortSide.left),
        _block('c', const Vec2(250, 100), PortSide.bottom),
        _block('d', const Vec2(450, 320), PortSide.top),
      ],
      wires: [short, long],
    );
    final routing = SheetRouting(sheet);
    expect(routing.route(short).conflict, isNull);
    expect(routing.route(long).unverified, isTrue);
    expect(routing.route(long).points, isEmpty);
    expect(routing.route(long).conflict, const Vec2(250, 200));
    final app = await _mount(tester, sheet, {});
    final view = app.viewport;
    expect(
      view.revealDevice(
        documentIdentity: app,
        sheetId: sheet.id,
        deviceId: 'a',
        zoom: 1,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    for (final (point, deleted) in const [
      (Vec2(250, 200), null),
      (Vec2(246, 204), 'long'),
      (Vec2(290, 200), 'short'),
    ]) {
      final before = app.project;
      await tester.tapAt(view.worldToLocal(point)!);
      await tester.pump();
      if (deleted == null) expect(app.status, contains('více vodičů'));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      if (deleted == null) {
        expect(app.project, same(before));
        expect(find.byKey(const ValueKey('select-short')), findsOneWidget);
        expect(find.byKey(const ValueKey('select-long')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      } else {
        expect(app.sheet.wires.single.id, deleted == 'long' ? 'short' : 'long');
        app.undo();
        await tester.pump();
        expect(app.sheet, same(sheet));
      }
    }
  });

  for (final second in [false, true]) {
    testWidgets(
      'a new crossing rejects the drop with a second corner selected: $second',
      (tester) async {
        final start = Vec2(400, second ? 340 : 250);
        final sheet = Sheet(
          id: 's',
          name: 'Crossing',
          number: '1',
          showFrame: false,
          devices: [
            _block('a', const Vec2(120, 200), PortSide.right),
            _block('b', const Vec2(600, 200), PortSide.left),
            _block('c', Vec2(400, second ? 270 : 210), PortSide.bottom),
            _block('d', Vec2(340, second ? 500 : 450), PortSide.top),
          ],
          corners: [
            if (second)
              const ConnectionCorner(id: 'other', position: Vec2(400, 490)),
            ConnectionCorner(
              id: 'corner',
              position: start,
              orientation: CornerOrientation.topRight,
            ),
          ],
          wires: [
            Wire(
              id: 'ab',
              from: const TerminalRef(deviceId: 'a', portId: 'p'),
              to: const TerminalRef(deviceId: 'b', portId: 'p'),
            ),
            Wire(
              id: 'cd',
              from: const TerminalRef(deviceId: 'c', portId: 'p'),
              to: const TerminalRef(deviceId: 'd', portId: 'p'),
            ),
          ],
        );
        final app = await _mount(tester, sheet, {
          'c',
          'corner',
          if (second) 'other',
        });
        final before = app.project;
        final drag = await tester.startGesture(
          app.viewport.worldToLocal(start)!,
        );
        await drag.moveTo(const Offset(340, 200));
        await tester.pump();
        expect(
          find.textContaining('V tomto bodě je více vodičů'),
          findsOneWidget,
        );
        expect(find.textContaining('Roh by přerušil'), findsNothing);
        expect(app.project, same(before));
        await drag.up();
        await tester.pump();
        expect(app.status, contains('V tomto bodě je více vodičů'));
        expect(app.project, same(before));
        expect(app.canUndo, isFalse);
      },
    );
  }

  for (final created in [true, false]) {
    testWidgets(
      'dragging corner endpoints ${created ? 'creates' : 'clears'} a crossing',
      (tester) async {
        final (:sheet, :positions) = movingCornerCrossing(created: created);
        final app = await _mount(tester, sheet, positions.keys.toSet());
        final before = app.project;
        final drag = await tester.startGesture(
          app.viewport.worldToLocal(sheet.cornerById('drop')!.position)!,
        );
        await drag.moveTo(app.viewport.worldToLocal(positions['drop']!)!);
        await tester.pump();
        const message = 'V tomto bodě je více vodičů';
        expect(
          find.textContaining(message),
          created ? findsOneWidget : findsNothing,
        );
        expect(find.textContaining('Neověřená trasa'), findsNothing);
        expect(find.textContaining('Roh by přerušil'), findsNothing);
        expect(find.textContaining('OBSAZENO'), findsNothing);
        expect(app.project, same(before));
        await drag.up();
        await tester.pump();
        if (created) {
          expect(app.status, contains(message));
          expect(app.project, same(before));
          expect(app.canUndo, isFalse);
        } else {
          expect(app.project.revision, before.revision + 1);
          for (final corner in app.sheet.corners) {
            expect(corner.position, positions[corner.id]);
          }
          final index = ConnectivityIndex.build(app.project);
          final nodes = index.portNodes;
          for (final w in sheet.wires) {
            expect(index.connected(nodes[w.from]!, nodes[w.to]!), isTrue);
          }
          app.undo();
          expect(app.sheet, same(sheet));
        }
      },
    );
  }

  testWidgets('a graphic and a corner move together without cutting a wire', (
    tester,
  ) async {
    final sheet = Sheet(
      id: 's',
      name: 'Group',
      number: '1',
      showFrame: false,
      devices: [
        _block('a', const Vec2(120, 200), PortSide.right),
        _block('b', const Vec2(600, 200), PortSide.left),
      ],
      wires: [
        Wire(
          id: 'ab',
          from: const TerminalRef(deviceId: 'a', portId: 'p'),
          to: const TerminalRef(deviceId: 'b', portId: 'p'),
        ),
      ],
      corners: const [ConnectionCorner(id: 'corner', position: Vec2(340, 250))],
      graphics: [
        DrawingElement(
          id: 'text',
          kind: DrawingKind.text,
          position: const Vec2(120, 450),
          width: 80,
          height: 20,
          text: 'Popis',
        ),
      ],
    );
    final app = await _mount(tester, sheet, {'corner', 'text'});
    final drag = await tester.startGesture(const Offset(340, 250));
    await drag.moveTo(const Offset(340, 200));
    await tester.pump();
    expect(find.textContaining('Roh by přerušil'), findsNothing);
    expect(find.textContaining('Zanikající spoje'), findsNothing);
    await drag.up();
    await tester.pump();
    expect(app.sheet.wires.single, same(sheet.wires.single));
    expect(app.sheet.corners.single.position, const Vec2(340, 200));
    expect(app.sheet.graphics.single.position, const Vec2(120, 400));
    app.undo();
    expect(app.sheet, same(sheet));
  });

  testWidgets('group drag commits the same manual route as its preview', (
    tester,
  ) async {
    final wire = Wire(
      id: 'wire',
      from: const TerminalRef(deviceId: 'a', portId: 'p'),
      to: const CornerRef(cornerId: 'corner', portId: 'a'),
      waypoints: const [
        Vec2(140, 100),
        Vec2(140, 170),
        Vec2(240, 170),
        Vec2(240, 200),
      ],
    );
    final app = await _mount(
      tester,
      Sheet(
        id: 's',
        name: 'Group movement',
        number: '1',
        showFrame: false,
        devices: [_block('a', const Vec2(100, 100), PortSide.right)],
        corners: const [
          ConnectionCorner(id: 'corner', position: Vec2(200, 200)),
        ],
        wires: [wire],
      ),
      {'a', 'corner'},
    );

    Rect routeBounds() {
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
              ((args[1] as Paint).strokeWidth - 1.35).abs() < 1e-5) {
            paths.add((args[0] as Path).getBounds());
          }
          return true;
        }),
      );
      return paths.single;
    }

    final mouse = await tester.startGesture(
      const Offset(100, 100),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(30, 20));
    await tester.pump();
    final preview = routeBounds();
    await mouse.up();
    await tester.pump();
    expect(routeBounds(), preview);
    const translated = [
      Vec2(170, 120),
      Vec2(170, 190),
      Vec2(270, 190),
      Vec2(270, 220),
    ];
    expect(app.sheet.wires.single.waypoints, translated);
    app.undo();
    expect(app.sheet.wires.single.waypoints, wire.waypoints);
    app.redo();
    expect(app.sheet.wires.single.waypoints, translated);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox());
  });

  test('two corners move their complete manual route in one history step', () {
    final wire = Wire(
      id: 'wire',
      from: const CornerRef(cornerId: 'one', portId: 'a'),
      to: const CornerRef(cornerId: 'two', portId: 'b'),
      waypoints: const [
        Vec2(260, 200),
        Vec2(260, 260),
        Vec2(330, 260),
        Vec2(330, 300),
      ],
    );
    final app = EditorController(
      initialProject: EcadProject(
        id: 'synthetic',
        name: 'Two corners',
        pages: [
          Sheet(
            id: 's',
            name: 'Two corners',
            number: '1',
            corners: const [
              ConnectionCorner(id: 'one', position: Vec2(200, 200)),
              ConnectionCorner(
                id: 'two',
                position: Vec2(400, 300),
                orientation: CornerOrientation.topRight,
              ),
            ],
            wires: [wire],
          ),
        ],
      ),
      persistence: _MemoryPersistence(),
    );
    addTearDown(app.dispose);
    app.moveSelection(
      devices: {},
      graphics: {},
      corners: {'one': const Vec2(230, 220), 'two': const Vec2(430, 320)},
    );
    expect(app.project.revision, 1);
    expect(app.sheet.wires.single.waypoints, [
      for (final point in wire.waypoints) point + const Vec2(30, 20),
    ]);
    app.undo();
    expect(app.sheet.wires.single.waypoints, wire.waypoints);
    app.redo();
    expect(app.sheet.wires.single.waypoints, [
      for (final point in wire.waypoints) point + const Vec2(30, 20),
    ]);
  });

  test('a device and continuation preserve their manual bends together', () {
    final wire = Wire(
      id: 'wire',
      from: const TerminalRef(deviceId: 'a', portId: 'p'),
      to: const ContinuationRef(markerId: 'marker'),
      waypoints: const [
        Vec2(140, 100),
        Vec2(140, 170),
        Vec2(240, 170),
        Vec2(240, 200),
      ],
    );
    final base = syntheticProject(
      id: 'synthetic',
      name: 'Continuation movement',
      pages: [
        Sheet(
          id: 's',
          name: 'Continuation movement',
          number: '1',
          devices: [_block('a', const Vec2(100, 100), PortSide.right)],
          continuations: const [
            ContinuationMarker(
              id: 'marker',
              linkId: 'link',
              position: Vec2(300, 200),
            ),
          ],
          wires: [wire],
        ),
      ],
    );
    final app = EditorController(
      initialProject: base.copyWith(
        continuationLinks: const [ContinuationLink(id: 'link', label: 'Link')],
      ),
      persistence: _MemoryPersistence(),
    );
    addTearDown(app.dispose);
    app.moveSelection(
      devices: {'a': const Vec2(130, 120)},
      graphics: {},
      markers: {'marker': const Vec2(330, 220)},
    );
    expect(app.sheet.wires.single.waypoints, [
      for (final point in wire.waypoints) point + const Vec2(30, 20),
    ]);
    app.undo();
    expect(app.sheet.wires.single.waypoints, wire.waypoints);
  });

  test('direct hover ignores hidden pages and caches within one snapshot', () {
    final hidden = _CountedSheet();
    final active = Sheet(
      id: 's',
      name: 'Direct',
      number: '1',
      devices: [
        _block('a', const Vec2(100, 100), PortSide.right),
        _block('b', const Vec2(300, 100), PortSide.left),
      ],
    );
    final project = syntheticProject(
      id: 'synthetic',
      name: 'Direct',
      pages: [active, hidden],
    );
    final resolver = ProjectResolver(project);
    final wire = resolver.wires(active).single;
    hidden.reads = 0;
    final info = resolveWireRouteHoverInfo(
      resolver: resolver,
      sheet: active,
      wireId: wire.id,
    );
    expect(info, isNotNull);
    expect(hidden.reads, 0);
    for (var i = 0; i < 10; i++) {
      expect(
        resolveWireRouteHoverInfo(
          resolver: resolver,
          sheet: active,
          wireId: wire.id,
        ),
        same(info),
      );
    }
    expect(hidden.reads, 0);
    final renamed = project.copyWith(
      components: [
        project.components.first.copyWith(designation: '-RENAMED'),
        ...project.components.skip(1),
      ],
    );
    final next = resolveWireRouteHoverInfo(
      resolver: ProjectResolver(renamed),
      sheet: active,
      wireId: wire.id,
    );
    expect(next, isNot(same(info)));
    expect(next!.label, contains('-RENAMED'));
    expect(info!.label, isNot(contains('-RENAMED')));
  });

  test(
    'corner hover reuses the route graph for another wire in the same scene',
    () {
      final hidden = _CountedSheet();
      final active = Sheet(
        id: 's',
        name: 'Corner',
        number: '1',
        devices: [
          _block('a', const Vec2(320, 200), PortSide.left),
          _block('b', const Vec2(200, 320), PortSide.top),
        ],
        corners: const [
          ConnectionCorner(id: 'corner', position: Vec2(200, 200)),
        ],
      );
      final project = syntheticProject(
        id: 'synthetic',
        name: 'Corner',
        pages: [active, hidden],
      );
      final resolver = ProjectResolver(project);
      final wires = resolver.wires(active);
      expect(wires, hasLength(2));
      hidden.reads = 0;
      final first = resolveWireRouteHoverInfo(
        resolver: resolver,
        sheet: active,
        wireId: wires.first.id,
      );
      expect(first, isNotNull);
      expect(hidden.reads, greaterThan(0));
      hidden.reads = 0;
      final second = resolveWireRouteHoverInfo(
        resolver: resolver,
        sheet: active,
        wireId: wires.last.id,
      );
      expect(second, isNotNull);
      expect(
        second!.label,
        anyOf(first!.label, '${first.to.label} → ${first.from.label}'),
      );
      expect(hidden.reads, 0);
    },
  );
}
