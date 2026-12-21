// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-pdf/src/pdf/tests.rs, openecraft-core/src/{svg,plotstyle}/tests.rs
// and openecraft-analysis/tests/it/svg.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_images.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:pdf/pdf.dart';
import '../packages/ecad_core/test/support.dart'
    show syntheticProject, syntheticDevice;

String svgWithJoinedSpans(String svg) =>
    svg.replaceAll(RegExp(r'</?tspan\b[^>]*>'), '');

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

  test('bookmarks preserve UTF-16 surrogate pairs and punctuation', () async {
    final sheet = _sheet('1').copyWith(number: '<&"', name: 'Ovládání "<&> 🧪');
    final project = _project().copyWith(pages: [sheet]);
    final pdf = await service.pdf(project);
    final python = Platform.environment['ECAD_PDF_PYTHON'];
    if (python != null) {
      expect((await _inspect(python, pdf))['bookmarks'], [
        [1, '<&" · Ovládání "<&> 🧪', 1],
      ]);
    }
    expect(latin1.decode(pdf), contains('d83eddea'));
  });

  test('monochrome labels contrast with the topmost visible fill', () async {
    DrawingElement label(String id, double x) => DrawingElement(
      id: id,
      kind: DrawingKind.text,
      position: Vec2(x, 56),
      width: 42,
      height: 12,
      fill: '#ffffff',
      text: id,
    );
    final sheet = _sheet('1').copyWith(
      graphics: [
        _block('green', const Vec2(24, 20), const Vec2(160, 90), '#00c040'),
        _block('cover', const Vec2(100, 25), const Vec2(150, 88), '#ffffff'),
        _block(
          'hidden',
          const Vec2(25, 30),
          const Vec2(87, 75),
          '#ffffff',
        ).copyWith(opacity: 0),
        label('SIGNAL', 35),
        label('PANEL', 105),
        label('PAPER', 200),
      ],
    );
    final project = _project().copyWith(pages: [sheet]);
    const options = ExportOptions(mode: PrintMode.monochrome);
    final svg = service.svg(project, options: options);
    for (final (label, colour) in [
      ('SIGNAL', '#ffffff'),
      ('PANEL', '#000000'),
      ('PAPER', '#000000'),
    ]) {
      expect(
        svgWithJoinedSpans(svg),
        matches(RegExp('fill="$colour"[^>]*>$label</text>')),
      );
    }
    final python = Platform.environment['ECAD_PDF_PYTHON'];
    if (python != null) {
      final pdf = await service.pdf(project, options: options);
      final facts = await _inspect(python, pdf, panel: true);
      expect(facts['text'], {'SIGNAL': 0xffffff, 'PANEL': 0, 'PAPER': 0});
    }
  });

  for (final mode in [PrintMode.colour, PrintMode.grayscale]) {
    test(
      '$mode composites the stroke over the partially filled path',
      () async {
        final sheet = _sheet('1').copyWith(
          graphics: [
            _block('back', Vec2.zero, const Vec2(400, 200), '#eeffff'),
            _block(
              'front',
              const Vec2(40, 40),
              const Vec2(120, 120),
              '#00ff00',
            ).copyWith(stroke: '#ff00ff', strokeWidth: 6, opacity: .5),
          ],
        );
        final project = _project().copyWith(pages: [sheet]);
        final options = ExportOptions(mode: mode);
        final svg = service.svg(project, options: options);
        expect(svg, contains('fill-opacity="0.5"'));
        expect(svg, contains('stroke-opacity="0.5"'));
        expect(svg, isNot(contains(' opacity="0.5"')));
        final python = Platform.environment['ECAD_PDF_PYTHON'];
        if (python != null) {
          final pdf = await service.pdf(project, options: options);
          final sample =
              (await _inspect(python, pdf, panel: true))['edge'] as List;
          final expected =
              mode == PrintMode.colour ? [187, 128, 191] : [152, 152, 152];
          for (var i = 0; i < 3; i++) {
            expect(sample[i], closeTo(expected[i], 3));
          }
        }
      },
    );
  }

  test('PNG header and checksum errors are localized before saving', () async {
    final language = Languages.current;
    addTearDown(() => Languages.current = language);
    final valid = base64Decode(_pixels);
    final broken = Uint8List.fromList(valid)..[29] ^= 1;
    final corrupt = throwsA(
      isA<FormatException>().having(
        (e) => e.message,
        'message',
        predicate((text) => text == l10n.couldNotLoadEmbeddedPngForExport),
      ),
    );
    for (final bytes in [valid.sublist(0, 33), broken]) {
      final sheet = _sheet('1');
      final project = _project().copyWith(
        pages: [
          sheet.copyWith(
            graphics: [
              sheet.graphics[1].copyWith(imageData: base64Encode(bytes)),
            ],
          ),
        ],
      );
      requireValidProject(project);
      for (final mode in PrintMode.values) {
        final options = ExportOptions(mode: mode);
        for (final lang in ['cs', 'en']) {
          Languages.current = lang;
          expect(() => service.svg(project, options: options), corrupt);
          await expectLater(
            service.saveSvg(project, options: options),
            corrupt,
          );
          await expectLater(service.pdf(project, options: options), corrupt);
        }
      }
    }
  });

  test(
    'large PNG conversion lets the event loop run during both exports',
    () async {
      final png = raster.Image(width: 1536, height: 1024, numChannels: 4)
        ..clear(raster.ColorRgba8(30, 240, 40, 220));
      final sheet = _sheet('1');
      final project = _project().copyWith(
        pages: [
          sheet.copyWith(
            graphics: [
              sheet.graphics[1].copyWith(
                imageData: base64Encode(raster.encodePng(png, level: 1)),
              ),
            ],
          ),
        ],
      );
      final export = ProjectExportService(persistence: _SavedFile());
      const options = ExportOptions(mode: PrintMode.grayscale);
      for (final save in [export.saveSvg, export.savePdf]) {
        var ticks = 0;
        final timer = Timer.periodic(
          const Duration(milliseconds: 1),
          (_) => ticks++,
        );
        try {
          await save(project, options: options);
          expect(ticks, greaterThan(3));
        } finally {
          timer.cancel();
        }
      }
    },
  );

  test(
    'PDF retains only compressed image and mask streams before save',
    () async {
      final doc = PdfDocument();
      final bitmap = raster.Image(width: 640, height: 480, numChannels: 4)
        ..clear(raster.ColorRgba8(30, 240, 40, 220));
      for (var index = 0; index < 4; index++) {
        bitmap.setPixelRgba(0, 0, index, 0, 0, 220);
        await pdfPrintImage(
          doc,
          base64Encode(raster.encodePng(bitmap, level: 1)),
          PrintMode.colour,
        );
      }
      final streams = doc.objects.whereType<PdfImage>();
      expect(streams, hasLength(8));
      for (final stream in streams) {
        expect(stream.params['/Filter'], const PdfName('/FlateDecode'));
        expect(stream.buf.offset, lessThan(4096));
      }
    },
  );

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
    expect(svgWithJoinedSpans(svg), contains('>Vodič #00ff00</text>'));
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
      final caption = layout.captionLines['d']!.first;
      final svg = service.svg(
        project,
        options: const ExportOptions(mode: PrintMode.monochrome),
      );
      expect(svg, contains('data-device="d" transform="translate(500 340)"'));
      final labels = RegExp(
        r'<text x="([\d.-]+)[^"]*" y="([\d.-]+)" font-size="(9|12)"[^>]*>([^<]+)</text>',
      ).allMatches(svg);
      final port = labels.singleWhere((m) => m[4] == label.text);
      final tag = labels.singleWhere((m) => m[3] == '12');
      expect(double.parse(port[1]!), closeTo(label.bounds.left, 1e-5));
      expect(double.parse(port[2]!), closeTo(label.baselines.first, 1e-5));
      expect(double.parse(tag[1]!), closeTo(caption.bounds.left, 1e-5));
      expect(double.parse(tag[2]!), closeTo(caption.baseline, 1e-5));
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
      expect(svgWithJoinedSpans(svg), contains('>Vodič #00ff00</text>'));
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

Future<Map<String, dynamic>> _inspect(
  String python,
  Uint8List bytes, {
  bool panel = false,
}) async {
  final details =
      panel
          ? r'''
pix = page.get_pixmap(matrix=pymupdf.Matrix(2, 2))
mm = 2*72/25.4
print(json.dumps({
  "text":{s["text"]:s["color"] for b in page.get_text("dict")["blocks"]
          for l in b.get("lines", []) for s in l["spans"]},
  "edge":pix.pixel(round(21*mm),round(62*mm)),
}))
'''
          : r'''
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
''';
  final process = await Process.start(python, [
    '-I',
    '-c',
    '''
import json, sys, pymupdf
doc = pymupdf.open(stream=sys.stdin.buffer.read(), filetype="pdf")
page = doc[0]
$details
''',
  ]);
  final result = process.stdout.transform(utf8.decoder).join();
  final error = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(bytes);
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: await error);
  return jsonDecode(await result) as Map<String, dynamic>;
}
