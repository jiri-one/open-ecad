// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-analysis/tests/it/model_crate/graphics.rs and
// crates/openecraft-canvas/src/editor/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';

import 'clipboard_service_test.dart' show capture, prepare;
import 'continuation_fixtures.dart' show continuationProject;
import 'localization_test.dart' show pdfText;

EcadProject _source([List<DrawingElement> graphics = const []]) {
  final project = continuationProject(sameSheet: 0);
  return project.copyWith(
    pages: [
      project.pages.first.copyWith(graphics: graphics),
      ...project.pages.skip(1),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  const a = Vec2(400, 300),
      b = Vec2(620, 300),
      c = Vec2(650, 520),
      d = Vec2(490, 510);

  test(
    'an open curve has no closing stroke and its closed counterpart does',
    () {
      for (final shape in [DrawingShape.spline, DrawingShape.closedSpline]) {
        final curve = drawingFromPoints(
          'curve',
          DrawingGeometry(shape, [a, b, c, d]),
        );
        final visual = DrawingVisual(curve);
        addTearDown(visual.dispose);
        final box = pathBounds(curve.path);
        expect(
          visual.inkBounds.left,
          closeTo(curve.position.x + box.min.x - (shape.isClosed ? .5 : 0), .1),
        );
        expect(
          visual.inkBounds.bottom,
          closeTo(curve.position.y + box.max.y + .5, .2),
        );
        expect(visual.hitTest(const Offset(400, 300), .1), isTrue);
        expect(visual.hitTest(const Offset(540, 405), 0), isFalse);
        final boundary = drawingFromPoints(
          'boundary',
          DrawingGeometry(DrawingShape.closedSpline, [a, b, c, d]),
        );
        final controls = boundary.path[4].points;
        final mid =
            (d +
                a +
                (boundary.toSheet(controls[0]) +
                        boundary.toSheet(controls[1])) *
                    3) /
            8;
        expect(visual.hitTest(Offset(mid.x, mid.y), .1), shape.isClosed);
        final filled = DrawingVisual(curve.copyWith(fill: '#FFEEDD'));
        addTearDown(filled.dispose);
        expect(filled.hitTest(const Offset(540, 405), 0), isTrue);
      }
    },
  );

  test('reflection keeps an editable arc and reverses the sweep', () {
    final arc = drawingFromPoints(
      'curve',
      DrawingGeometry(DrawingShape.arc, [a, b, d]),
    );
    final base = _source([arc]);
    final paste = prepare(capture(base, {'curve'}), base);
    final reflected = paste.transformed(const SymbolTransform(mirrored: true));
    final result = reflected.preview.pages.single.graphics.single;
    expect(result.geometry!.clockwise, isTrue);
    expect(result.width, closeTo(arc.width, 1e-6));
    expect(result.height, closeTo(arc.height, 1e-6));
  });

  test('scaled dimension text reaches both SVG and searchable PDF', () async {
    final dimension = drawingFromPoints(
      'dim',
      DrawingGeometry(
        DrawingShape.horizontalDimension,
        [a, b, c],
        unit: 'cm',
        scale: .2,
      ),
    );
    final document = _source([dimension]);
    final export = ProjectExportService();
    expect(export.svg(document), contains('44.0 cm'));
    final bytes = await export.pdf(document);
    if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
      expect(await pdfText(bytes, python), contains('44.0 cm'));
    }
  });
}
