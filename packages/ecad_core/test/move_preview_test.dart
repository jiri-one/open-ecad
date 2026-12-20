// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'autoconnect_test.dart' show a, b, block, sheet, project;
import 'corner_insertion_test.dart' show fixture;
import 'obstacle_routing_test.dart' show row, barrier, horizontal, c, d, passes;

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

void main() {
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
    const cut = {'turn': Vec2(600, 200)};
    final onWire = MovePreview(s, cut);
    expect(onWire.removed.single, horizontal);
    expect(onWire.added.single.to.ownerId, 'turn');
    final engine = ProjectEngine(base)
      ..execute([UpdateSheet(moveSchematicSelection(s, cut))]);
    expect(
      engine.project.pages.single.wires.single.toJson(),
      onWire.added.single.toJson(),
    );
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
    final devices = <Device>[];
    final wires = <Wire>[];
    for (var row = 0; row < 5; row++) {
      final y = 160.0 + 140 * row;
      for (var col = 0; col < 17; col++) {
        final x = 150.0 + 600 * col;
        final id = 'q_${row}_$col';
        final seed = createBuiltinComponent(
          componentId: 'owner_$id',
          deviceId: id,
          designation: '-Q${devices.length + 1}',
          kind: DeviceKind.breaker,
          position: Vec2(x, y),
        );
        devices.add(seed.device.copyWith(rotation: 270));
        if (col == 0) continue;
        wires.add(
          Wire(
            id: 'w_$id',
            from: TerminalRef(deviceId: 'q_${row}_${col - 1}', portId: 'out'),
            to: TerminalRef(deviceId: id, portId: 'in'),
            waypoints: [
              for (var i = 1; i <= 220; i++) Vec2(x - 580 + i * 2.5, y),
            ],
          ),
        );
      }
    }
    for (var i = 0; i < 15; i++) {
      devices.add(barrier('spare$i', Vec2(160.0 + i * 300, 960)));
    }
    final original = sheet(
      devices,
      wires: wires,
    ).copyWith(width: 10000, height: 1100);
    expect(original.devices, hasLength(100));
    final routing = SheetRouting(original);
    for (final wire in wires) {
      expect(routing.route(wire).conflict, isNull);
    }
    for (final x in [200.0, 210.0, 220.0]) {
      final preview = MovePreview(original, {'spare0': Vec2(x, 960)});
      expect(preview.reused, hasLength(80));
      for (final wire in wires) {
        expect(preview.routes[wire], same(routing.route(wire)));
      }
      expect(preview.unverified, isFalse);
    }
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
      'a later clear route invalidates an earlier detour, automatic $automatic',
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
        expect(preview.reused, isNot(contains(horizontal.id)));
        final route = preview.routes[horizontal]!;
        expect(route.points, isNot(initial.points));
        final after = SheetRouting(moveSchematicSelection(s, move));
        expect(route.points, after.route(horizontal).points);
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
