// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'model.dart';
import 'routing.dart';
import 'sheet_routing.dart';

const _tolerance = 1e-6;
const _requiresCrossing = EcadException(
  Msg.crossingNeedsTwoWires,
  code: 'invalid_crossing',
);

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
  final target = _beforeDrop(
    sheet,
    current.copyWith(wires: wires),
    cut.cornerId,
  );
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
          before[c.id]?.kind != c.kind ||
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
  bool deferCrossings = false,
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
        deferCrossings: deferCrossings,
      ),
    );
  }

  if (!deferCrossings) {
    checkCornerCrossings(original, sheet, changed, preview: preview);
  }
  return sheet;
}

void checkCornerCrossings(
  Sheet original,
  Sheet sheet,
  List<ConnectionCorner> changed, {
  ({RoutingPreview routing, Set<String> moved})? preview,
}) {
  SheetRouting? source;
  String? held;
  late final previous = SheetRouting(original).ports;
  late final placed = AutoConnect.wires(sheet);
  if (preview != null && changed.length > 1) {
    // Spend the shared budget on likely crossings before remote drops.
    final ports = SheetRouting(sheet).ports;
    int score(ConnectionCorner c) =>
        sheet.wires.where((w) {
          final a = ports[w.from], b = ports[w.to];
          return a != null &&
              b != null &&
              !_attached(w, c.id) &&
              WireRouter.onSegment(a.point, b.point, c.position);
        }).length;
    final scores = {for (final c in changed) c.id: score(c)};
    changed.sort((a, b) {
      final order = scores[b.id]!.compareTo(scores[a.id]!);
      return order != 0 ? order : a.id.compareTo(b.id);
    });
  }
  for (final corner in changed) {
    // Only the corner being checked must not divert wires from its own drop.
    final target = _beforeDrop(original, sheet, corner.id);
    var wires = preview?.routing.wires(target) ?? AutoConnect.wires(target);
    if (corner.kind == JunctionKind.cross &&
        original.cornerById(corner.id)?.kind != JunctionKind.cross) {
      if (original.cornerById(corner.id) != null) throw _requiresCrossing;
      // Removing a pasted junction can invent two automatic wires between its new pins.
      final arms = <WireEndpoint, Vec2>{};
      for (final w in placed) {
        if (!_attached(w, corner.id)) continue;
        final forward = w.from.ownerId == corner.id;
        final other = forward ? w.to : w.from;
        if (previous.containsKey(other)) throw _requiresCrossing;
        final arm = forward ? w.from : w.to;
        if (arm is! CornerRef) continue;
        if (corner.direction(arm.portId) case final direction?) {
          arms[other] = direction;
        }
      }
      if (arms.values.toSet().length != corner.arms.length)
        throw _requiresCrossing;
      wires = [
        for (final wire in wires)
          if (!wire.isAutomatic ||
              !arms.containsKey(wire.from) ||
              -arms[wire.from]! != arms[wire.to])
            wire,
      ];
    }
    final outside = preview?.routing.outsideWires ?? 0;
    if (outside + wires.where((w) => !_attached(w, corner.id)).take(2).length <
        2) {
      continue;
    }
    // Successive checks only exchange which corner is still at its origin.
    final routing =
        preview?.routing.forMove(
          source ?? SheetRouting(original),
          target,
          held == null
              ? preview.moved.difference({corner.id})
              : {held, corner.id},
        ) ??
        SheetRouting(target);
    _cutTarget(wires, routing, corner.id, corner.position);
    source = routing;
    held = corner.id;
  }
}

bool _attached(Wire w, String id) => w.from.ownerId == id || w.to.ownerId == id;

Sheet _beforeDrop(Sheet original, Sheet moved, String id) {
  // Removing the old corner can reroute a different wire under the drop.
  final previous = original.cornerById(id);
  final corners = [
    for (final c in moved.corners)
      if (c.id != id) c else if (previous != null) previous,
  ];
  late final old = {for (final w in original.wires) w.id: w};
  Wire before(Wire wire) {
    final source = old[wire.id];
    if (source == null ||
        source.from != wire.from ||
        source.to != wire.to ||
        identical(source, wire) ||
        source.waypoints.isEmpty)
      return wire;
    return WireRouter.follow(
      source,
      {for (final d in original.devices) d.id: d},
      {for (final d in moved.devices) d.id: d},
      beforeMarkers: {for (final m in original.continuations) m.id: m},
      afterMarkers: {for (final m in moved.continuations) m.id: m},
      beforeCorners: {for (final c in original.corners) c.id: c},
      afterCorners: {for (final c in corners) c.id: c},
    );
  }

  final wires = [
    for (final w in moved.wires)
      if (!_attached(w, id)) w else if (previous != null) before(w),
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
  Vec2 position, {
  bool deferCrossings = false,
}) {
  // A wire that cannot itself be cut can still make the drop ambiguous.
  Wire? hit;
  for (final wire in wires) {
    if (_attached(wire, cornerId)) continue;
    final route = routing.route(wire);
    if (route.unverified) continue;
    final path = route.points;
    if (!_atEnd(path, position) && _branches(path, position) == null) continue;
    if (hit != null) {
      if (deferCrossings) return null;
      throw EcadException(
        Msg.severalWiresMeetHerePlaceTheCorner(position.x, position.y),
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
  bool deferCrossings = false,
}) {
  final before = original.cornerById(corner.id);
  if (before?.kind != JunctionKind.cross &&
      corner.kind == JunctionKind.cross &&
      !deferCrossings) {
    throw _requiresCrossing;
  }
  if (before?.position == corner.position) return wires;
  final routing =
      preview?.forMove(SheetRouting(original), original, const {}) ??
      SheetRouting(original);
  final wire = _cutTarget(
    preview?.wires(original) ?? AutoConnect.wires(original),
    routing,
    corner.id,
    corner.position,
    deferCrossings: deferCrossings,
  );
  if (wire == null) return wires;
  if (corner.kind != JunctionKind.corner) {
    throw const EcadException(Msg.invalidJunction, code: 'invalid_junction');
  }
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
  final retained = splitCornerBranches(wires, wire, path, corner, splitWireId);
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

List<Wire> splitCornerBranches(
  List<Wire> wires,
  Wire wire,
  List<Vec2> path,
  ConnectionCorner corner,
  String splitWireId,
) {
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
        corner.arms
            .where((id) => corner.direction(id) == direction)
            .firstOrNull;
    if (port == null) continue;
    final distance = delta.distanceTo(Vec2.zero);
    if (distance + _tolerance < ConnectionCorner.armLength ||
        (branch.length > 1 &&
            distance <= ConnectionCorner.armLength + WireRouter.tolerance)) {
      throw EcadException(
        Msg.theCornerArmDoesNotFitBefore(corner.position.x, corner.position.y),
        code: 'corner_clearance',
      );
    }
    final target = CornerRef(cornerId: corner.id, portId: port);
    if (!pairs.add((endpoint, target))) continue;
    // Only the arms drawn by the symbol may carry the previous connection.
    retained.add(
      Wire(
        id: retained.isEmpty ? wire.id : splitWireId,
        crossSectionMm2: wire.crossSectionMm2,
        from: endpoint,
        to: target,
        waypoints: branch.reversed.skip(1).toList(),
      ),
    );
  }
  return retained;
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
