// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'model.dart';

final class LayoutSize {
  const LayoutSize(this.width, this.height);
  final double width, height;
  Vec2 get center => Vec2(width / 2, height / 2);
}

extension LayoutOrigin on Vec2 {
  LayoutRect operator &(LayoutSize size) =>
      LayoutRect.fromLTWH(x, y, size.width, size.height);
}

final class LayoutRect {
  const LayoutRect.fromLTRB(this.left, this.top, this.right, this.bottom);
  const LayoutRect.fromLTWH(double x, double y, double width, double height)
    : this.fromLTRB(x, y, x + width, y + height);
  LayoutRect.fromCenter({
    required Vec2 center,
    required double width,
    required double height,
  }) : this.fromLTRB(
         center.x - width / 2,
         center.y - height / 2,
         center.x + width / 2,
         center.y + height / 2,
       );
  LayoutRect.fromCircle({required Vec2 center, required double radius})
    : this.fromCenter(center: center, width: radius * 2, height: radius * 2);
  LayoutRect.fromPoints(Vec2 a, Vec2 b)
    : this.fromLTRB(
        math.min(a.x, b.x),
        math.min(a.y, b.y),
        math.max(a.x, b.x),
        math.max(a.y, b.y),
      );
  static const zero = LayoutRect.fromLTRB(0, 0, 0, 0);
  static const unbounded = LayoutRect.fromLTRB(-1e9, -1e9, 1e9, 1e9);
  final double left, top, right, bottom;
  double get width => right - left;
  double get height => bottom - top;
  LayoutSize get size => LayoutSize(width, height);
  double get shortestSide => math.min(width.abs(), height.abs());
  bool get isEmpty => left >= right || top >= bottom;
  Vec2 get center => Vec2((left + right) / 2, (top + bottom) / 2);
  Vec2 get topLeft => Vec2(left, top);
  Vec2 get topRight => Vec2(right, top);
  Vec2 get bottomLeft => Vec2(left, bottom);
  Vec2 get bottomRight => Vec2(right, bottom);
  LayoutRect expandToInclude(LayoutRect other) => LayoutRect.fromLTRB(
    math.min(left, other.left),
    math.min(top, other.top),
    math.max(right, other.right),
    math.max(bottom, other.bottom),
  );
  LayoutRect inflate(double distance) => LayoutRect.fromLTRB(
    left - distance,
    top - distance,
    right + distance,
    bottom + distance,
  );
  bool overlaps(LayoutRect other) =>
      left < other.right &&
      other.left < right &&
      top < other.bottom &&
      other.top < bottom;
  LayoutRect shift(Vec2 offset) => translate(offset.x, offset.y);
  LayoutRect translate(double dx, double dy) =>
      LayoutRect.fromLTRB(left + dx, top + dy, right + dx, bottom + dy);
  @override
  bool operator ==(Object other) =>
      other is LayoutRect &&
      left == other.left &&
      top == other.top &&
      right == other.right &&
      bottom == other.bottom;
  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

class LayoutIndex<T> {
  LayoutIndex({this.cellSize = 128});

  final double cellSize;
  final Map<(int, int), Set<T>> _cells = {};
  final Map<T, LayoutRect> _bounds = {};
  final Set<T> _largeItems = {};
  static const _maxCellsPerItem = 4096;

  int get length => _bounds.length;

  void insert(T item, LayoutRect bounds) {
    remove(item);
    _bounds[item] = bounds;
    if (_cellCount(bounds) > _maxCellsPerItem) {
      _largeItems.add(item);
      return;
    }
    for (final cell in _coveredCells(bounds)) {
      (_cells[cell] ??= <T>{}).add(item);
    }
  }

  void remove(T item) {
    final bounds = _bounds.remove(item);
    if (bounds == null) return;
    if (_largeItems.remove(item)) return;
    for (final cell in _coveredCells(bounds)) {
      final items = _cells[cell];
      items?.remove(item);
      if (items?.isEmpty ?? false) _cells.remove(cell);
    }
  }

  Set<T> query(LayoutRect area, {bool inclusive = false}) {
    if (!inclusive && area.isEmpty) return {};
    bool matches(LayoutRect bounds) =>
        inclusive ? touches(bounds, area) : bounds.overlaps(area);
    if (_cellCount(area) > _maxCellsPerItem) {
      return _bounds.entries
          .where((entry) => matches(entry.value))
          .map((entry) => entry.key)
          .toSet();
    }
    final candidates = <T>{};
    void collect(Set<T> items) {
      for (final item in items) {
        if (matches(_bounds[item]!)) candidates.add(item);
      }
    }

    for (final bucket in _buckets(area)) {
      collect(bucket);
    }
    return candidates;
  }

  Iterable<Set<T>> _buckets(LayoutRect area) sync* {
    yield _largeItems;
    for (final cell in _coveredCells(area)) {
      if (_cells[cell] case final items?) yield items;
    }
  }

  // Page-wide queries must yield before the whole result has been collected.
  Iterable<T> scan(LayoutRect area) sync* {
    if (area.isEmpty) return;
    if (_cellCount(area) > _maxCellsPerItem) {
      for (final entry in _bounds.entries) {
        if (entry.value.overlaps(area)) yield entry.key;
      }
      return;
    }
    final seen = <T>{};
    for (final bucket in _buckets(area)) {
      for (final item in bucket) {
        if (seen.add(item) && _bounds[item]!.overlaps(area)) yield item;
      }
    }
  }

  int _cellCount(LayoutRect rect) =>
      ((rect.right / cellSize).floor() - (rect.left / cellSize).floor() + 1) *
      ((rect.bottom / cellSize).floor() - (rect.top / cellSize).floor() + 1);

  Iterable<(int, int)> _coveredCells(LayoutRect rect) sync* {
    final minX = (rect.left / cellSize).floor();
    final maxX = (rect.right / cellSize).floor();
    final minY = (rect.top / cellSize).floor();
    final maxY = (rect.bottom / cellSize).floor();
    for (var y = minY; y <= maxY; y++) {
      for (var x = minX; x <= maxX; x++) {
        yield (x, y);
      }
    }
  }
}

double distanceToSegment(Vec2 point, Vec2 start, Vec2 end) {
  final delta = end - start;
  final lengthSquared = delta.x * delta.x + delta.y * delta.y;
  if (lengthSquared == 0) return (point - start).length;
  final relative = point - start;
  final fraction = ((relative.x * delta.x + relative.y * delta.y) /
          lengthSquared)
      .clamp(0.0, 1.0);
  return (point - (start + delta * fraction)).length;
}

bool touches(LayoutRect a, LayoutRect b) =>
    a.left <= b.right &&
    a.right >= b.left &&
    a.top <= b.bottom &&
    a.bottom >= b.top;

bool segmentIntersects(Vec2 a, Vec2 b, LayoutRect area) {
  var minimum = 0.0;
  var maximum = 1.0;
  final delta = b - a;
  for (final (direction, distance) in [
    (-delta.x, a.x - area.left),
    (delta.x, area.right - a.x),
    (-delta.y, a.y - area.top),
    (delta.y, area.bottom - a.y),
  ]) {
    if (direction == 0) {
      if (distance < 0) return false;
      continue;
    }
    final fraction = distance / direction;
    if (direction < 0) {
      minimum = fraction > minimum ? fraction : minimum;
    } else {
      maximum = fraction < maximum ? fraction : maximum;
    }
    if (minimum > maximum) return false;
  }
  return true;
}
