// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'autoconnect.dart';
import 'commands.dart';
import 'corner_wiring.dart';
import 'model.dart';
import 'resolver.dart';
import 'routing.dart';
import 'sheet_routing.dart';
import 'wire_insertion.dart';

const _invalid = EcadException(Msg.invalidJunction, code: 'invalid_junction');
const _crossing = EcadException(
  Msg.crossingNeedsTwoWires,
  code: 'invalid_crossing',
);
const _stale = EcadException(Msg.wireCutChanged, code: 'stale_wire_cut');

typedef _Hit = ({Wire wire, WireRoute route, bool? horizontal});

bool _attached(Wire w, String id) => w.from.ownerId == id || w.to.ownerId == id;

class JunctionPlacement {
  JunctionPlacement(
    this.project,
    String sheetId,
    this.corner, {
    ConnectivityIndex Function(EcadProject, Sheet)? networkOn,
  }) : _networkOn = networkOn,
       sheet = project.sheetById(sheetId) ?? (throw missingSheet(sheetId));

  final ConnectivityIndex Function(EcadProject, Sheet)? _networkOn;
  final EcadProject project;
  final Sheet sheet;
  final ConnectionCorner corner;
  late final _routing = SheetRouting(sheet);
  late final _hits = _find(sheet).toList();

  bool get intersects => _hits.isNotEmpty;

  Iterable<_Hit> _find(Sheet source) sync* {
    final routing = SheetRouting(source);
    final at = corner.position;
    for (final wire in AutoConnect.wires(source)) {
      final route = routing.route(wire);
      final path = route.points;
      bool? horizontal;
      var count = 0;
      for (var i = 1; i < path.length; i++) {
        final a = path[i - 1], b = path[i];
        if (!WireRouter.onSegment(a, b, at)) continue;
        count++;
        if (at.distanceTo(a) > AutoConnect.tolerance &&
            at.distanceTo(b) > AutoConnect.tolerance) {
          horizontal = a.y == b.y;
        }
      }
      if (count != 0)
        yield (
          wire: wire,
          route: route,
          horizontal: count == 1 ? horizontal : null,
        );
    }
  }

  late final _nets =
      _networkOn?.call(project, sheet) ?? ConnectivityIndex.build(project);

  bool _foreign(WireEndpoint pin, Wire? target) {
    final node = _nets.portNodes[pin];
    if (node == null || !_nets.wiredNodes.contains(node)) return false;
    final rail = target == null ? null : _nets.portNodes[target.from];
    return rail == null || !_nets.connected(rail, node);
  }

  ConnectionCorner _align(_Hit hit) {
    final horizontal = hit.horizontal!;
    final choices = CornerOrientation.values.where(
      (o) => (o.a.y == 0) == horizontal,
    );
    var best =
        choices.contains(corner.orientation)
            ? corner.orientation
            : choices.first;
    var nearest = double.infinity;
    final blocked = <CornerOrientation>{};
    final occupied = {
      ...AutoConnect.manualPorts(sheet),
      for (final w in AutoConnect.wires(sheet)) ...[w.from, w.to],
    };
    for (final orientation in [best, best.rotated.rotated]) {
      final start =
          corner.position + orientation.b * ConnectionCorner.armLength;
      for (final entry in _routing.ports.entries) {
        final pin = entry.value;
        if (occupied.contains(entry.key) || pin.direction != -orientation.b)
          continue;
        final delta = pin.point - start;
        if (delta.length >= nearest ||
            (delta - orientation.b * delta.length).length >
                AutoConnect.tolerance ||
            _routing.obstruction(corner.position, pin.point, to: entry.key) !=
                null)
          continue;
        if (_foreign(entry.key, hit.wire)) {
          blocked.add(orientation);
          continue;
        }
        nearest = delta.length;
        best = orientation;
      }
    }
    if (blocked.contains(best)) best = best.rotated.rotated;
    return corner.copyWith(orientation: best);
  }

  String _confirmation(
    Sheet source,
    ConnectionCorner node,
    Map<String, String> targets,
    Iterable<_Hit> hits,
  ) =>
      sha256
          .convert(
            utf8.encode(
              jsonEncode([
                project.id,
                project.revision,
                source,
                node,
                targets,
                for (final hit in hits) [hit.wire, hit.route.points],
              ]),
            ),
          )
          .toString();

  List<InsertJunction> choices({bool align = true}) {
    InsertJunction choice(ConnectionCorner node, List<_Hit> hits) {
      final targets = {for (final hit in hits) hit.wire.id: newId('wire')};
      return InsertJunction(
        sheet.id,
        node,
        targets: targets,
        confirmation: _confirmation(sheet, node, targets, _hits),
      );
    }

    if (corner.kind == JunctionKind.tee && _hits.isNotEmpty) {
      return [
        for (final hit in _hits)
          choice(align && hit.horizontal != null ? _align(hit) : corner, [hit]),
      ];
    }
    return [choice(corner, _hits.take(2).toList())];
  }

  JunctionResult apply(Sheet current, InsertJunction command) {
    final hits = _find(current).toList();
    if (command.confirmation !=
        _confirmation(current, corner, command.targets, hits))
      throw _stale;
    final targets =
        hits.where((hit) => command.targets.containsKey(hit.wire.id)).toList();
    if (targets.length != command.targets.length) throw _stale;
    if (corner.kind == JunctionKind.cross) {
      if (hits.length != 2 ||
          targets.length != 2 ||
          targets.map((h) => h.horizontal).toSet().length != 2)
        throw _crossing;
    } else if (corner.kind != JunctionKind.tee ||
        targets.length != (hits.isEmpty ? 0 : 1) ||
        targets.any((h) => h.horizontal != (corner.orientation.a.y == 0))) {
      throw _invalid;
    }
    final branches = <Wire, List<Wire>>{};
    final arms = <WireEndpoint>{};
    for (final hit in targets) {
      if (hit.route.problem case final problem?) throw problem;
      if (hit.horizontal == null || hit.route.selfOverlap != null)
        throw _invalid;
      final wire = hit.wire;
      // A movable node cannot retain a fixed anchor inside one of its arms.
      if (wire.waypoints.any(
        (p) =>
            p.distanceTo(corner.position) <
                ConnectionCorner.armLength - AutoConnect.tolerance &&
            corner.arms.any(
              (id) => WireRouter.onSegment(
                corner.position,
                corner.portPosition(id)!,
                p,
              ),
            ),
      ))
        throw _invalid;
      final pair = splitCornerBranches(
        current.wires,
        wire,
        hit.route.points,
        corner,
        command.targets[wire.id]!,
      );
      if (pair.length != 2 || !pair.every((w) => arms.add(w.to)))
        throw _invalid;
      branches[wire] = pair;
    }
    final result = current.copyWith(
      corners: [...current.corners, corner],
      wires: [
        for (final wire in current.wires) ...(branches[wire] ?? [wire]),
      ],
    );
    final connected = AutoConnect.wires(result);
    final attached = connected.where((w) => _attached(w, corner.id)).toList();
    Wire actual(Wire proposed) =>
        attached
            .where((w) => w.joins(proposed.from, proposed.to))
            .singleOrNull ??
        (throw _invalid);
    final splits = [
      for (final entry in branches.entries)
        (
          original: entry.key,
          first: actual(entry.value.first),
          second: actual(entry.value.last),
        ),
    ];
    Wire? freeLead;
    if (corner.kind == JunctionKind.tee) {
      for (final wire in attached) {
        final fromNode = wire.from.ownerId == corner.id;
        final arm = fromNode ? wire.from : wire.to;
        if (arms.contains(arm)) continue;
        final peer = fromNode ? wire.to : wire.from;
        if (!wire.isAutomatic ||
            freeLead != null ||
            _foreign(peer, branches.keys.singleOrNull))
          throw _invalid;
        freeLead = wire;
      }
    }
    // A selected rail must not capture the other wire through a free arm.
    final previous = {
      for (final w in AutoConnect.wires(current))
        if (!branches.containsKey(w)) w.id: w,
    };
    for (final wire in connected) {
      if (_attached(wire, corner.id)) continue;
      final old = previous.remove(wire.id);
      if (old == null || !old.joins(wire.from, wire.to)) throw _invalid;
      if (SheetRouting(result).route(wire).problem case final problem?) {
        if (SheetRouting(current).route(old).problem == null) throw problem;
      }
    }
    if (previous.isNotEmpty) throw _invalid;
    return JunctionResult(result, corner, splits, freeLead);
  }
}

class JunctionResult {
  JunctionResult(this.sheet, this.corner, this.splits, this.freeLead);
  final Wire? freeLead;
  final Sheet sheet;
  final ConnectionCorner corner;
  final List<WireSplit> splits;

  void check(Sheet? finalSheet) {
    final node = finalSheet?.cornerById(corner.id);
    if (finalSheet == null ||
        node == null ||
        node.kind != corner.kind ||
        node.orientation != corner.orientation ||
        node.position != corner.position)
      throw _stale;
    final expected = SheetRouting(sheet);
    final actual = SheetRouting(finalSheet);
    final wires = {
      for (final wire in AutoConnect.wires(finalSheet)) wire.id: wire,
    };
    for (final wire in AutoConnect.wires(sheet)) {
      final next = wires.remove(wire.id);
      if (next == null || !next.joins(wire.from, wire.to)) throw _stale;
      final route = actual.route(next);
      if (route.problem case final problem?) {
        if (_attached(wire, corner.id) || expected.route(wire).problem == null)
          throw problem;
      }
      if (!_attached(wire, corner.id)) continue;
      final path = expected.route(wire).points;
      if (wire.from != next.from ||
          !_same(wire.waypoints, next.waypoints) ||
          !_same(path, route.points) ||
          route.selfOverlap != null)
        throw _stale;
    }
    if (wires.values.any((w) => _attached(w, corner.id))) throw _stale;
  }

  bool _same(List<Vec2> a, List<Vec2> b) =>
      a.length == b.length && a.indexed.every((p) => p.$2 == b[p.$1]);
}
