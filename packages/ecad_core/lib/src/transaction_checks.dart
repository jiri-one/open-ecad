// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'model.dart';
import 'routing.dart';

void checkSchematicChanges(EcadProject before, EcadProject after) {
  final original = {for (final sheet in before.pages) sheet.id: sheet};
  for (final sheet in after.pages) {
    final previous = original[sheet.id];
    if (identical(previous, sheet)) continue;
    if (sheet.wires.length > 1) _checkConnections(previous, sheet);
    if (sheet.devices.length > 1) _checkBodies(previous, sheet);
    if (sheet.corners.length > 1) _checkCorners(previous, sheet);
  }
}

void _checkCorners(Sheet? previous, Sheet sheet) {
  late final old = {
    for (final c in previous?.corners ?? const <ConnectionCorner>[])
      c.id: c.position,
  };
  final positions = <Vec2, String>{};
  for (final corner in sheet.corners) {
    final other = positions[corner.position];
    if (other != null && (old[other] == null || old[other] != old[corner.id])) {
      throw const EcadException(
        'A connection corner already occupies this point.',
        code: 'corner_overlap',
      );
    }
    positions[corner.position] = corner.id;
  }
}

Map<(WireEndpoint, WireEndpoint), int> _counts(List<Wire> wires) {
  final counts = <(WireEndpoint, WireEndpoint), int>{};
  for (final w in wires) {
    final reverse = (w.to, w.from);
    final pair = counts.containsKey(reverse) ? reverse : (w.from, w.to);
    counts[pair] = (counts[pair] ?? 0) + 1;
  }
  return counts;
}

void _checkConnections(Sheet? previous, Sheet sheet) {
  late final old = _counts(previous?.wires ?? const []);
  for (final entry in _counts(sheet.wires).entries) {
    if (entry.value < 2) continue;
    final (a, b) = entry.key;
    if (entry.value > (old[(a, b)] ?? old[(b, a)] ?? 0)) {
      throw EcadException(
        'Two wires connect the same endpoints on sheet ${sheet.number}.',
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

void _checkBodies(Sheet? previous, Sheet sheet) {
  late final old = {
    for (final device in previous?.devices ?? const <Device>[])
      device.id: WireRouter.body(device),
  };
  final bodies = [
    for (final device in sheet.devices) (device.id, WireRouter.body(device)),
  ]..sort((a, b) => a.$2.left.compareTo(b.$2.left));
  for (final (i, (id, body)) in bodies.indexed) {
    for (var j = i + 1; j < bodies.length; j++) {
      final (otherId, other) = bodies[j];
      if (other.left >= body.right) break;
      if (!_overlap(body, other)) continue;
      final a = old[id], b = old[otherId];
      if (a != null && b != null && _overlap(a, b)) continue;
      throw EcadException(
        'Symbols $id and $otherId overlap on sheet ${sheet.number}.',
        code: 'symbol_overlap',
      );
    }
  }
}
