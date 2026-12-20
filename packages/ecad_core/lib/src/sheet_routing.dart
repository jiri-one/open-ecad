// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'model.dart';
import 'routing.dart';

class WireRoute {
  const WireRoute._(this.points, this._obstruction, [this.missedWaypoint]);
  final List<Vec2> points;
  final Vec2? _obstruction;
  final Vec2? missedWaypoint;
  Vec2? get conflict => _obstruction ?? missedWaypoint;

  static Vec2? _firstMissed(List<Vec2> points, List<Vec2> via) {
    if (via.isEmpty) return null;
    if (points.length < 2) return via.first;
    var segment = 1;
    var previous = points.first;
    for (final point in via) {
      while (segment < points.length) {
        final end = points[segment];
        if (WireRouter.onSegment(previous, end, point)) break;
        previous = end;
        segment++;
      }
      if (segment == points.length) return point;
      previous = point;
    }
    return null;
  }
}

class SheetRouting {
  factory SheetRouting(Sheet sheet) => _cache[sheet] ??= SheetRouting._(sheet);
  static final _cache = Expando<SheetRouting>();
  SheetRouting._(this._sheet);
  final Sheet _sheet;
  late final ports = Map<WireEndpoint, WireTerminal>.unmodifiable({
    for (final device in _sheet.devices)
      if (device.mode == OccurrenceMode.wiring)
        for (final port in geometryFor(device).ports)
          TerminalRef(deviceId: device.id, portId: port.id):
              WireRouter.terminal(device, port.id)!,
    for (final marker in _sheet.continuations)
      ContinuationRef(markerId: marker.id): WireTerminal(
        marker.position,
        direction: sideDirection(marker.direction),
      ),
    for (final corner in _sheet.corners)
      for (final port in ConnectionCorner.portIds)
        CornerRef(cornerId: corner.id, portId: port): WireTerminal(
          corner.portPosition(port)!,
          direction: corner.direction(port)!,
        ),
  });
  late final bodies = Map<String, RouteBox>.unmodifiable({
    for (final device in _sheet.devices) device.id: WireRouter.body(device),
    for (final marker in _sheet.continuations)
      marker.id: WireRouter.markerBody(marker),
  });
  final _routes = <Wire, WireRoute>{};

  bool ambiguous(WireEndpoint ref, {WireEndpoint? except}) {
    final point = ports[ref]!.point;
    return ports.entries.any(
      (other) =>
          other.key != except &&
          other.key != ref &&
          other.value.point.distanceSquaredTo(point) <= 1e-12,
    );
  }

  WireRoute route(Wire wire) =>
      wire.isAutomatic ? _route(wire) : _routes[wire] ??= _route(wire);

  WireRoute _route(Wire wire) {
    final start = ports[wire.from], end = ports[wire.to];
    if (start == null || end == null) return const WireRoute._([], null);
    if (wire.isAutomatic) return WireRoute._([start.point, end.point], null);
    final path = WireRouter.route(start, end, wire.waypoints);
    return WireRoute._(
      path,
      _conflict(wire, path, start, end),
      WireRoute._firstMissed(path, wire.waypoints),
    );
  }

  Vec2? _conflict(
    Wire wire,
    List<Vec2> path,
    WireTerminal start,
    WireTerminal end,
  ) {
    if (path.length < 2) {
      return start.point == end.point && start.direction == -end.direction
          ? null
          : start.point;
    }
    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final first = i == 1, last = i == path.length - 1;
      final direction = WireRouter.direction(a, b);
      if (direction == Vec2.zero || (first && direction != start.direction)) {
        return a;
      }
      if (last && direction != -end.direction) return b;
      final hit = obstruction(
        a,
        b,
        from: first ? wire.from : null,
        to: last ? wire.to : null,
      );
      if (hit != null) return hit;
    }
    return null;
  }

  // A recessed pin may leave its own outline on the first straight run only.
  Vec2? obstruction(Vec2 a, Vec2 b, {WireEndpoint? from, WireEndpoint? to}) {
    for (final entry in bodies.entries) {
      final box = entry.value;
      if (!box.crosses(a, b)) continue;
      if (entry.key == from?.ownerId && !box.contains(b) ||
          entry.key == to?.ownerId && !box.contains(a))
        continue;
      Vec2 clip(Vec2 p) =>
          Vec2(p.x.clamp(box.left, box.right), p.y.clamp(box.top, box.bottom));
      return (clip(a) + clip(b)) / 2;
    }
    return null;
  }
}

const noRoute = EcadException(
  'Pro vodič nelze najít volnou trasu. Posuňte přístroj nebo upravte lomové body.',
  code: 'no_route',
);
