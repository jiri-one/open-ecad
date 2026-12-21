// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/cabinet_guides.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/live_findings.dart';
import 'package:open_ecad/services/mounting_annotations.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/widgets/diagnostic_text.dart';
import 'package:xml/xml.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';

typedef _Item =
    (double x, double y, double width, double height, CableEntry? entry);

EcadProject _scene(
  List<_Item> items,
  Rect crop, {
  double scale = 2,
  bool dimensions = false,
  bool rail = false,
  String language = 'cs',
}) {
  final base = cabinetProject(rails: [if (rail) benchRail()], placements: []);
  final parts = base.components.skip(3).toList();
  final page = base.pages.first;
  final u = 1 / (SheetTransform(page).mmPerUnit * scale);
  final view = page.mountingView!.copyWith(
    scaleDenominator: scale,
    originMm: Vec2(crop.left, crop.top),
    viewport: RectUnits(
      x: 40,
      y: 40,
      width: crop.width * u,
      height: crop.height * u,
    ),
    showComponentDimensions: dimensions,
  );
  return base.copyWith(
    documentLanguage: language,
    components: [
      ...base.components.take(3),
      for (final (i, item) in items.indexed)
        parts[i].copyWith(
          mountingSizeOverrideMm: DimensionsMm(
            width: item.$3,
            height: item.$4,
            depth: 10,
          ),
        ),
    ],
    pages: [page.copyWith(mountingView: view)],
    mountingLayouts: [
      base.mountingLayouts.single.copyWith(
        marginsMm: const MountingMargins(),
        placements: [
          for (final (i, item) in items.indexed)
            MountingPlacement(
              id: 'part$i',
              componentId: parts[i].id,
              railId: rail ? 'upper' : null,
              centerMm: Vec2(item.$1, item.$2),
              requirements: MountingRequirements(entry: item.$5),
            ),
        ],
      ),
    ],
  );
}

Map<String, EcadProject> examples() => {
  'neighbour': _scene(
    [(180, 18, 140, 36, CableEntry.top), (255, 18, 10, 36, null)],
    const Rect.fromLTWH(160, 0, 99, 48),
    scale: 1,
  ),
  'leader': _scene([
    (80, 80, 20, 36, CableEntry.unknown),
    (80, 44, 20, 36, null),
  ], const Rect.fromLTWH(42, 0, 76, 98)),
  'diamond': _scene([
    (80, 50, 20, 36, CableEntry.unknown),
  ], const Rect.fromLTWH(60, 10, 40, 84)),
  'dimensions': _scene(
    [(80, 50, 20, 36, CableEntry.unknown), (125, 50, 36, 36, null)],
    const Rect.fromLTWH(60, 25, 115, 100),
    rail: true,
    dimensions: true,
  ),
  'reserve': _scene(
    [
      (80, 50, 20, 36, CableEntry.unknown),
      (100, 50, 20, 36, CableEntry.unknown),
    ],
    const Rect.fromLTWH(0, 0, 280, 130),
    rail: true,
  ),
  'legend': _scene(
    [(80, 50, 20, 36, CableEntry.top)],
    const Rect.fromLTWH(78, 48, 4, 4),
    dimensions: true,
  ),
};

typedef _Stroke = ({String kind, String id, Offset a, Offset b, double width});
typedef _Text = ({String kind, String id, String text, Rect bounds});

double _number(XmlElement node, String name) =>
    double.parse(node.getAttribute(name)!);

List<double> _values(String text) =>
    RegExp(
      r'-?\d+(?:\.\d+)?',
    ).allMatches(text).map((m) => double.parse(m[0]!)).toList();

class _Drawing {
  _Drawing(String svg, Sheet sheet) {
    final start = svg.indexOf('<svg data-sheet="${sheet.id}"');
    final end = svg.indexOf('</svg>', start);
    final page = XmlDocument.parse(svg.substring(start, end + 6)).rootElement;
    final vp =
        page
            .findAllElements('clipPath')
            .singleWhere((e) => e.getAttribute('id') == 'mounting_${sheet.id}')
            .getElement('rect')!;
    clip = Rect.fromLTWH(
      _number(vp, 'x'),
      _number(vp, 'y'),
      _number(vp, 'width'),
      _number(vp, 'height'),
    );
    for (final g in page.findAllElements('g')) {
      for (final key in g.attributes.where(
        (a) => a.name.local.startsWith('data-'),
      )) {
        final kind = key.name.local.substring(5);
        if (!{
          'placement',
          'mounting-label',
          'entry-label',
          'component-dimensions',
          'component-legend',
          'rail-label',
        }.contains(kind)) {
          continue;
        }
        final values = _values(g.getAttribute('transform')!);
        final origin = Offset(values[0], values[1]);
        final vertical = values[2].abs() % 180 == 90;
        if (kind == 'placement') {
          final r = g.getElement('rect')!;
          final w = _number(r, 'width'), h = _number(r, 'height');
          bodies[key.value] = Rect.fromCenter(
            center: origin,
            width: vertical ? h : w,
            height: vertical ? w : h,
          ).intersect(clip);
          continue;
        }
        final t = g.getElement('text')!;
        final painter = reportTextPainter(
          t.innerText,
          _number(t, 'font-size'),
          bold: t.getAttribute('font-weight') == '600',
        );
        final width = _number(t, 'textLength') * values[3];
        final y =
            _number(t, 'y') -
            painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
        final x = _number(t, 'x');
        final bounds =
            vertical
                ? Rect.fromLTWH(
                  origin.dx + y,
                  origin.dy - x - width,
                  painter.height,
                  width,
                )
                : Rect.fromLTWH(
                  origin.dx + x,
                  origin.dy + y,
                  width,
                  painter.height,
                );
        painter.dispose();
        texts.add((
          id: key.value,
          kind: kind,
          text: t.innerText,
          bounds: bounds,
        ));
      }
    }
    for (final p in page.findAllElements('path')) {
      for (final key in p.attributes.where(
        (a) => a.name.local.startsWith('data-'),
      )) {
        final kind = key.name.local.substring(5);
        if (!kind.startsWith('entry-') &&
            !kind.startsWith('component-') &&
            !{
              'designation-leader',
              'rail-reserve',
              'mounting-zone',
            }.contains(kind)) {
          continue;
        }
        final d = _values(p.getAttribute('d')!);
        expect(d, hasLength(4));
        lines.add((
          id: key.value,
          kind: kind,
          a: Offset(d[0], d[1]),
          b: Offset(d[2], d[3]),
          width: _number(p, 'stroke-width'),
        ));
      }
    }
  }

  late final Rect clip;
  final bodies = <String, Rect>{};
  final texts = <_Text>[];
  final lines = <_Stroke>[];

  void check(String reason) {
    for (final (i, t) in texts.indexed) {
      for (final other in texts.skip(i + 1)) {
        expect(
          t.bounds.overlaps(other.bounds),
          isFalse,
          reason: '$reason $t / $other',
        );
      }
      for (final body in bodies.entries) {
        if (t.kind == 'mounting-label' && body.key == t.id) continue;
        expect(
          t.bounds.overlaps(body.value),
          isFalse,
          reason: '$reason $t / $body',
        );
      }
    }
    for (final line in lines) {
      final border =
          line.kind == 'rail-reserve' || line.kind == 'mounting-zone';
      final ink = Rect.fromPoints(
        line.a,
        line.b,
      ).inflate(line.width / 2).intersect(clip);
      if (ink.isEmpty && border) continue;
      for (final t in texts) {
        expect(ink.overlaps(t.bounds), isFalse, reason: '$reason $line / $t');
      }
      if (border) continue;
      expect(
        clip.inflate(.01).contains(line.a) &&
            clip.inflate(.01).contains(line.b),
        isTrue,
        reason: '$reason $line',
      );
      if (line.kind.endsWith('-leader')) {
        expect(
          bodies[line.id]!.inflate(.01).contains(line.a),
          isTrue,
          reason: '$reason $line',
        );
      }
      for (final body in bodies.entries) {
        if (body.key == line.id) continue;
        expect(
          ink.overlaps(body.value),
          isFalse,
          reason: '$reason $line / $body',
        );
      }
    }
  }
}

_Drawing _checkDrawing(
  EcadProject project,
  String reason, {
  String? svg,
  Sheet? page,
}) {
  requireValidProject(project);
  final sheet = page ?? project.pages.single;
  final view = sheet.mountingView!;
  final resolver = ProjectResolver(project);
  final drawing = _Drawing(svg ?? ProjectExportService().svg(project), sheet)
    ..check(reason);
  for (final p in project.mountingLayouts.single.placements) {
    if (!visibleInMountingView(resolver.mountingBounds(p)!, sheet)) continue;
    expect(drawing.bodies, contains(p.id), reason: reason);
    final labels = drawing.texts.where((t) => t.id == p.id);
    final legend =
        labels
            .where((t) => t.kind == 'component-legend')
            .map((t) => t.text)
            .join();
    final name = resolver.fullDesignation(resolver.components[p.componentId]!);
    expect(
      labels.any((t) => t.kind == 'mounting-label' && t.text == name) ||
          legend.contains(name),
      isTrue,
      reason: '$reason $name',
    );
    if (view.showComponentDimensions) {
      expect(
        labels.any((t) => t.kind == 'component-dimensions') ||
            legend.contains('×'),
        isTrue,
        reason: '$reason dimensions $name',
      );
    }
    final entry = resolver.mountingEntry(p);
    if (entry == null) continue;
    final lines = drawing.lines.where(
      (l) => l.id == p.id && l.kind == 'entry-${entry.name}',
    );
    if (lines.isEmpty) {
      final lang = project.documentLanguage;
      final t = translations(lang);
      expect(
        legend,
        contains(switch (entry) {
          CableEntry.top => t.cabinetEntryTop,
          CableEntry.bottom => t.cabinetEntryBottom,
          CableEntry.unknown => Msg.mountEntryPending.render(lang),
        }),
        reason: '$reason $name',
      );
    } else {
      expect(
        lines,
        hasLength(entry == CableEntry.unknown ? 4 : 3),
        reason: reason,
      );
      if (entry != CableEntry.unknown) {
        final shaft = lines.first;
        expect(shaft.a.dy < shaft.b.dy, entry == CableEntry.top);
        expect(
          drawing.bodies[p.id]!.inflate(4).contains(shaft.b) ||
              drawing.lines.any(
                (l) => l.id == p.id && l.kind == 'entry-leader',
              ),
          isTrue,
          reason: '$reason $name',
        );
      }
    }
  }
  return drawing;
}

Future<void> _checkPdf(EcadProject project, _Drawing drawing) async {
  final pdf = await ProjectExportService().pdf(project);
  expect(pdf, isNotEmpty);
  final python = Platform.environment['ECAD_PDF_PYTHON'];
  if (python == null) return;
  final process = await Process.start(python, [
    '-I',
    '-c',
    r'''
import json, sys, pymupdf
doc = pymupdf.open(stream=sys.stdin.buffer.read(), filetype="pdf")
page = doc[0]
print(json.dumps({
    "lines":[[*s[1],*s[2]] for path in page.get_drawings()
             for s in path["items"] if s[0]=="l"],
    "texts":[[s["text"], *s["bbox"]] for b in page.get_text("dict")["blocks"]
             for line in b.get("lines", []) for s in line["spans"]],
}))
''',
  ]);
  final text = process.stdout.transform(utf8.decoder).join();
  final error = process.stderr.transform(utf8.decoder).join();
  process.stdin.add(pdf);
  await process.stdin.close();
  expect(await process.exitCode, 0, reason: await error);
  final data = jsonDecode(await text) as Map<String, dynamic>;
  final paper = SheetTransform(project.pages.first);
  Offset point(Offset p) {
    final r = paper.toPdfPoints(Vec2(p.dx, p.dy));
    return Offset(r.x, r.y);
  }

  Rect box(Rect r) => Rect.fromPoints(point(r.topLeft), point(r.bottomRight));
  final paths = (data['lines'] as List).cast<List<dynamic>>();
  final spans = (data['texts'] as List).cast<List<dynamic>>();
  for (final l in drawing.lines) {
    final a = point(l.a), b = point(l.b);
    expect(
      paths.any(
        (s) =>
            (Offset(s[0], s[1]) - a).distance < .04 &&
            (Offset(s[2], s[3]) - b).distance < .04,
      ),
      isTrue,
      reason: '$l $a $b',
    );
  }
  for (final t in drawing.texts) {
    final expected = box(t.bounds);
    final matches = spans
        .where((s) => s[0] == t.text)
        .map((s) => Rect.fromLTRB(s[1], s[2], s[3], s[4]));
    expect(
      matches.any((b) => (b.center - expected.center).distance < 2),
      isTrue,
      reason: '$t $expected $matches',
    );
    for (final l in drawing.lines) {
      final ink = Rect.fromPoints(point(l.a), point(l.b)).inflate(.35);
      for (final actual in matches) {
        expect(ink.overlaps(actual), isFalse, reason: '$l $t $actual');
      }
    }
  }
}

EcadProject _adjacent({
  double width = 34.672,
  String name = '-X104.27',
  double rotation = 0,
}) {
  final p = _scene([
    rotation == 90
        ? (80, 80.4, 16.8, 36.27198974609375, null)
        : (80, 80.4, 36.27198974609375, 16.8, null),
    (79.2, 60, 34.672, 24, null),
  ], Rect.fromLTWH(61.864, 0, width, width == 34.672 ? 90.4 : 140));
  final layout = p.mountingLayouts.single;
  return p.copyWith(
    components: [
      for (final c in p.components)
        c.id == 'one' ? c.copyWith(designation: name) : c,
    ],
    mountingLayouts: [
      layout.copyWith(
        placements: [
          layout.placements.first.copyWith(rotation: rotation),
          layout.placements.last,
        ],
      ),
    ],
  );
}

EcadProject _withZone() {
  final p = _scene(
    [(80, 50, 20, 36, CableEntry.unknown)],
    const Rect.fromLTWH(0, 0, 190, 80),
    dimensions: true,
  );
  return p.copyWith(
    mountingLayouts: [
      p.mountingLayouts.single.copyWith(
        keepoutsMm: const [RectUnits(x: 53, y: 18, width: 65, height: 12)],
      ),
    ],
  );
}

EcadProject _fullView(SizeMm paper) {
  final p = _scene(
    [(200, 130, 350, 220, null)],
    const Rect.fromLTWH(50, 35, 100, 100),
    scale: 1,
    dimensions: true,
  );
  final s = p.pages.single.copyWith(
    width: 1100,
    height: 780,
    paperSizeMm: paper,
  );
  return p.copyWith(
    pages: [
      s.copyWith(
        mountingView: s.mountingView!.copyWith(
          viewport: defaultMountingViewport(p, s),
        ),
      ),
    ],
    mountingLayouts: [
      p.mountingLayouts.single.copyWith(widthMm: 600, heightMm: 400),
    ],
  );
}

DrawingElement _block(String id, double x, double width) => DrawingElement(
  id: id,
  kind: DrawingKind.path,
  position: Vec2(x, 0),
  width: width,
  height: 1000,
  fill: '#E0E0E0',
  layerId: 'backdrop',
  path: [
    PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
    for (final p in [Vec2(width, 0), Vec2(width, 1000), const Vec2(0, 1000)])
      PathSegment(verb: PathVerb.lineTo, points: [p]),
    PathSegment(verb: PathVerb.close),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final sample in examples().entries) {
    test(
      'a cropped entry stays legible in SVG and PDF · ${sample.key}',
      () async {
        final export = ProjectExportService();
        final svg = export.svg(sample.value);
        final drawing = _checkDrawing(sample.value, sample.key, svg: svg);
        for (final label in drawing.texts) {
          expect(svg, contains('data-${label.kind}="${label.id}"'));
          expect(svg, contains(label.text));
        }
        switch (sample.key) {
          case 'neighbour':
            expect(svg, contains('data-entry-top="part0"'));
          case 'dimensions':
            expect(svg, contains('20 × 36 mm'));
            expect(svg, contains('36 × 36 mm'));
            expect(svg, contains(Msg.mountEntryPending.render('cs')));
          case 'legend':
            expect(drawing.texts.single.bounds.overlaps(drawing.clip), isFalse);
            expect(drawing.texts.single.text, contains('-K0'));
          default:
            expect(svg, contains('data-entry-unknown="part0"'));
        }
        expect(await export.pdf(sample.value), isNotEmpty);
      },
    );
  }

  test(
    'adjoining bodies, directions and dimensions share disjoint ink at both scales',
    () {
      var count = 0;
      for (final language in ['cs', 'en']) {
        for (final direction in CableEntry.values) {
          for (final gap in [0.0, 1.0, 7.0]) {
            for (final bottom in [false, true]) {
              final y = bottom ? 230.0 : 10.0;
              final sample = _scene(
                [
                  (80, y, 20, 20, direction),
                  (100 + gap, y, 20, 20, CableEntry.unknown),
                  (
                    120 + gap,
                    y,
                    20,
                    20,
                    bottom ? CableEntry.bottom : CableEntry.top,
                  ),
                  (80, bottom ? 202 : 38, 20, 36, CableEntry.unknown),
                ],
                Rect.fromLTWH(77, bottom ? 155 : 0, 140, 85),
                language: language,
              );
              final sheet = sample.pages.single;
              final pages = <Sheet>[];
              for (final scale in [1.0, 2.0]) {
                final u = 1 / (SheetTransform(sheet).mmPerUnit * scale);
                for (final dimensions in [false, true]) {
                  for (final width in [7.0, 32.0, 67.0, 140.0]) {
                    final id = 'view${pages.length}';
                    pages.add(
                      sheet.copyWith(
                        id: id,
                        number: '${pages.length + 1}',
                        name:
                            '$language $scale $direction gap $gap bottom $bottom dimensions $dimensions crop $width',
                        mountingView: sheet.mountingView!.copyWith(
                          scaleDenominator: scale,
                          showComponentDimensions: dimensions,
                          viewport: RectUnits(
                            x: 40,
                            y: 40,
                            width: width * u,
                            height: 85 * u,
                          ),
                        ),
                      ),
                    );
                  }
                }
              }
              final project = sample.copyWith(pages: pages);
              final svg = ProjectExportService().svg(project);
              for (final page in pages) {
                _checkDrawing(project, page.name, svg: svg, page: page);
                count++;
              }
            }
          }
        }
      }
      expect(count, 576);
    },
  );

  test('several external cables at a terminal share its direction mark', () {
    final p = wiredTerminalProject();
    final cable = p.componentById('cable')!;
    for (final page in p.pages) {
      for (final direction in [null, CableEntry.top, CableEntry.bottom]) {
        final layout = p.mountingLayouts.single;
        final sample = p.copyWith(
          pages: [page],
          components: [
            ...p.components,
            cable.copyWith(id: 'cableB', designation: '-W2'),
          ],
          mountingLayouts: [
            layout.copyWith(
              placements: [
                layout.placements.single.copyWith(
                  requirements: MountingRequirements(entry: direction),
                ),
              ],
            ),
          ],
        );
        final drawing = _checkDrawing(sample, '${page.id} $direction');
        expect(
          drawing.lines.where(
            (l) => l.kind == 'entry-${(direction ?? CableEntry.unknown).name}',
          ),
          hasLength(direction == null ? 4 : 3),
        );
      }
    }
  });

  test(
    'a terminal leader avoids the neighbour and its designation in both formats',
    () async {
      for (final width in [34.672, 112.0]) {
        final sample = _adjacent(
          width: width,
          name: width > 100 ? '-X104.275' : '-X104.27',
        );
        final drawing = _checkDrawing(sample, 'terminal $width');
        expect(drawing.texts.map((t) => t.text).join(), contains('-X104.27'));
        if (width > 100) {
          expect(
            drawing.lines.any(
              (l) => l.kind == 'designation-leader' && l.id == 'part0',
            ),
            isTrue,
          );
        }
        await _checkPdf(sample, drawing);
      }
    },
  );

  test(
    'dimension text and leaders miss the hatched zone in both formats',
    () async {
      final sample = _withZone();
      final drawing = _checkDrawing(sample, 'zone');
      expect(
        drawing.lines.where((l) => l.kind == 'mounting-zone'),
        hasLength(6),
      );
      expect(drawing.texts.any((t) => t.text.contains('20 × 36 mm')), isTrue);
      await _checkPdf(sample, drawing);
    },
  );

  test(
    'a full default view leaves usable space beside its surface caption',
    () async {
      for (final paper in [SizeMm.a4Landscape, SizeMm.a3Landscape]) {
        final sample = _fullView(paper);
        final drawing = _checkDrawing(sample, 'paper ${paper.width}');
        if (paper == SizeMm.a4Landscape) {
          final legend = drawing.texts.singleWhere(
            (t) => t.kind == 'component-legend',
          );
          expect(legend.text, '-K0 · 350 × 220 mm');
          final caption = reportTextPainter(
            mountingSurfaceCaption(
              sample.mountingLayouts.single,
              sample.documentLanguage,
            ),
            mountingCaptionSize,
          );
          final rect =
              Offset(
                drawing.clip.left,
                drawing.clip.bottom + mountingCaptionGap,
              ) &
              caption.size;
          caption.dispose();
          expect(rect.overlaps(legend.bounds), isFalse);
        }
        await _checkPdf(sample, drawing);
      }
    },
  );

  test(
    'two printed columns leave a gap for the legend, a screen layer occupies no space',
    () async {
      final p = examples()['legend']!;
      final s = p.pages.single;
      for (final printed in [true, false]) {
        final sample = p.copyWith(
          pages: [
            s.copyWith(
              drawingLayers: [
                DrawingLayer(
                  id: 'backdrop',
                  name: 'Guides',
                  printable: printed,
                ),
              ],
              graphics:
                  printed
                      ? [_block('left', 0, 300), _block('right', 700, 300)]
                      : [_block('overlay', 0, 1000)],
            ),
          ],
        );
        final drawing = _checkDrawing(sample, 'print $printed');
        final legend = drawing.texts.single;
        if (printed) {
          expect(legend.bounds.left, greaterThan(300));
          expect(legend.bounds.right, lessThan(700));
        } else {
          final control = _checkDrawing(p, 'no overlay');
          expect(drawing.texts, control.texts);
          expect(drawing.lines, control.lines);
        }
        await _checkPdf(sample, drawing);
      }
    },
  );

  test(
    'long labels and rotated terminals remain unambiguous in cropped SVGs',
    () {
      for (final angle in [0.0, 90.0]) {
        for (final width in [34.672, 47.0, 112.0]) {
          for (final name in ['-X104.27', '-AUXILIARY-CONTROL-TERMINAL-X204']) {
            final p = _adjacent(width: width, name: name, rotation: angle);
            _checkDrawing(
              p.copyWith(documentLanguage: 'en'),
              '$angle $width $name',
            );
          }
        }
      }
    },
  );

  test(
    'a printed background cannot hide the omission marker on a rail',
    () async {
      final p = _scene(
        [(80, 50, 20, 36, CableEntry.top)],
        const Rect.fromLTWH(70, 32, 20, 36),
        rail: true,
        dimensions: true,
      );
      final sheet = p.pages.single.copyWith(
        drawingLayers: const [DrawingLayer(id: 'backdrop', name: 'Guides')],
        graphics: [_block('base', 0, 1000)],
      );
      final sample = p.copyWith(pages: [sheet]);
      final drawing = _Drawing(ProjectExportService().svg(sample), sheet)
        ..check('marker');
      final mark = drawing.lines.singleWhere(
        (l) => l.kind == 'component-marker',
      );
      expect(mark.id, 'part0');
      expect(drawing.bodies[mark.id]!.contains(mark.a), isTrue);
      expect(drawing.texts, isEmpty);
      final guides = CabinetGuides.forSheet(ProjectResolver(sample), sheet);
      expect(
        guides.warnings.map((w) => w.code),
        unorderedEquals([
          'mounting_dimensions_omitted',
          'mounting_designation_omitted',
          'mounting_entry_label_omitted',
        ]),
      );
      final row = ProjectQueries(sample).mounting('one').items.single;
      expect(row.designation, '-K0');
      expect(row.entry, CableEntry.top);
      expect(row.dimensionsMm?.width, 20);
      expect(row.dimensionsMm?.height, 36);
      expect(await ProjectExportService().pdf(sample), isNotEmpty);
    },
  );

  test(
    'a dense view keeps a mark and points to each missing value in the project check',
    () async {
      final p = examples()['legend']!;
      final sheet = p.pages.single;
      final tiny = sheet.copyWith(
        id: 'tiny',
        number: '42',
        width: 50,
        height: 50,
        mountingView: sheet.mountingView!.copyWith(
          viewport: const RectUnits(x: 0, y: 0, width: 50, height: 50),
        ),
      );
      final project = p.copyWith(
        pages: [sheet, tiny, tiny.copyWith(id: 'again', number: '43')],
      );
      requireValidProject(project);
      final export = ProjectExportService();
      final svg = export.svg(project);
      _checkDrawing(project, 'unaffected view', svg: svg, page: sheet);
      final drawing = _Drawing(svg, tiny)..check('tiny');

      expect(
        drawing.lines.any(
          (l) => l.kind == 'component-marker' && l.id == 'part0',
        ),
        isTrue,
      );
      expect(drawing.texts.any((t) => t.text.contains('×')), isFalse);
      expect(await export.pdf(project), isNotEmpty);
      final live = LiveFindings(project);
      addTearDown(live.dispose);
      await live.refresh();
      final warnings = live.current!.items.where(
        (i) => i.key.code == 'mounting_dimensions_omitted',
      );
      expect(
        warnings.map((w) => w.key.sheetId),
        unorderedEquals(['tiny', 'again']),
      );
      final resolver = ProjectResolver(project);
      for (final w in warnings) {
        expect(w.severity, DiagnosticSeverity.warning);
        expect(w.componentId, 'one');
        expect(w.key.layoutId, 'panel');
        final label = findingLabel(resolver, w)();
        expect(label, contains(resolver.sheets[w.sheetId]!.number));
        expect(label, contains('-K0'));
        expect(label, contains('Test plate'));
        expect(w.text.render('en'), contains('dimensions'));
      }
    },
  );
}
