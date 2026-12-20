// SPDX-License-Identifier: GPL-3.0-or-later
part of 'sheet_routing.dart';

Sheet moveSchematicSelection(Sheet sheet, Map<String, Vec2> positions) {
  final motion = _TeeMove.follow(sheet, positions);
  return _translateSelection(sheet, motion.positions, motion.leads);
}

Sheet _translateSelection(
  Sheet sheet,
  Map<String, Vec2> positions, [
  List<Wire> leads = const [],
]) {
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
      ...leads,
    ],
  );
}

bool canKeepRouteConflict(
  SheetRouting before,
  Wire? original, {
  String? movedIntoWire,
}) =>
    original != null &&
    original.from.ownerId != movedIntoWire &&
    original.to.ownerId != movedIntoWire &&
    before.route(original).conflict != null;

class MovePreview {
  factory MovePreview(
    Sheet sheet,
    Map<String, Vec2> positions, {
    bool offerInsertion = false,
  }) => MovePreview._plan(sheet, positions, null, offerInsertion);

  factory MovePreview.place(Sheet sheet, Device device) =>
      MovePreview._plan(sheet, const {}, device, true);

  factory MovePreview._plan(
    Sheet sheet,
    Map<String, Vec2> positions,
    Device? placement,
    bool offerInsertion,
  ) {
    final motion = _TeeMove.follow(sheet, positions);
    positions = motion.positions;
    if (motion.leads.isNotEmpty) offerInsertion = false;
    final plan = SheetRouting(sheet)..prepareMovePreview();
    final preview = RoutingPreview();
    if (plan._moveIndex case final index? when motion.leads.isEmpty) {
      final region = _MoveRegion(index);
      preview._region = region;
      var local = region.select(positions, placement);
      while (local != null) {
        final result = MovePreview._(
          local,
          positions,
          preview,
          placement,
          offerInsertion,
        );
        if (region.complete) return result;
        local = region.collect();
      }
      preview._region = null;
    }
    return MovePreview._(
      sheet,
      positions,
      preview,
      placement,
      offerInsertion,
      motion.leads,
    );
  }

  MovePreview._(
    Sheet sheet,
    this.positions,
    RoutingPreview preview,
    Device? placement,
    bool offerInsertion, [
    List<Wire> leads = const [],
  ]) : _index = preview._region?.index {
    var candidate =
        placement == null
            ? _translateSelection(sheet, positions, leads)
            : sheet.copyWith(devices: [...sheet.devices, placement]);
    final moved = placement == null ? positions.keys.toSet() : {placement.id};
    EcadException? error;
    WireSplit? split;
    if (offerInsertion && moved.length == 1) {
      final device = placement ?? candidate.deviceById(moved.single);
      if (device != null &&
          device.position != sheet.deviceById(device.id)?.position) {
        try {
          final result = WireInsertion.previewSplit(
            sheet,
            preview,
            device,
            moving: placement == null,
          );
          if (result != null) {
            candidate = result.sheet;
            split = result.split;
          }
        } on EcadException catch (e) {
          error = e;
        }
      }
    }
    insertion = split;
    if (sheet.corners.isNotEmpty && placement == null && split == null) {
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
    final before = {
      for (final w in preview.wires(sheet)) w.id: _index?.all[w.id] ?? w,
    };
    _local = before.keys.toSet();
    final after = {for (final w in preview.wires(candidate)) w.id: w};
    removed = AutoConnect.difference(before, after);
    added = AutoConnect.difference(after, before);
    if (split == null && sheet.corners.isNotEmpty && removed.isNotEmpty) {
      final lostBranches = {
        for (final w in removed.where((w) => w.isAutomatic))
          for (final endpoint in [w.from, w.to])
            if (endpoint is CornerRef &&
                endpoint.portId == 'branch' &&
                sheet.cornerById(endpoint.ownerId)?.kind == JunctionKind.tee)
              endpoint: w,
      };
      for (final w in added.where((w) => w.isAutomatic)) {
        final old = lostBranches[w.from] ?? lostBranches[w.to];
        if (old != null && !old.joins(w.from, w.to)) {
          error ??= const EcadException(
            Msg.thisEditWouldBreakAnExistingConnection,
            code: 'net_split',
          );
          break;
        }
      }
    }
    final routing = preview.forMove(SheetRouting(sheet), candidate, moved);
    _routes = {for (final wire in after.values) wire: routing.route(wire)};
    _reused = routing.reused;
    unverified = preview.unverified;
    if (!unverified && error == null) {
      for (final entry in changedRoutes) {
        final conflict = entry.value.conflict;
        if (conflict != null &&
            !canKeepRouteConflict(
              SheetRouting(sheet),
              before[entry.key.id],
              movedIntoWire:
                  split != null && placement == null ? moved.single : null,
            )) {
          error = entry.value.problem;
          break;
        }
      }
    }
    problem = error;
  }

  final Map<String, Vec2> positions;
  late final WireSplit? insertion;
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
        if (insertion case final cut?
            when !w.isAutomatic && w.id == cut.original.id) {
          for (final arm in [cut.first, cut.second]) {
            result[arm] = _routes[arm]!;
          }
          continue;
        }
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
      bool isHorizontal(Wire w) {
        final pin = index.plan.ports[w.from] ?? index.plan.ports[w.to]!;
        return pin.direction.x != 0;
      }

      final horizontal = isHorizontal(a);
      final other = isHorizontal(b);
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
