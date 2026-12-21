// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'autoconnect.dart';
import 'catalog.dart';
import 'commands.dart';
import 'model.dart';
import 'routing.dart';
import 'sheet_routing.dart';

typedef WireSplit = ({Wire original, Wire first, Wire second});
typedef _Pin = ({TerminalRef ref, Vec2 point, Vec2 direction});
typedef _Cut = ({int segment, _Pin entry, _Pin exit});

const _invalidCut = EcadException(
  Msg.bothTerminalsMustLieOnTheSame,
  code: 'invalid_wire_insertion',
);
const _occupied = EcadException(
  Msg.anotherConnectionOrWireOccupiesThisPoint,
  code: 'wire_insertion_occupied',
);
const _ambiguous = EcadException(
  Msg.cannotIdentifyASingleWireToSplit,
  code: 'ambiguous_wire',
);
const _stale = EcadException(Msg.wireCutChanged, code: 'stale_wire_cut');

class WireInsertion {
  WireInsertion(this.sheet) : _preview = null;
  WireInsertion._local(this.sheet, this._preview);
  final RoutingPreview? _preview;
  final Sheet sheet;
  late final _wires = _preview?.wires(sheet) ?? AutoConnect.wires(sheet);
  late final _routing = SheetRouting(sheet);

  Wire between(WireEndpoint from, WireEndpoint to) {
    final matches = _wires.where((w) => w.joins(from, to));
    if (matches.isEmpty) {
      throw const EcadException(
        Msg.thereIsNoDirectWireBetweenThese,
        code: 'missing_wire',
      );
    }
    return matches.singleOrNull ?? (throw _ambiguous);
  }

  Wire? at(Device device) => _hit(device)?.wire;

  ({Wire wire, WireRoute route, _Cut cut})? _hit(Device device) {
    final pins = _pins(device);
    if (pins == null) return null;
    ({Wire wire, WireRoute route, _Cut cut})? hit;
    for (final wire in _wires) {
      final route = _routing.route(wire);
      final cut = _cut(route.points, pins);
      if (cut == null) continue;
      if (hit != null) return null;
      hit = (wire: wire, route: route, cut: cut);
    }
    return hit;
  }

  static ({Sheet sheet, WireSplit split})? previewSplit(
    Sheet sheet,
    RoutingPreview preview,
    Device device, {
    required bool moving,
    required int quarterTurns,
  }) {
    final insertion = WireInsertion._local(sheet, preview);
    final hit = insertion._hit(device);
    if (hit == null ||
        hit.wire.from.ownerId == device.id ||
        hit.wire.to.ownerId == device.id)
      return null;
    return insertion._split(
      device,
      hit.wire.from,
      hit.wire.to,
      '@preview:first',
      '@preview:second',
      moving: moving,
      quarterTurns: quarterTurns,
    );
  }

  static WireMoveTarget? moveTarget(
    EcadProject project,
    String sheetId,
    String deviceId,
    Vec2 position, {
    int quarterTurns = 0,
  }) {
    quarterTurns %= 4;
    final sheet = project.sheetById(sheetId);
    final device = sheet?.deviceById(deviceId);
    if (sheet == null || device == null || device.position == position)
      return null;
    final insertion = WireInsertion(sheet);
    final moved = device.copyWith(
      position: position,
      rotation: SymbolTransform(
        rotation: quarterTurns * 90.0,
      ).angle(device.rotation),
    );
    final hit = insertion._hit(moved);
    if (hit == null ||
        hit.route.conflict != null ||
        hit.wire.from.ownerId == deviceId ||
        hit.wire.to.ownerId == deviceId ||
        insertion._occupiedAt(moved, hit.wire, hit.cut))
      return null;
    // Separate edits can produce the same revision number in two open documents.
    final confirmation = sha256.convert(
      utf8.encode(
        jsonEncode([project, sheetId, deviceId, position, quarterTurns]),
      ),
    );
    return WireMoveTarget(
      confirmation: confirmation.toString(),
      projectId: project.id,
      revision: project.revision,
      sheetId: sheetId,
      deviceId: deviceId,
      position: position,
      quarterTurns: quarterTurns,
      wireId: hit.wire.id,
      from: hit.wire.from,
      to: hit.wire.to,
      path: hit.route.points,
      waypoints: hit.wire.waypoints,
      segment: hit.cut.segment,
      entryPort: hit.cut.entry.ref.portId,
      exitPort: hit.cut.exit.ref.portId,
    );
  }

  static ({Sheet sheet, WireSplit split}) applyMove(
    EcadProject project,
    MoveIntoWire command,
  ) {
    final target = command.target;
    final current = moveTarget(
      project,
      target.sheetId,
      target.deviceId,
      target.position,
      quarterTurns: target.quarterTurns,
    );
    if (!target.matches(current)) throw _stale;
    final sheet = project.sheetById(target.sheetId)!;
    final original = sheet.deviceById(target.deviceId)!;
    final device = original.copyWith(
      position: target.position,
      rotation: SymbolTransform(
        rotation: target.quarterTurns * 90.0,
      ).angle(original.rotation),
    );
    return WireInsertion(sheet)._split(
      device,
      target.from,
      target.to,
      command.firstWireId,
      command.secondWireId,
      moving: true,
      quarterTurns: target.quarterTurns,
    );
  }

  Iterable<Device> placements(
    Wire wire,
    Device device, {
    Vec2? at,
    required RouteBox bounds,
  }) sync* {
    final route = _routing.route(wire);
    if (route.problem case final problem?) throw problem;
    final path = route.points;
    final runs = [for (var i = 1; i < path.length; i++) (path[i - 1], path[i])]
      ..sort((a, b) => b.$1.distanceTo(b.$2).compareTo(a.$1.distanceTo(a.$2)));
    final template = device.copyWith(position: Vec2.zero);
    final pins = _pins(template);
    if (pins == null) throw _invalidCut;
    for (final (a, b) in runs) {
      final horizontal = WireRouter.direction(a, b).y == 0;
      final aligned = (pins.$1.direction.y == 0) == horizontal;
      final oriented =
          aligned
              ? template
              : template.copyWith(rotation: (template.rotation + 270) % 360);
      final (entry, exit) = _pins(oriented)!;
      final center = (a + b - entry.point - exit.point) / 2;
      if (at != null) {
        final candidate = oriented.copyWith(position: at);
        if (_cut([a, b], _pins(candidate)!) != null) yield candidate;
        continue;
      }
      final low =
          horizontal
              ? math.max(math.min(a.x, b.x), bounds.left)
              : math.max(math.min(a.y, b.y), bounds.top);
      final high =
          horizontal
              ? math.min(math.max(a.x, b.x), bounds.right)
              : math.min(math.max(a.y, b.y), bounds.bottom);
      if (low >= high) continue;
      for (final coordinate in _nearMiddle(
        low,
        high,
        horizontal ? center.x : center.y,
      )) {
        final candidate = oriented.copyWith(
          position:
              horizontal
                  ? Vec2(coordinate, center.y)
                  : Vec2(center.x, coordinate),
        );
        if (_cut([a, b], _pins(candidate)!) != null) yield candidate;
      }
    }
  }

  static Iterable<double> _nearMiddle(
    double low,
    double high,
    double center,
  ) sync* {
    final middle = center.clamp(low, high);
    final snapped = (middle / 10).round() * 10.0;
    if (snapped >= low && snapped <= high) yield snapped;
    if (snapped != middle) yield middle;
    for (
      var delta = 10.0;
      snapped - delta >= low || snapped + delta <= high;
      delta += 10
    ) {
      if (snapped - delta >= low) yield snapped - delta;
      if (snapped + delta <= high) yield snapped + delta;
    }
  }

  static (_Pin, _Pin)? _pins(Device device) {
    final ports = geometryFor(device).ports;
    if (device.mode != OccurrenceMode.wiring || ports.length != 2) return null;
    _Pin pin(String id) {
      final terminal = WireRouter.terminal(device, id)!;
      return (
        ref: TerminalRef(deviceId: device.id, portId: id),
        point: terminal.point,
        direction: terminal.direction,
      );
    }

    final a = pin(ports.first.id), b = pin(ports.last.id);
    final axis = WireRouter.direction(a.point, b.point);
    if (axis == Vec2.zero || a.direction != -axis || b.direction != axis)
      return null;
    return (a, b);
  }

  static _Cut? _cut(List<Vec2> path, (_Pin, _Pin) pins) {
    _Cut? found;
    for (var i = 1; i < path.length; i++) {
      final start = path[i - 1], end = path[i];
      if (!WireRouter.onSegment(start, end, pins.$1.point) ||
          !WireRouter.onSegment(start, end, pins.$2.point))
        continue;
      final (entry, exit) =
          pins.$1.direction == WireRouter.direction(start, end)
              ? (pins.$2, pins.$1)
              : pins;
      if (start.distanceTo(entry.point) <= WireRouter.tolerance ||
          end.distanceTo(exit.point) <= WireRouter.tolerance)
        continue;
      if (found != null) throw _ambiguous;
      found = (segment: i, entry: entry, exit: exit);
    }
    return found;
  }

  ({Sheet sheet, WireSplit split}) apply(InsertIntoWire command) => _split(
    command.device,
    command.from,
    command.to,
    command.firstWireId,
    command.secondWireId,
    moving: false,
  );

  bool _occupiedAt(Device device, Wire original, _Cut cut) {
    final a = cut.entry, b = cut.exit;
    if (_routing.ports.values.any(
          (p) => WireRouter.onSegment(a.point, b.point, p.point),
        ) ||
        sheet.corners.any(
          (c) => WireRouter.onSegment(a.point, b.point, c.position),
        ))
      return true;
    final body = WireRouter.body(device);
    for (final wire in _wires) {
      final path = _routing.route(wire).points;
      for (var i = 1; i < path.length; i++) {
        if (identical(wire, original) && i == cut.segment) continue;
        if (body.crosses(path[i - 1], path[i])) return true;
      }
    }
    return false;
  }

  ({Sheet sheet, WireSplit split}) _split(
    Device device,
    WireEndpoint from,
    WireEndpoint to,
    String firstId,
    String secondId, {
    required bool moving,
    int quarterTurns = 0,
  }) {
    final pins = _pins(device);
    if (pins == null) throw _invalidCut;
    final original = between(from, to);
    final route = _routing.route(original);
    if (route.unverified) throw route.problem!;
    final cut = _cut(route.points, pins);
    if (cut == null) throw _invalidCut;
    final a = cut.entry, b = cut.exit;
    if (_occupiedAt(device, original, cut)) throw _occupied;
    if (route.problem case final problem?) throw problem;

    // The consent refers to the original path, before the move reroutes it.
    final placed =
        moving
            ? moveSchematicSelection(sheet, {
              device.id: device.position,
            }, quarterTurns: quarterTurns)
            : sheet.copyWith(devices: [...sheet.devices, device]);
    late final Wire first, second;
    late final Sheet result;
    if (original.isAutomatic) {
      result = placed;
    } else {
      if (firstId == original.id ||
          secondId == original.id ||
          firstId == secondId) {
        throw const EcadException(
          Msg.eachWireSectionNeedsANewId,
          code: 'duplicate_id',
        );
      }
      final (left, right) = _anchors(route.points, original.waypoints, cut);
      first = original.copyWith(id: firstId, to: a.ref, waypoints: left);
      second = original.copyWith(id: secondId, from: b.ref, waypoints: right);
      result = placed.copyWith(
        wires: [
          for (final wire in placed.wires)
            if (identical(wire, original)) ...[first, second] else wire,
        ],
      );
      // Live branches share the move's routing budget and corridor checks.
      if (_preview == null) {
        for (final branch in [first, second]) {
          final next = SheetRouting(result).route(branch);
          if (next.problem case final problem?) throw problem;
        }
      }
    }

    if (moving && _preview == null) {
      final routing = SheetRouting(result);
      final prior = {for (final wire in sheet.wires) wire.id: wire};
      for (final wire in result.wires) {
        final old = prior[wire.id];
        if (old == null) continue;
        if (routing.route(wire).problem case final problem?) {
          if (!canKeepRouteConflict(_routing, old, movedIntoWire: device.id)) {
            throw problem;
          }
        }
      }
    }

    // Occupying a ray can also hide a neighbour's automatic connection.
    final auto = {
      for (final wire
          in _preview?.wires(result) ?? AutoConnect.automaticWires(result))
        if (wire.isAutomatic) wire.id: wire,
    };
    for (final wire in _wires) {
      if (wire.isAutomatic &&
          !identical(wire, original) &&
          auto.remove(wire.id) == null)
        throw _occupied;
    }
    if (original.isAutomatic) {
      if (auto.length != 2) throw _occupied;
      first =
          auto.values
              .where((w) => w.joins(original.from, a.ref))
              .singleOrNull ??
          (throw _occupied);
      second =
          auto.values.where((w) => w.joins(b.ref, original.to)).singleOrNull ??
          (throw _occupied);
    } else if (auto.isNotEmpty) {
      throw _occupied;
    }
    return (
      sheet: result,
      split: (original: original, first: first, second: second),
    );
  }
}

// Keep computed turns too, since each half will be routed independently.
(List<Vec2>, List<Vec2>) _anchors(List<Vec2> path, List<Vec2> via, _Cut cut) {
  final before = <Vec2>[], after = <Vec2>[];
  var next = 0;
  for (var i = 1; i < path.length; i++) {
    final start = path[i - 1], end = path[i];
    while (next < via.length && WireRouter.onSegment(start, end, via[next])) {
      final point = via[next++];
      if (i < cut.segment ||
          i == cut.segment &&
              WireRouter.onSegment(start, cut.entry.point, point)) {
        if (point != cut.entry.point) before.add(point);
      } else if (i > cut.segment ||
          WireRouter.onSegment(cut.exit.point, end, point)) {
        if (point != cut.exit.point) after.add(point);
      }
    }
    final side = i < cut.segment ? before : after;
    if (i < path.length - 1 && side.lastOrNull != end) side.add(end);
  }
  if (next != via.length) throw noRouteAt(via[next]);
  return (before, after);
}
