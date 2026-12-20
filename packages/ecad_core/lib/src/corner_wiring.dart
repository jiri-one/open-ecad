// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'model.dart';
import 'routing.dart';
import 'sheet_routing.dart';

const _tolerance = 1e-6;

typedef CornerCut =
    ({
      String sheetId,
      String cornerId,
      Vec2 position,
      Wire original,
      List<Wire> branches,
    });

bool cutsOriginalWire(Sheet? sheet, Wire wire, CornerCut cut) {
  if (sheet == null ||
      !sheet.wires.contains(wire) ||
      !wire.joins(cut.original.from, cut.original.to)) {
    return false;
  }
  final route = SheetRouting(sheet).route(wire);
  return route.conflict == null &&
      !_atEnd(route.points, cut.position) &&
      _branches(route.points, cut.position) != null;
}

Sheet applyCornerChanges(
  Sheet original,
  Sheet sheet,
  String Function(String) splitId,
  List<CornerCut> cuts,
) {
  final before = {for (final c in original.corners) c.id: c};
  for (final corner in sheet.corners) {
    final previous = before[corner.id];
    if (previous != null &&
        previous.position == corner.position &&
        previous.orientation == corner.orientation)
      continue;
    sheet = sheet.copyWith(
      wires: insertCornerIntoWires(
        original,
        sheet.wires,
        corner,
        splitId(corner.id),
        cuts,
      ),
    );
  }
  return sheet;
}

bool _atEnd(List<Vec2> path, Vec2 point) =>
    path.isNotEmpty &&
    (point.distanceTo(path.first) <= _tolerance ||
        point.distanceTo(path.last) <= _tolerance);

List<Wire> insertCornerIntoWires(
  Sheet original,
  List<Wire> wires,
  ConnectionCorner corner,
  String splitWireId,
  List<CornerCut> cuts,
) {
  final result = <Wire>[];
  final pairs = <(WireEndpoint, WireEndpoint)>{
    for (final wire in wires)
      if (wire.from.ownerId == corner.id)
        (wire.to, wire.from)
      else if (wire.to.ownerId == corner.id)
        (wire.from, wire.to),
  };
  // Removing the old corner first can reroute a different wire under the drop.
  final routing = SheetRouting(original);
  final previous = {for (final w in original.wires) w.id: w};
  var hit = false;
  for (final wire in [...wires, ...AutoConnect.automaticWires(original)]) {
    final old = wire.isAutomatic ? wire : previous[wire.id];
    if (old == null ||
        !old.joins(wire.from, wire.to) ||
        wire.from.ownerId == corner.id ||
        wire.to.ownerId == corner.id) {
      if (!wire.isAutomatic) result.add(wire);
      continue;
    }
    final route = routing.route(old);
    final path =
        old.from == wire.from ? route.points : route.points.reversed.toList();
    final atEnd = _atEnd(path, corner.position);
    var branches = atEnd ? null : _branches(path, corner.position);
    if (atEnd || branches != null) {
      if (hit) {
        throw const EcadException(
          'V tomto bodě je více vodičů. Vložte roh na jediný vodič.',
          code: 'ambiguous_corner',
        );
      }
      hit = true;
    }
    if (wire.isAutomatic) continue;
    if (branches == null || route.conflict != null) {
      result.add(wire);
      continue;
    }
    if (old.waypoints.isNotEmpty) {
      // A simplified straight run may hide a required bend under the new arm.
      final anchors =
          old.from == wire.from ? old.waypoints : old.waypoints.reversed;
      branches = _branches(_withAnchors(path, anchors), corner.position)!;
    }
    final retained = <Wire>[];
    for (final (endpoint, branch) in [
      (wire.from, branches.$1),
      (wire.to, branches.$2),
    ]) {
      if (branch.isEmpty) continue;
      final delta = branch.first - corner.position;
      final direction = Vec2(
        delta.x.abs() <= _tolerance ? 0 : delta.x.sign,
        delta.y.abs() <= _tolerance ? 0 : delta.y.sign,
      );
      final port =
          ConnectionCorner.portIds
              .where((id) => corner.direction(id) == direction)
              .firstOrNull;
      if (port == null) continue;
      final distance = delta.distanceTo(Vec2.zero);
      if (distance + _tolerance < ConnectionCorner.armLength ||
          (branch.length > 1 &&
              distance <= ConnectionCorner.armLength + WireRouter.tolerance)) {
        throw const EcadException(
          'The corner arm does not fit before the next endpoint or bend.',
          code: 'corner_clearance',
        );
      }
      final target = CornerRef(cornerId: corner.id, portId: port);
      if (!pairs.add((endpoint, target))) continue;
      // Only the arms drawn by the symbol may carry the previous connection.
      retained.add(
        Wire(
          id: retained.isEmpty ? wire.id : splitWireId,
          from: endpoint,
          to: target,
          waypoints: branch.reversed.skip(1).toList(),
        ),
      );
    }
    cuts.add((
      sheetId: original.id,
      cornerId: corner.id,
      position: corner.position,
      original: wire,
      branches: retained,
    ));
    result.addAll(retained);
  }
  return result;
}

List<Vec2> _withAnchors(List<Vec2> path, Iterable<Vec2> via) {
  final points = [path.first];
  final anchors = via.iterator;
  var more = anchors.moveNext();
  for (final end in path.skip(1)) {
    while (more && WireRouter.onSegment(points.last, end, anchors.current)) {
      if (points.last != anchors.current && end != anchors.current) {
        points.add(anchors.current);
      }
      more = anchors.moveNext();
    }
    points.add(end);
  }
  return points;
}

(List<Vec2>, List<Vec2>)? _branches(List<Vec2> path, Vec2 at) {
  int? first, last;
  for (var i = 1; i < path.length; i++) {
    final a = path[i - 1], b = path[i];
    final distance = a.distanceTo(b);
    if (distance <= _tolerance) continue;
    final segment = b - a, offset = at - a;
    final across =
        (offset.x * segment.y - offset.y * segment.x).abs() / distance;
    final along = (offset.x * segment.x + offset.y * segment.y) / distance;
    if (across > _tolerance ||
        along < -_tolerance ||
        along > distance + _tolerance) {
      continue;
    }
    first ??= i;
    last = i;
  }
  if (first == null) return null;
  // A route may revisit the cut; retain only the branches leading to its ends.
  return (
    path
        .take(first)
        .toList()
        .reversed
        .where((p) => p.distanceTo(at) > _tolerance)
        .toList(),
    path.skip(last!).where((p) => p.distanceTo(at) > _tolerance).toList(),
  );
}
