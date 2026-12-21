// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import '../l10n/language.dart';
import 'export_fonts.dart';
import 'export_options.dart';
import 'mounting_annotations.dart';
import 'print_obstacles.dart';
import 'report_layout.dart';

part 'cabinet_callouts.dart';

bool foregroundGuide(String kind) =>
    kind.startsWith('entry-') || kind.startsWith('component-');

typedef GuideLine = ({String kind, String id, Offset a, Offset b, bool dashed});

class GuideLabel {
  const GuideLabel(
    this.kind,
    this.id,
    this.layout,
    this.origin, {
    this.vertical = false,
    required this.bounds,
    this.outside = false,
    this.ring,
  });
  final String kind, id;
  final LabelLayout layout;
  String get text => layout.text;
  final Offset origin;
  final bool vertical, outside;
  final Rect bounds;
  final double? ring;

  Rect ink(double stroke) =>
      ring == null
          ? bounds
          : Rect.fromCircle(center: bounds.center, radius: ring! + stroke / 2);
}

class CabinetGuides {
  CabinetGuides(
    ProjectResolver resolver,
    MountingLayout layout,
    MountingTransform view, {
    double minimumStroke = 0,
  }) : this._(resolver, layout, view, null, _strokeLimit(view, minimumStroke));

  // Switching print presets must not change which details fit on the sheet.
  static double _strokeLimit(MountingTransform view, double requested) =>
      math.max(
        requested,
        ExportOptions.minimumWidthsMm.last / view.paper.mmPerUnit,
      );

  static final _cache = Expando<Map<Sheet, CabinetGuides>>();

  factory CabinetGuides.forSheet(
    ProjectResolver resolver,
    Sheet sheet, {
    double minimumStroke = 0,
  }) => prepare(resolver, sheet, minimumStroke: minimumStroke).last!;

  static Iterable<CabinetGuides?> prepare(
    ProjectResolver resolver,
    Sheet sheet, {
    double minimumStroke = 0,
  }) sync* {
    final view = sheet.mountingView!;
    final transform = MountingTransform(sheet, view);
    final limit = _strokeLimit(transform, minimumStroke);
    final cache = _cache[resolver.project] ??= {};
    final old = cache[sheet];
    if (old != null &&
        old.minimumStroke == limit &&
        identical(old._fonts, ExportFonts.loaded)) {
      yield old;
      return;
    }
    final result = CabinetGuides._empty(
      resolver,
      resolver.layouts[view.layoutId]!,
      transform,
      limit,
    );
    for (final _ in result._build(null)) {
      yield null;
    }
    if (minimumStroke <=
        ExportOptions.minimumWidthsMm.last / transform.paper.mmPerUnit) {
      cache[sheet] = result;
    }
    yield result;
  }

  CabinetGuides._empty(
    this._resolver,
    this.layout,
    this._view,
    this.minimumStroke,
  );

  CabinetGuides._(
    this._resolver,
    this.layout,
    this._view,
    CabinetGuides? original,
    this.minimumStroke,
  ) {
    for (final _ in _build(original)) {}
  }

  Iterable<void> _build(CabinetGuides? original) sync* {
    final viewport = _view.view.viewport;
    final paper = _view.paper.paperBoundsUnits;
    final window = Rect.fromLTWH(
      viewport.x,
      viewport.y,
      viewport.width,
      viewport.height,
    );
    _clip = window.intersect(
      Rect.fromLTWH(paper.x, paper.y, paper.width, paper.height),
    );
    _window = RectUnits(
      x: _view.view.originMm.x,
      y: _view.view.originMm.y,
      width: viewport.width / _view.unitsPerMm,
      height: viewport.height / _view.unitsPerMm,
    );
    if (!layout.marginsMm.isEmpty) {
      _outline('usable-area', layout.id, layout.usableArea, dashed: true);
    }
    for (final area in layout.keepoutsMm) {
      yield null;
      if (!mountingOverlap(area, _window)) continue;
      _outline('mounting-zone', layout.id, area);
      _cross('mounting-zone', layout.id, area, dashed: true);
    }
    final changed = <RectUnits>[];
    for (final (i, p) in layout.placements.indexed) {
      if (i % 16 == 0) yield null;
      final old = original?.layout.placements[i];
      final same = identical(old, p);
      final box = same ? original!._bounds[i] : _resolver.mountingBounds(p)!;
      _bounds.add(box);
      if (old != null && !same) {
        changed.add(old.clearanceMm.expand(original!._bounds[i]));
        changed.add(p.clearanceMm.expand(box));
      }
      if (mountingOverlap(box, _window)) {
        visible.add(p);
        _indices[p.id] = (i + 1).toString();
        final inView = _box(box).intersect(window);
        final printed = inView.intersect(_clip);
        _bodies[p.id] = printed;
        if (original == null &&
            (printed.width + 1e-6 < inView.width ||
                printed.height + 1e-6 < inView.height)) {
          _omit(
            'mounting_body_clipped',
            Msg.mountBodyClipped,
            componentId: p.componentId,
          );
        }
      }
      if (!p.clearanceMm.isEmpty) {
        final envelope = p.clearanceMm.expand(box);
        if (mountingOverlap(envelope, _window)) {
          _outline('clearance', p.id, envelope, dashed: true);
        }
      }
    }
    final analysis = CabinetAnalysis(_resolver, layout);
    if (original != null) {
      for (final (i, rail) in layout.rails.indexed) {
        final old = original.layout.rails[i];
        if (!identical(old, rail)) {
          changed.addAll([old.bounds, rail.bounds]);
        }
      }
    }
    for (final r in layout.rails) {
      yield null;
      final area = r.bounds;
      if (!mountingOverlap(area, _window)) continue;
      _outline('din-rail', r.id, area);
      for (final sign in [-1, 1]) {
        final gap = r.widthMm * 0.36 * sign;
        final delta = r.vertical ? Vec2(gap, 0) : Vec2(0, gap);
        _line('din-rail', r.id, r.startMm + delta, r.point(r.lengthMm) + delta);
      }
      for (final range in [
        (0.0, r.reserveStartMm),
        (r.lengthMm - r.reserveEndMm, r.lengthMm),
      ]) {
        if (range.$1 >= range.$2) continue;
        _cross('rail-reserve', r.id, r.segment(range.$1, range.$2));
      }
      final reuse =
          original != null &&
          original._railLabels.containsKey(r) &&
          !changed.any((b) => mountingOverlap(area, b));
      final label = reuse ? original._railLabels[r] : _railLabel(r, analysis);
      _railLabels[r] = label;
    }
    _background = original?._background ?? _DrawingObstacles(this);
    _metrics = original?._metrics ?? {};
    yield* _CabinetCallouts(this).layout(original, changed);
  }

  static const labelSize = 9.0;
  final ProjectResolver _resolver;
  final MountingLayout layout;
  final MountingTransform _view;
  late final Rect _clip;
  late final RectUnits _window;
  final _bounds = <RectUnits>[];
  final _railLabels = <DinRail, GuideLabel?>{};
  final visible = <MountingPlacement>[];
  final _fonts = ExportFonts.loaded;
  final double minimumStroke;
  late final _DrawingObstacles _background;
  late final Map<(String, bool, double), LabelLayout> _metrics;
  final annotations = <MountingAnnotation>[];
  final lines = <GuideLine>[];
  final labels = <GuideLabel>[];
  final warnings = <Diagnostic>[];
  final _bodies = <String, Rect>{};
  final _indices = <String, String>{};

  final _clips = <(String, String), Rect>{};
  Rect? markClip(String kind, String id) => _clips[(kind, id)];
  double get _markStroke => math.max(.9, minimumStroke);
  double get _border =>
      math.max(1.5, minimumStroke) / 2 + _PrintableBody.textMargin;
  Rect get printWindow => _clip.isEmpty ? Rect.zero : _clip;

  void _omit(
    String code,
    CoreText what, {
    String? componentId,
    String? railId,
    String? index,
  }) {
    final view = _view.view;
    warnings.add(
      Diagnostic(
        severity: DiagnosticSeverity.warning,
        code: code,
        sheetId: _view.sheet.id,
        componentId: componentId,
        layoutId: layout.id,
        railId: railId,
        text: Msg.mountViewOmission(
          index == null ? what : Msg.mountNumberedOmission(index, what),
          layout.name,
          view.originMm.x,
          view.originMm.y,
          view.scaleDenominator,
        ),
      ),
    );
  }

  CabinetGuides forDrag(MountingLayout moved) {
    if (identical(layout, moved)) return this;
    if (layout.placements.length != moved.placements.length ||
        layout.rails.length != moved.rails.length) {
      return CabinetGuides(
        _resolver,
        moved,
        _view,
        minimumStroke: minimumStroke,
      );
    }
    return CabinetGuides._(_resolver, moved, _view, this, minimumStroke);
  }

  Rect _box(RectUnits b) =>
      Rect.fromPoints(_at(b.topLeft), _at(b.topLeft + Vec2(b.width, b.height)));
  Rect _stroke(Offset a, Offset b) =>
      Rect.fromPoints(a, b).inflate(math.max(.5, minimumStroke / 2));

  Offset _at(Vec2 p) {
    final point = _view.toSheet(p);
    return Offset(point.x, point.y);
  }

  void _line(String kind, String id, Vec2 a, Vec2 b, {bool dashed = false}) {
    final from = _at(a), to = _at(b);
    if (!Rect.fromPoints(from, to).inflate(.5).overlaps(_clip)) return;
    lines.add((kind: kind, id: id, a: from, b: to, dashed: dashed));
  }

  void _outline(String kind, String id, RectUnits box, {bool dashed = false}) {
    final points = [
      box.topLeft,
      Vec2(box.x + box.width, box.y),
      Vec2(box.x + box.width, box.y + box.height),
      Vec2(box.x, box.y + box.height),
    ];
    for (var i = 0; i < 4; i++) {
      _line(kind, id, points[i], points[(i + 1) % 4], dashed: dashed);
    }
  }

  void _cross(String kind, String id, RectUnits area, {bool dashed = false}) {
    final right = area.x + area.width, bottom = area.y + area.height;
    _line(kind, id, area.topLeft, Vec2(right, bottom), dashed: dashed);
    _line(kind, id, Vec2(right, area.y), Vec2(area.x, bottom), dashed: dashed);
  }

  GuideLabel? _railLabel(DinRail r, CabinetAnalysis analysis) {
    final span = analysis.space(r).longest;
    if (span == null) return null;
    final text = r.name.replaceAll(RegExp(r'\s+'), ' ');
    final layout = LabelLayout(text, labelSize);
    final size = layout.size;
    if (size.width + 4 > (span.end - span.start) * _view.unitsPerMm ||
        size.height + 1 > r.widthMm * _view.unitsPerMm * 0.72) {
      return null;
    }
    final center = _at(r.point((span.start + span.end) / 2));
    final bounds = Rect.fromCenter(
      center: center,
      width: r.vertical ? size.height : size.width,
      height: r.vertical ? size.width : size.height,
    );
    if (!bounds.overlaps(_clip)) return null;
    return GuideLabel(
      'rail-label',
      r.id,
      layout,
      r.vertical ? bounds.bottomLeft : bounds.topLeft,
      vertical: r.vertical,
      bounds: bounds,
    );
  }

  Iterable<(Offset, Offset)> dashes(GuideLine line) sync* {
    final delta = line.b - line.a;
    final length = delta.distance;
    if (length == 0) return;
    final unit = delta / length;
    var start = 0.0, end = length;
    void clip(double pos, double direction, double low, double high) {
      if (direction == 0) return;
      final a = (low - pos) / direction, b = (high - pos) / direction;
      start = math.max(start, math.min(a, b));
      end = math.min(end, math.max(a, b));
    }

    clip(line.a.dx, unit.dx, _clip.left, _clip.right);
    clip(line.a.dy, unit.dy, _clip.top, _clip.bottom);
    // Keep the phase anchored to the uncropped line in SVG and PDF.
    for (var i = (start / 7).floor() * 7.0; i < end; i += 7) {
      final from = math.max(start, i), to = math.min(end, i + 4);
      if (from < to) yield (line.a + unit * from, line.a + unit * to);
    }
  }

  void paint(Canvas canvas, Color ink, Color muted, {bool? entries}) {
    canvas
      ..save()
      ..clipRect(printWindow);
    final pen = Paint()..strokeWidth = .9;
    for (final line in lines) {
      final entry = foregroundGuide(line.kind);
      if (entries != null && entries != entry) continue;
      pen.color = entry ? ink : muted;
      final crop = markClip(line.kind, line.id);
      if (crop != null) {
        canvas
          ..save()
          ..clipRect(crop);
      }
      if (!line.dashed) {
        canvas.drawLine(line.a, line.b, pen);
      } else {
        for (final (a, b) in dashes(line)) {
          canvas.drawLine(a, b, pen);
        }
      }
      if (crop != null) canvas.restore();
    }
    canvas.restore();
    paintLabels(canvas, ink, muted, entries: entries);
  }

  void paintLabels(
    Canvas canvas,
    Color ink,
    Color muted, {
    bool? entries,
    bool outside = false,
  }) {
    for (final label in labels) {
      if (label.outside != outside) continue;
      final entry = foregroundGuide(label.kind);
      if (entries != null && entries != entry) continue;
      if (label.ring case final radius?) {
        canvas.save();
        if (markClip(label.kind, label.id) case final crop?) {
          canvas.clipRect(crop);
        }
        canvas.drawCircle(
          label.bounds.center,
          radius,
          Paint()
            ..color = ink
            ..strokeWidth = .9
            ..style = PaintingStyle.stroke,
        );
        canvas.restore();
      }
      canvas.save();
      canvas.translate(label.origin.dx, label.origin.dy);
      if (label.vertical) canvas.rotate(-math.pi / 2);
      label.layout.paint(canvas, entry ? ink : muted);
      canvas.restore();
    }
  }
}
