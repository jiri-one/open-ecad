// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-analysis/tests/it/design_crate/routing.rs: moved and placed
// symbols, split anchors, crossings, extra poles and branches.
// openecraft-api/src/builtin/drawing/tests.rs: one cut and two wire ends.
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'corner_insertion_test.dart' show connected;
import 'replay_test.dart' show replay;
import 'support.dart';
import 'wire_insertion_test.dart' show failsWith;

const _a = TerminalRef(deviceId: 'a', portId: 'port');
const _b = TerminalRef(deviceId: 'b', portId: 'port');
const _input = TerminalRef(deviceId: 'f', portId: 'in');
const _output = TerminalRef(deviceId: 'f', portId: 'out');
const _position = Vec2(300, 240);

EcadProject _run({
  bool vertical = false,
  bool automatic = false,
  bool reverse = false,
  bool existing = true,
  List<Device> extra = const [],
  List<Wire> wires = const [],
}) {
  Vec2 at(double n) => vertical ? Vec2(240, n) : Vec2(n, 240);
  final sheet = Sheet(
    id: 's',
    number: '1',
    name: 'Wiring',
    devices: [
      block(
        reverse ? 'b' : 'a',
        at(120),
        vertical ? PortSide.bottom : PortSide.right,
      ),
      block(
        reverse ? 'a' : 'b',
        at(480),
        vertical ? PortSide.top : PortSide.left,
      ),
      if (existing)
        syntheticDevice(
          id: 'f',
          kind: DeviceKind.fuse,
          position: vertical ? const Vec2(510, 300) : const Vec2(300, 450),
          rotation: vertical ? (reverse ? 180 : 0) : (reverse ? 90 : 270),
        ),
      ...extra,
    ],
    wires: [
      if (!automatic)
        Wire(
          id: 'run',
          from: _a,
          to: _b,
          waypoints: [at(reverse ? 400 : 200), at(reverse ? 200 : 400)],
        ),
      ...wires,
    ],
  );
  return syntheticProject(id: 'p', name: 'Wiring', pages: [sheet]);
}

MoveIntoWire _move(EcadProject project, [Vec2 position = _position]) =>
    MoveIntoWire(WireInsertion.moveTarget(project, 's', 'f', position)!);

void main() {
  test(
    'consent to a rotated split binds the orientation and both sections',
    () {
      final base = _run();
      final sheet = base.pages.single;
      const move = {'f': _position};
      final preview = MovePreview(
        sheet,
        move,
        quarterTurns: 2,
        offerInsertion: true,
      );
      final target =
          WireInsertion.moveTarget(base, 's', 'f', _position, quarterTurns: 2)!;
      final command = MoveIntoWire(target);
      expect(preview.problem, isNull);
      expect(
        preview.insertion!.first.to,
        TerminalRef(deviceId: 'f', portId: target.entryPort),
      );
      final result = replay(base, [command]).pages.single;
      expect(result.deviceById('f')!.rotation, 90);
      expect(result.wires.map((w) => w.id), [
        command.firstWireId,
        command.secondWireId,
      ]);
      for (final (index, wire) in result.wires.indexed) {
        final desired = preview.routes.entries.elementAt(index);
        expect((wire.from, wire.to), (desired.key.from, desired.key.to));
        expect(wire.waypoints, desired.key.waypoints);
        expect(SheetRouting(result).route(wire).points, desired.value.points);
      }
      final altered = command.toJson()..['quarterTurns'] = 0;
      final engine = ProjectEngine(base);
      expect(
        () => engine.execute(decodeCommands(jsonDecode(jsonEncode([altered])))),
        failsWith('stale_wire_cut'),
      );
      expect(engine.project, same(base));
      expect(engine.canUndo, isFalse);
    },
  );

  test('a split cannot keep a blocked route to the moved device', () {
    final engine = ProjectEngine(blockedAttachmentProject());
    final before = engine.project;
    final sheet = before.pages.single;
    expect(SheetRouting(sheet).route(sheet.wires.last).conflict, isNotNull);
    final local = MovePreview(sheet, const {
      'f': _position,
    }, offerInsertion: true);
    final full = SchematicPreview(before, 's', [_move(before)]);
    expect(local.insertion, isNotNull);
    expect(local.unverified, isFalse);
    expect(full.problem?.code, 'no_route');
    expect(local.problem?.code, full.problem?.code);
    expect(() => full.commit(engine), failsWith('no_route'));
    expect(engine.project, same(before));
    expect(engine.canUndo, isFalse);
  });

  for (final existing in [false, true]) {
    test(
      'an anchored detour keeps both arms on insertion, existing $existing',
      () {
        const start = TerminalRef(deviceId: 'a', portId: 'bottom');
        const end = TerminalRef(deviceId: 'b', portId: 'top');
        const position = Vec2(230, 200);
        final run = Wire(
          id: 'run',
          from: start,
          to: end,
          waypoints: const [Vec2(100, 200), Vec2(300, 200)],
        );
        final blocked = Wire(
          id: 'blocked',
          from: const TerminalRef(deviceId: 'c', portId: 'bottom'),
          to: const TerminalRef(deviceId: 'd', portId: 'top'),
          waypoints: const [Vec2(500, 200)],
        );
        final base = terminalProject(
          const {
            'a': Vec2(100, 100),
            'b': Vec2(300, 300),
            'obstacle': Vec2(150, 200),
            'c': Vec2(500, 100),
            'd': Vec2(500, 300),
            'wall': Vec2(500, 200),
          },
          wires: [run, blocked],
        );
        final fuse = syntheticDevice(
          id: 'f',
          kind: DeviceKind.fuse,
          position: position,
          rotation: 270,
        );
        final before =
            existing
                ? replay(base, [
                  AddComponent(syntheticComponent(fuse)),
                  AddDevice(
                    'sheet',
                    fuse.copyWith(position: const Vec2(230, 400)),
                  ),
                ])
                : base;
        final sheet = before.pages.single;
        final conflict = SheetRouting(sheet).route(blocked).conflict;
        expect(conflict, isNotNull);
        final local =
            existing
                ? MovePreview(sheet, const {
                  'f': position,
                }, offerInsertion: true)
                : MovePreview.place(sheet, fuse);
        expect(local.unverified, isFalse);
        expect(local.problem, isNull);
        expect(local.removed.single.id, run.id);
        expect(local.added, hasLength(2));
        final cut = local.insertion!;
        expect(cut.first.waypoints, const [
          Vec2(100, 200),
          Vec2(100, 220),
          Vec2(160, 220),
          Vec2(160, 200),
        ]);
        expect(cut.second.waypoints, const [Vec2(300, 200)]);
        final commands = <EcadCommand>[
          if (existing)
            MoveIntoWire(
              WireInsertion.moveTarget(before, sheet.id, 'f', position)!,
            )
          else ...[
            AddComponent(syntheticComponent(fuse)),
            InsertIntoWire(sheet.id, from: start, to: end, device: fuse),
          ],
        ];
        final preview = SchematicPreview(before, sheet.id, commands);
        expect(preview.state, PreviewState.proposed);
        final engine = ProjectEngine(before);
        preview.commit(engine);
        final after = engine.project.pages.single;
        final saved = SheetRouting(after);
        final retained = after.wires.singleWhere((w) => w.id == blocked.id);
        expect(retained.toJson(), blocked.toJson());
        expect(saved.route(retained).conflict, conflict);
        expect(connected(engine.project, start, _input), isTrue);
        expect(connected(engine.project, _output, end), isTrue);
        expect(connected(engine.project, start, end), isFalse);
        for (final arm in [cut.first, cut.second]) {
          final wire = after.wires.singleWhere(
            (w) => w.joins(arm.from, arm.to),
          );
          final confirmed = preview.routes.entries.singleWhere(
            (e) => e.key.id == wire.id,
          );
          expect(confirmed.key.toJson(), wire.toJson());
          expect(wire.toJson(), arm.copyWith(id: wire.id).toJson());
          final route = saved.route(wire);
          expect(route.unverified, isFalse);
          expect(route.conflict, isNull);
          expect(route.selfOverlap, isNull);
          expect(route.points, local.routes[arm]!.points);
          expect(route.points, confirmed.value.points);
        }
      },
    );

    for (final automatic in [false, true]) {
      test(
        'local split matches both saved routes, existing $existing, automatic $automatic',
        () {
          final before = _run(
            existing: existing,
            automatic: automatic,
            extra: [
              block('remote1', const Vec2(1300, 670), PortSide.right),
              block('remote2', const Vec2(1600, 670), PortSide.left),
            ],
          );
          final sheet = before.pages.single;
          final device = syntheticDevice(
            id: 'f',
            kind: DeviceKind.fuse,
            position: _position,
            rotation: 270,
          );
          final local =
              existing
                  ? MovePreview(sheet, const {
                    'f': _position,
                  }, offerInsertion: true)
                  : MovePreview.place(sheet, device);
          expect(local.problem, isNull);
          expect(local.insertion, isNotNull);
          expect(local.added, hasLength(2));
          expect(local.removed.single.joins(_a, _b), isTrue);
          expect(local.changedRoutes.length, 2);
          final after =
              replay(before, [
                if (existing)
                  _move(before)
                else ...[
                  AddComponent(syntheticComponent(device)),
                  InsertIntoWire('s', from: _a, to: _b, device: device),
                ],
              ]).pages.single;
          final wires = AutoConnect.wires(after);
          expect(local.routes, hasLength(wires.length));
          for (final entry in local.routes.entries) {
            final wire = wires.singleWhere(
              (w) => w.joins(entry.key.from, entry.key.to),
            );
            expect(entry.key.waypoints, wire.waypoints);
            expect(entry.value.points, SheetRouting(after).route(wire).points);
          }
        },
      );
    }
  }
  for (final vertical in [false, true]) {
    for (final automatic in [false, true]) {
      for (final reverse in [false, true]) {
        final orientation = vertical ? 'vertical' : 'horizontal';
        final kind = automatic ? 'automatic' : 'manual';
        test('move onto a $orientation $kind run, reversed $reverse', () {
          final base = _run(
            vertical: vertical,
            automatic: automatic,
            reverse: reverse,
          );
          final original = base.pages.single.deviceById('f')!;
          final point = vertical ? const Vec2(240, 300) : _position;
          final command = _move(base, point);
          final engine = ProjectEngine(base);
          expect(engine.canUndo, isFalse);
          expect(connected(base, _a, _b), isTrue);
          final preview = replay(base, [command]);
          engine.execute([command]);
          final result = engine.project;
          expect(result.toJson(), preview.toJson());
          final sheet = result.pages.single;
          expect(
            sheet.devices.map((d) => d.id),
            base.pages.single.devices.map((d) => d.id),
          );
          expect(
            sheet.deviceById('f')!.toJson(),
            original.copyWith(position: point).toJson(),
          );
          expect(sheet.wires, hasLength(automatic ? 0 : 2));
          final wires = AutoConnect.wires(sheet);
          expect(wires, hasLength(2));
          expect(wires.any((w) => w.joins(_a, _input)), isTrue);
          expect(wires.any((w) => w.joins(_b, _output)), isTrue);
          expect(connected(result, _a, _b), isFalse);
          expect(connected(result, _input, _output), isFalse);
          if (!automatic) {
            expect(wires.map((w) => w.id), [
              command.firstWireId,
              command.secondWireId,
            ]);
            expect(
              wires.map((w) => w.waypoints.single),
              base.pages.single.wires.single.waypoints,
            );
          }
          final opened = EcadProject.fromJson(jsonDecode(jsonEncode(result)));
          expect(connected(opened, _a, _input), isTrue);
          expect(connected(opened, _b, _output), isTrue);
          expect(WireInsertion.moveTarget(result, 's', 'f', point), isNull);
          expect(() => engine.execute([command]), failsWith('stale_revision'));
          expect(engine.project, same(result));
          expect(engine.undo(), isTrue);
          expect(engine.project.pages.single, same(base.pages.single));
          expect(engine.canUndo, isFalse);
          expect(() => engine.execute([command]), failsWith('stale_revision'));
          expect(engine.redo(), isTrue);
          expect(engine.project.pages.single.toJson(), sheet.toJson());
        });
      }
    }
  }

  test('a new fuse and a moved fuse have identical branch ends', () {
    final base = _run(existing: false);
    final seed = _run().pages.single
        .deviceById('f')!
        .copyWith(position: _position);
    final result = replay(base, [
      AddComponent(syntheticComponent(seed)),
      InsertIntoWire('s', from: _a, to: _b, device: seed),
    ]);
    final existing = _run();
    final moved = replay(existing, [_move(existing)]);
    final halves = result.pages.single.wires;
    expect(
      moved.pages.single.wires.map((w) => (w.from, w.to)),
      halves.map((w) => (w.from, w.to)),
    );
    expect(halves, hasLength(2));
    expect(halves.first.joins(_a, _input), isTrue);
    expect(halves.last.joins(_output, _b), isTrue);
    expect(connected(result, _a, _b), isFalse);
  });

  test('moving along the same segment needs fresh consent', () {
    final base = _run();
    final target = _move(base).target;
    final nearby = _move(base, const Vec2(310, 240)).target;
    expect(nearby.segment, target.segment);
    expect(target.matches(nearby), isFalse);
    expect(target.matches(null), isFalse);
    expect(target.matches(_move(base).target), isTrue);
  });

  test('consent survives serialization only for the confirmed snapshot', () {
    final source = _run();
    final first = ProjectEngine(source)..execute([const RenameProject('A')]);
    final other = ProjectEngine(source)..execute([
      MoveDevices('s', const {'f': Vec2(310, 450)}),
    ]);
    final cut = _move(first.project);
    final saved = EcadCommand.fromJson(jsonDecode(jsonEncode(cut)));
    final before = other.project;
    expect(before.revision, first.project.revision);
    expect(cut.target.matches(_move(before).target), isFalse);
    expect(() => other.execute([saved]), failsWith('stale_wire_cut'));
    expect(other.project, same(before));
    expect(other.undoHistory, hasLength(1));
    final reopened = EcadProject.fromJson(
      jsonDecode(jsonEncode(first.project)),
    );
    final restored = ProjectEngine(reopened)..execute([saved]);
    expect(restored.project.pages.single.wires, hasLength(2));
    first.undo();
    first.redo();
    expect(() => first.execute([saved]), failsWith('stale_revision'));
    first.execute([
      MoveDevices('s', const {'f': Vec2(310, 450)}),
    ]);
    first.execute([
      MoveDevices('s', const {'f': Vec2(300, 450)}),
    ]);
    expect(() => first.execute([saved]), failsWith('stale_revision'));
    expect(first.undoHistory, hasLength(3));
  });

  test('a changed path, wire, segment or pole invalidates consent', () {
    final base = _run();
    final engine = ProjectEngine(base);
    final cut = _move(base);
    for (final change in [
      {'projectId': 'other'},
      {'wireId': 'other'},
      {'from': _b.toJson(), 'to': _a.toJson()},
      {
        'path': [
          for (final p in cut.target.path) (p + const Vec2(0, 1)).toJson(),
        ],
      },
      {'waypoints': <Object?>[]},
      {'segment': cut.target.segment + 1},
      {'entryPort': 'out'},
      {'exitPort': 'in'},
      {'position': const Vec2(300, 300).toJson()},
      {'position': const Vec2(310, 240).toJson()},
    ]) {
      final altered = EcadCommand.fromJson({...cut.toJson(), ...change});
      expect(() => engine.execute([altered]), failsWith('stale_wire_cut'));
      expect(engine.project, same(base));
      expect(engine.canUndo, isFalse);
    }
    for (final other in [_run(automatic: true), _run(reverse: true)]) {
      expect(
        () => ProjectEngine(other).execute([cut]),
        failsWith('stale_wire_cut'),
      );
    }
    expect(
      () => engine.execute([cut, RenameProject('other')]),
      failsWith('invalid_command'),
    );
    expect(
      () => engine.execute([RenameProject('other'), cut]),
      failsWith('invalid_command'),
    );
    expect(engine.project, same(base));
    expect(engine.canUndo, isFalse);
  });

  test('a crossing beyond the cut leaves the anchor on its own branch', () {
    const c = TerminalRef(deviceId: 'c', portId: 'port');
    const d = TerminalRef(deviceId: 'd', portId: 'port');
    final base = _run(
      extra: [
        block('c', const Vec2(400, 100), PortSide.bottom),
        block('d', const Vec2(400, 400), PortSide.top),
      ],
      wires: [Wire(id: 'cross', from: c, to: d)],
    );
    final result = replay(base, [_move(base)]);
    final wires = result.pages.single.wires;
    expect(wires.singleWhere((w) => w.joins(_output, _b)).waypoints, [
      const Vec2(400, 240),
    ]);
    expect(wires.singleWhere((w) => w.id == 'cross').waypoints, isEmpty);
    expect(connected(result, c, d), isTrue);
    expect(connected(result, c, _output), isFalse);
  });

  test('an existing manual connection follows the same device pin', () {
    const c = TerminalRef(deviceId: 'c', portId: 'port');
    final lead = Wire(id: 'lead', from: c, to: _input);
    final base = _run(
      extra: [block('c', const Vec2(80, 450), PortSide.right)],
      wires: [lead],
    );
    final result = replay(base, [_move(base)]);
    final sheet = result.pages.single;
    final retained = sheet.wires.singleWhere((w) => w.id == 'lead');
    expect(retained.joins(c, _input), isTrue);
    expect(SheetRouting(sheet).route(retained).conflict, isNull);
    expect(connected(result, c, _input), isTrue);
    expect(connected(result, c, _output), isFalse);
  });

  test('off-axis, transverse, multi-pole and self cuts have no target', () {
    final base = _run();
    final sheet = base.pages.single;
    final fuse = sheet.deviceById('f')!;
    for (final d in [
      fuse.copyWith(rotation: 0),
      fuse.copyWith(mode: OccurrenceMode.reference),
      syntheticDevice(
        id: 'f',
        kind: DeviceKind.threePoleBreaker,
        position: fuse.position,
      ),
    ]) {
      final other = sheet.copyWith(devices: [...sheet.devices.take(2), d]);
      expect(
        WireInsertion.moveTarget(
          base.copyWith(pages: [other]),
          's',
          'f',
          _position,
        ),
        isNull,
      );
    }
    expect(
      WireInsertion.moveTarget(base, 's', 'f', const Vec2(300, 241)),
      isNull,
    );
    expect(WireInsertion.moveTarget(base, 's', 'f', fuse.position), isNull);
    final attached = _run(
      extra: [block('c', const Vec2(80, 450), PortSide.right)],
    );
    expect(
      WireInsertion.moveTarget(attached, 's', 'f', const Vec2(180, 450)),
      isNull,
    );
  });

  test('a manual or automatic crossing in the gap offers no cut', () {
    for (final manual in [true, false]) {
      final branch = _run(
        extra: [
          block('c', const Vec2(300, 100), PortSide.bottom),
          block('d', const Vec2(300, 370), PortSide.top),
        ],
        wires: [
          if (manual)
            Wire(
              id: 'cross',
              from: const TerminalRef(deviceId: 'c', portId: 'port'),
              to: const TerminalRef(deviceId: 'd', portId: 'port'),
            ),
        ],
      );
      expect(WireInsertion.moveTarget(branch, 's', 'f', _position), isNull);
      final engine = ProjectEngine(branch);
      expect(
        () => engine.execute([_move(_run())]),
        failsWith('stale_wire_cut'),
      );
      expect(engine.project, same(branch));
      expect(engine.canUndo, isFalse);
    }
  });

  test('loss of an old automatic edge cancels the move', () {
    final attached = _run(
      extra: [block('c', const Vec2(80, 450), PortSide.right)],
    );
    final engine = ProjectEngine(attached);
    expect(AutoConnect.automaticWires(attached.pages.single), hasLength(1));
    expect(
      () => engine.execute([_move(attached)]),
      failsWith('wire_insertion_occupied'),
    );
    expect(engine.project, same(attached));
    expect(engine.canUndo, isFalse);
  });
}
