// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

typedef _RunEnd = ({String owner, Vec2 point});
typedef _TeeTrack =
    ({
      ConnectionCorner tee,
      _RunEnd start,
      _RunEnd end,
      Wire drop,
      String owner,
    });

class _TeeMove {
  _TeeMove(this.positions, [this.leads = const []]);
  final Map<String, Vec2> positions;
  final List<Wire> leads;

  static final _cache = Expando<List<_TeeTrack>>();

  static List<_TeeTrack> _tracks(Sheet sheet) {
    final tees = sheet.corners.where((c) => c.kind == JunctionKind.tee);
    if (tees.isEmpty) return const [];
    final plans = SheetRouting(sheet);
    final arms = <CornerRef, List<Wire>>{};
    for (final wire in AutoConnect.wires(sheet)) {
      for (final pin in [wire.from, wire.to]) {
        if (pin is CornerRef) (arms[pin] ??= []).add(wire);
      }
    }
    final result = <_TeeTrack>[];
    for (final tee in tees) {
      CornerRef pin(String id) => CornerRef(cornerId: tee.id, portId: id);
      _RunEnd? limit(String id) {
        final wire = arms[pin(id)]?.singleOrNull;
        if (wire == null) return null;
        final route = plans.route(wire);
        if (route.problem != null || route.points.length < 2) return null;
        final forward = wire.from == pin(id);
        var point =
            forward ? route.points[1] : route.points[route.points.length - 2];
        final anchor =
            forward ? wire.waypoints.firstOrNull : wire.waypoints.lastOrNull;
        if (anchor != null &&
            WireRouter.onSegment(tee.portPosition(id)!, point, anchor))
          point = anchor;
        return (owner: (forward ? wire.to : wire.from).ownerId, point: point);
      }

      final start = limit('inlet'), end = limit('outlet');
      final drop = arms[pin('branch')]?.singleOrNull;
      if (start == null ||
          end == null ||
          drop == null ||
          drop.waypoints.isNotEmpty)
        continue;
      final route = plans.route(drop);
      if (route.problem != null || route.points.length != 2) continue;
      final owner = (drop.from == pin('branch') ? drop.to : drop.from).ownerId;
      result.add((tee: tee, start: start, end: end, drop: drop, owner: owner));
    }
    return result;
  }

  static _TeeMove follow(
    Sheet sheet,
    Map<String, Vec2> positions,
    SymbolTransform turn,
  ) {
    if (positions.isEmpty || sheet.corners.isEmpty) return _TeeMove(positions);
    final tracks = _cache[sheet] ??= _tracks(sheet);
    if (tracks.isEmpty) return _TeeMove(positions);
    final result = {...positions};
    final leads = <Wire>[];
    Vec2 shift(String owner) {
      final next = positions[owner];
      if (next == null) return Vec2.zero;
      final before =
          sheet.deviceById(owner)?.position ??
          sheet.continuationById(owner)?.position ??
          sheet.cornerById(owner)?.position;
      return before == null ? Vec2.zero : next - before;
    }

    for (final track in tracks) {
      final tee = track.tee;
      var delta = shift(track.owner);
      final turnPin = turn.rotation != 0 && positions.containsKey(track.owner);
      final turnTee = turn.rotation != 0 && positions.containsKey(tee.id);
      if (turnPin) {
        final pin =
            track.drop.from.ownerId == tee.id ? track.drop.to : track.drop.from;
        final origin = positions[track.owner]! - delta;
        final local = SheetRouting(sheet).ports[pin]!.point - origin;
        delta += turn.vector(local) - local;
      }
      final horizontal = tee.orientation.a.x != 0;
      final along = horizontal ? Vec2(delta.x, 0) : Vec2(0, delta.y);
      var next = positions[tee.id];
      if (next == null) {
        final start = shift(track.start.owner), end = shift(track.end.owner);
        if (start == end && start != Vec2.zero) {
          next = tee.position + start;
        } else if (start == Vec2.zero &&
            end == Vec2.zero &&
            along != Vec2.zero) {
          final point = tee.position + along;
          if (WireRouter.onSegment(track.start.point, track.end.point, point) &&
              (track.start.point - point).length > ConnectionCorner.armLength &&
              (track.end.point - point).length > ConnectionCorner.armLength) {
            next = point;
          }
        }
        if (next != null) result[tee.id] = next;
      }
      if (!track.drop.isAutomatic) continue;
      // Turning either end can break the straight ray even on the same axis.
      final offset = (next ?? tee.position) - tee.position;
      if (turnPin ||
          turnTee ||
          (horizontal ? offset.x : offset.y) !=
              (horizontal ? along.x : along.y)) {
        final id = sha256.convert(utf8.encode(track.drop.id));
        leads.add(track.drop.copyWith(id: 'lead_$id'));
      }
    }
    return _TeeMove(result, leads);
  }
}
