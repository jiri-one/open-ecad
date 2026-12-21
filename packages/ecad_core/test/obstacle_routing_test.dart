// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'autoconnect_test.dart' show a, b, block, project, sheet;
import 'replay_test.dart' show replay;
import 'routing_test.dart' show checkedMove;
import 'support.dart' show terminalProject;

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
    for (var j = 1; j < i; j++) {
      final p = path[j - 1], q = path[j];
      final vertical = x.x == y.x;
      if (vertical ? p.x != x.x || q.x != x.x : p.y != x.y || q.y != x.y) {
        continue;
      }
      double axis(Vec2 point) => vertical ? point.y : point.x;
      final start = math.max(
        math.min(axis(x), axis(y)),
        math.min(axis(p), axis(q)),
      );
      final end = math.min(
        math.max(axis(x), axis(y)),
        math.max(axis(p), axis(q)),
      );
      expect(
        end,
        lessThanOrEqualTo(start),
        reason: 'Segments $j and $i of $path',
      );
    }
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

Sheet staggeredWires(int count, int anchors) {
  final wires = <Wire>[];
  final devices = <Device>[];
  final end = 180.0 + anchors * 20;
  for (var i = 0; i < count; i++) {
    final x = (i % 5) * (end + 200), y = 100.0 + (i ~/ 5) * 150;
    devices.addAll([
      block('a$i', Vec2(x + 100, y), PortSide.right),
      block('b$i', Vec2(x + end, y), PortSide.left),
      block('ob$i', Vec2(x + 135, y), PortSide.bottom),
    ]);
    wires.add(
      Wire(
        id: 'w$i',
        from: TerminalRef(deviceId: 'a$i', portId: 'port'),
        to: TerminalRef(deviceId: 'b$i', portId: 'port'),
        waypoints: [
          for (var j = 0; j < anchors; j++)
            Vec2(x + 150 + 20 * j, y + (j.isOdd ? 20 : 0)),
        ],
      ),
    );
  }
  return sheet(devices, wires: wires);
}

void main() {
  for (final angle in [0.0, 90.0, 180.0, 270.0]) {
    for (final reverse in [false, true]) {
      test(
        'shortest detour off the anchor line at $angle degrees, reversed $reverse',
        () {
          const center = Vec2(300, 300);
          Vec2 rotate(Vec2 p) => center + (p - center).rotated(angle);
          List<Vec2> oriented(List<Vec2> points) =>
              (reverse ? points.reversed : points).map(rotate).toList();
          const from = TerminalRef(deviceId: 'a', portId: 'bottom');
          const to = TerminalRef(deviceId: 'b', portId: 'top');
          const via = [Vec2(100, 200), Vec2(300, 200)];
          final base = terminalProject(const {
            'a': Vec2(100, 100),
            'b': Vec2(300, 300),
            'block': Vec2(150, 200),
          });
          final original = base.pages.single;
          final before = original.copyWith(
            devices: [
              for (final d in original.devices)
                d.copyWith(position: rotate(d.position), rotation: angle),
            ],
          );
          final command = Connect(
            before.id,
            wireId: 'route',
            from: reverse ? to : from,
            to: reverse ? from : to,
            via: oriented(via),
          );
          final wire = command.wire;
          final connection = SheetRouting.previewConnection(
            before,
            wire.from,
            SheetRouting(before).ports[wire.to]!.point,
            to: wire.to,
            via: wire.waypoints,
          );
          final engine = ProjectEngine(base.copyWith(pages: [before]))
            ..execute([command]);
          final s = engine.project.pages.single;
          List<Vec2> expected(double x) => oriented([
            const Vec2(100, 110),
            const Vec2(100, 220),
            Vec2(x, 220),
            Vec2(x, 200),
            const Vec2(300, 200),
            const Vec2(300, 290),
          ]);
          final connected = checked(s, s.wires.single);
          expect(connected, expected(160));
          expect(connection.problem, isNull);
          expect(connection.selfOverlap, isNull);
          expect(connection.points, connected);
          final obstacle = s.devices.last;
          final spec = obstacle.symbol as TerminalSymbolSpec;
          final withPin = s.copyWith(
            devices: [
              ...s.devices.take(2),
              obstacle.copyWith(
                symbol: spec.copyWith(sides: {...spec.sides, PortSide.right}),
              ),
            ],
          );
          expect(checked(withPin, withPin.wires.single), expected(170));
          final positions = {'block': rotate(const Vec2(220, 200))};
          final preview = MovePreview(s, positions);
          engine.execute([MoveDevices(s.id, positions)]);
          final after = engine.project.pages.single;
          final moved = checked(after, after.wires.single);
          expect(
            moved,
            oriented(const [
              Vec2(100, 110),
              Vec2(100, 200),
              Vec2(210, 200),
              Vec2(210, 180),
              Vec2(300, 180),
              Vec2(300, 290),
            ]),
          );
          expect(preview.unverified, isFalse);
          expect(preview.routes.values.single.points, moved);
        },
      );
    }
  }

  test('a preview cut short during a turn repair stays unverified', () {
    final wire = Wire(
      id: 'route',
      from: const TerminalRef(deviceId: 'a', portId: 'bottom'),
      to: const TerminalRef(deviceId: 'b', portId: 'top'),
      waypoints: const [Vec2(100, 200), Vec2(300, 200)],
    );
    final s =
        terminalProject(
          const {
            'a': Vec2(100, 100),
            'b': Vec2(300, 300),
            'block': Vec2(150, 200),
          },
          wires: [wire],
        ).pages.single;
    final preview = RoutingPreview(limit: 100);
    final partial = preview.forSheet(s).route(wire);
    expect(partial.conflict, isNull);
    expect(partial.unverified, isTrue);
    expect(preview.unverified, isTrue);
    final complete = checked(s, wire);
    expect(complete, isNot(partial.points));
    expect(RoutingPreview().forSheet(s).route(wire).points, complete);
  });

  test('following the anchor line cannot justify extra bends', () {
    for (final (via, back) in [
      (const [Vec2(150, 200), Vec2(400, 200)], 400.0),
      (const [Vec2(115, 200), Vec2(485, 200)], 360.0),
    ]) {
      final wire = horizontal.copyWith(waypoints: via);
      final s = sheet(
        [
          ...row(),
          barrier('left', const Vec2(220, 200)),
          barrier('right', const Vec2(350, 200)),
        ],
        wires: [wire],
      );
      final path = checked(s, wire);
      expect(path, hasLength(6));
      expect(path[1], const Vec2(210, 200));
      expect(path[4], Vec2(back, 200));
    }
  });

  test('a simple route that would reuse a track finds a different way', () {
    final wire = horizontal.copyWith(
      waypoints: const [
        Vec2(300, 200),
        Vec2(300, 300),
        Vec2(250, 300),
        Vec2(250, 200),
        Vec2(400, 200),
      ],
    );
    final path = checked(sheet(row(), wires: [wire]), wire);
    for (final point in wire.waypoints) {
      expect(passes(path, point), isTrue);
    }
  });

  test(
    'point contact and a perpendicular self-crossing keep the original route',
    () {
      const via = [
        Vec2(200, 200),
        Vec2(200, 100),
        Vec2(300, 100),
        Vec2(300, 300),
        Vec2(200, 300),
        Vec2(200, 200),
      ];
      final wire = horizontal.copyWith(waypoints: via);
      final s = sheet(row(), wires: [wire]);
      expect(checked(s, wire), const [Vec2(110, 200), ...via, Vec2(490, 200)]);
      expect(
        RoutingPreview(limit: 0).forSheet(s).route(wire).unverified,
        isFalse,
      );
    },
  );

  test('three visits to one anchor warn but keep the connection', () {
    const via = [
      Vec2(250, 200),
      Vec2(250, 150),
      Vec2(250, 200),
      Vec2(250, 250),
      Vec2(250, 200),
    ];
    final base = sheet(row());
    final command = Connect(base.id, wireId: 'ab', from: a, to: b, via: via);
    final engine = ProjectEngine(project(base))..execute([command]);
    final s = engine.project.pages.single;
    expect(s.wires.single.toJson(), command.wire.toJson());
    final route = SheetRouting(s).route(s.wires.single);
    expect(route.conflict, isNull);
    expect(route.selfOverlap, isNotNull);
    expect(route.points.first, const Vec2(110, 200));
    expect(route.points.last, const Vec2(490, 200));
    final warning =
        validateProject(
          engine.project,
        ).where((issue) => issue.wireId == 'ab').single;
    expect(warning.code, 'wire_self_overlap');
    expect(warning.position, route.selfOverlap);
    expect(warning.severity, DiagnosticSeverity.warning);
    expect(
      warning.text.render('cs'),
      contains('po vlastní stopě. Upravte lomové body.'),
    );
    expect(warning.text.render('en'), contains('Adjust the waypoints.'));
    final finding = ProjectFindings(
      engine.project,
    ).items.singleWhere((item) => item.wireId == 'ab');
    expect(finding.key.code, 'wire_self_overlap');
    expect(finding.severity, DiagnosticSeverity.warning);
    expect(finding.sheetId, s.id);
    expect(finding.position, route.selfOverlap);
    engine.undo();
    expect(engine.project.pages.single.wires, isEmpty);
    engine.redo();
    final restored = engine.project.pages.single;
    expect(
      SheetRouting(restored).route(restored.wires.single).points,
      route.points,
    );
  });

  test('80 detours with 24 alternating anchors fit the shared step budget', () {
    final s = staggeredWires(80, 24);
    // Independent legs need 129 steps per wire, including lead selection.
    final preview = RoutingPreview(limit: 80 * 129);
    final plan = preview.forSheet(s);
    final finalPlan = SheetRouting(s);
    for (final wire in s.wires) {
      final route = plan.route(wire);
      expect(route.unverified, isFalse, reason: wire.id);
      expect(route.conflict, isNull);
      expect(route.selfOverlap, isNull);
      expect(route.points, hasLength(52));
      expect(route.points, finalPlan.route(wire).points);
    }
    expect(preview.unverified, isFalse);
  });

  test('50 alternating anchors survive Connect and a new obstacle', () {
    final s = staggeredWires(1, 50);
    final wire = s.wires.single;
    final engine = ProjectEngine(project(s.copyWith(wires: [])))..execute([
      Connect(
        s.id,
        wireId: wire.id,
        from: wire.from,
        to: wire.to,
        via: wire.waypoints,
      ),
    ]);
    final connected = engine.project.pages.single;
    final expected = checked(connected, connected.wires.single);
    expect(expected, hasLength(104));
    final trial = RoutingPreview(limit: 259).forSheet(s).route(wire);
    expect(trial.unverified, isFalse);
    expect(trial.points, expected);
    engine.execute([
      MoveDevices(s.id, const {'ob0': Vec2(135, 60)}),
    ]);
    const positions = {'ob0': Vec2(135, 100)};
    final preview = MovePreview(engine.project.pages.single, positions);
    expect(preview.unverified, isFalse);
    expect(preview.routes.values.single.points, expected);
    engine.execute([MoveDevices(s.id, positions)]);
    final after = engine.project.pages.single;
    expect(checked(after, after.wires.single), expected);
    expect(
      validateProject(engine.project).where((d) => d.code == 'no_route'),
      isEmpty,
    );
  });

  test('the shorter approach to an anchor survives later turns', () {
    final wide = block('wide', const Vec2(150, 150), PortSide.right);
    final wire = horizontal.copyWith(
      waypoints: const [Vec2(240, 110), Vec2(180, 100), Vec2(170, 110)],
    );
    final s = sheet(
      [
        block('a', const Vec2(100, 150), PortSide.right),
        block('b', const Vec2(260, 120), PortSide.left),
        block('small', const Vec2(140, 140), PortSide.top),
        wide.copyWith(
          symbol: (wide.symbol as PortBlockSpec).copyWith(width: 40),
        ),
      ],
      wires: [wire],
    );
    expect(checked(s, wire), const [
      Vec2(110, 150),
      Vec2(130, 150),
      Vec2(130, 110),
      Vec2(240, 110),
      Vec2(240, 100),
      Vec2(170, 100),
      Vec2(170, 120),
      Vec2(250, 120),
    ]);
  });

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

  test(
    'a detour yields during search and shares its result with synchronous readers',
    () {
      final input = sheet(
        [...row(end: 850), barrier('wall', const Vec2(450, 200), height: 240)],
        wires: [horizontal],
      );
      final plan = SheetRouting(input);
      final steps = plan.routeSteps(horizontal).iterator;
      expect(steps.moveNext(), isTrue);
      expect(steps.current, isNull);
      final route = plan.route(horizontal);
      expect(route.problem, isNull);
      expect(route.points, hasLength(greaterThan(2)));
      expect(steps.moveNext(), isTrue);
      expect(steps.current, same(route));
      expect(steps.moveNext(), isFalse);
      final other =
          SheetRouting(input.copyWith()).routeSteps(horizontal).toList();
      expect(other.where((step) => step == null).length, greaterThan(2));
      expect(other.last!.points, route.points);
    },
  );

  test('the first manual track owns its lane in either order', () {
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
    expect(path.any((p) => p.y < 200), isTrue);
    expect(checked(s, vertical).length, greaterThan(2));
    final reversed = s.copyWith(wires: [vertical, horizontal]);
    expect(checked(reversed, horizontal).any((p) => p.y > 200), isTrue);
    expect(checked(reversed, vertical), const [Vec2(60, 190), Vec2(540, 190)]);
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

  test('a move past an anchor weighs a longer jog against a crossing', () {
    const anchor = Vec2(200, 200);
    final wire = horizontal.copyWith(waypoints: const [anchor]);
    for (final (y, otherLane, expected, alternative) in [
      (210.0, 190.0, 540, 580),
      (240.0, 250.0, 580, 600),
    ]) {
      final before = sheet(
        [
          ...row(end: 230),
          block('c', const Vec2(260, 110), PortSide.bottom),
          block('d', Vec2(260, y), PortSide.top),
          barrier('gate', const Vec2(300, 200)),
        ],
        wires: [vertical, wire],
      );
      final after = checkedMove(project(before), const {'b': Vec2(500, 200)});
      final page = after.pages.single;
      final moved = page.wires.last;
      final path = checked(page, moved);
      expect(moved.waypoints, const [anchor]);
      expect(passes(path, anchor), isTrue);
      final crossing = checked(page, page.wires.first);
      expect(crossing, checked(before, vertical));

      double cost(List<Vec2> points) {
        var result = 30.0 * (points.length - 2);
        for (var i = 1; i < points.length; i++) {
          final p = points[i - 1], q = points[i];
          result += p.distanceTo(q);
          if (p.y == q.y &&
              passes(crossing, Vec2(260, p.y)) &&
              WireRouter.onSegment(p, q, Vec2(260, p.y)))
            result += 60;
        }
        return result;
      }

      final forced = wire.copyWith(
        waypoints: [
          anchor,
          const Vec2(240, 200),
          Vec2(240, otherLane),
          Vec2(320, otherLane),
          const Vec2(320, 200),
        ],
      );
      final other = checked(page.copyWith(wires: [vertical, forced]), forced);
      expect(cost(other), alternative);
      expect(cost(path), expected);
      expect(cost(path), lessThan(cost(other)));
    }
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

  test('a crossing can only extend an off-grid exit later in the order', () {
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
      expect(path, checked(s, old));
      expect(passes(crossing, point), isFalse);
      final reversed = after.copyWith(wires: after.wires.reversed.toList());
      final extended = checked(reversed, old);
      expect(passes(checked(reversed, reversed.wires.first), point), isTrue);
      expect(passes(extended, point), isTrue);
      expect(extended, isNot(contains(point)));
      expect(passes(extended, const Vec2(130, 206)), isTrue);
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

  test('a clear first wire spends no budget on a later detour', () {
    final s = sheet(
      [
        ...row(),
        barrier('wall', const Vec2(250, 200)),
        block('c', const Vec2(100, 400), PortSide.right),
        block('d', const Vec2(500, 400), PortSide.left),
      ],
      wires: [vertical, horizontal],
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
    final reversed = RoutingPreview(limit: 1);
    final second = reversed.forSheet(s.copyWith(wires: [horizontal, vertical]));
    expect(second.route(vertical).points, routing.route(vertical).points);
    expect(reversed.unverified, isTrue);
    expect(second.route(horizontal).unverified, isTrue);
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
      ...row(end: 900000),
      barrier('block', const Vec2(260, 200)),
    ]);
    final stored = s.copyWith(wires: [horizontal]);
    final preview = RoutingPreview().forSheet(stored).route(horizontal);
    expect(preview.unverified, isTrue);
    expect(preview.conflict, isNotNull);
    final route = SheetRouting(stored).route(horizontal);
    expect(route.unverified, isTrue);
    expect(route.points, isEmpty);
    expect(route.conflict, preview.conflict);
    final existing = project(stored);
    final issue = validateProject(
      existing,
    ).singleWhere((d) => d.code == 'route_unverified');
    expect(
      (issue.sheetId, issue.wireId, issue.position),
      (s.id, horizontal.id, route.conflict),
    );
    expect(issue.severity, DiagnosticSeverity.warning);
    expect(issue.text.render('cs'), contains('nepodařilo ověřit'));
    expect(issue.text.render('en'), contains('could not be verified'));
    final nets = ConnectivityIndex.build(existing);
    expect(nets.connected(nets.portNodes[a]!, nets.portNodes[b]!), isTrue);
    final engine = ProjectEngine(project(s));
    expect(
      () => engine.execute([Connect('sheet', from: a, to: b)]),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'route_unverified'),
      ),
    );
    expect(engine.canUndo, isFalse);
    expect(engine.project.revision, 0);
    expect(engine.project.pages.single.wires, isEmpty);
  });
}
