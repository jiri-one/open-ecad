// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/mounting_annotations.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/widgets/diagnostic_text.dart';
import 'package:pdf/pdf.dart' show TtfParser;

EcadProject _panel(String language, List<String> designations) => EcadProject(
  id: 'panel',
  name: 'Labels',
  documentLanguage: language,
  articles: const [
    Article(
      id: 'part',
      name: 'Part',
      unit: QuantityUnit.piece,
      dimensionsMm: DimensionsMm(width: 50, height: 24),
    ),
  ],
  components: [
    for (final (i, label) in designations.indexed)
      Component(id: 'c$i', designation: label, articleId: 'part'),
  ],
  mountingLayouts: [
    MountingLayout(
      id: 'layout',
      name: 'Plate',
      widthMm: 300,
      heightMm: 180,
      placements: [
        for (var i = 0; i < designations.length; i++)
          MountingPlacement(
            id: 'p$i',
            componentId: 'c$i',
            centerMm: Vec2(40 + i * 70.0, 60),
          ),
      ],
    ),
  ],
  pages: [
    Sheet(
      id: 'sheet',
      name: 'Panel',
      number: '42',
      type: SheetType.cabinetLayout,
      showFrame: false,
      mountingView: const MountingView(
        layoutId: 'layout',
        viewport: RectUnits(x: 20, y: 60, width: 1000, height: 650),
        showSurfaceDimensions: false,
      ),
    ),
  ],
);

Future<String> _inspectPdf(
  Uint8List bytes,
  String python, {
  List<double>? widths,
}) async {
  final process = await Process.start(python, [
    '-I',
    '-c',
    r'''
import json
import sys
import pymupdf as pdf

document = pdf.open(stream=sys.stdin.buffer.read(), filetype="pdf")
if len(sys.argv) == 1:
    # Default extraction treats U+FFFD as a request to return the numeric CID.
    sys.stdout.buffer.write("\n".join(p.get_text(flags=0) for p in document).encode())
    sys.exit()
page = document[0]
reference = pdf.open()
expected = reference.new_page(width=page.rect.width, height=page.rect.height)
trace = [(chr(code), origin, bbox, span["size"], span["font"])
         for span in page.get_texttrace()
         for code, glyph, origin, bbox in span["chars"]]
assert "".join(c[0] for c in trace) == "②③−K1→1", trace
for (first, last), width in zip([(0, 0), (1, 1), (2, 4), (5, 6)], json.loads(sys.argv[1])):
    advance = trace[last][2][2] - trace[first][1][0]
    assert abs(advance - width) < .02, (advance, width)
for char, origin, bbox, size, font in trace:
    family = "EcadSymbols" if char in "②③→" else "NotoSans-SemiBold"
    assert font == family, (font, char)
    expected.insert_text(origin, char, fontsize=size, fontname=family,
                         fontfile="assets/fonts/" + family + ".ttf")

def ink(page, box):
    pix = page.get_pixmap(matrix=pdf.Matrix(10, 10), clip=box, colorspace=pdf.csGRAY)
    return {(pix.x + i % pix.width, pix.y + i // pix.width)
            for i, pixel in enumerate(pix.samples) if pixel < 145}

edges = []
for char, (x, y), bbox, size, font in trace:
    box = pdf.Rect(x, y - size, bbox[2], y + .25 * size)
    actual, target = ink(page, box), ink(expected, box)
    assert target and len(actual & target) > .80 * len(actual | target), char
    edges.append((min(i for i, _ in actual), max(i for i, _ in actual)))
assert edges[-2][1] + 1 < edges[-1][0], edges
''',
    if (widths != null) jsonEncode(widths),
  ]);
  final text = process.stdout.transform(utf8.decoder).join();
  final error = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(bytes);
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: await error);
  return text;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  final python = Platform.environment['ECAD_PDF_PYTHON'];
  final exporter = ProjectExportService();
  for (final language in ['cs', 'en']) {
    test(
      'circled digits and the arrow stay distinct in $language PDF',
      () async {
        final project = _panel(language, ['②', '③', '−K1', '→1']);
        expect(
          validateProject(project).where((d) => d.code == 'pdf_missing_glyph'),
          isEmpty,
        );
        final bytes = await exporter.pdf(project);
        expect(bytes, isNotEmpty);
        final svg = exporter.svg(project);
        final labels = layoutMountingAnnotations(
          ProjectResolver(project),
          project.pages.single,
        );
        expect(labels, hasLength(4));
        for (final label in labels) {
          final length = RegExp(
            'textLength="([^"]+)"[^>]*>${label.text}</text>',
          ).firstMatch(svg);
          expect(
            double.parse(length![1]!),
            closeTo(label.textSize.width, .00001),
          );
        }
        if (python != null) {
          final pointsPerUnit =
              SheetTransform(project.pages.single).mmPerUnit * 72 / 25.4;
          await _inspectPdf(
            bytes,
            python,
            widths: [
              for (final label in labels) label.textSize.width * pointsPerUnit,
            ],
          );
        }
      },
    );
  }

  test(
    'unavailable characters have a warning and remain searchable in SVG',
    () async {
      final project = _panel('en', ['🧪🧪💡']);
      final warnings = validateProject(
        project,
      ).where((d) => d.code == 'pdf_missing_glyph');
      expect(warnings, hasLength(2));
      final first = warnings.firstWhere(
        (w) => w.parameters['character'] == '🧪',
      );
      expect(first.sheetId, 'sheet');
      expect(first.componentId, 'c0');
      expect(first.parameters['objectId'], 'p0');
      expect(first.parameters['codePoint'], 'U+1F9EA');
      expect('42'.allMatches(diagnosticText(project, first)), hasLength(1));
      expect(first.text.render('cs'), contains('List 42, objekt p0'));
      expect(first.text.render('en'), contains('Sheet 42, object p0'));
      expect(
        layoutDocument(project).pages.single.diagnostics,
        contains(first.message),
      );
      final bytes = await exporter.pdf(project);
      expect(exporter.svg(project), contains('🧪🧪💡'));
      if (python != null) {
        expect(await _inspectPdf(bytes, python), contains('🧪🧪💡'));
      }
    },
  );

  test(
    'a report wraps substituted glyphs and retains the original cell',
    () async {
      const location = 'क्ष्ण्य';
      final sheet = Sheet(
        id: 'report',
        name: 'Report',
        number: '1',
        type: SheetType.billOfMaterials,
        report: const BomTableSpec(kind: BomReportKind.components),
        paperSizeMm: const SizeMm(width: 210, height: 190),
        showFrame: false,
      );
      final project = EcadProject(
        id: 'components',
        name: 'Parts',
        documentLanguage: 'en',
        components: [
          Component(id: 'c', designation: '-K1', location: location),
        ],
        pages: [sheet],
      );
      final warnings = validateProject(
        project,
      ).where((d) => d.code == 'pdf_missing_glyph');
      expect(warnings.single.parameters['character'], location);
      final cells = layoutReport(
        project,
        sheet,
      ).pages.single.texts.where((t) => location.contains(t.source));
      expect(cells.map((t) => t.text).join(), '�' * 7);
      final fragments = cells.map((t) => t.source);
      expect(fragments.length, greaterThan(1));
      expect(fragments.join(), location);
      final svg = exporter.svg(project);
      for (final fragment in fragments) {
        expect(svg, contains('aria-label="$fragment"'));
      }
      final pdf = await exporter.pdf(project);
      expect(pdf, isNotEmpty);
      if (python != null) {
        final text = await _inspectPdf(pdf, python);
        for (final fragment in fragments) {
          expect(text, contains(fragment));
        }
      }
    },
  );

  test('line separators never enter the PDF font subset', () async {
    final project = EcadProject(
      id: 'notes',
      name: 'Labels',
      pages: [
        Sheet(
          id: 'notes-page',
          name: 'Notes',
          number: '1',
          showFrame: false,
          graphics: [
            DrawingElement(
              id: 'lines',
              kind: DrawingKind.text,
              text: 'A\u2028B\u2029C\r\nD',
              position: const Vec2(100, 100),
              width: 20,
              height: 100,
            ),
          ],
        ),
      ],
    );
    final svg = exporter.svg(project);
    for (final line in ['A', 'B', 'C', 'D']) {
      expect(svg, contains('>$line</text>'));
    }
    final pdf = await exporter.pdf(project);
    if (python != null) {
      expect((await _inspectPdf(pdf, python)).trim(), 'A\nB\nC\nD');
    }
  });

  test('the validator and both print weights cover the same characters', () {
    final fonts = ExportFonts.loaded!;
    final candidates = String.fromCharCodes(
      Iterable<int>.generate(0x110000).where((n) => n < 0xd800 || n > 0xdfff),
    );
    final covered =
        candidates.replaceAll(unsupportedPdfGlyph, '').runes.toSet();
    for (final primary in [fonts.regular, fonts.bold]) {
      final codes = <int>{9, 10, 13};
      for (final data in [primary, ...fonts.symbols.values]) {
        final cmap = TtfParser(data).charToGlyphIndexMap;
        final glyphs = <int>{};
        for (final entry in cmap.entries) {
          if (entry.value == 0 || entry.key == 0) continue;
          expect(
            glyphs.add(entry.value),
            isTrue,
            reason: 'Shared glyph ${entry.value}',
          );
          codes.add(entry.key);
        }
      }
      expect(
        unsupportedPdfGlyph.hasMatch(String.fromCharCodes(codes)),
        isFalse,
      );
      expect(unsupportedPdfGlyph.hasMatch('②③→−μΩΔπ⌀⏚⎓⚡≤≥±√∞⇒'), isFalse);
      expect(covered, codes);
    }
  });

  test(
    'a multi-page drawing can subset the entire technical repertoire',
    () async {
      final symbols = ExportFonts.loaded!.symbolFamily.keys.toList();
      expect(symbols.length, greaterThan(1800));
      final project = EcadProject(
        id: 'drawing',
        name: 'Symbols',
        pages: [
          for (var page = 0; page < 8; page++)
            Sheet(
              id: 's$page',
              name: 'Symbols',
              number: '${page + 1}',
              showFrame: false,
              graphics: [
                for (var row = 0; row < 10; row++)
                  DrawingElement(
                    id: 'text${page}_$row',
                    kind: DrawingKind.text,
                    position: Vec2(50, 50.0 + row * 50),
                    width: 950,
                    height: 22,
                    bold: page.isOdd,
                    text:
                        'Δ→② Ω⏚⎓  ${String.fromCharCodes(symbols.skip((page ~/ 2 * 10 + row) * 48).take(48))} ≤ ③',
                  ),
              ],
            ),
        ],
      );
      expect(
        validateProject(project).where((d) => d.code == 'pdf_missing_glyph'),
        isEmpty,
      );
      final bytes = await exporter.pdf(project);
      expect(bytes, isNotEmpty);
      final svg = exporter.svg(project);
      for (final code in symbols) {
        final fonts = ExportFonts.loaded!;
        final face = fonts.symbolGlyphs[fonts.symbolFamily[code]]!;
        expect(
          face.path(face.font.charToGlyphIndexMap[code]!),
          startsWith('M'),
        );
      }
      expect(
        RegExp(
          r'<path d="M[^>]+stroke="none"[^>]+scale\(',
        ).allMatches(svg).length,
        greaterThanOrEqualTo(symbols.length * 2),
      );
      if (python != null) {
        final text = await _inspectPdf(bytes, python);
        for (final rune in symbols) {
          expect(text, contains(String.fromCharCode(rune)));
        }
      }
    },
  );
}
