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
      MoveDevices('sheet', const {'b': Vec2(100, 120)}),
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
