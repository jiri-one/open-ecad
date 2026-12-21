// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:math' as math;
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';
import 'report_layout.dart';

const mountingLabelSize = 10.0;
const mountingCaptionGap = 16.0;
const mountingCaptionSize = 11.0;

RectUnits defaultMountingViewport(
  EcadProject project,
  Sheet sheet, {
  bool surfaceDimensions = true,
}) {
  final content = frameContentUnits(
    sheet,
    layoutFrameGeometry(sheet.paperSizeMm, resolveSheetFrame(project, sheet)),
  );
  if (!surfaceDimensions) return content;
  final painter = reportTextPainter(
    translations(project.documentLanguage).surface00Mm,
    mountingCaptionSize,
  );
  final reserved = mountingCaptionGap + painter.height + 2;
  painter.dispose();
  return RectUnits(
    x: content.x,
    y: content.y,
    width: content.width,
    height: math.max(1, content.height - reserved),
  );
}

String mountingSurfaceCaption(MountingLayout layout, String language) =>
    translations(language).surfaceMm(
      localDecimal(layout.widthMm.toString(), language),
      localDecimal(layout.heightMm.toString(), language),
    );

class MountingAnnotation {
  const MountingAnnotation({
    required this.placementId,
    required this.text,
    required this.bounds,
    required this.textSize,
    required this.baseline,
    required this.rotated,
    this.clip,
    this.leaderStart,
    this.leaderEnd,
  });
  final String placementId, text;
  final Rect bounds;
  final Rect? clip;
  final Size textSize;
  final double baseline;
  final bool rotated;
  final Offset? leaderStart, leaderEnd;

  Offset get textOrigin => rotated ? bounds.bottomLeft : bounds.topLeft;
}

void paintMountingAnnotations(
  Canvas canvas,
  List<MountingAnnotation> annotations, {
  String? activePlacementId,
  Color ink = reportInk,
  Color paper = const Color(0xffffffff),
  Color muted = reportMuted,
}) {
  final leader =
      Paint()
        ..color = muted
        ..strokeWidth = .7;
  for (final a in annotations) {
    if (a.leaderStart != null) {
      canvas.drawLine(a.leaderStart!, a.leaderEnd!, leader);
    }
  }
  for (final a in annotations) {
    if (a.leaderStart != null) {
      canvas.drawRect(a.bounds.inflate(1), Paint()..color = paper);
    }
    canvas.save();
    if (a.clip case final area?) canvas.clipRect(area);
    canvas.translate(a.textOrigin.dx, a.textOrigin.dy);
    if (a.rotated) canvas.rotate(-math.pi / 2);
    final painter = reportTextPainter(a.text, mountingLabelSize, bold: true);
    painter.text = TextSpan(
      text: a.text,
      style: (painter.text! as TextSpan).style!.copyWith(
        decoration:
            a.placementId == activePlacementId
                ? TextDecoration.underline
                : null,
        color:
            a.placementId == activePlacementId ? const Color(0xff1976d2) : ink,
      ),
    );
    painter.layout();
    painter.paint(canvas, Offset.zero);
    painter.dispose();
    canvas.restore();
  }
}
