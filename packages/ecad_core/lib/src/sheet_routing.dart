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

class RoutingPreview {
  RoutingPreview({int limit = 1200}) : _budget = _Budget(limit);
  final _Budget _budget;
  bool get unverified => _budget.truncated;
  SheetRouting forSheet(Sheet sheet) => SheetRouting._(sheet, _budget);
}

class SheetRouting {
  factory SheetRouting(Sheet sheet) => _cache[sheet] ??= SheetRouting._(sheet);
  static final _cache = Expando<SheetRouting>();
  SheetRouting._(this._sheet, [this._previewBudget]);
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

  Map<Wire, WireRoute> _plan({WireTerminal? pointer}) {
    final routes = <Wire, WireRoute>{};
    void reserve(Wire wire, WireRoute route) {
      routes[wire] = route;
      if (route.conflict == null && !route.unverified) {
        _obstacles.reserve(wire, route.points);
      }
    }

    for (final wire in AutoConnect.automaticWires(_sheet)) {
      reserve(
        wire,
        WireRoute._([ports[wire.from]!.point, ports[wire.to]!.point], null),
      );
    }
    // A detour must not occupy the exit of a later, already clear wire.
    final pending = <(_Corridor, WireRoute)>[];
    for (final wire in _sheet.wires) {
      final start = ports[wire.from];
      final end = ports[wire.to] ?? (wire.id == '@preview' ? pointer : null);
      if (start == null || end == null) continue;
      final corridor = _Corridor(_obstacles, wire, start, end);
      final simple = _verify(
        corridor,
        WireRouter.route(start, end, wire.waypoints),
      );
      if (simple.conflict == null) {
        reserve(wire, simple);
      } else {
        pending.add((corridor, simple));
      }
    }
    for (final (corridor, simple) in pending) {
      reserve(corridor.wire, _detour(corridor, simple));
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
    final routing = RoutingPreview().forSheet(
      sheet.copyWith(wires: [...sheet.wires, wire]),
    );
    return routing._plan(
          pointer: to == null ? WireTerminal(pointer) : null,
        )[wire] ??
        const WireRoute._([], null);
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
    final wires = _sheet.wires.toList();
    final index = wires.indexWhere((old) => old.id == wire.id);
    if (index < 0) {
      wires.add(wire);
    } else {
      wires[index] = wire;
    }
    return SheetRouting._(
      _sheet.copyWith(wires: wires),
      _previewBudget,
    ).route(wire);
  }

  WireRoute _verify(_Corridor corridor, List<Vec2> path) => WireRoute._(
    path,
    _conflict(corridor, path),
    WireRoute._firstMissed(path, corridor.wire.waypoints),
  );

  WireRoute _detour(_Corridor corridor, WireRoute simple) {
    final budget = _previewBudget ?? _Budget(16000);
    final path = _GridRouter(corridor, budget).route(bodies);
    if (path != null) {
      final result = _verify(corridor, path);
      if (result.conflict == null) return result;
    }
    if (budget.remaining <= 0) {
      if (_previewBudget == null) return WireRoute._(const [], simple.conflict);
      budget.truncated = true;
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
