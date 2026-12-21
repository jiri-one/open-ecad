// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_routing.dart';

typedef _Path = ({List<Vec2> points, Set<String> ducts});
typedef _Pin = ({Vec2 point, Vec2 exit});

List<Vec2> _corners(Iterable<Vec2> points) {
  final result = <Vec2>[];
  for (final p in points) {
    if (result.isNotEmpty && result.last == p) continue;
    if (result.length >= 2) {
      final a = result[result.length - 2], b = result.last;
      if ((a.x == b.x && b.x == p.x && (b.y - a.y) * (p.y - b.y) > 0) ||
          (a.y == b.y && b.y == p.y && (b.x - a.x) * (p.x - b.x) > 0)) {
        result.removeLast();
      }
    }
    result.add(p);
  }
  return List.unmodifiable(result);
}

final class _Surface {
  _Surface(this.layout, ProjectResolver resolver)
    : analysis = CabinetAnalysis(resolver, layout);
  final MountingLayout layout;
  final CabinetAnalysis analysis;
  late final obstacles = <RectUnits>[
    ...layout.keepoutsMm,
    for (final p in layout.placements) analysis.resolver.mountingBounds(p)!,
    for (final h in analysis.geometry.holes) h.envelope,
    for (final b in layout.busbars) b.envelope,
  ];
  final exits = <Vec2>{};
  final blockedPins = <_Pin>{};
  final _pins = <WiringPointId, _Pin>{};

  _Pin pin(MountingPlacement p, WiringPointId point) =>
      _pins.putIfAbsent(point, () {
        final resolver = analysis.resolver;
        final c = resolver.components[p.componentId]!;
        final size = resolver.dimensionsFor(c);
        final width = size.width!, height = size.height!;
        final terminals = c.electrical!.terminals;
        final index = terminals.indexWhere((t) => t.id == point.terminalId);
        final sides = resolver.addresses.sides(point.terminalId).toList();
        final side = sides.indexWhere((s) => s.identity == point);
        final fraction =
            (index + (side < 0 ? .5 : (side + 1) / (sides.length + 1))) /
            terminals.length;
        final across = width * (fraction - .5);
        final sign = switch (p.requirements.entry) {
          CableEntry.top => -1.0,
          CableEntry.bottom => 1.0,
          _ => (side > 0 || index.isOdd) ? 1.0 : -1.0,
        };
        final position =
            p.centerMm + Vec2(across, sign * height / 2).rotated(p.rotation);
        final exit = position + Vec2(0, sign).rotated(p.rotation);
        exits.add(exit);
        return (point: position, exit: exit);
      });

  _Pin hinge(DoorHinge hinge) {
    final p = Vec2(
      hinge == DoorHinge.left ? 0 : layout.widthMm,
      layout.heightMm / 2,
    );
    exits.add(p);
    return (point: p, exit: p);
  }

  _Grid? grid;
  final paths = <(_Pin, _Pin), _Path?>{};
  Iterable<void> route(_Pin from, _Pin to) sync* {
    if (paths.containsKey((from, to))) return;
    if (paths[(to, from)] case final opposite?) {
      paths[(from, to)] = (
        points: List.unmodifiable(opposite.points.reversed),
        ducts: opposite.ducts,
      );
      return;
    }
    final map = grid ??= _Grid();
    if (!map.ready) yield* map.build(this);
    if (!map.available) return;
    for (final pin in [from, to]) {
      final a = pin.point, b = pin.exit;
      if (!map.contains(b)) {
        blockedPins.add(pin);
        return;
      }
      if (a == b) continue;
      for (final (i, box) in obstacles.indexed) {
        if (i % 128 == 127) yield null;
        if (math.max(a.x, b.x) > box.x + mountingTolerance &&
            math.min(a.x, b.x) < box.x + box.width - mountingTolerance &&
            math.max(a.y, b.y) > box.y + mountingTolerance &&
            math.min(a.y, b.y) < box.y + box.height - mountingTolerance) {
          blockedPins.add(pin);
          return;
        }
      }
    }
    for (final path in map.trace(from.exit, to.exit)) {
      if (path == null) {
        yield null;
      } else {
        paths[(from, to)] = (
          points: _corners([from.point, ...path.points, to.point]),
          ducts: path.ducts,
        );
      }
    }
  }
}

final class _Grid {
  bool ready = false, available = false;
  late final List<double> x, y;
  late final Map<double, int> col, row;
  late final Uint8List blocked;
  final horizontal = <int, String>{}, vertical = <int, String>{};
  final channels = <int>{};
  int get width => x.length;
  bool contains(Vec2 p) => col.containsKey(p.x) && row.containsKey(p.y);
  int index(Vec2 p) => row[p.y]! * width + col[p.x]!;
  Vec2 point(int i) => Vec2(x[i % width], y[i ~/ width]);

  Iterable<void> build(_Surface surface) sync* {
    ready = true;
    final l = surface.layout;
    final xs = <double>{0, l.widthMm}, ys = <double>{0, l.heightMm};
    void include(Vec2 p) {
      if (p.x >= 0 && p.x <= l.widthMm) xs.add(p.x);
      if (p.y >= 0 && p.y <= l.heightMm) ys.add(p.y);
    }

    surface.exits.forEach(include);
    for (final box in surface.obstacles) {
      include(Vec2(box.x - 1, box.y - 1));
      include(Vec2(box.x + box.width + 1, box.y + box.height + 1));
    }
    for (final item in surface.analysis.ducts) {
      final d = item.duct;
      include(d.startMm);
      include(
        d.startMm + (d.vertical ? Vec2(0, d.lengthMm) : Vec2(d.lengthMm, 0)),
      );
    }
    if (xs.length * ys.length > 500000) return;
    x = xs.toList()..sort();
    y = ys.toList()..sort();
    col = {for (final (i, value) in x.indexed) value: i};
    row = {for (final (i, value) in y.indexed) value: i};
    blocked = Uint8List(x.length * y.length);
    // Mark crossed edges too, even when a narrow obstacle contains no grid node.
    var work = 0;
    for (final box in surface.obstacles) {
      final left = _lower(x, box.x),
          right = _lower(x, box.x + box.width + mountingTolerance);
      final top = _lower(y, box.y),
          bottom = _lower(y, box.y + box.height + mountingTolerance);
      for (var j = top; j < bottom; j++) {
        for (var i = math.max(0, left - 1); i < right; i++) {
          blocked[j * width + i] |= 1;
          if (++work % 1024 == 0) yield null;
        }
      }
      for (var i = left; i < right; i++) {
        for (var j = math.max(0, top - 1); j < bottom; j++) {
          blocked[j * width + i] |= 2;
          if (++work % 1024 == 0) yield null;
        }
      }
    }
    for (final item in surface.analysis.ducts) {
      final d = item.duct;
      final step = d.vertical ? width : 1;
      final end =
          d.startMm + (d.vertical ? Vec2(0, d.lengthMm) : Vec2(d.lengthMm, 0));
      if (!contains(d.startMm) || !contains(end)) continue;
      final last = index(end);
      for (var i = index(d.startMm); i < last; i += step) {
        (d.vertical ? vertical : horizontal)[i] = d.id;
        channels
          ..add(i)
          ..add(i + step);
        if (++work % 1024 == 0) yield null;
      }
    }
    available = true;
  }

  int _lower(List<double> values, double v) {
    var a = 0, b = values.length;
    while (a < b) {
      final mid = (a + b) ~/ 2;
      if (values[mid] < v) {
        a = mid + 1;
      } else {
        b = mid;
      }
    }
    return a;
  }

  String? _duct(int a, int b) =>
      ((b - a).abs() == 1 ? horizontal : vertical)[math.min(a, b)];

  final entries = <int, List<int>>{};
  Iterable<_Path?> trace(Vec2 from, Vec2 to) sync* {
    final start = index(from), finish = index(to);
    var first = [start], last = [finish];
    if (channels.isNotEmpty) {
      for (final pin in [start, finish]) {
        if (entries.containsKey(pin)) continue;
        for (final path in _search(pin, null)) {
          if (path == null) {
            yield null;
          } else {
            entries[pin] = path;
          }
        }
        if (!entries.containsKey(pin)) return;
      }
      first = entries[start]!;
      last = entries[finish]!;
      // Shared access paths must not send a conductor out and back along itself.
      if (first
          .take(first.length - 1)
          .toSet()
          .intersection(last.toSet())
          .isNotEmpty) {
        first = [start];
        last = [finish];
      }
    }
    for (final path in _search(
      first.last,
      last.last,
      avoid: {...first.take(first.length - 1), ...last.take(last.length - 1)},
    )) {
      if (path == null) {
        yield null;
        continue;
      }
      final nodes = [...first, ...path.skip(1), ...last.reversed.skip(1)];
      yield (
        points: _corners(nodes.map(point)),
        ducts: Set.unmodifiable({
          for (var i = 1; i < nodes.length; i++)
            if (_duct(nodes[i - 1], nodes[i]) case final id?) id,
        }),
      );
    }
  }

  Iterable<List<int>?> _search(
    int start,
    int? end, {
    Set<int> avoid = const {},
  }) sync* {
    final queue = SplayTreeSet<(double, int)>((a, b) {
      final order = a.$1.compareTo(b.$1);
      return order == 0 ? a.$2.compareTo(b.$2) : order;
    });
    final costs = <int, double>{start: 0};
    final parent = <int, int>{};
    queue.add((0, start));
    var work = 0;
    while (queue.isNotEmpty) {
      if (++work % 128 == 0) yield null;
      final current = queue.first;
      queue.remove(current);
      final a = current.$2;
      if (end == null ? channels.contains(a) : a == end) {
        final chain = [a];
        while (parent.containsKey(chain.last)) {
          chain.add(parent[chain.last]!);
        }
        yield chain.reversed.toList();
        return;
      }
      final i = a % width, j = a ~/ width;
      void advance(int b, double length) {
        if (avoid.contains(b)) return;
        final cost =
            costs[a]! +
            length * (_duct(a, b) == null && channels.isNotEmpty ? 8 : 1);
        final old = costs[b];
        if (old != null && cost >= old) return;
        final estimate =
            end == null
                ? 0.0
                : (x[b % width] - x[end % width]).abs() +
                    (y[b ~/ width] - y[end ~/ width]).abs();
        if (old != null) queue.remove((old + estimate, b));
        parent[b] = a;
        costs[b] = cost;
        queue.add((cost + estimate, b));
      }

      if (i > 0 && blocked[a - 1] & 1 == 0) advance(a - 1, x[i] - x[i - 1]);
      if (i + 1 < width && blocked[a] & 1 == 0) advance(a + 1, x[i + 1] - x[i]);
      if (j > 0 && blocked[a - width] & 2 == 0)
        advance(a - width, y[j] - y[j - 1]);
      if (j + 1 < y.length && blocked[a] & 2 == 0)
        advance(a + width, y[j + 1] - y[j]);
    }
  }
}
