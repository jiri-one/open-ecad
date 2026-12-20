// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

class WireEdit {
  WireEdit._(this.sheet, this.original, this.wire);

  static WireEdit? straighten(Sheet sheet, Wire wire) {
    if (wire.isAutomatic ||
        wire.waypoints.isEmpty ||
        !sheet.wires.contains(wire))
      return null;
    return WireEdit._(sheet, wire, wire.copyWith(waypoints: const []));
  }

  final Sheet sheet;
  final Wire original, wire;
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
    // A collinear anchor can divide the visible stroke without making a bend.
    for (final p in wire.waypoints) {
      while (leg < path.length &&
          !WireRouter.onSegment(previous, path[leg], p)) {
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
    final prev = _before.lastOrNull ?? ports[wire.from]!.point;
    final next = _after.firstOrNull ?? ports[wire.to]!.point;
    bool redundant(Vec2 p, Vec2 q, Vec2 r) =>
        (p.x == r.x || p.y == r.y) && WireRouter.onSegment(p, r, q);
    final via = [
      ..._before,
      if (!redundant(prev, a, b)) a,
      if (!redundant(a, b, next)) b,
      ..._after,
    ];
    int? keep(int? limit, int count) =>
        limit != null && limit < count ? limit : null;
    final changed = wire.copyWith(
      waypoints: via,
      fromLeadLimit: keep(wire.fromLeadLimit, _before.length),
      toLeadLimit: keep(wire.toLeadLimit, _after.length),
    );
    return WireEdit._(_sheet, wire, changed);
  }
}
