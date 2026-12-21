// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

typedef _Axis = (bool, double);

_Axis _axisOf(WireTerminal pin) =>
    pin.direction.x != 0 ? (true, pin.point.y) : (false, pin.point.x);

RouteBox _union(RouteBox a, RouteBox b) => RouteBox(
  math.min(a.left, b.left),
  math.min(a.top, b.top),
  math.max(a.right, b.right),
  math.max(a.bottom, b.bottom),
);

class _Lane {
  const _Lane([
    this.start = double.infinity,
    this.end = double.negativeInfinity,
  ]);
  final double start, end;

  _Lane include(WireTerminal pin) {
    final horizontal = pin.direction.x != 0;
    final at = horizontal ? pin.point.x : pin.point.y;
    return (horizontal ? pin.direction.x : pin.direction.y) > 0
        ? _Lane(math.min(start, at), end)
        : _Lane(start, math.max(end, at));
  }

  RouteBox? span(_Axis axis) {
    if (start > end) return null;
    final (horizontal, at) = axis;
    return horizontal
        ? RouteBox(start, at, end, at)
        : RouteBox(at, start, at, end);
  }
}

// A row within tolerance depends on the first pin in the full sorted row.
class _Rows {
  _Rows([this.base]);
  final _Rows? base;
  final spans = SplayTreeMap<double, RouteBox>();

  void add(double coordinate, Vec2 p) {
    final old = spans[coordinate] ?? base?.spans[coordinate];
    final point = _bounds(p, p);
    spans[coordinate] = old == null ? point : _union(old, point);
  }

  Iterable<(double, RouteBox)> get adjacent sync* {
    for (final entry in spans.entries) {
      final at = entry.key;
      for (final rows in [spans, if (base != null) base!.spans]) {
        for (final key in [rows.lastKeyBefore(at), rows.firstKeyAfter(at)]) {
          if (key != null && (key - at).abs() <= _eps) {
            yield (at, _union(entry.value, rows[key]!));
          }
        }
      }
    }
  }
}

class _MoveIndex {
  _MoveIndex(this.plan, {bool wiringOnly = false}) {
    busy.addAll(AutoConnect.manualPorts(sheet));
    devices = {for (final (i, d) in sheet.devices.indexed) d.id: i};
    markers = {for (final (i, m) in sheet.continuations.indexed) m.id: i};
    corners = {for (final (i, c) in sheet.corners.indexed) c.id: i};
    graphics = {for (final (i, g) in sheet.graphics.indexed) g.id: i};
    for (final (i, w) in sheet.wires.indexed) {
      order[w] = i;
      for (final ref in [w.from, w.to]) {
        (attached[ref.ownerId] ??= []).add(w);
        busy.add(ref);
      }
      if (wiringOnly) continue;
      final trial = plan._trials[w]!;
      var box = trial.corridor.tested;
      // A failed simple route can extend beyond its first obstruction.
      if (trial.simple.conflict != null) {
        for (final point in trial.simple.points) {
          box = _union(box, _bounds(point, point));
        }
      }
      bounds[w] = box;
      dependencies.add(box, w);
    }
    for (final entry in plan.ports.entries) {
      final pin = entry.value;
      xs.add(pin.point.x, pin.point);
      ys.add(pin.point.y, pin.point);
      (pins[entry.key.ownerId] ??= []).add(entry.key);
      if (busy.contains(entry.key)) continue;
      final axis = _axisOf(pin);
      lines[axis] = (lines[axis] ?? const _Lane()).include(pin);
    }
    for (final (horizontal, rows) in [(true, ys), (false, xs)]) {
      for (final (at, area) in rows.adjacent) {
        final axis = (horizontal, at);
        overlap[axis] = area;
        lanes.add(area, axis);
      }
    }
    // A body can uncover a connection whose two pins are both stationary.
    for (final line in lines.entries) {
      if (line.value.span(line.key) case final span?) lanes.add(span, line.key);
    }
  }

  final SheetRouting plan;
  Sheet get sheet => plan._sheet;
  late final all = {for (final w in AutoConnect.wires(sheet)) w.id: w};
  late final Map<String, int> devices, markers, corners, graphics;
  late final automaticEnds = {
    for (final w in plan._automatic) ...[w.from, w.to],
  };
  final order = <Wire, int>{};
  final attached = <String, List<Wire>>{};
  final pins = <String, List<WireEndpoint>>{};
  final busy = <WireEndpoint>{};
  final dependencies = _Index<Wire>();
  final bounds = <Wire, RouteBox>{};
  final lanes = _Index<_Axis>();
  final lines = <_Axis, _Lane>{};
  final xs = _Rows(), ys = _Rows();
  final overlap = <_Axis, RouteBox>{};
}

class _MoveRegion {
  _MoveRegion(this.index);
  final _MoveIndex index;
  final _owners = <String>{};
  final _manual = <Wire>{};
  final _reserved = <WireEndpoint>{};
  final _lines = <_Axis, _Lane>{};
  final _visited = <_Axis>{};
  final _pending = <RouteBox>[];
  int outsideWires = 0;
  bool complete = true;
  final _detours = <(String, RouteBox, WireRoute)>[];
  int _next = 0;

  final _automatic = Expando<List<Wire>>();
  List<Wire> automatic(Sheet s) =>
      _automatic[s] ??= AutoConnect.automaticWires(s, reserved: _reserved);
  List<Wire> wires(Sheet s) => [...s.wires, ...automatic(s)];

  void _line(_Axis axis) {
    if (!_visited.add(axis)) return;
    if (index.overlap[axis] case final area?) _pending.add(area);
    final span = (_lines[axis] ?? index.lines[axis])?.span(axis);
    if (span != null) _pending.add(span);
  }

  void _owner(String id) {
    if (!_owners.add(id)) return;
    for (final pin in index.pins[id] ?? const <WireEndpoint>[]) {
      final terminal = index.plan.ports[pin]!;
      if (!index.busy.contains(pin)) _line(_axisOf(terminal));
      if (index.overlap.isNotEmpty) {
        final p = terminal.point;
        for (final axis in [(true, p.y), (false, p.x)]) {
          if (index.overlap.containsKey(axis)) _line(axis);
        }
      }
    }
    if (index.corners[id] case final i?) {
      _pending.addAll(_arms(index.sheet.corners[i]));
    }
  }

  Iterable<RouteBox> _arms(ConnectionCorner c) sync* {
    for (final port in c.arms) {
      yield _bounds(c.position, c.portPosition(port)!);
    }
  }

  void _wire(Wire wire) {
    if (!_manual.add(wire)) return;
    _owner(wire.from.ownerId);
    _owner(wire.to.ownerId);
    _pending.add(index.bounds[wire]!);
  }

  void _include(RouteBox area, {bool withRoutes = true}) {
    final obstacles = index.plan._obstacles;
    for (final (_, owner) in obstacles.bodies.near(area)) {
      _owner(owner);
    }
    for (final (_, pin) in obstacles.pins.near(area)) {
      _owner(pin.ownerId);
    }
    if (withRoutes) {
      for (final (_, wire) in index.dependencies.near(area)) {
        _wire(wire);
      }
    }
    for (final (_, axis) in index.lanes.near(area)) {
      _line(axis);
    }
  }

  void _extend(WireTerminal pin) {
    final axis = _axisOf(pin);
    final old = _lines[axis] ?? index.lines[axis] ?? const _Lane();
    _lines[axis] = old.include(pin);
  }

  Sheet? connection(Wire wire, WireTerminal start, WireTerminal end) {
    _includeRoute(wire, start, end);
    return collect();
  }

  void _includeRoute(Wire wire, WireTerminal start, WireTerminal end) {
    _owner(wire.from.ownerId);
    _owner(wire.to.ownerId);
    var area = _bounds(start.point, end.point);
    for (final p in WireRouter.route(start, end, wire.waypoints)) {
      area = _union(area, _bounds(p, p));
    }
    _pending.add(area);
  }

  void _placement(SheetRouting moved) {
    final xs = _Rows(index.xs), ys = _Rows(index.ys);
    for (final entry in moved.ports.entries) {
      final pin = entry.value;
      final p = pin.point;
      xs.add(p.x, p);
      ys.add(p.y, p);
      if (!index.busy.contains(entry.key)) _extend(pin);
      _pending.add(pin.lead);
    }
    for (final (_, area) in xs.adjacent.followedBy(ys.adjacent)) {
      _pending.add(area);
    }
    for (final c in moved._sheet.corners) {
      _pending.addAll(_arms(c));
    }
    _pending.addAll(moved.bodies.values);
  }

  Sheet? select(_SelectionMove motion, Device? placement) {
    if (motion.edit case final edit?) {
      _wire(edit.original);
      final ports = index.plan.ports;
      return connection(
        edit.wire,
        ports[edit.wire.from]!,
        ports[edit.wire.to]!,
      );
    }
    final ids = motion.positions.keys.toSet();
    final original = _sheet(ids);
    final moved = SheetRouting(
      placement == null
          ? motion.apply(original)
          : original.copyWith(devices: [placement]),
    );
    for (final wire in motion.leads) {
      _includeRoute(
        wire,
        moved.ports[wire.from] ?? index.plan.ports[wire.from]!,
        moved.ports[wire.to] ?? index.plan.ports[wire.to]!,
      );
    }
    _placement(moved);
    // A single corner can release either end of the cut wire.
    final changed = changedCorners(original, moved._sheet);
    if (changed.length == 1) {
      final c = changed.single;
      for (final (_, w) in index.dependencies.near(
        _bounds(c.position, c.position),
      )) {
        _extend(index.plan.ports[w.from]!);
        _extend(index.plan.ports[w.to]!);
      }
    }
    for (final axis in _lines.keys) {
      _line(axis);
    }
    for (final id in ids) {
      _owner(id);
      if (index.plan.bodies[id] case final box?) _pending.add(box);
      for (final ref in index.pins[id] ?? const <WireEndpoint>[]) {
        _pending.add(index.plan.ports[ref]!.lead);
      }
      for (final w in index.attached[id] ?? const <Wire>[]) {
        _wire(w);
        final a = (moved.ports[w.from] ?? index.plan.ports[w.from]!).point;
        final b = (moved.ports[w.to] ?? index.plan.ports[w.to]!).point;
        _pending.add(_bounds(a, b));
      }
    }
    return collect();
  }

  Sheet _sheet(Set<String> ids) {
    List<T> pick<T>(List<T> items, Map<String, int> order) {
      final indices = [
        for (final id in ids)
          if (order[id] case final i?) i,
      ]..sort();
      return [for (final i in indices) items[i]];
    }

    final sheet = index.sheet;
    return sheet.copyWith(
      devices: pick(sheet.devices, index.devices),
      continuations: pick(sheet.continuations, index.markers),
      corners: pick(sheet.corners, index.corners),
      graphics: pick(sheet.graphics, index.graphics),
      wires:
          _manual.toList()
            ..sort((a, b) => index.order[a]!.compareTo(index.order[b]!)),
    );
  }

  Sheet? collect() {
    complete = true;
    _next = 0;
    _reserved.clear();
    while (_pending.isNotEmpty) {
      _include(_pending.removeLast());
    }
    if (_detours.isEmpty &&
        _manual.length == index.order.length &&
        _owners.length >=
            index.devices.length + index.markers.length + index.corners.length)
      return null;
    // A wire outside the preview still occupies its pins inside it.
    for (final id in _owners) {
      for (final w in index.attached[id] ?? const <Wire>[]) {
        if (_manual.contains(w)) continue;
        if (w.from.ownerId == id) _reserved.add(w.from);
        if (w.to.ownerId == id) _reserved.add(w.to);
      }
    }
    final local = _sheet(_owners);
    final initial = wires(local);
    outsideWires = index.all.length - initial.length;
    final plan = SheetRouting(local);
    for (final wire in initial) {
      final prior = index.all[wire.id];
      if (prior == null) return null;
      plan._routes[wire] = index.plan._routes[prior]!;
      if (!wire.isAutomatic) plan._trials[wire] = index.plan._trials[wire]!;
    }
    return local;
  }

  // A new detour can encounter objects beyond the original search corridor.
  void check(RouteBox area) {
    final count = _owners.length;
    _include(area);
    if (_pending.isNotEmpty || _owners.length != count) complete = false;
  }

  WireRoute detour(
    _GridRouter grid,
    Map<String, RouteBox> bodies,
    WireRoute simple,
    WireRoute Function() search,
  ) {
    final corridor = grid.corridor;
    // Earlier searches already had every obstacle in their window.
    if (_next < _detours.length) {
      final (id, tested, result) = _detours[_next++];
      assert(id == corridor.wire.id);
      corridor.include(tested);
      return result;
    }
    if (grid.budget.remaining > 0) check(grid.searchBounds(bodies, simple));
    if (!complete) return simple;
    final result = search();
    _detours.add((corridor.wire.id, corridor.tested, result));
    _next++;
    return result;
  }
}

class PasteWiringIndex {
  PasteWiringIndex(Sheet target) {
    final plan = SheetRouting(target);
    _index = plan._moveIndex ?? _MoveIndex(plan, wiringOnly: true);
  }

  late final _MoveIndex _index;

  bool allows(Sheet incoming, Set<String> internal) {
    final region = _MoveRegion(_index).._placement(SheetRouting(incoming));
    for (final axis in region._lines.keys) {
      region._line(axis);
    }
    while (region._pending.isNotEmpty) {
      region._include(region._pending.removeLast(), withRoutes: false);
    }
    if (region._owners.isEmpty) return true;
    final local = region._sheet(region._owners);
    // Wires beyond the region still reserve their endpoints inside it.
    final reserved = {
      for (final owner in region._owners)
        for (final pin in _index.pins[owner] ?? const <WireEndpoint>[])
          if (_index.busy.contains(pin)) pin,
    };
    final expected = {
      ...internal,
      for (final w in AutoConnect.automaticWires(local, reserved: reserved))
        w.id,
    };
    final placed = local.copyWith(
      devices: [...local.devices, ...incoming.devices],
      continuations: [...local.continuations, ...incoming.continuations],
      corners: [...local.corners, ...incoming.corners],
      wires: incoming.wires,
    );
    final wires = AutoConnect.automaticWires(placed, reserved: reserved);
    return wires.length == expected.length &&
        wires.every((w) => expected.contains(w.id));
  }
}
