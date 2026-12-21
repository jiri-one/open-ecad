// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/keyboard_shortcuts.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/wire_route_description.dart';

import '../packages/ecad_core/test/drag_fixture.dart';
import '../packages/ecad_core/test/junction_scene.dart' as junction;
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

class _CountedMarker extends ContinuationMarker {
  _CountedMarker({
    required super.id,
    required super.linkId,
    required super.position,
  });
  int reads = 0;
  @override
  String get id {
    reads++;
    return super.id;
  }
}

class _CountedSheet extends Sheet {
  _CountedSheet({super.continuations})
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
  List<ContinuationMarker> get continuations {
    reads++;
    return super.continuations;
  }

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

Future<EditorController> mountWiring(
  WidgetTester tester,
  Sheet sheet,
  Set<String> selected, {
  Size size = const Size(1100, 780),
  KeyboardShortcuts shortcuts = const KeyboardShortcuts.defaults(),
  Sheet? hidden,
  List<ContinuationLink> links = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final project = syntheticProject(
    id: 'synthetic',
    name: sheet.name,
    pages: [sheet, if (hidden != null) hidden],
  ).copyWith(continuationLinks: links);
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
              shortcuts: shortcuts,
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
              onEditWire: app.editWire,
              onMakeWireManual: app.makeWireManual,
              onPlacementError: app.reportLocalized,
            ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  app.viewport.reset();
  await tester.pump();

  return app;
}

Sheet _markers(String id, List<ContinuationMarker> markers) => Sheet(
  id: 's$id',
  name: 'Links',
  number: id,
  showFrame: false,
  continuations: markers,
);

int _referencesAt(WidgetTester tester, double xMin) =>
    _textCentres(tester).where((p) => p.dx >= xMin).length;

List<Offset> _textCentres(WidgetTester tester) {
  final centres = <Offset>[];
  var at = Offset.zero;
  expect(
    find
        .descendant(
          of: find.byType(SchematicCanvas),
          matching: find.byType(CustomPaint),
        )
        .first,
    paints..everything((method, args) {
      if (method == #translate) {
        at = Offset(args[0] as double, args[1] as double);
      }
      if (method == #drawParagraph) centres.add(at);
      return true;
    }),
  );
  return centres;
}

void main() {
  Sheet facing({double x = 500, bool neighbor = false}) => Sheet(
    id: 's',
    name: 'Wires',
    number: '1',
    devices: [
      block('a', const Vec2(100, 240), PortSide.right),
      block('b', Vec2(x, 240), PortSide.left),
      if (neighbor) ...[
        block('c', const Vec2(200, 350), PortSide.top),
        block('d', const Vec2(400, 130), PortSide.bottom),
      ],
    ],
    wires: [
      if (neighbor)
        Wire(
          id: 'other',
          from: const TerminalRef(deviceId: 'c', portId: 'port'),
          to: const TerminalRef(deviceId: 'd', portId: 'port'),
        ),
    ],
  );

  testWidgets('a unique pair of touching pins can become a manual wire', (
    tester,
  ) async {
    final app = await mountWiring(tester, facing(x: 120), {});
    final wire = AutoConnect.automaticWires(app.sheet).single;
    final before = SheetRouting(app.sheet).route(wire).points;
    app.makeWireManual(app.project, wire);
    await tester.pump();
    expect(app.sheet.wires, hasLength(1), reason: app.status);
    final manual = app.sheet.wires.single;
    expect(manual.orderedEnds, wire.orderedEnds);
    final route = SheetRouting(app.sheet).route(manual);
    expect(route.problem, isNull);
    expect(route.points, WireRouter.simplify(before));
    expect(AutoConnect.automaticWires(app.sheet), isEmpty);
  });

  testWidgets(
    'conversion keeps both the auto route and its crossing neighbor',
    (tester) async {
      final app = await mountWiring(tester, facing(neighbor: true), {});
      final page = app.sheet;
      final plan = SheetRouting(page);
      final wire = AutoConnect.automaticWires(page).single;
      app.makeWireManual(app.project, wire);
      await tester.pump();
      expect(app.sheet.wires, hasLength(2), reason: app.status);
      for (final next in [app.sheet, Sheet.fromJson(app.sheet.toJson())]) {
        for (final w in next.wires) {
          expect(
            SheetRouting(next).route(w).points,
            plan.route(w.id == 'other' ? page.wires.single : wire).points,
          );
        }
      }
    },
  );

  testWidgets('converting again after undo assigns the same manual ID', (
    tester,
  ) async {
    final app = await mountWiring(tester, facing(), {});
    void convert() => app.makeWireManual(
      app.project,
      AutoConnect.automaticWires(app.sheet).single,
    );
    convert();
    final id = app.sheet.wires.single.id;
    app.undo();
    app.redo();
    expect(app.sheet.wires.single.id, id);
    app.undo();
    convert();
    await tester.pump();
    expect(app.sheet.wires.single.id, id);
  });

  testWidgets('a configured arrow turns the selection during a drag', (
    tester,
  ) async {
    final sheet = junction.scene(crossing: false).pages.single;
    final app = await mountWiring(
      tester,
      sheet,
      {'west'},
      shortcuts: const KeyboardShortcuts.defaults().withBindings(
        EditorCommand.rotate,
        const [ShortcutBinding(key: LogicalKeyboardKey.arrowUp)],
      ),
    );
    final drag = await tester.startGesture(
      app.viewport.worldToLocal(const Vec2(100, 240))!,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(20, 40));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(app.canUndo, isFalse);
    await drag.up();
    await tester.pump();
    expect(app.undoHistory, hasLength(1));
    expect(app.sheet.deviceById('west')!.position, const Vec2(120, 280));
    expect(app.sheet.deviceById('west')!.rotation, 90);
  });

  testWidgets('reverse rotation never stores an obstructed anchor', (
    tester,
  ) async {
    final s =
        junction
            .scene(crossing: false, via: const [Vec2(170, 240), Vec2(430, 240)])
            .pages
            .single;
    final page = s.copyWith(
      devices: [
        ...s.devices,
        block('obstacle', const Vec2(170, 215), PortSide.right),
      ],
    );
    final app = await mountWiring(tester, page, {'west'});
    app.rotateSelection(reverse: true);
    await tester.pump();
    final saved = EcadProject.fromJson(app.project.toJson()).pages.single;
    expect(SheetRouting(saved).route(saved.wires.single).problem, isNull);
    expect(saved.wires.single.waypoints, s.wires.single.waypoints);
    expect(saved.deviceById('west')!.rotation, 270);
    expect(app.undoHistory, hasLength(1));
  });

  testWidgets('a stable star keeps remote peers indexed during a local drag', (
    tester,
  ) async {
    const leaf = ContinuationMarker(
      id: 'leaf',
      linkId: 'star',
      position: Vec2(220, 220),
    );
    const centre = ContinuationMarker(
      id: 'hub',
      linkId: 'star',
      position: Vec2(100, 100),
    );
    final distant = [
      for (final group in ['star', 'other'])
        for (var i = 0; i < 240; i++)
          _CountedMarker(
            id: '${group}_$i',
            linkId: group,
            position: Vec2(120 + i * 4.0, group == 'star' ? 100 : 650),
          ),
    ];
    final app = await mountWiring(
      tester,
      _markers('1', [centre, leaf]),
      {'leaf'},
      hidden: _markers('2', distant),
      links: const [
        ContinuationLink(
          id: 'star',
          label: 'Star',
          mode: ContinuationMode.star,
        ),
        ContinuationLink(
          id: 'other',
          label: 'Other',
          mode: ContinuationMode.star,
        ),
      ],
    );
    final drag = await tester.startGesture(
      app.viewport.worldToLocal(leaf.position)!,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(20, 20));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    for (final peer in distant) {
      peer.reads = 0;
    }
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(10, 0));
      await tester.pump();
    }
    expect(distant.fold(0, (n, m) => n + m.reads), 0);
    expect(app.project.revision, 0);
    await drag.up();
    await tester.pump();
    expect(app.project.revision, 1, reason: app.status);
  });

  testWidgets('a stationary label stays inside the page during a peer drag', (
    tester,
  ) async {
    const local = ContinuationMarker(
      id: 'a',
      linkId: 'ref',
      position: Vec2(210, 230),
    );
    const stationary = ContinuationMarker(
      id: 'edge',
      linkId: 'ref',
      position: Vec2(1050, 400),
      direction: PortSide.top,
    );
    final app = await mountWiring(
      tester,
      _markers('1', [local, stationary]),
      {'a'},
      links: const [
        ContinuationLink(
          id: 'ref',
          label: 'Long continuation name near the edge',
        ),
      ],
    );
    final edge = schematicContent(app.project, app.sheet).right;
    List<Offset> atEdge() =>
        _textCentres(
          tester,
        ).where((p) => p.dx >= 800 && p.dy > 350 && p.dy < 475).toList();
    final before = atEdge();
    expect(before, hasLength(2));
    expect(before.every((p) => p.dx < edge), isTrue);
    final drag = await tester.startGesture(
      app.viewport.worldToLocal(local.position)!,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(100, 30));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(atEdge(), before);
    await drag.up();
    await tester.pump();
    expect(app.project.revision, 1, reason: app.status);
    expect(atEdge(), before);
  });

  testWidgets('a turn with a change of star centre previews the new targets', (
    tester,
  ) async {
    const source = ContinuationMarker(
      id: 'a',
      linkId: 'star',
      position: Vec2(210, 230),
    );
    const stationary = ContinuationMarker(
      id: 'b',
      linkId: 'star',
      position: Vec2(320, 400),
    );
    final hidden = _CountedSheet(
      continuations: const [
        ContinuationMarker(id: 'c', linkId: 'star', position: Vec2(370, 520)),
      ],
    );
    final app = await mountWiring(
      tester,
      _markers('1', [source, stationary]),
      {'a'},
      hidden: hidden,
      links: const [
        ContinuationLink(
          id: 'star',
          label: 'Star',
          mode: ContinuationMode.star,
        ),
      ],
    );
    final drag = await tester.startGesture(
      app.viewport.worldToLocal(source.position)!,
      kind: PointerDeviceKind.mouse,
    );
    hidden.reads = 0;
    await drag.moveBy(const Offset(430, 30));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    final preview = _referencesAt(tester, 540);
    final total = _referencesAt(tester, 0);
    expect(app.project.revision, 0);
    expect(hidden.reads, 0);
    await drag.up();
    await tester.pump();
    expect(app.project.revision, 1, reason: app.status);
    expect(preview, 2);
    expect(preview, _referencesAt(tester, 540));
    expect(total, _referencesAt(tester, 0));
    expect(
      app.resolver.continuations
          .drawingTargets(app.sheet.continuations.first)
          .single
          .marker
          .id,
      'b',
    );
  });

  testWidgets(
    'a full turn restores both continuation text angles across a save',
    (tester) async {
      const marker = ContinuationMarker(
        id: 'a',
        linkId: 'link',
        position: Vec2(210, 230),
        direction: PortSide.top,
        nameAngle: 90,
        referenceAngle: 270,
      );
      final app = await mountWiring(
        tester,
        _markers('1', [marker]),
        {'a'},
        links: const [ContinuationLink(id: 'link', label: 'Link')],
      );
      for (var i = 0; i < 4; i++) {
        app.rotateSelection();
        await tester.pump();
        final current = app.sheet.continuations.single;
        expect(current.validTextAngles, isTrue);
        final saved = ContinuationMarker.fromJson(current.toJson());
        expect(saved.facing(PortSide.top).toJson(), marker.toJson());
        if (!current.vertical) {
          expect((current.nameAngle, current.referenceAngle), (0, 0));
        }
      }
      expect(app.undoHistory, hasLength(4), reason: app.status);
      expect(app.sheet.continuations.single.toJson(), marker.toJson());
    },
  );

  testWidgets('a long off-grid drag and turn commits only the last pose', (
    tester,
  ) async {
    const origin = Vec2(153.5, 151.25);
    final sheet = Sheet(
      id: 'group',
      name: 'Group',
      number: '1',
      showFrame: false,
      devices: [
        _block('a', origin, PortSide.right).copyWith(mirrored: true),
        _block('b', const Vec2(540, 370), PortSide.top),
      ],
      continuations: const [
        ContinuationMarker(
          id: 'source',
          linkId: 'link',
          position: Vec2(720.5, 510.25),
          direction: PortSide.top,
          nameAngle: 90,
          referenceAngle: 270,
          flow: ContinuationFlow.outgoing,
        ),
      ],
      corners: const [
        ConnectionCorner(id: 'elbow', position: Vec2(350, 180)),
        ConnectionCorner(
          id: 'tee',
          position: Vec2(660, 200),
          kind: JunctionKind.tee,
        ),
      ],
      graphics: [
        DrawingElement(
          id: 'text',
          kind: DrawingKind.text,
          position: const Vec2(350, 480),
          width: 85,
          height: 22,
          text: 'Group',
        ),
      ],
      wires: [
        Wire(
          id: 'w',
          from: const TerminalRef(deviceId: 'a', portId: 'p'),
          to: const TerminalRef(deviceId: 'b', portId: 'p'),
        ),
      ],
    );
    final hidden = _CountedSheet(
      continuations: const [
        ContinuationMarker(
          id: 'target',
          linkId: 'link',
          position: Vec2(290, 280),
          direction: PortSide.right,
        ),
      ],
    );
    final app = await mountWiring(
      tester,
      sheet,
      {'a', 'elbow', 'tee', 'text', 'source'},
      hidden: hidden,
      links: const [ContinuationLink(id: 'link', label: 'Link')],
    );
    final base = app.project;
    final start = app.viewport.worldToLocal(origin)!;
    final drag = await tester.startGesture(start);
    await tester.pump();
    hidden.reads = 0;
    for (var i = 1; i <= 30; i++) {
      await drag.moveTo(start + Offset(i * 4, i * 2));
      if (i == 6 || i == 14 || i == 25) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      }
      await tester.pump();
      expect(app.project, same(base));
      expect(app.canUndo, isFalse);
      expect(app.viewport.hasActiveGesture, isTrue);
      expect(hidden.reads, 0, reason: 'Frame $i');
    }
    final turn = app.viewport.selectionBounds('text')!;
    expect(turn.height, greaterThan(turn.width));
    await drag.up();
    await tester.pump();
    expect(app.project.revision, base.revision + 1, reason: app.status);
    expect(app.undoHistory, hasLength(1));
    expect(app.sheet.deviceById('a')!.position, origin + const Vec2(120, 60));
    expect(app.sheet.deviceById('a')!.rotation, 270);
    expect(app.sheet.deviceById('a')!.mirrored, isTrue);
    final turnedGraphic = sheet.graphics.single.turned(270);
    expect(app.sheet.graphics.single.rotation, 270);
    expect(
      app.sheet.graphics.single.position,
      turnedGraphic.position + const Vec2(120, 60),
    );
    expect(app.viewport.selectionBounds('text'), turn);
    for (final corner in app.sheet.corners) {
      expect(corner.orientation, CornerOrientation.bottomLeft);
      expect(
        corner.position,
        sheet.cornerById(corner.id)!.position + const Vec2(120, 60),
      );
    }
    final marker = app.sheet.continuations.single;
    expect(marker.position, const Vec2(840.5, 570.25));
    expect(marker.direction, PortSide.left);
    expect(marker.flow, ContinuationFlow.outgoing);
    expect((marker.nameAngle, marker.referenceAngle), (0, 0));
    final after = app.sheet.toJson();
    expect(app.sheet.wires.single.id, 'w');
    app.undo();
    expect(app.sheet, same(sheet));
    expect(app.canUndo, isFalse);
    app.redo();
    expect(app.sheet.toJson(), after);
  });

  testWidgets(
    'a full turn at the drag origin, Escape and a new revision leave no drag edit',
    (tester) async {
      final sheet = Sheet(
        id: 'group',
        name: 'Group',
        number: '1',
        showFrame: false,
        devices: [_block('a', const Vec2(210, 160), PortSide.bottom)],
      );
      final app = await mountWiring(tester, sheet, {'a'});
      final start = app.viewport.worldToLocal(sheet.devices.single.position)!;
      for (final mode in ['return', 'cancel', 'revision']) {
        final drag = await tester.startGesture(start);
        await drag.moveBy(const Offset(70, 80));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
        if (mode == 'return') {
          for (var i = 0; i < 3; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
          }
          await drag.moveTo(start);
        } else if (mode == 'cancel') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          expect(
            app.execute([const RenameProject('Another')], 'Rename'),
            isTrue,
          );
        }
        await tester.pump();
        await drag.up();
        await tester.pump();
        expect(app.sheet, same(sheet));
        expect(app.undoHistory, hasLength(mode == 'revision' ? 1 : 0));
        expect(app.viewport.hasActiveGesture, isFalse);
      }
    },
  );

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
    final app = await mountWiring(tester, sheet, {'fuse'});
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
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pump();
    expect(find.textContaining('Nové spoje (2)'), findsNothing);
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
      final app = await mountWiring(tester, sheet, {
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
    final app = await mountWiring(tester, sheet, {});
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
        final app = await mountWiring(tester, sheet, {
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
        final app = await mountWiring(tester, sheet, positions.keys.toSet());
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
    final app = await mountWiring(tester, sheet, {'corner', 'text'});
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
    final app = await mountWiring(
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

  test('direct hover reuses drawn addresses without reading hidden sheets', () {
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
    final wire = SchematicLayout(resolver, active).routes.keys.single;
    hidden.reads = 0;
    final info = resolveWireRouteHoverInfo(
      resolver: resolver,
      sheet: active,
      wireId: wire.id,
    );
    expect(info, isNotNull);
    expect(info!.label, contains('-a:p'));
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
    expect(info.label, isNot(contains('-RENAMED')));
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
