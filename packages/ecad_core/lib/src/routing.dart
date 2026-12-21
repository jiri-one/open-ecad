// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'catalog.dart';
import 'model.dart';

/// Axis-aligned area in sheet units.
class RouteBox {
  const RouteBox(this.left, this.top, this.right, this.bottom);
  final double left;
  final double top;
  final double right;
  final double bottom;

  bool contains(Vec2 point) => WireRouter._inside(this, point);

  /// Whether an orthogonal segment enters the interior. Running along the
  /// outline is allowed because terminals lie on it.
  bool crosses(Vec2 a, Vec2 b) {
    const e = WireRouter._epsilon;
    if ((a.x - b.x).abs() < e) {
      return a.x > left + e &&
          a.x < right - e &&
          math.max(a.y, b.y) > top + e &&
          math.min(a.y, b.y) < bottom - e;
    }
    return a.y > top + e &&
        a.y < bottom - e &&
        math.max(a.x, b.x) > left + e &&
        math.min(a.x, b.x) < right - e;
  }
}

/// One end of a route. A free point has no direction and no body.
class WireTerminal {
  const WireTerminal(this.point, {this.direction = Vec2.zero, this.body});
  final Vec2 point;

  /// Unit axis vector pointing away from the symbol.
  final Vec2 direction;
  final RouteBox? body;
}

abstract final class WireRouter {
  /// Preferred distance from a terminal or symbol body before a turn.
  static const clearance = 10.0;
  // Shorter runs collapse during routing.
  static const tolerance = 0.01;
  static const _epsilon = tolerance;
  static const _grid = 10.0;
  static const _maxBends = 4;

  /// Null for a port the device kind does not define.
  static WireTerminal? terminal(Device device, String portId) {
    final definition = geometryFor(device);
    final port = definition.portById(portId);
    if (port == null) return null;
    final transform = device.transform;
    return WireTerminal(
      transform.toWorld(port.position),
      direction: _axis(transform.vector(port.direction ?? port.position)),
      body: _body(device, definition),
    );
  }

  static RouteBox markerBody(ContinuationMarker marker) =>
      _bounds(marker.symbolOrigin, marker.rotation, marker.definition);

  static RouteBox body(Device device) =>
      _bounds(device.position, device.rotation, geometryFor(device));

  static RouteBox _bounds(
    Vec2 position,
    double rotation,
    SymbolGeometry geometry,
  ) {
    final cos = math.cos(rotation * math.pi / 180).abs();
    final sin = math.sin(rotation * math.pi / 180).abs();
    final halfWidth = (geometry.width * cos + geometry.height * sin) / 2;
    final halfHeight = (geometry.width * sin + geometry.height * cos) / 2;
    return RouteBox(
      position.x - halfWidth,
      position.y - halfHeight,
      position.x + halfWidth,
      position.y + halfHeight,
    );
  }

  /// Empty when an endpoint cannot be resolved.
  static WireTerminal? endpoint(
    WireEndpoint ref,
    Map<String, Device> devices, [
    Map<String, ContinuationMarker> markers = const {},
    Map<String, ConnectionCorner> corners = const {},
  ]) {
    switch (ref) {
      case CornerRef(:final cornerId, :final portId):
        final corner = corners[cornerId];
        final point = corner?.portPosition(portId);
        return point == null
            ? null
            : WireTerminal(point, direction: corner!.direction(portId)!);
      case TerminalRef(:final deviceId, :final portId):
        final device = devices[deviceId];
        return device == null || device.mode == OccurrenceMode.reference
            ? null
            : terminal(device, portId);
      case ContinuationRef(:final markerId):
        final marker = markers[markerId];
        return marker == null
            ? null
            : WireTerminal(
              marker.position,
              direction: sideDirection(marker.direction),
            );
    }
  }

  static List<Vec2> path(
    Wire wire,
    Map<String, Device> devices, [
    Map<String, ContinuationMarker> markers = const {},
    Map<String, ConnectionCorner> corners = const {},
  ]) {
    final start = endpoint(wire.from, devices, markers, corners);
    final end = endpoint(wire.to, devices, markers, corners);
    if (start == null || end == null) return const [];
    if (wire.isAutomatic) return [start.point, end.point];
    return route(start, end, wire.waypoints);
  }

  /// Visits [waypoints] in order. A turn that only goes back over the same
  /// line is dropped, so a stale waypoint cannot leave a dangling stub.
  ///
  /// Waypoints that cannot be visited without crossing a connected symbol or
  /// reaching a terminal from the wrong side are ignored: first those inside
  /// a symbol, then all. Only overlapping symbols keep the best-effort path.
  static List<Vec2> route(
    WireTerminal start,
    WireTerminal end, [
    List<Vec2> waypoints = const [],
  ]) {
    final routed = _through(start, end, waypoints);
    if (waypoints.isEmpty || _sound(routed, start, end)) return routed;
    final outside = [
      for (final point in waypoints)
        if (!_inside(start.body, point) && !_inside(end.body, point)) point,
    ];
    for (final hints in [
      if (outside.isNotEmpty && outside.length < waypoints.length) outside,
      const <Vec2>[],
    ]) {
      final retry = _through(start, end, hints);
      if (_sound(retry, start, end)) return retry;
    }
    return routed;
  }

  /// Validity is judged on the joined, simplified path: legs that are each
  /// valid can still merge into a turn that enters a terminal sideways.
  static bool _sound(List<Vec2> path, WireTerminal start, WireTerminal end) =>
      _fits(path, start.direction, end.direction, [
        if (start.body != null) start.body!,
        if (end.body != null) end.body!,
      ]);

  static bool _inside(RouteBox? box, Vec2 point) =>
      box != null &&
      point.x > box.left + _epsilon &&
      point.x < box.right - _epsilon &&
      point.y > box.top + _epsilon &&
      point.y < box.bottom - _epsilon;

  static List<Vec2> _through(
    WireTerminal start,
    WireTerminal end,
    List<Vec2> waypoints,
  ) {
    final bodies = <RouteBox>[
      if (start.body != null) start.body!,
      if (end.body != null) end.body!,
    ];
    // Waypoints on a terminal would hide its direction from the next leg.
    var from = 0;
    var to = waypoints.length;
    while (from < to && _near(waypoints[from], start.point)) {
      from++;
    }
    while (to > from && _near(waypoints[to - 1], end.point)) {
      to--;
    }
    final anchors = [start.point, ...waypoints.sublist(from, to), end.point];
    final points = <Vec2>[start.point];
    var heading = start.direction;
    for (var i = 1; i < anchors.length; i++) {
      final leg = _leg(
        anchors[i - 1],
        anchors[i],
        heading: heading,
        departure: i == 1 ? start.direction : Vec2.zero,
        arrival: i == anchors.length - 1 ? end.direction : Vec2.zero,
        bodies: bodies,
      );
      points.addAll(leg.skip(1));
      final turn = direction(leg[leg.length - 2], leg.last);
      if (turn != Vec2.zero) heading = turn;
    }
    return List.unmodifiable(simplify(points));
  }

  // Only the adjacent bends follow an endpoint so shared branches stay in place.
  static Wire follow(
    Wire wire,
    Map<String, Device> before,
    Map<String, Device> after, {
    WireEndpoint? newFrom,
    WireEndpoint? newTo,
    Map<String, ContinuationMarker> beforeMarkers = const {},
    Map<String, ContinuationMarker> afterMarkers = const {},
    Map<String, ConnectionCorner> beforeCorners = const {},
    Map<String, ConnectionCorner> afterCorners = const {},
  }) {
    if (wire.waypoints.isEmpty) return wire;
    final oldStart = endpoint(wire.from, before, beforeMarkers, beforeCorners);
    final newStart = endpoint(
      newFrom ?? wire.from,
      after,
      afterMarkers,
      afterCorners,
    );
    final oldEnd = endpoint(wire.to, before, beforeMarkers, beforeCorners);
    final newEnd = endpoint(
      newTo ?? wire.to,
      after,
      afterMarkers,
      afterCorners,
    );
    if (oldStart == null ||
        newStart == null ||
        oldEnd == null ||
        newEnd == null) {
      return wire;
    }
    // Repeated turns must preserve the original sheet anchors.
    bool turnedInPlace(WireEndpoint ref) {
      final id = ref.ownerId;
      return switch (ref) {
        TerminalRef() =>
          before[id]?.rotation != after[id]?.rotation &&
              before[id]?.position == after[id]?.position,
        ContinuationRef() =>
          beforeMarkers[id]?.direction != afterMarkers[id]?.direction &&
              beforeMarkers[id]?.position == afterMarkers[id]?.position,
        CornerRef() =>
          beforeCorners[id]?.orientation != afterCorners[id]?.orientation &&
              beforeCorners[id]?.position == afterCorners[id]?.position,
      };
    }

    final startChanged =
        !_same(oldStart, newStart) && !turnedInPlace(wire.from);
    final endChanged = !_same(oldEnd, newEnd) && !turnedInPlace(wire.to);
    if (!startChanged && !endChanged) return wire;
    final original = wire.waypoints;
    Device? mirrored(WireEndpoint ref) {
      if (ref is! TerminalRef) return null;
      final a = before[ref.deviceId]!, b = after[ref.deviceId]!;
      return a.mirrored != b.mirrored &&
              a.rotation == b.rotation &&
              a.position == b.position
          ? a
          : null;
    }

    final start = startChanged ? mirrored(wire.from) : null;
    final end = endChanged ? mirrored(wire.to) : null;
    if ((!startChanged || start != null) && (!endChanged || end != null)) {
      final points = [...original];
      var fromLimit = wire.fromLeadLimit, toLimit = wire.toLeadLimit;
      void fromStart() {
        if (start != null) {
          fromLimit = _mirrorLead(
            points,
            start,
            oldStart,
            newStart,
            false,
            fromLimit,
          );
        }
      }

      void fromEnd() {
        if (end != null) {
          toLimit = _mirrorLead(points, end, oldEnd, newEnd, true, toLimit);
        }
      }

      // A shared bend must see the two reflections in reverse order on the way back.
      if (start?.mirrored == true) {
        fromEnd();
        fromStart();
      } else {
        fromStart();
        fromEnd();
      }
      return wire.copyWith(
        waypoints: points,
        fromLeadLimit: fromLimit,
        toLeadLimit: toLimit,
      );
    }
    final shift = newStart.point - oldStart.point;
    if (startChanged &&
        endChanged &&
        oldStart.direction == newStart.direction &&
        oldEnd.direction == newEnd.direction &&
        _near(shift, newEnd.point - oldEnd.point)) {
      // Translating the symbols with the route keeps it exactly as valid.
      return wire.copyWith(
        waypoints: [for (final point in original) _tidy(point + shift)],
        fromLeadLimit: wire.fromLeadLimit,
        toLeadLimit: wire.toLeadLimit,
      );
    }
    final points = [...original];
    final forward = List<int>.generate(original.length, (i) => i);
    final backward = forward.reversed.toList();
    final startRun = _run(original, forward, oldStart.point);
    final endRun = _run(original, backward, oldEnd.point);
    final startWritten = <int>{};
    if (startChanged) {
      _drag(
        points,
        original,
        forward,
        startRun,
        oldStart,
        newStart,
        keep: {...endRun.on, ...endRun.line},
        locked: const {},
        written: startWritten,
      );
    }
    if (endChanged) {
      _drag(
        points,
        original,
        backward,
        endRun,
        oldEnd,
        newEnd,
        keep: {...startRun.on, ...startRun.line},
        locked: startWritten,
        written: <int>{},
      );
    }
    return wire.copyWith(waypoints: points.map(_tidy).toList());
  }

  static int? _mirrorLead(
    List<Vec2> points,
    Device device,
    WireTerminal before,
    WireTerminal after,
    bool reverse,
    int? limit,
  ) {
    final verticalAxis = device.rotation % 180 == 0;
    double across(Vec2 p) => verticalAxis ? p.x : p.y;
    double along(Vec2 p) => verticalAxis ? p.y : p.x;
    final oldLine = across(before.point), newLine = across(after.point);
    final axis = across(device.position);
    double reflect(double x) =>
        x == oldLine
            ? newLine
            : x == newLine
            ? oldLine
            : 2 * axis - x;
    bool onLead(Vec2 point, WireTerminal terminal) {
      final delta = point - terminal.point;
      final direction = terminal.direction;
      return direction.x == 0
          ? delta.x == 0 && delta.y * direction.y >= 0
          : delta.y == 0 && delta.x * direction.x >= 0;
    }

    for (var i = 0; i < points.length; i++) {
      final index = reverse ? points.length - 1 - i : i;
      final point = points[index];
      final x = across(point), y = along(point);
      final next = reflect(x);
      // A rounded reflection cannot recover an arbitrary sub-grid coordinate.
      if (reflect(next) != x) break;
      if (i == limit || !onLead(point, before)) {
        return onLead(point, after) ? i : null;
      }
      points[index] = verticalAxis ? Vec2(next, y) : Vec2(y, next);
    }
    return null;
  }

  /// Waypoint indices next to a terminal, in [order] from it: those on the
  /// terminal, then the run sharing its vertical or horizontal line.
  static ({List<int> on, List<int> line, bool vertical}) _run(
    List<Vec2> original,
    List<int> order,
    Vec2 terminal,
  ) {
    var k = 0;
    while (k < order.length && _near(original[order[k]], terminal)) {
      k++;
    }
    final on = order.sublist(0, k);
    if (k == order.length) return (on: on, line: const [], vertical: false);
    final vertical = (original[order[k]].x - terminal.x).abs() < _epsilon;
    final line = <int>[];
    for (; k < order.length; k++) {
      final point = original[order[k]];
      final offset = vertical ? point.x - terminal.x : point.y - terminal.y;
      if (offset.abs() >= _epsilon) break;
      line.add(order[k]);
    }
    return (on: on, line: line, vertical: vertical);
  }

  /// Moves the bends of one terminal's [run]. Waypoints in [keep] shape the
  /// other end, such as a shared branch point, and are not pushed; written
  /// coordinates in [locked] belong to the other end and stay.
  static void _drag(
    List<Vec2> points,
    List<Vec2> original,
    List<int> order,
    ({List<int> on, List<int> line, bool vertical}) run,
    WireTerminal before,
    WireTerminal after, {
    required Set<int> keep,
    required Set<int> locked,
    required Set<int> written,
  }) {
    void place(int index, {double? x, double? y}) {
      final point = points[index];
      points[index] = Vec2(
        x != null && !locked.contains(2 * index) ? x : point.x,
        y != null && !locked.contains(2 * index + 1) ? y : point.y,
      );
      if (x != null) written.add(2 * index);
      if (y != null) written.add(2 * index + 1);
    }

    final shift = after.point - before.point;
    for (final index in run.on) {
      place(
        index,
        x: original[index].x + shift.x,
        y: original[index].y + shift.y,
      );
    }
    final line = run.line;
    if (line.isEmpty) return;
    final vertical = run.vertical;
    // The run on the terminal's line slides sideways with the terminal.
    for (final index in line) {
      if (vertical) {
        place(index, x: after.point.x);
      } else {
        place(index, y: after.point.y);
      }
    }
    final direction = after.direction;
    if (direction == Vec2.zero) return;
    if (vertical ? direction.y == 0 : direction.x == 0) {
      // A run along the symbol's edge would leave the terminal sideways, so
      // it moves out to where the terminal can reach it straight.
      final limit =
          vertical
              ? _outward(after.point.x, direction.x)
              : _outward(after.point.y, direction.y);
      for (final index in line) {
        if (vertical) {
          place(index, x: limit);
        } else {
          place(index, y: limit);
        }
      }
      return;
    }
    final outward = vertical ? direction.y : direction.x;
    final origin = vertical ? after.point.y : after.point.x;
    final limit = _outward(origin, outward);
    bool behind(int index) =>
        ((vertical ? points[index].y : points[index].x) - origin) * outward <
        clearance - _epsilon;
    void push(int index) =>
        vertical ? place(index, y: limit) : place(index, x: limit);
    final corner = line.last;
    for (final index in line) {
      if (index != corner && behind(index)) push(index);
    }
    if (!behind(corner)) return;
    // Turning behind the terminal would run back through its symbol, so the
    // turn and the rest of its track move outward.
    push(corner);
    final track = original[corner];
    for (var j = order.indexOf(corner) + 1; j < order.length; j++) {
      final index = order[j];
      final point = original[index];
      final offset = vertical ? point.y - track.y : point.x - track.x;
      if (keep.contains(index) || offset.abs() >= _epsilon) break;
      push(index);
    }
  }

  static List<Vec2> _leg(
    Vec2 a,
    Vec2 b, {
    required Vec2 heading,
    required Vec2 departure,
    required Vec2 arrival,
    required List<RouteBox> bodies,
  }) {
    if (_near(a, b)) return [a, b];
    final xs = _tracks(a.x, b.x, departure.x, arrival.x, [
      for (final body in bodies) (body.left, body.right),
    ]);
    final ys = _tracks(a.y, b.y, departure.y, arrival.y, [
      for (final body in bodies) (body.top, body.bottom),
    ]);
    // Bodies that cannot be avoided, such as overlapping symbols, still get
    // the terminal directions before the historical single corner.
    for (final avoid in [bodies, if (bodies.isNotEmpty) const <RouteBox>[]]) {
      List<Vec2>? reversal;
      for (var bends = 0; bends <= _maxBends; bends++) {
        List<Vec2>? best;
        var bestLength = 0.0;
        for (final corners in _shapes(a, b, bends, xs, ys)) {
          final candidate = simplify([a, ...corners, b]);
          if (!_fits(candidate, departure, arrival, avoid)) continue;
          // Reversing immediately would erase the preceding waypoint.
          if (direction(candidate[0], candidate[1]) == -heading) {
            reversal ??= candidate;
            continue;
          }
          final length = _length(candidate);
          if (best == null || length < bestLength - _epsilon) {
            best = candidate;
            bestLength = length;
          }
        }
        if (best != null) return best;
      }
      if (reversal != null) return reversal;
    }
    return [a, Vec2(a.x, b.y), b];
  }

  /// Corner sequences with [bends] corners; vertical-first shapes come first
  /// and the grid-aligned midpoint is the first track, as in earlier routes.
  static Iterable<List<Vec2>> _shapes(
    Vec2 a,
    Vec2 b,
    int bends,
    List<double> xs,
    List<double> ys,
  ) sync* {
    switch (bends) {
      case 0:
        yield const [];
      case 1:
        yield [Vec2(a.x, b.y)];
        yield [Vec2(b.x, a.y)];
      case 2:
        for (final y in ys) {
          yield [Vec2(a.x, y), Vec2(b.x, y)];
        }
        for (final x in xs) {
          yield [Vec2(x, a.y), Vec2(x, b.y)];
        }
      case 3:
        for (final y in ys) {
          for (final x in xs) {
            yield [Vec2(a.x, y), Vec2(x, y), Vec2(x, b.y)];
          }
        }
        for (final x in xs) {
          for (final y in ys) {
            yield [Vec2(x, a.y), Vec2(x, y), Vec2(b.x, y)];
          }
        }
      default:
        for (final y1 in ys) {
          for (final x in xs) {
            for (final y2 in ys) {
              yield [Vec2(a.x, y1), Vec2(x, y1), Vec2(x, y2), Vec2(b.x, y2)];
            }
          }
        }
        for (final x1 in xs) {
          for (final y in ys) {
            for (final x2 in xs) {
              yield [Vec2(x1, a.y), Vec2(x1, y), Vec2(x2, y), Vec2(x2, b.y)];
            }
          }
        }
    }
  }

  static List<double> _tracks(
    double a,
    double b,
    double departure,
    double arrival,
    List<(double, double)> spans,
  ) {
    final values = [
      ((a + b) / (2 * _grid)).round() * _grid,
      (a + b) / 2,
      a,
      b,
      if (departure != 0) a + departure * clearance,
      if (arrival != 0) b + arrival * clearance,
      // Collinear corners and continuation markers have no body tracks.
      if (spans.isEmpty && (a - b).abs() < _epsilon) ...[
        a - clearance,
        a + clearance,
      ],
      for (final (low, high) in spans) ...[low - clearance, high + clearance],
      // Symbols closer than the clearance still leave a usable gap.
      for (final (_, high) in spans)
        for (final (low, _) in spans)
          if (high <= low) (high + low) / 2,
    ];
    final tracks = <double>[];
    for (final value in values) {
      if (!tracks.any((track) => (track - value).abs() < _epsilon)) {
        tracks.add(value);
      }
    }
    return tracks;
  }

  static bool _fits(
    List<Vec2> path,
    Vec2 departure,
    Vec2 arrival,
    List<RouteBox> bodies,
  ) {
    if (path.length < 2) return true;
    for (var i = 1; i < path.length; i++) {
      if (direction(path[i - 1], path[i]) == Vec2.zero) return false;
    }
    if (departure != Vec2.zero && direction(path[0], path[1]) != departure) {
      return false;
    }
    if (arrival != Vec2.zero &&
        direction(path[path.length - 2], path.last) != -arrival) {
      return false;
    }
    for (var i = 1; i < path.length; i++) {
      for (final body in bodies) {
        if (body.crosses(path[i - 1], path[i])) return false;
      }
    }
    return true;
  }

  static List<Vec2> simplify(List<Vec2> points) {
    final result = <Vec2>[];
    for (final point in points) {
      result.add(point);
      while (true) {
        final n = result.length;
        if (n >= 2 && _near(result[n - 2], result[n - 1])) {
          result.removeAt(n == 2 ? 1 : n - 2);
        } else if (n >= 3 &&
            _collinear(result[n - 3], result[n - 2], result[n - 1])) {
          result.removeAt(n - 2);
        } else {
          break;
        }
      }
    }
    return result;
  }

  static RouteBox? _body(Device device, SymbolGeometry definition) {
    final radians = device.rotation * math.pi / 180;
    final cos = math.cos(radians).abs();
    final sin = math.sin(radians).abs();
    final halfWidth = (definition.width * cos + definition.height * sin) / 2;
    final halfHeight = (definition.width * sin + definition.height * cos) / 2;
    var left = device.position.x - halfWidth;
    var right = device.position.x + halfWidth;
    var top = device.position.y - halfHeight;
    var bottom = device.position.y + halfHeight;
    // A terminal inside the box, as with odd rotations, must remain able to
    // leave it.
    final transform = device.transform;
    for (final port in definition.ports) {
      final point = transform.toWorld(port.position);
      final axis = _axis(transform.vector(port.direction ?? port.position));
      if (axis.x > 0) right = math.min(right, point.x);
      if (axis.x < 0) left = math.max(left, point.x);
      if (axis.y > 0) bottom = math.min(bottom, point.y);
      if (axis.y < 0) top = math.max(top, point.y);
    }
    if (right - left < _epsilon || bottom - top < _epsilon) return null;
    return RouteBox(left, top, right, bottom);
  }

  static bool _same(WireTerminal a, WireTerminal b) =>
      _near(a.point, b.point) && a.direction == b.direction;

  static Vec2 _axis(Vec2 offset) {
    if (offset.x.abs() < _epsilon && offset.y.abs() < _epsilon) {
      return Vec2.zero;
    }
    return offset.x.abs() >= offset.y.abs()
        ? Vec2(offset.x.sign, 0)
        : Vec2(0, offset.y.sign);
  }

  static double _outward(double coordinate, double sign) {
    final target = (coordinate + sign * clearance) / _grid;
    return (sign > 0 ? target.ceil() : target.floor()) * _grid;
  }

  static bool onSegment(Vec2 a, Vec2 b, Vec2 point) {
    const e = 1e-6;
    bool between(double x, double y, double p) =>
        (x - e <= p && p <= y + e) || (y - e <= p && p <= x + e);
    return between(a.x, b.x, point.x) && between(a.y, b.y, point.y);
  }

  static Vec2 direction(Vec2 a, Vec2 b) {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    if (dx.abs() < _epsilon && dy.abs() >= _epsilon) return Vec2(0, dy.sign);
    if (dy.abs() < _epsilon && dx.abs() >= _epsilon) return Vec2(dx.sign, 0);
    return Vec2.zero;
  }

  static bool _near(Vec2 a, Vec2 b) =>
      (a.x - b.x).abs() < _epsilon && (a.y - b.y).abs() < _epsilon;

  static bool _collinear(Vec2 a, Vec2 b, Vec2 c) =>
      ((a.x - b.x).abs() < _epsilon && (b.x - c.x).abs() < _epsilon) ||
      ((a.y - b.y).abs() < _epsilon && (b.y - c.y).abs() < _epsilon);

  static double _length(List<Vec2> points) {
    var length = 0.0;
    for (var i = 1; i < points.length; i++) {
      length += points[i].distanceTo(points[i - 1]);
    }
    return length;
  }

  // Rotations leave sub-picometer noise that should not reach the document.
  static Vec2 _tidy(Vec2 point) => Vec2(_round(point.x), _round(point.y));
  static double _round(double value) {
    final rounded = value.roundToDouble();
    return (value - rounded).abs() < 1e-9 ? rounded : value;
  }
}
