// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/src/corner_wiring.dart' show applyCornerChanges;
import 'package:test/test.dart';

import 'junction_scene.dart' as junction;
import 'replay_test.dart' show replay;
import 'autoconnect_test.dart' show a, b, block, sheet, project;
import 'corner_insertion_test.dart' show fixture;
import 'drag_fixture.dart';
import 'obstacle_routing_test.dart'
    show row, barrier, horizontal, vertical, c, d, passes;
import 'support.dart' show movingCornerCrossing;

void rejected(EcadProject base, Map<String, Vec2> positions, String code) {
  final engine = ProjectEngine(base);
  final edit = UpdateSheet(
    moveSchematicSelection(base.pages.single, positions),
  );
  expect(
    () => engine.execute([edit]),
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code)),
  );
  expect(engine.project, same(base));
  expect(engine.canUndo, isFalse);
  expect(engine.project.revision, base.revision);
}

bool _joined(EcadProject project) {
  final nets = ConnectivityIndex.build(project);
  return nets.connected(nets.portNodes[a]!, nets.portNodes[b]!);
}

(Sheet, List<CountedWire>) _anchoredSheet({int extraCorners = 0}) {
  final (original, wires) = anchoredSheet(extraCorners: extraCorners);
  expect(original.devices, hasLength(100));
  final routing = SheetRouting(original);
  for (final wire in wires) {
    expect(routing.route(wire).conflict, isNull);
    wire.reads = 0;
  }
  return (original, wires);
}

void _checkFullPlan(
  Sheet original,
  Map<String, Vec2> positions,
  MovePreview local, {
  Sheet? released,
}) {
  final preview = RoutingPreview();
  final moved = positions.keys.toSet();
  final candidate = applyCornerChanges(
    original,
    moveSchematicSelection(original, positions),
    (id) => '@preview:$id',
    [],
    preview: (routing: preview, moved: moved),
  );
  final full = preview.forMove(SheetRouting(original), candidate, moved);
  final wires = AutoConnect.wires(candidate);
  final finalSheet = released ?? candidate;
  final saved = SheetRouting(finalSheet);
  final after = AutoConnect.wires(finalSheet);
  expect(
    local.routes.keys.map((w) => w.toJson()),
    wires.map((w) => w.toJson()),
  );
  expect(after.map((w) => w.id), wires.map((w) => w.id));
  for (final (i, entry) in local.routes.entries.indexed) {
    final planned = full.route(wires[i]);
    final actual = saved.route(after[i]);
    if (planned.unverified) expect(released, isNotNull);
    final expected = planned.unverified ? actual : planned;
    expect(entry.value.points, expected.points);
    expect(entry.value.conflict, expected.conflict);
    expect(entry.value.missedWaypoint, expected.missedWaypoint);
    expect(entry.value.unverified, expected.unverified);
    expect(entry.value.points, actual.points);
  }
  if (!preview.unverified) expect(local.unverified, preview.unverified);
  expect(local.reused, full.reused);
}

void main() {
  test('a turned tee or cross keeps each wired arm and its routed preview', () {
    for (final node in [junction.tee, junction.cross]) {
      final original = junction.scene(
        crossing: node.kind == JunctionKind.cross,
      );
      final inserted = replay(
        original,
        JunctionPlacement(original, 'diagram', node).choices(),
      );
      final before = inserted.pages.single;
      final sheet = before.copyWith(
        wires: [
          ...before.wires,
          for (final w in AutoConnect.automaticWires(before))
            w.copyWith(id: 'fixed-branch'),
        ],
      );
      final source = inserted.copyWith(pages: [sheet]);
      const positions = {'junction': Vec2(350, 260)};
      for (final turns in [-1, 1]) {
        final preview = MovePreview(sheet, positions, quarterTurns: turns);
        expect(preview.problem, isNull);
        expect(preview.unverified, isFalse);
        final candidate = moveSchematicSelection(
          sheet,
          positions,
          quarterTurns: turns,
        );
        final saved = replay(source, [UpdateSheet(candidate)]).pages.single;
        expect(saved.corners.single.position, positions['junction']);
        expect(
          saved.corners.single.orientation,
          isNot(sheet.corners.single.orientation),
        );
        expect(preview.removed, isEmpty);
        expect(preview.added, isEmpty);
        for (final wire in saved.wires) {
          final old = sheet.wires.singleWhere((w) => w.id == wire.id);
          expect(old.joins(wire.from, wire.to), isTrue);
          final route = SheetRouting(saved).route(wire);
          expect(route.problem, isNull);
          expect(
            route.points,
            preview.routes.entries
                .singleWhere((e) => e.key.id == wire.id)
                .value
                .points,
          );
        }
      }
    }
  });

  group('sliding a tee', () {
    EcadProject fixture({required bool manual, List<Vec2> via = const []}) {
      final original = junction.scene(
        crossing: false,
        manualRail: manual,
        via: via,
      );
      final insert =
          JunctionPlacement(original, 'diagram', junction.tee).choices().single;
      return replay(original, [insert]);
    }

    Sheet drag(EcadProject project, String id, Vec2 point) {
      final original = project.pages.single;
      final positions = {id: point};
      final preview = MovePreview(original, positions, offerInsertion: true);
      expect(preview.problem, isNull);
      expect(preview.unverified, isFalse);
      final edit = UpdateSheet(moveSchematicSelection(original, positions));
      final result = replay(project, [edit]);
      final sheet = result.pages.single;
      final actual = AutoConnect.wires(sheet);
      expect(
        actual.map((w) => w.toJson()),
        preview.routes.keys.map((w) => w.toJson()),
      );
      for (final wire in actual) {
        final route = SheetRouting(sheet).route(wire);
        expect(route.problem, isNull);
        expect(
          route.points,
          preview.routes.entries
              .singleWhere((e) => e.key.id == wire.id)
              .value
              .points,
        );
      }
      final nets = ConnectivityIndex.build(result);
      for (final pin in [junction.right, junction.top]) {
        expect(
          nets.connected(nets.portNodes[junction.left]!, nets.portNodes[pin]!),
          isTrue,
        );
      }
      if (id == 'north') {
        expect(
          replay(project, [
            MoveDevices('diagram', positions),
          ]).pages.single.toJson(),
          sheet.toJson(),
        );
      }
      return sheet;
    }

    for (final manual in [true, false]) {
      test('both ends carry the tee across the sheet (manual $manual)', () {
        final project = fixture(manual: manual);
        final page = project.pages.single;
        const positions = {'west': Vec2(100, 300), 'east': Vec2(500, 300)};
        final preview = MovePreview(page, positions);
        expect(preview.problem, isNull);
        expect(preview.unverified, isFalse);
        final moved =
            replay(project, [MoveDevices('diagram', positions)]).pages.single;
        expect(moved.corners.single.position, const Vec2(300, 300));
        final routes = SheetRouting(moved);
        for (final wire in AutoConnect.wires(moved)) {
          final expected = preview.routes.entries.singleWhere(
            (entry) => entry.key.id == wire.id,
          );
          expect(expected.key.toJson(), wire.toJson());
          expect(expected.value.points, routes.route(wire).points);
          expect(routes.route(wire).points, hasLength(2));
        }
      });

      test('a moving branch follows the split rail (manual $manual)', () {
        final base = fixture(manual: manual);
        final sheet = drag(base, 'north', const Vec2(340, 100));
        expect(sheet.corners.single.position, const Vec2(340, 240));
        expect(AutoConnect.wires(sheet), hasLength(3));
        for (final wire in AutoConnect.wires(sheet)) {
          expect(SheetRouting(sheet).route(wire).points, hasLength(2));
        }
      });
      test(
        'outside the rail the branch bends and keeps the tee (manual $manual)',
        () {
          final sheet = drag(
            fixture(manual: manual),
            'north',
            const Vec2(60, 100),
          );
          expect(sheet.corners.single.position, junction.center);
          final drop = sheet.wires.singleWhere(
            (w) => w.from == junction.top || w.to == junction.top,
          );
          final path = SheetRouting(sheet).route(drop).points;
          expect(path.length, greaterThan(2));
          for (var i = 1; i < path.length; i++) {
            expect(
              path[i].x == path[i - 1].x || path[i].y == path[i - 1].y,
              isTrue,
            );
          }
        },
      );
      test(
        'dragging the tee itself keeps both sides and bends the branch (manual $manual)',
        () {
          const to = Vec2(200, 240);
          final sheet = drag(fixture(manual: manual), 'junction', to);
          expect(sheet.corners.single.position, to);
          expect(AutoConnect.wires(sheet), hasLength(3));
        },
      );
    }
    test(
      'a blocked automatic branch reports the split without a replacement',
      () {
        final original = junction.obstructedBranch();
        const positions = {'north': Vec2(340, 100)};
        final preview = MovePreview(original.pages.single, positions);
        expect(preview.positions['junction'], const Vec2(340, 240));
        expect(preview.removed.single.isAutomatic, isTrue);
        expect(preview.added, isEmpty);
        rejected(original, positions, 'net_split');
        expect(preview.problem?.code, 'net_split');
      },
    );
    test('a nearer free pin cannot take over a sliding automatic branch', () {
      final s = fixture(manual: true).pages.single;
      final original = s.copyWith(
        devices: [
          ...s.devices,
          block('other', const Vec2(340, 170), PortSide.bottom),
        ],
      );
      final before = project(original);
      const positions = {'north': Vec2(340, 100)};
      final preview = MovePreview(original, positions);
      expect(preview.problem?.code, 'net_split');
      expect(preview.added.single.to.ownerId, 'junction');
      expect(preview.removed.single.from.ownerId, 'north');
      rejected(before, positions, 'net_split');
    });

    test(
      'a fast drag past the rail and back depends only on the last pose',
      () {
        for (final manual in [true, false]) {
          final base = fixture(manual: manual);
          final page = base.pages.single;
          final initial = page.deviceById('north')!.position;
          final before = page.toJson();
          MovePreview preview(double x, int turns) => MovePreview(page, {
            'north': Vec2(x, initial.y),
          }, quarterTurns: turns);
          for (final end in [560.0, 230.0, initial.x]) {
            final wanted = preview(end, 0);
            for (final x in [340.0, 620.0, 80.0, 720.0]) {
              preview(x, 1);
              preview(x, 3);
            }
            final last = preview(end, 4);
            final snapshot = drag(base, 'north', Vec2(end, initial.y));
            expect(last.positions, wanted.positions);
            expect(last.problem, isNull);
            expect(last.unverified, isFalse);
            expect(
              last.routes.keys.map((w) => w.toJson()),
              wanted.routes.keys.map((w) => w.toJson()),
            );
            expect(
              last.routes.values.map((r) => r.points),
              wanted.routes.values.map((r) => r.points),
            );
            expect(page.toJson(), before);
            if (end == initial.x) expect(snapshot.toJson(), before);
          }
        }
      },
    );
    test(
      'a turned pin slides only the unselected tee, including the offset of the pin',
      () {
        final base = fixture(manual: true);
        final original = base.pages.single;
        final drop = AutoConnect.wires(
          original,
        ).singleWhere((wire) => wire.isAutomatic);
        final page = original.copyWith(
          wires: [...original.wires, drop.copyWith(id: 'manual')],
        );
        const move = {'north': Vec2(380, 140)};
        final preview = MovePreview(page, move, quarterTurns: 1);
        expect(preview.positions['junction'], const Vec2(370, 240));
        final candidate = moveSchematicSelection(page, move, quarterTurns: 1);
        expect(
          candidate.corners.single.position,
          preview.positions['junction'],
        );
        expect(
          candidate.corners.single.orientation,
          original.corners.single.orientation,
        );
        final result =
            replay(base.copyWith(pages: [page]), [
              UpdateSheet(candidate),
            ]).pages.single;
        expect(preview.problem, isNull);
        for (final wire in result.wires) {
          final route = SheetRouting(result).route(wire);
          expect(route.problem, isNull);
          expect(
            route.points,
            preview.routes.entries
                .singleWhere((e) => e.key.id == wire.id)
                .value
                .points,
          );
        }
      },
    );

    test('a reversed exit retains its branch even on the same axis', () {
      final original = fixture(manual: true);
      final page = original.pages.single;
      final drop = AutoConnect.automaticWires(page).single;
      const move = {'north': Vec2(300, 110)};
      final preview = MovePreview(page, move, quarterTurns: 2);
      final candidate = moveSchematicSelection(page, move, quarterTurns: 2);
      expect(preview.problem, isNull);
      final next = replay(original, [UpdateSheet(candidate)]).pages.single;
      final wire = next.wires.singleWhere((w) => w.joins(drop.from, drop.to));
      final route = SheetRouting(next).route(wire);
      expect(route.points.length, greaterThan(2));
      expect(route.problem, isNull);
      expect(
        preview.routes.entries
            .singleWhere((e) => e.key.id == wire.id)
            .value
            .points,
        route.points,
      );
      expect(next.corners.single.position, junction.center);
    });

    test(
      'turning the branch with its tee stays local and keeps its new lead',
      () {
        final local = fixture(manual: true).pages.single;
        final (large, counted) = anchoredSheet(distant: 240);
        final remote = counted.where((w) => w.id.startsWith('remote')).toList();
        final wide = large.copyWith(
          devices: [...local.devices, ...large.devices],
          corners: local.corners,
          wires: [...local.wires, ...remote],
        );
        SheetRouting(wide).prepareMovePreview();
        MovePreview(wide, const {'north': Vec2(300, 100)});
        for (final w in remote) {
          w.reads = w.endpointReads = 0;
        }
        for (var i = 0; i < 10; i++) {
          final x = 320 + i * 10.0;
          final positions = {'north': Vec2(x, 130), 'junction': Vec2(x, 270)};
          final preview = MovePreview(wide, positions, quarterTurns: 1);
          expect(preview.problem, isNull);
          expect(preview.unverified, isFalse);
          final newLead = preview.added.singleWhere((w) => !w.isAutomatic);
          expect(preview.changedRoutes.map((e) => e.key), contains(newLead));
          if (i == 9) {
            expect(preview.routes.keys, contains(newLead));
            expect(
              preview.routes.keys.where((w) => !w.isAutomatic).map((w) => w.id),
              [...wide.wires.map((w) => w.id), newLead.id],
            );
          }
        }
        for (final w in remote) {
          expect((w.reads, w.endpointReads), (0, 0), reason: w.id);
        }
      },
    );

    test('a branch cannot drag the tee through a fixed waypoint', () {
      const via = [Vec2(340, 240)];
      final sheet = drag(
        fixture(manual: true, via: via),
        'north',
        const Vec2(400, 100),
      );
      expect(sheet.corners.single.position, junction.center);
      expect(sheet.wires.expand((w) => w.waypoints), via);
    });
  });

  test(
    'rotating a marker and an elbow uses both new normals even at the same origin',
    () {
      const pin = ContinuationRef(markerId: 'm');
      const end = CornerRef(cornerId: 'turn', portId: 'a');
      const positions = {'turn': Vec2(250, 300), 'm': Vec2(440, 300)};
      final s = sheet(
        row(),
        corners: const [ConnectionCorner(id: 'turn', position: Vec2(250, 300))],
        wires: [horizontal, Wire(id: 'lead', from: end, to: pin)],
      ).copyWith(
        continuations: const [
          ContinuationMarker(
            id: 'm',
            linkId: 'line',
            direction: PortSide.left,
            position: Vec2(440, 300),
          ),
        ],
      );
      final base = project(s).copyWith(
        continuationLinks: const [ContinuationLink(id: 'line', label: 'L')],
      );
      for (final turns in [1, -1]) {
        final preview = MovePreview(s, positions, quarterTurns: turns);
        final moved = moveSchematicSelection(s, positions, quarterTurns: turns);
        final result = replay(base, [UpdateSheet(moved)]).pages.single;
        final actual = SheetRouting(result);
        final route = actual.route(result.wires.last);
        expect(route.problem, isNull);
        expect(preview.problem, isNull);
        expect(preview.unverified, isFalse);
        expect(preview.routes.values.last.points, route.points);
        expect(
          result.continuations.single.direction,
          turns == 1 ? PortSide.top : PortSide.bottom,
        );
        expect(
          result.corners.single.orientation,
          turns == 1
              ? CornerOrientation.topRight
              : CornerOrientation.bottomLeft,
        );
        final path = route.points;
        expect(
          WireRouter.direction(path.first, path[1]),
          actual.ports[end]!.direction,
        );
        expect(
          WireRouter.direction(path.last, path[path.length - 2]),
          actual.ports[pin]!.direction,
        );
      }
    },
  );

  test('a lone wire between two devices needs no move index', () {
    final wire = CountedWire(id: 'only', from: a, to: b, waypoints: []);
    final s = sheet(row(), wires: [wire]);
    final plan = SheetRouting(s);
    expect(plan.route(wire).points, hasLength(2));
    wire.endpointReads = 0;
    plan.prepareMovePreview();
    expect(wire.endpointReads, 0);

    const move = {'a': Vec2(120, 200)};
    final preview = MovePreview(s, move);
    expect(
      preview.changedRoutes.single.value.points.first,
      const Vec2(130, 200),
    );
    _checkFullPlan(s, move, preview);
  });

  test('a distant detour cannot spend the budget of a moved corner', () {
    final attached = Wire(
      id: 'local',
      from: const CornerRef(cornerId: 'turn', portId: 'a'),
      to: b,
    );
    final far = Wire(id: 'far', from: c, to: d);
    final s = sheet(
      [
        block('b', const Vec2(600, 350), PortSide.left),
        barrier('wall', const Vec2(400, 550), height: 80),
        block('left', const Vec2(1300, 8000), PortSide.right),
        block('right', const Vec2(1550, 8000), PortSide.left),
        block('c', const Vec2(100, 6500), PortSide.right),
        block('d', const Vec2(600, 6500), PortSide.left),
        barrier('distant', const Vec2(350, 6500)),
      ],
      corners: const [ConnectionCorner(id: 'turn', position: Vec2(110, 550))],
      wires: [attached, far],
    ).copyWith(width: 10000, height: 9000);
    final base = SheetRouting(s);
    for (final w in AutoConnect.wires(s)) {
      expect(base.route(w).conflict, isNull);
    }
    expect(base.route(far).points.length, greaterThan(2));
    const move = {'turn': Vec2(110, 350), 'wall': Vec2(400, 350)};
    final local = MovePreview(s, move);
    expect(local.problem, isNull);
    expect(local.unverified, isFalse);
    expect(local.added, isEmpty);
    expect(local.removed, isEmpty);
    expect(local.routes[far], same(base.route(far)));
    final detour = local.changedRoutes.single.value;
    expect(detour.unverified, isFalse);
    expect(
      detour.points,
      containsAllInOrder(const [Vec2(390, 310), Vec2(410, 310)]),
    );

    final engine = ProjectEngine(project(s))
      ..execute([UpdateSheet(moveSchematicSelection(s, move))]);
    final released = engine.project.pages.single;
    _checkFullPlan(s, move, local, released: released);
    final cold = MovePreview(s.copyWith(), move);
    expect(cold.unverified, isFalse);
    expect(cold.routes[far]!.unverified, isFalse);
    expect(cold.changedRoutes.single.value.points, detour.points);
  });

  test(
    'a local drag matches the full plan including hidden automatic runs',
    () {
      final s = sheet(
        [
          ...row(),
          barrier('wall', const Vec2(300, 400)),
          for (final y in [100, 400, 600, 800, 1600]) ...[
            block('left$y', Vec2(100, y.toDouble()), PortSide.right),
            block(
              'right$y',
              Vec2(500, y + AutoConnect.tolerance / 2),
              PortSide.left,
            ),
          ],
        ],
        wires: [horizontal],
      ).copyWith(height: 1800);
      final base = SheetRouting(s);
      final before = AutoConnect.wires(s);
      for (final wire in before) {
        expect(base.route(wire).conflict, isNull);
      }

      const positions = {'wall': Vec2(300, 200), 'left600': Vec2(100, 650)};
      final local = MovePreview(s, positions);
      expect(local.problem, isNull);
      expect(local.unverified, isFalse);
      expect(local.removed.single.from.ownerId, 'left600');
      expect(local.added.single.from.ownerId, 'left400');
      _checkFullPlan(s, positions, local);
      expect(local.changedRoutes.map((e) => e.key.id), [
        horizontal.id,
        local.added.single.id,
      ]);
    },
  );

  test('widening the second search keeps the first detour and its cost', () {
    final wires = [
      for (var i = 0; i < 3; i++)
        CountedWire(
          id: 'w$i',
          from: TerminalRef(deviceId: 'a$i', portId: 'port'),
          to: TerminalRef(deviceId: 'b$i', portId: 'port'),
          waypoints: [],
        ),
    ];
    final s = sheet([
      for (var i = 0; i < 3; i++) ...[
        block('a$i', Vec2(100, 200.0 + i * 1800), PortSide.right),
        block('b$i', Vec2(4000, 200.0 + i * 1800), PortSide.left),
        if (i < 2) barrier('wall$i', Vec2(500, 100.0 + i * 1800)),
      ],
      barrier('nearSecond', const Vec2(850, 2310)),
    ], wires: wires).copyWith(width: 4500, height: 4000);
    final base = SheetRouting(s);
    for (final wire in wires) {
      expect(base.route(wire).points, hasLength(2));
    }
    base.prepareMovePreview();
    wires.last.endpointReads = 0;
    const positions = {'wall0': Vec2(500, 200), 'wall1': Vec2(500, 2000)};
    final local = MovePreview(s, positions);
    expect(local.changedRoutes.map((e) => e.key.id), ['w0', 'w1']);
    expect(local.isReused('w2'), isTrue);
    expect(wires.last.endpointReads, 0);
    expect(local.unverified, isFalse);
    _checkFullPlan(s, positions, local);
  });

  test(
    'a drag shows the automatic connection it loses and the one it gains',
    () {
      final s = sheet([
        block('a', const Vec2(100, 100), PortSide.bottom),
        block('b', const Vec2(100, 300), PortSide.top),
        block('c', const Vec2(300, 300), PortSide.top),
      ]);
      const move = {'a': Vec2(300, 100)};
      final preview = MovePreview(s, move);
      expect(preview.removed.single.joins(a, b), isTrue);
      expect(preview.added.single.joins(a, c), isTrue);
      expect(preview.added.single.isAutomatic, isTrue);
      expect(preview.routes.values.single.points, const [
        Vec2(300, 110),
        Vec2(300, 290),
      ]);
      expect(AutoConnect.wires(s).single.joins(a, b), isTrue);
      rejected(project(s), move, 'net_split');
      final isolated = s.copyWith(devices: [s.devices.first, s.devices.last]);
      expect(MovePreview(isolated, move).removed, isEmpty);
      rejected(project(isolated), move, 'net_merge');
    },
  );

  test(
    'a continuation can change both automatic neighbours without editing the model',
    () {
      const marker = ContinuationMarker(
        id: 'm',
        linkId: 'link',
        direction: PortSide.bottom,
        position: Vec2(100, 100),
      );
      final s = sheet([
        block('a', const Vec2(100, 300), PortSide.top),
        block('b', const Vec2(300, 300), PortSide.top),
      ]).copyWith(continuations: const [marker]);
      const move = {'m': Vec2(300, 100)};
      const m = ContinuationRef(markerId: 'm');
      final preview = MovePreview(s, move);
      expect(preview.removed.single.joins(m, a), isTrue);
      expect(preview.added.single.joins(m, b), isTrue);
      final base = project(s).copyWith(
        continuationLinks: const [ContinuationLink(id: 'link', label: 'L')],
      );
      rejected(base, move, 'net_split');
    },
  );

  test('moving a corner cannot cut a wire rerouted by removing it', () {
    const corner = ConnectionCorner(
      id: 'turn',
      position: Vec2(520, 200),
      orientation: CornerOrientation.bottomLeft,
    );
    final s = sheet(
      [
        ...row(end: 800),
        barrier('wall', const Vec2(350, 200), width: 100, height: 182),
      ],
      corners: const [corner],
      wires: [horizontal],
    ).copyWith(width: 900, height: 600);
    const drop = Vec2(530, 200);
    const move = {'turn': drop};
    final original = SheetRouting(s).route(horizontal);
    expect(original.conflict, isNull);
    expect(passes(original.points, drop), isFalse);
    final without = s.copyWith(corners: []);
    expect(
      passes(SheetRouting(without).route(horizontal).points, drop),
      isTrue,
    );
    expect(
      RoutingPreview().forSheet(without).route(horizontal).unverified,
      isTrue,
    );
    final preview = MovePreview(s, move);
    expect(preview.removed, isEmpty);
    expect(preview.added, isEmpty);
    expect(preview.problem, isNull);
    final base = project(s);
    for (final command in [
      UpdateSheet(moveSchematicSelection(s, move)),
      UpdateConnectionCorner(s.id, corner.copyWith(position: drop)),
    ]) {
      final engine = ProjectEngine(base)..execute([command]);
      final after = engine.project.pages.single;
      expect(after.wires.single.joins(a, b), isTrue);
      expect(SheetRouting(after).route(after.wires.single).conflict, isNull);
      final nets = ConnectivityIndex.build(engine.project);
      expect(nets.connected(nets.portNodes[a]!, nets.portNodes[b]!), isTrue);
    }
    const shift = {'wall': Vec2(430, 200)};
    final shifted = moveSchematicSelection(s, shift);
    expect(
      RoutingPreview().forSheet(shifted).route(horizontal).unverified,
      isTrue,
    );
    const cut = {'turn': Vec2(600, 200)};
    final onWire = MovePreview(s, cut);
    expect(onWire.removed.single, horizontal);
    expect(onWire.added.single.to.ownerId, 'turn');
    expect(PreviewNets(base).accepts(onWire), isTrue);
    final engine = ProjectEngine(base)
      ..execute([UpdateSheet(moveSchematicSelection(s, cut))]);
    expect(
      engine.project.pages.single.wires.single.toJson(),
      onWire.added.single.toJson(),
    );
    const together = {...shift, ...cut};
    final group = MovePreview(s, together);
    expect(group.removed, isEmpty);
    expect(group.added, isEmpty);
    final moved = ProjectEngine(base)
      ..execute([UpdateSheet(moveSchematicSelection(s, together))]);
    expect(_joined(moved.project), isTrue);
  });

  test('a corner follows the whole selection past the old wire', () {
    const corner = ConnectionCorner(id: 'turn', position: Vec2(330, 250));
    final s = sheet(row(), corners: const [corner], wires: [horizontal]);
    const drop = Vec2(330, 200);
    const move = {'a': Vec2(100, 150), 'b': Vec2(500, 150), 'turn': drop};
    final moved = moveSchematicSelection(s, move);
    final original = SheetRouting(s).route(horizontal);
    final translated = SheetRouting(moved).route(moved.wires.single);
    expect(original.conflict, isNull);
    expect(passes(original.points, drop), isTrue);
    expect(translated.conflict, isNull);
    expect(translated.points, const [Vec2(110, 150), Vec2(490, 150)]);
    expect(passes(translated.points, drop), isFalse);

    final preview = MovePreview(s, move);
    expect(preview.problem, isNull);
    expect(preview.removed, isEmpty);
    expect(preview.added, isEmpty);
    expect(preview.routes.values.single.points, translated.points);
    final engine = ProjectEngine(project(s))..execute([UpdateSheet(moved)]);
    final after = engine.project.pages.single;
    expect(after.corners.single.position, drop);
    expect(after.wires.single.toJson(), horizontal.toJson());
    expect(
      SheetRouting(after).route(after.wires.single).points,
      translated.points,
    );
    expect(_joined(engine.project), isTrue);
    expect(engine.undo(), isTrue);
    expect(engine.project.pages.single, same(s));
    expect(engine.redo(), isTrue);
    expect(_joined(engine.project), isTrue);
  });

  test('a corner moving with one end leaves the whole wire connected', () {
    for (final x in [200.0, 400.0]) {
      final corner = ConnectionCorner(
        id: 'turn',
        position: Vec2(x, 250),
        orientation: CornerOrientation.topRight,
      );
      final s = sheet(row(), corners: [corner], wires: [horizontal]);
      final move = {'a': const Vec2(100, 150), 'turn': Vec2(x, 200)};
      final preview = MovePreview(s, move);
      expect(preview.problem, isNull);
      expect(preview.removed, isEmpty);
      expect(preview.added, isEmpty);
      final engine = ProjectEngine(project(s))
        ..execute([UpdateSheet(moveSchematicSelection(s, move))]);
      expect(_joined(engine.project), isTrue);
      final after = engine.project.pages.single;
      expect(after.wires.single.toJson(), preview.routes.keys.single.toJson());
      expect(SheetRouting(after).route(after.wires.single).conflict, isNull);
      expect(after.wires.single.joins(a, b), isTrue);
    }
  });

  test('moving a corner and a continuation together keeps a manual wire', () {
    final s = sheet(
      row(),
      corners: const [ConnectionCorner(id: 'turn', position: Vec2(340, 250))],
      wires: [horizontal],
    ).copyWith(
      continuations: const [
        ContinuationMarker(
          id: 'm',
          linkId: 'link',
          position: Vec2(260, 460),
          direction: PortSide.top,
        ),
      ],
    );
    final base = project(s).copyWith(
      continuationLinks: const [ContinuationLink(id: 'link', label: 'L')],
    );
    const move = {'turn': Vec2(340, 200), 'm': Vec2(260, 410)};
    final preview = MovePreview(s, move);
    expect(preview.removed, isEmpty);
    expect(preview.added, isEmpty);
    final engine = ProjectEngine(base)
      ..execute([UpdateSheet(moveSchematicSelection(s, move))]);
    expect(_joined(engine.project), isTrue);
    expect(
      engine.project.pages.single.continuations.single.position,
      move['m'],
    );
  });

  test('a cut before moving the wire cannot waive the final net check', () {
    const corner = ConnectionCorner(id: 'turn', position: Vec2(330, 250));
    final s = sheet(row(), corners: const [corner], wires: [horizontal]);
    final base = project(s);
    final engine = ProjectEngine(base);
    expect(
      () => engine.execute([
        UpdateConnectionCorner(
          s.id,
          corner.copyWith(position: const Vec2(330, 200)),
        ),
        UpdateDevices(s.id, row(y: 150)),
      ]),
      throwsA(isA<EcadException>().having((e) => e.code, 'code', 'net_split')),
    );
    expect(engine.project, same(base));
    expect(engine.canUndo, isFalse);
  });

  test('a cut must still be on the wire after the last obstacle move', () {
    const corner = ConnectionCorner(
      id: 'turn',
      position: Vec2(340, 250),
      orientation: CornerOrientation.topRight,
    );
    const drop = Vec2(340, 200);
    final s = sheet(
      [
        block('a', const Vec2(120, 200), PortSide.right),
        block('b', const Vec2(600, 200), PortSide.left),
        barrier('left', const Vec2(300, 360), height: 100),
        barrier('right', const Vec2(380, 360), height: 100),
      ],
      corners: const [corner],
      wires: [horizontal],
    );
    expect(passes(SheetRouting(s).route(horizontal).points, drop), isTrue);
    final base = project(s);
    final cut = UpdateConnectionCorner(s.id, corner.copyWith(position: drop));
    for (final both in [false, true]) {
      final move = {
        if (both) 'left': const Vec2(300, 200),
        'right': const Vec2(380, 200),
      };
      final uncut = moveSchematicSelection(s, move);
      final route = SheetRouting(uncut).route(horizontal);
      expect(route.conflict, isNull);
      expect(passes(route.points, drop), !both);
      final together = {...move, 'turn': drop};
      expect(MovePreview(s, together).removed, isEmpty);
      final walls = MoveDevices(s.id, move);
      final grouped = ProjectEngine(base)
        ..execute([UpdateSheet(moveSchematicSelection(s, together))]);
      expect(_joined(grouped.project), isTrue);
      final separate = ProjectEngine(base)..execute([walls, cut]);
      expect(_joined(separate.project), both);

      final engine = ProjectEngine(base);
      if (both) {
        expect(
          () => engine.execute([cut, walls]),
          throwsA(
            isA<EcadException>().having((e) => e.code, 'code', 'net_split'),
          ),
        );
        expect(engine.project, same(base));
        expect(engine.canUndo, isFalse);
      } else {
        engine.execute([cut, walls]);
        expect(_joined(engine.project), isFalse);
        expect(engine.project.pages.single.wires.single.from, a);
      }
    }
  });

  test('a crossing formed during a group drag makes the corner ambiguous', () {
    const corner = ConnectionCorner(
      id: 'turn',
      position: Vec2(400, 250),
      orientation: CornerOrientation.topRight,
    );
    const drop = Vec2(340, 200);
    for (final both in [false, true]) {
      final start = both ? const Vec2(400, 130) : const Vec2(400, 210);
      final end = both ? const Vec2(400, 450) : const Vec2(340, 450);
      final shift = drop - corner.position;
      final move = {'c': start + shift, if (both) 'd': end + shift};
      for (final wires in [
        [horizontal, vertical],
        [vertical, horizontal],
      ]) {
        final s = sheet(
          [
            block('a', const Vec2(120, 200), PortSide.right),
            block('b', const Vec2(600, 200), PortSide.left),
            block('c', start, PortSide.bottom),
            block('d', end, PortSide.top),
          ],
          corners: const [corner],
          wires: wires,
        );
        expect(passes(SheetRouting(s).route(vertical).points, drop), isFalse);
        final atDrop = SheetRouting(moveSchematicSelection(s, move));
        for (final wire in wires) {
          expect(atDrop.route(wire).conflict, isNull);
          expect(passes(atDrop.route(wire).points, drop), isTrue);
        }
        final positions = {...move, 'turn': drop};
        final preview = MovePreview(s, positions);
        expect(preview.problem?.code, 'ambiguous_corner');
        expect(preview.removed, isEmpty);
        expect(preview.added, isEmpty);
        rejected(project(s), positions, 'ambiguous_corner');
        final base = project(s);
        final engine = ProjectEngine(base);
        expect(
          () => engine.execute([
            UpdateConnectionCorner(s.id, corner.copyWith(position: drop)),
            MoveDevices(s.id, move),
          ]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'ambiguous_corner',
            ),
          ),
        );
        expect(engine.project, same(base));
        expect(engine.canUndo, isFalse);
      }
    }
  });

  test('another corner cannot hide a new crossing during a group drag', () {
    const first = ConnectionCorner(
      id: 'one',
      position: Vec2(400, 340),
      orientation: CornerOrientation.topRight,
    );
    const second = ConnectionCorner(id: 'two', position: Vec2(400, 490));
    const third = ConnectionCorner(id: 'three', position: Vec2(590, 620));
    const fourth = ConnectionCorner(id: 'four', position: Vec2(570, 600));
    const delta = Vec2(-60, -140);
    for (final corners in const [
      [second, first],
      [first, second],
      [second, third, first],
      [third, first, second],
      [fourth, third, second, first],
    ]) {
      final s = sheet(
        [
          block('a', const Vec2(120, 200), PortSide.right),
          block('b', const Vec2(600, 200), PortSide.left),
          block('c', const Vec2(400, 270), PortSide.bottom),
          block('d', const Vec2(340, 500), PortSide.top),
        ],
        corners: corners,
        wires: [horizontal, vertical],
      );
      final move = {'c': s.devices[2].position + delta};
      final uncut = SheetRouting(moveSchematicSelection(s, move));
      for (final wire in s.wires) {
        expect(uncut.route(wire).conflict, isNull);
        expect(
          passes(uncut.route(wire).points, first.position + delta),
          isTrue,
        );
      }
      final group = {
        ...move,
        for (final corner in corners) corner.id: corner.position + delta,
      };
      final preview = MovePreview(s, group);
      expect(preview.problem?.code, 'ambiguous_corner');
      expect(preview.unverified, isFalse);
      expect(preview.removed, isEmpty);
      expect(preview.added, isEmpty);
      rejected(project(s), group, 'ambiguous_corner');
    }
  });

  for (final created in [true, false]) {
    test(
      'moving corner endpoints ${created ? 'create' : 'clear'} a crossing',
      () {
        final (:sheet, :positions) = movingCornerCrossing(created: created);
        final drop = positions['drop']!;
        final cd = sheet.wires.last;
        final anchored = sheet.copyWith(
          corners: sheet.corners.reversed.toList(),
          wires: [
            cd.copyWith(waypoints: [Vec2(created ? 400 : 340, 300)]),
            sheet.wires.first,
          ],
        );
        final automatic = sheet.copyWith(wires: [sheet.wires.first]);
        for (final s in [sheet, anchored, automatic]) {
          final ends = moveSchematicSelection(
            s,
            {...positions}..remove('drop'),
          );
          final routing = SheetRouting(ends);
          final wires = AutoConnect.wires(ends);
          expect(wires, hasLength(2));
          for (final w in wires) {
            final route = routing.route(w);
            expect(route.conflict, isNull);
            expect(passes(route.points, drop), created || w.id == 'ab');
          }
          final preview = MovePreview(s, positions);
          expect(preview.unverified, isFalse);
          expect(preview.problem?.code, created ? 'ambiguous_corner' : null);
          expect(preview.removed, isEmpty);
          if (s == automatic && created) {
            expect(preview.added.single.isAutomatic, isTrue);
          } else {
            expect(preview.added, isEmpty);
          }
          final base = project(s);
          if (created) {
            rejected(base, positions, 'ambiguous_corner');
            continue;
          }
          final engine = ProjectEngine(base)
            ..execute([UpdateSheet(moveSchematicSelection(s, positions))]);
          void check() {
            final index = ConnectivityIndex.build(engine.project);
            final nodes = index.portNodes;
            expect(index.connected(nodes[a]!, nodes[b]!), isTrue);
            expect(index.connected(nodes[cd.from]!, nodes[cd.to]!), isTrue);
            expect(index.connected(nodes[a]!, nodes[cd.from]!), isFalse);
            final saved = engine.project.pages.single;
            for (final corner in saved.corners) {
              expect(corner.position, positions[corner.id]);
            }
            if (s == anchored) {
              expect(saved.wires.first.waypoints, [const Vec2(400, 250)]);
            }
          }

          check();
          expect(engine.undo(), isTrue);
          expect(engine.project.pages.single, same(s));
          expect(engine.redo(), isTrue);
          check();
        }
      },
    );
  }

  test('the last corner command can create or clear a group crossing', () {
    final (:sheet, :positions) = movingCornerCrossing(created: true);
    final end = sheet.cornerById('end')!;
    final aligned = end.copyWith(position: positions['end']);
    const remote = ConnectionCorner(id: 'remote', position: Vec2(700, 500));
    for (final created in [true, false]) {
      final s = sheet.copyWith(
        corners: [created ? end : aligned, sheet.cornerById('drop')!, remote],
      );
      final base = project(s);
      final move = {'drop': positions['drop']!, 'remote': const Vec2(640, 360)};
      final group = UpdateSheet(moveSchematicSelection(s, move));
      final endpoint = UpdateConnectionCorner(s.id, created ? aligned : end);
      final combined = UpdateSheet(
        moveSchematicSelection(s, {...move, 'end': endpoint.corner.position}),
      );
      for (final edits in [
        [group, endpoint],
        [endpoint, combined],
        if (!created)
          [
            UpdateConnectionCorner(s.id, group.sheet.cornerById('drop')!),
            endpoint,
          ],
      ]) {
        final engine = ProjectEngine(base);
        if (created) {
          expect(
            () => engine.execute(edits),
            throwsA(
              isA<EcadException>().having(
                (e) => e.code,
                'code',
                'ambiguous_corner',
              ),
            ),
          );
          expect(engine.project, same(base));
          expect(engine.canUndo, isFalse);
        } else {
          engine.execute(edits);
          expect(_joined(engine.project), isTrue);
          final saved = engine.project.pages.single;
          expect(saved.cornerById('end')!.position, end.position);
          expect(saved.cornerById('drop')!.position, positions['drop']);
          expect(engine.undo(), isTrue);
          expect(engine.project.pages.single, same(s));
        }
      }
    }
  });

  test('two corners on separate wires move without cutting either wire', () {
    final s = sheet(
      [
        ...row(),
        block('c', const Vec2(340, 270), PortSide.bottom),
        block('d', const Vec2(340, 500), PortSide.top),
      ],
      corners: const [
        ConnectionCorner(id: 'one', position: Vec2(400, 260)),
        ConnectionCorner(id: 'two', position: Vec2(400, 410)),
      ],
      wires: [horizontal, vertical],
    );
    const group = {'one': Vec2(340, 200), 'two': Vec2(340, 350)};
    final preview = MovePreview(s, group);
    expect(preview.problem, isNull);
    expect(preview.removed, isEmpty);
    expect(preview.added, isEmpty);
    final update = UpdateSheet(moveSchematicSelection(s, group));
    for (final command in [update, EcadCommand.fromJson(update.toJson())]) {
      final engine = ProjectEngine(project(s))..execute([command]);
      void check() {
        final index = ConnectivityIndex.build(engine.project);
        final nodes = index.portNodes;
        expect(index.connected(nodes[a]!, nodes[b]!), isTrue);
        expect(index.connected(nodes[c]!, nodes[d]!), isTrue);
        expect(index.connected(nodes[a]!, nodes[c]!), isFalse);
        for (final corner in engine.project.pages.single.corners) {
          expect(corner.position, group[corner.id]);
        }
      }

      check();
      expect(engine.undo(), isTrue);
      expect(engine.project.pages.single, same(s));
      expect(engine.redo(), isTrue);
      check();
    }
  });

  test('separate corner edits cannot mask a crossing in the final batch', () {
    final s = sheet(
      [
        block('a', const Vec2(120, 200), PortSide.right),
        block('b', const Vec2(600, 200), PortSide.left),
        block('c', const Vec2(340, 100), PortSide.bottom),
        block('d', const Vec2(340, 500), PortSide.top),
        barrier('top', const Vec2(340, 170), height: 40),
        barrier('bottom', const Vec2(340, 230), height: 40),
      ],
      corners: const [
        ConnectionCorner(id: 'one', position: Vec2(400, 290)),
        ConnectionCorner(id: 'two', position: Vec2(410, 410)),
      ],
      wires: [horizontal, vertical],
    );
    const drop = Vec2(340, 200);
    const walls = {'top': Vec2(660, 170), 'bottom': Vec2(660, 230)};
    final uncut = SheetRouting(moveSchematicSelection(s, walls));
    expect(passes(SheetRouting(s).route(vertical).points, drop), isFalse);
    for (final wire in s.wires) {
      expect(passes(uncut.route(wire).points, drop), isTrue);
    }
    final first = UpdateConnectionCorner(
      s.id,
      s.corners.first.copyWith(position: drop),
    );
    final second = UpdateConnectionCorner(
      s.id,
      s.corners.last.copyWith(position: const Vec2(340, 400)),
    );
    final base = project(s);
    final remote = UpdateConnectionCorner(
      s.id,
      s.corners.last.copyWith(position: const Vec2(550, 420)),
    );
    for (final edits in [
      [first, second],
      [second, first],
      [first, remote],
      [remote, first],
    ]) {
      final engine = ProjectEngine(base);
      expect(
        () => engine.execute([...edits, MoveDevices(s.id, walls)]),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'net_split'),
        ),
      );
      expect(engine.project, same(base));
      expect(engine.canUndo, isFalse);
    }
  });

  test('a corner cuts the lower detour only where the wire is visible', () {
    const corner = ConnectionCorner(id: 'turn', position: Vec2(500, 240));
    final s = sheet(
      [
        ...row(y: 240, end: 800),
        barrier('wall', const Vec2(320, 180), width: 100, height: 240),
      ],
      corners: const [corner],
      wires: [horizontal],
    ).copyWith(width: 1000, height: 600);
    const offWire = Vec2(510, 240);
    const onWire = Vec2(600, 240);
    const onDetour = Vec2(450, 300);
    final original = SheetRouting(s).route(horizontal);
    final without = SheetRouting(s.copyWith(corners: [])).route(horizontal);
    expect(original.conflict, isNull);
    expect(without.conflict, isNull);
    expect(passes(without.points, offWire), isTrue);
    expect(passes(without.points, onDetour), isFalse);
    const along = {'a': Vec2(200, 240), 'b': Vec2(900, 240), 'turn': onWire};
    final group = MovePreview(s, along);
    expect(group.removed, isEmpty);
    expect(group.added, isEmpty);
    final shifted = moveSchematicSelection(s, along);
    final moved = ProjectEngine(project(s))..execute([UpdateSheet(shifted)]);
    expect(_joined(moved.project), isTrue);
    final batch = ProjectEngine(project(s));
    expect(
      () => batch.execute([
        UpdateDevices(s.id, shifted.devices.take(2).toList()),
        UpdateConnectionCorner(s.id, shifted.corners.single),
      ]),
      throwsA(isA<EcadException>().having((e) => e.code, 'code', 'net_split')),
    );
    expect(_joined(batch.project), isTrue);

    for (final (drop, cut) in [
      (offWire, false),
      (onWire, true),
      (onDetour, true),
    ]) {
      expect(passes(original.points, drop), cut);
      final move = {'turn': drop};
      final preview = MovePreview(s, move);
      expect(preview.problem, isNull);
      expect(preview.removed, hasLength(cut ? 1 : 0));
      expect(preview.added, hasLength(cut ? 1 : 0));
      for (final command in [
        UpdateSheet(moveSchematicSelection(s, move)),
        UpdateConnectionCorner(s.id, corner.copyWith(position: drop)),
      ]) {
        final engine = ProjectEngine(project(s))..execute([command]);
        final after = engine.project.pages.single;
        final wire = after.wires.single;
        expect(_joined(engine.project), !cut);
        expect(SheetRouting(after).route(wire).conflict, isNull);
        if (cut) {
          expect(wire.from, b);
          expect(wire.to, const CornerRef(cornerId: 'turn', portId: 'a'));
          expect(wire.toJson(), preview.added.single.toJson());
        } else {
          expect(wire.joins(a, b), isTrue);
        }
        expect(engine.undo(), isTrue);
        expect(_joined(engine.project), isTrue);
        expect(engine.redo(), isTrue);
        expect(_joined(engine.project), !cut);
      }
    }
  });

  test('a different route in a batch cannot authorize a split', () {
    final s = sheet(row(), wires: [horizontal]);
    final base = project(s);
    final engine = ProjectEngine(base);
    final shifted = horizontal.copyWith(
      waypoints: const [
        Vec2(180, 200),
        Vec2(180, 100),
        Vec2(400, 100),
        Vec2(400, 200),
      ],
    );
    expect(
      () => engine.execute([
        UpdateWire(s.id, shifted),
        AddConnectionCorner(
          s.id,
          const ConnectionCorner(id: 'turn', position: Vec2(300, 100)),
        ),
      ]),
      throwsA(isA<EcadException>().having((e) => e.code, 'code', 'net_split')),
    );
    expect(engine.project, same(base));
    expect(engine.canUndo, isFalse);
  });

  test('a targeted corner cut is previewed but cannot merge a neighbour', () {
    final p = fixture();
    final s = p.pages.single.copyWith(
      corners: const [ConnectionCorner(id: 'turn', position: Vec2(340, 350))],
    );
    const move = {'turn': Vec2(200, 200)};
    final preview = MovePreview(s, move);
    expect(preview.removed.single, same(s.wires.single));
    expect(preview.added.single.id, s.wires.single.id);
    expect(preview.added.single.to.ownerId, 'turn');
    expect(preview.routes.values.single.points, const [
      Vec2(290, 200),
      Vec2(210, 200),
    ]);
    expect(preview.problem, isNull);
    final engine = ProjectEngine(p.copyWith(pages: [s]))
      ..execute([UpdateSheet(moveSchematicSelection(s, move))]);
    expect(
      engine.project.pages.single.wires.single.toJson(),
      preview.added.single.toJson(),
    );
    const marker = ContinuationMarker(
      id: 'other',
      linkId: 'line',
      position: Vec2(200, 450),
      direction: PortSide.top,
    );
    final neighbour = s.copyWith(continuations: const [marker]);
    final danger = MovePreview(neighbour, move);
    expect(danger.removed.single.id, 'manual');
    expect(danger.added, hasLength(2));
    expect(danger.added.singleWhere((w) => w.isAutomatic).to.ownerId, 'other');
    rejected(
      p.copyWith(
        pages: [neighbour],
        continuationLinks: const [ContinuationLink(id: 'line', label: 'L')],
      ),
      move,
      'net_merge',
    );
    final invalid = MovePreview(s, const {'turn': Vec2(285, 200)});
    expect(invalid.problem?.code, 'corner_clearance');
  });

  test('an isolated drag reuses 80 routes with 220 anchors each', () {
    final (original, wires) = _anchoredSheet();
    final routing = SheetRouting(original);
    for (final x in [200.0, 210.0, 220.0]) {
      final preview = MovePreview(original, {'spare0': Vec2(x, 960)});
      expect(preview.reused, hasLength(80));
      for (final wire in wires) {
        expect(preview.routes[wire], same(routing.route(wire)));
      }
      expect(preview.unverified, isFalse);
    }
  });

  test('moving a group onto the last wire reuses the other 79 routes', () {
    final (s, wires) = _anchoredSheet();
    for (var i = 1; i <= 7; i++) {
      final dx = i * 10.0;
      final preview = MovePreview(s, {
        'spare0': Vec2(160 + dx, 900),
        'turn': Vec2(9650 + dx, 720),
      });
      expect(preview.problem, isNull);
      expect(preview.unverified, isFalse);
      expect(preview.removed, isEmpty);
      expect(preview.added, isEmpty);
      expect(preview.routes.keys.last, same(wires.last));
      expect(preview.reused, hasLength(79));
      expect(wires.take(79).map((w) => w.reads), everyElement(0));
    }
  });

  test('remote corners share the search for a detour around another drop', () {
    final (s, wires) = _anchoredSheet(extraCorners: 5);
    final preview = MovePreview(s, {
      for (final c in s.corners) c.id: c.position + const Vec2(20, -50),
    });
    expect(preview.problem, isNull);
    expect(preview.unverified, isFalse);
    expect(preview.reused, hasLength(79));
    expect(wires.take(79).map((w) => w.reads), everyElement(0));
  });

  test('a distant corner cannot trigger a second search for a blocked run', () {
    for (final neighbour in [false, true]) {
      final wire = CountedWire(id: 'long', from: a, to: b, waypoints: []);
      final s = sheet(
        [
          ...row(end: 4800),
          barrier('wall', const Vec2(400, 390), height: 100),
          if (neighbour) ...[
            block('c', const Vec2(1200, 400), PortSide.right),
            block('d', const Vec2(1600, 400), PortSide.left),
          ],
        ],
        wires: [wire, if (neighbour) vertical],
        corners: const [ConnectionCorner(id: 'turn', position: Vec2(700, 500))],
      ).copyWith(width: 4900);
      final original = SheetRouting(s);
      expect(original.route(wire).points, hasLength(2));
      if (neighbour) original.route(vertical);
      for (var i = 0; i < 7; i++) {
        final dx = 10.0 * i;
        final move = {'wall': Vec2(400 + dx, 200)};
        wire.reads = 0;
        final alone = MovePreview(s, move);
        final baseline = wire.reads;
        expect(baseline, greaterThan(0));
        expect(alone.routes[wire]!.unverified, isTrue);
        wire.reads = 0;
        final group = MovePreview(s, {...move, 'turn': Vec2(700 + dx, 310)});
        expect(group.problem, isNull);
        expect(group.removed, isEmpty);
        expect(group.added, isEmpty);
        expect(group.unverified, isTrue);
        expect(group.routes[wire]!.unverified, isTrue);
        expect(wire.reads, baseline);
      }
      final moved = moveSchematicSelection(s, const {
        'wall': Vec2(400, 200),
        'turn': Vec2(700, 310),
      });
      final engine = ProjectEngine(project(s))..execute([UpdateSheet(moved)]);
      final route = SheetRouting(engine.project.pages.single).route(wire);
      expect(route.conflict, isNull);
      expect(route.points, contains(const Vec2(390, 150)));
      expect(_joined(engine.project), isTrue);
    }
  });

  test('release checks a crossing hidden by an unverified detour', () {
    final s = sheet(
      [
        ...row(end: 4800),
        barrier('wall', const Vec2(400, 390), height: 100),
        block('c', const Vec2(700, 100), PortSide.bottom),
        block('d', const Vec2(700, 400), PortSide.top),
      ],
      wires: [horizontal, vertical],
      corners: const [ConnectionCorner(id: 'turn', position: Vec2(700, 500))],
    ).copyWith(width: 4900);
    const move = {'wall': Vec2(400, 200), 'turn': Vec2(700, 200)};
    final preview = MovePreview(s, move);
    expect(preview.unverified, isTrue);
    expect(preview.problem, isNull);
    expect(preview.removed, isEmpty);
    expect(preview.added, isEmpty);
    rejected(project(s), move, 'ambiguous_corner');
  });

  test('moving a barrier invalidates both its old and new tracks', () {
    final original = sheet(
      [
        ...row(),
        block('c', const Vec2(100, 400), PortSide.right),
        block('d', const Vec2(500, 400), PortSide.left),
        barrier('wall', const Vec2(300, 200)),
        barrier('spare', const Vec2(300, 600)),
      ],
      wires: [horizontal, Wire(id: 'cd', from: c, to: d)],
    );
    final routing = SheetRouting(original);
    expect(routing.route(horizontal).points.length, greaterThan(2));
    final remote = MovePreview(original, const {'spare': Vec2(350, 600)});
    expect(remote.routes[horizontal], same(routing.route(horizontal)));
    const shift = {'wall': Vec2(300, 400)};
    final preview = MovePreview(original, shift);
    expect(preview.reused, isEmpty);
    expect(preview.routes[horizontal]!.points, hasLength(2));
    expect(preview.routes[original.wires.last]!.points.length, greaterThan(2));
    final after = SheetRouting(moveSchematicSelection(original, shift));
    for (final w in original.wires) {
      expect(preview.routes[w]!.points, after.route(w).points);
    }
  });

  for (final automatic in [false, true]) {
    test(
      'only an automatic track precedes an earlier detour, automatic $automatic',
      () {
        final s = sheet(
          [
            ...row(),
            barrier('wall', const Vec2(250, 200)),
            block('c', const Vec2(50, 80), PortSide.right),
            block('d', const Vec2(550, 80), PortSide.left),
          ],
          wires: [horizontal, if (!automatic) Wire(id: 'cd', from: c, to: d)],
        );
        final initial = SheetRouting(s).route(horizontal);
        final y = initial.points.firstWhere((p) => p.y != 200).y;
        final move = {'c': Vec2(50, y), 'd': Vec2(550, y)};
        final preview = MovePreview(s, move);
        expect(preview.isReused(horizontal.id), !automatic);
        final route = preview.routes[horizontal]!;
        expect(
          route.points,
          automatic ? isNot(initial.points) : initial.points,
        );
        final after = SheetRouting(moveSchematicSelection(s, move));
        for (final entry in preview.routes.entries) {
          expect(entry.value.points, after.route(entry.key).points);
          expect(entry.value.problem, isNull);
        }
        expect(route.conflict, isNull);
      },
    );
  }

  test('rerouting after a group move leaves the crossing net alone', () {
    final s = sheet(
      [
        ...row(),
        block('c', const Vec2(330, 100), PortSide.bottom),
        block('d', const Vec2(330, 450), PortSide.top),
        barrier('obstacle', const Vec2(240, 300)),
      ],
      wires: [horizontal],
    );
    const move = {'a': Vec2(100, 300), 'b': Vec2(500, 300)};
    final preview = MovePreview(s, move);
    expect(preview.removed, isEmpty);
    expect(preview.added, isEmpty);
    expect(preview.unverified, isFalse);
    final base = project(s);
    final before = ConnectivityIndex.build(base);
    final engine = ProjectEngine(base)
      ..execute([UpdateSheet(moveSchematicSelection(s, move))]);
    final result = engine.project.pages.single;
    final after = ConnectivityIndex.build(engine.project);
    expect(before.disconnectedBy(after, before.portNodes.keys), isEmpty);
    expect(after.disconnectedBy(before, before.portNodes.keys), isEmpty);
    expect(after.connected(after.portNodes[a]!, after.portNodes[c]!), isFalse);
    expect(after.connected(after.portNodes[c]!, after.portNodes[d]!), isTrue);
    final actual = SheetRouting(result).route(result.wires.single);
    expect(actual.points, preview.routes[horizontal]!.points);
    expect(actual.points.length, greaterThan(2));
    expect(actual.conflict, isNull);
    expect(
      AutoConnect.automaticWires(result).single.id,
      AutoConnect.automaticWires(s).single.id,
    );
    expect(engine.undo(), isTrue);
    expect(engine.project.pages.single, same(s));
  });
}
