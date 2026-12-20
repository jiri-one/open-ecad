// SPDX-License-Identifier: GPL-3.0-or-later
part of 'drawing_graphics.dart';

typedef _Contour = ({List<Offset> points, bool closed});

class _PathInk {
  _PathInk(this.element) : contours = _flatten(element);

  final DrawingElement element;
  final List<_Contour> contours;
  late final Rect? bounds = _scan(null).bounds;

  bool crosses(Rect area) => _scan(area).hit;

  bool near(Offset point, double tolerance) {
    for (final contour in contours) {
      final points = contour.points;
      for (var i = 1; i < points.length; i++) {
        if (distanceToSegment(point, points[i - 1], points[i]) <= tolerance) {
          return true;
        }
      }
    }
    return false;
  }

  _InkScan _scan(Rect? area) {
    final scan = _InkScan(area);
    final radius = element.strokeWidth / 2;
    final cap = StrokeCap.values[element.lineCap];
    final join = StrokeJoin.values[element.lineJoin];
    for (final contour in contours) {
      final points = contour.points;
      final end = points.length - 1;
      if (end < 1) continue;
      if (element.fill != null) {
        // Painting closes each fill even when its stroke has two free ends.
        if (!contour.closed) scan.edge(points.last, points.first);
        for (var i = 1; i <= end && !scan.hit; i++) {
          scan.edge(points[i - 1], points[i]);
        }
      }
      if (scan.hit) return scan;
      if (element.stroke == null) continue;
      Offset? previous, first;
      for (var i = 1; i <= end; i++) {
        var a = points[i - 1], b = points[i];
        final delta = b - a;
        if (radius == 0) {
          scan.edge(a, b);
        } else if (delta != Offset.zero) {
          final along = delta * (radius / delta.distance);
          final normal = Offset(-along.dy, along.dx);
          if (previous != null) scan.join(a, previous, normal, radius, join);
          first ??= normal;
          previous = normal;
          if (!contour.closed) {
            if (cap == StrokeCap.square) {
              if (i == 1) a -= along;
              if (i == end) b += along;
            } else if (cap == StrokeCap.round) {
              if (i == 1) scan.disc(a, radius);
              if (i == end) scan.disc(b, radius);
            }
          }
          scan.polygon([a - normal, b - normal, b + normal, a + normal]);
        }
        if (scan.hit) return scan;
      }
      if (contour.closed && previous != null && first != null) {
        scan.join(points.first, previous, first, radius, join);
      }
      if (scan.hit) return scan;
    }
    return scan;
  }

  static List<_Contour> _flatten(DrawingElement element) {
    final result = <_Contour>[];
    var start = Offset.zero;
    var points = <Offset>[];
    void finish({bool closed = false}) {
      if (points.length > 1) result.add((points: points, closed: closed));
      points = [];
    }

    Offset world(Vec2 local) {
      final p = element.position + local.rotated(element.rotation);
      return Offset(p.x, p.y);
    }

    void add(Offset p) {
      if (points.isEmpty) points.add(start);
      if (points.last != p) points.add(p);
    }

    void cubic(Offset a, Offset b, Offset c, Offset d, int depth) {
      if (depth >= 10 ||
          distanceToSegment(b, a, d) <= .1 &&
              distanceToSegment(c, a, d) <= .1) {
        add(d);
        return;
      }
      final ab = (a + b) / 2, bc = (b + c) / 2, cd = (c + d) / 2;
      final abc = (ab + bc) / 2, bcd = (bc + cd) / 2;
      final mid = (abc + bcd) / 2;
      cubic(a, ab, abc, mid, depth + 1);
      cubic(mid, bcd, cd, d, depth + 1);
    }

    for (final segment in element.path) {
      switch (segment.verb) {
        case PathVerb.moveTo:
          finish();
          start = world(segment.points.first);
        case PathVerb.lineTo:
          add(world(segment.points.first));
        case PathVerb.cubicTo:
          cubic(
            points.lastOrNull ?? start,
            world(segment.points[0]),
            world(segment.points[1]),
            world(segment.points[2]),
            0,
          );
        case PathVerb.close:
          add(start);
          finish(closed: true);
      }
    }
    finish();
    return result;
  }
}

// Both window directions use the same stroke outlines, including joins and caps.
class _InkScan {
  _InkScan(this.area);

  final Rect? area;
  Rect? bounds;
  bool hit = false;

  void include(Rect box) => bounds = bounds?.expandToInclude(box) ?? box;
  void edge(Offset a, Offset b) {
    final rect = area;
    if (rect == null) {
      include(Rect.fromPoints(a, b));
    } else if (segmentIntersects(a, b, rect)) {
      hit = true;
    }
  }

  void disc(Offset p, double radius) {
    final rect = area;
    if (rect == null) {
      include(Rect.fromCircle(center: p, radius: radius));
      return;
    }
    final nearest = Offset(
      p.dx.clamp(rect.left, rect.right),
      p.dy.clamp(rect.top, rect.bottom),
    );
    if ((p - nearest).distanceSquared <= radius * radius) hit = true;
  }

  static double _cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;

  void polygon(List<Offset> points) {
    final rect = area;
    var a = points.last;
    var positive = false, negative = false;
    for (final b in points) {
      edge(a, b);
      if (hit) return;
      if (rect != null) {
        final side = _cross(b - a, rect.center - a);
        if (side > 0) positive = true;
        if (side < 0) negative = true;
      }
      a = b;
    }
    // A window wholly inside a convex stroke piece never meets an edge.
    if (rect != null && positive != negative) hit = true;
  }

  void join(Offset p, Offset a, Offset b, double radius, StrokeJoin join) {
    if (join == StrokeJoin.round) {
      disc(p, radius);
      return;
    }
    final turn = _cross(a, b);
    if (turn == 0) return;
    if (turn > 0) {
      a = -a;
      b = -b;
    }
    if (join == StrokeJoin.miter) {
      final bisector = a + b;
      final dot = bisector.dx * a.dx + bisector.dy * a.dy;
      if (dot > 0) {
        final tip = bisector * (radius * radius / dot);
        // Flutter's default miter limit is four times the half-width.
        if (tip.distanceSquared <= 16 * radius * radius) {
          polygon([p, p + a, p + tip, p + b]);
          return;
        }
      }
    }
    polygon([p, p + a, p + b]);
  }
}
