// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

Wire _withAnchors(Wire wire, List<Vec2> via) {
  int? keep(int? limit, {required bool from}) {
    if (limit == null || limit >= via.length) return null;
    final old = wire.waypoints;
    for (var i = 0; i <= limit; i++) {
      if (old[from ? i : old.length - i - 1] !=
          via[from ? i : via.length - i - 1])
        return null;
    }
    return limit;
  }

  return wire.copyWith(
    waypoints: via,
    fromLeadLimit: keep(wire.fromLeadLimit, from: true),
    toLeadLimit: keep(wire.toLeadLimit, from: false),
  );
}

class WireEdit {
  WireEdit._(this.sheet, this.original, [this._replacement]);

  static WireEdit? straighten(Sheet sheet, Wire wire) {
    if (wire.isAutomatic ||
        wire.waypoints.isEmpty ||
        !sheet.wires.contains(wire))
      return null;
    return WireEdit._(sheet, wire);
  }

  final Sheet sheet;
  final Wire original;
  final Wire? _replacement;
  late final Wire wire = _replacement ?? _straightened();

  Wire _straightened() {
    final plan = SheetRouting(sheet);
    final current = plan.route(original);
    if (current.problem != null) return original.copyWith(waypoints: const []);
    final path = current.points;
    if (path.length < 2) return original;

    // Check shortcuts against the other routes without reserving the wire itself.
    final obstacles = plan._buildIndex().last!;
    for (final other in AutoConnect.wires(sheet)) {
      if (other == original) continue;
      final route = plan.route(other);
      if (route.problem == null) obstacles.reserve(other, route.points);
    }
    final corridor = _Corridor(
      obstacles,
      original,
      plan.ports[original.from]!,
      plan.ports[original.to]!,
    );
    final kept = <Vec2>[];
    for (var i = 0; i < path.length; i++) {
      kept.add(path[i]);
      for (var j = path.length - 1; j >= i + 3; j--) {
        final direction = WireRouter.direction(path[i], path[j]);
        if (direction == Vec2.zero ||
            i == 0 && direction != corridor.start.direction ||
            j == path.length - 1 && direction != -corridor.end.direction)
          continue;
        final passage = corridor.check(
          path[i],
          path[j],
          first: i == 0,
          last: j == path.length - 1,
        );
        if (passage.hit != null) continue;
        i = j - 1;
        break;
      }
    }
    final target = WireRouter.simplify(kept);
    if (target.length < 2) return original;
    final bends = target.skip(1).take(target.length - 2).toSet();
    final via = original.waypoints.where(bends.contains).toList();
    if (via.length == original.waypoints.length) return original;
    final edited = _withAnchors(original, via);
    // Removing an anchor must not let A* choose a different detour.
    final result = plan.route(edited);
    if (result.problem != null || result.points.length != target.length)
      return original;
    for (var i = 0; i < target.length; i++) {
      if (result.points[i] != target[i]) return original;
    }
    return edited;
  }

  late final MovePreview preview = MovePreview._plan(
    sheet,
    const {},
    null,
    false,
    0,
    edit: this,
  );
}

class WireSegmentDrag {
  WireSegmentDrag._(
    this._sheet,
    this.wire,
    this._start,
    this._end,
    this._before,
    this._after,
  );

  final Sheet _sheet;
  final Wire wire;
  final Vec2 _start, _end;
  final List<Vec2> _before, _after;
  bool get vertical => (_end.x - _start.x).abs() < WireRouter.tolerance;

  static WireSegmentDrag? pick(Sheet sheet, Wire wire, Vec2 point) {
    if (wire.isAutomatic || !sheet.wires.contains(wire)) return null;
    final route = SheetRouting(sheet).route(wire);
    final path = route.points;
    if (path.length < 2 || route.missedWaypoint != null) return null;
    var best = double.infinity;
    var segment = 0;
    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final closest = Vec2(
        point.x.clamp(math.min(a.x, b.x), math.max(a.x, b.x)),
        point.y.clamp(math.min(a.y, b.y), math.max(a.y, b.y)),
      );
      final d = point.distanceSquaredTo(closest);
      if (d < best) {
        best = d;
        segment = i;
      }
    }
    if (segment == 0) return null;
    final a = path[segment - 1], b = path[segment];
    final axis = WireRouter.direction(a, b);
    if (axis == Vec2.zero) return null;
    var start = a, end = b;
    final before = <Vec2>[], after = <Vec2>[];
    var leg = 1;
    var previous = path.first;
    // An unpinned bend could otherwise shift with the router's new midpoint.
    void preserveBend() {
      if (leg >= path.length - 1) return;
      final side = leg < segment ? before : after;
      if (side.lastOrNull != path[leg]) side.add(path[leg]);
    }

    // A collinear anchor can divide the visible stroke without making a bend.
    for (final p in wire.waypoints) {
      while (leg < path.length &&
          !WireRouter.onSegment(previous, path[leg], p)) {
        preserveBend();
        previous = path[leg++];
      }
      if (leg == path.length) return null;
      previous = p;
      if (leg < segment || leg == segment && p == a) {
        before.add(p);
      } else if (leg > segment || p == b) {
        after.add(p);
      } else if ((p.x - point.x) * axis.x + (p.y - point.y) * axis.y <= 0) {
        start = p;
        before.add(p);
      } else {
        if (end == b) end = p;
        after.add(p);
      }
    }
    while (leg < path.length - 1) {
      preserveBend();
      leg++;
    }
    if (segment > 1 && start == a && before.lastOrNull == a) {
      before.removeLast();
    }
    if (segment < path.length - 1 && end == b && after.firstOrNull == b) {
      after.removeAt(0);
    }
    // A terminal still needs a short exit along its normal.
    final lead =
        axis * math.min(WireRouter.clearance, start.distanceTo(end) / 3);
    if (segment == 1 && start == a) start += lead;
    if (segment == path.length - 1 && end == b) end -= lead;
    if (start.distanceTo(end) < WireRouter.tolerance) return null;
    return WireSegmentDrag._(sheet, wire, start, end, before, after);
  }

  WireEdit? move(Vec2 delta) {
    final shift = vertical ? Vec2(delta.x, 0) : Vec2(0, delta.y);
    if (!shift.length.isFinite || shift.length < WireRouter.tolerance)
      return null;
    final a = _start + shift, b = _end + shift;
    final ports = SheetRouting(_sheet).ports;
    // A collapsed step can leave an overlapping return along the moved leg.
    var folded = false;
    List<Vec2> trim(List<Vec2> side, Vec2 p, Vec2 q) {
      if (side.length < 2 || side.first != p) return side;
      final axis = WireRouter.direction(p, q);
      var i = 0;
      while (i + 1 < side.length &&
          WireRouter.direction(p, side[i + 1]) == axis) {
        i++;
        if (side[i] == q) {
          folded = true;
          return side.sublist(i + 1);
        }
        if (!WireRouter.onSegment(p, q, side[i])) break;
      }
      return side.sublist(i);
    }

    final before = trim(_before.reversed.toList(), a, b).reversed;
    final after = trim(_after, b, a);
    final raw = [
      ports[wire.from]!.point,
      ...before,
      if (!folded) ...[a, b],
      ...after,
      ports[wire.to]!.point,
    ];
    final turns = WireRouter.simplify(raw).toSet();
    final anchors = wire.waypoints.toSet();
    final via = <Vec2>[];
    void add(Vec2 p, {bool moved = false}) {
      if (p == via.lastOrNull) return;
      if (turns.contains(p) || !moved && anchors.contains(p)) via.add(p);
    }

    before.forEach(add);
    if (!folded) {
      add(a, moved: true);
      add(b, moved: true);
    }
    after.forEach(add);
    final changed = _withAnchors(wire, via);
    return WireEdit._(_sheet, wire, changed);
  }
}
