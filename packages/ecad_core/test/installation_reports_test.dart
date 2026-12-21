// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cable_fixture.dart';
import 'support.dart';

EcadProject _mounted({bool together = false}) {
  final p = cableProject();
  const a = MountingPlacement(
    id: 'a',
    componentId: 'component_W1',
    centerMm: Vec2(90, 60),
    rotation: 90,
  );
  const b = MountingPlacement(
    id: 'b',
    componentId: 'component_B2',
    centerMm: Vec2(110, 30),
  );
  return p.copyWith(
    articles: [
      for (final row in p.articles)
        if (row.id == 'device')
          row.copyWith(dimensionsMm: const DimensionsMm(width: 20, height: 10))
        else
          row,
    ],
    components: [
      ...p.components,
      const Component(id: 'enclosure', designation: '-U1'),
    ],
    mountingLayouts: [
      MountingLayout(
        id: 'primary',
        name: 'Board',
        surfaceComponentId: 'enclosure',
        widthMm: 160,
        heightMm: 120,
        placements: [a, if (together) b],
      ),
      MountingLayout(
        id: 'secondary',
        name: 'Board',
        widthMm: 160,
        heightMm: 120,
        placements: [if (!together) b],
      ),
    ],
  );
}

void main() {
  test(
    'physical ends and installed reserves never imply accessory or marking demand',
    () {
      final p = terminalProject(const {
        'a': Vec2(200, 150),
        'b': Vec2(200, 450),
      });
      final engine = ProjectEngine(p);
      engine.execute(
        TerminalStripIndex(p).addReserves('strip', count: 2).commandsFor(p),
      );
      expect(WiringReports(engine.project).ends, hasLength(2));
      expect(WiringReports(engine.project).terminals, hasLength(4));
      final reports = buildBom(engine.project).installation;
      expect(reports.materials, isEmpty);
      expect(reports.installedParts, isEmpty);
    },
  );

  test(
    'identical article names and shared articles preserve explicit quantities and units',
    () {
      const article = Article(
        id: 'item',
        name: 'Sleeve',
        unit: QuantityUnit.piece,
        packSize: Quantity.pieces(100),
      );
      const known = Component(
        id: 'known',
        kind: ComponentKind.material,
        articleId: 'item',
        quantity: Quantity.pieces(7),
      );
      final p = EcadProject(
        id: 'items',
        name: 'Items',
        pages: [Sheet(id: 'sheet', number: '1', name: 'Page')],
        articles: [article, article.copyWith(id: 'other')],
        components: [
          known,
          known.copyWith(
            id: 'loose',
            usage: ComponentUsage.spare,
            quantity: const Quantity.pieces(3),
          ),
          known.copyWith(
            id: 'available',
            quantity: const Quantity.pieces(2),
            procurement: const Procurement(source: ProcurementSource.available),
          ),
          known.copyWith(id: 'unknown', quantity: const Quantity.pieces(null)),
          known.copyWith(id: 'extra', articleId: 'other'),
          const Component(id: 'body', designation: '-D1', articleId: 'item'),
        ],
      );
      final bom = buildBom(p);
      final reports = bom.installation;
      expect(buildBom(p).installation, same(reports));
      expect(reports.materials, hasLength(2));
      final row = reports.materials.singleWhere((r) => r.articleId == 'item');
      expect(row.componentIds, ['available', 'known', 'loose', 'unknown']);
      expect(row.installed.isKnown, isFalse);
      expect(row.installed.knownBaseUnits, 9);
      expect(row.installed.unknownComponentIds, {'unknown'});
      expect(row.spare.knownBaseUnits, 3);
      expect(row.available.knownBaseUnits, 2);
      expect(row.orderBaseUnits, isNull);
      expect(
        bom.articles
            .singleWhere((r) => r.articleId == 'item')
            .installed
            .knownBaseUnits,
        10,
      );
      final engine = ProjectEngine(p);
      final unknown = p.components.singleWhere((c) => c.id == 'unknown');
      engine.execute([
        UpdateComponent(unknown.copyWith(quantity: const Quantity.pieces(4))),
      ]);
      BomArticleRow current() => buildBom(
        engine.project,
      ).installation.materials.singleWhere((r) => r.articleId == 'item');
      expect(current().installed.isKnown, isTrue);
      expect(current().installed.knownBaseUnits, 13);
      expect(current().orderBaseUnits, 100);
      engine.undo();
      expect(current().installed.isKnown, isFalse);
      engine.redo();
      expect(current().installed.knownBaseUnits, 13);
    },
  );

  test(
    'installed assembly members stay separate from direct quantities and loose spares',
    () {
      final p = DemoProject.create();
      const label = Article(
        id: 'label',
        name: 'Label',
        unit: QuantityUnit.piece,
      );
      final article = p.articles.first.copyWith(
        composition: ArticleComposition(
          parts: const [
            ArticlePart(
              articleId: 'label',
              role: ArticlePartRole.requiredAccessory,
              count: 2,
            ),
          ],
        ),
      );
      final project = p.copyWith(
        articles: [article, ...p.articles.skip(1), label],
        components: [
          ...p.components,
          Component(
            id: 'spare',
            kind: ComponentKind.material,
            articleId: article.id,
            usage: ComponentUsage.spare,
            quantity: const Quantity.pieces(4),
          ),
          Component(
            id: 'unresolved',
            kind: ComponentKind.material,
            articleId: article.id,
            quantity: const Quantity.pieces(null),
          ),
          const Component(
            id: 'loose',
            kind: ComponentKind.material,
            articleId: 'label',
            quantity: Quantity.pieces(5),
          ),
        ],
      );
      final bom = buildBom(project);
      expect(bom.breakdown.single.knownPieces, BigInt.from(10));
      final material = bom.installation.materials.singleWhere(
        (r) => r.articleId == 'label',
      );
      expect(material.installed.knownBaseUnits, 5);
      final part = bom.installation.installedParts.single;
      expect(part.article.id, 'label');
      expect(part.role, ArticlePartRole.requiredAccessory);
      expect(part.knownPieces, BigInt.two);
      expect(part.incomplete, isTrue);
    },
  );

  test(
    'two mounting views and a schematic reference share a single placement',
    () {
      final p = DemoProject.create();
      final view = p.pages.singleWhere((s) => s.mountingView != null);
      final project = p.copyWith(
        pages: [...p.pages, view.copyWith(id: 'second', number: '04')],
      );
      final report = buildBom(project).installation;
      final row = report.layouts.single.placements.single;
      expect(row.source.mountingSheetIds, [view.id, 'second']);
      expect(row.source.article!.id, 'article_relay');
      expect(row.position, 1);
      expect(report.layouts.single.outgoing, isEmpty);
      final cable = report.materials.singleWhere(
        (r) => r.unit == QuantityUnit.metre,
      );
      expect(cable.installed.knownBaseUnits, 2750);
      expect(cable.spare.knownBaseUnits, 500);
      expect(report.cables, isEmpty);
    },
  );

  test(
    'the cable row identifies each end, gland, length and declared cores without extrapolation',
    () {
      final p = _mounted();
      for (final language in ['cs', 'en']) {
        final rows =
            buildBom(p.copyWith(documentLanguage: language)).installation;
        final cable = rows.cables.single;
        expect(cable.source.component.id, 'run');
        expect(cable.source.component.quantity.baseUnits, 2375);
        expect(cable.cable.coreCount, 4);
        expect(cable.cable.type, 'Flexible');
        expect(cable.from.target!.component.id, 'component_W1');
        expect(cable.from.designation, '-W1');
        expect(cable.from.gland!.article!.id, 'seal');
        expect(cable.to.target, isNull);
        expect(cable.to.designation, 'Bench');
        final [a, b] = rows.layouts;
        expect(a.surface!.component.id, 'enclosure');
        expect(a.placements.single.boundsMm.width, 10);
        expect(a.placements.single.boundsMm.height, 20);
        expect(a.outgoing.single, cable);
        expect(b.outgoing, isEmpty);
        expect(
          rows.materials
              .singleWhere((m) => m.articleId == 'seal')
              .installed
              .knownBaseUnits,
          1,
        );
      }
    },
  );

  test(
    'a cable between layouts is listed at both ends, an internal or open run at neither',
    () {
      List<LayoutReport> layouts(bool together, CableEnd to) {
        final p = _mounted(together: together);
        return buildBom(
          p.copyWith(
            components: [
              for (final c in p.components)
                if (c.cable case final spec?)
                  c.copyWith(cable: spec.copyWith(to: to))
                else
                  c,
            ],
          ),
        ).installation.layouts;
      }

      const target = CableEnd(componentId: 'component_B2');
      final separate = layouts(false, target);
      expect(separate.first.outgoing.single, separate.last.outgoing.single);
      final same = layouts(true, target);
      expect(same.first.placements.map((p) => p.placement.id), ['b', 'a']);
      expect(same.first.placements.map((p) => p.position), [1, 2]);
      expect(same.last.placements, isEmpty);
      expect(same.expand((r) => r.outgoing), isEmpty);
      expect(
        layouts(false, const CableEnd()).expand((r) => r.outgoing),
        isEmpty,
      );
    },
  );
}
