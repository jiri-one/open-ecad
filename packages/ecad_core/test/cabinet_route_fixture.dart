// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'cable_fixture.dart';
import 'cabinet_fixture.dart';

const feedDuct = CableDuct(
  id: 'feed',
  name: 'K1',
  materialComponentId: 'stock',
  startMm: Vec2(30, 40),
  lengthMm: 220,
);

EcadProject routedPanel({
  double? area = 2.5,
  bool withDuct = true,
  bool locked = false,
}) {
  final p = cableProject();
  final cabinet = cabinetProject(rails: [], placements: [], stockMm: 220);
  final s = p.pages.single;
  final layout = cabinet.mountingLayouts.single.copyWith(
    ducts: withDuct ? [feedDuct] : [],
    placements: const [
      MountingPlacement(
        id: 'first',
        componentId: 'component_W1',
        centerMm: Vec2(60, 120),
      ),
      MountingPlacement(
        id: 'second',
        componentId: 'component_B2',
        centerMm: Vec2(220, 120),
      ),
    ],
  );
  return p.copyWith(
    documentLanguage: 'en',
    articles: [
      ...p.articles,
      cabinet.articles.single.copyWith(
        dimensionsMm: const DimensionsMm(width: 16, depth: 12),
        ductAreaMm2: 4,
        manufacturer: 'Bench',
        partNumber: '123',
        massKg: 1.2,
      ),
    ],
    components: [
      for (final c in p.components)
        if (c.canBeCabinetPart)
          c.copyWith(
            mountingSizeOverrideMm: const DimensionsMm(width: 20, height: 30),
          )
        else
          c,
      ...cabinet.components.take(3),
    ],
    mountingLayouts: [layout],
    pages: [
      cabinet.pages.first.copyWith(number: '2', locked: locked),
      s.copyWith(wires: [s.wires.single.copyWith(crossSectionMm2: area)]),
    ],
  );
}
