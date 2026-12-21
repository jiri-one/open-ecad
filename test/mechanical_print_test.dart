// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:xml/xml.dart';
import '../packages/ecad_core/test/mechanics_fixture.dart';
import 'print_pixels.dart';

EcadProject _printMatrix(String language, int scale) {
  final p = mechanicsProject();
  final source = p.mountingLayouts.single;
  final page = p.pages.first;
  final (origin, width, height) = switch (scale) {
    1 => (Vec2.zero, 692.5, 562.5),
    2 => (const Vec2(56, 23), 247.5, 211.25),
    _ => (const Vec2(10, 26), 150.0, 104.375),
  };
  final random = math.Random(90 + scale);
  final layout = source.copyWith(
    openings: [
      ...source.openings,
      const MountingOpening(
        id: 'profile-bore',
        ownerId: 'lower',
        centerMm: Vec2(105, 0),
        widthMm: 5,
      ),
      for (var row = 0; row < 2; row++)
        for (var col = 0; col < 5; col++)
          MountingOpening(
            id: 'punch-$col-$row',
            centerMm: Vec2(
              65.0 + 25 * col + random.nextInt(5),
              84.0 + 22 * row + random.nextInt(4),
            ),
            widthMm: 2.0 + random.nextInt(5),
            heightMm: col.isEven ? 2.0 + random.nextInt(6) : null,
          ),
    ],
    measures: [
      ...source.measures,
      for (final x in [225.0, 179.0])
        MountingMeasure(
          id: 'horizontal-$x',
          fromMm: const Vec2(42, 40),
          toMm: Vec2(x, 40),
          offsetMm: -10,
        ),
      const MountingMeasure(
        id: 'vertical',
        fromMm: Vec2(230, 64),
        toMm: Vec2(230, 162),
        offsetMm: 25,
        axis: MeasureAxis.vertical,
      ),
      const MountingMeasure(
        id: 'oblique',
        fromMm: Vec2(40, 155),
        toMm: Vec2(100, 178),
        offsetMm: 0,
      ),
    ],
  );
  return p.copyWith(
    documentLanguage: language,
    mountingLayouts: [layout],
    pages: [
      for (final (i, projection) in MountingProjection.values.indexed)
        page.copyWith(
          id: 'view-$i',
          number: '${i + 1}',
          mountingView: page.mountingView!.copyWith(
            projection: projection,
            scaleDenominator: scale.toDouble(),
            originMm: origin,
            viewport: RectUnits(x: 40, y: 40, width: width, height: height),
            showComponentDimensions: false,
            showSurfaceDimensions: false,
          ),
        ),
    ],
  );
}

Map<String, Object> _inspect(
  DocumentPage page,
  MountingLayout layout,
  XmlElement root,
) {
  final view = page.sheet.mountingView!;
  final guides = page.guides!;
  final transform = MountingTransform(page.sheet, view);
  final clip = guides.printWindow;
  Offset project(Vec2 point) {
    final p = transform.toSheet(point);
    return Offset(p.x, p.y);
  }

  List<double> at(Offset p) {
    final v = transform.paper.toPdfPoints(Vec2(p.dx, p.dy));
    return [v.x, v.y];
  }

  final scale = transform.paper.mmPerUnit * 72 / 25.4;
  final width = math.max(.9, page.minimumWidthMm / transform.paper.mmPerUnit);
  void warning(String id, String key, String prefix) {
    final ws = guides.warnings.where(
      (w) =>
          w.mechanicalId == id &&
          w.sheetId == page.sheet.id &&
          w.code.startsWith(prefix),
    );
    expect(ws, isNotEmpty, reason: '$id $key $prefix');
    expect(
      ws.any((w) => w.text.render().contains(key)),
      isTrue,
      reason: '$id $key',
    );
    expect(
      page.diagnostics.any(
        (value) => value.contains(id) && value.contains(key),
      ),
      isTrue,
      reason: '$id $key',
    );
  }

  final marks = <List<Object>>[];
  final vectors = root.findAllElements('path').toList();
  final circles = root.findAllElements('circle').toList();
  final geometry = MountingGeometry(layout);
  final lines = guides.lines;
  final holes = guides.circles;
  final keys = {
    for (final h in layout.openings) h.id,
    for (final m in layout.measures) m.id,
  };
  expect(
    page.readability.where((r) => r.removed && keys.contains(r.item)),
    isEmpty,
  );
  for (final (i, opening) in layout.openings.indexed) {
    final h = geometry.resolve(opening)!;
    final center = project(h.centerMm);
    final box = Rect.fromCenter(
      center: center,
      width: h.widthMm * transform.unitsPerMm,
      height: h.heightMm * transform.unitsPerMm,
    );
    final outline = box.inflate(width / 2);
    final rims = holes.where((c) => c.id == h.id);
    final edges = lines.where(
      (l) => l.id == h.id && l.kind == 'opening-cutout',
    );
    final arms = lines.where((l) => l.id == h.id && l.kind == 'opening-center');
    final key = 'H${i + 1}';
    expect(
      circles.where((e) => e.getAttribute('data-opening') == h.id),
      hasLength(rims.length),
    );
    if (rims.isEmpty && edges.isEmpty) {
      expect(arms, isEmpty);
      if (outline.overlaps(clip)) {
        warning(h.id, key, 'mounting_opening_');
        warning(h.id, key, 'mounting_opening_center_');
      }
      continue;
    }
    _inside(clip, outline, h.id);
    if (h.round) {
      expect(rims.single.center, center);
      expect(rims.single.radius, closeTo(box.width / 2, .00001));
      marks.add([
        h.id,
        'circle',
        ...at(center),
        box.width / 2 * scale,
        width * scale,
      ]);
    } else {
      expect(edges, hasLength(4));
      expect(
        edges.map((l) => l.a),
        unorderedEquals([
          box.topLeft,
          box.topRight,
          box.bottomRight,
          box.bottomLeft,
        ]),
      );
    }
    if (arms.isEmpty) {
      warning(h.id, key, 'mounting_opening_center_');
    } else {
      expect(arms, hasLength(2));
      for (final arm in arms) {
        expect(((arm.a + arm.b) / 2 - center).distance, lessThan(.0001));
        expect(
          (arm.b - arm.a).distance,
          closeTo(box.shortestSide * .64, .0001),
        );
      }
    }
  }
  for (final (i, m) in layout.measures.indexed) {
    final parts = lines.where((l) => l.id == m.id);
    final value = guides.labels.where(
      (t) =>
          t.id == m.id &&
          (t.kind == 'measure-label' || t.kind == 'measure-index'),
    );
    final from = project(m.fromMm), to = project(m.toMm);
    if (parts.isEmpty) {
      expect(value, isEmpty);
      if (Rect.fromPoints(
        project(m.lineStart),
        project(m.lineEnd),
      ).inflate(width / 2).overlaps(clip)) {
        warning(m.id, 'M${i + 1}', 'mounting_measure_');
      }
      continue;
    }
    final main = parts.singleWhere((l) => l.kind == 'measure-line');
    final ticks = parts.where((l) => l.kind == 'measure-tick');
    expect(ticks, hasLength(2));
    expect(
      (main.b - main.a).distance,
      closeTo(m.lengthMm * transform.unitsPerMm, .0001),
    );
    expect(value, hasLength(1));
    for (final (p, source) in [(main.a, from), (main.b, to)]) {
      final tick = ticks.singleWhere(
        (l) => ((l.a + l.b) / 2 - p).distance < .0001,
      );
      expect((tick.b - tick.a).distance, closeTo(6 * math.sqrt2, .0001));
      if ((p - source).distance > .0001) {
        expect(
          parts.any(
            (l) =>
                l.kind == 'measure-extension' &&
                (l.a - source).distance < .0001 &&
                (l.b - p).distance < .0001,
          ),
          isTrue,
        );
      }
    }
  }
  for (final l in lines.where(
    (l) => keys.contains(l.id) && l.kind != 'opening-leader',
  )) {
    _inside(clip, Rect.fromPoints(l.a, l.b).inflate(width / 2), l.id);
    final match = vectors
        .where((v) => v.getAttribute('data-${l.kind}') == l.id)
        .any((v) {
          final nums =
              v
                  .getAttribute('d')!
                  .split(' ')
                  .where((s) => s != 'M' && s != 'L')
                  .map(double.parse)
                  .toList();
          return (Offset(nums[0], nums[1]) - l.a).distance < .0001 &&
              (Offset(nums[2], nums[3]) - l.b).distance < .0001 &&
              (double.parse(v.getAttribute('stroke-width')!) - width).abs() <
                  .0001;
        });
    expect(match, isTrue, reason: 'SVG $l');
    marks.add([l.id, l.kind, ...at(l.a), ...at(l.b), width * scale]);
  }
  return {
    'mechanics': marks,
    'visible': [
      for (final label in guides.labels)
        if (keys.contains(label.id)) label.text,
    ],
  };
}

void _inside(Rect clip, Rect ink, String id) {
  expect(
    clip.inflate(.0001).contains(ink.topLeft) &&
        clip.inflate(.0001).contains(ink.bottomRight),
    isTrue,
    reason: '$id $ink / $clip',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  for (final language in ['cs', 'en']) {
    for (final scale in [1, 2, 4]) {
      test(
        'unbroken mechanical marks in every projection, $language 1:$scale',
        () async {
          Languages.current = language;
          addTearDown(() => Languages.current = 'cs');
          final p = _printMatrix(language, scale);
          final pages = layoutDocument(p).pages;
          expect(pages, hasLength(4));
          final exporter = ProjectExportService();
          final svg = exporter.svg(p);
          final nodes =
              XmlDocument.parse(svg).rootElement.findElements('svg').toList();
          final specs = [
            for (final (i, page) in pages.indexed)
              _inspect(page, p.mountingLayouts.single, nodes[i]),
          ];
          if (Platform.environment['ECAD_PDF_PYTHON'] != null) {
            await checkPrintPixels(
              pdf: await exporter.pdf(p),
              svg: svg,
              pages: specs,
            );
          }
        },
      );
    }
  }
}
