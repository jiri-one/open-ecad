// SPDX-License-Identifier: GPL-3.0-or-later
part of 'graphics.dart';

enum DrawingShape {
  line,
  rectangle,
  ellipse,
  circle,
  arc,
  sector,
  polyline,
  polygon,
  spline,
  closedSpline,
  horizontalDimension,
  verticalDimension,
  alignedDimension;

  bool get acceptsArrows => !isClosed && !isDimension;
  bool get isDimension =>
      this == horizontalDimension ||
      this == verticalDimension ||
      this == alignedDimension;
  bool get isCurve => this == spline || this == closedSpline;
  bool get isArc => this == arc || this == sector;
  bool get isFrame => this == rectangle || this == ellipse;
  bool get isChain => this == polyline || this == polygon || isCurve;
  bool get isClosed =>
      this == polygon ||
      this == closedSpline ||
      isFrame ||
      this == circle ||
      this == sector;
  int get minimumPoints =>
      isArc || isDimension || this == polygon || this == closedSpline ? 3 : 2;
}

typedef DrawingBounds = ({Vec2 min, Vec2 max});

DrawingBounds pathBounds(Iterable<PathSegment> path, {double rotation = 0}) {
  var left = double.infinity, top = double.infinity;
  var right = double.negativeInfinity, bottom = double.negativeInfinity;
  void add(Vec2 p) {
    left = math.min(left, p.x);
    top = math.min(top, p.y);
    right = math.max(right, p.x);
    bottom = math.max(bottom, p.y);
  }

  var start = Vec2.zero, p = Vec2.zero;
  for (final segment in path) {
    switch (segment.verb) {
      case PathVerb.moveTo:
        start = p = segment.points.single.rotated(rotation);
      case PathVerb.lineTo:
        add(p);
        add(p = segment.points.single.rotated(rotation));
      case PathVerb.close:
        add(p);
        add(p = start);
      case PathVerb.cubicTo:
        final b = segment.points[0].rotated(rotation);
        final c = segment.points[1].rotated(rotation);
        final d = segment.points[2].rotated(rotation);
        add(p);
        add(d);
        // Only roots of the derivative inside the segment can extend its bounds.
        void sample(double t) {
          if (t <= 0 || t >= 1) return;
          final s = 1 - t;
          add(
            p * (s * s * s) +
                b * (3 * s * s * t) +
                c * (3 * s * t * t) +
                d * (t * t * t),
          );
        }
        void extrema(double a, double b, double c, double d) {
          final q = d - a + 3 * (b - c);
          final r = 2 * (a - 2 * b + c);
          final s = b - a;
          if (q == 0) {
            if (r != 0) sample(-s / r);
            return;
          }
          final disc = r * r - 4 * q * s;
          if (disc < 0) return;
          final root = math.sqrt(disc);
          final u = -.5 * (r + (r < 0 ? -root : root));
          sample(u / q);
          if (u != 0) sample(s / u);
        }
        extrema(p.x, b.x, c.x, d.x);
        extrema(p.y, b.y, c.y, d.y);
        p = d;
    }
  }
  if (!left.isFinite) return (min: p, max: p);
  return (min: Vec2(left, top), max: Vec2(right, bottom));
}

PathSegment _move(Vec2 p) => PathSegment(verb: PathVerb.moveTo, points: [p]);
PathSegment _line(Vec2 p) => PathSegment(verb: PathVerb.lineTo, points: [p]);
PathSegment _cubic(Vec2 a, Vec2 b, Vec2 end) =>
    PathSegment(verb: PathVerb.cubicTo, points: [a, b, end]);
final _close = PathSegment(verb: PathVerb.close);

class DrawingGeometry {
  DrawingGeometry(
    this.shape,
    List<Vec2> points, {
    this.scale = 1,
    this.unit = '',
    this.precision = 1,
    this.label = '',
    this.clockwise = false,
    this.startArrow = DrawingArrow.none,
    this.endArrow = DrawingArrow.none,
  }) : points = List.unmodifiable(points) {
    if ((!shape.acceptsArrows &&
            (startArrow != DrawingArrow.none ||
                endArrow != DrawingArrow.none)) ||
        points.length < shape.minimumPoints ||
        shape.isArc && !validArc(points.first, points[1], points[2]) ||
        !shape.isChain && points.length != shape.minimumPoints ||
        points.length >
            ProjectLimits.maxPathSegments - (shape.isClosed ? 2 : 0) ||
        points.any(
          (p) =>
              !(p.x.abs() <= ProjectLimits.maxCoordinate &&
                  p.y.abs() <= ProjectLimits.maxCoordinate),
        ) ||
        !scale.isFinite ||
        scale <= 0 ||
        scale > ProjectLimits.maxCoordinate ||
        precision < 0 ||
        precision > 6 ||
        unit.length > 32 ||
        label.length > 256 ||
        RegExp(r'[\x00\r\n]').hasMatch(unit + label)) {
      throw const EcadException(
        Msg.drawingPathContainsInvalidPointsOrVerb,
        code: 'invalid_geometry',
      );
    }
  }

  static bool validArc(Vec2 center, Vec2 start, Vec2 end) {
    final a = start - center, b = end - center;
    if (a == Vec2.zero || b == Vec2.zero) return false;
    // Rotation and translation can introduce roundoff on the same ray.
    return a.x * b.x + a.y * b.y < 0 ||
        (a.x * b.y - a.y * b.x).abs() > 1e-12 * a.length * b.length;
  }

  final DrawingShape shape;
  final List<Vec2> points;
  final bool clockwise;
  final DrawingArrow startArrow, endArrow;
  final double scale;
  final String unit;
  final int precision;
  final String label;
  late final List<PathSegment> path = List.unmodifiable(_segments());

  DrawingGeometry copyWith({
    DrawingShape? shape,
    List<Vec2>? points,
    bool? clockwise,
    DrawingArrow? startArrow,
    DrawingArrow? endArrow,
    double? scale,
    String? unit,
    int? precision,
    String? label,
  }) => DrawingGeometry(
    shape ?? this.shape,
    points ?? this.points,
    clockwise: clockwise ?? this.clockwise,
    startArrow: startArrow ?? this.startArrow,
    endArrow: endArrow ?? this.endArrow,
    scale: scale ?? this.scale,
    unit: unit ?? this.unit,
    precision: precision ?? this.precision,
    label: label ?? this.label,
  );

  DrawingGeometry map(Vec2 Function(Vec2) f) =>
      copyWith(points: points.map(f).toList());

  Map<String, Object?> toJson({JsonRecords records = encodeRecords}) => {
    'shape': shape.name,
    'points': records(points, (p) => p.toJson()),
    if (clockwise) 'clockwise': true,
    if (startArrow != DrawingArrow.none) 'startArrow': startArrow.name,
    if (endArrow != DrawingArrow.none) 'endArrow': endArrow.name,
    if (shape.isDimension) ...{
      'scale': scale,
      'unit': unit,
      'precision': precision,
      'label': label,
    },
  };

  factory DrawingGeometry.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaDrawingElement,
      allowed: const {
        'shape',
        'points',
        'clockwise',
        'startArrow',
        'endArrow',
        'scale',
        'unit',
        'precision',
        'label',
      },
    );
    final name = jsonString(map, 'shape', max: 32);
    final shape = DrawingShape.values.where((s) => s.name == name).firstOrNull;
    if (shape == null)
      throw EcadException(Msg.unknownDrawingKind(name), code: 'invalid_schema');
    DrawingArrow arrow(String key) {
      final value = jsonString(map, key, max: 12, fallback: 'none');
      return DrawingArrow.values.where((a) => a.name == value).firstOrNull ??
          (throw const EcadException(
            Msg.drawingPathContainsInvalidPointsOrVerb,
            code: 'invalid_schema',
          ));
    }

    return DrawingGeometry(
      shape,
      jsonList(
        map,
        'points',
        max: ProjectLimits.maxPathSegments,
      ).map(Vec2.fromJson).toList(),
      clockwise: jsonBool(map, 'clockwise', fallback: false),
      startArrow: arrow('startArrow'),
      endArrow: arrow('endArrow'),
      scale: jsonNumber(map, 'scale', fallback: 1),
      precision: jsonInteger(map, 'precision', fallback: 1, max: 6),
      unit: jsonString(map, 'unit', fallback: '', max: 32),
      label: jsonString(map, 'label', fallback: '', max: 256),
    );
  }

  ({Vec2 start, Vec2 end}) get dimensionLine {
    final [a, b, offset] = points;
    if (shape == DrawingShape.horizontalDimension)
      return (start: Vec2(a.x, offset.y), end: Vec2(b.x, offset.y));
    if (shape == DrawingShape.verticalDimension)
      return (start: Vec2(offset.x, a.y), end: Vec2(offset.x, b.y));
    final delta = b - a;
    final n = delta.length == 0 ? Vec2.zero : delta.rotated(90) / delta.length;
    final toOffset = offset - a;
    final shift = n * (toOffset.x * n.x + toOffset.y * n.y);
    return (start: a + shift, end: b + shift);
  }

  String dimensionText(String language) {
    if (label.isNotEmpty) return label;
    final line = dimensionLine;
    final value = (line.start.distanceTo(line.end) * scale).toStringAsFixed(
      precision,
    );
    final text = Languages.decimal(value, language);
    return unit.isEmpty ? text : '$text $unit';
  }

  Iterable<PathSegment> _segments() sync* {
    final a = points.first, b = points[1];
    if (shape.isDimension) {
      final line = dimensionLine;
      yield _move(a);
      yield _line(line.start);
      yield _line(line.end);
      yield _line(b);
      final delta = line.end - line.start;
      final arrow = delta * (delta.length > 24 ? 6 / delta.length : .25);
      for (final side in [-1, 1]) {
        yield _move(line.start);
        yield _line(line.start + arrow.rotated(side * 22.0));
        yield _move(line.end);
        yield _line(line.end - arrow.rotated(side * 22.0));
      }
    } else if (shape == DrawingShape.rectangle) {
      yield _move(a);
      yield _line(Vec2(b.x, a.y));
      yield _line(b);
      yield _line(Vec2(a.x, b.y));
      yield _close;
    } else if (shape == DrawingShape.circle ||
        shape == DrawingShape.ellipse ||
        shape.isArc) {
      final ellipse = shape == DrawingShape.ellipse;
      final center = ellipse ? (a + b) / 2 : a;
      final rx = ellipse ? (b.x - a.x).abs() / 2 : a.distanceTo(b);
      final ry = ellipse ? (b.y - a.y).abs() / 2 : rx;
      double angle(Vec2 p) => math.atan2(p.y - a.y, p.x - a.x);
      final start = shape.isArc ? angle(b) : 0.0;
      final sign = clockwise ? 1.0 : -1.0;
      const turn = 2 * math.pi;
      final sweep =
          shape.isArc ? ((angle(points.last) - start) * sign) % turn : turn;
      final n = math.max(1, (sweep / (math.pi / 2)).ceil());
      final step = sign * sweep / n;
      final k = (4 / 3) * math.tan(step / 4);
      Vec2 at(double t) => center + Vec2(rx * math.cos(t), ry * math.sin(t));
      Vec2 tangent(double t) => Vec2(-rx * math.sin(t), ry * math.cos(t)) * k;
      yield _move(at(start));
      for (var i = 0; i < n; i++) {
        final t = start + i * step, u = start + (i + 1) * step;
        yield _cubic(at(t) + tangent(t), at(u) - tangent(u), at(u));
      }
      if (shape == DrawingShape.sector) yield _line(center);
      if (shape.isClosed) yield _close;
    } else {
      yield _move(a);
      final count = points.length;
      Vec2 point(int i) =>
          points[shape.isClosed ? i % count : i.clamp(0, count - 1)];
      for (
        var i = 0;
        i < count - 1 || shape == DrawingShape.closedSpline && i < count;
        i++
      ) {
        final p = point(i), q = point(i + 1);
        if (!shape.isCurve || p == q) {
          yield _line(q);
        } else {
          yield _cubic(
            p + (q - point(i - 1)) / 6,
            q - (point(i + 2) - p) / 6,
            q,
          );
        }
      }
      if (shape.isClosed) yield _close;
    }
  }
}

DrawingElement drawingFromPoints(String id, DrawingGeometry geometry) =>
    DrawingElement(
      id: id,
      kind: DrawingKind.path,
      position: Vec2.zero,
      width: 0,
      height: 0,
      stroke: '#17212B',
      geometry: geometry,
    ).reshaped(geometry);

extension ShapeEditing on DrawingElement {
  Vec2 toSheet(Vec2 point) => position + point.rotated(rotation);

  DrawingElement reshaped(DrawingGeometry next) {
    final bounds = pathBounds(next.path);
    final size = bounds.max - bounds.min;
    return copyWith(
      position: toSheet(bounds.min),
      width: size.x,
      height: size.y,
      geometry:
          bounds.min == Vec2.zero ? next : next.map((p) => p - bounds.min),
    );
  }

  DrawingElement? dimensionLabel(String language) {
    final g = geometry;
    if (g == null || !g.shape.isDimension) return null;
    final line = g.dimensionLine;
    final delta = line.end - line.start;
    final angle = math.atan2(delta.y, delta.x) * 180 / math.pi;
    final orientation = (angle + 90) % 180 - 90;
    final caption = g.dimensionText(language);
    final w = math.max(1, caption.runes.length) * fontSize * .6;
    final h = fontSize * 1.25;
    final origin =
        (line.start + line.end) / 2 + Vec2(-w / 2, -h - 2).rotated(orientation);
    return DrawingElement(
      id: id,
      kind: DrawingKind.text,
      position: toSheet(origin),
      width: w,
      height: h,
      rotation: rotation + orientation,
      text: caption,
      fontSize: fontSize,
      bold: bold,
      fill: stroke,
      opacity: opacity,
    );
  }
}
