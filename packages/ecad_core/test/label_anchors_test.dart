// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-api/src/builtin/drawing/tests.rs: shared placement, reset and invalid sides.
// openecraft-core/src/render/pin_labels/tests.rs: omitted automatic positions.
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';
import 'wire_insertion_test.dart' show failsWith;

void main() {
  test('addressing any coincident pole edits the first label at its point', () {
    final d = block('q', const Vec2(200, 200), PortSide.top).copyWith(
      symbol: PortBlockSpec(
        width: 80,
        height: 40,
        ports: [
          for (final (i, side)
              in [PortSide.top, PortSide.bottom, PortSide.top].indexed)
            BlockPort(id: 'p$i', terminalId: 't$i', side: side, fraction: .5),
        ],
      ),
    );
    final project = syntheticProject(
      id: 'p',
      name: 'Labels',
      pages: [
        Sheet(id: 's', name: 'Wiring', number: '1', devices: [d]),
      ],
    );
    final engine = ProjectEngine(project);
    final placed = d.editPinLabel('p2', (p) => p.copyWith(side: PortSide.left));
    engine.execute([UpdateDevice('s', placed)]);
    expect(placed.labels.pins.keys, ['p0']);
    expect(placed.labels.pins['p0']!.side, PortSide.left);
    expect(terminalIdFor(placed, 'p2'), 't2');
    final reset = placed.editPinLabel('p0', (p) => p.copyWith(side: null));
    expect(reset.toJson(), d.toJson());
    final duplicate = placed.copyWith(
      labels: DeviceLabels(
        pins: const {
          'p0': PinLabel(side: PortSide.left),
          'p2': PinLabel(side: PortSide.right),
        },
      ),
    );
    expect(
      () => engine.execute([UpdateDevice('s', duplicate)]),
      failsWith('invalid_label'),
    );
    expect(engine.undoHistory, hasLength(1));
  });

  test('manual pin labels persist by pin id and disappear on reset', () {
    final before = wiredPoles();
    final engine = ProjectEngine(before);
    final d = before.pages.single.devices.first;
    final id = geometryFor(d).ports.first.id;
    final settings = {
      id: const PinLabel(anchor: Vec2(61, -32), side: PortSide.left),
    };
    final changed = d.copyWith(labels: DeviceLabels(pins: settings));
    settings.clear();
    engine.execute([UpdateDevice('s', changed)]);
    final restored = EcadProject.fromJson(
      jsonDecode(jsonEncode(engine.project)),
    );
    final saved = restored.pages.single.devices.first;
    expect(saved.labels.pins[id]!.anchor, const Vec2(61, -32));
    expect(saved.labels.pins[id]!.side, PortSide.left);
    expect(saved.labels.pins.keys, [id]);
    expect(saved.toJson(), changed.toJson());
    expect(
      restored.pages.single.wires.map((w) => w.toJson()),
      before.pages.single.wires.map((w) => w.toJson()),
    );
    engine.execute([
      UpdateDevice(
        's',
        saved.copyWith(labels: DeviceLabels(pins: {id: const PinLabel()})),
      ),
    ]);
    expect(engine.project.pages.single.devices.first.toJson(), d.toJson());
    expect(
      engine.project.pages.single.devices.first.toJson(),
      isNot(contains('labels')),
    );
    engine.undo();
    expect(
      engine.project.pages.single.devices.first.toJson(),
      changed.toJson(),
    );
    engine.redo();
    expect(engine.project.pages.single.toJson(), before.pages.single.toJson());
  });

  test('unknown pins and invalid anchors reject the entire batch', () {
    final before = wiredPoles();
    final engine = ProjectEngine(before);
    final d = before.pages.single.devices.first;
    for (final labels in [
      DeviceLabels(pins: const {'missing': PinLabel(hidden: true)}),
      DeviceLabels(caption: const Vec2(double.infinity, 0)),
      DeviceLabels(number: Vec2.zero),
      DeviceLabels(
        pins: {
          geometryFor(d).ports.first.id: const PinLabel(
            anchor: Vec2(0, double.nan),
          ),
        },
      ),
    ]) {
      expect(
        () => engine.execute([
          const RenameProject('Changed'),
          UpdateDevice('s', d.copyWith(labels: labels)),
        ]),
        failsWith('invalid_label'),
      );
      expect(engine.project, same(before));
      expect(engine.canUndo, isFalse);
    }
    expect(
      () => Device.fromJson({
        ...d.toJson(),
        'labels': {
          'pins': {
            'in': {'side': 'outside'},
          },
        },
      }),
      failsWith('invalid_schema'),
    );
    expect(engine.project, same(before));
  });
}
