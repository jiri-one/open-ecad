// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import 'mounting_annotations.dart';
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
    this.bounds,
  });
  final String kind, id, text;
  final Offset origin;
  final double baseline;
  final bool vertical;
  final Rect? bounds;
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
    final pending = <String, RectUnits>{};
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
        if (entry == CableEntry.unknown) pending[p.id] = box;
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
    if (pending.isNotEmpty) _unconfirmed(pending);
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
  late final annotations = mountingAnnotationsForTransform(
    _resolver,
    _view,
    visible,
  );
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
        bounds: bounds,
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
    final left = math.max(0.0, _window.x);
    final right = math.min(layout.widthMm, _window.x + _window.width);
    if (right <= left || box.x >= right || box.x + box.width <= left) return;
    final head = math.min(size / 4, (right - left) / 2);
    var x = p.centerMm.x;
    if (adjacent) {
      if (!mountingOverlap(box, _window)) return;
      final gap = head + 3 / _view.unitsPerMm;
      final envelope = p.clearanceMm.expand(box);
      final after = envelope.x + envelope.width + gap;
      final before = envelope.x - gap;
      if (after + head <= right) {
        x = after;
      } else if (before - head >= left) {
        x = before;
      } else {
        x = (math.max(box.x, left) + math.min(box.x + box.width, right)) / 2;
      }
    }
    x = x.clamp(left + head, math.max(left + head, right - head)).toDouble();
    final dy = top ? size : -size;
    final kind = top ? 'entry-top' : 'entry-bottom';
    final start = Vec2(x, y), end = start + Vec2(0, dy);
    _line(kind, p.id, start, end);
    for (final sign in [-1, 1]) {
      _line(kind, p.id, end, end + Vec2(sign * head, -dy / 3));
    }
  }

  void _unconfirmed(Map<String, RectUnits> pending) {
    final text = Msg.mountEntryPending.render(
      _resolver.project.documentLanguage,
    );
    final painter = reportTextPainter(text, labelSize);
    final painterHeight = painter.height;
    final width = painter.width + 14, height = math.max(painter.height, 10.0);
    final baseline = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    painter.dispose();
    Rect body(RectUnits b) => Rect.fromPoints(
      _at(b.topLeft),
      _at(b.topLeft + Vec2(b.width, b.height)),
    ).intersect(_clip);
    final occupied = _CalloutSpace(_clip);
    for (final b in _bounds) {
      if (mountingOverlap(b, _window)) occupied.reserve(body(b));
    }
    for (final a in annotations) {
      occupied.reserve(a.bounds);
    }
    for (final label in labels) {
      if (label.bounds case final bounds?) occupied.reserve(bounds);
    }

    for (final item in pending.entries) {
      final box = body(item.value);
      final slot = occupied.find(box, width, height);
      var centre = box.center;
      if (slot != null) {
        occupied.reserve(slot);
        centre = Offset(slot.left + 6, slot.center.dy);
        labels.add(
          GuideLabel(
            'entry-label',
            item.key,
            text,
            Offset(slot.left + 13, slot.center.dy - painterHeight / 2),
            baseline,
            bounds: slot,
          ),
        );
        Offset nearest(Rect target, Offset at) => Offset(
          at.dx.clamp(target.left, target.right).toDouble(),
          at.dy.clamp(target.top, target.bottom).toDouble(),
        );
        final start = nearest(box, slot.center);
        lines.add((
          kind: 'entry-leader',
          id: item.key,
          a: start,
          b: nearest(slot, start),
          dashed: false,
        ));
      }
      final corners = [
        centre + const Offset(-4, 0),
        centre + const Offset(0, 4),
        centre + const Offset(4, 0),
        centre + const Offset(0, -4),
      ];
      for (var i = 0; i < 4; i++) {
        lines.add((
          kind: 'entry-unknown',
          id: item.key,
          a: corners[i],
          b: corners[(i + 1) % 4],
          dashed: false,
        ));
      }
    }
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

class _CalloutSpace {
  _CalloutSpace(this.clip);
  final Rect clip;
  final _cells = <(int, int), List<Rect>>{};
  final _large = <Rect>[];

  Iterable<(int, int)> cells(Rect r) sync* {
    for (var x = (r.left / 80).floor(); x <= (r.right / 80).floor(); x++) {
      for (var y = (r.top / 32).floor(); y <= (r.bottom / 32).floor(); y++) {
        yield (x, y);
      }
    }
  }

  void reserve(Rect bounds) {
    final r = bounds.intersect(clip).inflate(2);
    if (r.isEmpty) return;
    if (r.width > 640 || r.height > 256) {
      _large.add(r);
      return;
    }
    for (final cell in cells(r)) {
      (_cells[cell] ??= []).add(r);
    }
  }

  Rect? find(Rect body, double width, double height) {
    if (width > clip.width || height > clip.height) return null;
    final x =
        (body.center.dx - width / 2)
            .clamp(clip.left, clip.right - width)
            .toDouble();
    final y =
        (body.center.dy - height / 2)
            .clamp(clip.top, clip.bottom - height)
            .toDouble();
    bool free(Rect r) =>
        r.left >= clip.left &&
        r.right <= clip.right &&
        r.top >= clip.top &&
        r.bottom <= clip.bottom &&
        !_large.any(r.overlaps) &&
        !cells(r).any((key) => _cells[key]?.any(r.overlaps) == true);
    for (final left in [body.right + 5, body.left - 5 - width]) {
      final slot = Rect.fromLTWH(left, y, width, height);
      if (free(slot)) return slot;
    }
    for (var i = 0; i < 12; i++) {
      final d = 5 + i * (height + 4);
      for (final top in [body.top - d - height, body.bottom + d]) {
        for (final left in [x, x - width - 4, x + width + 4]) {
          final slot = Rect.fromLTWH(left, top, width, height);
          if (free(slot)) return slot;
        }
      }
    }
    return null;
  }
}
