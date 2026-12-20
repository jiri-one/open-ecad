// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

Sheet moveSchematicSelection(Sheet sheet, Map<String, Vec2> positions) {
  final devices = {for (final d in sheet.devices) d.id: d};
  final markers = {for (final m in sheet.continuations) m.id: m};
  final corners = {for (final c in sheet.corners) c.id: c};
  final movedDevices = {...devices};
  final movedMarkers = {...markers};
  final movedCorners = {...corners};
  var moveGraphics = false;
  for (final MapEntry(key: id, value: position) in positions.entries) {
    if (devices[id] case final d?) {
      movedDevices[id] = d.copyWith(position: position);
    } else if (markers[id] case final m?) {
      movedMarkers[id] = m.copyWith(position: position);
    } else if (corners[id] case final c?) {
      movedCorners[id] = c.copyWith(position: position);
    } else {
      moveGraphics = true;
    }
  }
  return sheet.copyWith(
    devices: movedDevices.values.toList(),
    continuations: movedMarkers.values.toList(),
    corners: movedCorners.values.toList(),
    graphics:
        moveGraphics
            ? [
              for (final g in sheet.graphics)
                if (positions[g.id] case final position?)
                  g.copyWith(position: position)
                else
                  g,
            ]
            : null,
    wires: [
      for (final wire in sheet.wires)
        if (positions.containsKey(wire.from.ownerId) ||
            positions.containsKey(wire.to.ownerId))
          WireRouter.follow(
            wire,
            devices,
            movedDevices,
            beforeMarkers: markers,
            afterMarkers: movedMarkers,
            beforeCorners: corners,
            afterCorners: movedCorners,
          )
        else
          wire,
    ],
  );
}

class MovePreview {
  factory MovePreview(Sheet sheet, Map<String, Vec2> positions) {
    final plan = SheetRouting(sheet)..prepareMovePreview();
    final preview = RoutingPreview();
    if (plan._moveIndex case final index?) {
      final region = _MoveRegion(index);
      preview._region = region;
      var local = region.select(positions);
      while (local != null) {
        final result = MovePreview._(local, positions, preview);
        if (region.complete) return result;
        local = region.collect();
      }
      preview._region = null;
    }
    return MovePreview._(sheet, positions, preview);
  }

  MovePreview._(
    Sheet sheet,
    Map<String, Vec2> positions,
    RoutingPreview preview,
  ) : _index = preview._region?.index {
    var candidate = moveSchematicSelection(sheet, positions);
    final moved = positions.keys.toSet();
    EcadException? error;
    if (sheet.corners.isNotEmpty) {
      try {
        candidate = applyCornerChanges(
          sheet,
          candidate,
          (id) => '@preview:$id',
          [],
          preview: (routing: preview, moved: moved),
        );
      } on EcadException catch (e) {
        error = e;
      }
    }
    problem = error;
    final before = {
      for (final w in preview.wires(sheet)) w.id: _index?.all[w.id] ?? w,
    };
    _local = before.keys.toSet();
    final after = {for (final w in preview.wires(candidate)) w.id: w};
    // A cut may reuse the ID of the old wire for a different pair of ends.
    Set<Wire> difference(Map<String, Wire> a, Map<String, Wire> b) => {
      for (final w in a.values)
        if (b[w.id]?.joins(w.from, w.to) != true) w,
    };
    removed = difference(before, after);
    added = difference(after, before);
    final routing = preview.forMove(SheetRouting(sheet), candidate, moved);
    _routes = {for (final wire in after.values) wire: routing.route(wire)};
    _reused = routing.reused;
    unverified = preview.unverified;
  }

  late final Set<Wire> removed, added;
  final _MoveIndex? _index;
  late final Set<String> _local, _reused;
  late final Map<Wire, WireRoute> _routes;

  bool isReused(String id) =>
      _reused.contains(id) ||
      !_local.contains(id) && _index?.all.containsKey(id) == true;

  Iterable<MapEntry<Wire, WireRoute>> get changedRoutes =>
      _routes.entries.where((e) => !_reused.contains(e.key.id));

  late final Set<String> reused =
      _index == null ? _reused : _index.all.keys.where(isReused).toSet();
  late final Map<Wire, WireRoute> routes =
      _index == null ? _routes : _expand(_index);

  Map<Wire, WireRoute> _expand(_MoveIndex index) {
    final result = <Wire, WireRoute>{};
    final changed = {for (final w in _routes.keys) w.id: w};
    final branch =
        added
            .where((w) => !w.isAutomatic && !index.all.containsKey(w.id))
            .firstOrNull;
    final automatic = <Wire>[];
    for (final w in index.all.values) {
      if (_local.contains(w.id)) {
        final replacement = changed[w.id];
        if (replacement == null || w.isAutomatic) continue;
        result[replacement] = _routes[replacement]!;
        if (branch != null && added.contains(replacement))
          result[branch] = _routes[branch]!;
      } else if (w.isAutomatic) {
        automatic.add(w);
      } else {
        result[w] = index.plan._routes[w]!;
      }
    }
    WireRoute route(Wire w) => _routes[w] ?? index.plan._routes[w]!;
    int compare(Wire a, Wire b) {
      final horizontal = index.plan.ports[a.from]!.direction.x != 0;
      final other = index.plan.ports[b.from]!.direction.x != 0;
      if (horizontal != other) return horizontal ? -1 : 1;
      final p = route(a).points.first, q = route(b).points.first;
      final across = horizontal ? p.y.compareTo(q.y) : p.x.compareTo(q.x);
      if (across != 0) return across;
      return horizontal ? p.x.compareTo(q.x) : p.y.compareTo(q.y);
    }

    // Keep the original order within each nearly coincident row.
    var next = 0;
    for (final w in _routes.keys.where((w) => w.isAutomatic)) {
      while (next < automatic.length && compare(automatic[next], w) < 0) {
        final other = automatic[next++];
        result[other] = route(other);
      }
      result[w] = route(w);
    }
    for (final w in automatic.skip(next)) {
      result[w] = route(w);
    }
    return result;
  }

  late final bool unverified;
  late final EcadException? problem;
}
