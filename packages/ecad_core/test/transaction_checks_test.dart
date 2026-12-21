// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

const a = TerminalRef(deviceId: 'a', portId: 'bottom');
const b = TerminalRef(deviceId: 'b', portId: 'top');
const c = TerminalRef(deviceId: 'c', portId: 'top');

Matcher failsWith(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  final wire = Wire(id: 'wire', from: a, to: b);
  final reversed = Wire(id: 'reversed', from: b, to: a);
  final branch = Wire(id: 'branch', from: a, to: c);
  final touching = terminalProject(const {
    'a': Vec2(400, 300),
    'b': Vec2(400, 320),
    'c': Vec2(700, 300),
    'above': Vec2(400, 150),
    'below': Vec2(400, 500),
  });

  test('neither end of a shared contact may silently take a branch', () {
    final engine = ProjectEngine(touching)
      ..execute([const RenameProject('Redo')]);
    engine.undo();
    final before = engine.project;
    final sheet = before.pages.single;
    expect(AutoConnect.automaticWires(sheet), hasLength(3));
    for (final tap in [branch, branch.copyWith(from: c, to: b)]) {
      for (final command in [
        Connect(sheet.id, from: tap.from, to: tap.to),
        AddWire(sheet.id, tap),
        UpdateSheet(sheet.copyWith(wires: [tap])),
      ]) {
        expect(() => engine.execute([command]), failsWith('ambiguous_port'));
        expect(engine.project, same(before));
        expect(engine.canUndo, isFalse);
        expect(engine.canRedo, isTrue);
      }
    }
  });

  test('explicit additions cannot displace an automatic connection', () {
    final project = terminalProject(const {
      'a': Vec2(100, 100),
      'b': Vec2(100, 300),
      'c': Vec2(480, 240),
    }).copyWith(
      continuationLinks: const [ContinuationLink(id: 'supply', label: 'L1')],
    );
    final engine = ProjectEngine(project);
    expect(
      AutoConnect.automaticWires(project.pages.single).single.joins(a, b),
      isTrue,
    );
    for (final command in [
      AddWire('sheet', branch),
      const AddContinuationMarker(
        'sheet',
        ContinuationMarker(
          id: 'm',
          linkId: 'supply',
          position: Vec2(100, 200),
          direction: PortSide.top,
        ),
      ),
    ]) {
      expect(() => engine.execute([command]), failsWith('net_split'));
      expect(engine.project, same(project));
      expect(engine.canUndo, isFalse);
    }
  });

  test('an explicit branch and its undo preserve the existing run', () {
    final spaced = terminalProject(const {
      'a': Vec2(400, 300),
      'b': Vec2(400, 420),
      'c': Vec2(700, 400),
    });
    final engine = ProjectEngine(spaced);
    engine.execute([AddWire('sheet', wire)]);
    final original = engine.project;
    engine.execute([AddWire('sheet', branch)]);
    final branched = ConnectivityIndex.build(engine.project);
    final initial = ConnectivityIndex.build(original);
    expect(initial.disconnectedBy(branched, [a, b, c]), isEmpty);
    expect(branched.disconnectedBy(initial, [a, b, c]), [(a, c)]);
    expect(engine.undo(), isTrue);
    expect(engine.project.pages.single, same(original.pages.single));
    expect(engine.undo(), isTrue);
    expect(engine.project.pages.single, same(spaced.pages.single));
  });

  test(
    'final connectivity can use a different path through a new terminal',
    () {
      final project = terminalProject(const {
        'a': Vec2(100, 100),
        'b': Vec2(100, 300),
      });
      final terminal = createTerminalComponent(
        componentId: 'middle',
        deviceId: 'bridge',
        stripId: 'strip',
        number: '3',
        position: const Vec2(100, 200),
      );
      final engine = ProjectEngine(project);
      engine.execute([
        MoveDevices('sheet', const {'b': Vec2(200, 300)}),
        AddComponent(terminal.component),
        AddDevice('sheet', terminal.device),
        MoveDevices('sheet', const {'b': Vec2(100, 400)}),
      ]);
      expect(
        AutoConnect.automaticWires(engine.project.pages.single),
        hasLength(2),
      );
      engine.undo();
      expect(engine.project.pages.single, same(project.pages.single));
    },
  );

  test('a sheet replacement cannot silently cut, rewire or merge nets', () {
    final project = terminalProject(
      const {'a': Vec2(100, 100), 'b': Vec2(300, 300), 'c': Vec2(500, 300)},
      wires: [wire],
    );
    final engine = ProjectEngine(project);
    final sheet = project.pages.single;
    for (final (wires, code) in [
      (<Wire>[], 'net_split'),
      ([wire.copyWith(to: c)], 'net_split'),
      ([wire, branch], 'net_merge'),
    ]) {
      expect(
        () => engine.execute([UpdateSheet(sheet.copyWith(wires: wires))]),
        failsWith(code),
      );
      expect(engine.project, same(project));
    }
    engine.execute([UpdateWire(sheet.id, wire.copyWith(to: c))]);
    expect(engine.project.pages.single.wires.single.to, c);
    engine.execute([const DeleteWire('sheet', 'wire')]);
    expect(engine.project.pages.single.wires, isEmpty);
    engine.undoSteps(2);
    expect(engine.project.pages.single, same(sheet));
  });

  test('bulk deletion disconnects only the specified wiring in one step', () {
    final project = terminalProject(
      const {'a': Vec2(100, 100), 'b': Vec2(300, 300), 'c': Vec2(500, 300)},
      wires: [wire, branch],
    );
    final engine = ProjectEngine(project);
    final sheet = project.pages.single;
    final remove = DeleteWiring(sheet.id, wireIds: {'wire'});
    expect(
      () => engine.execute([remove, UpdateSheet(sheet.copyWith(wires: []))]),
      failsWith('net_split'),
    );
    expect(
      () => engine.execute([
        DeleteWiring(sheet.id, wireIds: {'wire', 'missing'}),
      ]),
      failsWith('missing_reference'),
    );
    expect(engine.project, same(project));
    expect(engine.canUndo, isFalse);
    for (final ids in [
      <String>[],
      ['wire', 'wire'],
    ]) {
      expect(
        () => EcadCommand.fromJson({...remove.toJson(), 'wireIds': ids}),
        failsWith('invalid_command'),
      );
    }
    expect(
      () => DeleteWiring(sheet.id, wireIds: {'wire'}, markerIds: {'wire'}),
      failsWith('invalid_command'),
    );
    final both = DeleteWiring(sheet.id, wireIds: {'wire', 'branch'});
    engine.execute([EcadCommand.fromJson(both.toJson())]);
    expect(engine.project.pages.single.wires, isEmpty);
    expect(engine.undo(), isTrue);
    expect(engine.project.pages.single, same(sheet));
    expect(engine.canUndo, isFalse);
  });

  test('an explicit edit cannot authorize an unrelated split or merge', () {
    final project = terminalProject(const {
      'a': Vec2(100, 100),
      'b': Vec2(100, 300),
      'c': Vec2(400, 100),
      'd': Vec2(600, 300),
    });
    final engine = ProjectEngine(project);
    final unrelated = Wire(
      id: 'other',
      from: c,
      to: const TerminalRef(deviceId: 'd', portId: 'top'),
    );
    expect(
      () => engine.execute([
        AddWire('sheet', wire),
        MoveDevices('sheet', const {'d': Vec2(400, 300)}),
      ]),
      failsWith('net_merge'),
    );
    engine.execute([AddWire('sheet', unrelated)]);
    final before = engine.project;
    expect(
      () => engine.execute([
        const DeleteWire('sheet', 'other'),
        MoveDevices('sheet', const {'a': Vec2(200, 100)}),
      ]),
      failsWith('net_split'),
    );
    expect(engine.project, same(before));
  });

  test('only final overlaps and duplicate counts matter', () {
    final project = terminalProject(
      const {'a': Vec2(100, 100), 'b': Vec2(100, 300)},
      wires: [wire],
    );
    final engine = ProjectEngine(project);
    engine.execute([
      AddWire('sheet', reversed),
      MoveDevices('sheet', const {'b': Vec2(100, 100)}),
      const DeleteWire('sheet', 'wire'),
      MoveDevices('sheet', const {'b': Vec2(100, 130)}),
    ]);
    expect(engine.project.pages.single.wires.single, reversed);
    expect(engine.undo(), isTrue);
    expect(engine.project.pages.single, same(project.pages.single));
  });

  test('old problems allow edits but cannot grow or move to another pair', () {
    final project = terminalProject(
      const {'a': Vec2(100, 100), 'b': Vec2(100, 100), 'c': Vec2(300, 100)},
      wires: [wire, reversed],
    );
    final engine = ProjectEngine(project);
    engine.execute([
      UpdateWire('sheet', wire.copyWith(from: b, to: a)),
      MoveDevices('sheet', const {'c': Vec2(400, 100)}),
    ]);
    final before = engine.project;
    expect(
      () => engine.execute([AddWire('sheet', wire.copyWith(id: 'third'))]),
      failsWith('duplicate_connection'),
    );
    expect(
      () => engine.execute([
        UpdateWire('sheet', wire.copyWith(to: c)),
        UpdateWire('sheet', reversed.copyWith(from: c)),
      ]),
      failsWith('duplicate_connection'),
    );
    expect(
      () => engine.execute([
        MoveDevices('sheet', const {'b': Vec2(400, 100)}),
      ]),
      failsWith('symbol_overlap'),
    );
    expect(engine.project, same(before));
    expect(engine.undoHistory, hasLength(1));
  });
}
