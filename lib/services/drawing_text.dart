// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/print_layout.dart' show PrintedRun;
import 'package:flutter/painting.dart';

import 'export_fonts.dart';

typedef PositionedCluster = ({PrintCluster cluster, Offset origin});

class DrawingTextPainter extends TextPainter {
  factory DrawingTextPainter(String text, TextStyle style) {
    final clusters =
        _plain.hasMatch(text) ? null : printClusters(text).toList();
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

  late final _positions = _clusterOrigins().toList(growable: false);
  late final _marks =
      _clusters?.any((c) => c.composite) == true
          ? _positions.where((c) => c.cluster.composite).toList(growable: false)
          : const <PositionedCluster>[];

  Iterable<PositionedCluster> _clusterOrigins() sync* {
    final clusters = _clusters ?? printClusters((text! as TextSpan).text!);
    late final lines = computeLineMetrics();
    late final leading =
        computeDistanceToActualBaseline(TextBaseline.alphabetic) -
        lines.first.baseline;
    var index = 0, row = 0;
    for (final cluster in clusters) {
      final start = index;
      index += cluster.base.length;
      if (cluster.base == '\n') {
        row++;
        continue;
      }
      final boxes = getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: index),
      );
      if (boxes.isEmpty) continue;
      yield (
        cluster: cluster,
        origin: Offset(boxes.first.left, lines[row].baseline + leading),
      );
    }
  }

  @override
  void paint(Canvas canvas, Offset offset) {
    super.paint(canvas, offset);
    final fonts = ExportFonts.loaded;
    if (_clusters == null || fonts == null) return;
    final style = (text! as TextSpan).style!;
    final size = style.fontSize!;
    final bold = style.fontWeight == FontWeight.w600;
    late final ink = Paint()..color = style.color!;
    for (final (:cluster, :origin) in _marks) {
      for (final mark in fonts.marks(cluster, bold)) {
        final at = offset + origin + mark.offset * size;
        final scale = size / mark.face.font.unitsPerEm;
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.scale(scale, -scale);
        canvas.drawPath(mark.face.canvasPath(mark.glyph), ink);
        canvas.restore();
      }
    }
  }
}

class GraphicTextLayout {
  factory GraphicTextLayout(DrawingElement element, {Color? color}) {
    final cached = _layouts[element];
    if (cached != null &&
        cached._fonts == ExportFonts.loaded &&
        (color == null || cached._color == color)) {
      return cached;
    }
    cached?._painter.dispose();
    return _layouts[element] = GraphicTextLayout._(
      element,
      printSource(element.text),
      color ?? const Color(0xff000000),
    );
  }

  GraphicTextLayout._(DrawingElement element, this.source, this._color)
    : _painter = DrawingTextPainter(
        source,
        TextStyle(
          fontSize: element.fontSize,
          fontWeight: element.bold ? FontWeight.w600 : FontWeight.w400,
          color: _color,
          height: 1,
          leadingDistribution: TextLeadingDistribution.proportional,
        ),
      )..layout() {
    scale = Offset(
      width > 0 ? element.width / width : 1,
      _painter.height > 0 ? element.height / _painter.height : 1,
    );
  }

  static final _layouts = Expando<GraphicTextLayout>();
  final String source;
  final _fonts = ExportFonts.loaded;
  final DrawingTextPainter _painter;
  final Color _color;
  late final Offset scale;
  double get width => _painter.width;
  double get height => _painter.height;
  late final double baseline = _painter.computeDistanceToActualBaseline(
    TextBaseline.alphabetic,
  );
  List<PositionedCluster> get clusters => _painter._positions;

  void paint(Canvas canvas) {
    canvas.scale(scale.dx, scale.dy);
    _painter.paint(canvas, Offset.zero);
  }
}

void paintPrintedRun(
  Canvas canvas,
  PrintedRun run,
  Offset baseline,
  Color color, {
  bool underline = false,
}) {
  final fonts = ExportFonts.loaded;
  if (fonts == null) {
    final painter = DrawingTextPainter(
      run.source,
      TextStyle(
        fontSize: run.size,
        fontWeight: run.bold ? FontWeight.w600 : FontWeight.w400,
        color: color,
      ),
    )..layout();
    painter.paint(
      canvas,
      baseline -
          Offset(
            0,
            painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
          ),
    );
    painter.dispose();
  } else {
    final ink = Paint()..color = color;
    void glyph(int code, Offset at) {
      final face = fonts.face(code, run.bold);
      final id = face.font.charToGlyphIndexMap[code]!;
      if (face.font.glyphSizes[id] == 0) return;
      final scale = run.glyphSize / face.font.unitsPerEm;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.scale(scale, -scale);
      canvas.drawPath(face.canvasPath(id), ink);
      canvas.restore();
    }

    for (final (:cluster, :x) in run.clusters) {
      final origin = baseline + Offset(x, 0);
      glyph(cluster.base.runes.first, origin);
      if (!cluster.composite) continue;
      for (final mark in fonts.marks(cluster, run.bold)) {
        glyph(mark.code, origin + mark.offset * run.glyphSize);
      }
    }
  }
  if (underline) {
    final start = baseline + Offset(0, run.size * .1);
    canvas.drawLine(
      start,
      start + Offset(run.width, 0),
      Paint()
        ..color = color
        ..strokeWidth = run.size * .05,
    );
  }
}
