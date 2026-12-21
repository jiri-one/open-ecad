// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'graphics.dart';
import 'model.dart';
import 'schematic_selection.dart';

({Sheet sheet, BlockWiring? wiring}) transformBlock(
  Sheet sheet,
  SymbolTransform transform, {
  BlockWiring? block,
}) {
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

  final changed = sheet.copyWith(
    devices: sheet.devices.map(transform.transformDevice).toList(),
    continuations: sheet.continuations.map(marker).toList(),
    corners: [
      for (final c in sheet.corners)
        c.copyWith(
          manualPorts: ManualPorts(c.manualPorts.ids.map(arm)),
          position: transform.toWorld(c.position),
          orientation: CornerOrientation.values.singleWhere(
            (o) =>
                c.kind == JunctionKind.corner
                    ? o.a ==
                        transform.vector(
                          transform.mirrored
                              ? c.orientation.b
                              : c.orientation.a,
                        )
                    : o.b == transform.vector(c.orientation.b),
          ),
        ),
    ],
    wires: [
      for (final w in sheet.wires)
        w.copyWith(
          from: endpoint(w.from),
          to: endpoint(w.to),
          waypoints: w.waypoints.map(transform.toWorld).toList(),
          fromLeadLimit: w.fromLeadLimit,
          toLeadLimit: w.toLeadLimit,
        ),
    ],
    graphics: sheet.graphics.map(graphic).toList(),
  );
  return (
    sheet: changed,
    wiring: transform.mirrored ? block?.remap(endpoint) : block,
  );
}
