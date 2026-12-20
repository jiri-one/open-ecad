// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-analysis/tests/it/design_crate/routing.rs: fixed and moving pins.
// openecraft-api/src/builtin/drawing/tests.rs: three wired poles.
// openecraft-design/src/netlist/contacts/tests.rs: serialized directions.
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/src/mcp/schemas.dart' as mcp;
import 'package:test/test.dart';

import 'corner_insertion_test.dart' show connected;
import 'replay_test.dart' show replay;
import 'support.dart';
import 'wire_insertion_test.dart' show failsWith;

void main() {
  final command = MirrorDevices('s', ['q']);
  test('the same pin keeps its route while adjacent poles exchange places', () {
    final before = wiredPoles();
    final engine = ProjectEngine(before);
    final original = before.pages.single;
    final initial = SheetRouting(original);
    engine.execute([command]);
    final after = engine.project.pages.single;
    expect(after.toJson(), replay(before, [command]).pages.single.toJson());
    expect(engine.undoHistory, hasLength(1));
    expect(after.devices.first.mirrored, isTrue);
    final routing = SheetRouting(after);
    for (final (i, wire) in after.wires.indexed) {
      final old = original.wires[i];
      expect((wire.from, wire.to), (old.from, old.to));
      final route = routing.route(wire);
      expect(route.conflict, isNull);
      expect(route.points.first, Vec2(320 - 20.0 * i, 290));
      expect(route.points.last, Vec2(200 + 100.0 * i, 110));
      expect(connected(engine.project, old.from, old.to), isTrue);
      if (i == 1) {
        expect(wire, same(old));
        expect(route.points, initial.route(old).points);
      } else {
        expect(wire.waypoints.first.x, route.points.first.x);
      }
    }
    engine.undo();
    expect(engine.project.pages.single, same(original));
    engine.redo();
    expect(engine.project.pages.single.toJson(), after.toJson());
    engine.execute([command]);
    expect(engine.project.pages.single.toJson(), original.toJson());
  });

  for (final turn in [0.0, 90.0, 180.0, 270.0]) {
    for (final reverse in [false, true]) {
      test(
        'a lateral lead keeps its bend distance at $turn, reversed $reverse',
        () {
          const center = Vec2(300, 300);
          Vec2 at(double x, double y) => center + Vec2(x, y).rotated(turn);
          const source = TerminalRef(deviceId: 'q', portId: 'port');
          const target = TerminalRef(deviceId: 'b', portId: 'port');
          final points = [at(-100, 0), at(-100, 120)];
          final sheet = Sheet(
            id: 's',
            name: 'Wiring',
            number: '1',
            showFrame: false,
            devices: [
              block('q', center, PortSide.left).copyWith(rotation: turn),
              block('b', at(-100, 210), PortSide.top).copyWith(rotation: turn),
            ],
            wires: [
              Wire(
                id: 'lead',
                from: reverse ? target : source,
                to: reverse ? source : target,
                waypoints: reverse ? points.reversed.toList() : points,
              ),
            ],
          );
          final before = syntheticProject(
            id: 'p',
            name: 'Wiring',
            pages: [sheet],
          );
          final engine = ProjectEngine(before)..execute([command]);
          final once = engine.project.pages.single;
          final bends = once.wires.single.waypoints;
          final path = SheetRouting(once).route(once.wires.single);
          expect(reverse ? path.points.last : path.points.first, at(10, 0));
          expect(path.conflict, isNull);
          expect(reverse ? bends.reversed : bends, [at(100, 0), at(-100, 120)]);
          final reopened = EcadProject.fromJson(
            jsonDecode(jsonEncode(engine.project)),
          );
          final twice = ProjectEngine(reopened)..execute([command]);
          expect(twice.project.pages.single.toJson(), sheet.toJson());
        },
      );
    }
  }

  for (final reverse in [false, true]) {
    for (final turn in [0.0, 90.0, 180.0, 270.0]) {
      test(
        'manual bends survive two mirrors and reload, turn $turn, reversed $reverse',
        () {
          const center = Vec2(300, 300);
          Vec2 at(Vec2 p) => center + (p - center).rotated(turn);
          final q = block('q', center, PortSide.top);
          final spec = q.symbol as PortBlockSpec;
          final device = q.copyWith(
            rotation: turn,
            symbol: spec.copyWith(
              ports: [spec.ports.single.copyWith(fraction: .25)],
            ),
          );
          final peer = block(
            'b',
            at(const Vec2(400, 100)),
            PortSide.bottom,
          ).copyWith(rotation: turn);
          const start = TerminalRef(deviceId: 'q', portId: 'port');
          const end = TerminalRef(deviceId: 'b', portId: 'port');
          for (final bends in const [
            [Vec2(305, 200), Vec2(400, 200)],
            [Vec2(295, 245), Vec2(305, 200), Vec2(400, 200)],
            [Vec2(295, 200), Vec2(305, 200), Vec2(305, 160), Vec2(400, 160)],
            [
              Vec2(295, 290),
              Vec2(295, 266),
              Vec2(295, 240),
              Vec2(305, 240),
              Vec2(305, 170),
              Vec2(350, 170),
              Vec2(350, 140),
              Vec2(400, 140),
            ],
            [
              Vec2(295, 201.25),
              Vec2(340, 201.25),
              Vec2(340, 158.75),
              Vec2(400, 158.75),
            ],
            [Vec2(295, 220), Vec2(295, 220), Vec2(400, 220)],
          ]) {
            final wire = Wire(
              id: 'wire',
              from: reverse ? end : start,
              to: reverse ? start : end,
              waypoints: (reverse ? bends.reversed : bends).map(at).toList(),
            );
            final sheet = Sheet(
              id: 's',
              number: '1',
              name: 'Wiring',
              devices: [device, peer],
              wires: [wire],
            );
            final project = syntheticProject(
              id: 'p',
              name: 'Manual',
              pages: [sheet],
            );
            final once = ProjectEngine(project)..execute([command]);
            final changed = once.project.pages.single;
            final adjusted = changed.wires.single.waypoints;
            expect(adjusted, hasLength(bends.length));
            expect(
              reverse ? adjusted.last : adjusted.first,
              at(Vec2(305, bends.first.y)),
            );
            final loaded = EcadProject.fromJson(
              jsonDecode(jsonEncode(once.project)),
            );
            final twice = ProjectEngine(loaded)..execute([command]);
            final restored = twice.project.pages.single;
            expect(restored.toJson(), sheet.toJson());
            expect(
              SheetRouting(restored).route(restored.wires.single).points,
              SheetRouting(sheet).route(wire).points,
            );
          }
        },
      );
    }
  }

  for (final reverse in [false, true]) {
    test(
      'a bend on the future pin axis stays clear of a neighbour, reversed $reverse',
      () {
        final device = block('q', const Vec2(300, 300), PortSide.top);
        final spec = device.symbol as PortBlockSpec;
        const start = TerminalRef(deviceId: 'q', portId: 'port');
        const end = TerminalRef(deviceId: 'b', portId: 'port');
        for (final bends in const [
          [Vec2(310, 200), Vec2(400, 200)],
          [Vec2(290, 250), Vec2(310, 200), Vec2(400, 200)],
        ]) {
          final wire = Wire(
            id: 'wire',
            from: reverse ? end : start,
            to: reverse ? start : end,
            waypoints: reverse ? bends.reversed.toList() : bends,
          );
          final sheet = Sheet(
            id: 's',
            number: '1',
            name: 'Wiring',
            devices: [
              device.copyWith(
                symbol: spec.copyWith(
                  width: 40,
                  ports: [spec.ports.single.copyWith(fraction: .25)],
                ),
              ),
              block('b', const Vec2(400, 100), PortSide.bottom),
              block('obstacle', const Vec2(285, 200), PortSide.left),
            ],
            wires: [wire],
          );
          final project = syntheticProject(
            id: 'p',
            name: 'Manual',
            pages: [sheet],
          );
          final original = SheetRouting(sheet).route(wire);
          expect(original.conflict, isNull);
          final once = ProjectEngine(project)..execute([command]);
          final moved = once.project.pages.single;
          final changed = moved.wires.single;
          final route = SheetRouting(moved).route(changed);
          expect(
            reverse ? changed.toLeadLimit : changed.fromLeadLimit,
            bends.length - 2,
          );
          expect(reverse ? changed.fromLeadLimit : changed.toLeadLimit, isNull);
          expect(reverse ? changed.waypoints.reversed : changed.waypoints, [
            if (bends.length == 3) const Vec2(310, 250),
            const Vec2(310, 200),
            const Vec2(400, 200),
          ]);
          expect(route.conflict, isNull);
          expect(route.missedWaypoint, isNull);
          expect(
            reverse ? route.points.last : route.points.first,
            const Vec2(310, 290),
          );
          expect(connected(once.project, start, end), isTrue);
          final loaded = EcadProject.fromJson(
            jsonDecode(jsonEncode(once.project)),
          );
          final twice = ProjectEngine(loaded)..execute([command]);
          final restored = twice.project.pages.single;
          expect(restored.wires.single.waypoints, wire.waypoints);
          expect(
            SheetRouting(restored).route(restored.wires.single).points,
            original.points,
          );
          expect(jsonEncode(restored), jsonEncode(sheet));
        }
      },
    );
  }

  test(
    'the fixed waypoint must exist and is cleared by replacing the route',
    () {
      final wire = wiredPoles().pages.single.wires.first;
      for (final key in ['fromLeadLimit', 'toLeadLimit']) {
        for (final index in [-1, wire.waypoints.length, 1.5]) {
          expect(
            () => Wire.fromJson({...wire.toJson(), key: index}),
            failsWith('invalid_schema'),
          );
        }
      }
      final limited = wire.copyWith(fromLeadLimit: 0, toLeadLimit: 1);
      expect(Wire.fromJson(limited.toJson()).toJson(), limited.toJson());
      final edited = limited.copyWith(waypoints: const []);
      expect(edited.fromLeadLimit, isNull);
      expect(edited.toLeadLimit, isNull);
    },
  );

  test('fixed waypoints stay within the published sheet schema', () {
    final project = wiredPoles();
    final sheet = project.pages.single;
    final wire = sheet.wires.first.copyWith(fromLeadLimit: 0, toLeadLimit: 1);
    final limited = project.copyWith(
      pages: [
        sheet.copyWith(wires: [wire, ...sheet.wires.skip(1)]),
      ],
    );
    final dynamic page = ProjectReadTools(
      limited,
    ).call('get_sheet', {'sheetId': sheet.id});
    final dynamic descriptor = jsonDecode(
      jsonEncode(mcp.tools['get_sheet']!.toJson()),
    );
    final variants =
        descriptor['outputSchema']['oneOf'][0]['properties']['items']['items']['oneOf']
            as List;
    final schema = variants.singleWhere(
      (v) => v['properties']['type']['const'] == 'wire',
    );
    final row = (page['items'] as List)
        .cast<Map<String, Object?>>()
        .singleWhere((r) => r['id'] == wire.id);
    expect(row['fromLeadLimit'], 0);
    expect(row['toLeadLimit'], 1);
    expect((schema['properties'] as Map).keys, containsAll(row.keys));
  });

  test('a mirror cannot silently exchange automatic nets', () {
    final source = wiredPoles(automatic: true);
    final engine = ProjectEngine(source);
    expect(AutoConnect.wires(source.pages.single), hasLength(3));
    expect(
      () => engine.execute([command]),
      throwsA(
        isA<EcadException>().having(
          (e) => e.code,
          'code',
          anyOf('net_split', 'net_merge'),
        ),
      ),
    );
    expect(engine.project, same(source));
    expect(engine.canUndo, isFalse);
    expect(() => MirrorDevices('s', ['q', 'q']), failsWith('invalid_command'));
  });

  for (final mirrored in [false, true]) {
    for (final turns in [0, 1, 2, 3]) {
      test(
        'serialized pins and normals at turn $turns, mirrored $mirrored',
        () {
          final before = wiredPoles(anchored: false);
          final device = before.pages.single.devices.first;
          final angle = turns * 90.0;
          final result = replay(before, [
            UpdateDevice('s', device.copyWith(rotation: angle)),
            if (mirrored) command,
          ]);
          final loaded = EcadProject.fromJson(jsonDecode(jsonEncode(result)));
          final sheet = loaded.pages.single;
          final d = sheet.devices.first;
          expect(d.mirrored, mirrored);
          expect(d.symbol.toJson(), device.symbol.toJson());
          final ports = geometryFor(d).ports;
          for (final pin in ports) {
            Vec2 orient(Vec2 p) =>
                Vec2(mirrored ? -p.x : p.x, p.y).rotated(angle);
            final point = device.position + orient(pin.position);
            final terminal = WireRouter.terminal(d, pin.id)!;
            expect(terminal.point, point);
            expect(terminal.direction, orient(pin.direction!));
            expect(worldPortPosition(d, pin.id), point);
            expect(d.transform.toLocal(point), pin.position);
            expect(terminalIdFor(d, pin.id), terminalIdFor(device, pin.id));
          }
          for (final (i, wire) in sheet.wires.indexed) {
            expect(wire.from, TerminalRef(deviceId: 'q', portId: ports[i].id));
            expect(connected(loaded, wire.from, wire.to), isTrue);
            final path = SheetRouting(sheet).route(wire);
            expect(path.points.first, worldPortPosition(d, ports[i].id));
            expect(path.points.last, Vec2(200 + 100.0 * i, 110));
          }
          final geometry = TerminalSymbolGeometry(
            sides: PortSide.values,
            center: d.position,
            quarterTurns: turns,
            mirrored: mirrored,
          );
          for (final p in geometry.ports) {
            expect(p.key, p.localSide.name);
            expect(d.transform.localSide(p.side), p.localSide);
            expect(p.normal, sideDirection(p.side));
            expect(
              p.position,
              d.transform.toWorld(sideDirection(p.localSide) * 10),
            );
          }
        },
      );
    }
  }
}
