// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

const _regionLimit = 100000;

class _Gap {
  _Gap(this.low, this.high);
  final double low, high;
  late _Gap _parent = this;

  _Gap get root {
    var gap = this;
    while (gap._parent != gap) {
      gap._parent = gap._parent._parent;
      gap = gap._parent;
    }
    return gap;
  }

  static void join(List<_Gap> a, List<_Gap> b) {
    var i = 0, j = 0;
    while (i < a.length && j < b.length) {
      final left = a[i], right = b[j];
      if (left.low <= right.high && right.low <= left.high) {
        right.root._parent = left.root;
      }
      if (left.high <= right.high) i++;
      if (left.high >= right.high) j++;
    }
  }
}

class _Seam {
  _Seam(this.line);
  final RouteBox line;

  static bool _near(double? value, double edge) =>
      value != null &&
      value != edge &&
      (value - edge).abs() <= WireRouter.tolerance;

  // A second line within the outline tolerance could bypass a single pin.
  bool hasAlternative(
    SplayTreeMap<double, Null> xs,
    SplayTreeMap<double, Null> ys,
  ) {
    const grid = _GridRouter._grid;
    bool alternative(SplayTreeMap<double, Null> axis, double edge) =>
        _near((edge / grid).round() * grid, edge) ||
        _near(axis.lastKeyBefore(edge), edge) ||
        _near(axis.firstKeyAfter(edge), edge);
    return alternative(xs, line.left) ||
        alternative(xs, line.right) ||
        alternative(ys, line.top) ||
        alternative(ys, line.bottom);
  }

  bool blocked(_Corridor corridor, Vec2 a, Vec2 b) {
    bool bypass(Vec2 p) =>
        _near(p.x, line.left) ||
        _near(p.x, line.right) ||
        _near(p.y, line.top) ||
        _near(p.y, line.bottom);
    return !bypass(a) &&
        !bypass(b) &&
        corridor.check(line.first, line.last).hit != null;
  }

  // After both interiors shrink by the tolerance they still have to overlap.
  static const _pad = 3 * WireRouter.tolerance;
  late final wall =
      line.top == line.bottom
          ? RouteBox(line.left, line.top - _pad, line.right, line.bottom + _pad)
          : RouteBox(
            line.left - _pad,
            line.top,
            line.right + _pad,
            line.bottom,
          );
}

class _BodyRegions {
  _BodyRegions(this._bodies);
  final _Index<String> _bodies;
  late final _steps = _collect(_bodies).iterator;

  Iterable<void> _collect(_Index<String> bodies) sync* {
    const e = WireRouter.tolerance;
    var work = 0, batch = 0;
    for (final (box, _) in bodies._all) {
      if (++batch % 64 == 0) yield null;
      for (final (other, _) in bodies.near(box)) {
        if (++batch % 64 == 0) yield null;
        if (other == box) continue;
        if (++work > _regionLimit) {
          _seams.clear();
          return;
        }
        final left = math.max(other.left, box.left);
        final right = math.min(other.right, box.right);
        final top = math.max(other.top, box.top);
        final bottom = math.min(other.bottom, box.bottom);
        if (right - left > 2 * e && bottom - top > 2 * e) {
          _walls.add(box);
          continue;
        }
        if (right - left > 2 * e && box.bottom == other.top) {
          _seams.add(_Seam(RouteBox(left, top, right, top)));
        } else if (bottom - top > 2 * e && box.right == other.left) {
          _seams.add(_Seam(RouteBox(left, top, left, bottom)));
        } else {
          continue;
        }
        _walls.addAll([box, other]);
      }
    }
    if (_seams.isEmpty) return;
    final xs = SplayTreeMap<double, Null>(), ys = SplayTreeMap<double, Null>();
    for (final (box, _) in bodies._all) {
      if (++batch % 64 == 0) yield null;
      xs[box.left] = null;
      xs[box.right] = null;
      ys[box.top] = null;
      ys[box.bottom] = null;
    }
    var kept = 0;
    for (final s in _seams) {
      if (!s.hasAlternative(xs, ys)) _seams[kept++] = s;
      if (++batch % 64 == 0) yield null;
    }
    _seams.length = kept;
  }

  final _walls = <RouteBox>{};
  final _seams = <_Seam>[];
  late final _open = _Regions(_walls);
  late final _closed = _Regions([
    ..._walls,
    for (final seam in _seams) seam.wall,
  ]);

  Iterable<RouteBox?> separatingWall(_Corridor corridor, Vec2 a, Vec2 b) sync* {
    while (_steps.moveNext()) {
      yield null;
    }
    while (_open.steps.moveNext()) {
      yield null;
    }
    final wall = _open.separatingWall(a, b);
    if (wall != null) {
      yield wall;
      return;
    }
    if (_seams.isEmpty) return;
    while (_closed.steps.moveNext()) {
      yield null;
    }
    final possible = _closed.separatingWall(a, b);
    if (possible == null) return;
    // Reservations change after each verified wire.
    final blocked = <RouteBox>[];
    for (final (i, seam) in _seams.indexed) {
      if (seam.blocked(corridor, a, b)) blocked.add(seam.wall);
      if (i % 64 == 63) yield null;
    }
    if (blocked.isEmpty) return;
    if (blocked.length == _seams.length) {
      yield possible;
      return;
    }
    final partial = _Regions(_walls.followedBy(blocked));
    while (partial.steps.moveNext()) {
      yield null;
    }
    if (partial.separatingWall(a, b) case final found?) yield found;
  }
}

class _Regions {
  _Regions(Iterable<RouteBox> walls) {
    steps = _collect(walls).iterator;
  }
  late final Iterator<void> steps;

  Iterable<void> _collect(Iterable<RouteBox> walls) sync* {
    const e = WireRouter.tolerance;
    final edges = SplayTreeMap<double, List<RouteBox>>();
    var batch = 0;
    for (final box in walls) {
      if (++batch % 64 == 0) yield null;
      _bounds = _bounds == null ? box : _union(_bounds!, box);
      (edges[box.left + e] ??= []).add(box);
      (edges[box.right - e] ??= []).add(box);
    }
    if (edges.isEmpty) return;
    final active = <RouteBox>{};
    var previous = [_Gap(double.negativeInfinity, double.infinity)];
    _columns[double.negativeInfinity] = (at: previous, after: previous);
    List<_Gap> column() {
      final gaps = <_Gap>[];
      var top = double.negativeInfinity;
      for (final box
          in active.toList()..sort((a, b) => a.top.compareTo(b.top))) {
        if (top <= box.top + e) gaps.add(_Gap(top, box.top + e));
        top = math.max(top, box.bottom - e);
      }
      gaps.add(_Gap(top, double.infinity));
      _Gap.join(previous, gaps);
      return previous = gaps;
    }

    var work = 0;
    for (final MapEntry(key: x, value: boxes) in edges.entries) {
      // Dense overlapping artwork can have quadratically many intervals.
      work += active.length + boxes.length;
      batch += active.length + boxes.length;
      if (batch >= 128) {
        yield null;
        batch = 0;
      }
      if (work > _regionLimit) {
        _columns.clear();
        return;
      }
      active.removeAll(boxes);
      final at = column();
      active.addAll(boxes.where((b) => b.left + e == x));
      _columns[x] = (at: at, after: column());
    }
  }

  final _columns = SplayTreeMap<double, ({List<_Gap> at, List<_Gap> after})>();
  RouteBox? _bounds;

  _Gap? _region(Vec2 p) {
    final gaps =
        _columns[p.x]?.at ?? _columns[_columns.lastKeyBefore(p.x)]!.after;
    for (final gap in gaps) {
      if (gap.low <= p.y && p.y <= gap.high) return gap.root;
    }
    return null;
  }

  RouteBox? separatingWall(Vec2 a, Vec2 b) {
    if (_columns.isEmpty) return null;
    final start = _region(a), end = _region(b);
    return start != null && end != null && start != end ? _bounds : null;
  }
}
