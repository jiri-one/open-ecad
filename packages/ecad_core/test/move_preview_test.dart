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
