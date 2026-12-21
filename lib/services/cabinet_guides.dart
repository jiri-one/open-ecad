// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import 'report_layout.dart';

typedef GuideLine = ({String kind, String id, Offset a, Offset b, bool dashed});
typedef RailLabel =
    ({String id, String text, Offset origin, double baseline, bool vertical});

class CabinetGuides {
  CabinetGuides(
    ProjectResolver resolver,
    MountingLayout layout,
    MountingTransform view,
  ) {
    Offset at(Vec2 p) {
      final v = view.toSheet(p);
      return Offset(v.x, v.y);
    }

    void line(String kind, String id, Vec2 a, Vec2 b, {bool dashed = false}) {
      lines.add((kind: kind, id: id, a: at(a), b: at(b), dashed: dashed));
    }

    void outline(String kind, String id, RectUnits box, {bool dashed = false}) {
      final points = [
        box.topLeft,
        Vec2(box.x + box.width, box.y),
        Vec2(box.x + box.width, box.y + box.height),
        Vec2(box.x, box.y + box.height),
      ];
      for (var i = 0; i < 4; i++) {
        line(kind, id, points[i], points[(i + 1) % 4], dashed: dashed);
      }
    }

    if (!layout.marginsMm.isEmpty) {
      outline('usable-area', layout.id, layout.usableArea, dashed: true);
    }
    final analysis = CabinetAnalysis(resolver, layout);
    for (final r in layout.rails) {
      outline('din-rail', r.id, r.bounds);
      for (final sign in [-1, 1]) {
        final gap = r.widthMm * 0.36 * sign;
        final delta = r.vertical ? Vec2(gap, 0) : Vec2(0, gap);
        line('din-rail', r.id, r.startMm + delta, r.point(r.lengthMm) + delta);
      }
      for (final range in [
        (0.0, r.reserveStartMm),
        (r.lengthMm - r.reserveEndMm, r.lengthMm),
      ]) {
        if (range.$1 >= range.$2) continue;
        final area = r.segment(range.$1, range.$2);
        final right = area.x + area.width, bottom = area.y + area.height;
        line('rail-reserve', r.id, area.topLeft, Vec2(right, bottom));
        line('rail-reserve', r.id, Vec2(right, area.y), Vec2(area.x, bottom));
      }
      if (r.widthMm * view.unitsPerMm * 0.72 < labelSize) continue;
      final span = analysis.space(r).longest;
      if (span == null) continue;
      final text = r.name.replaceAll(RegExp(r'\s+'), ' ');
      final painter = reportTextPainter(text, labelSize);
      if (painter.width + 4 <= (span.end - span.start) * view.unitsPerMm &&
          painter.height + 1 <= r.widthMm * view.unitsPerMm * 0.72) {
        final center = at(r.point((span.start + span.end) / 2));
        final origin =
            center -
            (r.vertical
                ? Offset(painter.height / 2, -painter.width / 2)
                : Offset(painter.width / 2, painter.height / 2));
        labels.add((
          id: r.id,
          text: text,
          origin: origin,
          baseline: painter.computeDistanceToActualBaseline(
            TextBaseline.alphabetic,
          ),
          vertical: r.vertical,
        ));
      }
      painter.dispose();
    }
    for (final p in layout.placements) {
      final entry = p.requirements.entry;
      if (p.clearanceMm.isEmpty && entry == null) continue;
      final box = resolver.mountingBounds(p)!;
      if (!p.clearanceMm.isEmpty) {
        outline('clearance', p.id, p.clearanceMm.expand(box), dashed: true);
      }
      if (entry != CableEntry.top && entry != CableEntry.bottom) continue;
      final top = entry == CableEntry.top;
      final y = top ? 0.0 : layout.heightMm;
      final room = top ? box.y : y - box.y - box.height;
      if (room <= mountingTolerance) continue;
      final size = math.min(14.0, room);
      final dy = top ? size : -size;
      final kind = top ? 'entry-top' : 'entry-bottom';
      final start = Vec2(p.centerMm.x, y), end = start + Vec2(0, dy);
      line(kind, p.id, start, end);
      for (final sign in [-1, 1]) {
        line(kind, p.id, end, end + Vec2(sign * size / 4, -dy / 3));
      }
    }
  }

  static const labelSize = 9.0;
  final lines = <GuideLine>[];
  final labels = <RailLabel>[];

  void paint(Canvas canvas, Color ink, Color muted) {
    final pen = Paint()..strokeWidth = 0.9;
    for (final line in lines) {
      pen.color = line.kind.startsWith('entry-') ? ink : muted;
      final delta = line.b - line.a;
      if (!line.dashed || delta.distance > 10000) {
        canvas.drawLine(line.a, line.b, pen);
        continue;
      }
      final length = delta.distance;
      for (var i = 0.0; i < length; i += 7) {
        canvas.drawLine(
          line.a + delta * (i / length),
          line.a + delta * math.min(1.0, (i + 4) / length),
          pen,
        );
      }
    }
    for (final label in labels) {
      canvas.save();
      canvas.translate(label.origin.dx, label.origin.dy);
      if (label.vertical) canvas.rotate(-math.pi / 2);
      final painter = reportTextPainter(label.text, labelSize);
      painter.text = TextSpan(
        text: label.text,
        style: painter.text!.style!.copyWith(color: muted),
      );
      painter.layout();
      painter.paint(canvas, Offset.zero);
      painter.dispose();
      canvas.restore();
    }
  }
}
