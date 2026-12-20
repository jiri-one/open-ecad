// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'autoconnect_test.dart' show a, b, block, project, sheet;
import 'drag_fixture.dart' show CountedWire;
import 'obstacle_routing_test.dart'
    show barrier, horizontal, vertical, row, passes;

List<Device> _crossing() => [
  ...row(y: 300, end: 650),
  block('c', const Vec2(450, 100), PortSide.bottom),
  block('d', const Vec2(450, 500), PortSide.top),
];

void main() {
  test(
    'a sheet-sized search verifies a long detour on connect and release',
    () {
      final wire = horizontal.copyWith(waypoints: const [Vec2(200, 600)]);
      final wall = barrier('wall', const Vec2(1000, 600), height: 700);
      final devices = row(y: 600, end: 1600);
      final page = sheet(
        [...devices, wall],
        wires: [wire],
      ).copyWith(width: 1700, height: 1300);
      final route = SheetRouting(page).route(wire);
      expect(route.unverified, isFalse);
      expect(route.conflict, isNull);
      expect(passes(route.points, wire.waypoints.single), isTrue);
      expect(route.points.any((p) => p.y <= 250 || p.y >= 950), isTrue);
      expect(
        validateProject(project(page)).where((d) => d.wireId == wire.id),
        isEmpty,
      );
      final created = ProjectEngine(project(page.copyWith(wires: [])))
        ..execute([Connect(page.id, from: a, to: b, via: wire.waypoints)]);
      final saved = created.project.pages.single;
      expect(
        SheetRouting(saved).route(saved.wires.single).points,
        route.points,
      );
      final clear = page.copyWith(
        devices: [...devices, wall.copyWith(position: const Vec2(1000, 1150))],
      );
      final engine = ProjectEngine(project(clear));
      final positions = {'wall': wall.position};
      expect(MovePreview(clear, positions).unverified, isTrue);
      final preview = SchematicPreview(engine.project, page.id, [
        UpdateSheet(moveSchematicSelection(clear, positions)),
      ]);
      expect(preview.state, PreviewState.unverified);
      preview.commit(engine);
      expect(
        SheetRouting(engine.project.pages.single).route(wire).points,
        route.points,
      );
    },
  );

  test('repairing an earlier track takes priority over a later bend', () {
    final first = horizontal.copyWith(
      waypoints: const [Vec2(450, 380), Vec2(170, 260)],
    );
    final last = vertical.copyWith(waypoints: const [Vec2(400, 380)]);
    final page = sheet(_crossing(), wires: [first, last]);
    final routing = SheetRouting(page);
    final later = routing.route(last);
    final earlier = routing.route(first);
    expect(earlier.conflict, isNull);
    expect(
      earlier.points,
      SheetRouting(
        page.copyWith(devices: page.devices.take(2).toList(), wires: [first]),
      ).route(first).points,
    );
    expect(earlier.selfOverlap, isNull);
    expect(later.conflict, isNull);
    expect(passes(later.points, last.waypoints.single), isTrue);
    expect(later.points, isNot(contains(first.waypoints.first)));
  });

  test('a mandatory point on a foreign bend is conclusively blocked', () {
    const bend = Vec2(320, 300);
    final track = horizontal.copyWith(
      waypoints: const [bend, Vec2(320, 390), Vec2(530, 390), Vec2(530, 300)],
    );
    final forced = vertical.copyWith(waypoints: const [bend]);
    final page = sheet(_crossing(), wires: [track, forced]);
    final routing = SheetRouting(page);
    expect(routing.route(track).points, contains(bend));
    final route = routing.route(forced);
    expect(route.unverified, isFalse);
    expect(route.problem?.code, 'no_route');
    expect(
      validateProject(
        project(page),
      ).where((d) => d.wireId == forced.id).map((d) => d.code),
      contains('no_route'),
    );
  });

  test('the exit from a crossing can turn along an off-grid outline', () {
    final rail = horizontal.copyWith(
      waypoints: const [Vec2(500, 250), Vec2(450, 340), Vec2(370, 220)],
    );
    final drop = vertical.copyWith(waypoints: const [Vec2(380, 240)]);
    final original = sheet(
      [
        ..._crossing(),
        barrier('moving', const Vec2(410, 340), width: 30, height: 50),
        barrier('fixed', const Vec2(550, 240), width: 50, height: 40),
      ],
      wires: [rail, drop],
    );
    const positions = {'moving': Vec2(380, 270)};
    final engine = ProjectEngine(project(original));
    final live = MovePreview(original, positions);
    final preview = SchematicPreview(engine.project, original.id, [
      UpdateSheet(moveSchematicSelection(original, positions)),
    ]);
    preview.commit(engine);
    final page = engine.project.pages.single;
    final routing = SheetRouting(page);
    final route = routing.route(drop);
    expect(route.conflict, isNull);
    expect(route.unverified, isFalse);
    expect(route.points, contains(const Vec2(380, 245)));
    expect(passes(route.points, drop.waypoints.single), isTrue);
    expect(
      routing.route(rail).points,
      SheetRouting(
        page.copyWith(
          devices:
              page.devices.where((d) => d.id != "c" && d.id != "d").toList(),
          wires: [rail],
        ),
      ).route(rail).points,
    );
    expect(live.problem, isNull);
    expect(live.unverified, isFalse);
    expect(live.routes[drop]!.points, route.points);
    expect(preview.state, PreviewState.proposed);
    expect(preview.routes[drop]!.points, route.points);
  });

  test(
    'connection preview reuses distant repairs without reading their wires',
    () {
      final devices = [...row(), barrier('block', const Vec2(250, 200))];
      final wires = <CountedWire>[];
      for (var i = 0; i < 12; i++) {
        final x = 700.0 + 500 * (i % 6);
        final y = 2000.0 + 300 * (i ~/ 6);
        devices.add(block('a$i', Vec2(x + 100, y), PortSide.right));
        devices.add(block('b$i', Vec2(x + 500, y), PortSide.left));
        wires.add(
          CountedWire(
            id: 'distant$i',
            from: TerminalRef(deviceId: 'a$i', portId: 'port'),
            to: TerminalRef(deviceId: 'b$i', portId: 'port'),
            waypoints: [
              Vec2(x + 300, y),
              Vec2(x + 300, y + 100),
              Vec2(x + 250, y + 100),
              Vec2(x + 250, y),
              Vec2(x + 400, y),
            ],
          ),
        );
      }
      final page = sheet(
        devices,
        wires: wires,
      ).copyWith(width: 3800, height: 3200);
      SheetRouting(page).prepareMovePreview();
      for (final w in wires) {
        w.reads = 0;
        w.endpointReads = 0;
      }
      const via = [Vec2(200, 200), Vec2(300, 200)];
      final preview = SheetRouting.previewConnection(
        page,
        a,
        const Vec2(490, 200),
        to: b,
        via: via,
      );
      expect(preview.unverified, isFalse);
      expect(preview.conflict, isNull);
      expect(wires.map((w) => w.reads), everyElement(0));
      expect(wires.map((w) => w.endpointReads), everyElement(0));
      final wire = horizontal.copyWith(waypoints: via);
      final saved = page.copyWith(wires: [...wires, wire]);
      expect(preview.points, SheetRouting(saved).route(wire).points);
      expect(preview.points, hasLength(6));
    },
  );
}
