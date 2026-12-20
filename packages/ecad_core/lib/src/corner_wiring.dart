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
      int index,
      List<Vec2> path,
      List<Wire> branches,
    });

bool cutsOriginalWire(Sheet? sheet, Sheet? current, Wire wire, CornerCut cut) {
  if (sheet == null ||
      current == null ||
      current.cornerById(cut.cornerId)?.position != cut.position ||
      !sheet.wires.contains(wire) ||
      !wire.joins(cut.original.from, cut.original.to)) {
    return false;
  }
  final before = SheetRouting(sheet);
  final after = SheetRouting(current);
  if (before.ports[cut.original.from]?.point != cut.path.first ||
      before.ports[cut.original.to]?.point != cut.path.last ||
      after.ports[cut.original.from]?.point != cut.path.first ||
      after.ports[cut.original.to]?.point != cut.path.last ||
      !_canCut(before.route(wire), cut.position)) {
    return false;
  }

  // Later obstacles or crossing wires can change the route without moving a pin.
  final wires = current.wires.toList();
  final index = wires.indexWhere((w) => w.id == wire.id);
  if (cut.branches.isEmpty) {
    if (index >= 0) return false;
    wires.insert(cut.index.clamp(0, wires.length), cut.original);
  } else {
    final first = cut.branches.first;
    if (index < 0 || !wires[index].joins(first.from, first.to)) return false;
    wires[index] = cut.original;
    for (final branch in cut.branches.skip(1)) {
      wires.removeWhere(
        (w) => w.id == branch.id && w.joins(branch.from, branch.to),
      );
    }
  }
  final target = _beforeDrop(sheet, current.copyWith(wires: wires), {
    cut.cornerId,
  });
  return _cutTarget(
        AutoConnect.wires(target),
        SheetRouting(target),
        cut.cornerId,
        cut.position,
      ) ==
      cut.original;
}

List<ConnectionCorner> changedCorners(Sheet original, Sheet sheet) {
  final before = {for (final c in original.corners) c.id: c};
  return [
    for (final c in sheet.corners)
      if (before[c.id]?.position != c.position ||
          before[c.id]?.orientation != c.orientation)
        c,
  ];
}

bool _otherObjectsMoved(Sheet original, Sheet sheet) {
  bool changed<T>(List<T> a, List<T> b, Record Function(T) pose) =>
      a.length != b.length ||
      a.indexed.any(
        (e) => !identical(e.$2, b[e.$1]) && pose(e.$2) != pose(b[e.$1]),
      );
  return changed(
        original.devices,
        sheet.devices,
        (d) => (d.id, d.position, d.rotation, d.mode),
      ) ||
      changed(
        original.continuations,
        sheet.continuations,
        (m) => (m.id, m.position, m.direction),
      ) ||
      changed(
        original.graphics,
        sheet.graphics,
        (g) => (g.id, g.position, g.rotation),
      );
}

Sheet applyCornerChanges(
  Sheet original,
  Sheet sheet,
  String Function(String) splitId,
  List<CornerCut> cuts, {
  ({RoutingPreview routing, Set<String> moved})? preview,
}) {
  final changed = changedCorners(original, sheet);
  if (changed.isEmpty) return sheet;
  if (changed.length == 1 && !_otherObjectsMoved(original, sheet)) {
    final corner = changed.single;
    return sheet.copyWith(
      wires: insertCornerIntoWires(
        original,
        sheet.wires,
        corner,
        splitId(corner.id),
        cuts,
        preview: preview?.routing,
      ),
    );
  }

  // Check all drops before any moved corner can divert a crossing wire.
  final ids = changed.map((c) => c.id).toSet();
  final target = _beforeDrop(original, sheet, ids);
  final wires = AutoConnect.wires(target);
  if (wires.length < 2) return sheet;
  final routing =
      preview?.routing.forMove(
        original,
        target,
        preview.moved.difference(ids),
      ) ??
      SheetRouting(target);
  for (final corner in changed) {
    _cutTarget(wires, routing, corner.id, corner.position);
  }
  return sheet;
}

Sheet _beforeDrop(Sheet original, Sheet moved, Set<String> ids) {
  // Removing the old corners can reroute a different wire under a drop.
  final previous = {for (final c in original.corners) c.id: c};
  final old = {for (final w in original.wires) w.id: w};
  final corners = [
    for (final c in moved.corners)
      if (!ids.contains(c.id))
        c
      else if (previous[c.id] case final prior?)
        prior,
  ];
  final wires = [
    for (final w in moved.wires)
      if (ids.contains(w.from.ownerId) || ids.contains(w.to.ownerId))
        old[w.id] ?? w
      else
        w,
  ];
  return moved.copyWith(corners: corners, wires: wires);
}

bool _atEnd(List<Vec2> path, Vec2 point) =>
    path.isNotEmpty &&
    (point.distanceTo(path.first) <= _tolerance ||
        point.distanceTo(path.last) <= _tolerance);

bool _canCut(WireRoute route, Vec2 position) =>
    route.conflict == null &&
    !_atEnd(route.points, position) &&
    _branches(route.points, position) != null;

Wire? _cutTarget(
  List<Wire> wires,
  SheetRouting routing,
  String cornerId,
  Vec2 position,
) {
  // A wire that cannot itself be cut can still make the drop ambiguous.
  Wire? hit;
  for (final wire in wires) {
    if (wire.from.ownerId == cornerId || wire.to.ownerId == cornerId) continue;
    final route = routing.route(wire);
    if (route.unverified) continue;
    final path = route.points;
    if (!_atEnd(path, position) && _branches(path, position) == null) continue;
    if (hit != null) {
      throw const EcadException(
        'V tomto bodě je více vodičů. Vložte roh na jediný vodič.',
        code: 'ambiguous_corner',
      );
    }
    hit = wire;
  }
  if (hit == null || hit.isAutomatic) return null;
  final route = routing.route(hit);
  return route.conflict == null && !_atEnd(route.points, position) ? hit : null;
}

List<Wire> insertCornerIntoWires(
  Sheet original,
  List<Wire> wires,
  ConnectionCorner corner,
  String splitWireId,
  List<CornerCut> cuts, {
  RoutingPreview? preview,
}) {
  if (original.cornerById(corner.id)?.position == corner.position) return wires;
  final routing =
      preview?.forMove(original, original, const {}) ?? SheetRouting(original);
  final wire = _cutTarget(
    AutoConnect.wires(original),
    routing,
    corner.id,
    corner.position,
  );
  if (wire == null) return wires;
  final index = wires.indexWhere((w) => w.id == wire.id);
  if (index < 0) return wires;
  final candidate = wires[index];
  if (!identical(candidate, wire)) {
    final old = wire.waypoints;
    final next = candidate.waypoints;
    if (candidate.from != wire.from ||
        candidate.to != wire.to ||
        old.length != next.length ||
        old.indexed.any((e) => next[e.$1] != e.$2)) {
      return wires;
    }
  }
  final path = routing.route(wire).points;
  // A simplified straight run may hide a required bend under the new arm.
  final branches =
      _branches(
        wire.waypoints.isEmpty ? path : _withAnchors(path, wire.waypoints),
        corner.position,
      )!;
  final pairs = <(WireEndpoint, WireEndpoint)>{
    for (final wire in wires)
      if (wire.from.ownerId == corner.id)
        (wire.to, wire.from)
      else if (wire.to.ownerId == corner.id)
        (wire.from, wire.to),
  };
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
    index: index,
    path: path,
    branches: retained,
  ));
  return wires.toList()..replaceRange(index, index + 1, retained);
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
