// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'autoconnect_test.dart' show a, b, block, project, sheet;
import 'replay_test.dart' show replay;

const c = TerminalRef(deviceId: 'c', portId: 'port');
const d = TerminalRef(deviceId: 'd', portId: 'port');

final horizontal = Wire(id: 'ab', from: a, to: b);
final vertical = Wire(id: 'cd', from: c, to: d);
List<Device> row({double y = 200, double end = 500}) => [
  block('a', Vec2(100, y), PortSide.right),
  block('b', Vec2(end, y), PortSide.left),
];

Device barrier(
  String id,
  Vec2 point, {
  double width = 20,
  double height = 20,
}) => block(id, point, PortSide.top, mode: OccurrenceMode.reference).copyWith(
  symbol: PortBlockSpec(
    width: width,
    height: height,
    ports: [
      BlockPort(
        id: 'port',
        terminalId: 'terminal_$id',
        side: PortSide.top,
        fraction: .5,
      ),
    ],
  ),
);

List<Vec2> checked(Sheet s, Wire wire) {
  final routing = SheetRouting(s);
  final route = routing.route(wire);
  expect(route.conflict, isNull, reason: '${route.points}');
  final path = route.points;
  expect(path.first, routing.ports[wire.from]!.point);
  expect(path.last, routing.ports[wire.to]!.point);
  expect(
    WireRouter.direction(path.first, path[1]),
    routing.ports[wire.from]!.direction,
  );
  expect(
    WireRouter.direction(path[path.length - 2], path.last),
    -routing.ports[wire.to]!.direction,
  );
  for (var i = 1; i < path.length; i++) {
    final x = path[i - 1], y = path[i];
    expect(x.x == y.x || x.y == y.y, isTrue);
    expect(x, isNot(y));
    for (final body in routing.bodies.values) {
      expect(body.crosses(x, y), isFalse, reason: '$x - $y in $path');
    }
  }
  return path;
}

bool passes(List<Vec2> path, Vec2 point) {
  for (var i = 1; i < path.length; i++) {
    if (WireRouter.onSegment(path[i - 1], path[i], point)) return true;
  }
  return false;
}

void main() {
  test(
    'a direct line stays put until one or several bodies force a detour',
    () {
      final base = sheet(row(), wires: [horizontal]);
      expect(checked(base, horizontal), const [Vec2(110, 200), Vec2(490, 200)]);
      for (final obstacles in [
        [barrier('box', const Vec2(250, 200))],
        [
          barrier('wide', const Vec2(220, 200), height: 140),
          barrier('upper', const Vec2(340, 140)),
          barrier('lower', const Vec2(340, 260)),
        ],
      ]) {
        final s = base.copyWith(devices: [...row(), ...obstacles]);
        final path = checked(s, horizontal);
        expect(path.length, greaterThan(2));
        if (obstacles.length > 1) {
          expect(path.any((p) => (p.y - 200).abs() >= 70), isTrue);
        }
      }
    },
  );

  test('a detour leaves a later clear track undisturbed', () {
    final s = sheet(
      [
        ...row(),
        barrier('box', const Vec2(250, 200)),
        block('c', const Vec2(50, 190), PortSide.right),
        block('d', const Vec2(550, 190), PortSide.left),
      ],
      wires: [horizontal, vertical],
    );
    final path = checked(s, horizontal);
    expect(path.any((p) => p.y > 200), isTrue);
    expect(checked(s, vertical), const [Vec2(60, 190), Vec2(540, 190)]);
  });

  test('a failed wire does not reserve its diagnostic path', () {
    final failed = horizontal.copyWith(waypoints: const [Vec2(230, 200)]);
    final s = sheet(
      [
        ...row(end: 600),
        block('c', const Vec2(310, 200), PortSide.right),
        block('d', const Vec2(470, 200), PortSide.left),
        barrier('blocked', const Vec2(230, 200)),
        barrier('middle', const Vec2(380, 200)),
      ],
      wires: [failed],
    );
    final engine = ProjectEngine(project(s))
      ..execute([Connect(s.id, wireId: vertical.id, from: c, to: d)]);
    final after = engine.project.pages.single;
    final conflict = SheetRouting(after).route(failed);
    expect(conflict.conflict, isNotNull);
    expect(passes(conflict.points, const Vec2(320, 200)), isTrue);
    final path = checked(after, after.wires.last);
    expect(path, checked(s.copyWith(wires: [vertical]), vertical));
    expect(path.length, greaterThan(2));
    expect(
      validateProject(
        engine.project,
      ).where((d) => d.code == 'no_route').map((d) => d.wireId),
      [failed.id],
    );
  });

  test('a foreign pin and even the middle of a corner arm block the track', () {
    final pin = block('other', const Vec2(240, 190), PortSide.bottom);
    const corner = ConnectionCorner(id: 'tap', position: Vec2(333, 195));
    final s = sheet(
      [...row(), pin],
      corners: const [corner],
      wires: [horizontal],
    );
    final path = checked(s, horizontal);
    expect(passes(path, const Vec2(240, 200)), isFalse);
    expect(passes(path, const Vec2(333, 200)), isFalse);
    expect(AutoConnect.wires(sheet(row(), corners: const [corner])), isEmpty);
  });

  test('a crossing stays straight and never creates a connection', () {
    final s = sheet(
      [
        ...row(),
        block('c', const Vec2(250, 100), PortSide.bottom),
        block('d', const Vec2(250, 300), PortSide.top),
      ],
      wires: [horizontal, vertical],
    );
    expect(checked(s, vertical), const [Vec2(250, 110), Vec2(250, 290)]);
    expect(checked(s, horizontal), const [Vec2(110, 200), Vec2(490, 200)]);
    final index = ConnectivityIndex.build(project(s));
    expect(index.connected(index.portNodes[a]!, index.portNodes[c]!), isFalse);
  });

  test('a small detour costs less than crossing another wire', () {
    final s = sheet(
      [
        ...row(),
        block('c', const Vec2(190, 130), PortSide.bottom),
        block('d', const Vec2(190, 210), PortSide.top),
        barrier('box', const Vec2(250, 200)),
      ],
      wires: [vertical, horizontal],
    );
    final path = checked(s, horizontal);
    expect(path.any((p) => p.y >= 220), isTrue, reason: '$path');
    expect(checked(s, vertical), const [Vec2(190, 140), Vec2(190, 200)]);
  });

  for (final automatic in [false, true]) {
    test('no shared track or bend at a crossing, automatic $automatic', () {
      for (final via in [
        const <Vec2>[],
        const [Vec2(200, 200)],
      ]) {
        final wire = vertical.copyWith(waypoints: via);
        final s = sheet(
          [
            ...row(),
            block('c', const Vec2(200, 100), PortSide.bottom),
            block('d', const Vec2(400, 300), PortSide.top),
          ],
          wires: [if (!automatic) horizontal, wire],
        );
        final path = checked(s, wire);
        final other = AutoConnect.wires(s).singleWhere((w) => w != wire);
        expect(checked(s, other), const [Vec2(110, 200), Vec2(490, 200)]);
        expect(
          path.where((p) => p.y == 200 && p.x >= 110 && p.x <= 490),
          isEmpty,
        );
        if (via.isNotEmpty) expect(passes(path, via.single), isTrue);
        final copy = Sheet.fromJson(jsonDecode(jsonEncode(s)));
        final again = copy.wires.last;
        checked(copy, AutoConnect.wires(copy).singleWhere((w) => w != again));
        expect(checked(copy, again), path);
      }
    });
  }

  test('off-grid pins keep axial stubs and reach the nearest lattice line', () {
    final s = sheet(
      [...row(y: 203, end: 506), barrier('block', const Vec2(220, 203))],
      wires: [horizontal],
    );
    final path = checked(s, horizontal);
    expect(path.first, const Vec2(110, 203));
    expect(path[1], const Vec2(120, 203));
    expect(passes(path, const Vec2(120, 200)), isTrue);
    expect(path[path.length - 2], const Vec2(490, 203));
    expect(passes(path, const Vec2(490, 200)), isTrue);
    expect(path.last, const Vec2(496, 203));
  });

  test('off-grid exits can turn away from a blocked nearest point', () {
    final s = sheet([
      ...row(y: 206),
      barrier('near', const Vec2(125, 218)),
      barrier('middle', const Vec2(250, 206)),
    ]);
    for (final (from, to) in [(a, b), (b, a)]) {
      final engine = ProjectEngine(project(s))
        ..execute([Connect(s.id, from: from, to: to)]);
      final after = engine.project.pages.single;
      final path = checked(after, after.wires.single);
      expect(passes(path, const Vec2(120, 200)), isTrue);
      expect(passes(path, const Vec2(120, 210)), isFalse);
    }
  });

  test('a new crossing lets an existing off-grid wire extend its exit', () {
    for (final old in [horizontal, horizontal.copyWith(from: b, to: a)]) {
      final s = sheet(
        [
          ...row(y: 206),
          block('c', const Vec2(120, 180), PortSide.bottom),
          block('d', const Vec2(140, 260), PortSide.top),
          barrier('middle', const Vec2(250, 206)),
        ],
        wires: [old],
      );
      expect(checked(s, old), contains(const Vec2(120, 206)));
      final engine = ProjectEngine(project(s))
        ..execute([Connect(s.id, from: c, to: d)]);
      final after = engine.project.pages.single;
      final path = checked(after, old);
      final crossing = checked(after, after.wires.last);
      const point = Vec2(120, 206);
      expect(passes(crossing, point), isTrue);
      expect(passes(path, point), isTrue);
      expect(path, isNot(contains(point)));
      expect(passes(path, const Vec2(130, 206)), isTrue);
      expect(
        validateProject(engine.project).where((d) => d.code == 'no_route'),
        isEmpty,
      );
      final copy = Sheet.fromJson(jsonDecode(jsonEncode(after)));
      expect(checked(copy, copy.wires.first), path);
    }
  });

  test(
    'replay preserves ID, ordered bends and the complete computed route',
    () {
      final base = project(
        sheet([
          ...row(),
          barrier('left', const Vec2(200, 200)),
          barrier('right', const Vec2(400, 200)),
        ]),
      );
      const via = [Vec2(250, 200), Vec2(304, 167), Vec2(350, 200)];
      final command = Connect('sheet', from: a, to: b, via: via);
      final result = replay(base, [command]);
      final s = result.pages.single;
      final path = checked(s, s.wires.single);
      expect(s.wires.single.id, command.wire.id);
      expect(s.wires.single.waypoints, via);
      for (final p in via) {
        expect(passes(path, p), isTrue, reason: '$path');
      }
      final commands = decodeCommands(jsonDecode(jsonEncode([command])));
      final other =
          (ProjectEngine(base)..execute(commands)).project.pages.single;
      expect(checked(other, other.wires.single), path);
    },
  );

  test('asking for a clear wire spends no budget on unrelated detours', () {
    final s = sheet(
      [
        ...row(),
        barrier('wall', const Vec2(250, 200)),
        block('c', const Vec2(100, 400), PortSide.right),
        block('d', const Vec2(500, 400), PortSide.left),
      ],
      wires: [horizontal, vertical],
    );
    final preview = RoutingPreview(limit: 1);
    final routing = preview.forSheet(s);
    expect(routing.route(vertical).points, const [
      Vec2(110, 400),
      Vec2(490, 400),
    ]);
    expect(preview.unverified, isFalse);
    expect(routing.route(horizontal).unverified, isTrue);
    expect(preview.unverified, isTrue);
  });

  test('an exhausted preview cannot contaminate the final plan', () {
    final s = sheet(
      [...row(), barrier('block', const Vec2(260, 200))],
      wires: [horizontal],
    );
    final preview = RoutingPreview(limit: 1).forSheet(s).route(horizontal);
    expect(preview.unverified, isTrue);
    expect(preview.conflict, isNotNull);
    expect(checked(s, horizontal), isNot(preview.points));
    expect(SheetRouting(s).route(horizontal).unverified, isFalse);
  });

  test('exhaustion cannot publish a path through an obstacle', () {
    final s = sheet([
      ...row(end: 200000),
      barrier('block', const Vec2(260, 200)),
    ]);
    final stored = s.copyWith(wires: [horizontal]);
    final route = SheetRouting(stored).route(horizontal);
    expect(route.points, isEmpty);
    expect(route.conflict, isNotNull);
    expect(
      validateProject(project(stored)).where((d) => d.code == 'no_route'),
      hasLength(1),
    );
    final engine = ProjectEngine(project(s));
    expect(
      () => engine.execute([Connect('sheet', from: a, to: b)]),
      throwsA(isA<EcadException>().having((e) => e.code, 'code', 'no_route')),
    );
    expect(engine.canUndo, isFalse);
    expect(engine.project.pages.single.wires, isEmpty);
  });
}
