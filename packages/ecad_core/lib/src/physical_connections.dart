// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';

import 'autoconnect.dart';
import 'model.dart';

final class PhysicalStep {
  const PhysicalStep._(this.wire, this.reversed);
  final Wire wire;
  final bool reversed;
  WireEndpoint get from => reversed ? wire.to : wire.from;
  WireEndpoint get to => reversed ? wire.from : wire.to;
  PhysicalStep get _back => PhysicalStep._(wire, !reversed);
}

final class PhysicalConnection {
  PhysicalConnection._(Iterable<PhysicalStep> steps, this.closed)
    : steps = List.unmodifiable(steps);

  final List<PhysicalStep> steps;
  final bool closed;
  WireEndpoint? get from => closed ? null : steps.first.from;
  WireEndpoint? get to => closed ? null : steps.last.to;
  PhysicalConnection withWire(Wire wire) => PhysicalConnection._([
    PhysicalStep._(wire, steps.single.reversed),
  ], false);

  PhysicalConnection get reversed =>
      PhysicalConnection._(steps.reversed.map((s) => s._back), closed);
}

enum WireSide { from, to }

PhysicalConnection joinPhysicalPaths(
  Iterable<PhysicalConnection> paths, {
  required bool closed,
}) => PhysicalConnection._(paths.expand((p) => p.steps), closed);

typedef PhysicalTarget = ({WireSide side, WireEndpoint endpoint, Wire wire});

final class PhysicalConnections {
  factory PhysicalConnections(Sheet sheet) {
    if (_cache[sheet] == null) {
      for (final _ in prepare(sheet)) {}
    }
    return _cache[sheet]!;
  }

  PhysicalConnections._();

  static Iterable<void> prepare(Sheet sheet) sync* {
    if (_cache[sheet] != null) return;
    yield* AutoConnect.prepare(sheet);
    if (_cache[sheet] != null) return;
    final paths = PhysicalConnections._();
    for (final _ in paths._build(sheet)) {
      yield null;
      // The editor may have requested the same paths while preparation was paused.
      if (_cache[sheet] != null) return;
    }
    _cache[sheet] ??= paths;
  }

  static final _cache = Expando<PhysicalConnections>();
  final _branches = <String, List<PhysicalStep>>{};
  final _byWire = <String, ({PhysicalConnection path, PhysicalStep step})>{};
  late final List<PhysicalConnection> connections;

  Iterable<void> _build(Sheet sheet) sync* {
    final wires =
        AutoConnect.wires(sheet).toList()..sort((a, b) => a.id.compareTo(b.id));
    var work = 0;
    for (final wire in wires) {
      if (++work % 128 == 0) yield null;
      for (final reversed in [false, true]) {
        final step = PhysicalStep._(wire, reversed);
        if (step.from case CornerRef(:final cornerId)) {
          (_branches[cornerId] ??= []).add(step);
        }
      }
    }

    final paths = <PhysicalConnection>[];
    Iterable<void> add(PhysicalStep first, {required bool closed}) sync* {
      final steps = <PhysicalStep>[];
      var step = first;
      do {
        if (++work % 128 == 0) yield null;
        steps.add(step);
        final next = _next(step.to);
        if (next == null) break;
        step = next;
      } while (step.wire != first.wire);
      var path = PhysicalConnection._(steps, closed);
      if (!closed) {
        final order = steps.first.from.orderKey.compareTo(
          steps.last.to.orderKey,
        );
        if (order > 0 ||
            order == 0 &&
                steps.first.wire.id.compareTo(steps.last.wire.id) > 0) {
          path = path.reversed;
        }
      }
      for (final item in path.steps) {
        if (++work % 128 == 0) yield null;
        _byWire[item.wire.id] = (path: path, step: item);
      }
      paths.add(path);
    }

    for (final wire in wires) {
      if (++work % 128 == 0) yield null;
      if (_byWire.containsKey(wire.id)) continue;
      if (_next(wire.from) == null) {
        yield* add(PhysicalStep._(wire, false), closed: false);
      } else if (_next(wire.to) == null) {
        yield* add(PhysicalStep._(wire, true), closed: false);
      }
    }
    // A ring has no terminal to anchor its order. Start at its lowest wire ID.
    for (final wire in wires) {
      if (!_byWire.containsKey(wire.id)) {
        yield* add(
          PhysicalStep._(wire, wire.from != wire.orderedEnds.$1),
          closed: true,
        );
      }
    }
    connections = List.unmodifiable(paths);
  }

  PhysicalConnection? ofWire(String id) => _byWire[id]?.path;

  // Sharing a terminal or a continuation link does not splice two conductors.
  PhysicalStep? _next(WireEndpoint end) {
    if (end is! CornerRef) return null;
    final arms = _branches[end.cornerId]!;
    if (arms.length != 2 || arms.first.from == arms.last.from) return null;
    return arms.first.from == end ? arms.last : arms.first;
  }

  Iterable<PhysicalTarget> targets(String wireId) sync* {
    final selected = _byWire[wireId];
    if (selected == null || selected.path.closed) return;
    final path = selected.path.steps;
    for (final side in WireSide.values) {
      // Sides follow the stored wire, even if its path reads in reverse.
      final towardFirst = (side == WireSide.from) != selected.step.reversed;
      final queue =
          Queue<PhysicalStep>()
            ..add(towardFirst ? path.first._back : path.last);
      final visited = <String>{};
      while (queue.isNotEmpty) {
        final step = queue.removeFirst();
        final end = step.to;
        if (end is! CornerRef) {
          yield (side: side, endpoint: end, wire: step.wire);
        } else if (visited.add(end.cornerId)) {
          for (final branch in _branches[end.cornerId]!) {
            if (branch.wire != selected.step.wire && branch.wire != step.wire) {
              queue.add(branch);
            }
          }
        }
      }
    }
  }
}
