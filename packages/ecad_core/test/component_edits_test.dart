// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

EcadProject _project({bool wired = false, bool dependent = false}) {
  final p = contactProject();
  final d = p.pages.last.deviceById('dev_open')!;
  return p.copyWith(
    components: [
      p.components.single.copyWith(
        mountingSizeOverrideMm: const DimensionsMm(width: 20, height: 30),
      ),
      Component(
        id: 'recipient',
        designation: '-K2',
        electrical: ElectricalModel(
          terminals: const [
            ComponentTerminal(id: 'a', designation: '13'),
            ComponentTerminal(id: 'b', designation: '14'),
          ],
        ),
        procurement:
            dependent
                ? const Procurement(
                  source: ProcurementSource.included,
                  includedInComponentId: 'relay',
                )
                : const Procurement(),
      ),
    ],
    mountingLayouts: [
      MountingLayout(
        id: 'panel',
        name: 'Panel',
        widthMm: 100,
        heightMm: 100,
        placements: const [
          MountingPlacement(
            id: 'slot',
            componentId: 'relay',
            centerMm: Vec2(40, 40),
          ),
        ],
      ),
    ],
    pages: [
      p.pages.first.copyWith(
        devices: [
          ...p.pages.first.devices,
          d.copyWith(id: 'ref', mode: OccurrenceMode.reference),
        ],
      ),
      p.pages.last.copyWith(
        wires: [
          if (wired)
            Wire(
              id: 'wire',
              from: const TerminalRef(deviceId: 'dev_open', portId: 'out'),
              to: const TerminalRef(deviceId: 'dev_closed', portId: 'in'),
            ),
        ],
      ),
    ],
  );
}

EcadCommand _read(EcadCommand command) =>
    EcadCommand.fromJson(jsonDecode(jsonEncode(command.toJson())));

TransferFunction _transfer(
  EcadProject project, {
  Map<String, String> terminals = const {'open_in': 'b', 'open_out': 'a'},
}) => TransferFunction(
  project.id,
  project.revision,
  'relay',
  functionId: 'open',
  targetId: 'recipient',
  terminals: terminals,
);

void main() {
  test('removal lists drawing and placement impact and is one undo step', () {
    final project = _project(wired: true);
    final engine = ProjectEngine(project);
    final plan = ComponentRemoval(project, 'relay');
    expect(plan.blocker, isNull);
    expect(plan.impact.map((row) => row.images), [2, 5]);
    expect(plan.impact.last.wires, 2);
    expect(plan.layouts.single.id, 'panel');
    engine.execute([_read(plan.command)]);
    expect(engine.project.components.single.id, 'recipient');
    expect(engine.project.mountingLayouts.single.placements, isEmpty);
    for (final page in engine.project.pages) {
      expect(page.devices, isEmpty);
      expect(page.wires, isEmpty);
    }
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(project), isTrue);
    expect(engine.canUndo, isFalse);
    expect(() => engine.execute([plan.command]), failsWith('stale_revision'));
  });
  test('dependent items, locked sheets and mixed commands prevent removal', () {
    final project = _project(dependent: true);
    final engine = ProjectEngine(project);
    final plan = ComponentRemoval(project, 'relay');
    expect(plan.blocker?.code, 'component_in_use');
    expect(() => engine.execute([plan.command]), failsWith('component_in_use'));
    expect(
      () => engine.execute([plan.command, const RenameProject('A')]),
      failsWith('invalid_command'),
    );
    expect(engine.project, same(project));
    final locked = project.copyWith(
      pages: [project.pages.first.copyWith(locked: true), project.pages.last],
    );
    expect(ComponentRemoval(locked, 'relay').blocker?.code, 'locked_sheet');
  });
  test(
    'transfer retargets every image by explicit IDs even when names match',
    () {
      final project = _project();
      final engine = ProjectEngine(project);
      final command = _transfer(project);
      engine.execute([_read(command)]);
      final resolver = ProjectResolver(engine.project);
      expect(
        resolver.components['relay']!.electrical!.functionById('open'),
        isNull,
      );
      expect(
        resolver.components['relay']!.electrical!.terminalById('open_in'),
        isNotNull,
      );
      expect(
        resolver.components['recipient']!.electrical!
            .functionById('open')!
            .terminalIds,
        ['b', 'a'],
      );
      expect(resolver.occurrencesOf('recipient').map((o) => o.device.id), [
        'ref',
        'dev_open',
      ]);
      for (final item in resolver.occurrencesOf('recipient')) {
        expect((item.device.symbol as BuiltinSymbolSpec).bindings, {
          'in': 'b',
          'out': 'a',
        });
      }
      engine.undo();
      expect(engine.project.sameContent(project), isTrue);
      expect(() => engine.execute([command]), failsWith('stale_revision'));
    },
  );
  test('wired, missing, repeated and foreign endpoints prevent transfer', () {
    final project = _project();
    final engine = ProjectEngine(project);
    for (final mapping in [
      {'open_in': 'a'},
      {'open_in': 'a', 'open_out': 'a'},
      {'open_in': 'a', 'open_out': 'foreign'},
    ]) {
      expect(
        () => engine.execute([_transfer(project, terminals: mapping)]),
        failsWith('invalid_function_transfer'),
      );
    }
    final connected = _project(wired: true);
    final other = ProjectEngine(connected);
    expect(
      () => other.execute([_transfer(connected)]),
      failsWith('connected_terminal'),
    );
    expect(other.project, same(connected));
    expect(engine.project, same(project));
  });
}
