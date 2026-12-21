// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'autoconnect.dart';
import 'catalog.dart';
import 'cable_assignments.dart';
import 'block_transform.dart';
import 'corner_wiring.dart';
import 'graphics.dart' show DrawingHandles;
import 'model.dart';
import 'routing.dart';
import 'wire_insertion.dart';

part 'body_regions.dart';
part 'grid_routing.dart';
part 'move_region.dart';
part 'route_obstacles.dart';
part 'schematic_move.dart';
part 'tee_move.dart';
part 'wire_edit.dart';

class WireRoute {
  const WireRoute._(
    this.points,
    this._obstruction, {
    this.missedWaypoint,
    this.unverified = false,
    this.selfOverlap,
  });
  final bool unverified;
  final List<Vec2> points;
  final Vec2? _obstruction;
  final Vec2? missedWaypoint;
  final Vec2? selfOverlap;
  Vec2? get conflict => _obstruction ?? missedWaypoint;
  EcadException? get problem {
    if (unverified) {
      return const EcadException(
        Msg.routeUnverified,
        code: unverifiedRouteCode,
      );
    }
    final point = conflict;
    return point == null ? null : noRouteAt(point);
  }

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
  _MoveRegion? _region;
  List<Wire> wires(Sheet sheet) =>
      _region?.wires(sheet) ?? AutoConnect.wires(sheet);
  int get outsideWires => _region?.outsideWires ?? 0;
  bool get unverified => _budget.truncated;
  SheetRouting forSheet(Sheet sheet) => SheetRouting._(sheet, budget: _budget);
  SheetRouting forMove(
    SheetRouting source,
    Sheet candidate,
    Set<String> moved,
  ) => SheetRouting._(
    candidate,
    budget: _budget,
    changes: _Changes(source, moved, _region),
  );
}

typedef _Trial = ({_Corridor corridor, WireRoute simple});

class _Changes {
  // Retaining the source plan would keep every earlier corner check alive.
  _Changes(SheetRouting source, this.moved, this.region)
    : routes = source._routes,
      trials = source._trials {
    _include(source);
  }

  final Map<Wire, WireRoute> routes;
  final _MoveRegion? region;
  final Map<Wire, _Trial> trials;
  final Set<String> moved;
  final _areas = _Index<Null>();
  final reused = <String>{};
  final automatic = <String, WireRoute>{};

  bool attached(Wire wire) =>
      moved.contains(wire.from.ownerId) || moved.contains(wire.to.ownerId);

  void _include(SheetRouting plan) {
    if (moved.isEmpty) return;
    for (final id in moved) {
      if (plan.bodies[id] case final body?) _areas.add(body, null);
    }
    for (final entry in plan.ports.entries) {
      if (!moved.contains(entry.key.ownerId)) continue;
      _areas.add(entry.value.lead, null);
    }
    for (final c in plan._sheet.corners) {
      if (!moved.contains(c.id)) continue;
      for (final id in c.arms) {
        _areas.add(_bounds(c.position, c.portPosition(id)!), null);
      }
    }
  }

  void prepare(SheetRouting target) {
    _include(target);
    final manual = target._sheet.wires.toSet();
    final auto = target._automatic.map((w) => w.id).toSet();
    for (final MapEntry(key: wire, value: route) in routes.entries) {
      final retained =
          wire.isAutomatic ? auto.contains(wire.id) : manual.contains(wire);
      if (attached(wire) || !retained) {
        changed(route);
      } else if (wire.isAutomatic) {
        automatic[wire.id] = route;
      }
    }
  }

  void changed(WireRoute? route) {
    if (route == null || route.conflict != null || route.unverified) return;
    final path = route.points;
    for (var i = 1; i < path.length; i++) {
      _areas.add(_bounds(path[i - 1], path[i]), null);
    }
  }

  bool untouched(Wire wire) {
    final prior = trials[wire];
    return prior != null &&
        !attached(wire) &&
        _areas.near(prior.corridor.tested).isEmpty;
  }
}

// A synchronous reader can finish the same index while a preview is paused.
class _RoutingData<T extends Object> {
  _RoutingData(Iterable<T?> steps) : _steps = steps.iterator;
  final Iterator<T?> _steps;
  T? _value;

  Iterable<void> prepare() sync* {
    while (_value == null && _steps.moveNext()) {
      _value = _steps.current;
      if (_value == null) yield null;
    }
  }

  T get value {
    if (_value == null) {
      for (final _ in prepare()) {}
    }
    return _value!;
  }
}

class SheetRouting {
  factory SheetRouting(Sheet sheet) => _cache[sheet] ??= SheetRouting._(sheet);

  static final _cache = Expando<SheetRouting>();
  SheetRouting._(
    this._sheet, {
    _Budget? budget,
    _Changes? changes,
    WireTerminal? pointer,
  }) : _previewBudget = budget,
       _changes = changes,
       _pointer = pointer;
  final _Budget? _previewBudget;
  final _Changes? _changes;
  final WireTerminal? _pointer;
  Set<String> get reused => _changes?.reused ?? const {};
  final Sheet _sheet;
  late final _pins = _RoutingData(_collectPorts());
  late final ports = _pins.value;
  late final _boxes = _RoutingData(_collectBodies());
  late final bodies = _boxes.value;
  late final _index = _RoutingData(_buildIndex());
  late final _obstacles = _index.value;

  Iterable<Null> prepareGeometry() sync* {
    for (final _ in _pins.prepare()) {
      yield null;
    }
    for (final _ in _boxes.prepare()) {
      yield null;
    }
  }

  Iterable<Null> prepareObstacles() sync* {
    for (final _ in _index.prepare()) {
      yield null;
    }
  }

  Iterable<void> prepareRoutes() sync* {
    yield* AutoConnect.prepare(_sheet);
    if (_sheet.wires.isEmpty && _automatic.isEmpty) return;
    yield* prepareObstacles();
    while (_steps.moveNext()) {
      if (_steps.current case (final wire, final route)) _routes[wire] = route;
      yield null;
    }
  }

  Iterable<Map<WireEndpoint, WireTerminal>?> _collectPorts() sync* {
    final result = <WireEndpoint, WireTerminal>{};
    var work = 0;
    for (final device in _sheet.devices) {
      if (++work % 64 == 0) yield null;
      if (device.mode != OccurrenceMode.wiring) continue;
      for (final port in geometryFor(device).ports) {
        final ref = TerminalRef(deviceId: device.id, portId: port.id);
        result[ref] = WireRouter.terminal(device, port.id)!;
        if (++work % 64 == 0) yield null;
      }
    }
    for (final marker in _sheet.continuations) {
      result[ContinuationRef(markerId: marker.id)] = WireTerminal(
        marker.position,
        direction: sideDirection(marker.direction),
      );
      if (++work % 64 == 0) yield null;
    }
    for (final corner in _sheet.corners) {
      for (final port in corner.arms) {
        result[CornerRef(cornerId: corner.id, portId: port)] = WireTerminal(
          corner.portPosition(port)!,
          direction: corner.direction(port)!,
        );
      }
      if (++work % 64 == 0) yield null;
    }
    yield UnmodifiableMapView(result);
  }

  Iterable<Map<String, RouteBox>?> _collectBodies() sync* {
    final result = <String, RouteBox>{};
    for (final device in _sheet.devices) {
      result[device.id] = WireRouter.body(device);
      if (result.length % 64 == 0) yield null;
    }
    for (final marker in _sheet.continuations) {
      result[marker.id] = WireRouter.markerBody(marker);
      if (result.length % 64 == 0) yield null;
    }
    yield UnmodifiableMapView(result);
  }

  List<Wire> get _automatic =>
      _changes?.region?.automatic(_sheet) ?? AutoConnect.automaticWires(_sheet);
  _MoveIndex? _moveIndex;

  void prepareMovePreview() {
    if (_moveIndex != null || _previewBudget != null) return;
    final owners =
        _sheet.devices.length +
        _sheet.continuations.length +
        _sheet.corners.length;
    // Moving either end of a lone wire already involves both owners.
    if (owners <= 2 && _sheet.wires.length <= 1 && _sheet.graphics.isEmpty)
      return;

    // Baseline routes must stay outside the frame budget even without a canvas.
    while (_steps.moveNext()) {
      if (_steps.current case (final wire, final route)) _routes[wire] = route;
    }
    if (_trials.length == _sheet.wires.length) _moveIndex = _MoveIndex(this);
  }

  final _routes = <Wire, WireRoute>{};
  final _trials = <Wire, _Trial>{};
  late final _steps = _plan().iterator;

  Iterable<_Obstacles?> _buildIndex() sync* {
    yield* prepareGeometry();
    final index = _Obstacles(_sheet);
    var work = 0;
    for (final entry in bodies.entries) {
      index.bodies.add(entry.value, entry.key);
      if (++work % 64 == 0) yield null;
    }
    for (final entry in ports.entries) {
      final point = entry.value.point;
      index.pins.add(_bounds(point, point), entry.key);
      index.exits.add(entry.value.leadEnd);
      if (++work % 64 == 0) yield null;
    }
    for (final corner in _sheet.corners) {
      for (final id in corner.arms) {
        index.pins.add(
          _bounds(corner.position, corner.portPosition(id)!),
          CornerRef(cornerId: corner.id, portId: id),
        );
        if (++work % 64 == 0) yield null;
      }
      if (++work % 64 == 0) yield null;
    }
    yield index;
  }

  Iterable<(Wire, WireRoute)?> _plan() sync* {
    final changes = _changes;
    changes?.prepare(this);
    (Wire, WireRoute) reserve(Wire wire, WireRoute route) {
      if (route.conflict == null && !route.unverified) {
        _obstacles.reserve(wire, route.points);
      }
      if (changes != null) {
        final old =
            wire.isAutomatic
                ? changes.automatic[wire.id]
                : changes.routes[wire];
        if (identical(old, route)) {
          changes.reused.add(wire.id);
        } else {
          changes.changed(old);
          changes.changed(route);
        }
      }
      return (wire, route);
    }

    for (final wire in _automatic) {
      yield reserve(
        wire,
        changes?.automatic[wire.id] ??
            WireRoute._([ports[wire.from]!.point, ports[wire.to]!.point], null),
      );
    }
    for (final wire in _sheet.wires) {
      final start = ports[wire.from];
      final end = ports[wire.to] ?? (wire.id == '@preview' ? _pointer : null);
      if (start == null || end == null) continue;
      final corridor = _Corridor(_obstacles, wire, start, end);
      final trial = changes?.trials[wire];
      final WireRoute simple;
      if (trial != null && !changes!.attached(wire)) {
        final previous = trial.simple;
        // A subsequent corner check must invalidate the entire reused search.
        corridor.include(trial.corridor.tested);
        simple =
            changes.untouched(wire)
                ? previous
                : _check(corridor, previous.points, previous.missedWaypoint);
      } else {
        final path = WireRouter.route(start, end, wire.waypoints);
        yield null;
        simple = _verify(corridor, path);
      }
      _trials[wire] = (corridor: corridor, simple: simple);
      if (!identical(trial?.simple, simple))
        changes?.region?.check(corridor.tested);
      // Later wires cannot displace an earlier detour or its mandatory anchors.
      if (simple.conflict == null && simple.selfOverlap == null) {
        yield reserve(wire, simple);
      } else {
        for (final route in _repair(corridor, simple)) {
          yield route == null ? null : reserve(wire, route);
        }
      }
    }
  }

  Iterable<WireRoute?> _repair(_Corridor corridor, WireRoute simple) {
    final changes = _changes;
    final wire = corridor.wire;
    if (changes != null && changes.untouched(wire)) {
      if (changes.routes[wire] case final previous?) return [previous];
    }
    return _detour(corridor, simple);
  }

  bool ambiguous(WireEndpoint ref, {WireEndpoint? except}) {
    final point = ports[ref]!.point;
    return ports.entries.any(
      (other) =>
          other.key != except &&
          other.value.point.distanceSquaredTo(point) <= 1e-12 &&
          _sheet.wiringPoint(other.key) != _sheet.wiringPoint(ref),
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
    final source = SheetRouting(sheet)..prepareMovePreview();
    final preview = RoutingPreview();
    final pointerPin = to == null ? WireTerminal(pointer) : null;
    WireRoute plan(Sheet input) {
      final routing = SheetRouting._(
        input.copyWith(wires: [...input.wires, wire]),
        budget: preview._budget,
        changes: _Changes(SheetRouting(input), const {}, preview._region),
        pointer: pointerPin,
      );
      final result = routing.route(wire);
      if (!preview.unverified || result.unverified) return result;
      // A provisional earlier route can change the last wire even if it is straight.
      return WireRoute._(
        result.points,
        result._obstruction,
        missedWaypoint: result.missedWaypoint,
        unverified: true,
        selfOverlap: result.selfOverlap,
      );
    }

    final start = source.ports[from], end = pointerPin ?? source.ports[to];
    if (start == null || end == null) return const WireRoute._([], null);
    if (source._moveIndex case final index?) {
      // Only replacing an automatic connection can affect the earlier wires.
      if (!index.automaticEnds.contains(from) &&
          !index.automaticEnds.contains(to)) {
        final corridor = _Corridor(source._obstacles, wire, start, end);
        final simple = source._verify(
          corridor,
          WireRouter.route(start, end, wire.waypoints),
        );
        if (simple.conflict == null && simple.selfOverlap == null)
          return simple;
        return source._search(
          _GridRouter(corridor, preview._budget, sheet),
          simple,
        );
      }
      final region = _MoveRegion(index);
      preview._region = region;
      var local = region.connection(wire, start, end);
      while (local != null) {
        final result = plan(local);
        if (region.complete) return result;
        local = region.collect();
      }
      preview._region = null;
    }
    return plan(sheet);
  }

  WireRoute route(Wire wire) => _routes[wire] ?? _advance(wire).last!;

  Iterable<WireRoute?> routeSteps(Wire wire) sync* {
    if (_routes[wire] case final cached?) {
      yield cached;
      return;
    }
    for (final _ in _index.prepare()) {
      yield null;
    }
    if (_changes?.region == null) {
      for (final _ in AutoConnect.prepare(_sheet)) {
        yield null;
      }
    }
    if (!_routes.containsKey(wire)) yield null;
    yield* _advance(wire);
  }

  Iterable<WireRoute?> _advance(Wire wire) sync* {
    while (!_routes.containsKey(wire) && _steps.moveNext()) {
      if (_steps.current case (final planned, final route)) {
        _routes[planned] = route;
      }
      if (!_routes.containsKey(wire)) yield null;
    }
    if (_routes[wire] case final cached?) {
      yield cached;
      return;
    }
    if (ports[wire.from] == null || ports[wire.to] == null) {
      yield const WireRoute._([], null);
      return;
    }
    if (wire.isAutomatic) {
      yield WireRoute._([ports[wire.from]!.point, ports[wire.to]!.point], null);
      return;
    }
    final wires = _sheet.wires.toList();
    final index = wires.indexWhere((old) => old.id == wire.id);
    if (index < 0) {
      wires.add(wire);
    } else {
      wires[index] = wire;
    }
    yield* SheetRouting._(
      _sheet.copyWith(wires: wires),
      budget: _previewBudget,
    ).routeSteps(wire);
  }

  WireRoute _verify(_Corridor corridor, List<Vec2> path) => _check(
    corridor,
    path,
    WireRoute._firstMissed(path, corridor.wire.waypoints),
  );

  WireRoute _check(_Corridor corridor, List<Vec2> path, Vec2? missed) {
    final hit = _conflict(corridor, path);
    final overlap =
        hit == null && missed == null && path.length > 2
            ? _firstOverlap([path])?.point
            : null;
    return WireRoute._(path, hit, missedWaypoint: missed, selfOverlap: overlap);
  }

  Iterable<WireRoute?> _detour(_Corridor corridor, WireRoute simple) {
    final budget = _previewBudget ?? _Budget.forSheet(_sheet);
    final grid = _GridRouter(
      corridor,
      budget,
      _changes?.region == null ? _sheet : null,
    );
    final region = _changes?.region;
    if (region != null) {
      return [region.detour(grid, bodies, simple, () => _search(grid, simple))];
    }
    return _searchSteps(grid, simple);
  }

  WireRoute _search(_GridRouter grid, WireRoute simple) =>
      _searchSteps(grid, simple).last!;

  Iterable<WireRoute?> _searchSteps(_GridRouter grid, WireRoute simple) sync* {
    final corridor = grid.corridor;
    final budget = grid.budget;
    for (final path in grid.routes(bodies)) {
      if (path == null) {
        yield null;
        continue;
      }
      final result = _verify(corridor, path);
      if (result.conflict != null) continue;
      if (grid.incompleteRepair && budget.preview) {
        budget.truncated = true;
        yield WireRoute._(path, null, unverified: true);
        return;
      }
      yield simple.selfOverlap != null && result.selfOverlap != null
          ? simple
          : result;
      return;
    }
    if (budget.remaining <= 0) {
      if (!budget.preview) {
        yield simple.conflict == null
            ? simple
            : WireRoute._(const [], simple.conflict, unverified: true);
        return;
      }
      budget.truncated = true;
      yield WireRoute._(
        simple.points,
        simple.conflict,
        missedWaypoint: simple.missedWaypoint,
        unverified: true,
      );
      return;
    }
    yield simple;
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

const noRouteCode = 'no_route';
const unverifiedRouteCode = 'route_unverified';

EcadException noRouteAt(Vec2 point) =>
    EcadException(Msg.noRoute(point.x, point.y), code: noRouteCode);
