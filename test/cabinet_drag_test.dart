// SPDX-License-Identifier: GPL-3.0-or-later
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
