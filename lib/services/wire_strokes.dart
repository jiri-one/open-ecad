// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';

typedef _Run =
    ({String wire, int segment, double axis, double low, double high});
typedef _Event = ({double position, _Kind kind, _Run run});

enum _Kind { end, crossing, start }

typedef WireStrokes = Map<String, List<List<Vec2>>>;

abstract final class WireJumps {
  static const radius = 4.0;
  static final _cache = Expando<WireStrokes>();

  static WireStrokes forSheet(Sheet sheet) {
    if (sheet.jumpStyle == JumpStyle.none) return const {};
    return _cache[sheet] ??= forRoutes(sheet, {
      for (final wire in AutoConnect.wires(sheet))
        wire: SheetRouting(sheet).route(wire),
    });
  }

  static WireStrokes forRoutes(
    Sheet sheet,
    Map<Wire, WireRoute> routes, {
    Map<String, Vec2> positions = const {},
  }) {
    if (sheet.jumpStyle == JumpStyle.none) return const {};
    return strokes(
      {
        for (final entry in routes.entries)
          if (!entry.value.unverified && entry.value.conflict == null)
            entry.key.id: entry.value.points,
      },
      sheet.jumpStyle,
      sheet.jumpWire,
      connected: sheet.corners.map(
        (node) => positions[node.id] ?? node.position,
      ),
    );
  }

  static WireStrokes strokes(
    Map<String, List<Vec2>> routes,
    JumpStyle style,
    JumpWire wire, {
    Iterable<Vec2> connected = const [],
  }) {
    if (style == JumpStyle.none) return const {};
    final horizontal = wire == JumpWire.horizontal;
    double along(Vec2 p) => horizontal ? p.x : p.y;
    double across(Vec2 p) => horizontal ? p.y : p.x;
    Vec2 point(double u, double v) => horizontal ? Vec2(u, v) : Vec2(v, u);
    final stops = {...connected, for (final path in routes.values) ...path};
    final events = <_Event>[];
    for (final entry in routes.entries) {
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
          events.add((position: run.low, kind: _Kind.start, run: run));
          events.add((position: run.high, kind: _Kind.end, run: run));
        } else {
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
    final jumps = <String, Map<int, List<double>>>{};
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
            if (!stops.contains(point(run.axis, v))) {
              for (final other in active[v]!) {
                if (other.wire == run.wire) continue;
                final bySegment = jumps[other.wire] ??= {};
                (bySegment[other.segment] ??= []).add(run.axis);
              }
            }
            v = active.firstKeyAfter(v);
          }
      }
    }
    final result = <String, List<List<Vec2>>>{};
    for (final entry in jumps.entries) {
      final path = routes[entry.key]!;
      var stroke = [path.first];
      final pieces = result[entry.key] = [stroke];
      for (var i = 1; i < path.length; i++) {
        final a = path[i - 1], b = path[i];
        final hits = entry.value[i];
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
                offsets[j + 1] - offsets[j] <= 2 * radius) {
              j++;
            }
            final last = offsets[j];
            final lift = math.min(radius, math.min(first, span - last) / 2);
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
    }
    return result;
  }
}
