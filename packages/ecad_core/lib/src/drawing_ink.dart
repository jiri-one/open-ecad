// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'graphics.dart';
import 'model.dart';
import 'print_geometry.dart';

enum _Cap { butt, round, square }

enum _Join { miter, round, bevel }

final class DrawingInk {
  DrawingInk(
    this.element, {
    String? language,
    double minimumStroke = 0,
    bool includeText = true,
  }) {
    final appearance = element.presentation(language ?? Languages.current);
    final body = appearance.body;
    _ink =
        element.kind == DrawingKind.path
            ? _PathInk(
              body.strokeWidth >= minimumStroke
                  ? body
                  : body.copyWith(strokeWidth: minimumStroke),
            )
            : null;
    decorations =
        appearance.decorations.isEmpty
            ? const []
            : List.unmodifiable(
              appearance.decorations
                  .where((d) => includeText || d.kind != DrawingKind.text)
                  .map(
                    (d) => DrawingInk(
                      d,
                      language: language,
                      minimumStroke: minimumStroke,
                    ),
                  ),
            );
  }

  final DrawingElement element;
  late final _PathInk? _ink;
  late final List<DrawingInk> decorations;
  List<PathSegment>? get path => _ink?.element.path;
  bool near(Vec2 point, double tolerance) => _ink!.near(point, tolerance);
  bool crosses(LayoutRect area) => _ink!.crosses(area);

  late final _extents = _measure();
  LayoutRect get bounds => _extents.bounds;
  LayoutRect get inkBounds => _extents.ink;

  Iterable<LayoutRect> get inkAreas sync* {
    if (element.opacity == 0 ||
        element.kind == DrawingKind.text && element.text.trim().isEmpty) {
      return;
    }
    final ink = _ink;
    if (ink == null || element.fill != null) {
      yield inkBounds;
      return;
    }
    // The inside of an unfilled frame is still usable.
    yield* ink.areas;
    for (final part in decorations) {
      yield* part.inkAreas;
    }
  }

  ({LayoutRect bounds, LayoutRect ink}) _measure() {
    final LayoutRect worldBounds;
    if (path == null) {
      worldBounds = DrawingInk.worldBounds(element);
    } else {
      final box = pathBounds(_ink!.element.path, rotation: element.rotation);
      final origin = element.position;
      worldBounds = LayoutRect.fromLTRB(
        box.min.x,
        box.min.y,
        box.max.x,
        box.max.y,
      ).shift(origin);
    }
    var ink = _ink?.bounds ?? worldBounds;
    if (element.fill != null || element.strokeWidth == 0) {
      ink = ink.expandToInclude(worldBounds);
    }
    var extent = worldBounds.expandToInclude(ink).inflate(.5);
    for (final part in decorations) {
      extent = extent.expandToInclude(part.bounds);
      ink = ink.expandToInclude(part.inkBounds);
    }
    return (bounds: extent, ink: ink);
  }

  bool get hasInk =>
      decorations.isNotEmpty ||
      _ink == null ||
      _ink.hasLength ||
      _ink.bounds != null;

  static LayoutRect worldBounds(DrawingElement element, [LayoutRect? hull]) {
    final angle = element.rotation * math.pi / 180;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    Vec2 transform(double x, double y) => Vec2(
      element.position.x + x * cosine - y * sine,
      element.position.y + x * sine + y * cosine,
    );
    final local =
        hull ?? LayoutRect.fromLTWH(0, 0, element.width, element.height);
    final corners = [
      transform(local.left, local.top),
      transform(local.right, local.top),
      transform(local.left, local.bottom),
      transform(local.right, local.bottom),
    ];
    var result = LayoutRect.fromPoints(corners.first, corners.last);
    for (final corner in corners) {
      result = result.expandToInclude(LayoutRect.fromPoints(corner, corner));
    }
    return result;
  }
}

double _cross(Vec2 a, Vec2 b) => a.x * b.y - a.y * b.x;

class _PathInk {
  _PathInk(this.element);

  final DrawingElement element;
  final _pieces = <_Piece>[];
  late final LayoutRect? bounds = _build();

  Iterable<LayoutRect> get areas sync* {
    if (bounds == null) return;
    for (final piece in _pieces) {
      yield* piece.areas(piece.bounds);
    }
  }

  bool get hasLength {
    var start = Vec2.zero;
    for (final segment in element.path) {
      if (segment.verb == PathVerb.moveTo) {
        start = segment.points.single;
      } else if (segment.points.any((p) => p != start)) {
        return true;
      }
    }
    return false;
  }

  bool crosses(LayoutRect area) => _query(area, null, 0);
  bool near(Vec2 point, double tolerance) => _query(
    LayoutRect.fromCircle(center: point, radius: tolerance),
    point,
    tolerance,
  );

  bool _query(LayoutRect area, Vec2? point, double tolerance) {
    if (bounds == null || !touches(bounds!, area)) return false;
    for (final piece in _pieces) {
      if (!touches(piece.bounds, area)) continue;
      if (point == null ? piece.crosses(area) : piece.near(point, tolerance)) {
        return true;
      }
    }
    return false;
  }

  LayoutRect? _build() {
    final radius = element.strokeWidth / 2;
    final cap = _Cap.values[element.lineCap];
    final join = _Join.values[element.lineJoin];
    final stroke = element.stroke != null;
    final fill = element.fill != null;
    var start = Vec2.zero, current = Vec2.zero;
    Vec2? firstNormal, previousNormal;
    var hasSegment = false;

    Vec2 world(Vec2 p) {
      return element.position + p.rotated(element.rotation);
    }

    Vec2 normal(Vec2 direction) =>
        direction == Vec2.zero
            ? Vec2.zero
            : Vec2(-direction.y, direction.x) * (radius / direction.length);

    final left = <Vec2>[], right = <Vec2>[];

    void strip(Vec2 end, Vec2 n0, Vec2 n1) {
      if (current != end) {
        if (stroke && radius > 0) {
          if (previousNormal case final previous?) {
            if (previous != n0) _join(current, previous, n0, radius, join);
          }
          firstNormal ??= n0;
          previousNormal = n1;
          if (left.isEmpty) {
            left.add(current - n0);
            right.add(current + n0);
          }
          left.add(end - n1);
          right.add(end + n1);
        } else if (fill || stroke) {
          _pieces.add(_Edge(current, end, stroke));
        }
      }
      current = end;
    }

    void flush() {
      if (left.isEmpty) return;
      // A tight bend can fold the inside edge back across the stroke.
      _pieces.add(_Polygon([...left, ...right.reversed]));
      left.clear();
      right.clear();
    }

    void line(Vec2 end) {
      final n = normal(end - current);
      strip(end, n, n);
      flush();
    }

    void cubic(Vec2 a, Vec2 b, Vec2 c, Vec2 d, Vec2 n0, Vec2 n1, int depth) {
      // A flat centreline alone does not bound the error of a wide stroke at a tight turn.
      if (depth >= 12 ||
          ((n0 - n1).lengthSquared <= .8 * radius &&
              distanceToSegment(b, a, d) <= .1 &&
              distanceToSegment(c, a, d) <= .1)) {
        strip(d, n0, n1);
        return;
      }
      final ab = (a + b) / 2, bc = (b + c) / 2, cd = (c + d) / 2;
      final abc = (ab + bc) / 2, bcd = (bc + cd) / 2;
      final mid = (abc + bcd) / 2;
      final n = normal(bcd == abc ? d - a : bcd - abc);
      cubic(a, ab, abc, mid, n0, n, depth + 1);
      // Separate bounds keep the empty centre of a curved path cheap to reject.
      if (depth == 0) flush();
      cubic(mid, bcd, cd, d, n, n1, depth + 1);
    }

    void finish({bool closed = false}) {
      if (!hasSegment) return;
      if (closed) {
        line(start);
      } else if (fill && start != current) {
        // Flutter closes the fill but leaves the two ends of the stroke free.
        _pieces.add(_Edge(current, start, false));
      }
      final first = firstNormal, last = previousNormal;
      if (first != null && last != null) {
        if (closed) {
          _join(start, last, first, radius, join);
        } else {
          _cap(start, first, cap, radius);
          _cap(current, -last, cap, radius);
        }
      } else if (stroke && radius > 0 && !closed) {
        if (cap == _Cap.round) {
          _pieces.add(_Sector(start, radius));
        } else if (cap == _Cap.square) {
          final x = const Vec2(1, 0).rotated(element.rotation) * radius;
          final u = Vec2(x.x, x.y), v = Vec2(-x.y, x.x);
          _pieces.add(
            _Polygon([
              start - u - v,
              start + u - v,
              start + u + v,
              start - u + v,
            ]),
          );
        }
      }
      firstNormal = previousNormal = null;
      hasSegment = false;
    }

    for (final segment in element.path) {
      switch (segment.verb) {
        case PathVerb.moveTo:
          finish();
          start = current = world(segment.points.single);
        case PathVerb.lineTo:
          hasSegment = true;
          line(world(segment.points.single));
        case PathVerb.cubicTo:
          hasSegment = true;
          final a = current,
              b = world(segment.points[0]),
              c = world(segment.points[1]),
              d = world(segment.points[2]);
          final n0 = normal(
            b != a
                ? b - a
                : c != a
                ? c - a
                : d - a,
          );
          final n1 = normal(
            d != c
                ? d - c
                : d != b
                ? d - b
                : d - a,
          );
          cubic(a, b, c, d, n0, n1, 0);
          flush();
        case PathVerb.close:
          finish(closed: true);
      }
    }
    finish();
    return _pieces.isEmpty
        ? null
        : _pieces.map((p) => p.bounds).reduce((a, b) => a.expandToInclude(b));
  }

  void _cap(Vec2 p, Vec2 n, _Cap cap, double radius) {
    if (cap == _Cap.round) {
      _pieces.add(_Sector(p, radius, n, -n));
    } else if (cap == _Cap.square) {
      final end = p + Vec2(-n.y, n.x);
      _pieces.add(_Polygon([p - n, end - n, end + n, p + n]));
    }
  }

  void _join(Vec2 p, Vec2 a, Vec2 b, double radius, _Join join) {
    final turn = _cross(a, b);
    if (turn == 0) {
      if (a == -b && join == _Join.round) {
        _pieces.add(_Sector(p, radius, -a, a));
      }
      return;
    }
    if (turn > 0) {
      a = -a;
      b = -b;
    }
    if (join == _Join.round) {
      _pieces.add(
        turn > 0 ? _Sector(p, radius, a, b) : _Sector(p, radius, b, a),
      );
      return;
    }
    if (join == _Join.miter) {
      final bisector = a + b;
      final dot = bisector.x * a.x + bisector.y * a.y;
      if (dot > 0) {
        final tip = bisector * (radius * radius / dot);
        // Flutter's default miter limit is four times the half-width.
        if (tip.lengthSquared <= 16 * radius * radius) {
          _pieces.add(_Polygon([p, p + a, p + tip, p + b]));
          return;
        }
      }
    }
    _pieces.add(_Polygon([p, p + a, p + b]));
  }
}

sealed class _Piece {
  LayoutRect get bounds;
  bool crosses(LayoutRect area);
  bool near(Vec2 p, double tolerance);

  Iterable<LayoutRect> areas(LayoutRect box, [int depth = 0]) sync* {
    // A diagonal stroke can span the whole sheet.
    if (box.shortestSide <= 24 || depth == 5) {
      yield box;
      return;
    }
    for (final corner in [
      box.topLeft,
      box.topRight,
      box.bottomLeft,
      box.bottomRight,
    ]) {
      final part = LayoutRect.fromPoints(corner, box.center);
      if (crosses(part)) yield* areas(part, depth + 1);
    }
  }
}

class _Edge extends _Piece {
  _Edge(this.a, this.b, this.stroke) : bounds = LayoutRect.fromPoints(a, b);
  final Vec2 a, b;
  final bool stroke;
  @override
  final LayoutRect bounds;
  @override
  bool crosses(LayoutRect area) => segmentIntersects(a, b, area);
  @override
  bool near(Vec2 p, double tolerance) =>
      stroke && distanceToSegment(p, a, b) <= tolerance;
}

class _Polygon extends _Piece {
  _Polygon(this.points);
  final List<Vec2> points;
  @override
  late final LayoutRect bounds = _bounds();

  LayoutRect _bounds() {
    var left = points.first.x, right = left, top = points.first.y, bottom = top;
    for (final p in points) {
      left = math.min(left, p.x);
      right = math.max(right, p.x);
      top = math.min(top, p.y);
      bottom = math.max(bottom, p.y);
    }
    return LayoutRect.fromLTRB(left, top, right, bottom);
  }

  @override
  bool crosses(LayoutRect area) => _test(area.center, area, 0);
  @override
  bool near(Vec2 p, double tolerance) => _test(p, null, tolerance);

  bool _test(Vec2 p, LayoutRect? area, double tolerance) {
    var a = points.last;
    var inside = false;
    for (final b in points) {
      if (area == null
          ? distanceToSegment(p, a, b) <= tolerance
          : segmentIntersects(a, b, area)) {
        return true;
      }
      if ((a.y > p.y) != (b.y > p.y) &&
          p.x < a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y)) {
        inside = !inside;
      }
      a = b;
    }
    return inside;
  }
}

class _Sector extends _Piece {
  _Sector(
    this.center,
    this.radius, [
    this.from = Vec2.zero,
    this.to = Vec2.zero,
  ]);
  final Vec2 center, from, to;
  final double radius;
  @override
  late final LayoutRect bounds = _bounds();
  bool _within(Vec2 d) => _cross(from, d) >= 0 && _cross(d, to) >= 0;
  LayoutRect _bounds() {
    var box = LayoutRect.fromPoints(center + from, center + to);
    for (final d in [
      Vec2.zero,
      Vec2(radius, 0),
      Vec2(-radius, 0),
      Vec2(0, radius),
      Vec2(0, -radius),
    ]) {
      if (_within(d))
        box = box.expandToInclude((center + d) & const LayoutSize(0, 0));
    }
    return box;
  }

  @override
  bool near(Vec2 p, double tolerance) {
    final d = p - center;
    if (_within(d)) {
      return d.lengthSquared <= (radius + tolerance) * (radius + tolerance);
    }
    return distanceToSegment(p, center, center + from) <= tolerance ||
        distanceToSegment(p, center, center + to) <= tolerance;
  }

  @override
  bool crosses(LayoutRect area) {
    final nearest = Vec2(
      center.x.clamp(area.left, area.right),
      center.y.clamp(area.top, area.bottom),
    );
    return near(nearest, 0) ||
        segmentIntersects(center, center + from, area) ||
        segmentIntersects(center, center + to, area);
  }
}
