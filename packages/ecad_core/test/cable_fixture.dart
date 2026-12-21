// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'support.dart';

const testCable = Component(
  id: 'run',
  kind: ComponentKind.material,
  designation: '-W1',
  articleId: 'flex',
  quantity: Quantity.millimetres(2375),
  cable: CableSpec(
    type: 'Flexible',
    coreCount: 4,
    from: CableEnd(componentId: 'component_W1', glandComponentId: 'gland'),
    to: CableEnd(externalTarget: 'Bench'),
  ),
);

EcadProject cableProject({bool withCable = true}) {
  final a = block('W1', const Vec2(140, 180), PortSide.right);
  final b = block('B2', const Vec2(320, 180), PortSide.left);
  return EcadProject(
    id: 'fixture',
    name: 'Test bench',
    articles: [
      for (final (id, unit) in [
        ('device', QuantityUnit.piece),
        ('seal', QuantityUnit.piece),
        ('flex', QuantityUnit.metre),
        ('round', QuantityUnit.metre),
      ])
        Article(
          id: id,
          name: 'Test $id',
          manufacturer: 'Lab',
          partNumber: 'Part-$id',
          unit: unit,
        ),
    ],
    components: [
      syntheticComponent(a).copyWith(articleId: 'device'),
      syntheticComponent(b).copyWith(articleId: 'device'),
      const Component(
        id: 'gland',
        kind: ComponentKind.material,
        articleId: 'seal',
        designation: 'Entry',
      ),
      if (withCable) testCable,
    ],
    pages: [
      Sheet(
        id: 's',
        number: '1',
        name: 'Test wiring',
        devices: [a, b],
        wires: [
          Wire(
            id: 'link',
            from: const TerminalRef(deviceId: 'W1', portId: 'port'),
            to: const TerminalRef(deviceId: 'B2', portId: 'port'),
          ),
        ],
      ),
    ],
  );
}

EcadProject cableDelivery() {
  final p = cableProject();
  return p.copyWith(
    components: [
      p.components.first.copyWith(
        procurement: const Procurement(
          source: ProcurementSource.included,
          includedInComponentId: 'run',
        ),
      ),
      ...p.components.skip(1),
    ],
  );
}
