// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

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

class _BodyRegions {
  _BodyRegions(_Index<String> bodies) {
    // A closed barrier needs overlapping interiors. Touching outlines are legal tracks.
    const e = WireRouter.tolerance;
    final edges = SplayTreeMap<double, List<RouteBox>>();
    for (final (box, _) in bodies._all) {
      if (!bodies.near(box).any((pair) {
        final other = pair.$1;
        return other != box &&
            math.min(other.right, box.right) - math.max(other.left, box.left) >
                2 * e &&
            math.min(other.bottom, box.bottom) - math.max(other.top, box.top) >
                2 * e;
      }))
        continue;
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
      if (work > 100000) {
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
    // Even ignoring pins, wires and the grid, these regions cannot meet.
    final start = _region(a), end = _region(b);
    return start != null && end != null && start != end ? _bounds : null;
  }
}
