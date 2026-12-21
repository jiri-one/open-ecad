import 'dart:ui';

import 'package:ecad_core/print_layout.dart' as layout;
import 'package:ecad_core/ecad_core.dart' show Vec2;

extension SheetRect on Rect {
  layout.LayoutRect toLayoutRect() =>
      layout.LayoutRect.fromLTRB(left, top, right, bottom);
}

extension CanvasRect on layout.LayoutRect {
  Rect toRect() => Rect.fromLTRB(left, top, right, bottom);
}

extension SheetPoint on Offset {
  Vec2 toVec2() => Vec2(dx, dy);
}

class SpatialIndex<T> {
  SpatialIndex({double cellSize = 128})
    : _index = layout.LayoutIndex<T>(cellSize: cellSize);
  final layout.LayoutIndex<T> _index;
  double get cellSize => _index.cellSize;
  int get length => _index.length;
  void insert(T item, Rect bounds) =>
      _index.insert(item, bounds.toLayoutRect());
  Iterable<T> scan(Rect area) => _index.scan(area.toLayoutRect());
  void remove(T item) => _index.remove(item);
  Set<T> query(Rect area, {bool inclusive = false}) =>
      _index.query(area.toLayoutRect(), inclusive: inclusive);
}

double distanceToSegment(Offset point, Offset start, Offset end) =>
    layout.distanceToSegment(point.toVec2(), start.toVec2(), end.toVec2());

Offset? nearestWirePoint(
  Offset point,
  double radius,
  Iterable<List<Offset>> routes,
) {
  Offset? best;
  var distance = radius * radius;
  void consider(Offset candidate) {
    final gap = (candidate - point).distanceSquared;
    if (gap > distance) return;
    if (gap == distance &&
        best != null &&
        (candidate.dx > best!.dx ||
            candidate.dx == best!.dx && candidate.dy >= best!.dy)) {
      return;
    }
    best = candidate;
    distance = gap;
  }

  double cross(Offset a, Offset b) => a.dx * b.dy - a.dy * b.dx;
  final nearby = <(Offset, Offset)>[];
  for (final points in routes) {
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      if (distanceToSegment(point, a, b) > radius) continue;
      consider(a);
      consider(b);
      consider((a + b) / 2);
      final v = b - a;
      for (final (c, w) in nearby) {
        final determinant = cross(v, w);
        if (determinant == 0) continue;
        final t = cross(c - a, w) / determinant;
        final u = cross(c - a, v) / determinant;
        if (t >= 0 && t <= 1 && u >= 0 && u <= 1) consider(a + v * t);
      }
      nearby.add((a, v));
    }
  }
  return best;
}

bool touches(Rect a, Rect b) =>
    layout.touches(a.toLayoutRect(), b.toLayoutRect());

bool encloses(Rect outer, Rect inner) =>
    outer.left <= inner.left &&
    outer.right >= inner.right &&
    outer.top <= inner.top &&
    outer.bottom >= inner.bottom;

bool segmentIntersects(Offset a, Offset b, Rect area) =>
    layout.segmentIntersects(a.toVec2(), b.toVec2(), area.toLayoutRect());
