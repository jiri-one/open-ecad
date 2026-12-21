// SPDX-License-Identifier: GPL-3.0-or-later
part of 'drawing_graphics.dart';

double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

class _PathInk {
  _PathInk(this.element);

  final DrawingElement element;
  final _pieces = <_Piece>[];
  late final Rect? bounds = _build();

  Iterable<Rect> get areas sync* {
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

  bool crosses(Rect area) => _query(area, null, 0);
  bool near(Offset point, double tolerance) => _query(
    Rect.fromCircle(center: point, radius: tolerance),
    point,
    tolerance,
  );

  bool _query(Rect area, Offset? point, double tolerance) {
    if (bounds == null || !touches(bounds!, area)) return false;
    for (final piece in _pieces) {
      if (!touches(piece.bounds, area)) continue;
      if (point == null ? piece.crosses(area) : piece.near(point, tolerance)) {
        return true;
      }
    }
    return false;
  }

  Rect? _build() {
    final radius = element.strokeWidth / 2;
    final cap = StrokeCap.values[element.lineCap];
    final join = StrokeJoin.values[element.lineJoin];
    final stroke = element.stroke != null;
    final fill = element.fill != null;
    var start = Offset.zero, current = Offset.zero;
    Offset? firstNormal, previousNormal;
    var hasSegment = false;

    Offset world(Vec2 p) {
      final v = element.position + p.rotated(element.rotation);
      return Offset(v.x, v.y);
    }

    Offset normal(Offset direction) =>
        direction == Offset.zero
            ? Offset.zero
            : Offset(-direction.dy, direction.dx) *
                (radius / direction.distance);

    final left = <Offset>[], right = <Offset>[];

    void strip(Offset end, Offset n0, Offset n1) {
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

    void line(Offset end) {
      final n = normal(end - current);
      strip(end, n, n);
      flush();
    }

    void cubic(
      Offset a,
      Offset b,
      Offset c,
      Offset d,
      Offset n0,
      Offset n1,
      int depth,
    ) {
      // A flat centreline alone does not bound the error of a wide stroke at a tight turn.
      if (depth >= 12 ||
          ((n0 - n1).distanceSquared <= .8 * radius &&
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
        if (cap == StrokeCap.round) {
          _pieces.add(_Sector(start, radius));
        } else if (cap == StrokeCap.square) {
          final x = const Vec2(1, 0).rotated(element.rotation) * radius;
          final u = Offset(x.x, x.y), v = Offset(-x.y, x.x);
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

  void _cap(Offset p, Offset n, StrokeCap cap, double radius) {
    if (cap == StrokeCap.round) {
      _pieces.add(_Sector(p, radius, n, -n));
    } else if (cap == StrokeCap.square) {
      final end = p + Offset(-n.dy, n.dx);
      _pieces.add(_Polygon([p - n, end - n, end + n, p + n]));
    }
  }

  void _join(Offset p, Offset a, Offset b, double radius, StrokeJoin join) {
    final turn = _cross(a, b);
    if (turn == 0) {
      if (a == -b && join == StrokeJoin.round) {
        _pieces.add(_Sector(p, radius, -a, a));
      }
      return;
    }
    if (turn > 0) {
      a = -a;
      b = -b;
    }
    if (join == StrokeJoin.round) {
      _pieces.add(
        turn > 0 ? _Sector(p, radius, a, b) : _Sector(p, radius, b, a),
      );
      return;
    }
    if (join == StrokeJoin.miter) {
      final bisector = a + b;
      final dot = bisector.dx * a.dx + bisector.dy * a.dy;
      if (dot > 0) {
        final tip = bisector * (radius * radius / dot);
        // Flutter's default miter limit is four times the half-width.
        if (tip.distanceSquared <= 16 * radius * radius) {
          _pieces.add(_Polygon([p, p + a, p + tip, p + b]));
          return;
        }
      }
    }
    _pieces.add(_Polygon([p, p + a, p + b]));
  }
}

sealed class _Piece {
  Rect get bounds;
  bool crosses(Rect area);
  bool near(Offset p, double tolerance);

  Iterable<Rect> areas(Rect box, [int depth = 0]) sync* {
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
      final part = Rect.fromPoints(corner, box.center);
      if (crosses(part)) yield* areas(part, depth + 1);
    }
  }
}

class _Edge extends _Piece {
  _Edge(this.a, this.b, this.stroke) : bounds = Rect.fromPoints(a, b);
  final Offset a, b;
  final bool stroke;
  @override
  final Rect bounds;
  @override
  bool crosses(Rect area) => segmentIntersects(a, b, area);
  @override
  bool near(Offset p, double tolerance) =>
      stroke && distanceToSegment(p, a, b) <= tolerance;
}

class _Polygon extends _Piece {
  _Polygon(this.points);
  final List<Offset> points;
  @override
  late final Rect bounds = _bounds();

  Rect _bounds() {
    var left = points.first.dx,
        right = left,
        top = points.first.dy,
        bottom = top;
    for (final p in points) {
      left = math.min(left, p.dx);
      right = math.max(right, p.dx);
      top = math.min(top, p.dy);
      bottom = math.max(bottom, p.dy);
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  @override
  bool crosses(Rect area) => _test(area.center, area, 0);
  @override
  bool near(Offset p, double tolerance) => _test(p, null, tolerance);

  bool _test(Offset p, Rect? area, double tolerance) {
    var a = points.last;
    var inside = false;
    for (final b in points) {
      if (area == null
          ? distanceToSegment(p, a, b) <= tolerance
          : segmentIntersects(a, b, area)) {
        return true;
      }
      if ((a.dy > p.dy) != (b.dy > p.dy) &&
          p.dx < a.dx + (p.dy - a.dy) * (b.dx - a.dx) / (b.dy - a.dy)) {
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
    this.from = Offset.zero,
    this.to = Offset.zero,
  ]);
  final Offset center, from, to;
  final double radius;
  @override
  late final Rect bounds = _bounds();
  bool _within(Offset d) => _cross(from, d) >= 0 && _cross(d, to) >= 0;
  Rect _bounds() {
    var box = Rect.fromPoints(center + from, center + to);
    for (final d in [
      Offset.zero,
      Offset(radius, 0),
      Offset(-radius, 0),
      Offset(0, radius),
      Offset(0, -radius),
    ]) {
      if (_within(d)) box = box.expandToInclude((center + d) & Size.zero);
    }
    return box;
  }

  @override
  bool near(Offset p, double tolerance) {
    final d = p - center;
    if (_within(d)) {
      return d.distanceSquared <= (radius + tolerance) * (radius + tolerance);
    }
    return distanceToSegment(p, center, center + from) <= tolerance ||
        distanceToSegment(p, center, center + to) <= tolerance;
  }

  @override
  bool crosses(Rect area) {
    final nearest = Offset(
      center.dx.clamp(area.left, area.right),
      center.dy.clamp(area.top, area.bottom),
    );
    return near(nearest, 0) ||
        segmentIntersects(center, center + from, area) ||
        segmentIntersects(center, center + to, area);
  }
}
