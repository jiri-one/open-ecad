// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';
import 'dart:math' as math;

import 'autoconnect.dart';
import 'catalog.dart';
import 'model.dart';
import 'routing.dart';

part 'grid_routing.dart';
part 'route_obstacles.dart';

class WireRoute {
  const WireRoute._(
    this.points,
    this._obstruction, [
    this.missedWaypoint,
    this.unverified = false,
  ]);
  final bool unverified;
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
  SheetRouting._(this._sheet) : _previewBudget = null;
  SheetRouting.preview(this._sheet, {int limit = 400})
    : _previewBudget = _Budget(limit);
  final _Budget? _previewBudget;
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
  late final _obstacles = _index();
  late final _routes = _plan();

  _Obstacles _index() {
    final index = _Obstacles();
    for (final entry in bodies.entries) {
      index.bodies.add(entry.value, entry.key);
    }
    for (final entry in ports.entries) {
      final point = entry.value.point;
      index.pins.add(_bounds(point, point), entry.key);
    }
    for (final corner in _sheet.corners) {
      for (final id in ConnectionCorner.portIds) {
        index.pins.add(
          _bounds(corner.position, corner.portPosition(id)!),
          CornerRef(cornerId: corner.id, portId: id),
        );
      }
    }
    return index;
  }

  Map<Wire, WireRoute> _plan() {
    final routes = <Wire, WireRoute>{};
    // Fixed automatic runs go first, then manual wires in document order.
    for (final wire in [
      ...AutoConnect.automaticWires(_sheet),
      ..._sheet.wires,
    ]) {
      final start = ports[wire.from], end = ports[wire.to];
      if (start == null || end == null) continue;
      final route =
          wire.isAutomatic
              ? WireRoute._([start.point, end.point], null)
              : _route(wire, start, end);
      routes[wire] = route;
      _obstacles.reserve(wire, route.points);
    }
    return routes;
  }

  bool ambiguous(WireEndpoint ref, {WireEndpoint? except}) {
    final point = ports[ref]!.point;
    return ports.entries.any(
      (other) =>
          other.key != except &&
          other.key != ref &&
          other.value.point.distanceSquaredTo(point) <= 1e-12,
    );
  }

  static WireRoute previewConnection(
    Sheet sheet,
    WireEndpoint from,
    Vec2 pointer, {
    WireEndpoint? to,
    List<Vec2> via = const [],
  }) {
    final wire = Wire(
      id: '@preview',
      from: from,
      to: to ?? const ContinuationRef(markerId: ''),
      waypoints: via,
    );
    final routing = SheetRouting.preview(
      sheet.copyWith(wires: [...sheet.wires, wire]),
    );
    final start = routing.ports[from];
    if (start == null) return const WireRoute._([], null);
    if (to != null) return routing.route(wire);
    // The prospective wire occupies its start pin even before the second click.
    routing._plan();
    return routing._route(wire, start, WireTerminal(pointer));
  }

  WireRoute route(Wire wire) {
    final result = _routes[wire];
    if (result != null) return result;
    if (ports[wire.from] == null || ports[wire.to] == null) {
      return const WireRoute._([], null);
    }
    if (wire.isAutomatic) {
      return WireRoute._([
        ports[wire.from]!.point,
        ports[wire.to]!.point,
      ], null);
    }
    final candidate = _sheet.copyWith(
      wires: [
        for (final old in _sheet.wires)
          if (old.id != wire.id) old,
        wire,
      ],
    );
    return SheetRouting(candidate).route(wire);
  }

  WireRoute _route(Wire wire, WireTerminal start, WireTerminal end) {
    final corridor = _Corridor(_obstacles, wire, start, end);
    WireRoute verify(List<Vec2> path) => WireRoute._(
      path,
      _conflict(corridor, path),
      WireRoute._firstMissed(path, wire.waypoints),
    );
    final simple = verify(WireRouter.route(start, end, wire.waypoints));
    if (simple.conflict == null) return simple;
    final budget = _previewBudget ?? _Budget(16000);
    final path = _GridRouter(corridor, budget).route(bodies);
    if (path != null) {
      final result = verify(path);
      if (result.conflict == null) return result;
    }
    if (budget.remaining <= 0) {
      if (_previewBudget == null) return WireRoute._(const [], simple.conflict);
      return WireRoute._(
        simple.points,
        simple.conflict,
        simple.missedWaypoint,
        true,
      );
    }
    return simple;
  }

  Vec2? _conflict(_Corridor corridor, List<Vec2> path) {
    final start = corridor.start, end = corridor.end;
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
      if (last && end.direction != Vec2.zero && direction != -end.direction)
        return b;
      final hit = corridor.check(a, b, first: first, last: last).hit;
      if (hit != null) return hit;
    }
    return null;
  }

  Vec2? obstruction(Vec2 a, Vec2 b, {WireEndpoint? from, WireEndpoint? to}) =>
      _obstacles.obstruction(a, b, _bounds(a, b), from, to);
}

const noRoute = EcadException(
  'Pro vodič nelze najít volnou trasu. Posuňte přístroj nebo upravte lomové body.',
  code: 'no_route',
);
