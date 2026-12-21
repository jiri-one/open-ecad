// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';

import 'print_pixels.dart';

EcadProject _framed({double inset = .25}) {
  final template = FrameTemplates.builtin.copyWith(
    titleBlock: FrameTitleBlock(
      widthMm: 180,
      heightMm: 36,
      fields: [
        FrameField(
          id: 'identity',
          rectMm: RectMm(x: inset, y: 2, width: 96, height: 14),
          text: 'I 7\nI 8',
        ),
      ],
    ),
  );
  final sheet = Sheet(
    id: 'sample',
    name: 'Single',
    number: '42',
    paperSizeMm: SizeMm.a4Landscape,
  );
  final transform = SheetTransform(sheet);
  final drawing = sheet.copyWith(
    graphics: [
      DrawingElement(
        id: 'margin',
        kind: DrawingKind.text,
        position: transform.fromPaperMm(Vec2(10 + inset, 34)),
        width: 30,
        height: 22,
        text: 'Note\nTwo',
      ),
    ],
  );
  return EcadProject(
    id: 'test',
    name: 'Frame',
    frameTemplates: [template],
    pages: [drawing],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final language in ['cs', 'en']) {
    test(
      'frame fields and fixed notes use the actual printed width ($language)',
      () async {
        final previous = Languages.current;
        addTearDown(() => Languages.current = previous);
        Languages.current = language;
        final p = _framed().copyWith(documentLanguage: language);
        for (final width in [0.0, ...ExportOptions.minimumWidthsMm, .51]) {
          final options = ExportOptions(minimumWidthMm: width);
          final page = layoutDocument(p, options: options).pages.single;
          final fields = page.frame.lines.where(
            (l) => page.frame.source.texts[l.slotIndex].id == 'identity',
          );
          expect(fields.map((l) => l.text), ['I 7', 'I 8']);
          final issues = page.readability.where(
            (i) => i.kind == ReadabilityKind.frameLine,
          );
          expect(
            issues.map((i) => i.item),
            unorderedEquals(width > .50 ? ['identity', 'margin'] : <String>[]),
            reason: '$width',
          );
          for (final id in ['margin', 'identity']) {
            final message = l10n.sheet('42', l10n.textOnFrameLine(id));
            expect(
              page.diagnostics.where((m) => m == message),
              hasLength(width > .50 ? 1 : 0),
            );
          }
          if (width != .50 && width != .70) continue;
          final service = ProjectExportService();
          final svg = service.svg(p, options: options);
          final pdf = await service.pdf(p, options: options);
          for (final line in ['I 7', 'I 8', 'Note', 'Two']) {
            expect(svg, contains('>$line</text>'));
          }
          if (width == .50 && Platform.environment['ECAD_PDF_PYTHON'] != null) {
            List<double> bounds(Rect r) => [
              for (final v in [r.left, r.top, r.right, r.bottom]) v * 72 / 25.4,
            ];
            await checkPrintPixels(
              pdf: pdf,
              svg: svg,
              pages: [
                {
                  'rows': [
                    for (final field in fields)
                      [field.text, bounds(field.boundsMm)],
                  ],
                },
              ],
            );
          }
        }
      },
    );
  }

  test('a short row and an empty row leave the rest of the note free', () {
    final p = _framed();
    final sheet = p.pages.single;
    final label = DrawingElement(
      id: 'fixed',
      kind: DrawingKind.text,
      position: const Vec2(250, 250),
      width: 120,
      height: 42,
      text: 'Wide heading\nI\n',
    );
    final stroke = DrawingElement(
      id: 'rule',
      kind: DrawingKind.path,
      position: const Vec2(340, 271),
      stroke: '#000000',
      width: 1,
      height: 14,
      path: [
        PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
        PathSegment(verb: PathVerb.lineTo, points: [const Vec2(0, 14)]),
      ],
    );
    List<ReadabilityIssue> lines(double x) {
      final actual = p.copyWith(
        pages: [
          sheet.copyWith(
            graphics: [label, stroke.copyWith(position: Vec2(x, 271))],
          ),
        ],
      );
      return layoutDocument(
            actual,
            options: const ExportOptions(minimumWidthMm: .7),
          ).pages.single.readability
          .where((i) => i.kind == ReadabilityKind.line)
          .toList();
    }

    expect(lines(340), isEmpty);
    expect(lines(251).single.item, 'fixed');
  });
}
