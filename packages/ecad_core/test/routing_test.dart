// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';
import 'support.dart';
import 'drag_fixture.dart' show anchoredSheet;
import 'junction_scene.dart' as junction;
import 'replay_test.dart' show replay;
import 'wire_insertion_test.dart' show failsWith;

Device _device(
  String id,
  DeviceKind kind,
  double x,
  double y, {
  double rotation = 0,
}) => syntheticDevice(
  id: id,
  kind: kind,
  position: Vec2(x, y),
  rotation: rotation,
);

Wire _wire(
  String id,
  String from,
  String fromPort,
  String to,
  String toPort, [
  List<Vec2> waypoints = const [],
]) => Wire(
  id: id,
  from: TerminalRef(deviceId: from, portId: fromPort),
  to: TerminalRef(deviceId: to, portId: toPort),
  waypoints: waypoints,
);

Map<String, Device> _byId(List<Device> devices) => {
  for (final device in devices) device.id: device,
};

Vec2 _step(Vec2 a, Vec2 b) {
  final d = b - a;
  if (d.x.abs() < 1e-6 && d.y.abs() >= 1e-6) return Vec2(0, d.y.sign);
  if (d.y.abs() < 1e-6 && d.x.abs() >= 1e-6) return Vec2(d.x.sign, 0);
  return Vec2.zero;
}

/// Attached at both terminals, orthogonal without repeated, straight-through
/// or doubled-back points, leaving and entering along each terminal's axis
/// and outside both connected symbol bodies.
void _expectSound(List<Vec2> route, Wire wire, Map<String, Device> devices) {
  final start =
      WireRouter.terminal(
        devices[(wire.from as TerminalRef).deviceId]!,
        (wire.from as TerminalRef).portId,
      )!;
  final end =
      WireRouter.terminal(
        devices[(wire.to as TerminalRef).deviceId]!,
        (wire.to as TerminalRef).portId,
      )!;
  expect(route.first, start.point, reason: 'detached start $route');
  expect(route.last, end.point, reason: 'detached end $route');
  for (var i = 1; i < route.length; i++) {
    expect(_step(route[i - 1], route[i]), isNot(Vec2.zero), reason: '$route');
    if (i >= 2) {
      final before = _step(route[i - 2], route[i - 1]);
      final after = _step(route[i - 1], route[i]);
      expect(before.x * after.x + before.y * after.y, 0, reason: '$route');
    }
    for (final body in [start.body!, end.body!]) {
      expect(
        body.crosses(route[i - 1], route[i]),
        isFalse,
        reason: 'segment $i crosses a connected symbol: $route',
      );
    }
  }
  expect(_step(route[0], route[1]), start.direction, reason: '$route');
  expect(_step(route[route.length - 2], route.last), -end.direction);
}

EcadProject checkedMove(EcadProject before, Map<String, Vec2> positions) {
  final sheet = before.pages.single;
  final preview = MovePreview(sheet, positions);
  expect(preview.problem, isNull);
  expect(preview.unverified, isFalse);
  expect(preview.added, isEmpty);
  expect(preview.removed, isEmpty);

  final proposal = SchematicPreview(before, sheet.id, [
    MoveDevices(sheet.id, positions),
  ]);
  expect(proposal.state, PreviewState.proposed);
  final engine = ProjectEngine(before);
  proposal.commit(engine);
  final after = engine.project;
  expect(after.revision, before.revision + 1);
  expect(engine.undoHistory, hasLength(1));
  final old = ConnectivityIndex.build(before),
      moved = ConnectivityIndex.build(after);
  expect(moved.portNodes, old.portNodes);
  for (final node in old.portNodes.values.toSet()) {
    expect(moved.net(node), old.net(node));
  }
  expect(
    moved.wires.map((w) => (w.id, w.from, w.to)),
    unorderedEquals(old.wires.map((w) => (w.id, w.from, w.to))),
  );
  expect(engine.undo(), isTrue);
  expect(engine.project.pages.single.toJson(), sheet.toJson());
  expect(engine.canUndo, isFalse);
  expect(engine.redo(), isTrue);
  expect(engine.project.pages.single.toJson(), after.pages.single.toJson());
  final reopened = EcadProject.fromJson(jsonDecode(jsonEncode(engine.project)));
  for (final page in [after.pages.single, reopened.pages.single]) {
    final routing = SheetRouting(page);
    final wires = AutoConnect.wires(page);
    expect(
      wires.map((w) => w.toJson()),
      preview.routes.keys.map((w) => w.toJson()),
    );
    for (final (i, wire) in wires.indexed) {
      final expected = preview.routes.values.elementAt(i);
      final route = routing.route(wire);
      expect(route.unverified, isFalse);
      expect(route.points, expected.points);
      expect(route.conflict, expected.conflict);
      expect(route.missedWaypoint, expected.missedWaypoint);
      expect(route.selfOverlap, expected.selfOverlap);
      expect(route.selfOverlap, isNull);
    }
  }
  return after;
}

EcadProject _staircase({required bool pinned}) => terminalProject(
  const {'a': Vec2(140, 100), 'b': Vec2(340, 400), 'block': Vec2(300, 250)},
  wires: [
    _wire(
      'stair',
      'a',
      'bottom',
      'b',
      'top',
      pinned
          ? const [
            Vec2(140, 180),
            Vec2(240, 180),
            Vec2(240, 300),
            Vec2(340, 300),
          ]
          : const [],
    ),
  ],
);

void main() {
  group('manual route editing', () {
    Sheet fixture({
      List<Vec2> via = const [],
      List<Device> extra = const [],
      List<Wire> other = const [],
    }) => Sheet(
      id: 's',
      name: 'Wiring',
      number: '1',
      devices: [
        block('a', const Vec2(100, 200), PortSide.right),
        block('b', const Vec2(400, 200), PortSide.left),
        ...extra,
      ],
      wires: [
        _wire(
          'route',
          'a',
          'port',
          'b',
          'port',
          via,
        ).copyWith(crossSectionMm2: 2.5),
        ...other,
      ],
    );

    Sheet check(WireEdit edit) {
      final original = syntheticProject(
        id: 'p',
        name: 'Bends',
        pages: [edit.sheet],
      );
      final preview = edit.preview;
      expect(preview.problem, isNull);
      expect(preview.unverified, isFalse);
      expect(preview.removed, isEmpty);
      expect(preview.added, isEmpty);
      final next = replay(original, [UpdateWire(edit.sheet.id, edit.wire)]);
      final page = next.pages.single;
      final wire = page.wires.first;
      expect(
        (wire.id, wire.from, wire.to, wire.crossSectionMm2),
        (edit.original.id, edit.original.from, edit.original.to, 2.5),
      );
      final plan = SheetRouting(page);
      for (final w in page.wires) {
        expect(plan.route(w).points, preview.routes[w]!.points);
        expect(plan.route(w).problem, isNull);
      }
      _expectSound(plan.route(wire).points, wire, _byId(page.devices));
      expect(
        ProjectFindings(
          next,
        ).changesSince(ProjectFindings(original)).introduced,
        isEmpty,
      );
      final old = ConnectivityIndex.build(original),
          current = ConnectivityIndex.build(next);
      for (final node in old.portNodes.values) {
        expect(current.net(node), old.net(node));
      }
      return page;
    }

    test('dragging a short exit leaves distant calculated bends in place', () {
      final page = fixture().copyWith(
        devices: [
          block('a', const Vec2(100, 200), PortSide.top),
          block('b', const Vec2(400, 300), PortSide.bottom),
        ],
      );
      final wire = page.wires.single;
      final before = SheetRouting(page).route(wire).points;
      expect(before, contains(const Vec2(250, 180)));
      for (final first in [true, false]) {
        final drag =
            WireSegmentDrag.pick(
              page,
              wire,
              first ? const Vec2(100, 185) : const Vec2(400, 315),
            )!;
        final edited = check(drag.move(Vec2(first ? 30 : -30, 0))!);
        final after = SheetRouting(edited).route(edited.wires.single).points;
        expect(
          first ? after : after.reversed,
          containsAllInOrder((first ? before : before.reversed).skip(2)),
        );
      }
    });

    test('folding either side of a step cancels the opposite arm', () {
      final page = fixture(
        via: const [
          Vec2(200, 200),
          Vec2(200, 260),
          Vec2(300, 260),
          Vec2(300, 200),
        ],
      );
      for (final x in [200.0, 300.0]) {
        final drag =
            WireSegmentDrag.pick(page, page.wires.single, Vec2(x, 230))!;
        final next = check(drag.move(Vec2(500 - 2 * x, 0))!);
        expect(SheetRouting(next).route(next.wires.single).points, const [
          Vec2(110, 200),
          Vec2(390, 200),
        ]);
        expect(next.wires.single.waypoints, isEmpty);
      }
    });

    test('folding unequal arms leaves only their unshared length', () {
      final page = fixture(
        via: const [
          Vec2(200, 200),
          Vec2(200, 260),
          Vec2(300, 260),
          Vec2(300, 250),
          Vec2(300, 220),
          Vec2(360, 220),
          Vec2(360, 200),
        ],
      );
      final drag =
          WireSegmentDrag.pick(page, page.wires.single, const Vec2(200, 230))!;
      final next = check(drag.move(const Vec2(100, 0))!);
      expect(SheetRouting(next).route(next.wires.single).points, const [
        Vec2(110, 200),
        Vec2(300, 200),
        Vec2(300, 220),
        Vec2(360, 220),
        Vec2(360, 200),
        Vec2(390, 200),
      ]);
    });

    test('straightening preserves the chosen side and height of a detour', () {
      const via = [
        Vec2(150, 200),
        Vec2(150, 140),
        Vec2(350, 140),
        Vec2(350, 200),
      ];
      final page = fixture(
        via: [...via.take(2), const Vec2(250, 140), ...via.skip(2)],
        extra: [block('wall', const Vec2(250, 200), PortSide.bottom)],
      );
      final edited = check(WireEdit.straighten(page, page.wires.single)!);
      expect(edited.wires.single.waypoints, via);
      expect(
        WireEdit.straighten(edited, edited.wires.single)!.wire,
        same(edited.wires.single),
      );
      expect(
        SheetRouting(edited).route(edited.wires.single).points,
        SheetRouting(page).route(page.wires.single).points,
      );
    });

    test(
      'a transverse move between pins adds two exits and flattens back to one run',
      () {
        final sheet = fixture();
        final wire = sheet.wires.single;
        final drag = WireSegmentDrag.pick(sheet, wire, const Vec2(217, 200))!;
        expect(drag.vertical, isFalse);
        expect(drag.move(const Vec2(70, 0)), isNull);
        final next = check(drag.move(const Vec2(75, 60))!);
        final run = SheetRouting(next).route(next.wires.single).points;
        expect(run, const [
          Vec2(110, 200),
          Vec2(120, 200),
          Vec2(120, 260),
          Vec2(380, 260),
          Vec2(380, 200),
          Vec2(390, 200),
        ]);
        final back =
            WireSegmentDrag.pick(
              next,
              next.wires.single,
              const Vec2(210, 260),
            )!;
        final flat = check(back.move(const Vec2(0, -60))!);
        expect(flat.wires.single.toJson(), wire.toJson());
        expect(SheetRouting(flat).route(flat.wires.single).points, [
          run.first,
          run.last,
        ]);
        expect(WireEdit.straighten(flat, flat.wires.single), isNull);
      },
    );

    test(
      'the edited leg keeps the other anchors and the same terminal on a shared exit',
      () {
        final branch = _wire('branch', 'a', 'port', 'c', 'port', const [
          Vec2(120, 200),
          Vec2(120, 80),
        ]);
        final page = fixture(
          via: const [
            Vec2(190, 200),
            Vec2(190, 300),
            Vec2(300, 300),
            Vec2(300, 200),
          ],
          extra: [block('c', const Vec2(400, 80), PortSide.left)],
          other: [branch],
        );
        final wire = page.wires.first;
        final old = SheetRouting(page).route(branch).points;
        final drag = WireSegmentDrag.pick(page, wire, const Vec2(150, 200))!;
        final next = check(drag.move(const Vec2(-32, 30))!);
        expect(next.wires.first.waypoints, const [
          Vec2(120, 230),
          Vec2(190, 230),
          Vec2(190, 300),
          Vec2(300, 300),
          Vec2(300, 200),
        ]);
        expect(next.wires.last, same(branch));
        expect(SheetRouting(next).route(branch).points, old);
        final middle = WireSegmentDrag.pick(page, wire, const Vec2(190, 260))!;
        expect(middle.vertical, isTrue);
        final side = check(middle.move(const Vec2(40, 18))!);
        expect(side.wires.first.waypoints, const [
          Vec2(230, 200),
          Vec2(230, 300),
          Vec2(300, 300),
          Vec2(300, 200),
        ]);
        final straight = check(WireEdit.straighten(side, side.wires.first)!);
        expect(straight.wires.first.waypoints, isEmpty);
        expect(straight.wires.last, same(branch));
      },
    );

    test(
      'a drag beside a tee keeps its arms and every other wire separate',
      () {
        final original = junction.scene(crossing: false);
        final base = replay(
          original,
          JunctionPlacement(original, 'diagram', junction.tee).choices(),
        );
        final page = base.pages.single;
        final arm = page.wires.singleWhere(
          (w) => w.from == junction.left || w.to == junction.left,
        );
        final drag = WireSegmentDrag.pick(page, arm, const Vec2(200, 240))!;
        final change = drag.move(const Vec2(0, 40))!;
        expect(change.preview.problem, isNull);
        final result =
            replay(base, [UpdateWire(page.id, change.wire)]).pages.single;
        expect(result.corners.single.toJson(), page.corners.single.toJson());
        final before = AutoConnect.wires(page);
        final after = AutoConnect.wires(result);
        expect(
          after.map((w) => (w.id, w.from, w.to)),
          before.map((w) => (w.id, w.from, w.to)),
        );
        for (final (i, w) in after.indexed) {
          final saved = SheetRouting(result).route(w);
          expect(saved.problem, isNull);
          if (w.id != arm.id)
            expect(saved.points, SheetRouting(page).route(before[i]).points);
        }
      },
    );

    test('an earlier bend cannot block an anchor on a later route', () {
      final base = junction.scene(via: const [Vec2(300, 240)]);
      final source = base.pages.single;
      final page = source.copyWith(
        wires: [
          source.wires.first,
          source.wires.last.copyWith(waypoints: const [Vec2(300, 300)]),
        ],
      );
      for (final w in page.wires) {
        expect(SheetRouting(page).route(w).problem, isNull);
      }
      final edit =
          WireSegmentDrag.pick(
            page,
            page.wires.first,
            const Vec2(200, 240),
          )!.move(const Vec2(0, 60))!;
      expect(edit.preview.routes[edit.wire]!.problem, isNull);
      expect(edit.preview.problem?.code, 'no_route');
      final original = base.copyWith(pages: [page]);
      final engine = ProjectEngine(original);
      expect(
        () => engine.execute([UpdateWire(page.id, edit.wire)]),
        failsWith('no_route'),
      );
      expect(engine.project, same(original));
      expect(engine.canUndo, isFalse);
    });

    test(
      'an existing obstruction permits a move but cannot excuse a new bad bend',
      () {
        final page = fixture(
          via: const [Vec2(200, 280)],
          extra: [block('wall', const Vec2(200, 280), PortSide.top)],
        );
        final original = syntheticProject(id: 'p', name: 'Wire', pages: [page]);
        final engine = ProjectEngine(original);
        final wire = page.wires.single;
        expect(SheetRouting(page).route(wire).problem?.code, 'no_route');
        expect(
          () => engine.execute([
            UpdateWire(
              page.id,
              wire.copyWith(waypoints: const [Vec2(201, 280)]),
            ),
          ]),
          failsWith('no_route'),
        );
        expect(engine.project, same(original));
        engine.execute([
          MoveDevices(page.id, const {'a': Vec2(100, 220)}),
        ]);
        final moved = engine.project.pages.single;
        expect(
          SheetRouting(moved).route(moved.wires.single).problem?.code,
          'no_route',
        );
        final repaired = WireEdit.straighten(moved, moved.wires.single)!;
        expect(repaired.preview.problem, isNull);
        engine.execute([UpdateWire(page.id, repaired.wire)]);
        final result = engine.project.pages.single;
        expect(SheetRouting(result).route(result.wires.single).problem, isNull);
      },
    );

    test('new bends cannot exceed the route format limit', () {
      final via = List.generate(
        ProjectLimits.maxWaypoints,
        (i) => Vec2(121.0 + i, 200),
      );
      final page = fixture(via: via);
      final drag =
          WireSegmentDrag.pick(
            page,
            page.wires.single,
            const Vec2(200.5, 200),
          )!;
      final edit = drag.move(const Vec2(0, 50))!;
      expect(edit.preview.problem?.code, 'invalid_geometry');
      final base = syntheticProject(id: 'p', name: 'Bends', pages: [page]);
      final engine = ProjectEngine(base);
      expect(
        () => engine.execute([UpdateWire(page.id, edit.wire)]),
        failsWith('invalid_geometry'),
      );
      expect(engine.project, same(base));
    });

    test('only the part between the picked anchors can change', () {
      const via = [
        Vec2(190, 200),
        Vec2(190, 230),
        Vec2(190, 270),
        Vec2(190, 300),
        Vec2(300, 300),
        Vec2(300, 200),
      ];
      final page = fixture(via: via);
      final wire = page.wires.first;
      final middle = WireSegmentDrag.pick(page, wire, const Vec2(195, 250))!;
      final next = check(middle.move(const Vec2(40, 0))!);
      expect(next.wires.single.waypoints, [
        ...via.take(2),
        const Vec2(230, 230),
        const Vec2(230, 270),
        ...via.skip(2),
      ]);
      final top = WireSegmentDrag.pick(page, wire, const Vec2(195, 229.9))!;
      expect(top.move(const Vec2(40, 0))!.wire.waypoints, [
        const Vec2(230, 200),
        const Vec2(230, 230),
        ...via.skip(1),
      ]);
    });

    test(
      'collinear manual anchors bound the chosen span and survive a flattened step',
      () {
        const via = [Vec2(170, 200), Vec2(280, 200)];
        final page = fixture(via: via);
        final drag =
            WireSegmentDrag.pick(page, page.wires.first, const Vec2(200, 200))!;
        final step = check(drag.move(const Vec2(0, 40))!);
        expect(step.wires.single.waypoints, const [
          Vec2(170, 200),
          Vec2(170, 240),
          Vec2(280, 240),
          Vec2(280, 200),
        ]);
        final back =
            WireSegmentDrag.pick(
              step,
              step.wires.single,
              const Vec2(200, 240),
            )!;
        expect(
          check(back.move(const Vec2(0, -40))!).wires.single.waypoints,
          via,
        );
      },
    );

    test(
      'the picked bend follows the routed detour, with new obstructions checked before committing',
      () {
        final sheet = fixture(
          extra: [block('obstacle', const Vec2(240, 200), PortSide.top)],
        );
        final wire = sheet.wires.first;
        final route = SheetRouting(sheet).route(wire);
        expect(route.problem, isNull);
        final points = route.points;
        final i = Iterable<int>.generate(points.length - 1).firstWhere(
          (i) =>
              points[i].x < 240 && points[i + 1].x > 240 && points[i].y != 200,
        );
        final y = points[i].y;
        final drag = WireSegmentDrag.pick(sheet, wire, Vec2(240, y))!;
        final shift = y < 200 ? -50.0 : 50.0;
        final after = check(drag.move(Vec2(0, shift))!);
        expect(
          after.wires.single.waypoints.map((p) => p.y),
          contains(y + shift),
        );
      },
    );

    test('a local segment preview ignores distant pinned wires', () {
      final (sheet, wires) = anchoredSheet(distant: 80);
      SheetRouting(sheet).prepareMovePreview();
      for (final w in wires.skip(80)) {
        w.endpointReads = 0;
        w.reads = 0;
      }
      final drag =
          WireSegmentDrag.pick(sheet, wires.first, const Vec2(664, 160))!;
      final preview = drag.move(const Vec2(0, 40))!.preview;
      expect(preview.problem, isNull);
      expect(
        preview.changedRoutes.map((e) => e.key.id),
        contains(wires.first.id),
      );
      for (final w in wires.skip(80)) {
        expect((w.endpointReads, w.reads), (0, 0));
      }
    });
  });

  test('turning a neighbouring body onto an anchor fails atomically', () {
    final s =
        junction
            .scene(crossing: false, via: const [Vec2(170, 240)])
            .pages
            .single;
    final device = block('wide', const Vec2(170, 200), PortSide.right);
    final wide = device.copyWith(
      symbol: (device.symbol as PortBlockSpec).copyWith(width: 100),
    );
    final page = s.copyWith(devices: [...s.devices, wide]);
    final source = syntheticProject(
      id: 'turn',
      name: 'Rotation',
      pages: [page],
    );
    final engine = ProjectEngine(source);
    expect(SheetRouting(page).route(page.wires.single).problem, isNull);
    final preview = MovePreview(page, {
      'wide': wide.position,
    }, quarterTurns: -1);
    expect(preview.problem?.code, 'no_route');
    expect(
      () => engine.execute([
        UpdateDevices(page.id, [wide.copyWith(rotation: 270)]),
      ]),
      failsWith('no_route'),
    );
    expect(engine.project, same(source));
    expect(engine.canUndo, isFalse);
  });

  test('four separate turns keep every manual anchor on the sheet', () {
    const via = [
      Vec2(170, 240),
      Vec2(170, 285),
      Vec2(430, 285),
      Vec2(430, 240),
    ];
    final source = junction.scene(crossing: false, via: via);
    for (final step in [90, -90]) {
      final engine = ProjectEngine(source);
      for (var i = 1; i <= 4; i++) {
        final page = engine.project.pages.single;
        final device = page.deviceById('west')!;
        final preview = MovePreview(page, {
          'west': device.position,
        }, quarterTurns: step ~/ 90);
        engine.execute([
          UpdateDevices(page.id, [
            device.copyWith(rotation: (step * i % 360).toDouble()),
          ]),
        ]);
        final sheet = engine.project.pages.single;
        final wire = sheet.wires.single;
        expect(wire.waypoints, via);
        final route = SheetRouting(sheet).route(wire);
        expect(route.problem, isNull);
        expect(route.points, preview.routes.values.single.points);
      }
      expect(engine.undoHistory, hasLength(4));
      expect(engine.project.sameContent(source), isTrue);
    }
  });

  test('a change of lead cannot push an anchor into another body', () {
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
    final source = syntheticProject(id: 'p', name: 'Rotation', pages: [page]);
    final engine = ProjectEngine(source);
    expect(SheetRouting(page).route(page.wires.single).problem, isNull);
    final device = page
        .deviceById('west')!
        .copyWith(position: const Vec2(100, 220));
    for (final command in [
      UpdateDevices(page.id, [device]),
      UpdateSheet(moveSchematicSelection(page, {'west': device.position})),
      UpdateWire(
        page.id,
        page.wires.single.copyWith(
          waypoints: const [Vec2(170, 220), Vec2(430, 220)],
        ),
      ),
    ]) {
      expect(() => engine.execute([command]), failsWith('no_route'));
      expect(engine.project, same(source));
      expect(engine.canUndo, isFalse);
    }
  });

  test('turns keep the origin, the two poles and a neighbouring route', () {
    final original = syntheticProject(
      id: 'turns',
      name: 'Turns',
      pages: [
        Sheet(
          id: 'page',
          number: '1',
          name: 'Wiring',
          devices: [
            _device('q', DeviceKind.breaker, 220, 260),
            block('a', const Vec2(220, 80), PortSide.bottom),
            block('b', const Vec2(220, 460), PortSide.top),
            block('c', const Vec2(580, 80), PortSide.bottom),
            block('d', const Vec2(580, 460), PortSide.top),
          ],
          wires: [
            _wire('supply', 'a', 'port', 'q', 'in'),
            _wire('load', 'q', 'out', 'b', 'port'),
            _wire('remote', 'c', 'port', 'd', 'port'),
          ],
        ),
      ],
    );
    final source = original.pages.single;
    final start = SheetRouting(source);
    for (final sequence in [
      [1, -1],
      [1, 1, 1, 1],
    ]) {
      final engine = ProjectEngine(original);
      for (final step in sequence) {
        final sheet = engine.project.pages.single;
        const selected = {'q': Vec2(220, 260)};
        final preview = MovePreview(sheet, selected, quarterTurns: step);
        expect(preview.problem, isNull);
        expect(preview.unverified, isFalse);
        final candidate = moveSchematicSelection(
          sheet,
          selected,
          quarterTurns: step,
        );
        engine.execute([UpdateSheet(candidate)]);
        final result = engine.project.pages.single;
        final device = result.deviceById('q')!;
        expect(device.position, selected['q']);
        expect(
          device.rotation,
          (sheet.deviceById('q')!.rotation + 90 * step) % 360,
        );
        expect(
          result.wires.map((w) => w.toJson()),
          source.wires.map((w) => w.toJson()),
        );
        final routing = SheetRouting(result);
        for (final wire in result.wires) {
          final route = routing.route(wire);
          expect(route.problem, isNull);
          expect(route.points, preview.routes[wire]!.points);
          expect(route.points.first, routing.ports[wire.from]!.point);
          expect(route.points.last, routing.ports[wire.to]!.point);
          if (wire.id == 'remote' || device.rotation == 0) {
            expect(route.points, hasLength(2));
            expect(route.points, start.route(wire).points);
          }
        }
        final delta = ProjectFindings(
          engine.project,
        ).changesSince(ProjectFindings(original));
        expect(delta.comparable, isTrue);
        expect(delta.introduced, isEmpty);
        final queries = ProjectQueries(engine.project);
        for (final id in ['a', 'b', 'c']) {
          final net = queries.terminals('component_$id').items.single.netId!;
          expect(queries.netTerminals(net).items, hasLength(2));
          expect(queries.netWires(net).items, hasLength(1));
        }
      }
      expect(engine.project.pages.single.toJson(), source.toJson());
    }
  });

  test(
    'parallel jogs stay isolated, and a second drag extends the same jog',
    () {
      final base = terminalProject(
        {
          for (var i = 0; i < 3; i++) ...{
            'top$i': Vec2(120.0 + i * 80, 110),
            'bottom$i': Vec2(120.0 + i * 80, 430),
          },
        },
        wires: [
          for (var i = 0; i < 3; i++)
            _wire('wire$i', 'top$i', 'bottom', 'bottom$i', 'top'),
        ],
      );
      Map<String, Vec2> at(int shift) => {
        for (var i = 0; i < 3; i++)
          'bottom$i': Vec2(120.0 + i * 80 + shift, 430),
      };
      final first = checkedMove(base, at(20));
      final next = checkedMove(first, at(40)).pages.single;
      final direct = checkedMove(base, at(40)).pages.single;
      for (final wire in next.wires) {
        final route = SheetRouting(next).route(wire);
        expect(route.points, hasLength(4));
        expect(
          route.points,
          SheetRouting(
            direct,
          ).route(direct.wires.singleWhere((w) => w.id == wire.id)).points,
        );
      }
      for (final shift in [80, 160, 240]) {
        final crossed = checkedMove(base, at(shift));
        final queries = ProjectQueries(crossed);
        final nets = {
          for (var i = 0; i < 3; i++)
            queries.terminals('component_top$i').items.single.netId!,
        };
        expect(nets, hasLength(3));
        for (final net in nets) {
          expect(queries.netWires(net).items, hasLength(1));
        }
      }
    },
  );

  test(
    'sliding the branch past a foreign endpoint keeps the two nets apart',
    () {
      final original = junction.scene(crossing: false).pages.single;
      final base = syntheticProject(
        id: 'slide',
        name: 'Slide',
        pages: [
          original.copyWith(
            devices: [
              ...original.devices,
              block('a', const Vec2(60, 170), PortSide.right),
              block('b', const Vec2(180, 170), PortSide.left),
            ],
            wires: [
              ...original.wires,
              _wire('foreign', 'a', 'port', 'b', 'port'),
            ],
          ),
        ],
      );
      final withTee = replay(
        base,
        JunctionPlacement(base, 'diagram', junction.tee).choices(),
      );
      const position = {'north': Vec2(170, 100)};
      final unchanged = ProjectEngine(withTee);
      expect(
        () => unchanged.execute([MoveDevices('diagram', position)]),
        failsWith('net_split'),
      );
      expect(unchanged.project, same(withTee));
      expect(unchanged.canUndo, isFalse);
      final drawn = withTee.pages.single;
      final drop = AutoConnect.wires(
        drawn,
      ).singleWhere((wire) => wire.isAutomatic);
      final manual = withTee.copyWith(
        pages: [
          drawn.copyWith(wires: [...drawn.wires, drop.copyWith(id: 'drop')]),
        ],
      );
      final moved = checkedMove(manual, position);
      final sheet = moved.pages.single;
      expect(sheet.corners.single.position, const Vec2(170, 240));
      final queries = ProjectQueries(moved);
      String net(String id) =>
          queries.terminals('component_$id').items.single.netId!;
      expect(net('a'), net('b'));
      expect(net('a'), isNot(net('west')));
      expect(net('north'), net('west'));
    },
  );

  test('aligning the terminals straightens only the unpinned staircase', () {
    for (final pinned in [false, true]) {
      final before = _staircase(pinned: pinned);
      final original = before.pages.single;
      final start = SheetRouting(original).route(original.wires.single);
      expect(start.conflict, isNull);
      expect(start.points.length, greaterThan(2));
      final after = checkedMove(before, const {'b': Vec2(140, 400)});
      final page = after.pages.single;
      final wire = page.wires.single;
      final anchors = [
        if (pinned) ...const [
          Vec2(140, 180),
          Vec2(240, 180),
          Vec2(240, 300),
          Vec2(140, 300),
        ],
      ];
      expect(wire.waypoints, anchors);
      final route = SheetRouting(page).route(wire);
      expect(route.conflict, isNull);
      expect(route.points, [
        const Vec2(140, 110),
        ...anchors,
        const Vec2(140, 390),
      ]);
      _expectSound(route.points, wire, _byId(page.devices));
    }
  });

  for (final owner in ['block', 'b']) {
    test(
      'a newly covered anchor rejects the gesture, an old one stays wired, $owner',
      () {
        const anchor = Vec2(240, 180);
        final before = _staircase(pinned: true);
        final original = before.pages.single;
        final positions = {owner: anchor};
        final local = MovePreview(original, positions);
        final candidate = moveSchematicSelection(original, positions);
        final proposal = SchematicPreview(before, original.id, [
          UpdateSheet(candidate),
        ]);
        expect(local.unverified, isFalse);
        expect(local.problem?.code, 'no_route');
        expect(proposal.state, PreviewState.rejected);
        expect(proposal.problem?.code, local.problem?.code);
        expect(proposal.problem?.parameters, local.problem?.parameters);
        final live = local.routes.values.single;
        final planned = proposal.routes.values.single;
        expect(live.points, planned.points);
        expect(live.conflict, planned.conflict);
        expect(live.missedWaypoint, planned.missedWaypoint);
        final rejected = ProjectEngine(before);
        expect(() => proposal.commit(rejected), failsWith('no_route'));
        expect(rejected.project, same(before));
        expect(rejected.canUndo, isFalse);

        final stored = EcadProject.fromJson(
          before.copyWith(pages: [candidate]).toJson(),
        );
        final after = checkedMove(stored, const {'a': Vec2(140, 90)});
        final page = after.pages.single;
        final wire = page.wires.single;
        expect(wire.waypoints, contains(anchor));
        final route = SheetRouting(page).route(wire);
        expect(route.conflict, isNotNull);
        expect(route.missedWaypoint, owner == 'b' ? anchor : null);
        final delta = ProjectFindings(
          after,
        ).changesSince(ProjectFindings(before));
        expect(delta.comparable, isTrue);
        expect(
          delta.introduced.map(
            (f) => (f.key.code, f.sheetId, f.wireId, f.severity),
          ),
          unorderedEquals([
            ('no_route', page.id, wire.id, DiagnosticSeverity.warning),
            if (owner == 'b')
              (
                'wire_waypoints_bypassed',
                page.id,
                wire.id,
                DiagnosticSeverity.warning,
              ),
          ]),
        );
        final q = ProjectQueries(after);
        final net = q.terminals('component_a').items.single.netId!;
        expect(
          q.netTerminals(net).items.map((t) => t.componentId),
          unorderedEquals(['component_a', 'component_b']),
        );
        expect(q.netWires(net).items.map((w) => (w.wireId, w.from, w.to)), [
          (wire.id, wire.from, wire.to),
        ]);

        final unwired = after.copyWith(pages: [page.copyWith(wires: [])]);
        final engine = ProjectEngine(unwired);
        final connect = Connect(
          page.id,
          from: wire.from,
          to: wire.to,
          via: wire.waypoints,
        );
        expect(() => engine.execute([connect]), failsWith('no_route'));
        expect(engine.project, same(unwired));
        expect(engine.canUndo, isFalse);
        expect(engine.canRedo, isFalse);
      },
    );
  }

  group('shared orthogonal router', () {
    test('keeps straight runs and the grid-aligned middle jog', () {
      final devices = _byId([
        _device('q', DeviceKind.breaker, 200, 100),
        _device('h', DeviceKind.lamp, 200, 260),
        _device('k', DeviceKind.contactor, 330, 300),
      ]);
      expect(
        WireRouter.path(_wire('a', 'q', 'out', 'h', 'in'), devices),
        const [Vec2(200, 110), Vec2(200, 250)],
      );
      expect(
        WireRouter.path(_wire('b', 'q', 'out', 'k', 'in'), devices),
        const [Vec2(200, 110), Vec2(200, 200), Vec2(330, 200), Vec2(330, 290)],
      );
    });

    test('explicit aligned waypoints are drawn exactly as stored', () {
      final devices = _byId([
        _device('m', DeviceKind.motor, 120, 270, rotation: 90),
        _device('x', DeviceKind.terminal, 300, 160),
      ]);
      const waypoints = [Vec2(220, 300), Vec2(220, 120), Vec2(300, 120)];
      expect(
        WireRouter.path(_wire('w', 'm', 'pe', 'x', 'top', waypoints), devices),
        const [Vec2(140, 300), ...waypoints, Vec2(300, 150)],
      );
    });

    test('every rotation and placement leaves both symbols cleanly', () {
      final pairs = [
        (DeviceKind.breaker, 'out', DeviceKind.lamp, 'in'),
        (DeviceKind.motor, 'pe', DeviceKind.terminal, 'top'),
        (DeviceKind.coil, 'a2', DeviceKind.contactNo, 'out'),
      ];
      for (final (fromKind, fromPort, toKind, toPort) in pairs) {
        for (final fromRotation in [0.0, 90.0, 180.0, 270.0]) {
          for (final toRotation in [0.0, 90.0, 180.0, 270.0]) {
            for (final dx in [-200.0, -40.0, 0.0, 40.0, 200.0]) {
              for (final dy in [-200.0, 0.0, 200.0]) {
                if (dx.abs() < 100 && dy.abs() < 100) continue;
                final devices = _byId([
                  _device('a', fromKind, 500, 400, rotation: fromRotation),
                  _device(
                    'b',
                    toKind,
                    500 + dx,
                    400 + dy,
                    rotation: toRotation,
                  ),
                ]);
                final wire = _wire('w', 'a', fromPort, 'b', toPort);
                _expectSound(WireRouter.path(wire, devices), wire, devices);
              }
            }
          }
        }
      }
    });

    test('symbols closer than the clearance still get a route between', () {
      final devices = _byId([
        _device('x', DeviceKind.terminal, 200, 100),
        _device('e', DeviceKind.earth, 200, 119, rotation: 90),
      ]);
      final wire = _wire('w', 'x', 'bottom', 'e', 'in');
      final route = WireRouter.path(wire, devices);
      _expectSound(route, wire, devices);
      expect(route[1].y, inExclusiveRange(110, 119));
    });

    test('a stale waypoint behind a terminal cannot route through it', () {
      final devices = _byId([
        _device('m', DeviceKind.motor, 400, 270, rotation: 90),
        _device('x', DeviceKind.terminal, 300, 160),
      ]);
      // The first waypoint lies on the far side of the motor.
      final wire = _wire('w', 'm', 'pe', 'x', 'top', const [
        Vec2(250, 300),
        Vec2(250, 120),
        Vec2(300, 120),
      ]);
      final route = WireRouter.path(wire, devices);
      _expectSound(route, wire, devices);
      expect(route[1], const Vec2(430, 300));
    });

    test('a waypoint inside a connected symbol is ignored', () {
      final devices = _byId([
        _device('m', DeviceKind.motor, 300, 400),
        _device('x', DeviceKind.terminal, 520, 300),
      ]);
      final wire = _wire('w', 'm', 'pe', 'x', 'top', const [
        Vec2(300, 400),
        Vec2(520, 260),
      ]);
      final route = WireRouter.path(wire, devices);
      _expectSound(route, wire, devices);
      expect(route, contains(const Vec2(520, 260)));
    });

    test('joined legs still meet both terminals from outside', () {
      // Each leg alone is valid, but doubling back over the last bend would
      // merge into a final run reaching the left-facing terminal from below.
      final devices = _byId([
        _device('x', DeviceKind.terminal, 320, 560, rotation: 270),
        _device('s', DeviceKind.contactNo, 380, 270, rotation: 90),
      ]);
      final wire = _wire('w', 'x', 'bottom', 's', 'out', const [
        Vec2(350, 560),
        Vec2(290, 270),
      ]);
      _expectSound(WireRouter.path(wire, devices), wire, devices);
    });

    test('a free end, such as the pointer, has no direction or body', () {
      final breaker = syntheticDevice(
        id: 'q',
        kind: DeviceKind.breaker,
        position: const Vec2(100, 100),
      );
      final start = WireRouter.terminal(breaker, 'out')!;
      final route = WireRouter.route(start, const WireTerminal(Vec2(100, 40)));
      expect(route.first, start.point);
      expect(route.last, const Vec2(100, 40));
      expect(_step(route[0], route[1]), start.direction);
      for (var i = 1; i < route.length; i++) {
        expect(start.body!.crosses(route[i - 1], route[i]), isFalse);
      }
      expect(WireRouter.terminal(breaker, 'missing'), isNull);
    });
  });

  group('manual bends follow moved terminals', () {
    final motor = _device('m', DeviceKind.motor, 200, 270, rotation: 90);
    final terminal = _device('x', DeviceKind.terminal, 420, 200);
    final wire = _wire('w', 'm', 'pe', 'x', 'top', const [
      Vec2(330, 300),
      Vec2(330, 160),
      Vec2(420, 160),
    ]);
    final before = _byId([motor, terminal]);

    test('moving past the first bend moves that track outward', () {
      final after = _byId([
        motor.copyWith(position: const Vec2(500, 270)),
        terminal,
      ]);
      expect(WireRouter.path(wire, after)[1].x, greaterThan(520));
      final followed = WireRouter.follow(wire, before, after);
      expect(followed.waypoints, const [
        Vec2(530, 300),
        Vec2(530, 160),
        Vec2(420, 160),
      ]);
      final route = WireRouter.path(followed, after);
      _expectSound(route, followed, after);
      expect(route, const [
        Vec2(520, 300),
        Vec2(530, 300),
        Vec2(530, 160),
        Vec2(420, 160),
        Vec2(420, 190),
      ]);
    });

    test('a sideways move slides only the adjacent run', () {
      final after = _byId([
        motor.copyWith(position: const Vec2(180, 230)),
        terminal,
      ]);
      final followed = WireRouter.follow(wire, before, after);
      expect(followed.waypoints, const [
        Vec2(330, 260),
        Vec2(330, 160),
        Vec2(420, 160),
      ]);
      _expectSound(WireRouter.path(followed, after), followed, after);
    });

    test('rotation keeps a straight outward departure', () {
      for (final rotation in [90.0, 180.0, 270.0]) {
        final after = _byId([motor.copyWith(rotation: rotation), terminal]);
        final followed = WireRouter.follow(wire, before, after);
        _expectSound(WireRouter.path(followed, after), followed, after);
        expect(followed.waypoints.last, const Vec2(420, 160));
      }
    });

    test('terminals that move together translate the whole route', () {
      const shift = Vec2(-60, 40);
      final after = _byId([
        motor.copyWith(position: motor.position + shift),
        terminal.copyWith(position: terminal.position + shift),
      ]);
      expect(WireRouter.follow(wire, before, after).waypoints, [
        for (final point in wire.waypoints) point + shift,
      ]);
    });

    test('unchanged terminals and automatic routes are kept as is', () {
      final renamed = _byId([motor.copyWith(), terminal]);
      expect(identical(WireRouter.follow(wire, before, renamed), wire), isTrue);
      final automatic = _wire('a', 'm', 'u1', 'x', 'bottom');
      final moved = _byId([
        motor.copyWith(position: const Vec2(0, 0)),
        terminal,
      ]);
      expect(
        identical(WireRouter.follow(automatic, before, moved), automatic),
        isTrue,
      );
    });

    test('bends survive even when geometry needs a safe fallback', () {
      // Rotating the contact would slide the shared corner into the coil;
      // moving the terminal past both bends would reach the contact sideways.
      final cases = <(List<Device>, Wire, EcadCommand)>[
        (
          [
            _device('a', DeviceKind.coil, 230, 470),
            _device('b', DeviceKind.contactNo, 350, 500, rotation: 270),
          ],
          _wire('w', 'a', 'a2', 'b', 'in', const [Vec2(230, 500)]),
          UpdateDevice('s', _device('b', DeviceKind.contactNo, 350, 500)),
        ),
        (
          [
            _device('a', DeviceKind.terminal, 210, 590, rotation: 270),
            _device('b', DeviceKind.contactNo, 380, 270, rotation: 90),
          ],
          _wire('w', 'a', 'bottom', 'b', 'out', const [
            Vec2(290, 590),
            Vec2(290, 270),
          ]),
          MoveDevices('s', {'a': const Vec2(320, 560)}),
        ),
      ];
      for (final (devices, wire, edit) in cases) {
        _expectSound(
          WireRouter.path(wire, _byId(devices)),
          wire,
          _byId(devices),
        );
        final engine = ProjectEngine(
          syntheticProject(
            id: 'p',
            name: 'P',
            pages: [
              Sheet(
                id: 's',
                name: 'S',
                number: '1',
                devices: devices,
                wires: [wire],
              ),
            ],
          ),
        );
        engine.execute([edit]);
        final sheet = engine.project.pages.single;
        final moved = sheet.wires.single;
        final after = _byId(sheet.devices);
        _expectSound(WireRouter.path(moved, after), moved, after);
        expect(moved.waypoints, hasLength(wire.waypoints.length));
        engine.undo();
        expect(
          engine.project.pages.single.wires.single.toJson(),
          wire.toJson(),
        );
      }
    });

    test('random edits preserve anchors and match the commit', () {
      final random = math.Random(14102026);
      double grid(int steps) => (random.nextInt(steps) * 10 + 100).toDouble();
      final physical =
          DeviceKind.values.where((k) => !definitionFor(k).isLogical).toList();
      Device place(String id) => _device(
        id,
        physical[random.nextInt(physical.length)],
        grid(60),
        grid(50),
        rotation: random.nextInt(4) * 90.0,
      );
      String port(Device device) {
        final ports = geometryFor(device).ports;
        return ports[random.nextInt(ports.length)].id;
      }

      RouteBox body(Device device) =>
          WireRouter.terminal(
            device,
            geometryFor(device).ports.first.id,
          )!.body!;
      // Clearly separated symbols; overlapping ones are best effort only.
      bool apart(Device a, Device b) {
        const gap = 40;
        final p = body(a);
        final q = body(b);
        return p.right + gap <= q.left ||
            q.right + gap <= p.left ||
            p.bottom + gap <= q.top ||
            q.bottom + gap <= p.top;
      }

      var trials = 0;
      while (trials < 1000) {
        final a = place('a');
        final b = place('b');
        if (!apart(a, b)) continue;
        final before = _byId([a, b]);
        final automatic = _wire('w', 'a', port(a), 'b', port(b));
        final route = WireRouter.path(automatic, before);
        _expectSound(route, automatic, before);
        if (route.length < 3) continue;
        final wire = automatic.copyWith(
          waypoints: route.sublist(1, route.length - 1),
        );
        final edit = random.nextInt(5);
        final target = Vec2(grid(60), grid(50));
        final shift = target - a.position;
        final movedA = switch (edit) {
          0 => a.copyWith(position: target),
          2 => a.copyWith(rotation: (a.rotation + 90) % 360),
          4 => a.copyWith(position: a.position + shift),
          _ => a,
        };
        final movedB = switch (edit) {
          1 => b.copyWith(position: target),
          3 => b.copyWith(rotation: (b.rotation + 90) % 360),
          4 => b.copyWith(position: b.position + shift),
          _ => b,
        };
        if (!apart(movedA, movedB)) continue;
        final after = _byId([movedA, movedB]);
        final followed = WireRouter.follow(wire, before, after);
        final followedRoute = WireRouter.path(followed, after);
        _expectSound(followedRoute, followed, after);
        expect(followed.waypoints, hasLength(wire.waypoints.length));
        final engine = ProjectEngine(
          syntheticProject(
            id: 'p',
            name: 'P',
            pages: [
              Sheet(
                id: 's',
                name: 'S',
                number: '1',
                devices: [a, b],
                wires: [wire],
              ),
            ],
          ),
        );
        final original = engine.project.pages.single;
        if (AutoConnect.automaticWires(original).isNotEmpty ||
            AutoConnect.automaticWires(
              original.copyWith(devices: [movedA, movedB]),
            ).isNotEmpty) {
          continue;
        }
        trials++;
        final commands = [
          if (edit == 2 || edit == 3)
            UpdateDevice('s', edit == 2 ? movedA : movedB)
          else
            MoveDevices('s', {'a': movedA.position, 'b': movedB.position}),
        ];
        final candidate = original.copyWith(
          devices: [movedA, movedB],
          wires: [followed],
        );
        final changed =
            edit == 2 ||
            edit == 3 ||
            wire.waypoints.indexed.any((e) => followed.waypoints[e.$1] != e.$2);
        if (changed &&
            SheetRouting(candidate).route(followed).problem != null &&
            SheetRouting(original).route(wire).problem == null) {
          expect(() => engine.execute(commands), failsWith('no_route'));
          expect(engine.project.pages.single, same(original));
          expect(engine.canUndo, isFalse);
          continue;
        }
        engine.execute(commands);
        expect(
          engine.project.pages.single.wires.single.waypoints,
          followed.waypoints,
        );
      }
    });
  });

  group('engine keeps attached geometry', () {
    // An invented branch: one source terminal feeds a coil directly and a
    // lamp through a manual T-route whose branch point lies on the coil wire.
    EcadProject branch() => syntheticProject(
      id: 'routing',
      name: 'Routing',
      pages: [
        Sheet(
          id: 's',
          name: 'Branch',
          number: '1',
          devices: [
            _device('s1', DeviceKind.contactNo, 200, 100),
            _device('k1', DeviceKind.coil, 200, 300),
            _device('h1', DeviceKind.lamp, 420, 300),
          ],
          wires: [
            _wire('direct', 's1', 'out', 'k1', 'a1'),
            _wire('tee', 's1', 'out', 'h1', 'in', const [
              Vec2(200, 200),
              Vec2(420, 200),
            ]),
          ],
        ),
      ],
    );

    test('moves and rotations commit adjusted bends as one undo step', () {
      final engine = ProjectEngine(branch());
      final original = engine.project.toJson();
      engine.execute([
        MoveDevices('s', {'h1': const Vec2(520, 120)}),
      ]);
      final sheet = engine.project.pages.single;
      final tee = sheet.wires.last;
      // The lamp now sits above the old bend: that bend moves above the lamp,
      // while the branch point on the coil wire stays where it was.
      expect(tee.waypoints, const [Vec2(200, 200), Vec2(520, 100)]);
      _expectSound(
        WireRouter.path(tee, _byId(sheet.devices)),
        tee,
        _byId(sheet.devices),
      );
      expect(
        WireRouter.path(tee, _byId(sheet.devices)),
        contains(const Vec2(200, 200)),
      );
      expect(
        sheet.wires.first.toJson(),
        branch().pages.single.wires.first.toJson(),
      );
      final moved = engine.project.toJson();
      expect(engine.undo(), isTrue);
      expect(engine.project.toJson(), {
        ...original,
        'revision': engine.project.revision,
      });
      expect(engine.redo(), isTrue);
      expect(engine.project.toJson(), {
        ...moved,
        'revision': engine.project.revision,
      });

      final source = engine.project.pages.single.deviceById('s1')!;
      engine.execute([UpdateDevice('s', source.copyWith(rotation: 180))]);
      final rotated = engine.project.pages.single;
      final devices = _byId(rotated.devices);
      for (final wire in rotated.wires) {
        _expectSound(WireRouter.path(wire, devices), wire, devices);
      }
    });

    test('shared terminal branches stay attached after moving any side', () {
      for (final move in [
        {'s1': const Vec2(320, 60)},
        {'k1': const Vec2(80, 360)},
        {'h1': const Vec2(260, 420)},
        {'s1': const Vec2(260, 140), 'h1': const Vec2(480, 340)},
      ]) {
        final engine = ProjectEngine(branch());
        engine.execute([MoveDevices('s', move)]);
        final sheet = engine.project.pages.single;
        final devices = _byId(sheet.devices);
        final port = worldPortPosition(devices['s1']!, 'out');
        for (final wire in sheet.wires) {
          final route = WireRouter.path(wire, devices);
          expect(route.first, port);
          _expectSound(route, wire, devices);
        }
      }
    });
  });
}
