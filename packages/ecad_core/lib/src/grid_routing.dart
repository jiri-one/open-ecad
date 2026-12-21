// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

class _Budget {
  _Budget(this.remaining, {this.preview = true});
  final bool preview;
  static const perWire = 4800;
  factory _Budget.forSheet(Sheet sheet) {
    // The painter and the command run synchronously, even on a large page.
    final columns = (sheet.width / _GridRouter._grid).ceil() + 1;
    final rows = (sheet.height / _GridRouter._grid).ceil() + 1;
    return _Budget(math.min(perWire, 4 * columns * rows), preview: false);
  }
  int remaining;
  bool truncated = false;
}

class _Leg {
  _Leg(Vec2 from, this.to, this.anchorLine) : span = _bounds(from, to);

  final Vec2 to;
  final RouteBox span;
  final RouteBox? anchorLine;

  double outside(Vec2 a, Vec2 b, double length) {
    final line = anchorLine;
    if (line == null) return 0;
    final horizontal = line.top == line.bottom;
    if (horizontal
        ? a.y != line.top || b.y != line.top
        : a.x != line.left || b.x != line.left) {
      return length;
    }
    double project(Vec2 p) =>
        horizontal
            ? p.x.clamp(line.left, line.right)
            : p.y.clamp(line.top, line.bottom);
    return length - (project(a) - project(b)).abs();
  }
}

class _Step {
  _Step(
    this.point,
    this.direction,
    this.cost,
    this.estimate,
    this.order,
    this.previous, {
    this.offAxis = 0,
    this.reverses = false,
  });

  final Vec2 point, direction;
  final double cost, estimate, offAxis;
  final int order;
  final bool reverses;
  final _Step? previous;

  bool noWorseThan(double otherCost, double otherOffAxis) =>
      cost < otherCost || cost == otherCost && offAxis <= otherOffAxis;

  int compareTo(_Step other, {double weight = 1}) {
    final total = (cost + weight * estimate).compareTo(
      other.cost + weight * other.estimate,
    );
    if (total != 0) return total;
    if (reverses != other.reverses) return reverses ? 1 : -1;
    final detour = offAxis.compareTo(other.offAxis);
    if (detour != 0) return detour;
    final nearer = estimate.compareTo(other.estimate);
    return nearer != 0 ? nearer : order.compareTo(other.order);
  }

  List<Vec2> path() {
    final points = <Vec2>[];
    for (_Step? s = this; s != null; s = s.previous) {
      points.add(s.point);
    }
    return points.reversed.toList();
  }
}

class _GridLines {
  _GridLines({this.sparse = false});

  Iterable<void> collect(
    _Corridor corridor,
    RouteBox area,
    Vec2 start,
    Vec2 end,
  ) sync* {
    // A straight crossing may leave less than one cell to turn.
    corridor.include(area);
    var work = 0;
    for (final (box, _) in corridor.obstacles.bodies.near(area)) {
      if (++work % 64 == 0) yield null;
      _add(_xs, box.left);
      _add(_xs, box.right);
      _add(_ys, box.top);
      _add(_ys, box.bottom);
    }
    for (final point in [start, end]) {
      _add(_xs, point.x);
      _add(_ys, point.y);
    }
  }

  Iterable<void> collectSparse(
    _Corridor corridor,
    RouteBox area,
    Vec2 start,
    Vec2 end,
    _Index<Null>? fixed,
  ) sync* {
    corridor.include(area);
    const grid = _GridRouter._grid;
    void near(SplayTreeMap<double, Null> axis, double value) {
      final index = (value / grid).round();
      for (var i = index - 1; i <= index + 1; i++) {
        axis[i * grid] = null;
      }
    }

    void include(RouteBox box, {bool outline = false}) {
      for (final x in [box.left, box.right]) {
        near(_xs, x);
        if (outline) _add(_xs, x);
      }
      for (final y in [box.top, box.bottom]) {
        near(_ys, y);
        if (outline) _add(_ys, y);
      }
    }

    for (final point in [start, end]) {
      _xs[point.x] = null;
      _ys[point.y] = null;
      include(_bounds(point, point));
    }
    final index = corridor.obstacles;
    var work = 0;
    for (final (box, _) in index.bodies.near(area)) {
      include(box, outline: true);
      if (++work % 32 == 0) yield null;
    }
    for (final (box, _) in index.pins.near(area)) {
      include(box);
      if (++work % 32 == 0) yield null;
    }
    for (final (box, _) in index.runs.near(area)) {
      include(box);
      if (++work % 32 == 0) yield null;
    }
    if (fixed != null) {
      for (final (box, _) in fixed.near(area)) {
        include(box);
      }
    }
  }

  final bool sparse;
  bool retains(Vec2 p) => _xs.containsKey(p.x) && _ys.containsKey(p.y);

  final _xs = SplayTreeMap<double, Null>();
  final _ys = SplayTreeMap<double, Null>();

  void _add(SplayTreeMap<double, Null> lines, double value) {
    final grid = _GridRouter._grid;
    if ((value - (value / grid).round() * grid).abs() >= WireRouter.tolerance) {
      lines[value] = null;
    }
  }

  Vec2? next(Vec2 p, Vec2 dir) {
    final horizontal = dir.x != 0;
    final at = horizontal ? p.x : p.y;
    final sign = horizontal ? dir.x : dir.y;
    final lines = horizontal ? _xs : _ys;
    final grid = _GridRouter._grid;
    var line = ((at * sign / grid).floor() + 1) * grid * sign;
    final extra = sign > 0 ? lines.firstKeyAfter(at) : lines.lastKeyBefore(at);
    if (sparse) {
      if (extra == null) return null;
      line = extra;
    } else if (extra != null && (extra - at).abs() < (line - at).abs()) {
      line = extra;
    }
    return horizontal ? Vec2(line, p.y) : Vec2(p.x, line);
  }
}

class _GridRouter {
  _GridRouter(this.corridor, this.budget, this.sheet);
  final Sheet? sheet;

  final _Corridor corridor;
  final _Budget budget;
  int _repairs = 3;
  bool incompleteRepair = false;
  bool _separated = false;
  static const _grid = 10.0;
  static const _denseSteps = 2048;
  static const _margins = [40.0, 120.0, 320.0, 640.0];
  static const _maxLead = 640.0;
  static const _bend = 30.0;
  static const _crossing = 60.0;
  static const _directions = [Vec2(0, -1), Vec2(1, 0), Vec2(0, 1), Vec2(-1, 0)];

  RouteBox searchBounds(Map<String, RouteBox> bodies, WireRoute simple) {
    final wire = corridor.wire;
    var box = _bounds(corridor.start.point, corridor.end.point);
    final anchors =
        simple.missedWaypoint == null ? simple.points : wire.waypoints;
    for (final p in anchors) {
      box = _union(box, _bounds(p, p));
    }
    for (final owner in [wire.from.ownerId, wire.to.ownerId]) {
      if (bodies[owner] case final body?) box = _union(box, body);
    }
    // Only off-grid leads can extend past the first grid line.
    bool offGrid(WireTerminal pin) {
      final across = pin.direction.x != 0 ? pin.point.y : pin.point.x;
      return (across - (across / _grid).round() * _grid).abs() > _eps;
    }

    final extra =
        offGrid(corridor.start) || offGrid(corridor.end) ? _maxLead : 0;
    final pad = _grid + _margins.last + WireRouter.tolerance + extra;
    return RouteBox(
      box.left - pad,
      box.top - pad,
      box.right + pad,
      box.bottom + pad,
    );
  }

  Iterable<List<Vec2>?> routes(Map<String, RouteBox> bodies) sync* {
    final wire = corridor.wire;
    final starts =
        _leads(corridor.start, bodies[wire.from.ownerId], true).iterator;
    final ends = _leads(corridor.end, bodies[wire.to.ownerId], false).iterator;
    final left = <List<Vec2>>[], right = <List<Vec2>>[];
    while (budget.remaining > 0) {
      final moreStarts = starts.moveNext(), moreEnds = ends.moveNext();
      if (!moreStarts && !moreEnds) return;
      if (moreStarts) left.add(starts.current);
      if (moreEnds) right.add(ends.current);
      if (left.isEmpty || right.isEmpty) return;
      for (final (start, end) in [
        if (moreStarts)
          for (final end in right) (left.last, end),
        if (moreEnds)
          for (final start in left)
            if (!moreStarts || start != left.last) (start, right.last),
      ]) {
        if (budget.remaining <= 0) return;
        budget.remaining--;
        yield* _join(start, end);
        // All legal exits of one terminal belong to the same free region.
        if (_separated) return;
        yield null;
      }
    }
  }

  Iterable<List<Vec2>?> _join(List<Vec2> start, List<Vec2> end) sync* {
    final via = corridor.wire.waypoints;
    final first = _onLead(start, via);
    final last = via.length - _onLead(end, via.reversed);
    final legs = <_Leg>[];
    var previous = start.last;
    final endIndex = math.max(first, last);
    for (var i = first; i <= endIndex; i++) {
      final p = i < last ? via[i] : end.last;
      final point = _bounds(p, p);
      corridor.include(point);
      if (corridor.blockedAnchor(p) ||
          corridor.obstacles.obstruction(p, p, point, null, null) != null) {
        return;
      }
      if (p == previous) continue;
      for (final wall in corridor.obstacles.regions.separatingWall(
        corridor,
        previous,
        p,
      )) {
        if (wall == null) {
          yield null;
          continue;
        }
        corridor.include(wall);
        _separated = true;
        return;
      }
      RouteBox? line;
      // Leads can already contain the first or last manual anchor.
      if (i > 0 && i < via.length && i <= last) {
        final a = via[i - 1], b = via[i];
        if (a.x == b.x || a.y == b.y) line = _bounds(a, b);
      }
      legs.add(_Leg(previous, p, line));
      previous = p;
    }
    final parts = [start];
    for (final (i, leg) in legs.indexed) {
      final last = i == legs.length - 1;
      List<Vec2>? path;
      for (final part in _leg(
        previous: parts.last,
        leg: leg,
        exit: last ? _heading(end) : Vec2.zero,
        onward: last ? Vec2.zero : WireRouter.direction(leg.to, legs[i + 1].to),
      )) {
        if (part == null) {
          yield null;
        } else {
          path = part;
        }
      }
      if (path == null) return;
      parts.add(path);
    }
    parts.add(end.reversed.toList());
    if (legs.isNotEmpty && via.isNotEmpty) _repair(parts, legs);
    yield List.unmodifiable(
      WireRouter.simplify([
        ...start,
        for (final part in parts.skip(1)) ...part.skip(1),
      ]),
    );
  }

  static Vec2 _heading(List<Vec2> run) =>
      run.length < 2
          ? Vec2.zero
          : WireRouter.direction(run[run.length - 2], run.last);

  void _repair(List<List<Vec2>> parts, List<_Leg> legs) {
    bool retry(int i) {
      if (i == 0 || i == parts.length - 1 || _repairs == 0) return false;
      if (budget.remaining <= 0) {
        incompleteRepair = true;
        return false;
      }
      _repairs--;
      // Fixed tracks keep search costs independent of the path taken.
      final fixed = _Index<Null>();
      for (final (j, part) in parts.indexed) {
        if (j == i) continue;
        for (var k = 1; k < part.length; k++) {
          fixed.add(_bounds(part[k - 1], part[k]), null);
        }
      }
      final next = parts[i + 1];
      final path =
          _leg(
            previous: parts[i - 1],
            leg: legs[i - 1],
            exit:
                next.length < 2
                    ? Vec2.zero
                    : WireRouter.direction(next[1], next.first),
            fixed: fixed,
          ).whereType<List<Vec2>>().firstOrNull;
      if (path == null) {
        if (budget.remaining <= 0) incompleteRepair = true;
        return false;
      }
      parts[i] = path;
      return true;
    }

    // A forced U-turn can masquerade as a short loop before a clear continuation.
    for (var i = 1; i < legs.length && _repairs > 0; i++) {
      final next = parts[i + 1];
      final direction = WireRouter.direction(next.first, next.last);
      if (direction == Vec2.zero || direction != -_heading(parts[i])) continue;
      final following = parts[i + 2];
      if (following.length > 1 &&
          WireRouter.direction(following[0], following[1]) == -direction)
        continue;
      final pass = corridor.check(next.first, next.last);
      if (pass.hit != null || pass.crossings != 0) continue;
      parts[i + 1] = [next.first, next.last];
      if (!retry(i)) parts[i + 1] = next;
    }
    while (_repairs > 0) {
      final overlap = _firstOverlap(parts);
      if (overlap == null) break;
      if (!retry(overlap.last) &&
          (overlap.first == overlap.last || !retry(overlap.first)))
        break;
    }
  }

  static int _onLead(List<Vec2> lead, Iterable<Vec2> points) {
    var count = 0, i = 1;
    var start = lead.first;
    for (final p in points) {
      while (i < lead.length && !WireRouter.onSegment(start, lead[i], p)) {
        start = lead[i++];
      }
      if (i == lead.length) break;
      start = p;
      count++;
    }
    return count;
  }

  Iterable<List<Vec2>> _leads(
    WireTerminal terminal,
    RouteBox? body,
    bool first,
  ) sync* {
    final p = terminal.point, dir = terminal.direction;
    if (dir == Vec2.zero) {
      yield [p];
      return;
    }
    final vertical = dir.x == 0;
    final sign = vertical ? dir.y : dir.x;
    final origin = (vertical ? p.y : p.x) * sign;
    final edge =
        body == null
            ? origin
            : vertical
            ? (sign > 0 ? body.bottom : -body.top)
            : (sign > 0 ? body.right : -body.left);
    final line =
        math.max(
          ((origin + _eps) / _grid).floor() + 1,
          ((edge - _eps) / _grid).ceil(),
        ) *
        _grid *
        sign;
    final base = vertical ? Vec2(p.x, line) : Vec2(line, p.y);
    for (var extra = 0.0; extra <= _maxLead; extra += _grid) {
      final exit = base + dir * extra;
      final pass =
          first
              ? corridor.check(p, exit, first: true)
              : corridor.check(exit, p, last: true);
      if (pass.hit != null) return;
      final near = exit.snapped(_grid);
      if (near.distanceTo(exit) <= _eps) {
        yield [p, exit];
        return;
      }
      final delta = exit - near;
      final far = near + Vec2(delta.x.sign, delta.y.sign) * _grid;
      for (final point in [near, far]) {
        if (budget.remaining <= 0) return;
        budget.remaining--;
        if (corridor.check(exit, point).hit == null) yield [p, exit, point];
      }
    }
  }

  List<Vec2>? _elbow(Vec2 from, Vec2 to, Vec2 heading) {
    if (heading == Vec2.zero ||
        from.x == to.x ||
        from.y == to.y ||
        from.x % _grid != 0 ||
        from.y % _grid != 0 ||
        to.x % _grid != 0 ||
        to.y % _grid != 0)
      return null;
    // The incoming direction either favours one axis or forbids its reverse.
    final horizontal =
        heading.x * (to.x - from.x) > 0 || heading.y * (to.y - from.y) < 0;
    final turn = horizontal ? Vec2(to.x, from.y) : Vec2(from.x, to.y);
    if (corridor.obstacles.exits.contains(turn) ||
        corridor.obstacles.exits.contains(from))
      return null;
    for (final (a, b) in [(from, turn), (turn, to)]) {
      final pass = corridor.check(a, b);
      if (pass.hit != null || pass.crossings != 0) return null;
    }
    return [from, turn, to];
  }

  Iterable<List<Vec2>?> _leg({
    required List<Vec2> previous,
    required _Leg leg,
    required Vec2 exit,
    Vec2 onward = Vec2.zero,
    _Index<Null>? fixed,
  }) sync* {
    final span = leg.span;
    RouteBox window(double margin) => RouteBox(
      span.left - margin,
      span.top - margin,
      span.right + margin,
      span.bottom + margin,
    );
    final from = previous.last;
    final heading = _heading(previous);
    final to = leg.to;
    final distance = (to.x - from.x).abs() + (to.y - from.y).abs();
    if (distance > budget.remaining * _grid) {
      budget.remaining = 0;
      return;
    }
    if (fixed == null &&
        exit == Vec2.zero &&
        distance < budget.remaining * _grid) {
      final elbow = _elbow(from, to, heading);
      if (elbow != null) {
        // Charge the same grid states as the unopposed minimum-cost path.
        budget.remaining -= 1 + (distance / _grid).round();
        yield elbow;
        return;
      }
    }
    double estimate(Vec2 p, Vec2 incoming) {
      final dx = to.x - p.x, dy = to.y - p.y;
      if (dx == 0 && dy == 0) return 0;
      final x = Vec2(dx.sign, 0), y = Vec2(0, dy.sign);
      // Even a detour must include a step along each required axis.
      double turns(Vec2 first, Vec2 last) =>
          (incoming != Vec2.zero && incoming != first ? _bend : 0) +
          (exit != Vec2.zero && -exit != last ? _bend : 0);
      final bends =
          dx == 0
              ? turns(y, y)
              : dy == 0
              ? turns(x, x)
              : _bend + math.min(turns(x, y), turns(y, x));
      return dx.abs() + dy.abs() + bends;
    }

    var order = 0;
    var frontier = SplayTreeSet<_Step>((a, b) => a.compareTo(b));
    final initial = _Step(
      from,
      heading,
      0,
      estimate(from, heading),
      order++,
      null,
    );
    final best = {(from, heading): initial};
    frontier.add(initial);
    final rim = <_Step>{};
    var area = window(_margins.first);
    _GridLines? lines;
    void expand(_Step current) {
      final p = current.point;
      final previous = current.direction;
      for (final next in _neighbours(p, to, lines)) {
        if (next.x < area.left ||
            next.x > area.right ||
            next.y < area.top ||
            next.y > area.bottom) {
          rim.add(current);
          continue;
        }
        final direction = WireRouter.direction(p, next);
        if (next != to && WireRouter.onSegment(p, next, to)) continue;
        final done = next == to;
        if (direction == -previous || (done && direction == exit)) continue;
        final bend = previous != Vec2.zero && direction != previous;
        final turnAtEnd = done && exit != Vec2.zero && direction != -exit;
        final length = p.distanceTo(next);
        final offAxis = current.offAxis + leg.outside(p, next, length);
        var cost =
            current.cost +
            length +
            (bend ? _bend : 0) +
            (turnAtEnd ? _bend : 0);
        // A bend here can trap a later wire at the end of its short lead.
        if (bend &&
            leg.anchorLine == null &&
            corridor.obstacles.exits.contains(p) &&
            p != corridor.start.leadEnd &&
            p != corridor.end.leadEnd) {
          cost += 3 * _bend;
        }
        final key = (next, direction);
        final known = best[key];
        if (known != null && known.noWorseThan(cost, offAxis)) continue;
        final pass = corridor.check(p, next);
        if (pass.hit != null) continue;
        if (pass.crossings > 0) {
          cost += pass.crossings * _crossing;
          if (known != null && known.noWorseThan(cost, offAxis)) continue;
        }
        if (fixed != null) {
          final step = _bounds(p, next);
          if (fixed
              .near(step)
              .any((entry) => step.sharedTrack(entry.$1) != null))
            continue;
        }
        final step = _Step(
          next,
          direction,
          cost,
          estimate(next, direction),
          order++,
          bend ? current : current.previous ?? current,
          offAxis: offAxis,
          reverses: done && direction == -onward,
        );
        best[key] = step;
        frontier.add(step);
      }
    }

    RouteBox? pageBounds() {
      final page = sheet;
      return page == null
          ? null
          : RouteBox(-_grid, -_grid, page.width + _grid, page.height + _grid);
    }

    var margin = 0;
    var settled = 0;
    var work = 0;
    while (budget.remaining > 0) {
      while (frontier.isNotEmpty && budget.remaining > 0) {
        if (++work % 32 == 0) yield null;
        if (settled == _denseSteps && lines?.sparse != true) {
          // Distant obstacle edges would exhaust the budget one cell at a time.
          area = _union(pageBounds() ?? area, window(_margins.last));
          final sparse = _GridLines(sparse: true);
          for (final _ in sparse.collectSparse(
            corridor,
            area,
            from,
            to,
            fixed,
          )) {
            yield null;
          }
          lines = sparse;
          // Crowded pages can retain almost every grid line.
          frontier = SplayTreeSet<_Step>((a, b) => a.compareTo(b, weight: 2));
          for (final step in best.values) {
            if (sparse.retains(step.point)) frontier.add(step);
            if (++work % 32 == 0) yield null;
          }
        }
        final current = frontier.first;
        frontier.remove(current);
        if (current != best[(current.point, current.direction)]) continue;
        budget.remaining--;
        settled++;
        if (current.point == to) {
          yield current.path();
          return;
        }
        expand(current);
      }
      // Exhausting only the reduced graph cannot establish impossibility.
      if (lines?.sparse == true) budget.remaining = 0;
      if (budget.remaining == 0 || margin > 0 && rim.isEmpty) return;
      if (margin < _margins.length) {
        area = window(_margins[margin]);
      } else if (margin == _margins.length) {
        final pageBox = pageBounds();
        if (pageBox == null) {
          // A local preview has no obstacles outside its last window.
          budget.remaining = 0;
          return;
        }
        if (area.left <= pageBox.left &&
            area.top <= pageBox.top &&
            area.right >= pageBox.right &&
            area.bottom >= pageBox.bottom)
          return;
        area = _union(area, pageBox);
      } else {
        return;
      }
      margin++;
      final previousLines = lines;
      lines = _GridLines();
      for (final _ in lines.collect(corridor, area, from, to)) {
        yield null;
      }
      // A new outline can add an edge inside the previous window.
      final refined =
          lines._xs.length != (previousLines?._xs.length ?? 0) ||
          lines._ys.length != (previousLines?._ys.length ?? 0);
      final resume = (refined ? best.values : rim).toList();
      rim.clear();
      for (final step in resume) {
        if (step == best[(step.point, step.direction)]) expand(step);
        if (++work % 32 == 0) yield null;
      }
    }
  }

  Iterable<Vec2> _neighbours(Vec2 p, Vec2 goal, _GridLines? lines) sync* {
    final d = goal - p;
    if (d.x.abs() < _grid && d.y.abs() < _grid) {
      if (d.x == 0 || d.y == 0) {
        yield goal;
      } else {
        yield Vec2(goal.x, p.y);
        yield Vec2(p.x, goal.y);
      }
    }
    if (lines != null) {
      for (final dir in _directions) {
        if (lines.next(p, dir) case final next?) yield next;
      }
      return;
    }
    if (p.x % _grid != 0 || p.y % _grid != 0) {
      if (p.x % _grid != 0) {
        yield Vec2((p.x / _grid).floor() * _grid, p.y);
        yield Vec2((p.x / _grid).ceil() * _grid, p.y);
      }
      if (p.y % _grid != 0) {
        yield Vec2(p.x, (p.y / _grid).floor() * _grid);
        yield Vec2(p.x, (p.y / _grid).ceil() * _grid);
      }
      return;
    }
    for (final dir in _directions) {
      yield p + dir * _grid;
    }
  }
}
