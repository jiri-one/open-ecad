// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/services/drawing_text.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';

const _symbols = 'LAVA→②A√⏚ Ω Z';
const _decomposed = 'At\u030cB i\u0301 →\u0338C';
const _mixed = 'V→\u0301②\u0308√\u0301Z';
const _missing = '🧪🧪💡';
const _spaces = [
  0x20,
  0xa0,
  0x2000,
  0x2001,
  0x2002,
  0x2003,
  0x2004,
  0x2005,
  0x2006,
  0x2007,
  0x2008,
  0x2009,
  0x200a,
  0x202f,
  0x205f,
];
const _breaks = ['', '\n', '\r', '\r\n', '\u2028', '\u2029'];
const _emptyLine = 'A\u2028\u2003\u200a\u2029';
const _baseline = 'A\u2028\u2029';
const _direction = '1\u202e12−34\u202c ②Z';
final _lines = [
  _direction,
  'A→q\u0301\u0323 B②Z',
  'AV To LAVA office ffi ff fi fl ffl',
  _symbols,
  'AťB í ↛C',
  _decomposed,
  _mixed,
  'A\u200aB C\u202fD E\u00a0F',
  _missing,
  '\u00a0A\u2008B\u2009C\u200a',
  'X👩\u200d🔧💡\ufe0fY',
  'A\u{10780}B\u{1DF00}C',
  'a  A   B  C',
  'A\tB\tC',
  'AA\u2028BB\u2029CC\r\nDD',
  _emptyLine,
  _baseline,
  for (final (i, separator) in _breaks.indexed)
    '${i == 0 ? '' : 'S$i'}$separator\ufe0fB$i',
  '\u0301',
  '\uffff',
  for (final (i, code) in _spaces.indexed)
    'm${i}A${String.fromCharCode(code)}Bz',
];

EcadProject _drawing(bool bold) {
  final graphics = <DrawingElement>[];
  for (final (i, text) in _lines.indexed) {
    final multiline = drawingLineBreak.hasMatch(text);
    final size =
        multiline
            ? 28.0
            : text.length > 30
            ? 32.0
            : 48.0;
    final metrics = reportTextPainter(text, size, bold: bold);
    graphics.add(
      DrawingElement(
        id: 'label$i',
        kind: DrawingKind.text,
        text: text,
        bold: bold,
        fontSize: size,
        position: Vec2(25, (multiline ? 6 : 30) + i * 100.0),
        width: text == _emptyLine || text == _baseline ? 17.9 : metrics.width,
        height: multiline ? 84 : size,
        fill: '#000000',
      ),
    );
    metrics.dispose();
  }
  return EcadProject(
    id: 'drawing',
    name: 'Test',
    pages: [
      Sheet(
        id: 'sheet',
        name: 'Sheet',
        number: '1\u202e23\u202c',
        showFrame: false,
        width: 720,
        height: _lines.length * 100.0,
        paperSizeMm: SizeMm(
          width: 254,
          height: _lines.length * 100 * 25.4 / 72,
        ),
        graphics: graphics,
      ),
    ],
  );
}

Future<String> _canvas(Sheet sheet) async {
  final recorder = ui.PictureRecorder();
  final canvas =
      ui.Canvas(recorder)
        ..scale(2)
        ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
  for (final element in sheet.graphics) {
    DrawingVisual(element)
      ..paint(
        canvas,
        ink: const ui.Color(0xff000000),
        paper: const ui.Color(0xffffffff),
      )
      ..dispose();
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(1440, _lines.length * 200);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return base64Encode(data!.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  final chromium =
      Platform.environment['CHROME_EXECUTABLE'] ?? '/usr/bin/chromium';
  final Object chromiumSkip =
      Platform.environment['CI'] == 'true'
          ? 'Headless Chromium hangs on CI runners; local verification runs this probe'
          : File(chromium).existsSync()
          ? false
          : 'Chromium is unavailable';
  test('Chromium finds complete labels in the exported SVG', () async {
    final drawing = _drawing(false);
    final sheet = drawing.pages.single;
    // Chromium equates canonically equivalent spellings and runs of whitespace.
    for (final alternate in [false, true]) {
      final labels =
          sheet.graphics
              .where(
                (g) =>
                    const ['AťB í ↛C', _baseline].contains(g.text) == alternate,
              )
              .toList();
      final svg = ProjectExportService().svg(
        drawing.copyWith(pages: [sheet.copyWith(graphics: labels)]),
      );
      final directory = await Directory.systemTemp.createTemp('ecad-svg-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/drawing.svg');
      final queries = labels.map((g) => printSource(g.text)).toList();
      final probe = '''
<script><![CDATA[
window.addEventListener("load", () => {
  const errors = [];
  for (const query of ${jsonEncode(queries)}) {
    const selection = window.getSelection();
    selection.removeAllRanges();
    const matches = [];
    while(matches.length < 3 && window.find(query, true, false, false)) {
      const node = selection.anchorNode.parentElement.closest('text,foreignObject');
      const selected = selection.toString();
      // Chromium excludes an unattached leading VS16 from the selected range.
      const expected = query.replace(/^\\uFE0F/, "");
      matches.push(selected === expected ? node.textContent : selected);
    }
    if(matches.length !== 1 || matches[0] !== query) errors.push([query, matches]);
  }
  const label = [...document.querySelectorAll("text")].find(e=>e.textContent === "a  A   B  C");
  if (!$alternate && (label.getNumberOfChars() !== 11 || getComputedStyle(label).whiteSpace !== "pre"))
    errors.push(["spaces", label.getNumberOfChars()]);
  document.documentElement.replaceChildren();
  document.documentElement.setAttribute("data-errors", encodeURIComponent(JSON.stringify(errors)));
});
]]></script>
''';
      await file.writeAsString(
        svg.replaceRange(svg.lastIndexOf('</svg>'), null, '$probe</svg>'),
      );
      final result = await Process.run(chromium, [
        '--headless',
        '--disable-gpu',
        '--disable-background-networking',
        '--no-first-run',
        '--user-data-dir=${directory.path}/profile',
        '--dump-dom',
        file.uri.toString(),
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final errors = RegExp('data-errors="([^"]*)"').firstMatch(result.stdout)!;
      expect(jsonDecode(Uri.decodeComponent(errors[1]!)), isEmpty);
    }
  }, skip: chromiumSkip);

  for (final bold in [false, true]) {
    test(
      'print widths are additive without kerning or ligatures (bold=$bold)',
      () {
        double width(String text) {
          final painter = reportTextPainter(text, 48, bold: bold);
          final measured = painter.width;
          painter.dispose();
          return measured;
        }

        const label = 'AV To LAVA office ffi';
        final separate = label.split('').map(width).reduce((a, b) => a + b);
        expect(width(label), closeTo(separate, 0.001));
      },
    );

    test(
      'canvas, searchable PDF and SVG share cluster positions (bold=$bold)',
      () async {
        final project = _drawing(bold);
        final exporter = ProjectExportService();
        final graphics = project.pages.single.graphics;
        GraphicTextLayout layout(String text) =>
            GraphicTextLayout(graphics.singleWhere((g) => g.text == text));
        expect(layout(_emptyLine).scale, layout(_baseline).scale);
        final svg = exporter.svg(project);
        expect(svg, isNot(contains('\uffff')));
        expect(svg, contains(_symbols));
        expect(svg.contains('<tspan x="0">A</tspan>'), isTrue);
        expect(svg, contains('data-page="123"'));
        expect(svg, contains('role="img" aria-label="$_mixed"'));
        expect(svg, contains('<g opacity="0">'));
        expect(svg, contains('$_decomposed</text>'));
        expect(svg, isNot(contains('visibility="hidden"')));
        final pdf = await exporter.pdf(project);
        final python = Platform.environment['ECAD_PDF_PYTHON'];
        if (python == null) return;
        final process = await Process.start(python, ['-I', '-c', _compare]);
        final errors = process.stderr.transform(utf8.decoder).join();
        final log = process.stdout.transform(utf8.decoder).join();
        process.stdin.write(
          jsonEncode({
            'svg': svg,
            'pdf': base64Encode(pdf),
            'canvas': await _canvas(project.pages.single),
            'lines': _lines.map(printSource).toList(),
            'widths': [_lines.indexOf(_emptyLine), _lines.indexOf(_baseline)],
          }),
        );
        await process.stdin.close();
        expect(
          await process.exitCode,
          0,
          reason: '${await log}\n${await errors}',
        );
      },
    );
  }
}

const _compare = r'''
import base64, json, os, pathlib, re, shutil, subprocess, sys, tempfile
import xml.etree.ElementTree as ET
import pymupdf as pdf

data = json.load(sys.stdin)
root = ET.fromstring(data["svg"])
layer = ["".join(el.itertext()) for el in root.iter()
         if el.tag.split("}")[-1] in ("text", "foreignObject")]
assert layer == data["lines"], layer
doc = pdf.open(stream=base64.b64decode(data["pdf"]), filetype="pdf")
page = doc[0]
# PyMuPDF's default fallback for U+FFFD is a numeric CID.
assert doc.get_toc()[0][1] == "123 · Sheet", doc.get_toc()
sources = [bytes.fromhex(m.decode()).decode("utf-16-be") for m in
           re.findall(rb"/ActualText <feff([0-9a-f]+)>", page.read_contents())]
assert sources == data["lines"], sources
text = page.get_text(flags=pdf.TEXT_PRESERVE_WHITESPACE)
assert text == "".join(line + "\n" for line in sources), repr(text)
if shutil.which("pdftotext"):
    for flag in ["-raw", "-layout"]:
        text = subprocess.check_output(["pdftotext", flag, "-nopgbrk", "-", "-"],
                                       input=base64.b64decode(data["pdf"])).decode()
        # Poppler wraps RLO in its own directional embedding.
        for source in sources:
            wrapped = source.replace("\u202e", "\u202b\u202e\u202c")
            assert source in text or wrapped in text, (flag, repr(source), repr(text))

def ink(pix):
    grey = pdf.Pixmap(pdf.csGRAY, pix)
    rows = [set() for _ in data["lines"]]
    for i, pixel in enumerate(grey.samples[::grey.n]):
        if pixel < 145:
            x, y = i % grey.width, i // grey.width
            rows[y // 200].add((x, y))
    composed = data["lines"].index("AťB í ↛C")
    check(rows[composed], {(x, y-200) for x,y in rows[composed+1]}, "NFC/NFD", 0)
    def span(i):
        xs = [x for x,y in rows[i] if y % 200 < 70]
        return max(xs) - min(xs)
    assert len(set(map(span, data["widths"]))) == 1, list(map(span, data["widths"]))
    return rows

def check(target, result, label, tolerance=.005):
    for a,b in [(target, result), (result, target)]:
        assert a and b, label
        unmatched = sum(not any((x+dx,y+dy) in a for dx in range(-2,3) for dy in range(-2,3))
                        for x,y in b-a)
        assert unmatched <= tolerance * len(b), (label, unmatched, len(b))

canvas = ink(pdf.Pixmap(base64.b64decode(data["canvas"])))
def compare(name, pix):
    for line, target, result in zip(data["lines"], canvas, ink(pix)):
        check(target, result, (name, repr(line)))

compare("pdf",page.get_pixmap(matrix=pdf.Matrix(2,2)))
if shutil.which("rsvg-convert"):
    with tempfile.TemporaryDirectory() as temp:
        root = pathlib.Path(temp)
        for weight in ["Regular","SemiBold"]:
            shutil.copy(f"assets/fonts/NotoSans-{weight}.ttf", root)
        config = root / "fonts.conf"
        config.write_text(f"<fontconfig><dir>{root}</dir><cachedir>{root}/cache</cachedir></fontconfig>")
        image = subprocess.check_output(["rsvg-convert","-w","1440","-h",str(len(canvas)*200)],
            input=data["svg"].encode(), env={**os.environ,"FONTCONFIG_FILE":str(config)})
        compare("svg",pdf.Pixmap(image))
''';
