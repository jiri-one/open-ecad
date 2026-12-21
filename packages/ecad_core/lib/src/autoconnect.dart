// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';

import 'sheet_routing.dart';
import 'model.dart';
import 'routing.dart';

/// Derived from one immutable sheet; no identity or geometry is shared between documents.
abstract final class AutoConnect {
  static const tolerance = 1e-6;

  static Iterable<WireEndpoint> manualPorts(Sheet sheet) sync* {
    for (final d in sheet.devices) {
      for (final id in d.manualPorts.ids) {
        yield TerminalRef(deviceId: d.id, portId: id);
      }
    }
    for (final c in sheet.corners) {
      for (final id in c.manualPorts.ids) {
        yield CornerRef(cornerId: c.id, portId: id);
      }
    }
    for (final m in sheet.continuations) {
      if (m.manualOnly) yield ContinuationRef(markerId: m.id);
    }
  }

  static List<Wire> wires(Sheet sheet) =>
      List.unmodifiable([...sheet.wires, ...automaticWires(sheet)]);

  // Corner cuts may reuse a wire ID for a different pair of ends.
  static Set<Wire> difference(Map<String, Wire> a, Map<String, Wire> b) =>
      Set.unmodifiable(
        a.values.where((w) => b[w.id]?.joins(w.from, w.to) != true),
      );

  static final _cache = Expando<List<Wire>>();

  static List<Wire> automaticWires(
    Sheet sheet, {
    Set<WireEndpoint> reserved = const {},
  }) {
    if (reserved.isNotEmpty) return _derive(sheet, reserved);
    return _cache[sheet] ??= _derive(sheet, reserved);
  }

  static List<Wire> _derive(Sheet sheet, Set<WireEndpoint> reserved) {
    if (sheet.type != SheetType.multiLine &&
        sheet.type != SheetType.singleLine) {
      return const [];
    }
    final routing = SheetRouting(sheet);
    final ports = [
      for (final entry in routing.ports.entries)
        (ref: entry.key, terminal: entry.value),
    ];
    final occupied = {
      ...reserved,
      ...manualPorts(sheet),
      for (final w in sheet.wires) ...[w.from, w.to],
    };
    for (final corner in sheet.corners) {
      if (routing.bodies.values.any(
        (body) => corner.arms.any(
          (arm) => body.crosses(corner.position, corner.portPosition(arm)!),
        ),
      )) {
        occupied.addAll([
          for (final port in corner.arms)
            CornerRef(cornerId: corner.id, portId: port),
        ]);
      }
    }
    final result = <Wire>[];
    for (final horizontal in [true, false]) {
      double across(WireTerminal t) => horizontal ? t.point.y : t.point.x;
      double along(WireTerminal t) => horizontal ? t.point.x : t.point.y;
      final direction = horizontal ? const Vec2(1, 0) : const Vec2(0, 1);
      final sorted = [...ports]..sort((a, b) {
        final order = across(a.terminal).compareTo(across(b.terminal));
        return order != 0
            ? order
            : along(a.terminal).compareTo(along(b.terminal));
      });
      // Tolerance is not transitive. Each ray needs its own symmetric window.
      final active = SplayTreeMap<double, Set<WireEndpoint>>();
      final nearest = <WireEndpoint, WireEndpoint>{};
      var start = 0, end = 0;
      for (final (:ref, :terminal) in sorted) {
        if (occupied.contains(ref)) continue;
        final forward = terminal.direction.distanceTo(direction) <= tolerance;
        if (!forward && terminal.direction.distanceTo(-direction) > tolerance)
          continue;
        final cross = across(terminal);
        while (end < sorted.length &&
            across(sorted[end].terminal) - cross <= tolerance) {
          final port = sorted[end++];
          (active[along(port.terminal)] ??= {}).add(port.ref);
        }
        while (cross - across(sorted[start].terminal) > tolerance) {
          final port = sorted[start++];
          final at = along(port.terminal);
          final row = active[at]!..remove(port.ref);
          if (row.isEmpty) active.remove(at);
        }
        final at = along(terminal);
        final before = active.lastKeyBefore(at);
        final after = active.firstKeyAfter(at);
        final same = active[at]!;
        final nearBefore = before != null && at - before <= tolerance;
        final nearAfter = after != null && after - at <= tolerance;
        if (same.length > 1) {
          if (same.length == 2 && !nearBefore && !nearAfter) {
            nearest[ref] = same.first == ref ? same.last : same.first;
          }
          continue;
        }
        if (nearBefore && nearAfter) continue;
        final next =
            nearBefore
                ? before
                : nearAfter
                ? after
                : forward
                ? after
                : before;
        if (next != null && active[next]!.length == 1) {
          nearest[ref] = active[next]!.single;
        }
      }
      for (final (:ref, :terminal) in sorted) {
        final other = nearest[ref];
        if (other == null ||
            nearest[other] != ref ||
            ref.ownerId == other.ownerId ||
            terminal.direction.distanceTo(direction) > tolerance)
          continue;
        final target = routing.ports[other]!;
        if (target.direction.distanceTo(-direction) > tolerance ||
            routing.obstruction(
                  terminal.point,
                  target.point,
                  from: ref,
                  to: other,
                ) !=
                null)
          continue;
        result.add(_AutomaticWire(ref, other));
      }
    }
    return List.unmodifiable(result);
  }
}

class _AutomaticWire extends Wire {
  _AutomaticWire(WireEndpoint from, WireEndpoint to)
    : super(id: '@auto:${_key(from)}>${_key(to)}', from: from, to: to);
  @override
  bool get isAutomatic => true;
  static String _key(WireEndpoint endpoint) => switch (endpoint) {
    TerminalRef(:final deviceId, :final portId) =>
      's:${deviceId.length}:$deviceId:$portId',
    ContinuationRef(:final markerId) => 'm:$markerId',
    CornerRef(:final cornerId, :final portId) =>
      'c:${cornerId.length}:$cornerId:$portId',
  };
}
