// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-analysis/tests/it/design_crate/routing.rs: fixed and moving pins.
// openecraft-api/src/builtin/drawing/tests.rs: three wired poles.
// openecraft-design/src/netlist/contacts/tests.rs: serialized directions.
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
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
