// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'cabinet_fixture.dart';

const testBar = Busbar(
  id: 'bar',
  conductor: 'Line A',
  startMm: Vec2(30, 130),
  widthMm: 10,
  lengthMm: 170,
  thicknessMm: 3,
  clearanceMm: 4,
  materialComponentId: 'metal',
  lossWatts: 2,
);
const testMeasure = MountingMeasure(
  id: 'span',
  fromMm: Vec2(30, 130),
  toMm: Vec2(200, 130),
  offsetMm: 18,
  axis: MeasureAxis.horizontal,
);

EcadProject mechanicsProject({
  bool locked = false,
  MountingProjection projection = MountingProjection.front,
}) {
  final p = cabinetProject(locked: locked);
  const kg = {'plate': 2.0, 'box': 8.0, 'one': 1.0};
  return p.copyWith(
    mountingLayouts: [
      p.mountingLayouts.single.copyWith(
        busbars: const [testBar],
        measures: const [testMeasure],
        openings: const [
          MountingOpening(
            id: 'pin',
            centerMm: Vec2(3, -13),
            widthMm: 4,
            ownerId: 'first',
          ),
          MountingOpening(
            id: 'slot',
            centerMm: Vec2(220, 95),
            widthMm: 16,
            heightMm: 26,
            clearanceMm: 3,
          ),
          MountingOpening(
            id: 'lug',
            centerMm: Vec2(80, 0),
            widthMm: 4,
            ownerId: 'bar',
            clearanceMm: 2,
          ),
        ],
      ),
    ],
    components: [
      for (final c in p.components)
        if (kg.containsKey(c.id)) c.copyWith(articleId: 'part_${c.id}') else c,
      const Component(
        id: 'metal',
        designation: 'Rod',
        kind: ComponentKind.material,
        quantity: Quantity.millimetres(170),
        articleId: 'copper',
      ),
    ],
    articles: [
      p.articles.single.copyWith(massKg: 2),
      const Article(
        id: 'copper',
        name: 'Test bar',
        unit: QuantityUnit.metre,
        massKg: 5,
      ),
      for (final e in kg.entries)
        Article(
          id: 'part_${e.key}',
          name: 'Test ${e.key}',
          unit: QuantityUnit.piece,
          massKg: e.value,
        ),
    ],
    pages: [
      p.pages.first.copyWith(
        mountingView: p.pages.first.mountingView!.copyWith(
          projection: projection,
        ),
      ),
      p.pages.last,
    ],
  );
}
