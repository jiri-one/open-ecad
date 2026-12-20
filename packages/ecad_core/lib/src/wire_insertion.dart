// SPDX-License-Identifier: GPL-3.0-or-later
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
  'Oba vývody musí ležet na stejném přímém úseku a mířit podél vodiče.',
  code: 'invalid_wire_insertion',
);
const _occupied = EcadException(
  'V místě vložení je další přípoj nebo vodič. Zvolte volný úsek.',
  code: 'wire_insertion_occupied',
);
const _ambiguous = EcadException(
  'V tomto místě nelze určit jediný vodič k rozdělení.',
  code: 'ambiguous_wire',
);

class WireInsertion {
  WireInsertion(this.sheet);
  final Sheet sheet;
  late final _wires = AutoConnect.wires(sheet);
  late final _routing = SheetRouting(sheet);

  Wire between(WireEndpoint from, WireEndpoint to) {
    final matches = _wires.where((w) => w.joins(from, to));
    if (matches.isEmpty) {
      throw const EcadException(
        'Mezi těmito vývody není přímý spoj.',
        code: 'missing_wire',
      );
    }
    return matches.singleOrNull ?? (throw _ambiguous);
  }

  Wire? at(Device device) {
    final pins = _pins(device);
    if (pins == null) return null;
    return _wires
        .where((w) => _cut(_routing.route(w).points, pins) != null)
        .singleOrNull;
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
      if (!_on(start, end, pins.$1.point) || !_on(start, end, pins.$2.point))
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

  ({Sheet sheet, WireSplit split}) apply(InsertIntoWire command) {
    final device = command.device;
    final pins = _pins(device);
    if (pins == null) throw _invalidCut;
    final original = between(command.from, command.to);
    final route = _routing.route(original);
    final cut = _cut(route.points, pins);
    if (cut == null) throw _invalidCut;
    final a = cut.entry, b = cut.exit;
    if (_routing.ports.values.any((p) => _on(a.point, b.point, p.point)) ||
        sheet.corners.any((c) => _on(a.point, b.point, c.position)))
      throw _occupied;
    if (route.conflict != null || !route.visits(original.waypoints))
      throw noRoute;
    final body = WireRouter.body(device);
    for (final wire in _wires) {
      final path = _routing.route(wire).points;
      for (var i = 1; i < path.length; i++) {
        if (identical(wire, original) && i == cut.segment) continue;
        if (body.crosses(path[i - 1], path[i])) throw _occupied;
      }
    }

    final devices = [...sheet.devices, device];
    late final Wire first, second;
    late final Sheet result;
    if (original.isAutomatic) {
      result = sheet.copyWith(devices: devices);
    } else {
      if (command.firstWireId == original.id ||
          command.secondWireId == original.id) {
        throw const EcadException(
          'Každá část vodiče potřebuje nové ID.',
          code: 'duplicate_id',
        );
      }
      final (left, right) = _anchors(route.points, original.waypoints, cut);
      first = original.copyWith(
        id: command.firstWireId,
        to: a.ref,
        waypoints: left,
      );
      second = original.copyWith(
        id: command.secondWireId,
        from: b.ref,
        waypoints: right,
      );
      result = sheet.copyWith(
        devices: devices,
        wires: [
          for (final wire in sheet.wires)
            if (identical(wire, original)) ...[first, second] else wire,
        ],
      );
      for (final branch in [first, second]) {
        final next = SheetRouting(result).route(branch);
        if (next.conflict != null || !next.visits(branch.waypoints))
          throw noRoute;
      }
    }

    // Occupying a ray can also hide a neighbour's automatic connection.
    final auto = {
      for (final wire in AutoConnect.automaticWires(result)) wire.id: wire,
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

bool _on(Vec2 a, Vec2 b, Vec2 point) {
  const e = AutoConnect.tolerance;
  bool between(double x, double y, double p) =>
      (x - e <= p && p <= y + e) || (y - e <= p && p <= x + e);
  return between(a.x, b.x, point.x) && between(a.y, b.y, point.y);
}

// Keep computed turns too, since each half will be routed independently.
(List<Vec2>, List<Vec2>) _anchors(List<Vec2> path, List<Vec2> via, _Cut cut) {
  final before = <Vec2>[], after = <Vec2>[];
  var next = 0;
  for (var i = 1; i < path.length; i++) {
    final start = path[i - 1], end = path[i];
    while (next < via.length && _on(start, end, via[next])) {
      final point = via[next++];
      if (i < cut.segment ||
          i == cut.segment && _on(start, cut.entry.point, point)) {
        if (point != cut.entry.point) before.add(point);
      } else if (i > cut.segment || _on(cut.exit.point, end, point)) {
        if (point != cut.exit.point) after.add(point);
      }
    }
    final side = i < cut.segment ? before : after;
    if (i < path.length - 1 && side.lastOrNull != end) side.add(end);
  }
  if (next != via.length) throw noRoute;
  return (before, after);
}
