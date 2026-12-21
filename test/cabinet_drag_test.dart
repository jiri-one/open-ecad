// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/cabinet_guides.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/mounting_annotations.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';

EcadProject _dense(int count, {required bool background}) {
  final base = cabinetProject(rails: [], placements: []);
  final sheet = base.pages.first.copyWith(
    width: 1100,
    height: 780,
    paperSizeMm: SizeMm.a4Landscape,
    graphics: [
      if (background)
        DrawingElement(
          id: 'grid',
          kind: DrawingKind.path,
          position: const Vec2(0, 0),
          width: 10,
          height: 10,
          stroke: '#556677',
          strokeWidth: 1,
          path: [
            PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
            for (var i = 0; i < 4000; i++)
              PathSegment(
                verb: PathVerb.lineTo,
                points: [Vec2((i % 11).toDouble(), (i % 7).toDouble())],
              ),
          ],
        ),
    ],
  );
  return base.copyWith(
    components: [
      ...base.components.take(3),
      for (var i = 0; i < count; i++)
        Component(
          id: 'c$i',
          designation: '-K$i',
          mountingSizeOverrideMm: const DimensionsMm(
            width: 18,
            height: 20,
            depth: 10,
          ),
        ),
    ],
    pages: [
      sheet.copyWith(
        mountingView: sheet.mountingView!.copyWith(
          scaleDenominator: 3,
          viewport: defaultMountingViewport(base, sheet),
          showComponentDimensions: true,
        ),
      ),
    ],
    mountingLayouts: [
      base.mountingLayouts.single.copyWith(
        widthMm: 600,
        heightMm: 400,
        placements: [
          for (var i = 0; i < count; i++)
            MountingPlacement(
              id: 'p$i',
              componentId: 'c$i',
              centerMm: Vec2(25 + 29.0 * (i % 20), 30 + 32.0 * (i ~/ 20)),
              requirements: const MountingRequirements(
                entry: CableEntry.unknown,
              ),
            ),
        ],
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  test(
    'drag reuses fixed cuts and dimension labels when recording the drawing',
    () {
      final p = cabinetProject(
        rails: [],
        placements: [benchItem.copyWith(railId: null)],
      );
      final panel = p.mountingLayouts.single.copyWith(
        openings: [
          for (var i = 0; i < 600; i++)
            MountingOpening(
              id: 'hole$i',
              centerMm: Vec2(110 + (i % 30) * 5.0, 20 + (i ~/ 30) * 5.0),
              widthMm: 2,
            ),
        ],
        measures: [
          for (var i = 0; i < 800; i++)
            MountingMeasure(
              id: 'dimension$i',
              fromMm: Vec2(110 + (i % 20) * 7.0, 126 + (i ~/ 20) * 2.5),
              toMm: Vec2(115 + (i % 20) * 7.0, 126 + (i ~/ 20) * 2.5),
              offsetMm: 2,
            ),
        ],
      );
      final project = p.copyWith(mountingLayouts: [panel]);
      requireValidProject(project);
      final guides = CabinetGuides.forSheet(
        ProjectResolver(project),
        project.pages.first,
      );
      expect(guides.circles, hasLength(600));
      expect(
        guides.lines.where((l) => l.kind == 'measure-line'),
        hasLength(800),
      );
      final fixed = guides.labels.toSet();
      expect(fixed, isNotEmpty);
      final samples = <int>[];
      for (var i = 0; i < 52; i++) {
        final moved = panel.copyWith(
          placements: [
            panel.placements.single.copyWith(
              centerMm: Vec2(46 + (i % 25).toDouble(), 50),
            ),
          ],
        );
        final timer = Stopwatch()..start();
        final preview = guides.forDrag(moved);
        final recorder = PictureRecorder();
        final canvas = Canvas(recorder);
        const ink = Color(0xff000000), muted = Color(0xff888888);
        for (final entries in [false, true]) {
          preview.paint(canvas, ink, muted, entries: entries);
        }
        preview.paintLabels(canvas, ink, muted, outside: true);
        recorder.endRecording().dispose();
        timer.stop();
        if (i >= 12) samples.add(timer.elapsedMicroseconds);
        if (i == 0 || i == 51) {
          expect(preview.circles, orderedEquals(guides.circles));
          expect(
            preview.lines.where((l) => l.kind == 'measure-line'),
            orderedEquals(guides.lines.where((l) => l.kind == 'measure-line')),
          );
        }
        expect(
          preview.labels.where(fixed.contains).length,
          greaterThan(fixed.length * .9),
        );
      }
      samples.sort();
      final median = (samples[19] + samples[20]) / 2000;
      final p90 = samples[35] / 1000;
      // ignore: avoid_print
      print('holes=600 measures=800 median=$median ms p90=$p90 ms');
      expect(median, lessThan(1000 / 60));
    },
  );

  test(
    'a moving opening invalidates the nearby dimension while the other one stays put',
    () {
      final p = cabinetProject(
        rails: [],
        placements: [benchItem.copyWith(railId: null)],
      );
      final panel = p.mountingLayouts.single.copyWith(
        openings: const [
          MountingOpening(id: 'fixed', centerMm: Vec2(30, 130), widthMm: 4),
          MountingOpening(
            id: 'pin',
            ownerId: 'first',
            centerMm: Vec2(0, 42),
            widthMm: 4,
          ),
        ],
        measures: const [
          MountingMeasure(
            id: 'near',
            fromMm: Vec2(110, 88),
            toMm: Vec2(190, 88),
            offsetMm: 0,
          ),
          MountingMeasure(
            id: 'far',
            fromMm: Vec2(110, 170),
            toMm: Vec2(190, 170),
            offsetMm: 0,
          ),
        ],
      );
      final project = p.copyWith(mountingLayouts: [panel]);
      requireValidProject(project);
      final guides = CabinetGuides.forSheet(
        ProjectResolver(project),
        project.pages.first,
      );
      GuideLabel value(CabinetGuides g, String id) =>
          g.labels.singleWhere((l) => l.id == id && l.kind == 'measure-label');
      final near = value(guides, 'near');
      final far = value(guides, 'far');
      final preview = guides.forDrag(
        panel.copyWith(
          placements: [
            panel.placements.single.copyWith(centerMm: const Vec2(150, 42)),
          ],
        ),
      );
      final pin = preview.circles.singleWhere((c) => c.id == 'pin');
      expect(
        preview.circles.singleWhere((c) => c.id == 'fixed'),
        guides.circles.singleWhere((c) => c.id == 'fixed'),
      );
      expect(pin.center.dx, closeTo(415, .01));
      expect(near.bounds.contains(pin.center), isTrue);
      expect(value(preview, 'near').bounds.overlaps(near.bounds), isFalse);
      expect(value(preview, 'far'), same(far));
    },
  );

  for (final (count, background) in [
    (40, false),
    (100, false),
    (200, false),
    (100, true),
  ]) {
    test(
      'drag reuses distant labels on A4 with $count parts, background $background',
      () {
        final project = _dense(count, background: background);
        requireValidProject(project);
        final model = CabinetGuides.forSheet(
          ProjectResolver(project),
          project.pages.single,
        );
        expect(model.visible, hasLength(count));
        final parts = model.layout.placements;
        final samples = <int>[];
        final staticLabels = {...model.labels, ...model.annotations};
        expect(staticLabels.length, greaterThan(count ~/ 2));
        for (var i = 0; i < 36; i++) {
          final moved = model.layout.copyWith(
            placements: [
              parts.first.copyWith(centerMm: Vec2(26 + (i % 6).toDouble(), 30)),
              ...parts.skip(1),
            ],
          );
          final watch = Stopwatch()..start();
          final preview = model.forDrag(moved);
          watch.stop();
          if (i >= 12) samples.add(watch.elapsedMicroseconds);
          expect(preview.visible.first, same(moved.placements.first));
          final reused =
              [
                ...preview.labels,
                ...preview.annotations,
              ].where(staticLabels.contains).length;
          expect(reused, greaterThan(staticLabels.length * .9));
        }
        samples.sort();
        final median = (samples[11] + samples[12]) / 2000;
        final p95 = samples[22] / 1000;
        expect(median, lessThan(1000 / 60));
        // ignore: avoid_print
        print(
          'parts=$count background=$background median=$median ms p95=$p95 ms',
        );
      },
    );
  }
}
