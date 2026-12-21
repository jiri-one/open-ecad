// SPDX-License-Identifier: GPL-3.0-or-later
import 'batch_sort.dart';
import 'sheet_routing.dart';
import 'model.dart';
import 'routing.dart';

abstract final class AutoConnect {
  static const tolerance = 1e-6;

  static String wireId(WireEndpoint from, WireEndpoint to) =>
      _AutomaticWire(from, to).id;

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
    if (reserved.isNotEmpty) return _derive(sheet, reserved).last!;
    return _cache[sheet] ??= _derive(sheet, reserved).last!;
  }

  static Iterable<void> prepare(Sheet sheet, {Sheet? previous}) sync* {
    if (_cache[sheet] != null) return;
    if (previous != null && previous.type == sheet.type) {
      final known = _cache[previous];
      if (known != null) {
        yield* _reuse(sheet, previous, known);
        if (_cache[sheet] != null) return;
      }
    }
    for (final wires in _derive(sheet, const {})) {
      if (_cache[sheet] != null) return;
      if (wires != null) {
        _cache[sheet] = wires;
        return;
      }
      yield null;
    }
  }

  static Iterable<void> _reuse(
    Sheet sheet,
    Sheet previous,
    List<Wire> wires,
  ) sync* {
    for (final (a, b) in [
      (previous.devices, sheet.devices),
      (previous.wires, sheet.wires),
      (previous.corners, sheet.corners),
      (previous.continuations, sheet.continuations),
    ]) {
      if (identical(a, b)) continue;
      if (a.length != b.length) return;
      for (var i = 0; i < a.length; i++) {
        if (!identical(a[i], b[i])) return;
        if (i % 128 == 127) yield null;
      }
    }
    _cache[sheet] ??= wires;
  }

  static Iterable<List<Wire>?> _derive(
    Sheet sheet,
    Set<WireEndpoint> reserved,
  ) sync* {
    if (sheet.type != SheetType.multiLine &&
        sheet.type != SheetType.singleLine) {
      yield const [];
      return;
    }
    final routing = SheetRouting(sheet);
    yield* routing.prepareGeometry();
    final occupied = {
      ...reserved,
      ...manualPorts(sheet),
      for (final w in sheet.wires) ...[w.from, w.to],
    };
    yield null;
    if (routing.ports.keys.every(occupied.contains)) {
      yield const [];
      return;
    }
    var work = 0;
    for (final corner in sheet.corners) {
      final arms = [
        for (final port in corner.arms)
          CornerRef(cornerId: corner.id, portId: port),
      ];
      if (++work % 256 == 0) yield null;
      if (arms.every(occupied.contains)) continue;
      final ends = [for (final arm in corner.arms) corner.portPosition(arm)!];
      for (final body in routing.bodies.values) {
        if (++work % 256 == 0) yield null;
        if (ends.any((end) => body.crosses(corner.position, end))) {
          occupied.addAll(arms);
          break;
        }
      }
    }
    final ports = <({WireEndpoint ref, WireTerminal terminal})>[];
    for (final entry in routing.ports.entries) {
      ports.add((ref: entry.key, terminal: entry.value));
      if (++work % 128 == 0) yield null;
    }
    var ready = false;
    final result = <Wire>[];
    for (final horizontal in [true, false]) {
      double across(WireTerminal t) => horizontal ? t.point.y : t.point.x;
      double along(WireTerminal t) => horizontal ? t.point.x : t.point.y;
      yield null;
      final sorted = [...ports];
      yield* sortInBatches(
        sorted,
        (a, b) => across(a.terminal).compareTo(across(b.terminal)),
      );
      yield null;
      var start = 0;
      while (start < sorted.length) {
        if (++work % 128 == 0) yield null;
        var end = start + 1;
        while (end < sorted.length &&
            (across(sorted[end].terminal) - across(sorted[start].terminal))
                    .abs() <=
                tolerance) {
          if (++work % 128 == 0) yield null;
          end++;
        }
        final line = sorted.sublist(start, end);
        yield* sortInBatches(
          line,
          (a, b) => along(a.terminal).compareTo(along(b.terminal)),
        );
        for (var i = 1; i < line.length; i++) {
          if (++work % 32 == 0) yield null;
          var a = line[i - 1];
          var b = line[i];
          // Ambiguous coincident ports and occupied ports stop the ray; never skip them.
          if ((i > 1 &&
                  along(a.terminal) - along(line[i - 2].terminal) <=
                      tolerance) ||
              (i + 1 < line.length &&
                  along(line[i + 1].terminal) - along(b.terminal) <=
                      tolerance) ||
              occupied.contains(a.ref) ||
              occupied.contains(b.ref) ||
              a.ref.ownerId == b.ref.ownerId)
            continue;
          final direction = horizontal ? const Vec2(1, 0) : const Vec2(0, 1);
          if ((along(b.terminal) - along(a.terminal)).abs() <= tolerance &&
              a.terminal.direction.distanceTo(-direction) <= tolerance) {
            final previous = a;
            a = b;
            b = previous;
          }
          if (a.terminal.direction.distanceTo(direction) > tolerance ||
              b.terminal.direction.distanceTo(-direction) > tolerance)
            continue;
          if (!ready) {
            yield* routing.prepareObstacles();
            ready = true;
          }
          if (routing.obstruction(
                a.terminal.point,
                b.terminal.point,
                from: a.ref,
                to: b.ref,
              ) !=
              null)
            continue;
          result.add(_AutomaticWire(a.ref, b.ref));
        }
        start = end;
      }
    }
    yield List.unmodifiable(result);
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
