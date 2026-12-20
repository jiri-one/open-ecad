// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'corner_insertion_test.dart' show connected;
import 'replay_test.dart' show replay;
import 'support.dart';

const a = TerminalRef(deviceId: 'a', portId: 'bottom');
const b = TerminalRef(deviceId: 'b', portId: 'top');
const input = TerminalRef(deviceId: 'f', portId: 'in');
const output = TerminalRef(deviceId: 'f', portId: 'out');

Device _fuse(Vec2 position, {double rotation = 0}) => syntheticDevice(
  id: 'f',
  kind: DeviceKind.fuse,
  position: position,
  rotation: rotation,
);

List<EcadCommand> _insert(Device device) => [
  AddComponent(syntheticComponent(device)),
  InsertIntoWire('sheet', from: b, to: a, device: device),
];

Matcher failsWith(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  for (final reverse in [false, true]) {
    test(
      'a manual cut keeps turns and collinear anchors on each side, reverse $reverse',
      () {
        const points = [
          Vec2(100, 200),
          Vec2(200, 200),
          Vec2(250, 200),
          Vec2(320, 200),
          Vec2(400, 200),
        ];
        final wire = Wire(
          id: 'original',
          from: reverse ? b : a,
          to: reverse ? a : b,
          waypoints: reverse ? points.reversed.toList() : points,
        );
        final base = terminalProject(
          const {'a': Vec2(100, 100), 'b': Vec2(400, 300)},
          wires: [wire],
        );
        final commands = _insert(_fuse(const Vec2(250, 200), rotation: 270));
        final insert = commands.last as InsertIntoWire;
        final preview = replay(base, commands);
        final engine = ProjectEngine(base)..execute(commands);
        expect(engine.project.toJson(), preview.toJson());
        final wires = preview.pages.single.wires;
        expect(wires.map((w) => w.id), [
          insert.firstWireId,
          insert.secondWireId,
        ]);
        final left = reverse ? wires.last : wires.first,
            right = reverse ? wires.first : wires.last;
        expect(left.joins(a, input), isTrue);
        expect(right.joins(b, output), isTrue);
        expect(
          reverse ? left.waypoints.reversed : left.waypoints,
          points.take(2),
        );
        expect(
          reverse ? right.waypoints.reversed : right.waypoints,
          points.skip(3),
        );
        expect(connected(preview, a, b), isFalse);
        expect(connected(preview, a, input), isTrue);
        expect(connected(preview, b, output), isTrue);
        expect(engine.undo(), isTrue);
        expect(engine.project.pages.single, same(base.pages.single));
        expect(engine.canUndo, isFalse);
        engine.redo();
        expect(
          engine.project.pages.single.toJson(),
          preview.pages.single.toJson(),
        );
      },
    );
  }

  final base = terminalProject(const {
    'a': Vec2(200, 100),
    'b': Vec2(200, 400),
  });
  final fuse = _fuse(const Vec2(200, 250));
  test('an automatic run becomes precisely two derived halves', () {
    final commands = _insert(fuse);
    expect(AutoConnect.wires(base.pages.single).single.joins(a, b), isTrue);
    final preview = replay(base, commands);
    expect(preview.pages.single.wires, isEmpty);
    final wires = AutoConnect.wires(preview.pages.single);
    expect(wires, hasLength(2));
    expect(wires.any((w) => w.joins(a, input)), isTrue);
    expect(wires.any((w) => w.joins(b, output)), isTrue);
    expect(connected(preview, a, b), isFalse);
    expect(
      () => ProjectEngine(base).execute([
        AddComponent(syntheticComponent(fuse)),
        AddDevice('sheet', fuse),
      ]),
      failsWith('net_split'),
    );
    final engine = ProjectEngine(base)..execute(commands);
    engine.undo();
    expect(connected(engine.project, a, b), isTrue);
    expect(engine.canUndo, isFalse);
  });

  test('a through terminal preserves the net on both kinds of run', () {
    final terminal = createTerminalComponent(
      componentId: 'clamp',
      deviceId: 'x',
      stripId: 'strip',
      number: '3',
      position: const Vec2(200, 250),
    );
    for (final manual in [true, false]) {
      final engine = ProjectEngine(base);
      if (manual) engine.execute([Connect('sheet', from: a, to: b)]);
      final original = engine.project;
      engine.execute([
        AddComponent(terminal.component),
        InsertIntoWire('sheet', from: a, to: b, device: terminal.device),
      ]);
      final result = engine.project;
      expect(connected(result, a, b), isTrue);
      expect(
        connected(result, a, const TerminalRef(deviceId: 'x', portId: 'top')),
        isTrue,
      );
      expect(result.pages.single.wires, hasLength(manual ? 2 : 0));
      expect(AutoConnect.wires(result.pages.single), hasLength(2));
      engine.undo();
      expect(engine.project.pages.single, same(original.pages.single));
    }
  });

  test(
    'reject misalignment, missing clearance, extra ports and references',
    () {
      for (final device in [
        fuse.copyWith(position: const Vec2(201, 250)),
        fuse.copyWith(position: const Vec2(200, 120)),
        fuse.copyWith(rotation: 90),
        fuse.copyWith(mode: OccurrenceMode.reference),
        syntheticDevice(
          id: 'more',
          kind: DeviceKind.threePoleBreaker,
          position: const Vec2(200, 250),
        ),
      ]) {
        final engine = ProjectEngine(base);
        expect(
          () => engine.execute(_insert(device)),
          failsWith('invalid_wire_insertion'),
        );
        expect(engine.project, same(base));
      }
    },
  );

  test('a corner port in the intended gap prevents a cut', () {
    final sheet = base.pages.single.copyWith(
      wires: [
        Wire(id: 'original', from: a, to: b, waypoints: const [Vec2(200, 250)]),
      ],
      corners: const [ConnectionCorner(id: 'tap', position: Vec2(190, 250))],
    );
    final project = base.copyWith(pages: [sheet]);
    expect(
      () => ProjectEngine(project).execute(_insert(fuse)),
      failsWith('wire_insertion_occupied'),
    );
  });

  test('an automatic cut cannot authorize a different split or merge', () {
    final engine = ProjectEngine(
      terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 400),
        'c': Vec2(500, 100),
        'd': Vec2(500, 400),
        'e': Vec2(700, 100),
        'g': Vec2(850, 400),
      }),
    );
    final original = engine.project;
    for (final (id, point, code) in [
      ('c', const Vec2(550, 100), 'net_split'),
      ('e', const Vec2(850, 100), 'net_merge'),
      ('b', const Vec2(250, 400), 'net_split'),
    ]) {
      expect(
        () => engine.execute([
          ..._insert(fuse),
          MoveDevices('sheet', {id: point}),
        ]),
        failsWith(code),
      );
      expect(engine.project, same(original));
      expect(engine.canUndo, isFalse);
    }
  });

  test(
    'even if both old ends remain connected, both new edges must survive',
    () {
      final engine = ProjectEngine(base);
      final terminal = createTerminalComponent(
        componentId: 'clamp',
        deviceId: 'x',
        stripId: 'strip',
        number: '3',
        position: const Vec2(200, 250),
      );
      expect(
        () => engine.execute([
          AddComponent(terminal.component),
          InsertIntoWire('sheet', from: a, to: b, device: terminal.device),
          MoveDevices('sheet', const {'x': Vec2(300, 250)}),
        ]),
        failsWith('net_split'),
      );
      expect(engine.project, same(base));
    },
  );
  test('inserting another occurrence cannot pull in a third net', () {
    final project = terminalProject(const {
      'a': Vec2(200, 100),
      'b': Vec2(200, 400),
      'other': Vec2(500, 100),
    });
    final copy = project.pages.single
        .deviceById('other')!
        .copyWith(id: 'x', position: const Vec2(200, 250));
    expect(
      () => ProjectEngine(
        project,
      ).execute([InsertIntoWire('sheet', from: a, to: b, device: copy)]),
      failsWith('net_merge'),
    );
  });

  test('a temporary sheet edit cannot authorize an undeclared net merge', () {
    final project = terminalProject(const {
      'a': Vec2(100, 100),
      'b': Vec2(400, 300),
    });
    final sheet = project.pages.single;
    final terminal = createTerminalComponent(
      componentId: 'clamp',
      deviceId: 'x',
      stripId: 'strip',
      number: '3',
      position: const Vec2(250, 200),
    );
    final connection = Connect(
      'sheet',
      from: a,
      to: b,
      via: const [Vec2(100, 200), Vec2(400, 200)],
    );
    final commands = [
      AddComponent(terminal.component),
      InsertIntoWire(
        'sheet',
        from: a,
        to: b,
        device: terminal.device.copyWith(rotation: 90),
      ),
    ];
    final engine = ProjectEngine(project);
    expect(
      () => engine.execute([
        UpdateSheet(sheet.copyWith(wires: [connection.wire])),
        ...commands,
      ]),
      failsWith('net_merge'),
    );
    engine.execute([connection, ...commands]);
    expect(connected(engine.project, a, b), isTrue);
  });
}
