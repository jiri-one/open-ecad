// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';

typedef _Run =
    ({String wire, int segment, double axis, double low, double high});
typedef _Event = ({double position, _Kind kind, _Run run});

enum _Kind { end, crossing, start }

typedef WireStrokes = Map<String, List<List<Vec2>>>;

typedef _Hit = ({int segment, double u, String provider});
typedef _Axes = SplayTreeMap<double, List<_Run>>;

class JumpPreview {
  const JumpPreview._(this._base, this._updates);
  final WireStrokes _base;
  final Map<String, List<List<Vec2>>?> _updates;

  Iterable<String> get changed => _updates.keys;
  List<List<Vec2>>? operator [](String id) =>
      _updates.containsKey(id) ? _updates[id] : _base[id];

  WireStrokes _all() {
    if (_updates.isEmpty) return _base;
    final result = {..._base};
    for (final id in changed) {
      final strokes = _updates[id];
      if (strokes == null) {
        result.remove(id);
      } else {
        result[id] = strokes;
      }
    }
    return result;
  }
}

abstract final class WireJumps {
  static const radius = 4.0;
  static final _cache = Expando<_JumpIndex>();

  static _JumpIndex _index(Sheet sheet) =>
      _cache[sheet] ??= _JumpIndex(
        _paths({
          for (final wire in AutoConnect.wires(sheet))
            wire: SheetRouting(sheet).route(wire),
        }),
        sheet.jumpStyle,
        sheet.jumpWire,
        {for (final c in sheet.corners) c.id: c.position},
      );

  static Map<String, List<Vec2>> _paths(Map<Wire, WireRoute> routes) => {
    for (final e in routes.entries)
      if (!e.value.unverified && e.value.conflict == null)
        e.key.id: e.value.points,
  };

  static WireStrokes forSheet(Sheet sheet) =>
      sheet.jumpStyle == JumpStyle.none ? const {} : _index(sheet).strokes;

  static JumpPreview forMove(Sheet sheet, MovePreview? move) {
    if (sheet.jumpStyle == JumpStyle.none) return const JumpPreview._({}, {});
    final index = _index(sheet);
    if (move == null) return JumpPreview._(index.strokes, {});
    return index.previews[move] ??= index.preview({
      for (final wire in move.removed) wire.id: null,
      for (final e in move.changedRoutes)
        e.key.id:
            e.value.unverified || e.value.conflict != null
                ? null
                : e.value.points,
    }, move.positions);
  }

  static WireStrokes forRoutes(
    Sheet sheet,
    Map<Wire, WireRoute> routes, {
    Map<String, Vec2> positions = const {},
  }) {
    if (sheet.jumpStyle == JumpStyle.none) return const {};
    final index = _index(sheet);
    final paths = _paths(routes);
    return index.preview({
      for (final id in index.paths.keys)
        if (!paths.containsKey(id)) id: null,
      ...paths,
    }, positions)._all();
  }

  static WireStrokes strokes(
    Map<String, List<Vec2>> routes,
    JumpStyle style,
    JumpWire wire, {
    Iterable<Vec2> connected = const [],
  }) {
    if (style == JumpStyle.none) return const {};
    return _JumpIndex(routes, style, wire, {
      for (final (i, p) in connected.indexed) '$i': p,
    }).strokes;
  }
}

class _Crossings {
  _Crossings(Map<String, List<Vec2>> paths, this.horizontal) {
    final events = <_Event>[];
    for (final entry in paths.entries) {
      final path = entry.value;
      for (var i = 1; i < path.length; i++) {
        final a = path[i - 1], b = path[i];
        if (a == b) continue;
        final parallel = across(a) == across(b);
        final start = parallel ? along(a) : across(a);
        final end = parallel ? along(b) : across(b);
        final run = (
          wire: entry.key,
          segment: i,
          axis: parallel ? across(a) : along(a),
          low: math.min(start, end),
          high: math.max(start, end),
        );
        if (parallel) {
          (receivers[run.axis] ??= []).add(run);
          events.add((position: run.low, kind: _Kind.start, run: run));
          events.add((position: run.high, kind: _Kind.end, run: run));
        } else {
          (providers[run.axis] ??= []).add(run);
          events.add((position: run.axis, kind: _Kind.crossing, run: run));
        }
      }
    }
    // A crossing at a segment endpoint must stay intact.
    events.sort((a, b) {
      final order = a.position.compareTo(b.position);
      return order != 0 ? order : a.kind.index.compareTo(b.kind.index);
    });
    final active = SplayTreeMap<double, Set<_Run>>();
    for (final event in events) {
      final run = event.run;
      switch (event.kind) {
        case _Kind.start:
          (active[run.axis] ??= {}).add(run);
        case _Kind.end:
          final group = active[run.axis]!..remove(run);
          if (group.isEmpty) active.remove(run.axis);
        case _Kind.crossing:
          var v = active.firstKeyAfter(run.low);
          while (v != null && v < run.high) {
            for (final other in active[v]!) {
              if (other.wire != run.wire) _add(other, run);
            }
            v = active.firstKeyAfter(v);
          }
      }
    }
  }

  final bool horizontal;
  final receivers = _Axes(), providers = _Axes();
  final hits = <String, List<_Hit>>{};
  final dependents = <String, Set<String>>{};

  double along(Vec2 p) => horizontal ? p.x : p.y;
  double across(Vec2 p) => horizontal ? p.y : p.x;
  Vec2 point(double u, double v) => horizontal ? Vec2(u, v) : Vec2(v, u);

  void _add(_Run receiving, _Run crossing) {
    (hits[receiving.wire] ??= []).add((
      segment: receiving.segment,
      u: crossing.axis,
      provider: crossing.wire,
    ));
    (dependents[crossing.wire] ??= {}).add(receiving.wire);
  }

  void intersect(_Crossings base, Set<String> changed) {
    void visit(_Axes moving, _Axes fixed, bool receiving) {
      for (final group in moving.values) {
        for (final run in group) {
          var key = fixed.firstKeyAfter(run.low);
          while (key != null && key < run.high) {
            for (final other in fixed[key]!) {
              if (changed.contains(other.wire) ||
                  run.axis <= other.low ||
                  run.axis >= other.high) {
                continue;
              }
              if (receiving) {
                _add(run, other);
              } else {
                _add(other, run);
              }
            }
            key = fixed.firstKeyAfter(key);
          }
        }
      }
    }

    visit(receivers, base.providers, true);
    visit(providers, base.receivers, false);
  }
}

class _JumpIndex extends _Crossings {
  _JumpIndex(this.paths, this.style, JumpWire wire, this.corners)
    : super(paths, wire == JumpWire.horizontal) {
    for (final p in corners.values.followedBy(paths.values.expand((p) => p))) {
      stops[p] = (stops[p] ?? 0) + 1;
    }
  }

  final JumpStyle style;
  final Map<String, List<Vec2>> paths;
  final Map<String, Vec2> corners;
  final stops = <Vec2, int>{};
  final previews = Expando<JumpPreview>();
  late final WireStrokes strokes = {
    for (final e in hits.entries)
      if (_ink(paths[e.key]!, e.value, const {}) case final pieces?)
        e.key: pieces,
  };

  JumpPreview preview(
    Map<String, List<Vec2>?> updates,
    Map<String, Vec2> positions,
  ) {
    updates.removeWhere((id, p) => identical(paths[id], p));
    final changed = updates.keys.toSet();
    final delta = _Crossings({
      for (final id in changed)
        if (updates[id] case final path?) id: path,
    }, horizontal)..intersect(this, changed);
    final dirty = {
      ...changed,
      ...delta.hits.keys,
      for (final id in changed) ...?dependents[id],
    };
    // A third wire's endpoint can expose a crossing between two fixed wires.
    final counts = <Vec2, int>{};
    void adjust(Vec2 p, int step) {
      counts[p] = (counts[p] ?? 0) + step;
      for (final run in receivers[across(p)] ?? const <_Run>[]) {
        if (along(p) > run.low && along(p) < run.high) dirty.add(run.wire);
      }
    }

    for (final id in changed) {
      for (final p in paths[id] ?? const <Vec2>[]) {
        adjust(p, -1);
      }
      for (final p in updates[id] ?? const <Vec2>[]) {
        adjust(p, 1);
      }
    }
    for (final e in positions.entries) {
      final old = corners[e.key];
      if (old == null || old == e.value) continue;
      adjust(old, -1);
      adjust(e.value, 1);
    }
    final patch = <String, List<List<Vec2>>?>{};
    for (final id in dirty) {
      final path = changed.contains(id) ? updates[id] : paths[id];
      final pieces =
          path == null
              ? null
              : _ink(path, [
                if (!changed.contains(id))
                  for (final hit in hits[id] ?? const <_Hit>[])
                    if (!changed.contains(hit.provider)) hit,
                ...?delta.hits[id],
              ], counts);
      if (pieces != null || strokes.containsKey(id)) patch[id] = pieces;
    }
    return JumpPreview._(strokes, patch);
  }

  List<List<Vec2>>? _ink(
    List<Vec2> path,
    List<_Hit> pairs,
    Map<Vec2, int> counts,
  ) {
    final bySegment = <int, List<double>>{};
    for (final hit in pairs) {
      final p = point(hit.u, across(path[hit.segment]));
      if ((stops[p] ?? 0) + (counts[p] ?? 0) > 0) continue;
      (bySegment[hit.segment] ??= []).add(hit.u);
    }
    if (bySegment.isEmpty) return null;
    for (final values in bySegment.values) {
      values.sort();
    }
    var stroke = [path.first];
    final pieces = [stroke];
    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final hits = bySegment[i];
      if (hits != null) {
        final sign = (along(b) - along(a)).sign;
        final span = (along(b) - along(a)).abs();
        final offsets = [
          for (final u in sign > 0 ? hits : hits.reversed)
            (u - along(a)) * sign,
        ];
        Vec2 at(double offset, [double lift = 0]) => point(
          along(a) + offset * sign,
          across(a) + (horizontal ? -lift : lift),
        );
        for (var j = 0; j < offsets.length; j++) {
          final first = offsets[j];
          while (j + 1 < offsets.length &&
              offsets[j + 1] - offsets[j] <= 2 * WireJumps.radius) {
            j++;
          }
          final last = offsets[j];
          final lift = math.min(
            WireJumps.radius,
            math.min(first, span - last) / 2,
          );
          final start = first - lift, end = last + lift;
          stroke.add(at(start));
          switch (style) {
            case JumpStyle.none:
              break;
            case JumpStyle.gap:
              stroke = [];
              pieces.add(stroke);
            case JumpStyle.bridge:
              stroke.addAll([at(start, lift), at(end, lift)]);
            case JumpStyle.arc:
              for (var k = 1; k < 12; k++) {
                final angle = math.pi * k / 12;
                stroke.add(
                  at(
                    (start + end) / 2 - (end - start) / 2 * math.cos(angle),
                    lift * math.sin(angle),
                  ),
                );
              }
          }
          stroke.add(at(end));
        }
      }
      stroke.add(b);
    }
    return pieces;
  }
}
