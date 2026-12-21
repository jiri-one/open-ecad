// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/cabinet_guides.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';

typedef _Item =
    (double x, double y, double width, double height, CableEntry? entry);

EcadProject _scene(
  List<_Item> items,
  Rect crop, {
  double scale = 2,
  bool dimensions = false,
  bool rail = false,
  String language = 'cs',
}) {
  final base = cabinetProject(rails: [if (rail) benchRail()], placements: []);
  final parts = base.components.skip(3).toList();
  final page = base.pages.first;
  final u = 1 / (SheetTransform(page).mmPerUnit * scale);
  final view = page.mountingView!.copyWith(
    scaleDenominator: scale,
    originMm: Vec2(crop.left, crop.top),
    viewport: RectUnits(
      x: 40,
      y: 40,
      width: crop.width * u,
      height: crop.height * u,
    ),
    showComponentDimensions: dimensions,
  );
  return base.copyWith(
    documentLanguage: language,
    components: [
      ...base.components.take(3),
      for (final (i, item) in items.indexed)
        parts[i].copyWith(
          mountingSizeOverrideMm: DimensionsMm(
            width: item.$3,
            height: item.$4,
            depth: 10,
          ),
        ),
    ],
    pages: [page.copyWith(mountingView: view)],
    mountingLayouts: [
      base.mountingLayouts.single.copyWith(
        marginsMm: const MountingMargins(),
        placements: [
          for (final (i, item) in items.indexed)
            MountingPlacement(
              id: 'part$i',
              componentId: parts[i].id,
              railId: rail ? 'upper' : null,
              centerMm: Vec2(item.$1, item.$2),
              requirements: MountingRequirements(entry: item.$5),
            ),
        ],
      ),
    ],
  );
}

Map<String, EcadProject> examples() => {
  'neighbour': _scene(
    [(180, 18, 140, 36, CableEntry.top), (255, 18, 10, 36, null)],
    const Rect.fromLTWH(160, 0, 99, 48),
    scale: 1,
  ),
  'leader': _scene([
    (80, 80, 20, 36, CableEntry.unknown),
    (80, 44, 20, 36, null),
  ], const Rect.fromLTWH(42, 0, 76, 98)),
  'diamond': _scene([
    (80, 50, 20, 36, CableEntry.unknown),
  ], const Rect.fromLTWH(60, 10, 40, 84)),
  'dimensions': _scene(
    [(80, 50, 20, 36, CableEntry.unknown), (125, 50, 36, 36, null)],
    const Rect.fromLTWH(60, 25, 115, 100),
    rail: true,
    dimensions: true,
  ),
  'reserve': _scene(
    [
      (80, 50, 20, 36, CableEntry.unknown),
      (100, 50, 20, 36, CableEntry.unknown),
    ],
    const Rect.fromLTWH(0, 0, 280, 130),
    rail: true,
  ),
  'legend': _scene(
    [(80, 50, 20, 36, CableEntry.top)],
    const Rect.fromLTWH(78, 48, 4, 4),
    dimensions: true,
  ),
};

CabinetGuides _checkDrawing(EcadProject project, String reason) {
  requireValidProject(project);
  final sheet = project.pages.single;
  final view = sheet.mountingView!;
  final transform = MountingTransform(sheet, view);
  final resolver = ProjectResolver(project);
  final guides = CabinetGuides(
    resolver,
    project.mountingLayouts.single,
    transform,
  );
  expect(guides.unplacedDesignation, isNull, reason: reason);
  final vp = view.viewport;
  final clip = Rect.fromLTWH(vp.x, vp.y, vp.width, vp.height);
  final bodies = <String, Rect>{};
  for (final p in guides.visible) {
    final b = resolver.mountingBounds(p)!;
    final c = transform.toSheet(p.centerMm);
    bodies[p.id] = Rect.fromCenter(
      center: Offset(c.x, c.y),
      width: b.width * transform.unitsPerMm,
      height: b.height * transform.unitsPerMm,
    ).intersect(clip);
    final legend =
        guides.labels
            .where((l) => l.id == p.id && l.kind == 'component-legend')
            .map((l) => l.text)
            .join();
    final name = resolver.fullDesignation(resolver.components[p.componentId]!);
    expect(
      guides.annotations.any((a) => a.placementId == p.id) ||
          legend.contains(name),
      isTrue,
      reason: '$reason $name',
    );
    if (view.showComponentDimensions) {
      expect(
        guides.labels.any(
              (l) => l.kind == 'component-dimensions' && l.id == p.id,
            ) ||
            legend.contains('×'),
        isTrue,
        reason: '$reason dimensions $name',
      );
    }
    final entry = resolver.mountingEntry(p);
    if (entry == null) continue;
    final lines = guides.lines.where(
      (l) => l.id == p.id && l.kind == 'entry-${entry.name}',
    );
    if (lines.isEmpty) {
      final lang = project.documentLanguage;
      final t = translations(lang);
      expect(
        legend,
        contains(switch (entry) {
          CableEntry.top => t.cabinetEntryTop,
          CableEntry.bottom => t.cabinetEntryBottom,
          CableEntry.unknown => Msg.mountEntryPending.render(lang),
        }),
        reason: '$reason $name',
      );
    } else {
      expect(
        lines,
        hasLength(entry == CableEntry.unknown ? 4 : 3),
        reason: reason,
      );
      if (entry != CableEntry.unknown) {
        final shaft = lines.first;
        expect(shaft.a.dy < shaft.b.dy, entry == CableEntry.top);
        expect(
          bodies[p.id]!.inflate(4).contains(shaft.b) ||
              guides.lines.any(
                (l) =>
                    l.id == p.id &&
                    l.kind == 'entry-leader' &&
                    bodies[p.id]!.inflate(.1).contains(l.a),
              ),
          isTrue,
          reason: '$reason $name',
        );
      }
    }
  }
  final texts = <(String, Rect)>[
    for (final a in guides.annotations) (a.text, a.bounds),
  ];
  for (final label in guides.labels) {
    final painter = reportTextPainter(label.text, CabinetGuides.labelSize);
    final size = painter.size;
    painter.dispose();
    final bounds =
        label.vertical
            ? Rect.fromLTWH(
              label.origin.dx,
              label.origin.dy - size.width,
              size.height,
              size.width,
            )
            : label.origin & size;
    expect(bounds.width, closeTo(label.bounds.width, .001));
    expect(bounds.height, closeTo(label.bounds.height, .001));
    expect(
      bounds.overlaps(clip),
      !label.outside,
      reason: '$reason ${label.text}',
    );
    texts.add((label.text, bounds));
  }
  for (final (i, (text, rect)) in texts.indexed) {
    for (final (other, box) in texts.skip(i + 1)) {
      expect(rect.overlaps(box), isFalse, reason: '$reason $text / $other');
    }
  }
  for (final cross in guides.lines.where((l) => l.kind == 'rail-reserve')) {
    final box = Rect.fromPoints(cross.a, cross.b);
    for (final label in guides.labels) {
      expect(
        label.bounds.overlaps(box),
        isFalse,
        reason: '$reason ${label.text}',
      );
    }
  }
  for (final line in guides.lines.where((l) => foregroundGuide(l.kind))) {
    final ink = Rect.fromPoints(line.a, line.b).inflate(.45);
    expect(
      clip.inflate(.01).contains(line.a) && clip.inflate(.01).contains(line.b),
      isTrue,
      reason: '$reason $line',
    );
    for (final body in bodies.entries) {
      if (body.key != line.id) {
        expect(
          ink.overlaps(body.value),
          isFalse,
          reason: '$reason $line / ${body.key}',
        );
      }
    }
    for (final (text, rect) in texts) {
      expect(ink.overlaps(rect), isFalse, reason: '$reason $line / $text');
    }
  }
  return guides;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final sample in examples().entries) {
    test(
      'a cropped entry stays legible in the shared drawing and exports · ${sample.key}',
      () async {
        final guides = _checkDrawing(sample.value, sample.key);
        final export = ProjectExportService();
        final svg = export.svg(sample.value);
        for (final label in guides.labels) {
          expect(svg, contains('data-${label.kind}="${label.id}"'));
          expect(svg, contains(label.text));
        }
        switch (sample.key) {
          case 'neighbour':
            expect(svg, contains('data-entry-top="part0"'));
          case 'dimensions':
            expect(svg, contains('20 × 36 mm'));
            expect(svg, contains('36 × 36 mm'));
            expect(svg, contains(Msg.mountEntryPending.render('cs')));
          case 'legend':
            expect(guides.labels.single.outside, isTrue);
            expect(guides.labels.single.text, contains('-K0'));
          default:
            expect(svg, contains('data-entry-unknown="part0"'));
        }
        expect(await export.pdf(sample.value), isNotEmpty);
      },
    );
  }

  test(
    'adjoining bodies, directions and dimensions share disjoint ink at both scales',
    () {
      var count = 0;
      for (final scale in [1.0, 2.0]) {
        for (final language in ['cs', 'en']) {
          for (final direction in CableEntry.values) {
            for (final gap in [0.0, 1.0, 7.0]) {
              for (final bottom in [false, true]) {
                for (final dimensions in [false, true]) {
                  for (final width in [7.0, 32.0, 67.0, 140.0]) {
                    final y = bottom ? 230.0 : 10.0;
                    final sample = _scene(
                      [
                        (80, y, 20, 20, direction),
                        (100 + gap, y, 20, 20, CableEntry.unknown),
                        (
                          120 + gap,
                          y,
                          20,
                          20,
                          bottom ? CableEntry.bottom : CableEntry.top,
                        ),
                        (80, bottom ? 202 : 38, 20, 36, CableEntry.unknown),
                      ],
                      Rect.fromLTWH(77, bottom ? 155 : 0, width, 85),
                      scale: scale,
                      language: language,
                      dimensions: dimensions,
                    );
                    _checkDrawing(
                      sample,
                      '$language $scale $direction gap $gap '
                      'bottom $bottom dimensions $dimensions crop $width',
                    );
                    count++;
                  }
                }
              }
            }
          }
        }
      }
      expect(count, 576);
    },
  );

  test('several external cables at a terminal share its direction mark', () {
    final p = wiredTerminalProject();
    final cable = p.componentById('cable')!;
    for (final page in p.pages) {
      for (final direction in [null, CableEntry.top, CableEntry.bottom]) {
        final layout = p.mountingLayouts.single;
        final sample = p.copyWith(
          pages: [page],
          components: [
            ...p.components,
            cable.copyWith(id: 'cableB', designation: '-W2'),
          ],
          mountingLayouts: [
            layout.copyWith(
              placements: [
                layout.placements.single.copyWith(
                  requirements: MountingRequirements(entry: direction),
                ),
              ],
            ),
          ],
        );
        final guides = _checkDrawing(sample, '${page.id} $direction');
        expect(
          guides.lines.where(
            (l) => l.kind == 'entry-${(direction ?? CableEntry.unknown).name}',
          ),
          hasLength(direction == null ? 4 : 3),
        );
      }
    }
  });

  test(
    'a sheet with no room for even a named key cannot be exported',
    () async {
      final p = examples()['legend']!;
      final sheet = p.pages.single;
      final tiny = p.copyWith(
        pages: [
          sheet.copyWith(
            width: 50,
            height: 50,
            mountingView: sheet.mountingView!.copyWith(
              viewport: const RectUnits(x: 0, y: 0, width: 50, height: 50),
            ),
          ),
        ],
      );
      requireValidProject(tiny);
      final export = ProjectExportService();
      expect(() => export.svg(tiny), throwsA(isA<LocalizedFormatException>()));
      await expectLater(
        export.pdf(tiny),
        throwsA(isA<LocalizedFormatException>()),
      );
    },
  );
}
