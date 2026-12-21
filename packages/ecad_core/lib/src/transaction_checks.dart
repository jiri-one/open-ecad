// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'autoconnect.dart';
import 'batch_sort.dart';
import 'catalog.dart';
import 'commands.dart';
import 'corner_wiring.dart';
import 'junctions.dart';
import 'model.dart';
import 'resolver.dart';
import 'routing.dart';
import 'schematic_delta.dart';
import 'sheet_routing.dart';
import 'symbol_replacement.dart';
import 'wire_insertion.dart';

Iterable<void> checkSchematicChanges(
  EcadProject before,
  EcadProject after,
  List<EcadCommand> commands,
  List<CornerCut> cuts,
  List<WireSplit> splits,
  Map<String, Map<String, String>> renamedPorts,
  Map<String, Wire> connections,
  JunctionResult? junction, {
  bool sameWireEnds = false,
  SchematicDelta? delta,
  bool cooperative = false,
}) sync* {
  if (junction != null) {
    if (cuts.isNotEmpty) throw _split;
    junction.check(after.sheetById(junction.sheet.id));
  }
  // Two explicit corner commands can hide a crossing from each other.
  if (cuts.length > 1) throw _split;
  final cut = cuts.firstOrNull;
  final original = {for (final sheet in before.pages) sheet.id: sheet};
  late final added = {
    for (final c in commands.whereType<AddSheet>()) c.sheet.id: c.sheet,
  };
  final requested = {
    for (final command in commands.whereType<Connect>())
      if (command.wire.waypoints.isEmpty) command.wire,
  };
  var changed = false;
  for (final sheet in after.pages) {
    final previous = original[sheet.id];
    if (identical(previous, sheet)) continue;
    if (previous != null) _checkDrawingLocks(previous, sheet);
    if (cooperative) {
      if (previous != null) yield* SheetRouting(previous).prepareRoutes();
      yield* SheetRouting(sheet).prepareRoutes();
    }
    if (commands.length > 1 && sheet.corners.isNotEmpty) {
      final start = previous ?? added[sheet.id];
      if (start != null) {
        final corners = changedCorners(start, sheet)
          ..removeWhere((c) => c.id == junction?.corner.id);
        if (cut == null) {
          // A later command can create or clear a crossing under an earlier drop.
          checkCornerCrossings(start, sheet, corners);
        } else if (corners.any((c) => c.id != cut.cornerId)) {
          throw _split;
        }
      }
    }
    changed = true;
    if (sheet.wires.length > 1) _checkConnections(previous, sheet);
    final replaced =
        renamedPorts.isNotEmpty &&
        sheet.devices.any((d) => renamedPorts.containsKey(d.id));
    if (sheet.devices.length > 1 || replaced)
      yield* _checkBodies(previous, sheet, replaced);
    if (replaced) _checkReplacementPorts(previous, sheet, renamedPorts);
    if (sheet.corners.length > 1) _checkCorners(previous, sheet);
    yield* _checkRoutes(
      previous,
      sheet,
      cut,
      renamedPorts,
      replaced,
      junction,
      connections,
      requested,
    );
    yield null;
  }
  if (changed &&
      !sameWireEnds &&
      !commands.every(_preservesWiring) &&
      !_explicitAdditions(commands, delta))
    yield* _checkNets(
      before,
      after,
      commands,
      cut,
      splits,
      renamedPorts,
      connections,
      junction?.freeLead,
      delta,
    );
}

bool _explicitAdditions(List<EcadCommand> commands, SchematicDelta? delta) {
  if (delta == null ||
      commands.any(
        (c) =>
            c is! AddContinuationMarker &&
            (c is! AddWire || c.wire.isAutomatic),
      )) {
    return false;
  }
  // An added port can displace an automatic wire on the same sheet.
  for (final sheet in delta.changed) {
    final prior = delta.before.sheetById(sheet.id)!;
    final original = AutoConnect.automaticWires(prior);
    final current = AutoConnect.automaticWires(sheet);
    if (original.length != current.length) return false;
    final ends = original.map((wire) => wire.orderedEnds).toSet();
    if (current.any((wire) => !ends.contains(wire.orderedEnds))) return false;
  }
  return true;
}

bool _preservesWiring(EcadCommand command) => switch (command) {
  SetReferenceSettings() ||
  SetReferenceOverrides() ||
  SetMainFunction() ||
  SetPreferredOccurrence() ||
  ReorderSheets() ||
  RefreshLineView() => true,
  AddSheet(:final sheet, :final electricalLinks) =>
    electricalLinks.isEmpty &&
        sheet.wires.isEmpty &&
        sheet.corners.isEmpty &&
        sheet.continuations.isEmpty &&
        sheet.devices.every(
          (device) => device.mode == OccurrenceMode.reference,
        ),
  _ => false,
};

void _checkDrawingLocks(Sheet before, Sheet after) {
  if (before.drawingLayers.isEmpty && after.drawingLayers.isEmpty) return;
  for (final layer in before.drawingLayers) {
    if (!layer.locked) continue;
    final next = after.drawingLayer(layer.id);
    if (next == null ||
        next.locked &&
            !identical(layer, next) &&
            jsonEncode(layer) != jsonEncode(next)) {
      throw const EcadException(Msg.lockedDrawingLayer, code: 'locked_layer');
    }
  }
  final protected = {...before.protectedGraphics, ...after.protectedGraphics};
  if (protected.isEmpty) return;
  final old = before.graphics.where((g) => protected.contains(g.id)).iterator;
  final current =
      after.graphics.where((g) => protected.contains(g.id)).iterator;
  // A layer toggle can arrive with a freshly decoded copy of the same sheet.
  while (old.moveNext()) {
    if (!current.moveNext() ||
        old.current.id != current.current.id ||
        !identical(old.current, current.current) &&
            jsonEncode(old.current) != jsonEncode(current.current)) {
      throw const EcadException(Msg.lockedDrawingLayer, code: 'locked_layer');
    }
  }
  if (current.moveNext()) {
    throw const EcadException(Msg.lockedDrawingLayer, code: 'locked_layer');
  }
}

Iterable<void> _checkRoutes(
  Sheet? previous,
  Sheet sheet,
  CornerCut? cut,
  Map<String, Map<String, String>> renamedPorts,
  bool replaced,
  JunctionResult? junction,
  Map<String, Wire> connections,
  Set<Wire> requested,
) sync* {
  if (sheet.wires.isEmpty) return;
  var work = 0;
  final old = {
    for (final wire in previous?.wires ?? const <Wire>[]) wire.id: wire,
  };
  final routing = SheetRouting(sheet);
  final turns = previous != null && _turnedSymbol(previous, sheet);
  final reshaped = <String>{};
  if (connections.isNotEmpty) {
    for (final wire in sheet.wires) {
      final original = old[wire.id];
      if (original != null &&
          connections.containsKey(wire.id) &&
          _sameEnds(original, wire) &&
          _changedAnchors(original, wire)) {
        reshaped.add(wire.id);
      }
    }
  }
  for (final wire in sheet.wires) {
    if (++work % 16 == 0) yield null;
    final original = old[wire.id];
    if (original != null &&
        _sameEnds(original, wire) &&
        !renamedPorts.containsKey(wire.from.ownerId) &&
        !renamedPorts.containsKey(wire.to.ownerId)) {
      if (replaced ||
          turns ||
          reshaped.isNotEmpty ||
          _changedAnchors(original, wire)) {
        final problem = routing.route(wire).problem;
        if (problem != null &&
            (reshaped.contains(wire.id) ||
                SheetRouting(previous!).route(original).conflict == null)) {
          throw problem;
        }
      }
      continue;
    }
    // A cut arm can end exactly on the port it retains.
    final branch =
        cut?.branches.contains(wire) == true ||
        junction?.splits.any(
              (s) => s.first.id == wire.id || s.second.id == wire.id,
            ) ==
            true;
    final converted =
        previous != null &&
        requested.contains(wire) &&
        routing.ports[wire.from]!.point == routing.ports[wire.to]!.point &&
        AutoConnect.automaticWires(
          previous,
        ).any((edge) => _sameEnds(edge, wire));
    for (final (end, other) in [(wire.from, wire.to), (wire.to, wire.from)]) {
      if (routing.ambiguous(end, except: branch || converted ? other : null)) {
        final point = routing.ports[end]!.point;
        throw EcadException(
          Msg.severalTerminalsShareThisPointChooseAnother(point.x, point.y),
          code: 'ambiguous_port',
        );
      }
    }
    if (routing.route(wire).problem case final problem?) throw problem;
  }
}

bool _turnedSymbol(Sheet before, Sheet after) {
  final angles = <String, Object>{
    for (final d in before.devices) d.id: d.rotation,
    for (final c in before.corners) c.id: c.orientation,
    for (final m in before.continuations) m.id: m.direction,
  };
  bool changed(String id, Object angle) =>
      angles.containsKey(id) && angles[id] != angle;
  return after.devices.any((d) => changed(d.id, d.rotation)) ||
      after.corners.any((c) => changed(c.id, c.orientation)) ||
      after.continuations.any((m) => changed(m.id, m.direction));
}

bool _changedAnchors(Wire a, Wire b) {
  if (identical(a, b)) return false;
  if (a.waypoints.length != b.waypoints.length) return true;
  for (var i = 0; i < a.waypoints.length; i++) {
    if (a.waypoints[i] != b.waypoints[i]) return true;
  }
  return false;
}

bool _sameEnds(Wire a, Wire b) => a.joins(b.from, b.to);

Iterable<void> _checkNets(
  EcadProject before,
  EcadProject after,
  List<EcadCommand> commands,
  CornerCut? cut,
  List<WireSplit> splits,
  Map<String, Map<String, String>> renamedPorts,
  Map<String, Wire> connections,
  Wire? freeLead,
  SchematicDelta? delta,
) sync* {
  final local = delta?.networks(commands);
  if (local == null)
    yield* ConnectivityIndex.prepare(before, includeDrafts: true);
  final original = local?.$1 ?? ConnectivityIndex.forEditing(before);
  // A symbol can give the same physical terminal a different port name.
  WireEndpoint rename(WireEndpoint ref) => remapPort(ref, renamedPorts);
  final old =
      renamedPorts.isEmpty
          ? original
          : ConnectivityIndex.fromWiring(
            original.resolver,
            {
              for (final e in original.portNodes.entries)
                rename(e.key): e.value,
            },
            [
              for (final w in original.wires)
                w.copyWith(from: rename(w.from), to: rename(w.to)),
            ],
          );
  if (old.portNodes.isEmpty && splits.isEmpty) return;
  yield null;
  if (local == null)
    yield* ConnectivityIndex.prepare(after, includeDrafts: true);
  final current = local?.$2 ?? ConnectivityIndex.forEditing(after);
  yield null;
  if (splits.isEmpty) {
    final ports = old.portNodes.keys;
    var unchanged = true, count = 0;
    for (final port in ports) {
      if (!current.portNodes.containsKey(port)) {
        unchanged = false;
        break;
      }
      if (++count % 128 == 0) yield null;
    }
    for (final (source, target) in [(old, current), (current, old)]) {
      if (!unchanged) break;
      for (final pair in source.disconnectionSteps(target, ports)) {
        if (pair != null) {
          unchanged = false;
          break;
        }
        yield null;
      }
    }
    if (unchanged) return;
  }
  final deleted = <String>{};
  final disconnected = <String>{};
  final updates = <String, Wire>{};
  final corners = <String>{};
  final bindings = <WireEndpoint, ElectricalNode>{};
  void rebind(Device device) {
    for (final port in geometryFor(device).ports) {
      final ref = TerminalRef(deviceId: device.id, portId: port.id);
      final previous = old.portNodes[ref];
      final terminal = terminalIdFor(device, port.id);
      if (previous != null &&
          previous.componentId == device.componentId &&
          terminal != null) {
        bindings[ref] = ElectricalNode.terminal(device.componentId, terminal);
      }
    }
  }

  for (final command in commands) {
    switch (command) {
      case DeleteWire():
        disconnected.add(command.wireId);
      case DeleteWiring():
        disconnected.addAll(command.wireIds);
        deleted.addAll(command.cornerIds);
        deleted.addAll(command.markerIds);
      case DeleteDevices():
        deleted.addAll(command.ids);
      case DeleteConnectionCorner():
        deleted.add(command.cornerId);
      case DeleteContinuationMarker():
        deleted.add(command.markerId);
      case DeleteSheet():
        final sheet = old.resolver.sheets[command.sheetId];
        if (sheet == null) continue;
        deleted.addAll(sheet.devices.map((d) => d.id));
        deleted.addAll(sheet.corners.map((c) => c.id));
        deleted.addAll(sheet.continuations.map((m) => m.id));
      case UpdateWire(:final wire):
        updates[wire.id] = connections[wire.id]!;
      case AddConnectionCorner(:final corner)
          when corner.kind == JunctionKind.corner:
        corners.add(corner.id);
      case UpdateDevice():
        rebind(command.device);
      case UpdateDevices():
        command.devices.forEach(rebind);
      case UpdateContinuationMarker(:final marker):
        bindings[ContinuationRef(markerId: marker.id)] = ElectricalNode.link(
          marker.linkId,
        );
      default:
        break;
    }
  }
  if (cut != null) {
    // The free arm of a cut can reach an unrelated net.
    corners.remove(cut.cornerId);
    for (final branch in cut.branches) {
      connections[branch.id] = branch;
    }
  }

  if (splits.isNotEmpty) {
    final owners = <ElectricalNode, String>{};
    final inserted = {
      for (final c in commands.whereType<InsertIntoWire>()) c.device.id,
      for (final c in commands.whereType<MoveIntoWire>()) c.target.deviceId,
    };
    for (final entry in current.portNodes.entries) {
      final owner = entry.key.ownerId;
      final other = owners.putIfAbsent(entry.value, () => owner);
      if (other != owner &&
          (inserted.contains(owner) || inserted.contains(other)))
        throw _merge;
    }
  }
  final replaced = <(WireEndpoint, WireEndpoint)>{};
  final branches = <String, Wire>{};
  for (final split in splits) {
    final original = split.original;
    final from = old.portNodes[original.from], to = old.portNodes[original.to];
    if (from != null &&
        to != null &&
        !old.connected(from, to) &&
        connections[original.id]?.joins(original.from, original.to) != true)
      throw _merge;
    replaced.add((original.from, original.to));
    replaced.add((original.to, original.from));
    branches.remove(original.id);
    for (final branch in [split.first, split.second]) {
      branches[branch.id] = branch;
    }
  }
  if (branches.isNotEmpty) {
    final actual = {for (final wire in current.wires) wire.id: wire};
    for (final branch in branches.values) {
      final wire = actual[branch.id];
      if (wire == null || !_sameEnds(wire, branch)) throw _split;
    }
  }
  final uncut = old.wires.where((w) => !replaced.contains((w.from, w.to)));

  // Only the specific deleted or cut edges may disappear, even in a mixed batch.
  final retained = [...branches.values];
  for (final wire in uncut) {
    if (deleted.contains(wire.from.ownerId) ||
        deleted.contains(wire.to.ownerId) ||
        disconnected.contains(wire.id))
      continue;
    if (cut != null &&
        cut.original.id == wire.id &&
        cutsOriginalWire(
          old.resolver.sheets[cut.sheetId],
          current.resolver.sheets[cut.sheetId],
          wire,
          cut,
        ))
      continue;
    if (updates[wire.id] case final update? when !_sameEnds(update, wire))
      continue;
    if (!current.portNodes.containsKey(wire.from) ||
        !current.portNodes.containsKey(wire.to))
      throw _split;
    retained.add(wire);
  }
  final ports = {
    ...old.portNodes.keys.where((p) => !deleted.contains(p.ownerId)),
    for (final w in branches.values) ...[w.from, w.to],
  };
  final nodes = {...current.portNodes, ...old.portNodes, ...bindings};
  final required = ConnectivityIndex.fromWiring(old.resolver, nodes, retained);
  for (final pair in required.disconnectionSteps(current, ports)) {
    if (pair != null) throw _split;
    yield null;
  }

  bool explicitConnection(Wire wire) {
    if (wire.isAutomatic) {
      return corners.contains(wire.from.ownerId) ||
          corners.contains(wire.to.ownerId);
    }
    final target = connections[wire.id];
    return target != null && _sameEnds(wire, target);
  }

  // Deleting a manual route can restore the same connection automatically.
  final allowed = ConnectivityIndex.fromWiring(old.resolver, nodes, [
    ...uncut,
    ...branches.values,
    if (freeLead != null) freeLead,
    ...current.wires.where(explicitConnection),
  ]);
  for (final pair in current.disconnectionSteps(allowed, ports)) {
    if (pair != null) throw _merge;
    yield null;
  }
}

const _merge = EcadException(
  Msg.thisEditWouldMergeSeparateNetsConnect,
  code: 'net_merge',
);

const _split = EcadException(
  Msg.thisEditWouldBreakAnExistingConnection,
  code: 'net_split',
);

void _checkCorners(Sheet? previous, Sheet sheet) {
  late final old = {
    for (final c in previous?.corners ?? const <ConnectionCorner>[])
      c.id: c.position,
  };
  final positions = <Vec2, String>{};
  for (final corner in sheet.corners) {
    final other = positions[corner.position];
    if (other != null && (old[other] == null || old[other] != old[corner.id])) {
      throw EcadException(
        Msg.aConnectionCornerAlreadyOccupiesThisPoint(
          corner.position.x,
          corner.position.y,
        ),
        code: 'corner_overlap',
      );
    }
    positions[corner.position] = corner.id;
  }
}

Map<(WireEndpoint, WireEndpoint), int> _counts(Sheet? sheet) {
  final counts = <(WireEndpoint, WireEndpoint), int>{};
  if (sheet == null) return counts;
  for (final w in sheet.wires) {
    final a = sheet.wiringPoint(w.from), b = sheet.wiringPoint(w.to);
    final reverse = (b, a);
    final pair = counts.containsKey(reverse) ? reverse : (a, b);
    counts[pair] = (counts[pair] ?? 0) + 1;
  }
  return counts;
}

void _checkConnections(Sheet? previous, Sheet sheet) {
  late final old = _counts(previous);
  for (final entry in _counts(sheet).entries) {
    if (entry.value < 2) continue;
    final (a, b) = entry.key;
    if (entry.value > (old[(a, b)] ?? old[(b, a)] ?? 0)) {
      throw EcadException(
        Msg.aWireAlreadyConnectsTheseTerminalsOn(sheet.number),
        code: 'duplicate_connection',
      );
    }
  }
}

bool _overlap(RouteBox a, RouteBox b) =>
    a.left < b.right - AutoConnect.tolerance &&
    a.right > b.left + AutoConnect.tolerance &&
    a.top < b.bottom - AutoConnect.tolerance &&
    a.bottom > b.top + AutoConnect.tolerance;

void _checkReplacementPorts(
  Sheet? previous,
  Sheet sheet,
  Map<String, Map<String, String>> renamedPorts,
) {
  final routing = SheetRouting(sheet);
  late final old = {
    if (previous != null)
      for (final e in SheetRouting(previous).ports.entries)
        remapPort(e.key, renamedPorts): e.value.point,
  };
  final seen = <Vec2, WireEndpoint>{};
  for (final MapEntry(key: ref, value: terminal) in routing.ports.entries) {
    final point = terminal.point;
    final other = seen[point];
    if (other != null &&
        sheet.wiringPoint(ref) != sheet.wiringPoint(other) &&
        (renamedPorts.containsKey(ref.ownerId) ||
            renamedPorts.containsKey(other.ownerId)) &&
        (old[ref] == null || old[ref] != old[other])) {
      throw EcadException(
        Msg.severalTerminalsShareThisPointChooseAnother(point.x, point.y),
        code: 'ambiguous_port',
      );
    }
    seen[point] = ref;
  }
  if (sheet.corners.isEmpty) return;
  late final oldCorners = {
    for (final corner in previous?.corners ?? const <ConnectionCorner>[])
      corner.id: corner,
  };
  bool overlaps(RouteBox body, ConnectionCorner corner) => corner.arms.any(
    (id) => body.crosses(corner.position, corner.portPosition(id)!),
  );
  for (final id in renamedPorts.keys) {
    final body = routing.bodies[id];
    if (body == null) continue;
    for (final corner in sheet.corners) {
      if (!overlaps(body, corner)) continue;
      final before =
          previous == null ? null : SheetRouting(previous).bodies[id];
      final prior = oldCorners[corner.id];
      if (before != null && prior != null && overlaps(before, prior)) continue;
      throw EcadException(
        Msg.symbolsAndOverlapOnSheet(id, corner.id, sheet.number),
        code: 'symbol_overlap',
      );
    }
  }
}

Iterable<void> _checkBodies(Sheet? previous, Sheet sheet, bool replaced) sync* {
  if (!replaced && previous != null && previous.sameSchematicBodies(sheet))
    return;
  var work = 0;
  late final old =
      previous == null
          ? const <String, RouteBox>{}
          : SheetRouting(previous).bodies;
  final bodies = <(String, RouteBox)>[];
  for (final device in sheet.devices) {
    bodies.add((device.id, WireRouter.body(device)));
    if (++work % 64 == 0) yield null;
  }
  if (replaced) {
    for (final marker in sheet.continuations) {
      bodies.add((marker.id, WireRouter.markerBody(marker)));
      if (++work % 64 == 0) yield null;
    }
  }
  yield* sortInBatches(bodies, (a, b) => a.$2.left.compareTo(b.$2.left));
  yield null;
  for (final (i, (id, body)) in bodies.indexed) {
    for (var j = i + 1; j < bodies.length; j++) {
      if (++work % 256 == 0) yield null;
      final (otherId, other) = bodies[j];
      if (other.left >= body.right) break;
      if (!_overlap(body, other)) continue;
      final a = old[id], b = old[otherId];
      if (a != null && b != null && _overlap(a, b)) continue;
      throw EcadException(
        Msg.symbolsAndOverlapOnSheet(id, otherId, sheet.number),
        code: 'symbol_overlap',
      );
    }
  }
}
