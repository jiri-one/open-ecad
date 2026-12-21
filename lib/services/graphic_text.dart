// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/widgets.dart';

import 'export_fonts.dart';

class TextMeasure {
  const TextMeasure(this.width, this.lineHeight, this.ascent);
  final double width;
  final double lineHeight;
  final double ascent;
}

TextMeasure measureGraphicText(String text, bool bold, double size) {
  final painter = TextPainter(
    text: TextSpan(
      text: text.isEmpty ? ' ' : text,
      style: TextStyle(
        fontFamily: 'NotoSans',
        fontFeatures: printFeatures,
        fontSize: size,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        height: 1,
        leadingDistribution: TextLeadingDistribution.proportional,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final result = TextMeasure(
    text.isEmpty ? 0 : painter.width,
    painter.height,
    painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
  );
  painter.dispose();
  return result;
}

typedef GraphicTextRow =
    ({String text, double left, double baseline, double width, Rect bounds});

extension PrintedTextRow on GraphicTextRow {
  double stretch(DrawingElement element) {
    final advance = PrintRun(text, element.bold, element.fontSize).width;
    return advance == 0 ? 1 : width / advance;
  }
}

class GraphicTextLayout {
  GraphicTextLayout(
    DrawingElement element, {
    TextMeasure Function(String, bool, double) measure = measureGraphicText,
  }) {
    TextMeasure metrics(String s) => measure(s, element.bold, element.fontSize);
    final lines = element.text.split('\n');
    final sizes = lines.map(metrics).toList();
    final width = sizes.fold<double>(0, (max, s) => math.max(max, s.width));
    final height = sizes.first.lineHeight;
    if (width <= 0 || height <= 0) return;
    scaleX = element.width / width;
    scaleY = element.height / (height * lines.length);
    final matrix =
        Matrix4.identity()
          ..translateByDouble(element.position.x, element.position.y, 0, 1)
          ..rotateZ(element.rotation * math.pi / 180)
          ..scaleByDouble(scaleX, scaleY, 1, 1);
    for (final (i, line) in lines.indexed) {
      final text = line.trim();
      if (text.isEmpty) continue;
      // The PDF parser trims indentation, so preserve it as a measured offset.
      final leading = line.substring(0, line.length - line.trimLeft().length);
      final x = leading.isEmpty ? 0.0 : metrics(leading).width;
      final size = text == line ? sizes[i] : metrics(text);
      rows.add((
        text: text,
        left: x,
        baseline: sizes[i].ascent + i * height,
        width: size.width,
        bounds: MatrixUtils.transformRect(
          matrix,
          Rect.fromLTWH(x, i * height, size.width, height),
        ),
      ));
    }
  }

  final rows = <GraphicTextRow>[];
  late final double scaleX, scaleY;
}
