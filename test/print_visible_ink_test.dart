// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/graphic_text.dart';
import 'package:open_ecad/services/project_export.dart';

import 'print_pixels.dart';

DrawingElement _note(
  Vec2 p,
  String value,
  double w,
  double h, {
  double angle = 0,
}) => DrawingElement(
  id: 'note',
  kind: DrawingKind.text,
  position: p,
  text: value,
  width: w,
  height: h,
  fontSize: 13,
  rotation: angle,
);

DrawingElement _line(Vec2 p, Vec2 end, {double width = 1.1}) => DrawingElement(
  id: 'line',
  kind: DrawingKind.path,
  position: p,
  width: max(.1, end.x.abs()),
  height: max(.1, end.y.abs()),
  stroke: '#162034',
  strokeWidth: width,
  path: [
    PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
    PathSegment(verb: PathVerb.lineTo, points: [end]),
  ],
);

DrawingElement _panel(
  Vec2 p,
  double w,
  double h, {
  bool hole = false,
  String color = '#ffffff',
}) {
  List<PathSegment> rect(double margin) => [
    PathSegment(verb: PathVerb.moveTo, points: [Vec2(margin, margin)]),
    for (final point in [
      Vec2(w - margin, margin),
      Vec2(w - margin, h - margin),
      Vec2(margin, h - margin),
    ])
      PathSegment(verb: PathVerb.lineTo, points: [point]),
    PathSegment(verb: PathVerb.close, points: const []),
  ];
  return DrawingElement(
    id: 'panel',
    kind: DrawingKind.path,
    position: p,
    width: w,
    height: h,
    fill: color,
    evenOdd: hole,
    path: [...rect(0), if (hole) ...rect(14)],
  );
}

DrawingElement _window(Vec2 p, int alpha, {int shade = 255, double angle = 0}) {
  final pixels = raster.Image(width: 104, height: 58, numChannels: 4);
  for (final pixel in pixels) {
    final edge = pixel.x < 7 || pixel.x >= 97 || pixel.y < 5 || pixel.y >= 53;
    pixel.setRgba(shade, shade, shade, edge ? 255 : alpha);
  }
  return DrawingElement(
    id: 'image',
    kind: DrawingKind.image,
    position: p + const Vec2(44, 25.5) - const Vec2(104, 57.5).rotated(angle),
    rotation: angle,
    width: 208,
    height: 115,
    imageData: base64Encode(raster.encodePng(pixels)),
  );
}

typedef _Letter = ({Vec2 center, double w, double h});

Iterable<_Letter> _letters(DrawingElement note) sync* {
  final layout = GraphicTextLayout(note);
  for (final row in layout.rows) {
    final run = PrintRun(row.text, note.bold, note.fontSize);
    final sx = layout.scaleX * row.width / run.width;
    for (final b in run.boxes) {
      yield (
        center: note.toSheet(
          Vec2(
            row.left * layout.scaleX + b.center.dx * sx,
            (row.baseline + b.center.dy) * layout.scaleY,
          ),
        ),
        w: b.width * sx,
        h: b.height * layout.scaleY,
      );
    }
  }
}

class _Matrix {
  _Matrix(this.lang);
  final String lang;
  final reference = <DrawingElement>[];
  final foreign = <DrawingElement>[];
  final covers = <DrawingElement>[
    _panel(Vec2.zero, 1100, 780, color: '#000000'),
  ];
  final trial = <DrawingElement>[];
  final expected = <String, String>{};
  final checks = <Map<String, Object>>[];
  final sheet = Sheet(
    id: 'paper',
    name: 'Paper',
    number: '1',
    paperSizeMm: SizeMm.a4Landscape,
    frame: const FrameChoice.none(),
  );

  void add(
    String key,
    DrawingElement note, {
    List<DrawingElement> before = const [],
    List<DrawingElement> after = const [],
    String? obstruction,
  }) {
    DrawingElement named(DrawingElement g) => g.copyWith(id: '$key-${g.id}');
    final target = named(note);
    reference.add(target);
    foreign.addAll([...before, ...after].map(named));
    covers.addAll(
      after
          .where((g) => g.kind == DrawingKind.image || g.fill != null)
          .map(named),
    );
    trial.addAll([...before.map(named), target, ...after.map(named)]);
    if (obstruction != null) expected[target.id] = '$key-$obstruction';
    if ([...before, ...after].any((g) => g.id == 'dimension')) {
      expected['$key-dimension'] = '$key-line';
    }
    final transform = SheetTransform(sheet);
    final scale = transform.mmPerUnit * 72 / 25.4;
    checks.add({
      'id': key,
      'angle': note.rotation,
      'removed': obstruction != null,
      'rows': note.text.split('\n').map((s) => s.trim()).toList(),
      'glyphs': [
        for (final g in _letters(note))
          [
            transform.toPdfPoints(g.center).x,
            transform.toPdfPoints(g.center).y,
            g.w * scale,
            g.h * scale,
          ],
      ],
    });
  }

  EcadProject generate(double angle) {
    Vec2 position() => Vec2(
      72 + 270.0 * (checks.length % 4),
      36 + 151.0 * (checks.length ~/ 4),
    );
    final stroke = _line(const Vec2(-9, 18), const Vec2(135, 0));
    final line = _line(const Vec2(-4, 15), const Vec2(130, 0), width: 3.1);
    const origin = Vec2(-9, -7);
    final panel = _panel(origin, 145, 60);
    final window = _window(Vec2.zero, 0);
    final opaque = _window(Vec2.zero, 255);
    void note(
      String name,
      List<DrawingElement> under,
      List<DrawingElement> over, [
      String? other,
    ]) {
      final p = position();
      DrawingElement move(DrawingElement g) =>
          g.copyWith(position: p + g.position);
      add(
        name,
        _note(
          p,
          lang == 'cs' ? 'I ŘADA\n   ČÍSLO' : 'I ROW\n   NUMBER',
          116,
          46,
        ),
        before: under.map(move).toList(),
        after: over.map(move).toList(),
        obstruction: other,
      );
    }

    note('through', [stroke, window], [], 'line');
    note('above', [], [window]);
    note('opaque', [stroke, opaque], []);
    note('alpha', [stroke, _window(Vec2.zero, 112)], [], 'line');
    note('faded', [], [opaque.copyWith(opacity: .6)], 'image');
    note('black', [_window(Vec2.zero, 255, shade: 0)], [], 'image');
    note('masked', [line, panel], []);
    note('behind', [panel, line], [], 'line');
    note('opening', [line, _panel(origin, 145, 60, hole: true)], [], 'line');
    note('half', [line, _panel(origin, 37, 60)], [], 'line');
    note('translucent', [line, panel.copyWith(opacity: .55)], [], 'line');
    note('covered', [], [panel], 'panel');
    note('oblique', [], [_window(Vec2.zero, 0, angle: 9)]);
    note('reveal', [line], [_window(Vec2.zero, 0, angle: -8)], 'line');
    for (final first in [false, true]) {
      final p = position();
      final d = DrawingElement(
        id: 'dimension',
        kind: DrawingKind.path,
        position: p,
        width: 120,
        height: 32,
        fontSize: 12,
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
      final center = _letters(d.dimensionLabel(lang)!).first.center;
      final obstacles = [
        d,
        _line(center - const Vec2(0, 5), const Vec2(0, 10)),
      ];
      final side = d.geometry!.dimensionLine;
      final point = d.toSheet((side.start + side.end) / 2);
      final note = _note(p, 'I', 13, 22);
      add(
        'order-$first',
        note.copyWith(position: p + point - _letters(note).single.center),
        before: first ? obstacles : [],
        after: first ? [] : obstacles,
      );
    }
    add(
      'lines',
      _note(
        position(),
        lang == 'cs' ? 'OKRAJ\nDRUHÝ ŘÁDEK' : 'EDGE\nSECOND LINE',
        160,
        44,
      ),
    );
    for (final mode in ['counter', 'blank', 'edge']) {
      final ring = _note(
        position() + const Vec2(12, 12),
        'O',
        80,
        87,
        angle: angle,
      );
      final center = _letters(ring).single.center;
      switch (mode) {
        case 'counter':
          add(
            mode,
            ring,
            after: [
              _line(center - const Vec2(5, 0), const Vec2(10, 0), width: .9),
            ],
            obstruction: 'line',
          );
        case 'blank':
          add(mode, ring, after: [_panel(center - const Vec2(6, 5), 12, 10)]);
        case 'edge':
          add(
            mode,
            ring,
            after: [_panel(center - const Vec2(44, 3), 88, 6)],
            obstruction: 'panel',
          );
      }
    }
    return EcadProject(
      id: 'test',
      name: 'Ink',
      documentLanguage: lang,
      pages: [
        for (final (i, items) in [reference, foreign, covers, trial].indexed)
          sheet.copyWith(
            id: 'sheet-$i',
            number: '${i + 1}',
            graphics: [
              for (final g in items) i == 3 ? g : g.copyWith(id: '$i-${g.id}'),
            ],
          ),
      ],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  for (final lang in ['cs', 'en']) {
    test('a clipped paragraph is omitted as a whole ($lang)', () {
      final sheet = _Matrix(lang).sheet;
      final edge = SheetTransform(sheet).paperBoundsUnits.x;
      final text = _note(
        Vec2(edge - 15, 240),
        lang == 'cs' ? 'OKRAJ\nDRUHÝ ŘÁDEK' : 'EDGE\nSECOND LINE',
        160,
        44,
      );
      final p = EcadProject(
        id: 'test',
        name: 'Edge',
        documentLanguage: lang,
        pages: [
          sheet.copyWith(graphics: [text]),
        ],
      );
      final issue = layoutDocument(
        p,
      ).pages.single.readability.singleWhere((i) => i.removed);
      expect(issue.kind, ReadabilityKind.clipped);
      expect(ProjectExportService().svg(p), isNot(contains('<text')));
    });
    for (final width in [.25, .70]) {
      test(
        'visible paint determines complete print groups ($lang $width mm)',
        () async {
          Languages.current = lang;
          addTearDown(() => Languages.current = 'cs');
          final data = _Matrix(lang);
          final p = data.generate(width == .25 ? (lang == 'cs' ? 0 : 26) : -37);
          requireValidProject(p);
          final options =
              (await ExportPreview.prepare(
                p,
                ExportOptions(minimumWidthMm: width),
                cancelled: () => false,
              ))!;
          final pages = options.layout.pages;
          final direct = layoutDocument(
            p.copyWith(id: 'direct'),
            options: ExportOptions(minimumWidthMm: width),
          );
          expect({
            for (final i in direct.pages.last.readability)
              if (i.removed) i.item: i.other,
          }, data.expected);
          expect(pages.first.readability.where((i) => i.removed), isEmpty);
          final issues = pages.last.readability.where((i) => i.removed);
          expect({for (final i in issues) i.item: i.other}, data.expected);
          expect(issues.length, data.expected.length);
          final reason =
              issues.singleWhere((i) => i.item == 'counter-note').message;
          expect(
            reason,
            contains(
              lang == 'cs' ? 'zasahuje do znaku' : 'crosses into a character',
            ),
          );
          if (kIsWeb || Platform.environment['ECAD_PDF_PYTHON'] == null) return;
          final service = ProjectExportService();
          await checkPrintPixels(
            pdf: await service.pdf(p, options: options),
            svg: service.svg(p, options: options),
            pages: [
              {'visibleInk': data.checks},
            ],
          );
        },
      );
    }
  }
}
