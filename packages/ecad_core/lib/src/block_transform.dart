// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'graphics.dart';
import 'model.dart';
import 'routing.dart';
import 'schematic_selection.dart';

({Sheet sheet, BlockWiring? wiring}) transformBlock(
  Sheet sheet,
  SymbolTransform transform, {
  BlockWiring? block,
}) => transformBlockSteps(sheet, transform, block: block).last!;

Iterable<({Sheet sheet, BlockWiring? wiring})?> transformBlockSteps(
  Sheet sheet,
  SymbolTransform transform, {
  BlockWiring? block,
}) sync* {
  if (transform.origin == Vec2.zero &&
      transform.rotation == 0 &&
      !transform.mirrored) {
    yield (sheet: sheet, wiring: block);
    return;
  }
  ContinuationMarker marker(ContinuationMarker m) {
    final next = m
        .facing(transform.side(m.direction))
        .copyWith(position: transform.toWorld(m.position));
    Vec2? anchor(Vec2? point) =>
        point == null
            ? null
            : next.labelTransform.inverseVector(
              transform.vector(m.labelTransform.vector(point)),
            );
    return next.copyWith(
      nameAnchor: anchor(m.nameAnchor),
      referenceAnchor: anchor(m.referenceAnchor),
    );
  }

  // Reflection reverses the rail while preserving the branch direction.
  String arm(String id) =>
      !transform.mirrored
          ? id
          : switch (id) {
            'a' => 'b',
            'b' => 'a',
            'inlet' => 'outlet',
            'outlet' => 'inlet',
            _ => id,
          };

  WireEndpoint endpoint(WireEndpoint ref) =>
      ref is CornerRef
          ? CornerRef(cornerId: ref.cornerId, portId: arm(ref.portId))
          : ref;

  DrawingElement graphic(DrawingElement g) {
    if (g.kind != DrawingKind.path) {
      final center = Vec2(g.width, g.height).rotated(g.rotation) * .5;
      return g.copyWith(
        position: transform.toWorld(g.position + center) - center,
      );
    }
    final geometry = g.geometry;
    if (geometry != null) {
      final placed = g.copyWith(
        position: transform.toWorld(g.position),
        rotation: transform.angle(g.rotation),
      );
      if (!transform.mirrored) return placed;
      final mirrored = geometry.map(
        const SymbolTransform(mirrored: true).vector,
      );
      return placed.reshaped(
        geometry.shape.isArc
            ? mirrored.copyWith(clockwise: !geometry.clockwise)
            : mirrored,
      );
    }
    return g.copyWith(
      position: transform.toWorld(g.position),
      rotation: transform.angle(g.rotation),
      path:
          transform.mirrored
              ? [
                for (final segment in g.path)
                  PathSegment(
                    verb: segment.verb,
                    points:
                        segment.points
                            .map(const SymbolTransform(mirrored: true).vector)
                            .toList(),
                  ),
              ]
              : g.path,
    );
  }

  var work = 0;
  final devices = <Device>[];
  for (final d in sheet.devices) {
    devices.add(transform.transformDevice(d));
    if (++work % 32 == 0) yield null;
  }
  final graphics = <DrawingElement>[];
  for (final g in sheet.graphics) {
    graphics.add(graphic(g));
    if (++work % 32 == 0) yield null;
  }
  final wires = <Wire>[];
  for (final w in sheet.wires) {
    wires.add(
      w.copyWith(
        from: endpoint(w.from),
        to: endpoint(w.to),
        waypoints: w.waypoints.map(transform.toWorld).toList(),
        fromLeadLimit: w.fromLeadLimit,
        toLeadLimit: w.toLeadLimit,
      ),
    );
    if (++work % 32 == 0) yield null;
  }
  final corners = <ConnectionCorner>[];
  for (final c in sheet.corners) {
    corners.add(
      c.copyWith(
        manualPorts: ManualPorts(c.manualPorts.ids.map(arm)),
        position: transform.toWorld(c.position),
        orientation: CornerOrientation.values.singleWhere(
          (o) =>
              c.kind == JunctionKind.corner
                  ? o.a ==
                      transform.vector(
                        transform.mirrored ? c.orientation.b : c.orientation.a,
                      )
                  : o.b == transform.vector(c.orientation.b),
        ),
      ),
    );
    if (++work % 32 == 0) yield null;
  }
  final continuations = <ContinuationMarker>[];
  for (final m in sheet.continuations) {
    continuations.add(marker(m));
    if (++work % 32 == 0) yield null;
  }
  final changed = sheet.copyWith(
    blocks: [for (final b in sheet.blocks) b.transformed(transform)],
    devices: devices,
    continuations: continuations,
    corners: corners,
    wires: wires,
    graphics: graphics,
  );
  yield (
    sheet: changed,
    wiring: transform.mirrored ? block?.remap(endpoint) : block,
  );
}

Sheet moveLinkedGroups(
  Sheet original,
  Sheet moved,
  Map<String, Vec2> targets,
  SymbolTransform turn, {
  Set<BlockInstance>? complete,
}) {
  if (original.blocks.isEmpty || complete?.isEmpty == true) return moved;
  final positions = {
    for (final d in original.devices) d.id: d.position,
    for (final m in original.continuations) m.id: m.position,
    for (final c in original.corners) c.id: c.position,
    for (final g in original.graphics) g.id: g.position,
  };
  final groups = <String, BlockInstance>{};
  final devices = <String, Device>{}, markers = <String, ContinuationMarker>{};
  final corners = <String, ConnectionCorner>{},
      graphics = <String, DrawingElement>{};
  final wires = <String, Wire>{};
  for (final b in complete ?? original.blocks) {
    final ids = b.ids.values.toSet();
    final selected = ids.where(positions.containsKey);
    if (selected.isEmpty || !selected.every(targets.containsKey)) continue;
    final offsets = {for (final id in selected) targets[id]! - positions[id]!};
    if (offsets.length != 1) continue;
    final delta = SymbolTransform(
      origin:
          b.transform.origin + offsets.single - turn.vector(b.transform.origin),
      rotation: turn.rotation,
      mirrored: turn.mirrored,
    );
    groups[b.id] = b.transformed(delta);
    if (turn.rotation == 0 && !turn.mirrored) continue;
    final fragment = original.copyWith(
      blocks: const [],
      devices: [
        for (final d in original.devices)
          if (ids.contains(d.id)) d,
      ],
      continuations: [
        for (final m in original.continuations)
          if (ids.contains(m.id)) m,
      ],
      corners: [
        for (final c in original.corners)
          if (ids.contains(c.id)) c,
      ],
      graphics: [
        for (final g in original.graphics)
          if (ids.contains(g.id)) g,
      ],
      wires: [
        for (final w in original.wires)
          if (ids.contains(w.id)) w,
      ],
    );
    final placed = transformBlock(fragment, delta).sheet;
    devices.addAll({for (final d in placed.devices) d.id: d});
    markers.addAll({for (final m in placed.continuations) m.id: m});
    corners.addAll({for (final c in placed.corners) c.id: c});
    graphics.addAll({for (final g in placed.graphics) g.id: g});
    wires.addAll({for (final w in placed.wires) w.id: w});
  }
  if (groups.isEmpty) return moved;
  final blocks = [for (final b in moved.blocks) groups[b.id] ?? b];
  if (turn.rotation == 0 && !turn.mirrored)
    return moved.copyWith(blocks: blocks);
  final updated = {for (final d in moved.devices) d.id: devices[d.id] ?? d};
  final oldDevices = {for (final d in original.devices) d.id: d};
  final oldWires = {for (final w in original.wires) w.id: w};
  return moved.copyWith(
    blocks: blocks,
    devices: updated.values.toList(),
    graphics: [for (final g in moved.graphics) graphics[g.id] ?? g],
    continuations: [for (final m in moved.continuations) markers[m.id] ?? m],
    corners: [for (final c in moved.corners) corners[c.id] ?? c],
    wires: [
      for (final w in moved.wires)
        wires[w.id] ??
            (devices.containsKey(w.from.ownerId) ||
                    devices.containsKey(w.to.ownerId)
                ? WireRouter.follow(
                  oldWires[w.id] ?? w,
                  oldDevices,
                  updated,
                  beforeMarkers: {
                    for (final m in original.continuations) m.id: m,
                  },
                  afterMarkers: {for (final m in moved.continuations) m.id: m},
                  beforeCorners: {for (final c in original.corners) c.id: c},
                  afterCorners: {for (final c in moved.corners) c.id: c},
                )
                : w),
    ],
  );
}
