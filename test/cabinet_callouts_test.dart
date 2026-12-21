// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp, Scaffold;
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/layout_diagnostics.dart';
import 'package:open_ecad/editor/mounting_canvas.dart';
import 'package:open_ecad/editor/spatial_index.dart'
    show distanceToSegment, segmentIntersects;
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/cabinet_guides.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/live_findings.dart';
import 'package:open_ecad/services/mounting_annotations.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/widgets/diagnostic_text.dart';
import 'package:xml/xml.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import 'mounting_report_integration_test.dart' show denseTerminals;
import 'print_pixels.dart';

typedef _Item =
    (double x, double y, double width, double height, CableEntry? entry);

EcadProject _scene(
  List<_Item> items,
  Rect crop, {
  double scale = 2,
  bool dimensions = false,
  bool rail = false,
  bool a4 = false,
  String language = 'cs',
}) {
  final base = cabinetProject(rails: [if (rail) benchRail()], placements: []);
  final parts = base.components.skip(3).toList();
  final page =
      a4
          ? base.pages.first.copyWith(
            width: 1100,
            height: 780,
            paperSizeMm: SizeMm.a4Landscape,
          )
          : base.pages.first;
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

bool _isMark(String kind) => const {
  'entry-top',
  'entry-bottom',
  'entry-unknown',
  'component-marker',
}.contains(kind);

void _insideOwner(Rect ink, Rect body, String reason) {
  expect(
    body.inflate(.01).contains(ink.topLeft) &&
        body.inflate(.01).contains(ink.bottomRight),
    isTrue,
    reason: '$reason $ink / $body',
  );
}

class _Drawing {
  _Drawing(this.svg, Sheet sheet) {
    final start = svg.indexOf('<svg data-sheet="${sheet.id}"');
    final end = svg.indexOf('</svg>', start);
    final page = XmlDocument.parse(svg.substring(start, end + 6)).rootElement;
    final surface = page
        .findAllElements('rect')
        .singleWhere((e) => e.getAttribute('data-surface') != null);
    final ref = surface.parentElement!.getAttribute('clip-path');
    final vp =
        page
            .findAllElements('clipPath')
            .singleWhere((e) => 'url(#${e.getAttribute('id')})' == ref)
            .getElement('rect')!;
    clip = Rect.fromLTWH(
      _number(vp, 'x'),
      _number(vp, 'y'),
      _number(vp, 'width'),
      _number(vp, 'height'),
    );
    final physical = SheetTransform(sheet).paperBoundsUnits;
    paper = Rect.fromLTWH(
      physical.x,
      physical.y,
      physical.width,
      physical.height,
    );
    if (!clip.isEmpty) _insideOwner(clip, paper, 'paper');
    for (final c in page.findAllElements('circle')) {
      final id = c.getAttribute('data-opening');
      if (id == null) continue;
      holes[id] = Rect.fromCircle(
        center: Offset(_number(c, 'cx'), _number(c, 'cy')),
        radius: _number(c, 'r'),
      );
    }
    final clips = <String, Rect>{};
    for (final c in page.findAllElements('clipPath')) {
      final r = c.getElement('rect');
      if (r != null) {
        clips['url(#${c.getAttribute('id')})'] = Rect.fromLTWH(
          _number(r, 'x'),
          _number(r, 'y'),
          _number(r, 'width'),
          _number(r, 'height'),
        );
      }
    }
    void checkClip(String id, XmlElement node, Rect ink) {
      final r = clips[node.getAttribute('clip-path')];
      expect(r, isNotNull, reason: id);
      _insideOwner(ink, r!, 'missing ink $id');
      _insideOwner(r, interiors[id]!, 'component clip $id');
      markClips.add(r);
      for (final other in exclusions.entries) {
        if (other.key != id) {
          expect(r.overlaps(other.value), isFalse, reason: '$id $r / $other');
        }
      }
    }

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
          'component-index',
          'component-legend-index',
          'component-legend',
          'rail-label',
          'opening-side',
          'opening-map',
          'opening-legend-index',
          'opening-label',
          'opening-index',
          'opening-legend',
          'measure-label',
          'measure-index',
          'measure-legend',
          'busbar-label',
          'busbar-index',
          'busbar-legend',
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
          final margin = _number(r, 'stroke-width') / 2 + .55;
          interiors[key.value] = bodies[key.value]!.deflate(margin);
          exclusions[key.value] = bodies[key.value]!.inflate(margin);
          continue;
        }
        expect(
          g.ancestors.whereType<XmlElement>().where(
            (e) => e.getAttribute('clip-path') != null,
          ),
          isEmpty,
          reason: 'clipped $kind',
        );
        final rows = <_Text>[];
        for (final t in g.findElements('text')) {
          expect(t.innerText, isNot(contains('\n')));
          expect(t.getAttribute('lengthAdjust'), 'spacingAndGlyphs');
          final painter = reportTextPainter(
            t.innerText,
            _number(t, 'font-size'),
            bold: t.getAttribute('font-weight') == '600',
          );
          final width = _number(t, 'textLength');
          expect(width, closeTo(painter.width, .01));
          final y =
              _number(t, 'y') -
              painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
          final x = _values(t.getAttribute('x')!).first;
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
          expect(rows.every((r) => !r.bounds.overlaps(bounds)), isTrue);
          rows.add((
            id: key.value,
            kind: kind,
            text: t.innerText,
            bounds: bounds,
          ));
        }
        textRows.addAll(rows);
        texts.add((
          id: key.value,
          kind: kind,
          text: rows.map((r) => r.text).join('\n'),
          bounds: rows
              .map((r) => r.bounds)
              .reduce((a, b) => a.expandToInclude(b)),
        ));
      }
    }
    for (final circle in page.findAllElements('circle')) {
      for (final kind in [
        'component-index',
        'component-legend-index',
        'opening-index',
        'opening-legend-index',
        'measure-index',
        'busbar-index',
      ]) {
        final id = circle.getAttribute('data-$kind-ring');
        if (id == null) continue;
        final center = Offset(_number(circle, 'cx'), _number(circle, 'cy'));
        final radius = _number(circle, 'r');
        final width = _number(circle, 'stroke-width');
        final ink = Rect.fromCircle(center: center, radius: radius + width / 2);
        if (kind == 'component-index') checkClip(id, circle, ink);
        final text = texts.singleWhere((t) => t.id == id && t.kind == kind);
        expect((center - text.bounds.center).distance, lessThan(.01));
        expect(
          (center - text.bounds.topLeft).distance,
          lessThan(radius - width / 2),
        );
        rings[(id, kind)] = (ink: ink, width: width);
      }
    }
    for (final p in page.findAllElements('path')) {
      for (final key in p.attributes.where(
        (a) => a.name.local.startsWith('data-'),
      )) {
        final kind = key.name.local.substring(5);
        if (!kind.startsWith('entry-') &&
            !kind.startsWith('component-') &&
            !kind.startsWith('opening-') &&
            !kind.startsWith('measure-') &&
            !kind.startsWith('busbar') &&
            !{
              'designation-leader',
              'rail-reserve',
              'mounting-zone',
            }.contains(kind)) {
          continue;
        }
        final d = _values(p.getAttribute('d')!);
        if (_isMark(kind)) {
          checkClip(
            key.value,
            p,
            Rect.fromPoints(
              Offset(d[0], d[1]),
              Offset(d[2], d[3]),
            ).inflate(_number(p, 'stroke-width') / 2),
          );
        }
        expect(d, hasLength(4));
        if (d[0] == d[2] && d[1] == d[3]) continue;
        if (kind == 'opening-cutout') {
          final rect = Rect.fromPoints(Offset(d[0], d[1]), Offset(d[2], d[3]));
          holes[key.value] = holes[key.value]?.expandToInclude(rect) ?? rect;
          cutouts.add(key.value);
        }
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

  final String svg;
  late final Rect clip, paper;
  final bodies = <String, Rect>{};
  final markClips = <Rect>{};
  final interiors = <String, Rect>{};
  final exclusions = <String, Rect>{};
  final rings = <(String, String), ({Rect ink, double width})>{};
  final holes = <String, Rect>{};
  final cutouts = <String>{};
  final texts = <_Text>[];
  final textRows = <_Text>[];
  final lines = <_Stroke>[];

  void check(String reason) {
    final keys = <String, String>{};
    for (final (i, t) in texts.indexed) {
      final ring = rings[(t.id, t.kind)];
      final ink = ring?.ink ?? t.bounds;
      _insideOwner(ink, paper, reason);
      if (t.kind == 'component-index' || t.kind == 'component-legend-index') {
        expect(ring, isNotNull);
        expect(keys.putIfAbsent(t.text, () => t.id), t.id);
        if (t.kind == 'component-legend-index') {
          final own = rings[(t.id, 'component-index')]!;
          expect(own.ink.width, closeTo(ink.width, .01));
          expect(
            texts
                .singleWhere((x) => x.id == t.id && x.kind == 'component-index')
                .text,
            t.text,
          );
        }
      }
      for (final other in texts.skip(i + 1)) {
        expect(
          ink.overlaps(rings[(other.id, other.kind)]?.ink ?? other.bounds),
          isFalse,
          reason: '$reason $t / $other',
        );
      }
      final inside =
          t.kind == 'component-index' ||
          t.kind == 'mounting-label' && bodies[t.id]!.overlaps(ink);
      final leader = switch (t.kind) {
        'mounting-label' when !inside => 'designation-leader',
        'component-dimensions' => 'component-leader',
        'entry-label' => 'entry-leader',
        _ => null,
      };
      if (leader != null) {
        final line = lines.singleWhere((l) => l.id == t.id && l.kind == leader);
        final body = bodies[t.id]!;
        _insideOwner(ink, clip, reason);
        expect(body.inflate(.01).contains(line.a), isTrue);
        expect(body.deflate(.01).contains(line.a), isFalse);
        expect(ink.inflate(4).contains(line.b), isTrue, reason: '$line / $ink');
        final corridor = Rect.fromPoints(
          line.a,
          line.b,
        ).inflate(line.width / 2);
        for (final other in lines) {
          if (other == line || !other.kind.endsWith('-leader')) continue;
          expect(
            corridor.overlaps(
              Rect.fromPoints(other.a, other.b).inflate(other.width / 2),
            ),
            isFalse,
            reason: '$reason $line / $other',
          );
        }
      }
      for (final hole in holes.entries) {
        expect(
          t.bounds.overlaps(hole.value.intersect(clip)),
          isFalse,
          reason: '$reason $t / $hole',
        );
      }
      for (final body in bodies.entries) {
        if (body.key == t.id && inside) {
          _insideOwner(ink, interiors[t.id]!, reason);
          continue;
        }
        expect(
          ink.overlaps(exclusions[body.key]!),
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
        final box = rings[(t.id, t.kind)]?.ink ?? t.bounds;
        expect(
          ink.overlaps(box) &&
              segmentIntersects(line.a, line.b, box.inflate(line.width / 2)),
          isFalse,
          reason: '$reason $line / $t',
        );
      }
      if (border ||
          line.kind == 'opening-center' ||
          line.kind == 'opening-cutout') {
        continue;
      }
      if (_isMark(line.kind)) {
        _insideOwner(
          Rect.fromPoints(line.a, line.b).inflate(line.width / 2),
          interiors[line.id]!,
          reason,
        );
      }
      expect(
        clip.inflate(.01).contains(line.a) &&
            clip.inflate(.01).contains(line.b),
        isTrue,
        reason: '$reason $line',
      );
      if (line.kind == 'opening-leader') {
        final box = holes[line.id]!;
        if (!cutouts.contains(line.id)) {
          expect((line.a - box.center).distance, closeTo(box.width / 2, .01));
        } else {
          expect(box.inflate(.01).contains(line.a), isTrue);
        }
        for (final h in holes.entries) {
          if (h.key != line.id) {
            expect(
              h.value.overlaps(ink),
              isFalse,
              reason: '$reason $line / $h',
            );
          }
        }
      } else if (line.kind.endsWith('-leader')) {
        expect(
          bodies[line.id]!.inflate(.01).contains(line.a),
          isTrue,
          reason: '$reason $line',
        );
      }
      for (final body in bodies.entries) {
        if (body.key == line.id) continue;
        expect(
          ink.overlaps(exclusions[body.key]!),
          isFalse,
          reason: '$reason $line / $body',
        );
      }
    }
  }
}

void _expectCross(_Drawing drawing, String id) {
  final box = drawing.holes[id]!;
  final arms = drawing.lines.where(
    (l) => l.id == id && l.kind == 'opening-center',
  );
  expect(arms, hasLength(2));
  expect(arms.where((l) => l.a.dx == l.b.dx), hasLength(1));
  for (final l in arms) {
    expect(((l.a + l.b) / 2 - box.center).distance, lessThan(.001));
    expect((l.a - l.b).distance, closeTo(box.shortestSide * .64, .001));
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
  final guides = CabinetGuides.forSheet(resolver, sheet);
  final drawing = _Drawing(svg ?? ProjectExportService().svg(project), sheet)
    ..check(reason);
  final layout = project.mountingLayouts.single;
  void expectDetails(String kind, String id) {
    final actual = drawing.texts.where((t) => t.id == id);
    final direct = actual.any((t) => t.kind == '$kind-label');
    final warnings = guides.warnings.where(
      (w) => w.mechanicalId == id && w.sheetId == sheet.id,
    );
    expect(
      warnings.any((w) => w.code == 'mounting_${kind}_label_omitted'),
      !direct,
      reason: '$reason $kind $id',
    );
    if (!direct && !actual.any((t) => t.kind == '$kind-index')) {
      expect(
        actual.where((t) => t.kind == '$kind-legend'),
        isEmpty,
        reason: '$reason $kind $id',
      );
      expect(
        warnings
            .singleWhere((w) => w.code == 'mounting_${kind}_label_omitted')
            .text
            .render(),
        contains(layout.name),
      );
    }
  }

  if (view.projection.holesOnly) {
    final title = drawing.texts.singleWhere((t) => t.kind == 'opening-side');
    expect(
      title.text,
      contains(translations(project.documentLanguage).drillDatum),
    );
    for (final id in drawing.holes.keys) {
      expectDetails('opening', id);
    }
  }
  for (final m in layout.measures) {
    if (drawing.lines.any((l) => l.id == m.id)) expectDetails('measure', m.id);
  }
  for (final b in layout.busbars) {
    if (drawing.lines.any((l) => l.id == b.id)) expectDetails('busbar', b.id);
  }
  if (view.projection.holesOnly) return drawing;
  for (final p in layout.placements) {
    if (!visibleInMountingView(resolver.mountingBounds(p)!, sheet)) continue;
    expect(drawing.bodies, contains(p.id), reason: reason);
    final labels = drawing.texts.where((t) => t.id == p.id);
    final legend =
        labels
            .where((t) => t.kind == 'component-legend')
            .map((t) => t.text)
            .join();
    final name = resolver.fullDesignation(resolver.components[p.componentId]!);
    final warnings = guides.warnings
        .where((w) => w.componentId == p.componentId && w.sheetId == sheet.id)
        .map((w) => w.code);
    void present(bool shown, String code) {
      expect(warnings.contains(code), !shown, reason: '$reason $name $code');
    }

    final designation =
        labels.any(
          (t) => t.kind == 'mounting-label' && printedText(t.text) == name,
        ) ||
        printedText(legend).contains(name);
    present(designation, 'mounting_designation_omitted');
    final dimensions =
        !view.showComponentDimensions ||
        labels.any((t) => t.kind == 'component-dimensions') ||
        legend.contains('×');
    present(dimensions, 'mounting_dimensions_omitted');
    final entry = resolver.mountingEntry(p);
    var marked = true;
    var described = true;
    if (entry != null) {
      final lines = drawing.lines.where(
        (l) => l.id == p.id && l.kind == 'entry-${entry.name}',
      );
      marked = lines.isNotEmpty;
      if (marked) {
        expect(
          lines,
          hasLength(entry == CableEntry.unknown ? 4 : 3),
          reason: reason,
        );
        if (entry != CableEntry.unknown) {
          final shaft = lines.first;
          expect(shaft.a.dy < shaft.b.dy, entry == CableEntry.top);
          final body = drawing.bodies[p.id]!;
          final edge = entry == CableEntry.top ? body.top : body.bottom;
          expect((shaft.a.dy - edge).abs(), lessThanOrEqualTo(3 + shaft.width));
        }
      }
      final lang = project.documentLanguage;
      final t = translations(lang);
      described = switch (entry) {
        CableEntry.top => marked || legend.contains(t.cabinetEntryTop),
        CableEntry.bottom => marked || legend.contains(t.cabinetEntryBottom),
        CableEntry.unknown =>
          labels.any((l) => l.kind == 'entry-label') ||
              legend.contains(Msg.mountEntryPending.render(lang)),
      };
      present(marked, 'mounting_entry_mark_omitted');
      present(described, 'mounting_entry_label_omitted');
    }
    if (!designation || !dimensions || !marked || !described) {
      final index =
          labels.where((t) => t.kind == 'component-index').firstOrNull;
      present(index != null, 'mounting_marker_omitted');
      if (!marked && described && index != null) {
        expect(
          labels.singleWhere((t) => t.kind == 'component-legend-index').text,
          index.text,
        );
      }
    }
  }
  return drawing;
}

Map<String, Object> _regions(Sheet sheet, _Drawing drawing) {
  final paper = SheetTransform(sheet);
  List<double> at(Offset p) {
    final r = paper.toPdfPoints(Vec2(p.dx, p.dy));
    return [r.x, r.y];
  }

  List<double> box(Rect r) => [...at(r.topLeft), ...at(r.bottomRight)];
  return {
    'window': box(drawing.clip),
    'rows': [
      for (final row in drawing.textRows) [row.text, box(row.bounds)],
    ],
    'strokes': [
      for (final l in drawing.lines)
        if (_isMark(l.kind) || l.kind.endsWith('-leader'))
          [
            '${l.kind} ${l.id}',
            [...at(l.a), ...at(l.b)],
          ],
    ],
    'interiors': {
      for (final e in drawing.interiors.entries)
        if (!e.value.isEmpty) e.key: box(e.value),
    },
    'exclusions': {
      for (final e in drawing.exclusions.entries) e.key: box(e.value),
    },
    'marks': [
      for (final r in drawing.markClips) box(r),
      for (final row in drawing.textRows)
        if (row.kind == 'mounting-label') box(row.bounds.inflate(1)),
    ],
  };
}

Future<void> _checkPdf(
  EcadProject project,
  _Drawing drawing, {
  ExportOptions options = const ExportOptions(),
}) => _checkPages(project, [drawing], options: options);

Future<void> _checkPages(
  EcadProject project,
  List<_Drawing> pages, {
  required ExportOptions options,
  bool blank = false,
  String? damagedSvg,
  String expectedDamage = 'incomplete text',
}) async {
  final pdf = await ProjectExportService().pdf(project, options: options);
  expect(pdf, isNotEmpty);
  if (Platform.environment['ECAD_PDF_PYTHON'] == null) return;
  expect(pages, hasLength(project.pages.length));
  final data = await checkPrintPixels(
    pdf: pdf,
    svg: damagedSvg ?? pages.first.svg,
    blank: blank,
    expectedFailure:
        damagedSvg == null ? null : "'SVG 2', '$expectedDamage', '-K0'",
    pages: [
      for (final (i, sheet) in project.pages.indexed) _regions(sheet, pages[i]),
    ],
  );
  if (damagedSvg != null) return;
  for (final (i, sheet) in project.pages.indexed) {
    _checkVectors(SheetTransform(sheet), pages[i], data[i]);
  }
}

void _checkVectors(
  SheetTransform paper,
  _Drawing drawing,
  Map<String, dynamic> data,
) {
  Offset point(Offset p) {
    final r = paper.toPdfPoints(Vec2(p.dx, p.dy));
    return Offset(r.x, r.y);
  }

  Rect box(Rect r) => Rect.fromPoints(point(r.topLeft), point(r.bottomRight));
  final paths = (data['lines'] as List).cast<List<dynamic>>();
  final spans = (data['texts'] as List).cast<List<dynamic>>();
  String flat(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');
  final inks = <(Offset, Offset, double)>[];
  final boxes =
      (data['rects'] as List)
          .cast<List<dynamic>>()
          .map(
            (r) => (
              rect: Rect.fromLTRB(
                r[0],
                r[1],
                r[2],
                r[3],
              ).intersect(box(drawing.clip)),
              width: r[4] as double,
            ),
          )
          .toList();
  final clips =
      (data['clips'] as List)
          .cast<List<dynamic>>()
          .map((r) => Rect.fromLTRB(r[0], r[1], r[2], r[3]))
          .toList();
  for (final crop in drawing.markClips.map(box)) {
    expect(
      clips.any(
        (r) =>
            (r.topLeft - crop.topLeft).distance < .04 &&
            (r.bottomRight - crop.bottomRight).distance < .04,
      ),
      isTrue,
      reason: 'Missing PDF clip $crop',
    );
  }
  final gap = paper.mmPerUnit * 72 / 25.4 * .52;
  void checkMark(String? id, Rect ink) {
    _insideOwner(ink, box(drawing.paper), 'PDF $id');
    for (final b in drawing.bodies.entries) {
      if (b.value.isEmpty) continue;
      final expected = box(b.value);
      final printed =
          boxes
              .where(
                (r) =>
                    (expected.topLeft - r.rect.topLeft).distance < .04 &&
                    (expected.bottomRight - r.rect.bottomRight).distance < .04,
              )
              .firstOrNull;
      expect(printed, isNotNull, reason: 'Missing PDF body $b');
      final margin = printed!.width / 2 + gap;
      if (b.key == id) {
        _insideOwner(ink, printed.rect.deflate(margin), 'PDF $id');
      } else {
        expect(
          printed.rect.inflate(margin).overlaps(ink),
          isFalse,
          reason: 'PDF $id $ink / $b $printed',
        );
      }
    }
  }

  for (final h in drawing.holes.entries) {
    if (drawing.cutouts.contains(h.key)) continue;
    final expected = box(h.value).intersect(box(drawing.clip));
    expect(
      boxes.any(
        (r) =>
            (expected.topLeft - r.rect.topLeft).distance < .04 &&
            (expected.bottomRight - r.rect.bottomRight).distance < .04,
      ),
      isTrue,
      reason: 'Missing hole $h in PDF',
    );
  }
  for (final l in drawing.lines) {
    final a = point(l.a), b = point(l.b);
    final path =
        paths
            .where(
              (s) =>
                  (Offset(s[0], s[1]) - a).distance < .04 &&
                  (Offset(s[2], s[3]) - b).distance < .04,
            )
            .firstOrNull;
    expect(path, isNotNull, reason: '$l $a $b');
    final ink = Rect.fromPoints(
      Offset(path![0], path[1]),
      Offset(path[2], path[3]),
    ).inflate(path[4] / 2);
    inks.add((Offset(path[0], path[1]), Offset(path[2], path[3]), path[4] / 2));
    if (_isMark(l.kind)) checkMark(l.id, ink);
  }
  final rings = (data['rings'] as List).cast<List<dynamic>>();
  final indexes = <String, String>{};
  for (final t in drawing.textRows) {
    final expected = box(t.bounds);
    final matches = spans
        .where((s) => flat(s[0]) == flat(t.text))
        .map((s) => Rect.fromLTRB(s[1], s[2], s[3], s[4]));
    expect(
      matches.any((b) => (b.center - expected.center).distance < 2),
      isTrue,
      reason: '$t $expected $matches',
    );
    final actual = matches.firstWhere(
      (b) => (b.center - expected.center).distance < 2,
    );
    var textInk = actual;
    if (drawing.rings[(t.id, t.kind)] case final ring?) {
      final target = box(ring.ink);
      final stroke =
          rings
              .map(
                (r) => (
                  box: Rect.fromLTRB(r[0], r[1], r[2], r[3]),
                  width: r[4] as double,
                ),
              )
              .where((r) => (r.box.center - target.center).distance < .05)
              .single;
      textInk = stroke.box.inflate(stroke.width / 2);
      expect((textInk.topLeft - target.topLeft).distance, lessThan(.05));
      expect(
        (textInk.bottomRight - target.bottomRight).distance,
        lessThan(.05),
      );
      _insideOwner(actual, stroke.box.deflate(stroke.width / 2), 'PDF ring $t');
      expect(indexes.putIfAbsent(t.text, () => t.id), t.id);
    }
    final inside =
        t.kind == 'component-index' ||
        t.kind == 'mounting-label' && drawing.bodies[t.id]!.overlaps(t.bounds);
    checkMark(inside ? t.id : null, textInk);
    for (final h in drawing.holes.entries) {
      if (drawing.cutouts.contains(h.key)) continue;
      final hole = box(h.value).intersect(box(drawing.clip));
      expect(hole.overlaps(actual), isFalse, reason: 'PDF $h / $t');
    }
    for (final (a, b, radius) in inks) {
      expect(
        segmentIntersects(a, b, textInk.inflate(radius)),
        isFalse,
        reason: '$a $b $t $textInk',
      );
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

EcadProject _printCase(
  List<_Item> items,
  Rect crop, {
  double scale = 2,
  Offset origin = const Offset(40, 40),
  List<double> angles = const [],
  bool numeric = false,
  bool structured = false,
  bool full = false,
  bool dimensions = false,
}) {
  final p = _scene(
    [
      for (final (i, v) in items.indexed)
        if (angles.isNotEmpty && angles[i] % 180 == 90)
          (v.$1, v.$2, v.$4, v.$3, v.$5)
        else
          v,
    ],
    crop,
    a4: true,
    scale: scale,
    dimensions: dimensions,
  );
  final sheet = p.pages.single;
  final view = sheet.mountingView!;
  final layout = p.mountingLayouts.single;
  return p.copyWith(
    components: [
      for (final c in p.components)
        if (numeric && c.id == 'one')
          c.copyWith(designation: '2')
        else if (structured && c.id == 'three')
          c.copyWith(
            designation: null,
            reference: ComponentReference(
              localDesignation: 'X7',
              context: StructureContext(
                functionPath: ['F2'],
                locationPath: ['A4'],
              ),
            ),
          )
        else
          c,
    ],
    pages: [
      sheet.copyWith(
        mountingView: view.copyWith(
          viewport:
              full
                  ? defaultMountingViewport(p, sheet)
                  : view.viewport.copyWith(x: origin.dx, y: origin.dy),
        ),
      ),
    ],
    mountingLayouts: [
      layout.copyWith(
        placements: [
          for (final (i, part) in layout.placements.indexed)
            part.copyWith(rotation: angles.isEmpty ? 0 : angles[i]),
        ],
      ),
    ],
  );
}

Future<_Drawing> _checkPrint(
  EcadProject project,
  String reason, {
  double width = .5,
}) async {
  final options = ExportOptions(
    minimumWidthMm: width,
    mode: PrintMode.monochrome,
  );
  final svg = ProjectExportService().svg(project, options: options);
  final drawing = _checkDrawing(project, reason, svg: svg);
  await _checkPdf(project, drawing, options: options);
  return drawing;
}

EcadProject _twoViews(CableEntry? entry) {
  final base = _printCase(
    [(60, 50, 24, 30, entry)],
    const Rect.fromLTWH(0, 0, 180, 120),
    full: true,
  );
  final first = base.pages.single.copyWith(id: 'cab', number: '61');
  final second = first.copyWith(
    id: 'cab_mark_0',
    number: '62',
    mountingView: first.mountingView!.copyWith(
      viewport: const RectUnits(x: 560, y: 350, width: 300, height: 220),
      originMm: const Vec2(20, 10),
    ),
  );
  final engine = ProjectEngine(base.copyWith(pages: [first]));
  engine.execute([AddSheet(second)]);
  return EcadProject.fromJson(jsonDecode(jsonEncode(engine.project.toJson())));
}

void _checkIds(EcadProject project, String svg) {
  final layout = layoutDocument(project);
  final resolver = ProjectResolver(project);
  final document = XmlDocument.parse(svg);
  final ids = <String, XmlElement>{};
  for (final e in document.descendants.whereType<XmlElement>()) {
    if (e.getAttribute('id') case final id?) {
      expect(ids.containsKey(id), isFalse, reason: 'duplicate $id');
      ids[id] = e;
    }
  }
  final used = <String>{};
  final pages = document.findAllElements('svg').skip(1);
  expect(pages, hasLength(2));
  for (final (i, page) in pages.indexed) {
    final source = layout.pages[i];
    final guides = CabinetGuides.forSheet(resolver, source.sheet);
    var frameIndex = 0;
    for (final node in page.descendants.whereType<XmlElement>()) {
      if (node.name.local == 'use') {
        final id = node.getAttribute('href')!.substring(1);
        final target = ids[id]!;
        expect(target.name.local, 'path');
        expect(target.ancestors, contains(page));
        used.add(id);
      }
      for (final attr in node.attributes) {
        for (final ref in RegExp(r'url\(#([^)]+)\)').allMatches(attr.value)) {
          final id = ref[1]!;
          final target = ids[id]!;
          expect(target.name.local, 'clipPath');
          expect(target.ancestors, contains(page));
          final frame = node.ancestors.whereType<XmlElement>().any(
            (g) => g.getAttribute('data-frame') == 'true',
          );
          final role =
              frame
                  ? 'frame'
                  : node.name.local == 'g'
                  ? 'viewport'
                  : 'mark';
          expect(id, startsWith('p${i}_${role}_'));
          final Rect expected;
          if (frame) {
            expected = source.frame.lines[frameIndex++].clip;
          } else if (role == 'viewport') {
            expected = guides.printWindow;
          } else {
            final key = node.attributes.singleWhere(
              (a) => a.name.local.startsWith('data-'),
            );
            final kind = key.name.local.substring(5).replaceFirst('-ring', '');
            expected = guides.markClip(kind, key.value)!;
          }
          final rect = target.getElement('rect')!;
          expect(_number(rect, 'x'), closeTo(expected.left, .001));
          expect(_number(rect, 'y'), closeTo(expected.top, .001));
          expect(_number(rect, 'width'), closeTo(expected.width, .001));
          expect(_number(rect, 'height'), closeTo(expected.height, .001));
          used.add(id);
        }
      }
    }
    expect(frameIndex, source.frame.lines.length);
  }
  expect(used, unorderedEquals(ids.keys));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  EcadProject drill(
    MountingProjection projection,
    List<MountingOpening> holes, {
    List<MountingMeasure> measures = const [],
    Vec2 origin = const Vec2(0, 60),
    double scale = 1,
    double width = 840,
    double height = 400,
    bool dimensions = false,
    bool full = false,
  }) {
    final p = cabinetProject(rails: [], placements: []);
    final sheet = p.pages.first;
    return p.copyWith(
      documentLanguage: 'cs',
      pages: [
        sheet.copyWith(
          drawingLayers: const [DrawingLayer(id: 'backdrop', name: 'Guides')],
          graphics: [if (full) _block('back', 0, 1000)],
          mountingView: sheet.mountingView!.copyWith(
            projection: projection,
            scaleDenominator: scale,
            originMm: origin,
            showSurfaceDimensions: dimensions,
            viewport: RectUnits(x: 40, y: 40, width: width, height: height),
          ),
        ),
      ],
      mountingLayouts: [
        p.mountingLayouts.single.copyWith(openings: holes, measures: measures),
      ],
    );
  }

  Future<void> checkOpenings(
    List<MountingOpening> holes, {
    List<Busbar> bars = const [],
    bool overlap = false,
  }) async {
    final base = drill(
      MountingProjection.front,
      holes,
      origin: Vec2.zero,
      width: 700,
      height: 600,
    );
    final sheet = base.pages.single;
    final layout = base.mountingLayouts.single.copyWith(busbars: bars);
    final project = base.copyWith(
      mountingLayouts: [layout],
      pages: [
        for (final (i, projection) in MountingProjection.values.indexed)
          sheet.copyWith(
            id: 'view-$i',
            number: '${i + 1}',
            mountingView: sheet.mountingView!.copyWith(projection: projection),
          ),
      ],
    );
    final errors = validateProject(
      project,
    ).where((d) => d.severity == DiagnosticSeverity.error);
    if (overlap) {
      expect(errors.single.code, 'mounting_opening_overlap');
      expect(errors.single.layoutId, layout.id);
      expect(holes.map((h) => h.id), contains(errors.single.mechanicalId));
    } else {
      expect(errors, isEmpty);
    }
    for (final width in [.36, .70]) {
      final options = ExportOptions(minimumWidthMm: width);
      final svg = ProjectExportService().svg(project, options: options);
      final pages = layoutDocument(project, options: options).pages;
      final drawings = <_Drawing>[];
      for (final page in pages) {
        final drawing = _Drawing(svg, page.sheet);
        drawings.add(drawing);
        expect(drawing.holes.keys, unorderedEquals(holes.map((h) => h.id)));
        for (final h in holes) {
          _expectCross(drawing, h.id);
          expect(
            page.readability.where((r) => r.removed && r.item == h.id),
            isEmpty,
          );
        }
      }
      await _checkPages(project, drawings, options: options);
    }
    if (overlap) {
      expect(() => requireValidProject(project), throwsA(isA<EcadException>()));
    }
  }

  const a = MountingOpening(
    id: 'circle-A',
    centerMm: Vec2(100, 100),
    widthMm: 20,
  );
  const b = MountingOpening(
    id: 'circle-B',
    centerMm: Vec2(115, 115),
    widthMm: 20,
  );
  for (final reverse in [false, true]) {
    test(
      'diagonal holes keep both outlines and crosses, reversed $reverse',
      () async {
        await checkOpenings(reverse ? [b, a] : [a, b]);
      },
    );
  }

  test('an opening beside a busbar keeps its rim and cross', () async {
    await checkOpenings(
      const [
        MountingOpening(id: 'ink-hole', centerMm: Vec2(95, 105), widthMm: 9.8),
      ],
      bars: const [
        Busbar(
          id: 'bar',
          conductor: 'A',
          startMm: Vec2(55, 115),
          lengthMm: 90,
          widthMm: 10,
        ),
      ],
    );
  });

  test('a construction error still prints both overlapping openings', () async {
    await checkOpenings(const [
      a,
      MountingOpening(
        id: 'cut',
        centerMm: Vec2(115, 100),
        widthMm: 18,
        heightMm: 12,
      ),
    ], overlap: true);
  });

  for (final side in [
    MountingProjection.drilling,
    MountingProjection.rearDrilling,
  ]) {
    test(
      'the drilling datum survives an occupied caption position in $side',
      () async {
        for (final dimensions in [false, true]) {
          final sample = drill(side, const [
            MountingOpening(
              id: 'firstHole',
              centerMm: Vec2(168, 63.6),
              widthMm: 4,
            ),
            MountingOpening(
              id: 'secondHole',
              centerMm: Vec2(90, 101),
              widthMm: 4,
            ),
          ], dimensions: dimensions);
          final drawing = _checkDrawing(sample, 'datum $side');
          final values = drawing.texts.map((t) => t.text).join();
          expect(values, contains('X 90  Y 139'));
          expect(values, contains(translations('cs').drillDatum));
          await _checkPdf(sample, drawing);
        }
      },
    );

    test('dimension strokes are clear of the hole callout in $side', () async {
      final sample = drill(
        side,
        const [MountingOpening(id: 'hole', centerMm: Vec2(70, 90), widthMm: 4)],
        measures: const [
          MountingMeasure(
            id: 'height',
            fromMm: Vec2(85, 50),
            toMm: Vec2(85, 110),
            offsetMm: 0,
          ),
        ],
        origin: Vec2.zero,
      );
      final drawing = _checkDrawing(sample, 'dimension $side');
      expect(
        drawing.texts.map((t) => t.kind),
        containsAll(['measure-label', 'opening-label']),
      );
      expect(
        drawing.lines.where((l) => l.kind == 'measure-line'),
        hasLength(1),
      );
      await _checkPdf(sample, drawing);
    });

    test(
      'nested dimensions have separate lines and an unambiguous value in $side',
      () async {
        final sample = drill(
          side,
          const [],
          origin: Vec2.zero,
          measures: const [
            MountingMeasure(
              id: 'outer',
              fromMm: Vec2(40, 80),
              toMm: Vec2(120, 80),
              offsetMm: 20,
            ),
            MountingMeasure(
              id: 'inner',
              fromMm: Vec2(60, 80),
              toMm: Vec2(100, 80),
              offsetMm: 20,
            ),
          ],
        );
        final drawing = _checkDrawing(sample, 'nested $side');
        final spans =
            drawing.lines.where((l) => l.kind == 'measure-line').toList();
        expect(spans, hasLength(2));
        for (final span in spans) {
          final label = drawing.texts.singleWhere(
            (t) => t.kind == 'measure-label' && t.id == span.id,
          );
          expect(label.text, span.id == 'inner' ? '40 mm' : '80 mm');
          expect(
            label.bounds.center.dx,
            closeTo((span.a.dx + span.b.dx) / 2, .01),
          );
          final other = spans.singleWhere((l) => l.id != span.id);
          expect(
            (label.bounds.center.dy - span.a.dy).abs(),
            lessThan((label.bounds.center.dy - other.a.dy).abs()),
          );
        }
        await _checkPdf(sample, drawing);
      },
    );

    test(
      'the viewport clips the cross at its true centre and omits the partial span in $side',
      () async {
        final p = drill(
          side,
          const [
            MountingOpening(
              id: 'edge-cross',
              centerMm: Vec2(81, 88),
              widthMm: 10,
            ),
          ],
          origin: const Vec2(80, 84),
          width: 262.5,
          height: 187.5,
          measures: const [
            MountingMeasure(
              id: 'short-span',
              fromMm: Vec2(70, 115),
              toMm: Vec2(140, 115),
              offsetMm: 15,
            ),
          ],
        );
        final drawing = _checkDrawing(p, 'cut $side');
        expect(drawing.lines.where((l) => l.id == 'short-span'), isEmpty);
        expect(drawing.texts.where((t) => t.id == 'short-span'), isEmpty);
        _expectCross(drawing, 'edge-cross');
        final warnings =
            CabinetGuides.forSheet(ProjectResolver(p), p.pages.single).warnings;
        final w = warnings.singleWhere(
          (w) =>
              w.mechanicalId == 'short-span' &&
              w.code == 'mounting_measure_view_clipped',
        );
        expect(w.sheetId, p.pages.single.id);
        expect(w.text.render(), contains('M1'));
        expect(diagnosticText(p, w), contains('short-span'));
        await _checkPdf(p, drawing);
      },
    );
    test('a tiny opening keeps its centre mark in $side', () async {
      final p = drill(
        side,
        const [
          MountingOpening(id: 'fine', centerMm: Vec2(108, 104), widthMm: 2),
        ],
        origin: Vec2.zero,
        scale: 4,
      );
      final drawing = _checkDrawing(p, 'tiny cross $side');
      _expectCross(drawing, 'fine');
      expect(drawing.texts.any((t) => t.id == 'fine'), isTrue);
      await _checkPdf(p, drawing);
    });
    for (final tick in [true, false]) {
      test(
        'a replacement lane respects ${tick ? "end ticks" : "hole centres"} in $side',
        () async {
          final p = drill(
            side,
            [
              if (!tick)
                const MountingOpening(
                  id: 'bore',
                  centerMm: Vec2(80, 109.6),
                  widthMm: 6,
                ),
            ],
            origin: Vec2.zero,
            measures: [
              MountingMeasure(
                id: 'first',
                fromMm: const Vec2(40, 80),
                toMm: Vec2(tick ? 100 : 120, 80),
                offsetMm: 20,
              ),
              if (tick)
                const MountingMeasure(
                  id: 'next',
                  fromMm: Vec2(80, 120),
                  toMm: Vec2(120, 80),
                  offsetMm: 0,
                )
              else
                const MountingMeasure(
                  id: 'next',
                  fromMm: Vec2(60, 80),
                  toMm: Vec2(100, 80),
                  offsetMm: 20,
                ),
            ],
          );
          final drawing = _checkDrawing(p, 'lane $tick $side');
          final guides = CabinetGuides.forSheet(
            ProjectResolver(p),
            p.pages.single,
          );
          expect(
            drawing.lines.where(
              (l) => l.kind == 'measure-tick' && l.id == 'first',
            ),
            hasLength(2),
          );
          if (!tick) {
            expect(
              drawing.lines.where(
                (l) => l.kind == 'opening-center' && l.id == 'bore',
              ),
              hasLength(2),
            );
          }
          final spans = drawing.lines.where(
            (l) => l.id == 'next' && l.kind == 'measure-line',
          );
          if (spans.isEmpty) {
            final w = guides.warnings.singleWhere(
              (w) =>
                  w.mechanicalId == 'next' &&
                  w.code == 'mounting_measure_overlap',
            );
            expect(w.text.render(), contains('M2'));
            expect(
              drawing.texts.any(
                (t) =>
                    t.id == 'next' &&
                    t.kind == 'measure-legend' &&
                    t.text.contains('M2'),
              ),
              isTrue,
            );
          } else {
            final l = spans.single;
            for (final m in drawing.lines.where(
              (l) =>
                  l.id != 'next' &&
                  (l.kind == 'measure-tick' || l.kind == 'opening-center'),
            )) {
              expect(
                distanceToSegment((m.a + m.b) / 2, l.a, l.b),
                greaterThan(.9),
              );
            }
          }
          await _checkPdf(p, drawing);
        },
      );
    }
    test('a cropped opening never gets a shifted centre in $side', () async {
      final sample = drill(
        side,
        const [
          MountingOpening(id: 'edge', centerMm: Vec2(79, 88), widthMm: 10),
        ],
        origin: const Vec2(80, 84),
        width: 7.5,
        height: 20,
      );
      final drawing = _checkDrawing(sample, 'edge $side');
      _expectCross(drawing, 'edge');
      expect(drawing.clip.contains(drawing.holes['edge']!.center), isFalse);
      await _checkPdf(sample, drawing);
    });

    test(
      'quarter-scale drill keys keep the order and handedness of every circle in $side',
      () async {
        final sample = drill(
          side,
          [
            for (var i = 0; i < 25; i++)
              MountingOpening(
                id: 'hole$i',
                centerMm: Vec2(70 + (i % 5) * 4.0, 64 + (i ~/ 5) * 4.0),
                widthMm: 2,
              ),
          ],
          origin: const Vec2(60, 58),
          width: 25,
          height: 18.75,
          scale: 4,
        );
        final drawing = _checkDrawing(sample, 'quarter $side');
        expect(drawing.holes, hasLength(25));
        for (final id in drawing.holes.keys) {
          _expectCross(drawing, id);
        }
        expect(
          drawing.texts.singleWhere((t) => t.kind == 'opening-map').text,
          contains('H'),
        );
        final centers = <Offset>[];
        for (var i = 0; i < 25; i++) {
          final rows = drawing.texts.where((t) => t.id == 'hole$i');
          for (final kind in ['opening-index', 'opening-legend-index']) {
            final key = rows.singleWhere((t) => t.kind == kind);
            expect(key.text, '${i + 1}');
            expect(drawing.rings, contains((key.id, kind)));
            if (kind == 'opening-index') centers.add(key.bounds.center);
          }
          expect(
            rows.singleWhere((t) => t.kind == 'opening-legend').text,
            startsWith(
              'H${i + 1} · Ø2 · X ${70 + i % 5 * 4}  Y ${176 - i ~/ 5 * 4}',
            ),
          );
        }
        final pitch = centers[5].dy - centers[0].dy;
        expect(pitch, greaterThan(10));
        for (var i = 0; i < 25; i++) {
          final expected =
              centers.first +
              Offset(
                (side.mirrored ? -1 : 1) * pitch * (i % 5),
                pitch * (i ~/ 5),
              );
          expect((centers[i] - expected).distance, lessThan(.02));
        }
        await _checkPdf(sample, drawing);
      },
    );

    test(
      'a dense drilling detail gives every hole a visible reference and a value in $side',
      () async {
        final sample = drill(
          side,
          [
            for (var i = 0; i < 25; i++)
              MountingOpening(
                id: 'hole$i',
                centerMm: Vec2(70 + (i % 5) * 4.0, 64 + (i ~/ 5) * 4.0),
                widthMm: 2,
              ),
          ],
          origin: const Vec2(60, 58),
          width: 100,
          height: 75,
        );
        final drawing = _checkDrawing(sample, 'dense $side');
        expect(drawing.holes, hasLength(25));
        final missing = <String>{};
        for (final (i, h) in sample.mountingLayouts.single.openings.indexed) {
          final labels = drawing.texts.where((t) => t.id == h.id);
          final value = labels.singleWhere(
            (t) => t.kind == 'opening-legend' || t.kind == 'opening-label',
          );
          expect(
            value.text,
            contains(
              'Ø2 · X ${h.centerMm.x.toInt()}  Y ${240 - h.centerMm.y.toInt()}',
            ),
          );
          if (value.kind == 'opening-legend') {
            missing.add(h.id);
            expect(value.text, startsWith('H${i + 1} · '));
            final number = labels.singleWhere((t) => t.kind == 'opening-index');
            expect(number.text, anyOf('${i + 1}', 'H${i + 1}'));
          }
        }
        expect(missing, isNotEmpty);
        final live = LiveFindings(sample);
        addTearDown(live.dispose);
        await live.refresh();
        expect(
          live.current!.items
              .where((f) => f.key.code == 'mounting_opening_label_omitted')
              .map((f) => f.key.relatedId),
          unorderedEquals(missing),
        );
        await _checkPdf(sample, drawing);
      },
    );
  }

  for (final language in ['cs', 'en']) {
    test(
      'paper clipping has a per-item warning only inside the requested view ($language)',
      () async {
        final base = drill(
          MountingProjection.front,
          const [
            MountingOpening(id: 'cut', centerMm: Vec2(22, 75), widthMm: 6),
            MountingOpening(id: 'beyond', centerMm: Vec2(121, 76), widthMm: 6),
          ],
          origin: Vec2.zero,
          measures: const [
            MountingMeasure(
              id: 'missing-span',
              fromMm: Vec2(35, 40),
              toMm: Vec2(64, 40),
              offsetMm: 15,
            ),
            MountingMeasure(
              id: 'beyond-span',
              fromMm: Vec2(110, 40),
              toMm: Vec2(139, 40),
              offsetMm: 15,
            ),
          ],
        );
        final sheet = base.pages.single;
        final sample = base.copyWith(
          documentLanguage: language,
          pages: [
            sheet.copyWith(
              frame: const FrameChoice.none(),
              mountingView: sheet.mountingView!.copyWith(
                viewport: const RectUnits(
                  x: 970,
                  y: 40,
                  width: 187.5,
                  height: 250,
                ),
              ),
            ),
          ],
          mountingLayouts: [
            base.mountingLayouts.single.copyWith(
              busbars: const [
                Busbar(
                  id: 'bar',
                  conductor: 'A',
                  startMm: Vec2(22, 25),
                  lengthMm: 30,
                  widthMm: 6,
                ),
                Busbar(
                  id: 'beyond-bar',
                  conductor: 'B',
                  startMm: Vec2(128, 25),
                  lengthMm: 30,
                  widthMm: 6,
                ),
              ],
            ),
          ],
        );
        final drawing = _checkDrawing(sample, 'paper $language');
        final page = layoutDocument(sample).firstPageFor(sheet.id);
        final warnings = page.warnings;
        expect(
          {
            for (final d in warnings)
              if (d.mechanicalId != null) d.mechanicalId: d.code,
          },
          {
            'missing-span': 'mounting_measure_clipped',
            'bar': 'mounting_busbar_clipped',
          },
        );
        for (final d in warnings.where((d) => d.mechanicalId != null)) {
          expect(
            d.text.render(language),
            contains(language == 'en' ? 'paper' : 'Papír'),
          );
          expect(d.sheetId, sheet.id);
          expect(
            page.readability
                .singleWhere((i) => identical(i.omission, d.text))
                .item,
            d.mechanicalId,
          );
        }
        _expectCross(drawing, 'cut');
        expect(drawing.holes, isNot(contains('beyond')));
        await _checkPdf(sample, drawing);
      },
    );
  }

  test('a filled sheet still exports the datum, marks and warnings', () async {
    final p = drill(
      MountingProjection.drilling,
      const [MountingOpening(id: 'hole', centerMm: Vec2(70, 90), widthMm: 4)],
      origin: Vec2.zero,
      measures: const [
        MountingMeasure(
          id: 'length',
          fromMm: Vec2(90, 90),
          toMm: Vec2(120, 90),
          offsetMm: 10,
        ),
      ],
      full: true,
    );
    final drawing = _checkDrawing(p, 'full');
    expect(drawing.texts.where((t) => t.kind.endsWith('-legend')), isEmpty);
    expect(
      CabinetGuides.forSheet(
        ProjectResolver(p),
        p.pages.single,
      ).warnings.map((d) => d.code),
      containsAll(['mounting_datum_overlay', 'mounting_measure_overlap']),
    );
    _expectCross(drawing, 'hole');
    await _checkPdf(p, drawing);
  });

  test('all SVG clips belong to their own page and drawing layer', () async {
    const options = ExportOptions(
      minimumWidthMm: .5,
      mode: PrintMode.monochrome,
    );
    for (final entry in [null, CableEntry.top]) {
      final project = _twoViews(entry);
      final svg = ProjectExportService().svg(project, options: options);
      _checkIds(project, svg);
      final drawings = <_Drawing>[];
      for (final sheet in project.pages) {
        final drawing = _checkDrawing(
          project,
          sheet.number,
          page: sheet,
          svg: svg,
        );
        expect(drawing.texts.single.text, '-K0');
        if (entry != null) expect(drawing.markClips, isNotEmpty);
        drawings.add(drawing);
      }
      await _checkPages(project, drawings, options: options);
    }
  });

  test(
    'the pixel check rejects a concealed final digit on the second SVG page',
    () async {
      const options = ExportOptions(
        minimumWidthMm: .5,
        mode: PrintMode.monochrome,
      );
      final project = _twoViews(null);
      final svg = ProjectExportService().svg(project, options: options);
      final pages = [for (final sheet in project.pages) _Drawing(svg, sheet)];
      for (final (colour, y, height, damage) in [
        ('white', -2.0, 18.0, 'incomplete text'),
        ('black', 1.51094, 8.5, 'stroke over text'),
      ]) {
        final doc = XmlDocument.parse(svg);
        final label = doc
            .findAllElements('text')
            .lastWhere((e) => e.innerText == '-K0');
        final width = _number(label, 'textLength');
        label.parentElement!.children.add(
          XmlDocument.parse(
            '<rect x="${width * .7}" y="$y" width="${width * .3}" height="$height" fill="$colour"/>',
          ).rootElement.copy(),
        );
        await _checkPages(
          project,
          pages,
          options: options,
          damagedSvg: doc.toXmlString(),
          expectedDamage: damage,
        );
      }
    },
    skip:
        Platform.environment['ECAD_PDF_PYTHON'] == null
            ? 'Set ECAD_PDF_PYTHON and install rsvg-convert for SVG and PDF pixel tests.'
            : false,
  );

  test('multiline designations keep the distinguishing second line', () async {
    final base = _printCase(
      [(41, 58, 34, 30, null), (79, 58, 34, 30, null)],
      const Rect.fromLTWH(0, 0, 180, 120),
      full: true,
      angles: [90, 180],
    );
    final engine = ProjectEngine(base);
    engine.execute([
      UpdateComponent(base.components[3].copyWith(designation: '-K\nI')),
      UpdateComponent(base.components[4].copyWith(designation: '-K')),
    ]);
    final project = EcadProject.fromJson(
      jsonDecode(jsonEncode(engine.project.toJson())),
    );
    final drawing = await _checkPrint(project, 'two lines');
    expect(drawing.textRows.map((r) => r.text), ['-K', 'I', '-K']);
    final left = drawing.textRows.where((r) => r.id == 'part0');
    expect(
      left.last.bounds.top,
      greaterThanOrEqualTo(left.first.bounds.bottom - .01),
    );
    final guides = CabinetGuides.forSheet(
      ProjectResolver(project),
      project.pages.single,
    );
    expect(
      guides.warnings.where((w) => w.code == 'mounting_designation_omitted'),
      isEmpty,
    );
    for (final a in guides.annotations) {
      expect(a.leaderStart, isNull);
      final rows =
          drawing.textRows.where((r) => r.id == a.placementId).toList();
      for (final (i, row) in a.layout.at(a.textOrigin).indexed) {
        expect(
          (row.bounds.center - rows[i].bounds.center).distance,
          lessThan(.01),
        );
      }
    }
  });

  for (final language in ['cs', 'en']) {
    test(
      'omitted ink has a localized reason in each view ($language)',
      () async {
        final original = Languages.current;
        addTearDown(() => Languages.current = original);
        Languages.current = language;
        final base = _scene(
          [(80, 50, 20, 36, CableEntry.unknown)],
          const Rect.fromLTWH(78.25, 48.5, 2, 2),
          a4: true,
          rail: true,
          dimensions: true,
          language: language,
        );
        final sheet = base.pages.single;
        final project = base.copyWith(
          pages: [
            for (var i = 0; i < 2; i++)
              sheet.copyWith(
                id: 'crop$i',
                number: '${61 + i}',
                showFrame: false,
                drawingLayers: const [
                  DrawingLayer(id: 'backdrop', name: 'Guides'),
                ],
                graphics: [
                  _block('block$i', 0, 1100).copyWith(fill: '#ffffff'),
                ],
                mountingView: sheet.mountingView!.copyWith(
                  showSurfaceDimensions: false,
                  originMm: Vec2(78.25 + i, 48.5 + i),
                ),
              ),
          ],
        );
        const options = ExportOptions(
          minimumWidthMm: .5,
          mode: PrintMode.monochrome,
        );
        final svg = ProjectExportService().svg(project, options: options);
        final resolver = ProjectResolver(project);
        final live = LiveFindings(project);
        addTearDown(live.dispose);
        await live.refresh();
        final pages = <_Drawing>[];
        for (final page in project.pages) {
          final drawing = _checkDrawing(
            project,
            page.number,
            svg: svg,
            page: page,
          );
          pages.add(drawing);
          expect(drawing.texts, isEmpty);
          expect(drawing.markClips, isEmpty);
          final view = page.mountingView!;
          for (final (code, message) in [
            ('mounting_designation_omitted', Msg.mountMissingLabel),
            ('mounting_marker_omitted', Msg.mountMissingIndex),
            ('mounting_entry_mark_omitted', Msg.mountMissingEntryMark),
            ('mounting_entry_label_omitted', Msg.mountMissingEntry),
            ('mounting_dimensions_omitted', Msg.mountMissingDimensions),
            (
              'mounting_rail_label_omitted',
              Msg.mountMissingRailLabel('Profile upper'),
            ),
          ]) {
            final finding = live.current!.items.singleWhere(
              (w) => w.key.code == code && w.sheetId == page.id,
            );
            final label = findingLabel(resolver, finding)();
            expect(label, contains(l10n.sheetAddress(page.number)));
            if (code != 'mounting_rail_label_omitted') {
              expect(label, contains('-K0'));
            }
            expect(
              label,
              contains(
                Msg.mountViewOmission(
                  message,
                  'Test plate',
                  view.originMm.x,
                  view.originMm.y,
                  2.0,
                ).render(language),
              ),
            );
          }
        }
        await _checkPages(project, pages, options: options, blank: true);
      },
    );
  }

  test('a tip cannot touch the ink of an overlapping neighbour', () async {
    final p = _printCase(
      [(50, 37.2, 20, 4.4, CableEntry.top), (50, 53.74, 20, 30, null)],
      const Rect.fromLTWH(0, 0, 180, 120),
      scale: 1,
      full: true,
    );
    final drawing = await _checkPrint(p, 'overlapping outlines');
    final arrow = drawing.lines.where((l) => l.kind == 'entry-top');
    expect(arrow, hasLength(3));
    final shaft = arrow.first;
    expect((shaft.b - shaft.a).distance, closeTo(7, .01));
    expect(
      shaft.b.dy + shaft.width / 2,
      lessThan(drawing.exclusions['part1']!.top),
    );
  });

  test(
    'the paper edge clips the part and reports it on the affected sheet',
    () async {
      for (final x in [930.0, 1050.0, 1140.0]) {
        final p = _printCase(
          [(94, 50, 24, 30, CableEntry.top)],
          Rect.fromLTWH(60.25, 28.5, 100 * 210 / 780 * 2, 85 * 210 / 780 * 2),
          origin: Offset(x, 120),
          angles: [90],
        );
        final drawing = await _checkPrint(p, 'right edge $x');
        final live = LiveFindings(p);
        addTearDown(live.dispose);
        await live.refresh();
        final codes = live.current!.items
            .where(
              (w) => w.componentId == 'one' && w.sheetId == p.pages.single.id,
            )
            .map((w) => w.key.code);
        expect(codes.contains('mounting_body_clipped'), x > 930);
        if (x <= 1050) {
          expect(
            drawing.lines.where((l) => l.kind == 'entry-top'),
            hasLength(3),
          );
          expect(drawing.texts.any((t) => t.kind == 'mounting-label'), isTrue);
        } else {
          expect(codes, contains('mounting_entry_mark_omitted'));
          expect(codes, contains('mounting_marker_omitted'));
        }
      }
    },
  );

  test('a numeric designation cannot be mistaken for a legend key', () async {
    for (final width in [4.5, 14.0]) {
      final p = _printCase(
        [
          (60, 50, 20, 24, null),
          (70 + width / 2, 50, width, 24, CableEntry.top),
        ],
        Rect.fromLTWH(
          50,
          width == 4.5 ? 38 : 40,
          20 + width,
          width == 4.5 ? 24 : 20,
        ),
        angles: [0, 90],
        numeric: true,
        origin: const Offset(470, 335),
      );
      final drawing = await _checkPrint(p, 'number $width');
      expect(
        drawing.texts.any(
          (t) => t.id == 'part0' && t.kind == 'mounting-label' && t.text == '2',
        ),
        isTrue,
      );
      final keys = drawing.texts.where((t) => t.text == '2' && t.id == 'part1');
      if (width == 4.5) {
        expect(keys, isEmpty);
        final warnings =
            CabinetGuides.forSheet(ProjectResolver(p), p.pages.single).warnings;
        expect(
          warnings.any(
            (w) =>
                w.componentId == 'two' && w.code == 'mounting_marker_omitted',
          ),
          isTrue,
        );
      } else {
        expect(
          keys.map((t) => t.kind),
          unorderedEquals(['component-index', 'component-legend-index']),
        );
      }
    }
  });

  for (final scale in [1.0, 2.0, 5.0]) {
    test(
      'random rotated and overlapping parts stay printable at 1:$scale',
      () async {
        final random = math.Random(910 + scale.toInt());
        for (final (i, width)
            in [0.0, ...ExportOptions.minimumWidthsMm].indexed) {
          final items = <_Item>[];
          var x = 26.0;
          for (var k = 0; k < 4; k++) {
            final w = 9 + random.nextDouble() * 25;
            final h = 14 + random.nextDouble() * 28;
            items.add((
              x + w / 2,
              40 + random.nextDouble() * 4,
              w,
              h,
              [CableEntry.top, CableEntry.bottom, CableEntry.unknown, null][k],
            ));
            x += w - (k.isOdd ? random.nextDouble() * 8 : 0);
          }
          final p = _printCase(
            items,
            const Rect.fromLTWH(20, 20, 145, 48),
            scale: scale,
            origin:
                [
                  Offset(1100 - 165 / scale, 135),
                  Offset(-60 / scale, 135),
                  Offset(90, -30 / scale),
                  Offset(90, 780 - 58 / scale),
                  const Offset(90, 85),
                ][i],
            angles: [for (var k = 0; k < 4; k++) ((i + k) % 4) * 90.0],
            numeric: true,
            structured: true,
            dimensions: true,
          );
          await _checkPrint(p, 'generated $scale $width', width: width);
        }
      },
    );
  }

  test('leaders fit between adjoining terminals at 0.70 mm', () async {
    for (final rotation in [0.0, 90.0]) {
      final drawing = await _checkPrint(
        denseTerminals(2, rotation: rotation),
        'terminals at $rotation',
        width: .70,
      );
      expect(
        drawing.texts.where((t) => t.kind == 'mounting-label'),
        hasLength(24),
      );
    }
  });

  test(
    'each adjoining component clips its own mark at every print preset',
    () async {
      final p = _scene(
        [
          (60, 50, 20, 36, CableEntry.top),
          (80, 50, 20, 36, CableEntry.bottom),
          (100, 50, 20, 36, CableEntry.unknown),
        ],
        const Rect.fromLTWH(50, 32, 60, 36),
        dimensions: true,
      );
      for (final width in [0.0, ...ExportOptions.minimumWidthsMm]) {
        final options = ExportOptions(minimumWidthMm: width);
        final drawing = _checkDrawing(
          p,
          'adjacent $width',
          svg: ProjectExportService().svg(p, options: options),
        );
        expect(drawing.lines.where((l) => _isMark(l.kind)), hasLength(10));
        await _checkPdf(p, drawing, options: options);
      }
    },
  );

  test('an entry stays at its own edge when a neighbour is below it', () async {
    final p = _scene(
      [(75, 24, 30, 36, CableEntry.top), (104, 40.5, 24, 36, null)],
      const Rect.fromLTWH(50, 6, 90, 80),
      scale: 3,
      a4: true,
    );
    for (final width in [0.0, .50]) {
      final options = ExportOptions(
        minimumWidthMm: width,
        mode: PrintMode.monochrome,
      );
      final drawing = _checkDrawing(
        p,
        'edge $width',
        svg: ProjectExportService().svg(p, options: options),
      );
      expect(drawing.lines.where((l) => l.kind == 'entry-top'), hasLength(3));
      expect(drawing.lines.any((l) => l.kind == 'entry-leader'), isFalse);
      await _checkPdf(p, drawing, options: options);
    }
  });

  test(
    'numbers link three narrow adjacent bodies to the legend or project checks',
    () async {
      for (final background in [false, true]) {
        for (final direction in <CableEntry?>[
          null,
          CableEntry.top,
          CableEntry.unknown,
          CableEntry.bottom,
        ]) {
          final base = _scene(
            [
              for (final x in [68.0, 80.0, 92.0]) (x, 50, 12, 40, direction),
            ],
            const Rect.fromLTWH(60, 28, 40, 44),
            dimensions: true,
            scale: 5,
          );
          final sheet = base.pages.single.copyWith(
            drawingLayers: const [DrawingLayer(id: 'backdrop', name: 'Guides')],
            graphics: [if (background) _block('back', 0, 1000)],
          );
          final p = base.copyWith(pages: [sheet]);
          const options = ExportOptions(minimumWidthMm: .50);
          final drawing = _checkDrawing(
            p,
            'tight $background $direction',
            svg: ProjectExportService().svg(p, options: options),
          );
          if (background || direction != null) {
            expect(
              drawing.texts.where((t) => t.kind == 'component-index'),
              isEmpty,
            );
            final guides = CabinetGuides.forSheet(ProjectResolver(p), sheet);
            expect(
              guides.warnings
                  .where((w) => w.code == 'mounting_marker_omitted')
                  .map((w) => w.componentId),
              unorderedEquals(['one', 'two', 'three']),
            );
          }
          if (background) {
            final live = LiveFindings(p);
            addTearDown(live.dispose);
            await live.refresh();
            for (final code in [
              'mounting_designation_omitted',
              'mounting_dimensions_omitted',
              if (direction != null) ...[
                'mounting_entry_mark_omitted',
                'mounting_entry_label_omitted',
              ],
            ]) {
              expect(
                live.current!.items
                    .where((w) => w.key.code == code)
                    .map((w) => w.componentId),
                unorderedEquals(['one', 'two', 'three']),
              );
            }
          }
          await _checkPdf(p, drawing, options: options);
        }
      }
    },
  );

  test(
    'the heaviest stroke and an unprintable number cannot hide missing details',
    () async {
      final base = _scene(
        [(80, 50, 20, 36, CableEntry.top)],
        const Rect.fromLTWH(78, 48, 4, 4),
        a4: true,
      );
      final sheet = base.pages.single.copyWith(
        drawingLayers: const [DrawingLayer(id: 'backdrop', name: 'Guides')],
        graphics: [
          _block('left', 0, 400).copyWith(stroke: '#222222', strokeWidth: .2),
          _block(
            'right',
            485.2,
            614.8,
          ).copyWith(stroke: '#222222', strokeWidth: .2),
        ],
      );
      final p = base.copyWith(pages: [sheet]);
      final live = LiveFindings(p);
      addTearDown(live.dispose);
      await live.refresh();
      for (final width in [0.0, ...ExportOptions.minimumWidthsMm]) {
        final options = ExportOptions(minimumWidthMm: width);
        final drawing = _checkDrawing(
          p,
          'minimum $width',
          svg: ProjectExportService().svg(p, options: options),
        );
        final codes = live.current!.items
            .where((w) => w.componentId == 'one' && w.sheetId == sheet.id)
            .map((w) => w.key.code);
        expect(
          codes,
          containsAll([
            'mounting_designation_omitted',
            'mounting_marker_omitted',
            'mounting_entry_mark_omitted',
          ]),
        );
        expect(drawing.texts, isEmpty);
        if (width == 0 || width == .5) {
          await _checkPdf(p, drawing, options: options);
        }
      }
    },
  );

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
                    for (final projection in [
                      MountingProjection.front,
                      MountingProjection.rear,
                    ]) {
                      final id = 'view${pages.length}';
                      pages.add(
                        sheet.copyWith(
                          id: id,
                          number: '${pages.length + 1}',
                          name:
                              '$projection $language $scale $direction gap $gap bottom $bottom dimensions $dimensions crop $width',
                          mountingView: sheet.mountingView!.copyWith(
                            projection: projection,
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
      expect(count, 1152);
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
      final mark = drawing.texts.singleWhere(
        (t) => t.kind == 'component-index',
      );
      expect(mark.id, 'part0');
      expect(mark.text, '1');
      expect(drawing.lines.where((l) => l.kind == 'entry-top'), hasLength(3));
      final guides = CabinetGuides.forSheet(ProjectResolver(sample), sheet);
      expect(
        guides.warnings.map((w) => w.code),
        unorderedEquals([
          'mounting_dimensions_omitted',
          'mounting_designation_omitted',
          'mounting_rail_label_omitted',
        ]),
      );
      await _checkPdf(sample, drawing);
      final row = ProjectQueries(sample).mounting('one').items.single;
      expect(row.designation, '-K0');
      expect(row.entry, CableEntry.top);
      expect(row.dimensionsMm?.width, 20);
      expect(row.dimensionsMm?.height, 36);
      expect(await ProjectExportService().pdf(sample), isNotEmpty);
    },
  );

  testWidgets('a clipped dimension is reported once on the mounting canvas', (
    tester,
  ) async {
    final p = examples()['legend']!;
    final sheet = p.pages.single;
    final tiny = sheet.copyWith(
      number: '42',
      width: 50,
      height: 50,
      mountingView: sheet.mountingView!.copyWith(
        viewport: const RectUnits(x: 0, y: 0, width: 50, height: 50),
      ),
    );
    final project = p.copyWith(pages: [tiny]);
    final app = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: MountingCanvas(app: app))),
    );
    final notice = layoutDocument(project).pages.single.warnings.singleWhere(
      (d) => d.code == 'mounting_dimensions_omitted',
    );
    final messages =
        tester
            .widget<LayoutDiagnostics>(find.byType(LayoutDiagnostics))
            .messages;
    final label = messages.singleWhere((s) => s.contains(notice.message));
    expect(label, contains('-K0'));
    expect(label, contains('42'));
  });

  test(
    'a tiny body reports each missing value and the missing number in the project check',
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
      final drawing = _checkDrawing(project, 'tiny', svg: svg, page: tiny);
      expect(drawing.texts.where((t) => t.kind == 'component-index'), isEmpty);
      expect(drawing.texts.any((t) => t.text.contains('×')), isFalse);
      expect(await export.pdf(project), isNotEmpty);
      final live = LiveFindings(project);
      addTearDown(live.dispose);
      await live.refresh();
      expect(
        live.current!.items
            .where((i) => i.key.code == 'mounting_marker_omitted')
            .map((i) => i.key.sheetId),
        containsAll(['tiny', 'again']),
      );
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
