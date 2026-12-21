// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cabinet_fixture.dart';

CabinetAnalysis analysis(EcadProject p) =>
    CabinetAnalysis(ProjectResolver(p), p.mountingLayouts.single);
Set<String> codes(EcadProject p) =>
    validateProject(p).map((d) => d.code).toSet();
Matcher fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('two views share the same cuts and stock, including end reserves', () {
    final p = cabinetProject();
    requireValidProject(p);
    final queries = ProjectQueries(p);
    final first = queries.dinRails(window: const QueryWindow(limit: 1));
    expect(first.nextOffset, 1);
    final row = first.items.single;
    expect(row.space.spans, [
      (start: 12.0, end: 44.0),
      (start: 74.0, end: 222.0),
    ]);
    expect(row.space.freeMm, 180);
    expect(row.space.longestMm, 148);
    expect(row.requiredStockMm, 480);
    expect(
      queries
          .dinRails(window: const QueryWindow(offset: 1))
          .items
          .single
          .space
          .freeMm,
      210,
    );
    for (final id in ['stock', 'plate', 'box', 'one']) {
      expect(queries.mounting(id).items.map((r) => r.sheetId), [
        'detail',
        'front',
      ]);
      expect(ProjectResolver(p).componentInUse(id), isTrue);
    }
    final rowInBom = buildBom(
      p,
    ).articles.singleWhere((a) => a.article?.id == 'profile');
    expect(rowInBom.installed.knownBaseUnits, 480);
    expect(rowInBom.orderBaseUnits, 1000);
    expect(codes(p), isNot(contains('insufficient_rail_stock')));
    expect(
      codes(cabinetProject(stockMm: 479)),
      contains('insufficient_rail_stock'),
    );
    expect(
      codes(cabinetProject(stockMm: null)),
      contains('unknown_rail_stock'),
    );
    expect(
      codes(cabinetProject(rails: [benchRail(stock: null)])),
      contains('missing_rail_material'),
    );
  });

  test(
    'two surfaces use one enclosure and share the required profile length',
    () {
      final p = cabinetProject();
      final second = p.mountingLayouts.single.copyWith(
        id: 'other',
        surfaceComponentId: null,
        rails: [benchRail(id: 'third')],
        placements: [],
      );
      final both = p.copyWith(mountingLayouts: [...p.mountingLayouts, second]);
      expect(codes(both), contains('insufficient_rail_stock'));
      expect(CabinetAnalysis.cutLengths(both), {'stock': 720});
      expect(
        buildBom(both).articles
            .singleWhere((a) => a.componentIds.contains('box'))
            .installed
            .knownBaseUnits,
        1,
      );
      expect(
        ProjectQueries(both)
            .mounting('stock')
            .items
            .where((r) => r.sheetId == null)
            .single
            .layoutId,
        'other',
      );
    },
  );

  test('missing material follows the individual rail across edits', () {
    final original = cabinetProject(
      rails: [benchRail(stock: null), benchRail(id: 'lower', y: 190)],
    );
    final updated = cabinetProject(
      rails: [benchRail(), benchRail(id: 'lower', y: 190, stock: null)],
    );
    final delta = ProjectFindings(
      updated,
    ).changesSince(ProjectFindings(original));
    expect(delta.resolved.single.key.relatedId, 'upper');
    expect(delta.introduced.single.key.relatedId, 'lower');
    expect(delta.introduced.single.key.code, 'missing_rail_material');
    final renamed = original.copyWith(
      mountingLayouts: [
        original.mountingLayouts.single.copyWith(
          rails: [
            DinRail.fromJson({
              ...benchRail(stock: null).toJson(),
              'name': 'Revised profile',
            }),
            benchRail(id: 'lower', y: 190),
          ],
        ),
      ],
    );
    expect(
      ProjectFindings(
        renamed,
      ).changesSince(ProjectFindings(original)).introduced,
      isEmpty,
    );
  });

  test('fits flush on either side using the larger of facing clearances', () {
    final p = cabinetProject();
    final a = analysis(p);
    for (final (x, expected) in [(71.0, 54.0), (85.0, 104.0)]) {
      final result = a.suggest(looseItem, railId: 'upper', near: Vec2(x, 55))!;
      expect(result.centerMm, Vec2(expected, 50));
      expect(result.railId, 'upper');
      requireValidProject(cabinetProject(placements: [benchItem, result]));
    }
    final part = looseItem.copyWith(
      requirements: const MountingRequirements(
        clearanceMm: MountingMargins(left: 8),
      ),
    );
    expect(
      a.suggest(part, near: const Vec2(104, 50))!.centerMm,
      const Vec2(108, 50),
    );
    expect(p.mountingLayouts.single.placements, [benchItem]);
  });

  test('an exact fit is possible even with no other free centre', () {
    final rail = benchRail(length: 50);
    final p = cabinetProject(rails: [rail], placements: []);
    final fit = analysis(p).suggest(looseItem)!;
    expect(fit.centerMm, const Vec2(42, 50));
    final full = cabinetProject(rails: [rail], placements: [fit]);
    requireValidProject(full);
    expect(analysis(full).space(rail).spans, isEmpty);
    expect(analysis(full).suggest(benchItem), isNull);
    final almost = cabinetProject(
      rails: [benchRail(length: 49.99)],
      placements: [],
    );
    expect(analysis(almost).suggest(looseItem), isNull);
  });

  test('free length is not interchangeable with one uninterrupted span', () {
    final rail = benchRail(length: 80);
    final p = cabinetProject(
      rails: [rail],
      placements: [
        benchItem.copyWith(
          centerMm: const Vec2(57, 50),
          requirements: const MountingRequirements(),
        ),
      ],
    );
    expect(analysis(p).space(rail).freeMm, 30);
    expect(analysis(p).space(rail).longestMm, 15);
    expect(analysis(p).suggest(looseItem), isNull);
  });

  test('vertical profile, quarter turn and end reserves are in surface mm', () {
    final r = benchRail(vertical: true, length: 190);
    final p = cabinetProject(rails: [r], placements: []);
    final candidate = looseItem.copyWith(
      rotation: 90,
      requirements: const MountingRequirements(
        clearanceMm: MountingMargins(left: 8),
        entry: CableEntry.top,
      ),
    );
    final fit = analysis(p).suggest(candidate)!;
    expect(fit.centerMm, const Vec2(200, 50));
    expect(fit.clearanceMm.top, 8);
    final q = cabinetProject(rails: [r], placements: [fit]);
    requireValidProject(q);
    expect(analysis(q).space(r).freeMm, 132);
    final lower = analysis(q).suggest(
      benchItem.copyWith(
        requirements: const MountingRequirements(entry: CableEntry.bottom),
      ),
    );
    expect(lower!.centerMm, const Vec2(200, 174));
    expect(
      analysis(q).suggest(fit, near: fit.centerMm)!.centerMm,
      fit.centerMm,
    );
  });

  test(
    'the top and bottom entries and heat plume influence only proposals',
    () {
      final p = cabinetProject(
        placements: [],
        rails: [benchRail(id: 'lower', y: 190), benchRail()],
      );
      for (final entry in [CableEntry.top, CableEntry.bottom]) {
        final item = looseItem.copyWith(
          requirements: MountingRequirements(entry: entry),
        );
        expect(
          analysis(p).suggest(item)!.railId,
          entry == CableEntry.top ? 'upper' : 'lower',
        );
      }
      expect(
        analysis(p)
            .suggest(
              benchItem.copyWith(
                requirements: const MountingRequirements(lossWatts: 3),
              ),
            )!
            .railId,
        'upper',
      );
      final sensitive = looseItem.copyWith(
        centerMm: const Vec2(80, 50),
        requirements: const MountingRequirements(
          heatSensitive: true,
          entry: CableEntry.unknown,
        ),
      );
      final source = benchItem.copyWith(
        centerMm: const Vec2(80, 190),
        railId: 'lower',
      );
      final q = cabinetProject(placements: [source, sensitive]);
      requireValidProject(q);
      expect(
        codes(q),
        containsAll([
          'mounting_rising_heat',
          'distant_cable_entry',
          'unknown_cable_entry',
        ]),
      );
      final safe =
          analysis(
            q,
          ).suggest(sensitive, railId: 'upper', near: const Vec2(80, 50))!;
      expect(safe.centerMm.x, 60);
      expect(
        codes(cabinetProject(placements: [source, safe])),
        isNot(contains('mounting_rising_heat')),
      );
      expect(q.mountingLayouts.single.placements, [source, sensitive]);
      final unknown = source.copyWith(
        requirements: const MountingRequirements(),
      );
      expect(
        codes(cabinetProject(placements: [unknown, sensitive])),
        isNot(contains('mounting_rising_heat')),
      );
      final bottom = benchItem.copyWith(
        requirements: const MountingRequirements(entry: CableEntry.bottom),
      );
      expect(
        codes(cabinetProject(placements: [bottom])),
        contains('distant_cable_entry'),
      );
    },
  );

  test(
    'front access adds rail depth and the upper boundary needs cooling space',
    () {
      final item = looseItem.copyWith(
        requirements: const MountingRequirements(frontMm: 12),
      );
      final a = analysis(cabinetProject());
      expect(a.depthFor(item, a.rails['upper']), (
        minimumMm: 65.0,
        complete: true,
      ));
      expect(a.suggest(item), isNotNull);
      expect(
        a.suggest(
          looseItem.copyWith(
            requirements: const MountingRequirements(frontMm: 13),
          ),
        ),
        isNull,
      );
      final hot = looseItem.copyWith(
        requirements: const MountingRequirements(
          clearanceMm: MountingMargins(top: 18),
          lossWatts: 22,
        ),
      );
      expect(a.suggest(hot)!.railId, 'lower');
      expect(a.suggest(hot, railId: 'upper'), isNull);
      expect(
        codes(
          cabinetProject(
            placements: [hot.copyWith(centerMm: const Vec2(100, 50))],
          ),
        ),
        contains('mounting_clearance'),
      );
      expect(
        codes(
          cabinetProject(
            placements: [
              looseItem.copyWith(
                requirements: const MountingRequirements(frontMm: 21),
              ),
            ],
          ),
        ),
        contains('mounting_depth_exceeded'),
      );
    },
  );

  test('incomplete depth cannot hide a known obstruction', () {
    final unknown = DinRail.fromJson(benchRail().toJson()..remove('depthMm'));
    final p = cabinetProject(rails: [unknown]);
    expect(codes(p), contains('unknown_mounting_depth'));
    final item = looseItem.copyWith(
      requirements: const MountingRequirements(frontMm: 21),
    );
    expect(analysis(p).suggest(item), isNull);
    expect(
      codes(
        cabinetProject(
          rails: [unknown],
          placements: [
            item.copyWith(centerMm: const Vec2(120, 50), railId: 'upper'),
          ],
        ),
      ),
      containsAll(['unknown_mounting_depth', 'no_rail_space']),
    );
    final tall = DinRail.fromJson({...benchRail().toJson(), 'depthMm': 66});
    expect(
      codes(cabinetProject(rails: [tall], placements: [])),
      contains('rail_depth_exceeded'),
    );
    for (final invalid in const [
      MountingRequirements(frontMm: -1),
      MountingRequirements(clearanceMm: MountingMargins(bottom: -1)),
      MountingRequirements(lossWatts: double.infinity),
    ]) {
      expect(
        analysis(p).suggest(looseItem.copyWith(requirements: invalid)),
        isNull,
      );
    }
    expect(analysis(p).suggest(looseItem.copyWith(rotation: 45)), isNull);
  });

  test('cropping a profile hides it on that sheet only', () {
    final p = cabinetProject();
    final detail = p.pages.last;
    final cropped = p.copyWith(
      pages: [
        p.pages.first,
        detail.copyWith(
          mountingView: const MountingView(
            layoutId: 'panel',
            originMm: Vec2(20, 100),
            viewport: RectUnits(x: 40, y: 40, width: 220, height: 40),
          ),
        ),
      ],
    );
    requireValidProject(cropped);
    final queries = ProjectQueries(cropped);
    expect(queries.mounting('stock').items.single.sheetId, 'front');
    expect(queries.mounting('one').items.single.sheetId, 'front');
    expect(queries.mounting('box').items.map((r) => r.sheetId), [
      'detail',
      'front',
    ]);
    final renamed = cropped.copyWith(
      components: [
        for (final c in cropped.components)
          c.id == 'stock' ? c.copyWith(designation: 'Section B') : c,
      ],
    );
    requireValidProject(renamed);
    expect(CabinetAnalysis.cutLengths(renamed), {'stock': 480});
    expect(analysis(renamed).space(benchRail()).freeMm, 180);
    final spare = renamed.copyWith(
      components: [
        for (final c in renamed.components)
          c.id == 'stock' ? c.copyWith(usage: ComponentUsage.spare) : c,
      ],
    );
    expect(codes(spare), contains('invalid_rail_material'));
  });

  test(
    'unassigned rails and loose placements retain independent identities',
    () {
      final p = cabinetProject(
        placements: [looseItem],
        rails: [benchRail(stock: null)],
      );
      final standalone = p.copyWith(
        mountingLayouts: [
          p.mountingLayouts.single.copyWith(
            surfaceComponentId: null,
            enclosureComponentId: null,
          ),
        ],
      );
      requireValidProject(standalone);
      expect(analysis(standalone).space(benchRail()).freeMm, 210);
      expect(ProjectQueries(standalone).mounting('plate').items, isEmpty);
      expect(CabinetAnalysis.cutLengths(standalone), isEmpty);
      final q = cabinetProject(
        placements: [
          looseItem.copyWith(centerMm: const Vec2(115, 50)),
          benchItem.copyWith(railId: null, centerMm: const Vec2(120, 50)),
        ],
      );
      requireValidProject(q);
      expect(codes(q), contains('mounting_overlap'));
      expect(analysis(q).space(benchRail()).freeMm, 180);
    },
  );

  for (final vertical in [false, true]) {
    test(
      'a rail carries every attached component once, vertical = $vertical',
      () {
        final rail = benchRail(vertical: vertical, length: 180);
        final a = benchItem.copyWith(centerMm: rail.point(42));
        final b = looseItem.copyWith(
          centerMm: rail.point(115),
          rotation: 90,
          railId: rail.id,
        );
        final free = looseItem.copyWith(
          id: 'fixed',
          componentId: 'three',
          centerMm: const Vec2(65, 180),
        );
        final project = cabinetProject(rails: [rail], placements: [a, b, free]);
        final original = project.mountingLayouts.single;
        final delta = vertical ? const Vec2(-16, 9) : const Vec2(24, 18);
        final moved = rail.copyWith(startMm: rail.startMm + delta);
        final command = UpdateMountingLayout(original.copyWith(rails: [moved]));
        final engine = ProjectEngine(project)..execute([command]);
        final actual = engine.project.mountingLayouts.single;
        expect(actual.placements[0].centerMm, a.centerMm + delta);
        expect(actual.placements[1].centerMm, b.centerMm + delta);
        expect(actual.placements[1].rotation, 90);
        expect(actual.placements[2], same(free));
        expect(actual.placements[0].requirements, same(a.requirements));
        expect(
          analysis(engine.project).space(moved).spans,
          analysis(project).space(rail).spans,
        );
        for (final raw in [command, UpdateMountingLayout(actual)]) {
          final replay = ProjectEngine(project)
            ..execute([EcadCommand.fromJson(jsonDecode(jsonEncode(raw)))]);
          expect(replay.project.sameContent(engine.project), isTrue);
        }
        final saved = engine.project;
        engine.undo();
        expect(engine.project.sameContent(project), isTrue);
        engine.redo();
        expect(engine.project.sameContent(saved), isTrue);
        final remove = actual.copyWith(rails: []);
        expect(
          () => engine.execute([UpdateMountingLayout(remove)]),
          fails('rail_detach_required'),
        );
        final deletion = UpdateMountingLayout(remove, detachRemovedRails: true);
        engine.execute([
          EcadCommand.fromJson(jsonDecode(jsonEncode(deletion))),
        ]);
        final left = engine.project.mountingLayouts.single;
        expect(left.rails, isEmpty);
        expect(
          left.placements.map((p) => p.toJson()),
          actual.placements.map((p) => p.copyWith(railId: null).toJson()),
        );
        expect(
          engine.project.components.map((c) => c.id),
          project.components.map((c) => c.id),
        );
        engine.undo();
        expect(engine.project.sameContent(saved), isTrue);
      },
    );
  }

  test('conflicts prevent the entire rail edit, including loss of a body', () {
    final p = cabinetProject(
      placements: [
        benchItem,
        looseItem.copyWith(centerMm: const Vec2(102, 110)),
      ],
    );
    final l = p.mountingLayouts.single;
    final e = ProjectEngine(p);
    for (final x in [80.0, 87.0]) {
      final rail = l.rails.first.copyWith(startMm: Vec2(x - 60, 110));
      expect(
        () => e.execute([
          UpdateMountingLayout(l.copyWith(rails: [rail, l.rails.last])),
        ]),
        fails('no_rail_space'),
      );
      expect(e.project, same(p));
    }
    expect(
      () => e.execute([
        UpdateMountingLayout(
          l.copyWith(rails: [], placements: [looseItem]),
          detachRemovedRails: true,
        ),
      ]),
      fails('rail_move_conflict'),
    );
    expect(e.project, same(p));
    final locked = ProjectEngine(cabinetProject(locked: true));
    expect(
      () => locked.execute([
        UpdateMountingLayout(
          locked.project.mountingLayouts.single.copyWith(
            rails: [benchRail(y: 100)],
          ),
        ),
      ]),
      fails('locked_sheet'),
    );
  });

  test('named profiles and mounting heights constrain both axes', () {
    final p = cabinetProject(
      placements: [],
      rails: [
        benchRail(profileType: 'Alpha'),
        benchRail(id: 'lower', y: 190, profileType: 'Beta'),
      ],
    );
    final surface = p.mountingLayouts.single.copyWith(floorOffsetMm: 450);
    final q = p.copyWith(mountingLayouts: [surface]);
    final item = looseItem.copyWith(
      requirements: const MountingRequirements(
        railType: 'beta',
        minHeightMm: 500,
        maxHeightMm: 520,
      ),
    );
    final fit = analysis(q).suggest(item)!;
    expect(fit.railId, 'lower');
    expect(surface.heightAboveFloor(fit.centerMm), 500);
    expect(analysis(p).suggest(item), isNull);
    expect(
      codes(
        p.copyWith(
          mountingLayouts: [
            surface.copyWith(floorOffsetMm: null, placements: [fit]),
          ],
        ),
      ),
      contains('unknown_mounting_height'),
    );
    expect(
      codes(
        q.copyWith(
          mountingLayouts: [
            surface.copyWith(
              placements: [
                fit.copyWith(centerMm: const Vec2(70, 50), railId: 'upper'),
              ],
            ),
          ],
        ),
      ),
      containsAll(['mounting_height_exceeded', 'rail_type_mismatch']),
    );
    final upright = surface.copyWith(
      rails: [benchRail(vertical: true, length: 190, profileType: 'Beta')],
    );
    final vertical = analysis(q.copyWith(mountingLayouts: [upright]));
    expect(vertical.suggest(item)!.centerMm, const Vec2(200, 170));
    expect(
      vertical.suggest(item, near: const Vec2(200, 173))!.centerMm,
      const Vec2(200, 173),
    );
    final engine = ProjectEngine(
      q.copyWith(
        mountingLayouts: [
          surface.copyWith(placements: [fit]),
        ],
      ),
    );
    expect(
      () => engine.execute([
        UpdateMountingLayout(
          engine.project.mountingLayouts.single.copyWith(
            rails: [
              surface.rails.first,
              benchRail(id: 'lower', y: 195, profileType: 'Beta'),
            ],
          ),
        ),
      ]),
      fails('mounting_height_exceeded'),
    );
    expect(
      codes(q.copyWith(mountingLayouts: [surface.copyWith(floorOffsetMm: -1)])),
      contains('invalid_floor_offset'),
    );
    expect(
      analysis(q).suggest(
        item.copyWith(
          requirements: const MountingRequirements(
            minHeightMm: 30,
            maxHeightMm: 20,
          ),
        ),
      ),
      isNull,
    );
  });

  test(
    'keepouts exclude bodies and their clearance, with exact edge contact',
    () {
      const zone = RectUnits(x: 32, y: 65, width: 60, height: 15);
      final p = cabinetProject(placements: []);
      final l = p.mountingLayouts.single.copyWith(keepoutsMm: [zone]);
      final q = p.copyWith(mountingLayouts: [l]);
      requireValidProject(q);
      final fit = analysis(q).suggest(benchItem, railId: 'upper')!;
      expect(fit.centerMm, const Vec2(108, 50));
      expect(
        ProjectQueries(q).mountingZones(l.id).items.single.toJson(),
        zone.toJson(),
      );
      requireValidProject(
        q.copyWith(
          mountingLayouts: [
            l.copyWith(placements: [fit]),
          ],
        ),
      );
      final engine = ProjectEngine(q);
      for (final update in [
        l.copyWith(placements: [benchItem]),
        l.copyWith(placements: [fit.copyWith(centerMm: const Vec2(107, 50))]),
      ]) {
        expect(
          () => engine.execute([UpdateMountingLayout(update)]),
          fails('restricted_mounting_zone'),
        );
        expect(engine.project, same(q));
      }
      expect(
        codes(
          q.copyWith(
            mountingLayouts: [
              l.copyWith(keepoutsMm: [zone.copyWith(width: 0)]),
            ],
          ),
        ),
        contains('invalid_mounting_zone'),
      );
      expect(
        EcadProject.fromJson(jsonDecode(jsonEncode(q))).sameContent(q),
        isTrue,
      );
      expect(q.sameContent(p), isFalse);
    },
  );

  test(
    'a side panel uses its plate dimensions independently of the enclosure',
    () {
      final sample = cabinetProject();
      final side = sample.mountingLayouts.single.copyWith(
        name: 'Side',
        widthMm: 450,
        surfaceComponentId: null,
      );
      final project = sample.copyWith(
        mountingLayouts: [side],
        components: [
          for (final c in sample.components)
            if (c.id == 'box' || c.id == 'plate')
              c.copyWith(
                mountingSizeOverrideMm: const DimensionsMm(
                  width: 300,
                  height: 600,
                  depth: 500,
                ),
              )
            else
              c,
        ],
      );
      expect(codes(project), isNot(contains('cabinet_size_exceeded')));
      final assigned = project.copyWith(
        mountingLayouts: [side.copyWith(surfaceComponentId: 'plate')],
      );
      expect(
        validateProject(
          assigned,
        ).singleWhere((d) => d.code == 'cabinet_size_exceeded').componentId,
        'plate',
      );
    },
  );

  test(
    'a restricted area across the rail removes only that part of its span',
    () {
      final p = cabinetProject(placements: []);
      final layout = p.mountingLayouts.single.copyWith(
        keepoutsMm: const [RectUnits(x: 40, y: 30, width: 30, height: 40)],
      );
      final project = p.copyWith(mountingLayouts: [layout]);
      requireValidProject(project);
      final a = analysis(project);
      expect(a.space(layout.rails.first).spans, [
        (start: 12.0, end: 20.0),
        (start: 50.0, end: 222.0),
      ]);
      expect(
        a.suggest(looseItem, railId: 'upper')!.centerMm,
        const Vec2(80, 50),
      );
      expect(a.space(layout.rails.last).freeMm, 210);
    },
  );

  test('an external cable at either terminal end requires a direction', () {
    for (final reversed in [false, true]) {
      final external = wiredTerminalProject(reversed: reversed);
      requireValidProject(external);
      expect(
        validateProject(
          external,
        ).singleWhere((d) => d.code == 'unknown_cable_entry').componentId,
        'one',
      );
      final layout = external.mountingLayouts.single;
      final confirmed = external.copyWith(
        mountingLayouts: [
          layout.copyWith(placements: [benchItem]),
        ],
      );
      expect(codes(confirmed), isNot(contains('unknown_cable_entry')));
      final internal = wiredTerminalProject(
        reversed: reversed,
        external: false,
      );
      requireValidProject(internal);
      expect(codes(internal), isNot(contains('unknown_cable_entry')));
    }
  });

  test('parallel profiles yield in batches and check both axes', () {
    const count = 18000;
    final original = cabinetProject(rails: [], placements: []);
    final layout = original.mountingLayouts.single.copyWith(
      heightMm: count * 20.0 + 40,
      rails: [
        for (var i = 0; i < count; i++)
          benchRail(id: 'line$i', y: 30 + i * 20.0),
      ],
    );
    final project = original.copyWith(mountingLayouts: [layout]);
    expect(prepareProjectValidation(project).length, greaterThan(count ~/ 128));
    requireValidProject(project);
    expect(codes(project), isNot(contains('rail_overlap')));
    final crossing = layout.copyWith(
      rails: [
        ...layout.rails,
        benchRail(id: 'cross', vertical: true, length: 190),
      ],
    );
    expect(
      codes(project.copyWith(mountingLayouts: [crossing])),
      contains('rail_overlap'),
    );
    final adjacent = layout.copyWith(
      rails: [
        benchRail(length: 80),
        benchRail(
          id: 'second',
          length: 80,
        ).copyWith(startMm: const Vec2(100, 50)),
        benchRail(
          id: 'third',
          length: 80,
        ).copyWith(startMm: const Vec2(180, 50)),
      ],
    );
    expect(
      codes(project.copyWith(mountingLayouts: [adjacent])),
      isNot(contains('rail_overlap')),
    );
  });

  test('stock is exact only at the sum of cuts without pack rounding', () {
    for (final (amount, status) in [
      (null, RailStockStatus.unknown),
      (479, RailStockStatus.insufficient),
      (480, RailStockStatus.exact),
      (481, RailStockStatus.excess),
    ]) {
      final p = cabinetProject(stockMm: amount);
      expect(ProjectQueries(p).dinRails().items.first.stockStatus, status);
      expect(codes(p).contains('excess_rail_stock'), amount == 481);
    }
    expect(RailStockStatus.compare(null, null), RailStockStatus.unassigned);
    final p = cabinetProject(stockMm: 500);
    final d = validateProject(
      p,
    ).singleWhere((d) => d.code == 'excess_rail_stock');
    expect(d.parameters, {'cut': 480.0, 'installed': 500});
    final row = buildBom(
      p,
    ).articles.singleWhere((a) => a.article?.id == 'profile');
    expect(row.installed.knownBaseUnits, 500);
    expect(row.orderBaseUnits, 1000);
    expect(row.surplusBaseUnits, 500);
  });

  test(
    'invalid references, occupied rails and non-finite offsets are atomic',
    () {
      final p = cabinetProject();
      final l = p.mountingLayouts.single;
      final engine = ProjectEngine(p);
      for (final (change, code) in <(EcadCommand, String)>[
        (UpdateMountingLayout(l.copyWith(rails: [])), 'rail_detach_required'),
        (
          UpdateMountingLayout(
            l.copyWith(placements: [benchItem.copyWith(railId: 'other')]),
          ),
          'missing_rail',
        ),
        (
          UpdateMountingLayout(l.copyWith(rails: [benchRail(stock: 'box')])),
          'invalid_rail_material',
        ),
        (
          UpdateMountingLayout(
            l.copyWith(
              placements: [benchItem.copyWith(centerMm: const Vec2(80, 48))],
            ),
          ),
          'off_rail_axis',
        ),
        (
          UpdateMountingLayout(
            l.copyWith(rails: [benchRail(), benchRail(id: 'other', y: 51)]),
          ),
          'rail_overlap',
        ),
        (
          UpdateMountingLayout(l.copyWith(rails: [benchRail(length: 20)])),
          'invalid_rail',
        ),
        (
          UpdateMountingLayout(l.copyWith(rails: [benchRail(y: 18)])),
          'rail_outside_surface',
        ),
        (
          UpdateMountingLayout(
            l.copyWith(
              placements: [
                benchItem,
                looseItem.copyWith(
                  railId: 'upper',
                  centerMm: const Vec2(103, 50),
                ),
              ],
            ),
          ),
          'no_rail_space',
        ),
        (
          UpdateMountingLayout(
            l.copyWith(
              placements: [benchItem.copyWith(centerMm: const Vec2(45, 50))],
            ),
          ),
          'no_rail_space',
        ),
        (
          UpdateMountingLayout(
            l.copyWith(
              placements: [
                benchItem.copyWith(
                  requirements: const MountingRequirements(
                    lossWatts: double.nan,
                  ),
                ),
              ],
            ),
          ),
          'invalid_mounting_requirements',
        ),
        (
          UpdateMountingLayout(
            l.copyWith(marginsMm: const MountingMargins(left: 280)),
          ),
          'invalid_cabinet_area',
        ),
        (const DeleteComponent('stock'), 'invalid_rail_material'),
        (const DeleteComponent('box'), 'invalid_enclosure_component'),
        (const DeleteComponent('plate'), 'invalid_surface_component'),
      ]) {
        expect(() => engine.execute([change]), fails(code), reason: code);
        expect(engine.project, same(p));
      }
    },
  );

  test(
    'layout metadata participates in comparison, replay, undo and sheet locks',
    () {
      final p = cabinetProject();
      final l = p.mountingLayouts.single;
      final e = ProjectEngine(p);
      for (final updated in [
        l.copyWith(enclosureComponentId: null),
        l.copyWith(usableDepthMm: 64),
        l.copyWith(floorOffsetMm: 1000),
        l.copyWith(
          keepoutsMm: const [RectUnits(x: 40, y: 100, width: 15, height: 50)],
        ),
        l.copyWith(
          rails: [l.rails.first.copyWith(profileType: 'Alpha'), l.rails.last],
        ),
        l.copyWith(
          rails: [
            l.rails.first.copyWith(materialComponentId: null),
            l.rails.last,
          ],
        ),
        l.copyWith(marginsMm: const MountingMargins(left: 4)),
        l.copyWith(rails: [benchRail(reserve: 10), l.rails.last]),
        l.copyWith(placements: [benchItem.copyWith(railId: null)]),
        l.copyWith(
          placements: [
            benchItem.copyWith(
              requirements: const MountingRequirements(lossWatts: 3),
            ),
          ],
        ),
      ]) {
        final c = UpdateMountingLayout(updated);
        e.execute([c]);
        final actual = e.project;
        expect(actual.sameContent(p), isFalse);
        final replay = ProjectEngine(p)
          ..execute([EcadCommand.fromJson(jsonDecode(jsonEncode(c)))]);
        expect(actual.sameContent(replay.project), isTrue);
        expect(
          EcadProject.fromJson(
            jsonDecode(jsonEncode(actual)),
          ).sameContent(actual),
          isTrue,
        );
        e.undo();
        expect(e.project.sameContent(p), isTrue);
        e.redo();
        expect(e.project.sameContent(actual), isTrue);
        e.undo();
      }
      final locked = ProjectEngine(cabinetProject(locked: true));
      locked.execute([UpdateMountingLayout(l.copyWith(usableDepthMm: 64))]);
      expect(locked.project.mountingLayouts.single.usableDepthMm, 64);
      expect(
        () => locked.execute([
          UpdateMountingLayout(
            l.copyWith(marginsMm: const MountingMargins(left: 4)),
          ),
        ]),
        fails('locked_sheet'),
      );
    },
  );

  test(
    'template remaps stock, enclosure, rail and placement to independent IDs',
    () {
      const needs = MountingRequirements(
        clearanceMm: MountingMargins(left: 6, right: 4),
        minHeightMm: 930,
        maxHeightMm: 1100,
        railType: 'Alpha',
      );
      final initial = cabinetProject(
        rails: [
          benchRail(profileType: 'Alpha'),
          benchRail(id: 'lower', y: 190),
        ],
        placements: [benchItem.copyWith(requirements: needs)],
      );
      const zone = RectUnits(x: 40, y: 100, width: 15, height: 50);
      final p = initial.copyWith(
        mountingLayouts: [
          initial.mountingLayouts.single.copyWith(
            floorOffsetMm: 800,
            keepoutsMm: const [zone],
          ),
        ],
      );
      final data = SheetTemplates.capture(p, p.pages.first, 'Bench').content;
      expect(
        data.components.map((c) => c.id),
        unorderedEquals(['box', 'plate', 'stock', 'one']),
      );
      final copy =
          SchematicSelection(data, Vec2.zero)
              .prepareCopy(
                p,
                p.pages.first,
                sameDocument: false,
                wholeSheet: true,
              )
              .preview;
      requireValidProject(copy);
      final l = copy.mountingLayouts.single;
      expect(l.id, isNot('panel'));
      expect(l.rails.first.id, isNot('upper'));
      expect(l.rails.first.materialComponentId, isNot('stock'));
      expect(l.enclosureComponentId, isNot('box'));
      expect(l.surfaceComponentId, isNot('plate'));
      expect(l.placements.single.railId, l.rails.first.id);
      expect(l.floorOffsetMm, 800);
      expect(l.keepoutsMm.single.toJson(), zone.toJson());
      expect(l.rails.first.profileType, 'Alpha');
      expect(l.placements.single.requirements.toJson(), needs.toJson());
      expect(
        l.rails.first.materialComponentId,
        l.rails.last.materialComponentId,
      );
      expect(analysis(copy).space(l.rails.first).freeMm, 180);
    },
  );
}
