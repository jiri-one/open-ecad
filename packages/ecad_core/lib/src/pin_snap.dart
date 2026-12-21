// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted from OpenECraft crates/openecraft-model/src/snap_lines.rs
// at 7161e099a33c281091e9a100e5ff5dd0612219a3. See THIRD_PARTY_NOTICES.md.
import 'catalog.dart';
import 'model.dart';
import 'sheet_routing.dart';

class PinSnap {
  PinSnap(
    Sheet sheet, {
    required this.grid,
    Set<String> movingIds = const {},
    Sheet? movingSheet,
    Map<String, Wire>? wireIndex,
    Set<String> hiddenIds = const {},
  }) {
    final xs = <double>{};
    final ys = <double>{};
    final movingEnds = <WireEndpoint>{};
    if (movingIds.isNotEmpty) {
      final wires =
          wireIndex == null
              ? sheet.wires.where((w) => movingIds.contains(w.id))
              : movingIds.map((id) => wireIndex[id]).nonNulls;
      for (final wire in wires) {
        if (hiddenIds.contains(wire.id)) continue;
        movingEnds.add(wire.from);
        movingEnds.add(wire.to);
      }
    }
    // Wire ends already belong to ports, so snapping need not route the sheet.
    final turned = movingSheet == null ? null : SheetRouting(movingSheet).ports;
    for (final entry in SheetRouting(sheet).ports.entries) {
      final ref = entry.key;
      if (hiddenIds.contains(ref.ownerId)) continue;
      final point = entry.value.point;
      if (movingIds.contains(ref.ownerId) || movingEnds.contains(ref)) {
        _moving.add(turned?[ref]?.point ?? point);
        continue;
      }
      final rounded = point.snapped(grid);
      if (point.x != rounded.x) xs.add(point.x);
      if (point.y != rounded.y) ys.add(point.y);
    }
    _xs = xs.toList()..sort();
    _ys = ys.toList()..sort();
  }

  final double grid;
  final _moving = <Vec2>[];
  late final List<double> _xs, _ys;

  Vec2 snapPoint(Vec2 point) => _snap(point, const [Vec2.zero]);

  Vec2 snapPlacement(Device device) => _snap(device.position, [
    if (device.mode == OccurrenceMode.wiring)
      for (final port in geometryFor(device).ports)
        device.transform.vector(port.position),
  ]);

  Vec2 snapDelta(Vec2 delta) => _snap(delta, _moving);

  Vec2 _snap(Vec2 value, List<Vec2> pins) {
    final rounded = value.snapped(grid);
    if (pins.isEmpty || value == rounded || (_xs.isEmpty && _ys.isEmpty)) {
      return rounded;
    }
    return Vec2(
      _nearest(_xs, value.x, rounded.x, pins.map((p) => p.x)),
      _nearest(_ys, value.y, rounded.y, pins.map((p) => p.y)),
    );
  }

  static double _nearest(
    List<double> lines,
    double value,
    double rounded,
    Iterable<double> offsets,
  ) {
    if (lines.isEmpty || value == rounded) return rounded;
    var best = rounded;
    var distance = (value - rounded).abs();
    for (final offset in offsets) {
      final pin = value + offset;
      var low = 0, high = lines.length;
      while (low < high) {
        final mid = (low + high) ~/ 2;
        if (lines[mid] < pin) {
          low = mid + 1;
        } else {
          high = mid;
        }
      }
      for (var i = low - 1; i <= low; i++) {
        if (i < 0 || i >= lines.length) continue;
        final candidate = lines[i] - offset;
        // Subtracting decimal coordinates can put the midpoint one bit closer to a pin.
        if (value == (candidate + rounded) / 2) continue;
        final gap = (candidate - value).abs();
        if (gap == 0) return candidate;
        // Equal pin shifts must not depend on selection order.
        if (gap < distance ||
            (gap == distance && best != rounded && candidate < best)) {
          best = candidate;
          distance = gap;
        }
      }
    }
    return best;
  }
}
