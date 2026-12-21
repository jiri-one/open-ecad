// SPDX-License-Identifier: GPL-3.0-or-later
part of 'validation.dart';

typedef _Footprint = ({Object part, RectUnits box, RectUnits envelope});

extension _MechanicalChecks on _Validation {
  Iterable<void> checkMechanics(
    MountingLayout l,
    RectUnits surface,
    List<_MountedBox> bodies,
    Map<String, double> railCuts,
  ) sync* {
    bool within(Vec2 p) =>
        point(p) &&
        p.x >= 0 &&
        p.y >= 0 &&
        p.x <= l.widthMm &&
        p.y <= l.heightMm;
    for (final (i, m) in l.measures.indexed) {
      if (i % 128 == 0) yield null;
      id(m.id);
      if (!within(m.fromMm) ||
          !within(m.toMm) ||
          !m.offsetMm.isFinite ||
          m.offsetMm.abs() > ProjectLimits.maxCoordinate ||
          m.lengthMm <= mountingTolerance ||
          !point(m.lineStart) ||
          !point(m.lineEnd)) {
        add(
          'invalid_mounting_measure',
          Msg.invalidMeasure,
          layoutId: l.id,
          mechanicalId: m.id,
        );
      }
    }
    if (l.openings.isEmpty && l.busbars.isEmpty) return;
    final geometry = MountingGeometry(l);
    final bars = <String, Busbar>{};
    final footprints = <_Footprint>[];
    void place(Object part, RectUnits box, RectUnits envelope) {
      if (rect(box) && rect(envelope))
        footprints.add((part: part, box: box, envelope: envelope));
    }

    for (final (i, b) in l.busbars.indexed) {
      if (i % 128 == 0) yield null;
      id(b.id);
      if (!text(b.conductor, 200, required: true) ||
          !point(b.startMm) ||
          !positive(b.lengthMm) ||
          !positive(b.widthMm) ||
          b.thicknessMm != null && !positive(b.thicknessMm!) ||
          !_distance(b.clearanceMm ?? 0) ||
          !_distance(b.lossWatts ?? 0)) {
        add(
          'invalid_busbar',
          Msg.invalidBar,
          layoutId: l.id,
          mechanicalId: b.id,
        );
        continue;
      }
      if (!fitsInside(l.usableArea, b.envelope) ||
          l.usableDepthMm != null &&
              (b.thicknessMm ?? 0) > l.usableDepthMm! + mountingTolerance) {
        add(
          'busbar_outside_surface',
          Msg.barBoundary(b.conductor),
          layoutId: l.id,
          mechanicalId: b.id,
        );
      }
      final stock = b.materialComponentId;
      if (stock == null) {
        add(
          'missing_busbar_material',
          Msg.barStockMissing(b.conductor),
          layoutId: l.id,
          mechanicalId: b.id,
          warning: true,
        );
      } else if (resolver.components[stock]?.canBeRailStock != true ||
          railCuts.containsKey(stock)) {
        add(
          'invalid_busbar_material',
          Msg.barMaterial,
          layoutId: l.id,
          componentId: stock,
          mechanicalId: b.id,
        );
      }
      bars[b.id] = b;
      place(b, b.bounds, b.envelope);
    }
    final rails = {for (final r in l.rails) r.id: r};
    for (final (i, h) in l.openings.indexed) {
      if (i % 128 == 0) yield null;
      id(h.id);
      if (!point(h.centerMm) ||
          !positive(h.widthMm) ||
          h.heightMm != null && !positive(h.heightMm!) ||
          !_distance(h.clearanceMm ?? 0)) {
        add(
          'invalid_mounting_opening',
          Msg.openingGeometry,
          layoutId: l.id,
          mechanicalId: h.id,
        );
        continue;
      }
      final hole = geometry.resolve(h);
      if (hole == null) {
        add(
          'missing_opening_owner',
          Msg.openingOwner,
          layoutId: l.id,
          mechanicalId: h.id,
        );
        continue;
      }
      final ownerBounds = bars[h.ownerId]?.bounds ?? rails[h.ownerId]?.bounds;
      if (!fitsInside(surface, hole.envelope) ||
          ownerBounds != null && !fitsInside(ownerBounds, hole.envelope)) {
        add(
          'opening_outside_surface',
          Msg.openingBoundary,
          layoutId: l.id,
          mechanicalId: h.id,
        );
      }
      place(hole, hole.bounds, hole.envelope);
    }
    for (final body in bodies) {
      place(body.item, body.box, body.envelope);
    }
    for (final r in l.rails) {
      place(r, r.bounds, r.bounds);
    }
    for (final z in l.keepoutsMm) {
      place(z, z, z);
    }
    final vertical = l.heightMm > l.widthMm;
    double start(_Footprint p) => vertical ? p.envelope.y : p.envelope.x;
    double end(_Footprint p) =>
        start(p) + (vertical ? p.envelope.height : p.envelope.width);
    footprints.sort((a, b) => start(a).compareTo(start(b)));
    // Existing bodies and rails were checked separately.
    final nextDetail = List.filled(footprints.length + 1, footprints.length);
    for (var i = footprints.length - 1; i >= 0; i--) {
      final item = footprints[i].part;
      if (item is Busbar || item is DrillingPoint) {
        nextDetail[i] = i;
      } else {
        nextDetail[i] = nextDetail[i + 1];
      }
    }
    final flagged = <String>{};
    var comparisons = 0;
    for (final (i, a) in footprints.indexed) {
      if (i % 128 == 0) yield null;
      final all = nextDetail[i] == i;
      for (
        var j = all ? i + 1 : nextDetail[i + 1];
        j < footprints.length;
        j = all ? j + 1 : nextDetail[j + 1]
      ) {
        if (++comparisons % 2048 == 0) yield null;
        final b = footprints[j];
        if (start(b) >= end(a) - mountingTolerance) break;
        if (!mountingOverlap(a.envelope, b.envelope)) continue;
        final hole =
            a.part is DrillingPoint
                ? a
                : b.part is DrillingPoint
                ? b
                : null;
        if (hole != null) {
          final h = hole.part as DrillingPoint;
          final other = a.part == h ? b : a;
          final owner = h.opening.ownerId;
          if (owner != null &&
              switch (other.part) {
                Busbar bar => bar.id == owner,
                DinRail rail => rail.id == owner,
                MountingPlacement p =>
                  p.id == owner || p.railId == owner && h.round,
                _ => false,
              })
            continue;
          if (other.part case final DrillingPoint next) {
            if (h.overlaps(next) && flagged.add(h.id))
              add(
                'mounting_opening_overlap',
                Msg.openingCollision,
                layoutId: l.id,
                mechanicalId: h.id,
              );
          } else if ((h.hits(other.box) ||
                  h.hits(other.envelope, includeGap: false)) &&
              flagged.add(h.id)) {
            add(
              'mounting_opening_obstructed',
              Msg.openingObstructed,
              layoutId: l.id,
              mechanicalId: h.id,
            );
          }
          continue;
        }
        final bar = a.part is Busbar ? a.part : b.part;
        if (bar is Busbar &&
            (mountingOverlap(a.box, b.envelope) ||
                mountingOverlap(a.envelope, b.box)) &&
            flagged.add(bar.id)) {
          add(
            'busbar_collision',
            Msg.barCollision(bar.conductor),
            layoutId: l.id,
            mechanicalId: bar.id,
          );
        }
      }
    }
  }
}
