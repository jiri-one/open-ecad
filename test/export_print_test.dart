// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-pdf/src/pdf/tests.rs, openecraft-core/src/{svg,plotstyle}/tests.rs
// and openecraft-analysis/tests/it/svg.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import '../packages/ecad_core/test/support.dart'
    show syntheticProject, syntheticDevice;

final _pixels = base64Encode(
  raster.encodePng(
    raster.Image(width: 8, height: 8, numChannels: 4)
      ..clear(raster.ColorRgba8(255, 0, 0, 255))
      ..setPixelRgba(7, 7, 0, 0, 255, 90),
  ),
);

DrawingElement _block(String id, Vec2 a, Vec2 b, String fill) =>
    drawingFromPoints(
      id,
      DrawingGeometry(DrawingShape.rectangle, [a, b]),
    ).copyWith(fill: fill, stroke: '#FDFDFD', strokeWidth: .1);

Sheet _sheet(String id) => Sheet(
  id: 's$id',
  name: 'Čidlo $id',
  number: id,
  width: 400,
  height: 200,
  paperSizeMm: const SizeMm(width: 200, height: 150),
  showFrame: false,
  drawingLayers: const [
    DrawingLayer(
      id: 'pen',
      name: 'Pen',
      locked: true,
      colour: '#ff0000',
      lineWidth: .2,
      pattern: StrokePattern.dashed,
    ),
    DrawingLayer(id: 'guide', name: 'Guide', printable: false),
    DrawingLayer(id: 'hidden', name: 'Hidden', visible: false),
  ],
  graphics: [
    _block('back$id', const Vec2(80, 45), const Vec2(180, 155), '#0000ff'),
    DrawingElement(
      id: 'img$id',
      kind: DrawingKind.image,
      position: const Vec2(160, 60),
      width: 80,
      height: 60,
      rotation: 90,
      imageData: _pixels,
    ),
    _block('front$id', const Vec2(118, 80), const Vec2(142, 104), '#FFFFFF'),
    DrawingElement(
      id: 'curve$id',
      kind: DrawingKind.path,
      position: const Vec2(200, 20),
      width: 100,
      height: 40,
      stroke: '#DDCCFF',
      layerId: 'pen',
      opacity: .1,
      path: [
        PathSegment(verb: PathVerb.moveTo, points: [const Vec2(0, 40)]),
        PathSegment(
          verb: PathVerb.cubicTo,
          points: [const Vec2(0, 0), const Vec2(80, 0), const Vec2(80, 40)],
        ),
        PathSegment(verb: PathVerb.lineTo, points: [const Vec2(100, 40)]),
      ],
    ),
    for (final layer in ['', 'guide', 'hidden'])
      DrawingElement(
        id: 'note$layer$id',
        kind: DrawingKind.text,
        position: const Vec2(205, 80),
        width: 130,
        height: 20,
        fill: '#F0F0F0',
        layerId: layer,
        text: layer.isEmpty ? 'Vodič #00ff00' : 'Missing-$layer',
      ),
    DrawingElement(
      id: 'title$id',
      kind: DrawingKind.text,
      position: const Vec2(220, 120),
      width: 75,
      height: 20,
      bold: true,
      text: 'Výkon',
    ),
  ],
);

EcadProject _project() =>
    EcadProject(id: 'print', name: 'Zátěž', pages: [_sheet('1'), _sheet('2')]);

class _SavedFile extends ProjectPersistence {
  late Uint8List bytes;
  @override
  Future<String?> saveBytes(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
    required String extension,
  }) async {
    this.bytes = bytes;
    return fileName;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  final service = ProjectExportService();

  test('SVG uses sheet coordinates, layer strokes and the original bitmap', () {
    final svg = service.svg(_project(), sheetId: 's1');
    expect(svg, contains('translate(0 25) scale(0.5)'));
    expect(svg, contains('translate(160 60) rotate(90)'));
    expect(
      svg,
      contains(
        'width="80" height="60" preserveAspectRatio="none" href="data:image/png;base64,$_pixels"',
      ),
    );
    expect(svg, contains('translate(200 20) rotate(0)'));
    expect(
      svg,
      contains(
        'd="M0 40 C0 0 80 0 80 40 L100 40" fill="none" stroke="#ff0000" stroke-width="0.2"',
      ),
    );
    expect(svg, contains('stroke-dasharray="8 4"'));
    expect(svg, contains('translate(205 80) rotate(0)'));
    expect(svg, contains('>Vodič #00ff00</text>'));
    expect(svg, isNot(contains('Missing-')));
    expect(svg, isNot(contains('<a ')));
  });

  test(
    'PDF shares fonts and the soft mask even across logos and sheets',
    () async {
      final frame = FrameTemplates.builtin;
      final source = _project();
      final project = source.copyWith(
        frameTemplates: [
          frame.copyWith(
            titleBlock: frame.titleBlock.copyWith(
              logo: FrameLogo(
                rectMm: const RectMm(x: 146, y: 2, width: 32, height: 8),
                imageData: _pixels,
              ),
            ),
          ),
        ],
        pages: [
          for (final sheet in source.pages)
            sheet.copyWith(
              showFrame: true,
              paperSizeMm: SizeMm.a3Landscape,
              graphics: [
                ...sheet.graphics,
                sheet.graphics[1].copyWith(
                  id: 'copy${sheet.id}',
                  position: const Vec2(310, 55),
                  opacity: .65,
                ),
              ],
            ),
        ],
      );
      final raw = latin1.decode(await service.pdf(project));
      expect('/Subtype/Image'.allMatches(raw), hasLength(2));
      expect('/SMask'.allMatches(raw), hasLength(1));
      final fontFiles =
          RegExp(
            r'/FontFile2\s+(\d+) 0 R',
          ).allMatches(raw).map((m) => m[1]).toSet();
      expect(fontFiles, hasLength(2));
      expect(raw, contains('/FlateDecode'));
    },
  );

  test(
    'a rotated device retains manual pin and caption anchors in sheet units',
    () {
      final device = syntheticDevice(
        id: 'd',
        kind: DeviceKind.fuse,
        position: const Vec2(500, 340),
      );
      final pin = geometryFor(device).ports.first.id;
      final sheet = Sheet(
        id: 'page',
        number: '1',
        name: 'Loop',
        showFrame: false,
        devices: [
          device.copyWith(
            rotation: 90,
            mirrored: true,
            labels: DeviceLabels(
              caption: const Vec2(25, 100),
              pins: {pin: const PinLabel(anchor: Vec2(-30, 60))},
            ),
          ),
        ],
      );
      final project = syntheticProject(
        id: 'p',
        name: 'Drawing',
        pages: [sheet],
      );
      final layout = SchematicLayout(
        ProjectResolver(project),
        project.pages.single,
      );
      final label = layout.ports['d']!.singleWhere((p) => p.manual);
      final caption = layout.exportCaptionOrigins['d']!;
      final svg = service.svg(
        project,
        options: const ExportOptions(mode: PrintMode.monochrome),
      );
      expect(svg, contains('data-device="d" transform="translate(500 340)"'));
      final labels = RegExp(
        r'<text x="([\d.-]+)" y="([\d.-]+)" font-size="(9|12)"[^>]*>([^<]+)</text>',
      ).allMatches(svg);
      final port = labels.singleWhere((m) => m[4] == label.text);
      final tag = labels.singleWhere((m) => m[3] == '12');
      expect(double.parse(port[1]!), closeTo(label.bounds.left, 1e-5));
      expect(double.parse(port[2]!), closeTo(label.baselines.first, 1e-5));
      expect(double.parse(tag[1]!), closeTo(caption.dx, 1e-5));
      expect(double.parse(tag[2]!), closeTo(caption.dy - 5, 1e-5));
    },
  );

  test(
    'saved files use the selected sheets, document language and print settings',
    () async {
      final file = _SavedFile();
      final export = ProjectExportService(persistence: file);
      final project = _project().copyWith(
        documentLanguage: 'en',
        pages: [_sheet('1'), _sheet('2'), _sheet('3')],
      );
      const options = ExportOptions(
        sheetIds: {'s3', 's1'},
        mode: PrintMode.monochrome,
      );
      final svgName = await export.saveSvg(project, options: options);
      expect(svgName, endsWith('-selection.svg'));
      expect(utf8.decode(file.bytes), export.svg(project, options: options));
      final pdfName = await export.savePdf(project, options: options);
      expect(pdfName, endsWith('-selection.pdf'));
      expect(
        RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(file.bytes)),
        hasLength(2),
      );
      final single = await export.saveSvg(
        project,
        options: const ExportOptions(sheetIds: {'s2'}),
      );
      expect(single, endsWith('-sheet.svg'));
      expect(utf8.decode(file.bytes), export.svg(project, sheetId: 's2'));
    },
  );

  test(
    'monochrome leaves a pale outlined panel white and its arrowhead black',
    () {
      final panel = _block(
        'panel',
        const Vec2(5, 5),
        const Vec2(85, 65),
        '#EDF1F5',
      );
      final arrow = drawingFromPoints(
        'arrow',
        DrawingGeometry(DrawingShape.line, [
          const Vec2(10, 30),
          const Vec2(70, 30),
        ], endArrow: DrawingArrow.filled),
      ).copyWith(stroke: '#ffffff');
      final project = _project().copyWith(
        pages: [
          _sheet('1').copyWith(graphics: [panel, arrow]),
        ],
      );
      final svg = service.svg(
        project,
        options: const ExportOptions(mode: PrintMode.monochrome),
      );
      expect(svg, contains('fill="#ffffff" stroke="#000000"'));
      expect(svg, contains('fill="#000000" stroke="none"'));
      expect(svg, isNot(contains('stroke="#ffffff"')));
    },
  );

  for (final mode in PrintMode.values) {
    final options = ExportOptions(mode: mode, minimumWidthMm: .35);
    test('SVG $mode keeps fills, print pens and readable text', () {
      final project = _project();
      final before = jsonEncode(project.toJson());
      final svg = service.svg(project, options: options);
      expect(svg, contains('stroke-width="0.7"'));
      expect(svg, contains('>Vodič #00ff00</text>'));
      expect(svg, isNot(contains('Missing-')));
      expect(
        svg,
        contains('fill="${mode == PrintMode.colour ? '#FFFFFF' : '#ffffff'}"'),
      );
      final pixels =
          RegExp(r'href="data:image/png;base64,([^"]+)"').firstMatch(svg)![1]!;
      final bitmap = raster.decodePng(base64Decode(pixels))!;
      final red = bitmap.getPixel(0, 0);
      expect(bitmap.getPixel(7, 7).a, 90);
      switch (mode) {
        case PrintMode.colour:
          expect(pixels, _pixels);
          expect(svg, contains('fill="#0000ff" stroke="#FDFDFD"'));
        case PrintMode.grayscale:
          expect([red.r, red.g, red.b], [76, 76, 76]);
          expect(svg, contains('stroke="#4c4c4c"'));
          expect(svg, contains('fill="#1d1d1d"'));
        case PrintMode.monochrome:
          expect([red.r, red.g, red.b], [0, 0, 0]);
          expect(svg, contains('fill="#000000" stroke="#000000"'));
          expect(svg, isNot(contains('opacity="0.1"')));
          expect(
            RegExp(
              r'(?:stroke|fill)="(#[0-9a-fA-F]{6})"',
            ).allMatches(svg).map((m) => m[1]).toSet(),
            {'#000000', '#ffffff'},
          );
      }
      expect(jsonEncode(project.toJson()), before);
    });

    test(
      'PDF $mode preserves sheet geometry, layer order, glyphs and bookmarks',
      () async {
        final python = Platform.environment['ECAD_PDF_PYTHON'];
        if (python == null) return;
        final data = await service.pdf(_project(), options: options);
        final facts = await _inspect(python, data);
        expect(facts['title'], 'Zátěž');
        expect(facts['bookmarks'], [
          [1, '1 · Čidlo 1', 1],
          [1, '2 · Čidlo 2', 2],
        ]);
        expect(facts['fonts'], 2);
        expect(facts['images'], 1);
        expect(facts['compressed'], isTrue);
        expect(facts['text'], contains('Vodič #00ff00'));
        expect(facts['text'], contains('Výkon'));
        expect(facts['text'], isNot(contains('Missing-')));
        expect(facts['bitmapBounds'], [50, 55, 80, 95]);
        expect(facts['curve'], [
          [100, 55],
          [100, 35],
          [140, 35],
          [140, 55],
        ]);
        expect(facts['width'], closeTo(.35, .002));
        expect(facts['textX'], closeTo(102.5, .2));
        expect(facts['overlay'], [255, 255, 255]);
        final expected = switch (mode) {
          PrintMode.colour => [255, 0, 0],
          PrintMode.grayscale => [76, 76, 76],
          PrintMode.monochrome => [0, 0, 0],
        };
        expect(facts['pixel'], expected);
        expect(facts['stroke'], expected);
        if (mode == PrintMode.monochrome) {
          expect(facts['opacity'], 1);
          expect(facts['inks'], [0]);
        }
      },
    );
  }
}

Future<Map<String, dynamic>> _inspect(String python, Uint8List bytes) async {
  final process = await Process.start(python, [
    '-I',
    '-c',
    r'''
import json, sys, pymupdf
doc = pymupdf.open(stream=sys.stdin.buffer.read(), filetype="pdf")
page = doc[0]
mm = 72/25.4
pix = page.get_pixmap()
paths = page.get_drawings()
line, curve = next((p,c) for p in paths for c in p["items"] if c[0] == "c")
def sample(x,y):
    return pix.pixel(round(x * mm),round(y * mm))
print(json.dumps({
  "title":doc.metadata["title"],
  "bookmarks":doc.get_toc(),
  "fonts":len({font[0] for p in doc for font in p.get_fonts()}),
  "images":len({img[0] for p in doc for img in p.get_images()}),
  "compressed":all(b"/FlateDecode" in doc.xref_object(x).encode() for p in doc for x in p.get_contents()),
  "text":page.get_text(),
  "bitmapBounds":[round(v/mm) for v in page.get_image_info()[0]["bbox"]],
  "curve":[[round(v/mm) for v in pt] for pt in curve[1:]],
  "width":line["width"]/mm,
  "opacity":line["stroke_opacity"],
  "inks":sorted({v for path in paths if path["color"] for v in path["color"]}),
  "stroke":[round(v*255) for v in line["color"]],
  "textX":next(w[0] for w in page.get_text("words") if w[4].startswith("Vodi"))/mm,
  "pixel":sample(65,60),
  "overlay":sample(65,70),
}))
''',
  ]);
  final result = process.stdout.transform(utf8.decoder).join();
  final error = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(bytes);
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: await error);
  return jsonDecode(await result) as Map<String, dynamic>;
}
