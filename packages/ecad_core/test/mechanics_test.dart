// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' show Random;

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cabinet_fixture.dart';
import 'mechanics_fixture.dart';

void main() {
  final p = mechanicsProject();
  final l = p.mountingLayouts.single;
  Set<String> issues(MountingLayout layout) =>
      validateProject(
        p.copyWith(mountingLayouts: [layout]),
      ).map((d) => d.code).toSet();
  test(
    'bar losses influence sensitive-device placement only when declared positive',
    () {
      final sensitive = benchItem.copyWith(
        requirements: const MountingRequirements(heatSensitive: true),
      );
      final warm = l.copyWith(placements: [sensitive], openings: []);
      expect(issues(warm), contains('mounting_rising_heat'));
      final suggested =
          CabinetAnalysis(
            ProjectResolver(p),
            warm,
          ).suggest(sensitive, railId: 'upper')!;
      expect(suggested.centerMm.x, greaterThanOrEqualTo(210));
      for (final watts in [null, 0.0]) {
        final cold = warm.copyWith(
          busbars: [
            Busbar(
              id: 'bar',
              conductor: 'Line A',
              startMm: testBar.startMm,
              widthMm: 10,
              lengthMm: 170,
              lossWatts: watts,
            ),
          ],
        );
        expect(issues(cold), isNot(contains('mounting_rising_heat')));
        expect(
          CabinetAnalysis(
            ProjectResolver(p),
            cold,
          ).suggest(sensitive, railId: 'upper')!.centerMm.x,
          42,
        );
      }
    },
  );

  test(
    'shared busbar stock is left for confirmation in a one-surface template',
    () {
      final side = MountingLayout(
        id: 'side',
        name: 'Side',
        widthMm: 280,
        heightMm: 240,
        busbars: [testBar.copyWith(id: 'sideBar')],
      );
      final shared = p.copyWith(mountingLayouts: [l, side]);
      final template =
          SheetTemplates.capture(shared, p.pages.first, 'Panel').content;
      expect(template.componentById('metal')!.quantity.baseUnits, isNull);
      expect(template.componentById('stock')!.quantity.baseUnits, 480);
      expect(template.mountingLayouts.single.busbars.single.lengthMm, 170);
    },
  );

  test(
    'drilling sheets represent the plate without claiming hidden parts or stock',
    () {
      final p = mechanicsProject(projection: MountingProjection.drilling);
      final queries = ProjectQueries(p);
      for (final id in ['one', 'stock', 'metal']) {
        expect(queries.mounting(id).items.map((e) => e.sheetId), ['detail']);
      }
      expect(
        queries.mounting('plate').items.map((e) => e.sheetId),
        unorderedEquals(['detail', 'front']),
      );
      final drilled = p.copyWith(pages: [p.pages.first]);
      expect(
        ProjectQueries(drilled).mounting('metal').items.single.sheetId,
        isNull,
      );
      expect(
        ProjectQueries(drilled).cabinetTotals(l.id).massKg,
        closeTo(12.81, 1e-8),
      );
    },
  );

  test('view scale and side only change the conversion to paper', () {
    requireValidProject(p);
    final sheet = p.pages.first;
    final original = sheet.mountingView!;
    const point = Vec2(83, 37);
    for (final projection in MountingProjection.values) {
      for (final scale in [0.5, 1.0, 2.0, 10.0]) {
        final v = original.copyWith(
          originMm: const Vec2(12, 9),
          scaleDenominator: scale,
          projection: projection,
        );
        final t = MountingTransform(sheet, v);
        final at = t.toSheet(point);
        expect(t.toMountingMm(at).distanceTo(point), lessThan(1e-8));
        expect(
          at.x,
          closeTo(
            (projection.mirrored ? 880 : 40) +
                (projection.mirrored ? -71 : 71) * 2.5 / scale,
            1e-8,
          ),
        );
        expect(
          t.boxOrigin(testBar.bounds).x,
          t.toSheet(Vec2(projection.mirrored ? 200 : 30, 125)).x,
        );
        expect(MountingView.fromJson(v.toJson()).toJson(), v.toJson());
      }
    }
    final h = ProjectQueries(p).drilling(l.id).items.first;
    expect(h.centerMm, point);
    expect(h.fromBottomMm, 203);
    expect(h.widthMm, 4);
    expect(h.round, isTrue);
  });

  test('local cutout follows a rotated device and detaches without a jump', () {
    const h = MountingOpening(
      id: 'cut',
      centerMm: Vec2(3, 5),
      widthMm: 8,
      heightMm: 4,
      ownerId: 'second',
    );
    final engine = ProjectEngine(p);
    for (final (turn, x, y) in [
      (0, 113, 95),
      (90, 105, 93),
      (180, 107, 85),
      (270, 115, 87),
    ]) {
      final edited = l.copyWith(
        placements: [
          benchItem,
          looseItem.copyWith(
            centerMm: const Vec2(110, 90),
            rotation: turn.toDouble(),
          ),
        ],
        openings: [h],
      );
      engine.execute([UpdateMountingLayout(edited)]);
      final hole =
          MountingGeometry(engine.project.mountingLayouts.single).holes.single;
      expect(
        hole.centerMm.distanceTo(Vec2(x.toDouble(), y.toDouble())),
        lessThan(1e-8),
      );
      expect(hole.widthMm, turn % 180 == 0 ? 8 : 4);
      final loose = hole.onSurface();
      expect(loose.ownerId, isNull);
      expect(
        MountingGeometry(l).resolve(loose)!.bounds.toJson(),
        hole.bounds.toJson(),
      );
      expect(
        issues(l.copyWith(openings: [loose])),
        isNot(contains('missing_opening_owner')),
      );
    }
    expect(
      issues(l.copyWith(openings: [h])),
      contains('missing_opening_owner'),
    );
  });
  test('a vertical bar or profile uses local offsets from its start', () {
    final layout = l.copyWith(
      busbars: const [
        Busbar(
          id: 'bar',
          conductor: 'Contact',
          axis: RailAxis.vertical,
          startMm: Vec2(230, 70),
          lengthMm: 100,
          widthMm: 12,
        ),
      ],
      openings: const [
        MountingOpening(
          id: 'a',
          centerMm: Vec2(60, -1),
          widthMm: 6,
          heightMm: 4,
          ownerId: 'bar',
        ),
        MountingOpening(
          id: 'b',
          centerMm: Vec2(120, -2),
          widthMm: 4,
          ownerId: 'lower',
        ),
      ],
    );
    final holes = MountingGeometry(layout).holes;
    expect(holes.first.centerMm, const Vec2(231, 130));
    expect(holes.first.widthMm, 4);
    expect(holes.last.centerMm, const Vec2(140, 188));
    expect(issues(layout), contains('missing_busbar_material'));
    expect(issues(layout), isNot(contains('mounting_opening_obstructed')));
    expect(
      issues(
        layout.copyWith(
          openings: const [
            MountingOpening(
              id: 'o',
              centerMm: Vec2(0, 0),
              widthMm: 2,
              ownerId: 'bar',
            ),
          ],
        ),
      ),
      contains('opening_outside_surface'),
    );
  });
  test('printing an overlap does not waive other construction errors', () {
    final project = p.copyWith(
      mountingLayouts: [
        l.copyWith(
          openings: const [
            MountingOpening(id: 'a', centerMm: Vec2(90, 130), widthMm: 10),
            MountingOpening(id: 'b', centerMm: Vec2(96, 130), widthMm: 10),
          ],
        ),
      ],
    );
    final errors = validateProject(
      project,
    ).where((d) => d.severity == DiagnosticSeverity.error).map((d) => d.code);
    expect(
      errors,
      containsAll(['mounting_opening_overlap', 'mounting_opening_obstructed']),
    );
    expect(
      () => validateProjectStructure(project, forPrinting: true).toList(),
      throwsA(
        isA<EcadException>().having(
          (e) => e.code,
          'code',
          'mounting_opening_obstructed',
        ),
      ),
    );
  });

  test(
    'round openings use actual radii and the larger specified clearance',
    () {
      MountingOpening disk(String id, double x, double y, {double? d}) =>
          MountingOpening(
            id: id,
            centerMm: Vec2(x, y),
            widthMm: 10,
            clearanceMm: d,
          );
      Set<String> pair(double x, double y) => issues(
        l.copyWith(openings: [disk('a', 100, 90, d: 2), disk('b', x, y, d: 1)]),
      );
      expect(pair(112, 90), isNot(contains('mounting_opening_overlap')));
      expect(pair(111.9, 90), contains('mounting_opening_overlap'));
      expect(pair(109, 99), isNot(contains('mounting_opening_overlap')));
      expect(
        issues(l.copyWith(openings: [disk('a', 6, 90, d: 2)])),
        contains('opening_outside_surface'),
      );
      for (final y in [50.0, 130.0, 190.0]) {
        expect(
          issues(l.copyWith(openings: [disk('a', 80, y)])),
          contains('mounting_opening_obstructed'),
        );
      }
      expect(
        issues(
          l.copyWith(
            keepoutsMm: const [RectUnits(x: 206, y: 84, width: 4, height: 30)],
          ),
        ),
        contains('mounting_opening_obstructed'),
      );
    },
  );
  test('bars respect surface, rails, nearby bodies, zones and stock', () {
    Set<String> move(double x, double y) =>
        issues(l.copyWith(busbars: [testBar.copyWith(startMm: Vec2(x, y))]));
    expect(move(30, 68), contains('busbar_collision'));
    expect(move(30, 183), contains('busbar_collision'));
    expect(move(30, 216), isNot(contains('busbar_outside_surface')));
    expect(move(30, 217), contains('busbar_outside_surface'));
    expect(
      issues(
        l.copyWith(
          keepoutsMm: const [RectUnits(x: 40, y: 121, width: 2, height: 2)],
        ),
      ),
      contains('busbar_collision'),
    );
    expect(
      issues(
        l.copyWith(
          busbars: [
            testBar,
            testBar.copyWith(id: 'other', startMm: const Vec2(30, 143)),
          ],
        ),
      ),
      containsAll(['busbar_collision', 'busbar_stock_mismatch']),
    );
    expect(
      issues(
        l.copyWith(busbars: [testBar.copyWith(materialComponentId: 'stock')]),
      ),
      contains('invalid_busbar_material'),
    );
    expect(
      issues(
        l.copyWith(busbars: [testBar.copyWith(materialComponentId: 'plate')]),
      ),
      contains('invalid_busbar_material'),
    );
    expect(
      issues(
        l.copyWith(busbars: [testBar.copyWith(materialComponentId: null)]),
      ),
      contains('missing_busbar_material'),
    );
  });
  test('dimensions measure projected and aligned spans in millimetres', () {
    MountingMeasure measure(MeasureAxis axis) => MountingMeasure(
      id: 'distance',
      fromMm: const Vec2(20, 30),
      toMm: const Vec2(50, 70),
      axis: axis,
      offsetMm: -10,
    );
    final h = measure(MeasureAxis.horizontal),
        v = measure(MeasureAxis.vertical),
        d = measure(MeasureAxis.aligned);
    expect([h.lengthMm, v.lengthMm, d.lengthMm], [30, 40, 50]);
    expect(h.lineEnd, const Vec2(50, 20));
    expect(v.lineEnd, const Vec2(10, 70));
    expect(d.lineStart, const Vec2(28, 24));
    for (final end in [const Vec2(10, 35), const Vec2(320, 35)]) {
      expect(
        issues(
          l.copyWith(
            measures: [
              MountingMeasure(
                id: 'bad',
                fromMm: const Vec2(10, 10),
                toMm: end,
                axis: MeasureAxis.horizontal,
                offsetMm: 2,
              ),
            ],
          ),
        ),
        contains('invalid_mounting_measure'),
      );
    }
  });
  test('a rail opening keeps its clearance from the mounted device', () {
    MountingOpening hole(double x) => MountingOpening(
      id: 'railHole',
      ownerId: 'upper',
      centerMm: Vec2(x, 0),
      widthMm: 4,
      clearanceMm: 3,
    );
    final layout = l.copyWith(
      placements: [
        benchItem.copyWith(requirements: const MountingRequirements()),
      ],
      openings: [hole(46)],
    );
    expect(issues(layout), contains('mounting_opening_obstructed'));
    expect(
      issues(layout.copyWith(openings: [hole(45)])),
      isNot(contains('mounting_opening_obstructed')),
    );
    final proposed =
        CabinetAnalysis(ProjectResolver(p), layout).suggest(
          layout.placements.single,
          railId: 'upper',
          near: benchItem.centerMm,
        )!;
    expect(proposed.centerMm.x, closeTo(81, 1e-8));
  });

  test('the complete drilling footprint stays inside the usable area', () {
    Set<String> at(double x, double gap) => issues(
      l.copyWith(
        openings: [
          MountingOpening(
            id: 'h',
            centerMm: Vec2(x, 90),
            widthMm: 4,
            clearanceMm: gap,
          ),
        ],
      ),
    );
    expect(at(6, 0), contains('opening_outside_surface'));
    expect(at(13, 2), contains('opening_outside_surface'));
    expect(at(14, 2), isNot(contains('opening_outside_surface')));
  });

  for (final vertical in [false, true]) {
    for (final rectangular in [false, true]) {
      test(
        'drill chords leave an exact gap on a short rail ($vertical, $rectangular)',
        () {
          Vec2 at(double along, double across) =>
              vertical ? Vec2(across, along) : Vec2(along, across);
          final item = benchItem.copyWith(
            centerMm: at(78, 50),
            rotation: vertical ? 270 : 0,
            requirements: const MountingRequirements(),
          );
          final layout = l.copyWith(
            rails: [
              DinRail(
                id: 'upper',
                name: 'Test',
                lengthMm: 40,
                widthMm: 18,
                axis: vertical ? RailAxis.vertical : RailAxis.horizontal,
                startMm: at(60, 50),
                reserveStartMm: 7,
                reserveEndMm: 8,
              ),
            ],
            placements: [item],
            busbars: [],
            measures: [],
            openings: [
              const MountingOpening(
                id: 'local',
                ownerId: 'first',
                centerMm: Vec2(0, 42),
                widthMm: 4,
              ),
              MountingOpening(
                id: 'fixed',
                centerMm: at(80, rectangular ? 96.8 : 95.8),
                widthMm: rectangular && !vertical ? 1 : 4,
                heightMm:
                    !rectangular
                        ? null
                        : vertical
                        ? 1
                        : 4,
                clearanceMm: rectangular ? 1 : null,
              ),
            ],
          );
          final sample = p.copyWith(mountingLayouts: [layout]);
          requireValidProject(sample);
          final analysis = CabinetAnalysis(ProjectResolver(sample), layout);
          expect(
            analysis.suggest(item, near: item.centerMm)!.centerMm,
            item.centerMm,
          );
          final tangent = analysis.suggest(item, near: at(80, 50))!;
          expect(
            tangent.centerMm.distanceTo(at(80, 50)),
            closeTo(rectangular ? 1.57703296 : 1.2489996, 1e-6),
          );
          requireValidProject(
            sample.copyWith(
              mountingLayouts: [
                layout.copyWith(placements: [tangent]),
              ],
            ),
          );
        },
      );
    }
  }

  test(
    'a suggested position carries the local drill pattern past a fixed hole',
    () {
      final layout = l.copyWith(
        openings: const [
          MountingOpening(
            id: 'local',
            ownerId: 'first',
            centerMm: Vec2(0, 42),
            widthMm: 4,
          ),
          MountingOpening(id: 'fixed', centerMm: Vec2(150, 92), widthMm: 4),
        ],
      );
      final project = p.copyWith(mountingLayouts: [layout]);
      requireValidProject(project);
      final suggested =
          CabinetAnalysis(
            ProjectResolver(project),
            layout,
          ).suggest(benchItem, railId: 'upper', near: const Vec2(150, 50))!;
      expect((suggested.centerMm.x - 150).abs(), closeTo(4, 1e-8));
      requireValidProject(
        project.copyWith(
          mountingLayouts: [
            layout.copyWith(placements: [suggested]),
          ],
        ),
      );
    },
  );

  test('a weighed cabinet covers the device through an unweighed plate', () {
    const chain = {'one': 'plate', 'plate': 'box'};
    final sample = p.copyWith(
      components: [
        for (final c in p.components)
          if (chain[c.id] case final parent?)
            c.copyWith(
              procurement: Procurement(
                source: ProcurementSource.included,
                includedInComponentId: parent,
              ),
            )
          else
            c,
      ],
      articles: [
        for (final a in p.articles)
          if (a.id == 'part_box' || a.id == 'part_plate')
            a.copyWith(
              massKg: a.id == 'part_box' ? 8 : null,
              composition: ArticleComposition(
                parts: [
                  ArticlePart(
                    articleId: a.id == 'part_box' ? 'part_plate' : 'part_one',
                    role: ArticlePartRole.assemblyMember,
                  ),
                ],
              ),
            )
          else
            a,
      ],
    );
    requireValidProject(sample);
    final totals = ProjectQueries(sample).cabinetTotals(l.id);
    expect(totals.massKg, closeTo(9.81, 1e-8));
    expect(totals.lossWatts, 14);
    expect(
      totals.items.where((i) => i.massIncludedInId == 'box').map((i) => i.id),
      ['plate', 'first'],
    );
    expect(buildBom(sample).breakdown.map((r) => r.knownPieces.toInt()), [
      1,
      1,
    ]);
    final face = CabinetTotals.forLayout(
      ProjectResolver(sample),
      sample.mountingLayouts.single,
      wholeEnclosure: false,
    );
    expect(face.missingMass.single.id, 'plate');
    expect(face.knownMassKg, closeTo(2.81, 1e-8));
  });

  test(
    'nested supplies match a recursive count independent of input order',
    () {
      final random = Random(519);
      for (var trial = 0; trial < 80; trial++) {
        final n = 4 + random.nextInt(14);
        final parent = [-1, for (var i = 1; i < n; i++) random.nextInt(i)];
        final kg = List.generate(
          n,
          (i) => random.nextInt(3) == 0 ? null : i + 1.0,
        );
        final included = List.generate(
          n,
          (i) => i > 0 && random.nextInt(4) != 0,
        );
        final articles = [
          for (var i = 0; i < n; i++)
            Article(
              id: 'a$i',
              name: 'Test $i',
              unit: QuantityUnit.piece,
              massKg: kg[i],
              composition: ArticleComposition(
                parts: [
                  for (var j = i + 1; j < n; j++)
                    if (parent[j] == i)
                      ArticlePart(
                        articleId: 'a$j',
                        role: ArticlePartRole.assemblyMember,
                      ),
                ],
              ),
            ),
        ]..shuffle(random);
        final components = [
          for (var i = 0; i < n; i++)
            Component(
              id: 'c$i',
              designation: '-N$i',
              articleId: 'a$i',
              mountingSizeOverrideMm: const DimensionsMm(
                width: 8,
                height: 8,
                depth: 8,
              ),
              procurement:
                  included[i]
                      ? Procurement(
                        source: ProcurementSource.included,
                        includedInComponentId: 'c${parent[i]}',
                      )
                      : const Procurement(),
            ),
        ]..shuffle(random);
        final sample = p.copyWith(
          articles: articles,
          components: components,
          mountingLayouts: [
            l.copyWith(
              enclosureComponentId: 'c0',
              surfaceComponentId: 'c1',
              rails: [],
              busbars: [],
              openings: [],
              placements: [
                for (var i = 2; i < n; i++)
                  MountingPlacement(
                    id: 'u$i',
                    componentId: 'c$i',
                    centerMm: Vec2(20 + i * 12.0, 90),
                  ),
              ],
            ),
          ],
        );
        requireValidProject(sample);
        final counts = <String, int>{};
        var mass = 0.0, missing = 0;
        void visit(int i, bool weighed, int copies) {
          if (!weighed) {
            if (kg[i] == null) {
              missing++;
            } else {
              mass += kg[i]!;
            }
          }
          for (var j = 1; j < n; j++) {
            if (parent[j] != i) continue;
            counts['a$j'] = copies;
            visit(
              j,
              included[j] && (weighed || kg[i] != null),
              copies + (included[j] ? 0 : 1),
            );
          }
        }

        visit(0, false, 1);
        final totals = ProjectQueries(sample).cabinetTotals(l.id);
        expect(totals.knownMassKg, mass);
        expect(totals.missingMass.length, missing);
        expect({
          for (final row in buildBom(sample).breakdown)
            row.article.id: row.knownPieces.toInt(),
        }, counts);
      }
    },
  );

  test(
    'an explicitly included assembly member shares mass but keeps its losses',
    () {
      CabinetTotals totals(
        ArticlePartRole role, {
        bool included = true,
        bool withDevice = false,
      }) {
        final child = const Procurement(
          source: ProcurementSource.included,
          includedInComponentId: 'box',
        );
        final sample = p.copyWith(
          components: [
            for (final c in p.components)
              if (included && {'one', 'plate'}.contains(c.id))
                c.copyWith(procurement: child)
              else
                c,
          ],
          articles: [
            for (final a in p.articles)
              if (a.id == 'part_box')
                a.copyWith(
                  composition: ArticleComposition(
                    parts: [
                      ArticlePart(articleId: 'part_plate', role: role),
                      if (withDevice)
                        const ArticlePart(
                          articleId: 'part_one',
                          role: ArticlePartRole.assemblyMember,
                        ),
                    ],
                  ),
                )
              else
                a,
          ],
        );
        requireValidProject(sample);
        return ProjectQueries(sample).cabinetTotals(l.id);
      }

      final all = totals(ArticlePartRole.assemblyMember);
      expect(all.massKg, closeTo(10.81, 1e-8));
      expect(
        all.items
            .singleWhere((i) => i.id == 'plate')
            .toJson()['massIncludedInId'],
        'box',
      );
      expect(all.lossWatts, 14);
      final complete = totals(ArticlePartRole.assemblyMember, withDevice: true);
      expect(complete.massKg, closeTo(9.81, 1e-8));
      expect(complete.lossWatts, 14);
      expect(
        totals(ArticlePartRole.requiredAccessory).massKg,
        closeTo(12.81, 1e-8),
      );
      expect(
        totals(ArticlePartRole.assemblyMember, included: false).massKg,
        closeTo(12.81, 1e-8),
      );
    },
  );

  test('zero mass is distinct from an unspecified mass', () {
    final zero = p.copyWith(
      articles: [for (final a in p.articles) a.copyWith(massKg: 0)],
    );
    requireValidProject(zero);
    expect(ProjectQueries(zero).cabinetTotals(l.id).massKg, 0);
    expect(
      ProjectQueries(
        p.copyWith(
          articles: [for (final a in p.articles) a.copyWith(massKg: null)],
        ),
      ).cabinetTotals(l.id).massKg,
      isNull,
    );
  });
  test('one physical cabinet counts actual cuts, plates and devices once', () {
    final q = ProjectQueries(p);
    final all = q.cabinetTotals('panel');
    expect(all.items, hasLength(6));
    expect(all.massKg, closeTo(12.81, 1e-8));
    expect(all.lossWatts, 14);
    final other = MountingLayout(
      id: 'extra',
      name: 'Other side',
      widthMm: 110,
      heightMm: 110,
      enclosureComponentId: 'box',
      placements: [looseItem.copyWith(centerMm: const Vec2(50, 50))],
    );
    final shared = p.copyWith(mountingLayouts: [l, other]);
    requireValidProject(shared);
    final both = ProjectQueries(shared);
    expect(both.cabinetTotals(other.id), same(both.cabinetTotals(l.id)));
    final part = both.cabinetTotals(other.id);
    expect(part.knownMassKg, closeTo(12.81, 1e-8));
    expect(part.knownLossWatts, 14);
    expect(part.missingMass.single.componentId, 'two');
    expect(part.missingLoss.single.componentId, 'two');
    expect(part.toJson(), isNot(contains('massKg')));
    expect(part.toJson(), isNot(contains('lossWatts')));
    final face = CabinetTotals.forLayout(
      ProjectResolver(shared),
      l,
      wholeEnclosure: false,
    );
    expect(face.massKg, closeTo(4.81, 1e-8));
    expect(face.lossWatts, 14);
    final zero = other.copyWith(
      placements: [
        other.placements.single.copyWith(
          requirements: const MountingRequirements(lossWatts: 0),
        ),
      ],
    );
    final independent = shared.copyWith(
      mountingLayouts: [l, zero.copyWith(enclosureComponentId: null)],
    );
    expect(ProjectQueries(independent).cabinetTotals(other.id).lossWatts, 0);
    expect(
      ProjectQueries(independent).cabinetTotals(l.id).massKg,
      closeTo(12.81, 1e-8),
    );
  });

  test(
    'unknown loss and stock are explicit and a mass never defaults from geometry',
    () {
      final bare = p.copyWith(
        mountingLayouts: [
          l.copyWith(
            busbars: const [
              Busbar(
                id: 'bar',
                conductor: 'Alfa',
                startMm: Vec2(30, 130),
                widthMm: 10,
                lengthMm: 170,
              ),
            ],
          ),
        ],
      );
      final all = ProjectQueries(bare).cabinetTotals(l.id);
      expect(all.missingMass.single.id, 'bar');
      expect(all.missingLoss.single.id, 'bar');
      expect(all.lossWatts, isNull);
      expect(all.knownLossWatts, 12);
      final invalid = p.copyWith(
        articles: [for (final a in p.articles) a.copyWith(massKg: -1)],
      );
      expect(
        validateProject(invalid).map((d) => d.code),
        contains('invalid_mass'),
      );
    },
  );

  test(
    'editing mechanics is atomic, replayable, and leaves electrical records intact',
    () {
      final engine = ProjectEngine(p);
      final edit = UpdateMountingLayout(
        l.copyWith(
          busbars: [testBar.copyWith(startMm: const Vec2(60, 130))],
          measures: [],
        ),
      );
      engine.execute([edit]);
      final next = engine.project;
      expect(
        ProjectQueries(next).drilling(l.id).items.last.centerMm,
        const Vec2(140, 130),
      );
      expect(
        next.components.map((c) => c.toJson()),
        p.components.map((c) => c.toJson()),
      );
      expect(next.pages.map((s) => s.toJson()), p.pages.map((s) => s.toJson()));
      final replay = ProjectEngine(p)
        ..execute([EcadCommand.fromJson(jsonDecode(jsonEncode(edit)))]);
      expect(replay.project.sameContent(next), isTrue);
      expect(
        EcadProject.fromJson(jsonDecode(jsonEncode(next))).sameContent(next),
        isTrue,
      );
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
      engine.redo();
      expect(engine.project.sameContent(next), isTrue);
      expect(
        () => engine.execute([UpdateMountingLayout(l.copyWith(busbars: []))]),
        throwsA(isA<EcadException>()),
      );
      expect(engine.project.sameContent(next), isTrue);
      expect(
        () => ProjectEngine(mechanicsProject(locked: true)).execute([edit]),
        throwsA(isA<EcadException>()),
      );
    },
  );
  test(
    'templates rewrite opening, busbar, stock and dimension identities together',
    () {
      final source = mechanicsProject(
        projection: MountingProjection.rearDrilling,
      );
      final sheet = source.pages.first;
      final captured =
          SheetTemplates.capture(source, sheet, 'Mechanics').content;
      final copy =
          SchematicSelection(captured, Vec2.zero)
              .prepareCopy(source, sheet, sameDocument: false, wholeSheet: true)
              .preview;
      requireValidProject(copy);
      final clone = copy.mountingLayouts.single;
      expect(
        clone.detailIds.toSet().intersection(l.detailIds.toSet()),
        isEmpty,
      );
      expect(clone.openings.first.ownerId, clone.placements.single.id);
      expect(clone.openings.last.ownerId, clone.busbars.single.id);
      expect(clone.busbars.single.materialComponentId, isNot('metal'));
      expect(clone.measures.single.lengthMm, 170);
      expect(
        copy.pages.first.mountingView!.projection,
        MountingProjection.rearDrilling,
      );
      expect(
        ProjectQueries(copy).cabinetTotals(clone.id).massKg,
        closeTo(12.81, 1e-8),
      );
    },
  );
}
