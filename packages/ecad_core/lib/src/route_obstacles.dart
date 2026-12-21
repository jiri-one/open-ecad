// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

const _eps = AutoConnect.tolerance;

RouteBox _bounds(Vec2 a, Vec2 b) => RouteBox(
  math.min(a.x, b.x),
  math.min(a.y, b.y),
  math.max(a.x, b.x),
  math.max(a.y, b.y),
);

extension on WireTerminal {
  Vec2 get leadEnd => point + direction * WireRouter.clearance;
  RouteBox get lead => _bounds(point, leadEnd);
}

extension on RouteBox {
  Vec2 get first => Vec2(left, top);
  Vec2 get last => Vec2(right, bottom);

  bool touches(RouteBox other) =>
      left <= other.right + _eps &&
      right >= other.left - _eps &&
      top <= other.bottom + _eps &&
      bottom >= other.top - _eps;

  Vec2? sharedTrack(RouteBox other) {
    if (!touches(other)) return null;
    final vertical = right - left < WireRouter.tolerance;
    if (vertical != (other.right - other.left < WireRouter.tolerance))
      return null;
    final x = math.max(left, other.left), y = math.max(top, other.top);
    final dx = math.min(right, other.right) - x;
    final dy = math.min(bottom, other.bottom) - y;
    if ((vertical ? dy : dx) <= _eps) return null;
    return Vec2(x + dx / 2, y + dy / 2);
  }
}

({int first, int last, Vec2 point})? _firstOverlap(List<List<Vec2>> parts) {
  final runs = _Index<int>();
  for (final (i, path) in parts.indexed) {
    for (var j = 1; j < path.length; j++) {
      final span = _bounds(path[j - 1], path[j]);
      for (final (run, previous) in runs.near(span)) {
        if (span.sharedTrack(run) case final point?) {
          return (first: previous, last: i, point: point);
        }
      }
      runs.add(span, i);
    }
  }
  return null;
}

class _Index<T> {
  static const _size = 80;
  final _bins = <(int, int), List<(RouteBox, T)>>{};
  final _large = <(RouteBox, T)>[];
  final _all = <(RouteBox, T)>[];

  void add(RouteBox box, T item) {
    final entry = (box, item);
    _all.add(entry);
    final x = ((box.left - _eps) / _size).floor();
    final y = ((box.top - _eps) / _size).floor();
    final right = ((box.right + _eps) / _size).floor();
    final bottom = ((box.bottom + _eps) / _size).floor();
    // Imported coordinates can span many more cells than there are objects.
    if ((right - x + 1) * (bottom - y + 1) > 256) {
      _large.add(entry);
      return;
    }
    for (var i = x; i <= right; i++) {
      for (var j = y; j <= bottom; j++) {
        (_bins[(i, j)] ??= []).add(entry);
      }
    }
  }

  Iterable<(RouteBox, T)> near(RouteBox box) sync* {
    final x = (box.left / _size).floor(), y = (box.top / _size).floor();
    final right = (box.right / _size).floor();
    final bottom = (box.bottom / _size).floor();
    if (right - x + bottom - y > 256) {
      for (final entry in _all) {
        if (box.touches(entry.$1)) yield entry;
      }
      return;
    }
    for (final entry in _large) {
      if (box.touches(entry.$1)) yield entry;
    }
    for (var i = x; i <= right; i++) {
      for (var j = y; j <= bottom; j++) {
        final bin = _bins[(i, j)];
        if (bin == null) continue;
        for (final entry in bin) {
          final bounds = entry.$1;
          if (!box.touches(bounds)) continue;
          // Count a crossing only in the first common cell.
          if (i > x && bounds.left - _eps < i * _size ||
              j > y && bounds.top - _eps < j * _size)
            continue;
          yield entry;
        }
      }
    }
  }
}

class _Obstacles {
  _Obstacles(this.sheet);
  final Sheet sheet;
  final bodies = _Index<String>();
  late final regions = _BodyRegions(bodies);
  final pins = _Index<WireEndpoint>();
  final runs = _Index<Wire>();
  final exits = <Vec2>{};

  void reserve(Wire wire, List<Vec2> path) {
    for (var i = 1; i < path.length; i++) {
      runs.add(_bounds(path[i - 1], path[i]), wire);
    }
  }

  Vec2? obstruction(
    Vec2 a,
    Vec2 b,
    RouteBox span,
    WireEndpoint? from,
    WireEndpoint? to,
  ) {
    for (final (box, id) in bodies.near(span)) {
      if (!box.crosses(a, b)) continue;
      // Only a straight exit may cross a recessed pin's own outline.
      if (id == from?.ownerId && !box.contains(b) ||
          id == to?.ownerId && !box.contains(a))
        continue;
      Vec2 clip(Vec2 p) =>
          Vec2(p.x.clamp(box.left, box.right), p.y.clamp(box.top, box.bottom));
      return (clip(a) + clip(b)) / 2;
    }
    for (final (box, pin) in pins.near(span)) {
      final point = sheet.wiringPoint(pin);
      if (from != null && point == sheet.wiringPoint(from) ||
          to != null && point == sheet.wiringPoint(to))
        continue;
      return Vec2(math.max(box.left, span.left), math.max(box.top, span.top));
    }
    return null;
  }
}

typedef _Passage = ({Vec2? hit, int crossings});

class _Corridor {
  _Corridor(this.obstacles, this.wire, this.start, this.end)
    : tested = _bounds(start.point, end.point);
  final _Obstacles obstacles;
  final Wire wire;
  final WireTerminal start, end;
  RouteBox tested;

  // Removing an obstacle can open a shorter route outside the final path.
  void include(RouteBox box) {
    if (box.left < tested.left ||
        box.top < tested.top ||
        box.right > tested.right ||
        box.bottom > tested.bottom) {
      tested = RouteBox(
        math.min(box.left, tested.left),
        math.min(box.top, tested.top),
        math.max(box.right, tested.right),
        math.max(box.bottom, tested.bottom),
      );
    }
  }

  bool blockedAnchor(Vec2 p) {
    bool? vertical;
    for (final (run, other) in obstacles.runs.near(_bounds(p, p))) {
      if (_sharedExit(other, p, p)) continue;
      if (p.distanceSquaredTo(run.first) <= _eps * _eps ||
          p.distanceSquaredTo(run.last) <= _eps * _eps)
        return true;
      // At the intersection of two occupied axes every approach would share a track.
      final axis = run.right - run.left < _eps;
      if (vertical != null && axis != vertical) return true;
      vertical = axis;
    }
    return false;
  }

  _Passage check(Vec2 a, Vec2 b, {bool first = false, bool last = false}) {
    final span = _bounds(a, b);
    include(span);
    final hit = obstacles.obstruction(
      a,
      b,
      span,
      first ? wire.from : null,
      last ? wire.to : null,
    );
    if (hit != null) return (hit: hit, crossings: 0);
    var crossings = 0;
    for (final (run, other) in obstacles.runs.near(span)) {
      final p = Vec2(
        math.max(span.left, run.left),
        math.max(span.top, run.top),
      );
      final q = Vec2(
        math.min(span.right, run.right),
        math.min(span.bottom, run.bottom),
      );
      if (_sharedExit(other, p, q)) continue;
      if ((span.right - span.left < _eps) == (run.right - run.left < _eps) ||
          p.distanceSquaredTo(run.first) <= _eps * _eps ||
          p.distanceSquaredTo(run.last) <= _eps * _eps ||
          first && p.distanceSquaredTo(a) <= _eps * _eps ||
          last && p.distanceSquaredTo(b) <= _eps * _eps) {
        return (hit: p, crossings: 0);
      }
      if (p.distanceSquaredTo(a) > _eps * _eps) crossings++;
    }
    return (hit: null, crossings: crossings);
  }

  // Explicit branches share the pin's short lead, never a foreign track.
  bool _sharedExit(Wire other, Vec2 p, Vec2 q) {
    bool onLead(WireTerminal terminal) {
      final a = terminal.point;
      final b = terminal.leadEnd;
      return WireRouter.onSegment(a, b, p) && WireRouter.onSegment(a, b, q);
    }

    return (other.from == wire.from || other.to == wire.from) &&
            onLead(start) ||
        (other.from == wire.to || other.to == wire.to) && onLead(end);
  }
}
