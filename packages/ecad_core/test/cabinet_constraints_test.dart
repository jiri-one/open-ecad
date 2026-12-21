// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cabinet_fixture.dart';

void main() {
  test('a sheet template carries only the chosen cuts of shared stock', () {
    final base = cabinetProject(
      rails: [benchRail(length: 300)],
      stockMm: 600,
      placements: [],
    );
    final panel = base.mountingLayouts.single.copyWith(widthMm: 360);
    final second = panel.copyWith(
      id: 'door',
      rails: [benchRail(id: 'third', length: 300)],
    );
    final p = base.copyWith(mountingLayouts: [panel, second]);
    requireValidProject(p);
    final one = SheetTemplates.capture(p, p.pages.first, 'Panel');
    expect(one.content.componentById('stock')!.quantity.baseUnits, isNull);
    expect(one.content.mountingLayouts.single.rails.single.lengthMm, 300);
    final engine = ProjectEngine(p)..execute(
      SheetTemplates.copyContents(
        p,
        one.sheet,
        one.sheet.copyWith(id: 'copy', number: '3'),
        origin: one.content,
        sameDocument: false,
      ),
    );
    final next = engine.project;
    final id = next.mountingLayouts.last.rails.single.materialComponentId!;
    expect(id, isNot('stock'));
    expect(CabinetAnalysis.cutLengths(next), {'stock': 600, id: 300});
    expect(
      ProjectQueries(next).dinRails().items.last.stockStatus,
      RailStockStatus.unknown,
    );
    final article = buildBom(
      next,
    ).articles.singleWhere((a) => a.article?.id == 'profile');
    expect(article.installed.knownBaseUnits, 600);
    expect(article.installed.unknownComponentIds, {id});
    expect(article.orderBaseUnits, isNull);
    engine.execute([
      UpdateComponent(
        next
            .componentById(id)!
            .copyWith(quantity: const Quantity.millimetres(300)),
      ),
    ]);
    final row = buildBom(
      engine.project,
    ).articles.singleWhere((a) => a.article?.id == 'profile');
    expect(row.installed.knownBaseUnits, 900);
    expect(row.orderBaseUnits, 1000);
    engine.undo();
    engine.undo();
    expect(engine.project.sameContent(p), isTrue);
    final only = base.copyWith(mountingLayouts: [panel]);
    expect(
      SheetTemplates.capture(
        only,
        only.pages.first,
        'Single',
      ).content.componentById('stock')!.quantity.baseUnits,
      600,
    );
  });

  test('decimal cut lists remain exact without hiding genuine shortages', () {
    final base = cabinetProject(placements: [], rails: [], stockMm: 1000100);
    final layout = base.mountingLayouts.single.copyWith(
      widthMm: 1120,
      heightMm: 20100,
      rails: [
        for (var i = 0; i < 1000; i++)
          benchRail(id: 'profile_$i', y: 35 + i * 20.0, length: 1000.1),
      ],
    );
    final p = base.copyWith(mountingLayouts: [layout]);
    requireValidProject(p);
    final row = ProjectQueries(p).dinRails().items.first;
    expect(row.stockStatus, RailStockStatus.exact);
    expect(row.requiredStockMm, 1000100);
    expect(
      validateProject(p).map((d) => d.code),
      isNot(contains('excess_rail_stock')),
    );
    expect(
      RailStockStatus.compare(1000100.01, 1000100),
      RailStockStatus.insufficient,
    );
    expect(
      RailStockStatus.compare(1000099.99, 1000100),
      RailStockStatus.excess,
    );
  });

  test(
    'a keepout that only grazes a rail blocks short devices on both axes',
    () {
      final original = cabinetProject(placements: [], rails: []);
      final p = original.copyWith(
        components: [
          for (final c in original.components)
            if (c.id == 'one')
              c.copyWith(
                mountingSizeOverrideMm: const DimensionsMm(
                  width: 12,
                  height: 12,
                  depth: 5,
                ),
              )
            else
              c,
        ],
      );
      for (final vertical in [false, true]) {
        final rail = benchRail(vertical: vertical, length: 180);
        final area =
            vertical
                ? const RectUnits(x: 190, y: 20, width: 3, height: 180)
                : const RectUnits(x: 20, y: 40, width: 180, height: 3);
        final l = p.mountingLayouts.single.copyWith(
          rails: [rail],
          keepoutsMm: [area],
        );
        final item = benchItem.copyWith(
          centerMm: rail.point(60),
          requirements: const MountingRequirements(),
        );
        final analysis = CabinetAnalysis(ProjectResolver(p), l);
        expect(analysis.space(rail).freeMm, 0);
        expect(analysis.suggest(item), isNull);
        final engine = ProjectEngine(p);
        expect(
          () => engine.execute([
            UpdateMountingLayout(l.copyWith(placements: [item])),
          ]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'restricted_mounting_zone',
            ),
          ),
        );
        final partial = l.copyWith(
          keepoutsMm: [
            vertical ? area.copyWith(height: 60) : area.copyWith(width: 60),
          ],
        );
        final suggested =
            CabinetAnalysis(ProjectResolver(p), partial).suggest(item)!;
        expect(suggested.centerMm, rail.point(66));
        engine.execute([
          UpdateMountingLayout(partial.copyWith(placements: [suggested])),
        ]);
      }
    },
  );

  test(
    'confirmed detachment preserves the required type and warns until reattached',
    () {
      final item = benchItem.copyWith(
        requirements: const MountingRequirements(railType: 'Sample'),
      );
      final p = cabinetProject(
        rails: [benchRail(profileType: 'Sample')],
        placements: [item],
      );
      final engine = ProjectEngine(p)..execute([
        UpdateMountingLayout(
          p.mountingLayouts.single.copyWith(rails: []),
          detachRemovedRails: true,
        ),
      ]);
      final free = engine.project.mountingLayouts.single.placements.single;
      expect(free.railId, isNull);
      expect(free.requirements.railType, 'Sample');
      final d = validateProject(
        engine.project,
      ).singleWhere((d) => d.code == 'unknown_rail_type');
      expect(d.severity, DiagnosticSeverity.warning);
      expect(d.componentId, item.componentId);
      expect(d.layoutId, 'panel');
      engine.undo();
      expect(
        validateProject(engine.project).map((d) => d.code),
        isNot(contains('unknown_rail_type')),
      );
    },
  );

  test(
    'mounted parts cannot support any other surface, in either layout order',
    () {
      final p = cabinetProject();
      final panel = p.mountingLayouts.single;
      final second = MountingLayout(
        id: 'side',
        name: 'Side',
        widthMm: 130,
        heightMm: 140,
        enclosureComponentId: 'box',
      );
      for (final reverse in [true, false]) {
        final project = p.copyWith(
          mountingLayouts: reverse ? [second, panel] : [panel, second],
        );
        requireValidProject(project);
        final engine = ProjectEngine(project);
        for (final conflict in [
          second.copyWith(surfaceComponentId: 'one'),
          second.copyWith(enclosureComponentId: 'one'),
        ]) {
          expect(
            () => engine.execute([UpdateMountingLayout(conflict)]),
            throwsA(
              isA<EcadException>().having(
                (e) => e.code,
                'code',
                'invalid_placement',
              ),
            ),
          );
          expect(engine.project.sameContent(project), isTrue);
        }
      }
    },
  );

  test(
    'locked views guard effective entry only when the affected device is visible',
    () {
      for (final external in [false, true]) {
        final p = wiredTerminalProject(external: external);
        final updated =
            wiredTerminalProject(external: !external).componentById('cable')!;
        final locked = p.pages.last.copyWith(locked: true);
        final project = p.copyWith(pages: [p.pages.first, locked]);
        final engine = ProjectEngine(project);
        expect(
          () => engine.execute([UpdateComponent(updated)]),
          throwsA(
            isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
          ),
        );
        expect(engine.project.sameContent(project), isTrue);
        final cropped = locked.copyWith(
          mountingView: locked.mountingView!.copyWith(
            originMm: const Vec2(100, 0),
          ),
        );
        ProjectEngine(
          p.copyWith(pages: [p.pages.first, cropped]),
        ).execute([UpdateComponent(updated)]);
        final explicit = p.mountingLayouts.single.copyWith(
          placements: [benchItem],
        );
        ProjectEngine(
          project.copyWith(mountingLayouts: [explicit]),
        ).execute([UpdateComponent(updated)]);
      }
    },
  );
}
