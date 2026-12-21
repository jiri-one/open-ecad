// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import 'report_layout.dart';

typedef GuideLine = ({String kind, String id, Offset a, Offset b, bool dashed});

class GuideLabel {
  const GuideLabel(
    this.kind,
    this.id,
    this.text,
    this.origin,
    this.baseline, {
    this.vertical = false,
  });
  final String kind, id, text;
  final Offset origin;
  final double baseline;
  final bool vertical;
}

class CabinetGuides {
  CabinetGuides(
    ProjectResolver resolver,
    MountingLayout layout,
    MountingTransform view,
  ) : this._(resolver, layout, view, null);

  CabinetGuides._(
    this._resolver,
    this.layout,
    this._view,
    CabinetGuides? original,
  ) {
    final viewport = _view.view.viewport;
    _clip = Rect.fromLTWH(
      viewport.x,
      viewport.y,
      viewport.width,
      viewport.height,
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
      if (!mountingOverlap(area, _window)) continue;
      _outline('mounting-zone', layout.id, area);
      _cross('mounting-zone', layout.id, area, dashed: true);
    }
    final changed = <RectUnits>[];
    for (final (i, p) in layout.placements.indexed) {
      final old = original?.layout.placements[i];
      final same = identical(old, p);
      final box = same ? original!._bounds[i] : _resolver.mountingBounds(p)!;
      _bounds.add(box);
      if (old != null && !same) {
        changed.add(old.clearanceMm.expand(original!._bounds[i]));
        changed.add(p.clearanceMm.expand(box));
      }
      final entry = _resolver.mountingEntry(p);
      if (mountingOverlap(box, _window)) {
        visible.add(p);
        if (entry == CableEntry.unknown) _unconfirmed(p, box);
      }
      if (!p.clearanceMm.isEmpty) {
        final envelope = p.clearanceMm.expand(box);
        if (mountingOverlap(envelope, _window)) {
          _outline('clearance', p.id, envelope, dashed: true);
        }
      }
      if (entry == CableEntry.top || entry == CableEntry.bottom) {
        _entry(p, box, entry == CableEntry.top);
      }
    }
    final analysis = CabinetAnalysis(_resolver, layout);
    for (final r in layout.rails) {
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
      if (r.widthMm * _view.unitsPerMm * 0.72 < labelSize) continue;
      final reuse =
          original != null &&
          original._railLabels.containsKey(r) &&
          !changed.any((b) => mountingOverlap(area, b));
      final label = reuse ? original._railLabels[r] : _railLabel(r, analysis);
      _railLabels[r] = label;
      if (label != null) labels.add(label);
    }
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
  final lines = <GuideLine>[];
  final labels = <GuideLabel>[];

  CabinetGuides forDrag(MountingLayout moved) {
    if (identical(layout, moved)) return this;
    if (layout.placements.length != moved.placements.length) {
      return CabinetGuides(_resolver, moved, _view);
    }
    return CabinetGuides._(_resolver, moved, _view, this);
  }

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
    final painter = reportTextPainter(text, labelSize);
    try {
      if (painter.width + 4 > (span.end - span.start) * _view.unitsPerMm ||
          painter.height + 1 > r.widthMm * _view.unitsPerMm * 0.72) {
        return null;
      }
      final center = _at(r.point((span.start + span.end) / 2));
      final bounds = Rect.fromCenter(
        center: center,
        width: r.vertical ? painter.height : painter.width,
        height: r.vertical ? painter.width : painter.height,
      );
      if (!bounds.overlaps(_clip)) return null;
      return GuideLabel(
        'rail-label',
        r.id,
        text,
        r.vertical ? bounds.bottomLeft : bounds.topLeft,
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
        vertical: r.vertical,
      );
    } finally {
      painter.dispose();
    }
  }

  void _entry(MountingPlacement p, RectUnits box, bool top) {
    final y = top ? 0.0 : layout.heightMm;
    final room = top ? box.y : y - box.y - box.height;
    final adjacent = room * _view.unitsPerMm < 9;
    final size =
        adjacent
            ? math.max(9 / _view.unitsPerMm, math.min(14.0, box.height))
            : math.min(14.0, room);
    var x = p.centerMm.x;
    if (adjacent) {
      if (!mountingOverlap(box, _window)) return;
      final gap = size / 4 + 3 / _view.unitsPerMm;
      final envelope = p.clearanceMm.expand(box);
      final right = envelope.x + envelope.width + gap;
      final left = envelope.x - gap;
      if (right < math.min(layout.widthMm, _window.x + _window.width) - gap) {
        x = right;
      } else if (left > math.max(0, _window.x) + gap) {
        x = left;
      } else {
        x = box.x + gap;
      }
    }
    final dy = top ? size : -size;
    final kind = top ? 'entry-top' : 'entry-bottom';
    final start = Vec2(x, y), end = start + Vec2(0, dy);
    _line(kind, p.id, start, end);
    for (final sign in [-1, 1]) {
      _line(kind, p.id, end, end + Vec2(sign * size / 4, -dy / 3));
    }
  }

  void _unconfirmed(MountingPlacement p, RectUnits box) {
    final text = Msg.mountEntryPending.render(
      _resolver.project.documentLanguage,
    );
    final painter = reportTextPainter(text, labelSize);
    final a = _at(box.topLeft),
        b = _at(Vec2(box.x + box.width, box.y + box.height));
    final right = b.dx + 14;
    final left = a.dx - 14 - painter.width;
    final beside = right + painter.width <= _clip.right || left >= _clip.left;
    final x =
        right + painter.width <= _clip.right
            ? right
            : left >= _clip.left
            ? left
            : a.dx + 12;
    final y = beside ? (a.dy + b.dy - painter.height) / 2 : b.dy + 2;
    final origin = Offset(
      x
          .clamp(
            _clip.left + 12,
            math.max(_clip.left + 12, _clip.right - painter.width),
          )
          .toDouble(),
      y
          .clamp(_clip.top, math.max(_clip.top, _clip.bottom - painter.height))
          .toDouble(),
    );
    final centre = origin + Offset(-7, painter.height / 2);
    final corners = [
      centre + const Offset(-4, 0),
      centre + const Offset(0, 4),
      centre + const Offset(4, 0),
      centre + const Offset(0, -4),
    ];
    for (var i = 0; i < 4; i++) {
      lines.add((
        kind: 'entry-unknown',
        id: p.id,
        a: corners[i],
        b: corners[(i + 1) % 4],
        dashed: false,
      ));
    }
    labels.add(
      GuideLabel(
        'entry-label',
        p.id,
        text,
        origin,
        painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
      ),
    );
    painter.dispose();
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
    final pen = Paint()..strokeWidth = .9;
    for (final line in lines) {
      final entry = line.kind.startsWith('entry-');
      if (entries != null && entries != entry) continue;
      pen.color = entry ? ink : muted;
      if (!line.dashed) {
        canvas.drawLine(line.a, line.b, pen);
      } else {
        for (final (a, b) in dashes(line)) {
          canvas.drawLine(a, b, pen);
        }
      }
    }
    for (final label in labels) {
      final entry = label.kind == 'entry-label';
      if (entries != null && entries != entry) continue;
      canvas.save();
      canvas.translate(label.origin.dx, label.origin.dy);
      if (label.vertical) canvas.rotate(-math.pi / 2);
      final painter = reportTextPainter(label.text, labelSize);
      painter.text = TextSpan(
        text: label.text,
        style: painter.text!.style!.copyWith(color: entry ? ink : muted),
      );
      painter.layout();
      painter.paint(canvas, Offset.zero);
      painter.dispose();
      canvas.restore();
    }
  }
}
