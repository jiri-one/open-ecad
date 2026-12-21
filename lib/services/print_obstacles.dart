// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';

import '../editor/drawing_graphics.dart';

Iterable<Rect> printObstacles(
  Sheet sheet,
  FrameGeometry? frame, {
  required String language,
  required double minimumStroke,
  bool screenOnly = false,
}) sync* {
  if (frame != null) {
    final transform = SheetTransform(sheet);
    Offset point(Vec2 mm) {
      final p = transform.fromPaperMm(mm);
      return Offset(p.x, p.y);
    }

    Rect box(RectMm rect) =>
        Rect.fromPoints(point(rect.topLeft), point(rect.bottomRight));
    if (frame.titleBlockRectMm case final title?) yield box(title);
    for (final field in frame.zoneLabelSlots) {
      yield box(field.rectMm);
    }
    for (final line in frame.strokesMm) {
      final width = math.max(minimumStroke, line.widthMm / transform.mmPerUnit);
      yield Rect.fromPoints(
        point(line.fromMm),
        point(line.toMm),
      ).inflate(width / 2);
    }
  }
  for (final drawing in sheet.visibleGraphics(printing: !screenOnly)) {
    if (screenOnly && sheet.printsGraphic(drawing)) continue;
    final visual = DrawingVisual(
      drawing,
      language: language,
      minimumStroke: minimumStroke,
    );
    try {
      for (final area in visual.inkAreas) {
        yield area.isEmpty ? area.inflate(.5) : area;
      }
    } finally {
      visual.dispose();
    }
  }
}
