// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import 'export_fonts.dart';

final drawingLineBreak = RegExp(r'\r\n|[\r\n\u2028\u2029]');

class DrawingTextPainter extends TextPainter {
  factory DrawingTextPainter(String text, TextStyle style) {
    final clusters =
        _plain.hasMatch(text)
            ? null
            : printClusters(text.replaceAll(drawingLineBreak, '\n')).toList();
    return DrawingTextPainter._(
      clusters,
      TextSpan(
        text: clusters?.map((c) => c.base).join() ?? text,
        style: style.copyWith(
          fontFamily: 'NotoSans',
          fontFamilyFallback: ExportFonts.fallback,
          fontFeatures: ExportFonts.features,
        ),
      ),
    );
  }

  DrawingTextPainter._(this._clusters, TextSpan span)
    : super(text: span, textDirection: TextDirection.ltr);

  static final _plain = RegExp(r'^[\x20-\x7e]*$');
  final List<PrintCluster>? _clusters;

  String sourceFor(TextRange range) {
    final clusters = _clusters;
    if (clusters == null) return range.textInside((text! as TextSpan).text!);
    final result = StringBuffer();
    var index = 0;
    for (final cluster in clusters) {
      if (index >= range.end) break;
      if (index >= range.start) result.write(cluster.source);
      index += cluster.base.length;
    }
    return result.toString();
  }

  @override
  void paint(Canvas canvas, Offset offset) {
    super.paint(canvas, offset);
    final clusters = _clusters;
    final fonts = ExportFonts.loaded;
    if (clusters == null || fonts == null) return;
    final style = (text! as TextSpan).style!;
    final size = style.fontSize!;
    final bold = style.fontWeight == FontWeight.w600;
    late final ink = Paint()..color = style.color!;
    late final lines = computeLineMetrics();
    var index = 0;
    for (final cluster in clusters) {
      final start = index;
      index += cluster.base.length;
      if (!cluster.composite) continue;
      final boxes = getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: index),
      );
      if (boxes.isEmpty) continue;
      final box = boxes.first;
      final middle = (box.top + box.bottom) / 2;
      final line = lines.firstWhere(
        (line) => middle < line.baseline + line.descent,
        orElse: () => lines.last,
      );
      final origin = offset + Offset(box.left, line.baseline);
      for (final mark in fonts.marks(cluster, bold)) {
        final at = origin + mark.offset * size;
        final scale = size / mark.face.font.unitsPerEm;
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.scale(scale, -scale);
        canvas.drawPath(mark.face.markPath(mark.glyph), ink);
        canvas.restore();
      }
    }
  }
}
