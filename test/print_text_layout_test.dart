// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';

const _lines = [
  '1\u202e12−34\u202c ②Z',
  'A→q\u0301\u0323 B②Z',
  'office ffi ff fi fl ffl',
  'AV To LAVA',
  'LAVA→②A√⏚ Ω Z',
  '\ufe0f',
  '\uffff',
];

EcadProject _drawing(bool bold) {
  final graphics = <DrawingElement>[];
  for (final (i, text) in _lines.indexed) {
    final metrics = reportTextPainter(printedText(text), 48, bold: bold);
    graphics.add(
      DrawingElement(
        id: 'label$i',
        kind: DrawingKind.text,
        text: text,
        bold: bold,
        fontSize: 48,
        position: Vec2(25, 16 + i * 100.0),
        width: metrics.width,
        height: 48,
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
        number: '1',
        showFrame: false,
        width: 720,
        height: 720,
        paperSizeMm: const SizeMm(width: 254, height: 254),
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
  final image = await picture.toImage(1440, 1440);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return base64Encode(data!.buffer.asUint8List());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  for (final bold in [false, true]) {
    test(
      'canvas, searchable PDF and SVG share cluster positions (bold=$bold)',
      () async {
        final project = _drawing(bold);
        final exporter = ProjectExportService();
        final svg = exporter.svg(project);
        expect(svg, isNot(contains(RegExp(r'[\u202e\u202c\uffff\ufe0f]'))));
        expect(svg, contains('LAVA→②A√⏚ Ω Z'));
        expect(
          svg,
          contains(RegExp(r'<text x="0 [0-9. ]+"[^>]*>AV To LAVA</text>')),
        );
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
            'lines': _lines.map(printedText).toList(),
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
import base64, json, os, pathlib, shutil, subprocess, sys, tempfile
import xml.etree.ElementTree as ET
import pymupdf as pdf

data = json.load(sys.stdin)
ET.fromstring(data["svg"])
doc = pdf.open(stream=base64.b64decode(data["pdf"]), filetype="pdf")
page = doc[0]
# Every space is explicit. Distance heuristics can invent a space between marks.
lines = page.get_text(flags=pdf.TEXT_INHIBIT_SPACES).splitlines()
assert lines == data["lines"], lines
trace = "".join(chr(c[0]) for s in page.get_texttrace() for c in s["chars"])
assert trace == "".join(data["lines"]), trace

def ink(pix):
    grey = pdf.Pixmap(pdf.csGRAY, pix)
    rows = [set() for _ in data["lines"]]
    for i, pixel in enumerate(grey.samples[::grey.n]):
        if pixel < 145:
            x, y = i % grey.width, i // grey.width
            rows[y // 200].add((x, y))
    return rows

canvas = ink(pdf.Pixmap(base64.b64decode(data["canvas"])))
def compare(name, pix):
    for line, target, result in zip(data["lines"], canvas, ink(pix)):
        # Allow only antialiasing and hinting differences at 144 dpi.
        for a,b in [(target, result), (result, target)]:
            assert a and b, (name, line)
            unmatched = sum(not any((x+dx,y+dy) in a for dx in range(-2,3) for dy in range(-2,3))
                            for x,y in b-a)
            assert unmatched < .005 * len(b), (name, line, unmatched, len(b))

compare("pdf",page.get_pixmap(matrix=pdf.Matrix(2,2)))
if shutil.which("rsvg-convert"):
    with tempfile.TemporaryDirectory() as temp:
        root = pathlib.Path(temp)
        for weight in ["Regular","SemiBold"]:
            shutil.copy(f"assets/fonts/NotoSans-{weight}.ttf", root)
        config = root / "fonts.conf"
        config.write_text(f"<fontconfig><dir>{root}</dir><cachedir>{root}/cache</cachedir></fontconfig>")
        image = subprocess.check_output(["rsvg-convert","-w","1440","-h","1440"],
            input=data["svg"].encode(), env={**os.environ,"FONTCONFIG_FILE":str(config)})
        compare("svg",pdf.Pixmap(image))
''';
