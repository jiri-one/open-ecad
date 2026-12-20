// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'model.dart';
import 'routing.dart';
import 'sheet_routing.dart';

const _tolerance = 1e-6;

typedef CornerCut = ({String cornerId, Wire original, List<Wire> branches});

Sheet applyCornerChanges(
  Iterable<ConnectionCorner> original,
  Sheet sheet,
  String Function(String) splitId,
  List<CornerCut> cuts, {
  RoutingPreview? preview,
}) {
  final before = {for (final c in original) c.id: c};
  for (final corner in sheet.corners) {
    final previous = before[corner.id];
    if (previous != null &&
        previous.position == corner.position &&
        previous.orientation == corner.orientation)
      continue;
    sheet = sheet.copyWith(
      wires: insertCornerIntoWires(
        sheet,
        corner,
        splitId(corner.id),
        cuts,
        preview: preview,
      ),
    );
  }
  return sheet;
}

List<Wire> insertCornerIntoWires(
  Sheet sheet,
  ConnectionCorner corner,
  String splitWireId,
  List<CornerCut> cuts, {
  RoutingPreview? preview,
}) {
  final result = <Wire>[];
  final pairs = <(WireEndpoint, WireEndpoint)>{
    for (final wire in sheet.wires)
      if (wire.from.ownerId == corner.id)
        (wire.to, wire.from)
      else if (wire.to.ownerId == corner.id)
        (wire.from, wire.to),
  };
  // The new arms can already hide an automatic wire at the crossing.
  final withoutCorner = sheet.copyWith(
    corners: sheet.corners.where((c) => c.id != corner.id).toList(),
  );
  final routing =
      preview?.forSheet(withoutCorner) ?? SheetRouting(withoutCorner);
  var hit = false;
  for (final wire in AutoConnect.wires(withoutCorner)) {
    if (wire.from.ownerId == corner.id || wire.to.ownerId == corner.id) {
      result.add(wire);
      continue;
    }
    final route = routing.route(wire);
    if (route.unverified) {
      result.add(wire);
      continue;
    }
    final path = route.points;
    final atEnd =
        path.isNotEmpty &&
        (corner.position.distanceTo(path.first) <= _tolerance ||
            corner.position.distanceTo(path.last) <= _tolerance);
    final branches = atEnd ? null : _branches(path, corner.position);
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
    if (branches == null) {
      result.add(wire);
      continue;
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
    cuts.add((cornerId: corner.id, original: wire, branches: retained));
    result.addAll(retained);
  }
  return result;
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
