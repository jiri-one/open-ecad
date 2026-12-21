// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/print_layout.dart' show frameTextWidth;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import '../packages/ecad_core/test/contact_image_fixture.dart';

Future<void> _inspect(String script, Map<String, Object> input) async {
  final python = Platform.environment['ECAD_PDF_PYTHON'];
  if (python == null) return;
  final process = await Process.start(python, ['-I', '-c', script]);
  final error = process.stderr.transform(utf8.decoder).join();
  final output = process.stdout.transform(utf8.decoder).join();
  process.stdin.write(jsonEncode(input));
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: '${await output}\n${await error}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test(
    'the field clip leaves the rightmost ink intact in both SVG readers',
    () async {
      final fields = <FrameField>[];
      for (final bold in [false, true]) {
        for (final text in ['EJEJEJEJEJ', 'flflflflfl']) {
          final width = frameTextWidth(text, 5, bold);
          fields.add(
            FrameField(
              id: 'value${fields.length}',
              rectMm: RectMm(
                x: 4,
                y: 4 + fields.length * 8.0,
                width: width + (text.startsWith('E') ? .02 : .001),
                height: 6.04,
              ),
              text: text,
              fontSizeMm: 5,
              minFontSizeMm: 5,
              bold: bold,
            ),
          );
        }
      }
      final project = EcadProject(
        id: 'type',
        name: 'Fields',
        frameTemplates: [
          FrameTemplates.builtin.copyWith(
            titleBlock: FrameTitleBlock(
              widthMm: 180,
              heightMm: 44,
              fields: fields,
            ),
          ),
        ],
        pages: [
          Sheet(
            id: 'a',
            name: 'Sheet',
            number: '1',
            frame: const FrameChoice.template(
              FrameTemplates.builtinId,
              zones: false,
            ),
          ),
        ],
      );
      final frame = layoutDocument(project).pages.single.frame;
      expect(frame.overflowFieldIds, isEmpty);
      expect(frame.lines.map((l) => l.text), fields.map((f) => f.text));
      for (final line in frame.lines) {
        expect(
          line.offset.dx + line.run.ink.right,
          lessThanOrEqualTo(line.clip.right),
        );
      }
      await _inspect(_raster, {
        'svg': ProjectExportService().svg(project),
        'boxes': [
          for (final l in frame.lines)
            [l.clip.left, l.clip.top, l.clip.right, l.clip.bottom],
        ],
      });
    },
  );

  test(
    'ink overhanging a glyph advance affects field placement and overflow',
    () {
      final project = EcadProject(
        id: 'type',
        name: 'Fields',
        frameTemplates: [
          FrameTemplates.builtin.copyWith(
            titleBlock: FrameTitleBlock(
              widthMm: 180,
              heightMm: 44,
              fields: [
                for (final (i, text) in ['J', 'f', 'Jf'].indexed)
                  FrameField(
                    id: 'value$i',
                    rectMm: RectMm(
                      x: 4,
                      y: 4 + i * 8.0,
                      width: i == 2 ? frameTextWidth(text, 5, false) : 6,
                      height: 6.04,
                    ),
                    text: text,
                    fontSizeMm: 5,
                    minFontSizeMm: 5,
                    align: i == 1 ? FrameTextAlign.right : FrameTextAlign.left,
                  ),
              ],
            ),
          ),
        ],
        pages: [
          Sheet(
            id: 'a',
            name: 'Sheet',
            number: '1',
            frame: const FrameChoice.template(
              FrameTemplates.builtinId,
              zones: false,
            ),
          ),
        ],
      );
      final layout = layoutDocument(project).pages.single;
      expect(layout.frame.overflowFieldIds, {'value2'});
      expect(layout.diagnostics.join(), contains('value2'));
      for (final line in layout.frame.lines.take(2)) {
        expect(
          line.offset.dx + line.run.ink.left,
          greaterThanOrEqualTo(line.clip.left - 1e-6),
        );
        expect(
          line.offset.dx + line.run.ink.right,
          lessThanOrEqualTo(line.clip.right + 1e-6),
        );
      }
    },
  );

  test(
    'the last glyph of a fractional report line stays inside the frame',
    () async {
      final note = '${'W' * 850}V';
      final advance = frameTextWidth(note, 2.8, false);
      final width = advance + 20 + 3.6 + .001;
      final seed = EcadProject(
        id: 'wide',
        name: 'Report',
        defaultFrame: const FrameChoice.template(
          FrameTemplates.builtinId,
          titleBlock: false,
          zones: false,
        ),
        frameTemplates: [FrameTemplates.builtin.copyWith(contentPaddingMm: 0)],
        pages: [
          Sheet(
            id: 'r',
            name: 'Report',
            number: '1',
            type: SheetType.billOfMaterials,
            locked: true,
            report: BomTableSpec(kind: BomReportKind.articles, note: note),
            paperSizeMm: SizeMm(width: width, height: 210),
          ),
        ],
      );
      final project = EcadProject.fromJson(seed.toJson());
      final page = layoutDocument(project).pages.single;
      final line = page.report!.texts.singleWhere((t) => t.source == note);
      expect(line.width, closeTo(advance, .0001));
      expect(line.x + line.run.ink.right, lessThan(width - 11.8));
      expect(page.diagnostics, isEmpty);
      await _inspect(_report, {
        'pdf': base64Encode(await ProjectExportService().pdf(project)),
        'note': note,
        'right': width - 10,
        'y': line.baseline,
      });
    },
  );

  test('pin signals and captions respect every explicit line break', () async {
    final seed = contactProject(image: null);
    final component = seed.components.single;
    final model = component.electrical!;
    for (final separator in ['\n', '\r', '\r\n', '\u2028', '\u2029']) {
      final signal = 'ALARM${separator}RESET';
      expect(wrapSchematicText(signal, 42), ['ALARM', 'RESET']);
      final changed = seed.copyWith(
        components: [
          component.copyWith(
            electrical: model.copyWith(
              terminals: [
                model.terminals.first.copyWith(signal: signal),
                ...model.terminals.skip(1),
              ],
            ),
          ),
        ],
      );
      final project = EcadProject.fromJson(changed.toJson());
      final pins =
          SchematicLayout(ProjectResolver(project), project.pages.first).ports;
      final pin = pins['dev_coil']!.first;
      expect(pin.text, 'AA1 · ALARM\nRESET');
      expect(pin.baselines, hasLength(2));
      expect(pin.baselines.last, greaterThan(pin.baselines.first));
      final exporter = ProjectExportService();
      final svg = exporter.svg(project);
      expect(svg.contains('ALARM</text>'), isTrue);
      expect(svg.contains('>RESET</text>'), isTrue);
      if (separator == '\u2028') {
        await _inspect(_pins, {
          'pdf': base64Encode(await exporter.pdf(project)),
        });
      }
    }
  });
}

const _pins = r'''
import base64, json, sys, pymupdf as pdf
doc = pdf.open(stream=base64.b64decode(json.load(sys.stdin)["pdf"]), filetype="pdf")
rows = doc[0].get_text().splitlines()
assert any(line.endswith("ALARM") for line in rows) and "RESET" in rows, rows
''';

const _report = r'''
import base64, json, sys, pymupdf as pdf
data = json.load(sys.stdin)
doc = pdf.open(stream=base64.b64decode(data["pdf"]), filetype="pdf")
page = doc[0]
pt = 72/25.4
note = data["note"]
assert note in page.get_text()
span, = [s for s in page.get_texttrace() if len(s["chars"]) == len(note)]
right = data["right"]
assert abs(span["bbox"][2]/pt - (right-1.8)) < .03, span["bbox"]
def ink(start, end):
    y = data["y"]
    box = pdf.Rect(start*pt, (y-3)*pt, end*pt, (y+1)*pt)
    return sum(v < 145 for v in page.get_pixmap(
        matrix=pdf.Matrix(8,8), clip=box, colorspace=pdf.csGRAY).samples)
assert ink(right-2.8,right-1.6) > 0
assert ink(right+.25,right+2) == 0
''';

const _raster = r'''
import json, os, pathlib, re, shutil, subprocess, sys, tempfile
import pymupdf as pdf

data = json.load(sys.stdin)
left, top = data["boxes"][0][:2]
left, top = left-2, top-2
# Crop at 16 pixels per millimetre so the full page need not be rasterized.
svg = re.sub(r'<svg [^>]+>', f'<svg xmlns="http://www.w3.org/2000/svg" width="640" height="640" viewBox="{left} {top} 40 40">', data["svg"], count=1)
with tempfile.TemporaryDirectory() as temp:
    root = pathlib.Path(temp)
    for weight in ["Regular","SemiBold"]:
        shutil.copy(f"assets/fonts/NotoSans-{weight}.ttf", root)
    config = root / "fonts.conf"
    config.write_text(f"<fontconfig><dir>{root}</dir><cachedir>{root}/cache</cachedir></fontconfig>")
    env = {**os.environ,"FONTCONFIG_FILE":str(config)}
    chromium = os.getenv("CHROME_EXECUTABLE", "chromium")
    # Headless Chromium hangs on CI runners; local verification renders with it.
    engines = ["rsvg-convert"] if os.getenv("CI") == "true" else ["rsvg-convert", chromium]
    for engine in engines:
        if not shutil.which(engine): continue
        def render(source):
            path = root/"test.svg"
            path.write_text(source)
            target = root/"test.png"
            if engine == chromium:
                command = [engine, "--headless", "--no-first-run", "--disable-background-networking",
                           "--disable-gpu", "--window-size=660,660", f"--user-data-dir={root}/profile",
                           f"--screenshot={target}", path.as_uri()]
            else:
                command = [engine, "-o", str(target), str(path)]
            subprocess.run(command, env=env, capture_output=True, check=True, timeout=30)
            image = pdf.Pixmap(pdf.csGRAY, pdf.Pixmap(str(target)))
            return image.samples[::image.n], image.width
        actual, width = render(svg)
        reference, _ = render(re.sub(r' clip-path="[^"]+"', "", svg))
        for x,y,right,bottom in data["boxes"]:
            stop = round((right-left)*16)
            edge = [row*width+col for row in range(round((y-top)*16), round((bottom-top)*16))
                    for col in range(stop-16,stop+32)]
            assert any(reference[i] < 145 for i in edge), (engine, x, y, "missing ink")
            assert all((actual[i] < 145) == (reference[i] < 145) for i in edge), (engine, x, y)
            assert not any(actual[i] < 145 and i%width > stop for i in edge), (engine, x, y)
''';
