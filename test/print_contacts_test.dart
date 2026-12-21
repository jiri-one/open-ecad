// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/graphic_text.dart';
import 'package:open_ecad/services/project_export.dart';

import 'print_pixels.dart';

DrawingElement _rule(String id, Vec2 start, double height) => DrawingElement(
  id: id,
  kind: DrawingKind.path,
  position: start,
  width: .3,
  height: height,
  stroke: '#162034',
  strokeWidth: .3,
  path: [
    PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
    PathSegment(verb: PathVerb.lineTo, points: [Vec2(0, height)]),
  ],
);

EcadProject _pair(String lang, double offset, bool cabinet) {
  final frame = FrameTemplates.builtin.copyWith(
    titleBlock: FrameTitleBlock(
      widthMm: 180,
      heightMm: 36,
      fields: [
        FrameField(
          id: 'identity',
          rectMm: const RectMm(x: 4, y: 2, width: 96, height: 15),
          text: 'IIII 7',
        ),
      ],
    ),
  );
  final sheet = Sheet(
    id: 'reference',
    name: 'Reference',
    number: '1',
    paperSizeMm: SizeMm.a4Landscape,
  );
  final control = EcadProject(
    id: 'test',
    name: 'Paper',
    documentLanguage: lang,
    frameTemplates: [frame],
    pages: [sheet],
  );
  final row = layoutDocument(
    control,
  ).pages.single.frame.lines.singleWhere((r) => r.text == 'IIII 7');
  final cross = SheetTransform(
    sheet,
  ).fromPaperMm(Vec2(row.boundsMm.left + 1.8, row.baseline - .70));
  final view = MountingView(
    layoutId: 'plate',
    viewport: const RectUnits(x: 600, y: 100, width: 420, height: 360),
    scaleDenominator: 1,
    showComponentDimensions: false,
    showSurfaceDimensions: false,
  );
  final mount = MountingTransform(sheet, view);
  final note = DrawingElement(
    id: 'bearing',
    kind: DrawingKind.text,
    position: const Vec2(200, 150),
    width: 180,
    height: 51,
    text: 'WWWW\n    J',
    fontSize: 13,
  );
  final j = GraphicTextLayout(note).rows.last.bounds;
  final dimension = DrawingElement(
    id: 'dimension',
    kind: DrawingKind.path,
    position: const Vec2(350, 310),
    width: 120,
    height: 32,
    stroke: '#162034',
    strokeWidth: 1.1,
    rotation: 45,
    geometry: DrawingGeometry(
      DrawingShape.horizontalDimension,
      const [Vec2.zero, Vec2(120, 0), Vec2(60, 32)],
      scale: .268,
      unit: 'mm',
      precision: 2,
    ),
  );
  final corner =
      GraphicTextLayout(dimension.dimensionLabel(lang)!).rows.single.bounds;
  return control.copyWith(
    articles: const [
      Article(
        id: 'body',
        name: 'Body',
        unit: QuantityUnit.piece,
        dimensionsMm: DimensionsMm(width: 100, height: 80),
      ),
    ],
    components: const [
      Component(id: 'unit', designation: '-K5', articleId: 'body'),
    ],
    mountingLayouts: [
      MountingLayout(
        id: 'plate',
        name: 'Plate',
        widthMm: 150,
        heightMm: 130,
        placements: [
          MountingPlacement(
            id: 'physical-body',
            componentId: 'unit',
            centerMm: const Vec2(80, 70),
          ),
        ],
      ),
    ],
    pages: [
      for (final target in [false, true])
        sheet.copyWith(
          id: target ? 'target' : 'reference',
          number: target ? '2' : '1',
          type: target && cabinet ? SheetType.cabinetLayout : sheet.type,
          mountingView: target && cabinet ? view : null,
          corners: [
            if (target && !cabinet)
              ConnectionCorner(
                id: 'field-cross',
                position: cross,
                kind: JunctionKind.cross,
              ),
          ],
          graphics: [
            target ? note : note.copyWith(id: "source-note"),
            if (target)
              _rule('left-of-row', Vec2(j.left - offset, j.top + 4), 20),
            target ? dimension : dimension.copyWith(id: "source-dimension"),
            _rule(
              target ? 'empty-corner' : 'source-empty-corner',
              Vec2(corner.right - 3, corner.top + 2),
              7,
            ),
            DrawingElement(
              id: target ? 'under-filling' : 'source-fill',
              kind: DrawingKind.text,
              position: mount.toSheet(const Vec2(45, 47)),
              width: 105,
              height: 14,
              text: 'HIDDEN-FIXED-01',
              fontSize: 13,
            ),
          ],
        ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  final exporter = ProjectExportService();
  test('a gap in a dashed rule is free even inside the line bounds', () {
    for (final gap in [true, false]) {
      final sheet = Sheet(
        id: 'print',
        number: '1',
        name: 'Print',
        graphics: [
          DrawingElement(
            id: 'label',
            kind: DrawingKind.text,
            position: const Vec2(200, 201),
            width: 10,
            height: 18,
            text: 'I',
            fontSize: 13,
          ),
          _rule(
            'dashes',
            const Vec2(205, 180),
            70,
          ).copyWith(strokeWidth: 1.5, dash: gap ? [10, 40] : [40, 10]),
        ],
      );
      final project = EcadProject(id: 'test', name: 'Dash', pages: [sheet]);
      final page = layoutDocument(project).pages.single;
      expect(
        page.readability.where((i) => i.item == 'label' && i.removed),
        hasLength(gap ? 0 : 1),
      );
      expect(exporter.svg(project).contains('>I</text>'), gap);
    }
  });
  for (final (lang, offset, width) in [('cs', 1.6, .25), ('en', 1.6, .7)]) {
    test(
      'only actual print contacts remove whole text groups ($lang)',
      () async {
        Languages.current = lang;
        addTearDown(() => Languages.current = 'cs');
        final cabinet = lang == 'en';
        final p = _pair(lang, offset, cabinet);
        final options = ExportOptions(minimumWidthMm: width);
        final pages = layoutDocument(p, options: options).pages;
        expect(pages.first.readability.where((i) => i.removed), isEmpty);
        final issues = pages.last.readability.where((i) => i.removed);
        expect(
          issues.map((i) => (i.item, i.other)),
          unorderedEquals([
            ('bearing', 'left-of-row'),
            if (!cabinet) ('identity', 'field-cross'),
            if (cabinet) ('under-filling', 'physical-body'),
          ]),
        );
        for (final issue in issues) {
          expect(
            pages.last.diagnostics,
            contains(l10n.sheet('2', issue.message)),
          );
        }
        final svg = exporter.svg(p, options: options);
        final dimension = p.pages.last.graphics.singleWhere(
          (g) => g.id == 'dimension',
        );
        final value = dimension.dimensionLabel(lang)!.text;
        final collision = cabinet ? 'HIDDEN-FIXED-01' : 'IIII 7';
        final kept = cabinet ? 'IIII 7' : 'HIDDEN-FIXED-01';
        final omitted = ['WWWW', 'J', collision];
        final rows = printedRows(svg).toList();
        for (final text in [...omitted, value]) {
          expect(
            rows.where((row) => row == text),
            hasLength(text == value ? 2 : 1),
          );
        }
        if (Platform.environment['ECAD_PDF_PYTHON'] == null) return;
        final reference = p.pages.first;
        final j = GraphicTextLayout(reference.graphics.first).rows.last.bounds;
        final toPoints = SheetTransform(reference).toPdfPoints;
        final a = toPoints(Vec2(j.left, j.top)),
            b = toPoints(Vec2(j.right, j.bottom));
        await checkPrintPixels(
          pdf: await exporter.pdf(p, options: options),
          svg: svg,
          pages: [
            {
              'audit': true,
              'visible': [value, kept, ...omitted],
              'boxes': {
                'J': [a.x, a.y, b.x, b.y],
              },
            },
            {
              'audit': true,
              'visible': [value, kept],
              'missing': omitted,
              'contacts': ['J', collision],
            },
          ],
        );
      },
    );
  }
}
