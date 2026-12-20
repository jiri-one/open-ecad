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

Sheet _enclosed() {
  final wires = <CountedWire>[];
  final devices = [
    ...row(),
    barrier('near', const Vec2(250, 200)),
    barrier('left', const Vec2(3910, 2550), height: 280),
    barrier('right', const Vec2(4120, 2550), height: 280),
    barrier('top', const Vec2(4015, 2410), width: 230),
    barrier('bottom', const Vec2(4015, 2690), width: 230),
  ];
  for (var i = 0; i < 3; i++) {
    final y = 2470.0 + 85 * i;
    devices.addAll([
      block('source$i', Vec2(3700, y), PortSide.right),
      block('target$i', Vec2(4030, y), PortSide.left),
    ]);
    wires.add(
      CountedWire(
        id: 'blocked$i',
        from: TerminalRef(deviceId: 'source$i', portId: 'port'),
        to: TerminalRef(deviceId: 'target$i', portId: 'port'),
        waypoints: [Vec2(3800, y)],
      ),
    );
  }
  return sheet(devices, wires: wires).copyWith(width: 4200, height: 2700);
}

Sheet _seam({required bool pin}) {
  final template = _enclosed();
  return template.copyWith(
    devices: [
      for (final d in template.devices)
        if (d.id == 'left')
          d.copyWith(
            position: const Vec2(3910, 2560),
            mode: pin ? OccurrenceMode.wiring : OccurrenceMode.reference,
          )
        else
          d,
    ],
  );
}

void main() {
  test('preferring an unobstructed elbow preserves the grid budget', () {
    for (final (count, steps) in [(24, 129), (50, 259)]) {
      final wire = horizontal.copyWith(
        waypoints: [
          for (var i = 0; i < count; i++)
            Vec2(150 + i * 20.0, i.isOdd ? 120 : 100),
        ],
      );
      final page = sheet(
        [
          ...row(y: 100, end: 180 + count * 20.0),
          block('wall', const Vec2(135, 100), PortSide.bottom),
        ],
        wires: [wire],
      );
      WireRoute route(int limit) =>
          RoutingPreview(limit: limit).forSheet(page).route(wire);
      expect(route(steps - 1).unverified, isTrue);
      final preview = route(steps);
      expect(preview.problem, isNull);
      expect(preview.points, SheetRouting(page).route(wire).points);
    }
  });

  test('a distant reserved bend rejects an anchor before the first window', () {
    const turn = Vec2(3900, 2500);
    final first = vertical.copyWith(waypoints: const [turn]);
    final last = horizontal.copyWith(waypoints: const [turn]);
    final page = sheet(
      [
        block('c', const Vec2(3600, 2500), PortSide.right),
        block('d', const Vec2(3900, 2650), PortSide.top),
        block('a', const Vec2(100, 100), PortSide.right),
        block('b', const Vec2(4100, 2500), PortSide.left),
      ],
      wires: [first, last],
    ).copyWith(width: 4200, height: 2700);
    final preview = RoutingPreview(limit: 4);
    final plan = preview.forSheet(page);
    expect(plan.route(first).points, contains(turn));
    expect(plan.route(last).problem?.code, 'no_route');
    expect(preview.unverified, isFalse);
    final engine = ProjectEngine(project(page.copyWith(wires: [first])));
    expect(
      () => engine.execute([
        Connect(page.id, from: a, to: b, via: last.waypoints),
      ]),
      throwsA(isA<EcadException>().having((e) => e.code, 'code', 'no_route')),
    );
    expect(engine.canUndo, isFalse);
  });

  test(
    'a pin seals the only shared outline before exploring the enclosure',
    () {
      final page = _seam(pin: true);
      final preview = RoutingPreview(limit: 24);
      final plan = preview.forSheet(page);
      for (final wire in page.wires) {
        expect(plan.route(wire).problem?.code, 'no_route');
      }
      expect(preview.unverified, isFalse);
    },
  );

  test(
    'the first reservation closes the only shared outline for all later wires',
    () {
      final page = _seam(pin: false);
      final preview = RoutingPreview(limit: 4096);
      final plan = preview.forSheet(page);
      final path = plan.route(page.wires.first);
      expect(path.problem, isNull);
      expect(passes(path.points, const Vec2(3910, 2420)), isTrue);
      for (final wire in page.wires.skip(1)) {
        expect(plan.route(wire).problem?.code, 'no_route');
      }
      expect(preview.unverified, isFalse);
      final finalPlan = SheetRouting(page);
      expect(finalPlan.route(page.wires.first).points, path.points);
      expect(finalPlan.route(page.wires.last).problem?.code, 'no_route');
    },
  );

  test('a terminal at the entrance blocks the entire shared outline', () {
    final original = _seam(pin: false);
    final page = original.copyWith(
      devices: [
        for (final d in original.devices)
          if (d.id == 'top')
            d.copyWith(
              position: const Vec2(4010, 2410),
              mode: OccurrenceMode.wiring,
              symbol: PortBlockSpec(
                width: 240,
                height: 20,
                ports: const [
                  BlockPort(
                    id: 'port',
                    terminalId: 'terminal_top',
                    side: PortSide.bottom,
                    fraction: 1 / 24,
                  ),
                ],
              ),
            )
          else
            d,
      ],
    );
    final path = RoutingPreview(
      limit: 24,
    ).forSheet(page).route(page.wires.first);
    expect(path.problem?.code, 'no_route');
  });

  test('closing one outline leaves a second exit available', () {
    final original = _seam(pin: true);
    final page = original.copyWith(
      devices: [
        for (final d in original.devices)
          if (d.id == 'right')
            d.copyWith(position: const Vec2(4120, 2560))
          else
            d,
      ],
    );
    final path = SheetRouting(page).route(page.wires.first);
    expect(path.problem, isNull);
    expect(passes(path.points, const Vec2(4120, 2420)), isTrue);
  });

  test('the rotated off-grid outline is free until its port closes it', () {
    Vec2 rotate(Vec2 p) => Vec2(3005 - p.y, p.x - 3500);
    for (final pin in [false, true]) {
      final original = _seam(pin: pin);
      final wire = original.wires.first;
      final moved = wire.copyWith(
        waypoints: wire.waypoints.map(rotate).toList(),
      );
      final rotated = original.copyWith(
        devices: [
          for (final d in original.devices)
            if (d.position.x > 3500)
              d.copyWith(position: rotate(d.position), rotation: 90),
        ],
        wires: [moved],
      );
      final plan = RoutingPreview(limit: pin ? 24 : 4096);
      final path = plan.forSheet(rotated).route(moved);
      expect(path.unverified, isFalse);
      if (pin) {
        expect(path.problem?.code, 'no_route');
      } else {
        expect(path.problem, isNull);
        expect(passes(path.points, rotate(const Vec2(3910, 2420))), isTrue);
      }
    }
  });

  test('a bounded search without proof leaves the connection unverified', () {
    final page = sheet(
      [
        ...row(y: 1300, end: 3900),
        barrier('wall', const Vec2(2050, 1300), height: 4000),
      ],
      wires: [horizontal],
    ).copyWith(width: 4200, height: 2700);
    final route = SheetRouting(page).route(horizontal);
    expect(route.problem?.code, 'route_unverified');
    expect(route.points, isEmpty);
    final preview = RoutingPreview(limit: 10320);
    expect(preview.forSheet(page).route(horizontal).unverified, isTrue);
    final engine = ProjectEngine(project(page.copyWith(wires: [])));
    expect(
      () => engine.execute([Connect(page.id, from: a, to: b)]),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'route_unverified'),
      ),
    );
    expect(engine.canUndo, isFalse);
  });

  test('a detour between rows leaves the next terminal lead free', () {
    final devices = [
      for (var i = 0; i < 6; i++)
        createTerminalComponent(
          componentId: 'component$i',
          deviceId: 'terminal$i',
          stripId: 'strip',
          number: '${i + 1}',
          position: Vec2(40.0 + i % 3 * 130, 150.0 + i ~/ 3 * 80),
        ).device,
    ];
    final wires = [
      for (var i = 0; i < 5; i++)
        Wire(
          id: 'link$i',
          from: TerminalRef(deviceId: 'terminal$i', portId: 'bottom'),
          to: TerminalRef(deviceId: 'terminal${i + 1}', portId: 'top'),
          waypoints: i == 0 ? const [Vec2(40, 200)] : const [],
        ),
    ];
    final plan = SheetRouting(sheet(devices, wires: wires));
    for (final wire in wires) {
      expect(plan.route(wire).problem, isNull, reason: wire.id);
    }
    expect(plan.route(wires[2]).points, isNot(contains(const Vec2(300, 210))));
  });

  test(
    'a longer detour continues from the first window without spending its steps twice',
    () {
      final page = sheet(
        [
          ...row(y: 300, end: 550),
          barrier('wall', const Vec2(300, 300), height: 100),
        ],
        wires: [horizontal],
      );
      final preview = RoutingPreview(
        limit: 900,
      ).forSheet(page).route(horizontal);
      expect(preview.problem, isNull);
      expect(preview.points, SheetRouting(page).route(horizontal).points);
    },
  );

  test('a shared outline opens the enclosure even between grid lines', () {
    final closed = _enclosed();
    final page = closed.copyWith(
      devices: [
        for (final d in closed.devices)
          if (d.id == 'top')
            d.copyWith(position: const Vec2(4015, 2395))
          else if (d.id == 'left' || d.id == 'right')
            d.copyWith(position: Vec2(d.position.x, 2545))
          else
            d,
      ],
    );
    final path = SheetRouting(page).route(page.wires.first);
    expect(path.problem, isNull);
    expect(path.points.any((p) => p.y == 2405), isTrue);
  });

  test('a waypoint cannot use a crossing with both axes occupied', () {
    final first = horizontal.copyWith(
      waypoints: const [
        Vec2(520, 300),
        Vec2(520, 240),
        Vec2(450, 240),
        Vec2(450, 360),
        Vec2(580, 360),
        Vec2(580, 300),
      ],
    );
    const at = Vec2(450, 300);
    final second = vertical.copyWith(waypoints: const [at]);
    final page = sheet(_crossing(), wires: [first, second]);
    final plan = SheetRouting(page);
    expect(plan.route(first).problem, isNull);
    expect(plan.route(first).points, isNot(contains(at)));
    expect(plan.route(second).problem?.code, 'no_route');
  });

  test(
    'a failed diagnostic path is not a reservation even if it crosses a new wire',
    () {
      final source = _enclosed();
      final other = source.wires.first;
      final distant = CountedWire(
        id: other.id,
        from: other.from,
        to: other.to,
        waypoints: const [Vec2(250, 200)],
      );
      final page = source.copyWith(wires: [distant]);
      final routing = SheetRouting(page)..prepareMovePreview();
      expect(routing.route(distant).problem?.code, 'no_route');
      distant.reads = distant.endpointReads = 0;
      final preview = SheetRouting.previewConnection(
        page,
        a,
        const Vec2(490, 200),
        to: b,
      );
      expect(preview.problem, isNull);
      expect(distant.endpointReads, 0);
      expect(distant.reads, 0);
    },
  );

  test('a sealed enclosure is conclusive within a small shared budget', () {
    final page = _enclosed();
    final preview = RoutingPreview(limit: 120);
    final plan = preview.forSheet(page);
    for (final wire in page.wires) {
      final route = plan.route(wire);
      expect(route.problem?.code, 'no_route');
      expect(route.unverified, isFalse);
    }
    expect(preview.unverified, isFalse);
  });

  test(
    'an earlier detour owns its anchor before a later repair on Connect',
    () {
      final first = vertical.copyWith(waypoints: const [Vec2(450, 300)]);
      final page = sheet(
        [..._crossing(), barrier('block', const Vec2(450, 200))],
        wires: [first],
      );
      final before = SheetRouting(page).route(first);
      expect(before.problem, isNull);
      const via = [Vec2(450, 380), Vec2(170, 260)];
      final preview = SheetRouting.previewConnection(
        page,
        a,
        const Vec2(640, 300),
        to: b,
        via: via,
      );
      final engine = ProjectEngine(project(page))..execute([
        Connect(page.id, from: a, to: b, via: via, wireId: horizontal.id),
      ]);
      final saved = engine.project.pages.single;
      final plan = SheetRouting(saved);
      final second = plan.route(saved.wires.last);
      expect(plan.route(first).problem, isNull);
      expect(passes(plan.route(first).points, first.waypoints.single), isTrue);
      expect(second.problem, isNull);
      if (!preview.unverified) expect(second.points, preview.points);
      expect(passes(second.points, via.first), isTrue);
      expect(passes(second.points, via.last), isTrue);
    },
  );

  test('a new wire must wait for a displaced automatic crossing to settle', () {
    final first = horizontal.copyWith(
      waypoints: const [
        Vec2(380, 340),
        Vec2(590, 210),
        Vec2(160, 240),
        Vec2(510, 380),
        Vec2(160, 300),
        Vec2(490, 390),
      ],
    );
    final page = sheet(
      [
        ..._crossing(),
        barrier('one', const Vec2(280, 230), width: 30, height: 30),
        barrier('two', const Vec2(290, 340), width: 30, height: 30),
        barrier('three', const Vec2(170, 390), width: 30, height: 30),
        barrier('four', const Vec2(290, 370), height: 50),
        barrier('five', const Vec2(530, 280), width: 30, height: 40),
      ],
      wires: [first],
    );
    final added = vertical.copyWith(waypoints: const [Vec2(380, 260)]);
    final preview = SheetRouting.previewConnection(
      page,
      added.from,
      const Vec2(450, 490),
      to: added.to,
      via: added.waypoints,
    );
    final finalSheet = page.copyWith(wires: [first, added]);
    final confirmed = SheetRouting(finalSheet).route(added);
    expect(confirmed.problem, isNull);
    expect(preview.unverified, isTrue);
    expect(confirmed.points, isNot(preview.points));
  });

  test('a new connection ignores every distant failed search', () {
    final page = _enclosed();
    final distant = page.wires.cast<CountedWire>();
    final initial = SheetRouting(page)..prepareMovePreview();
    for (final wire in distant) {
      expect(initial.route(wire).problem, isNotNull);
      wire.reads = wire.endpointReads = 0;
    }
    const via = [Vec2(200, 200), Vec2(300, 200)];
    final preview = SheetRouting.previewConnection(
      page,
      a,
      const Vec2(490, 200),
      to: b,
      via: via,
    );
    expect(preview.problem, isNull);
    expect(distant.map((w) => w.endpointReads), everyElement(0));
    expect(distant.map((w) => w.reads), everyElement(0));
    final wire = horizontal.copyWith(waypoints: via);
    final saved = page.copyWith(wires: [...distant, wire]);
    expect(preview.points, SheetRouting(saved).route(wire).points);
  });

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
      final bounded = RoutingPreview(limit: 3000).forSheet(page).route(wire);
      expect(bounded.unverified, isFalse);
      expect(bounded.points, route.points);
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
