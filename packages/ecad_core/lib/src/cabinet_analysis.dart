// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'model.dart';
import 'print_metrics.dart';
import 'resolver.dart';

bool mountingOverlap(RectUnits a, RectUnits b) =>
    a.x < b.x + b.width - mountingTolerance &&
    b.x < a.x + a.width - mountingTolerance &&
    a.y < b.y + b.height - mountingTolerance &&
    b.y < a.y + a.height - mountingTolerance;

bool fitsInside(RectUnits outside, RectUnits box) =>
    box.x >= outside.x - mountingTolerance &&
    box.y >= outside.y - mountingTolerance &&
    box.x + box.width <= outside.x + outside.width + mountingTolerance &&
    box.y + box.height <= outside.y + outside.height + mountingTolerance;

typedef RailSpan = ({double start, double end});

enum RailStockStatus {
  unassigned,
  unknown,
  exact,
  insufficient,
  excess;

  static RailStockStatus compare(double? cutMm, int? installedMm) {
    if (cutMm == null) return unassigned;
    if (installedMm == null) return unknown;
    final tolerance = math.max(mountingTolerance, installedMm * 4.44e-16);
    if ((cutMm - installedMm).abs() <= tolerance) return exact;
    return cutMm > installedMm ? insufficient : excess;
  }

  static CoreText? message(double? cut, int? installed) => switch (compare(
    cut,
    installed,
  )) {
    unassigned => null,
    unknown => Msg.railStockUnknown,
    exact => Msg.railStockExact,
    insufficient => Msg.railStockShort(cut!, installed!),
    excess => Msg.railStockExcess(cut!, installed!),
  };
}

class RailSpace {
  RailSpace(Iterable<RailSpan> free) : spans = List.unmodifiable(free);
  final List<RailSpan> spans;
  double get freeMm => spans.fold(0, (sum, s) => sum + (s.end - s.start));
  late final RailSpan? longest = spans.fold<RailSpan?>(
    null,
    (best, s) =>
        best == null || s.end - s.start > best.end - best.start ? s : best,
  );
  double get longestMm => longest == null ? 0 : longest!.end - longest!.start;
}

Iterable<RailSpan> _gaps(
  double low,
  double high,
  List<RailSpan> blocked,
) sync* {
  if (low > high + mountingTolerance) return;
  blocked.sort((a, b) => a.start.compareTo(b.start));
  var cursor = low;
  for (final span in blocked) {
    if (span.end <= cursor + mountingTolerance) continue;
    if (span.start > high + mountingTolerance) break;
    // Touching intervals leave one valid centre for an exact fit.
    if (span.start >= cursor - mountingTolerance) {
      yield (start: cursor, end: math.max(cursor, math.min(span.start, high)));
    }
    cursor = span.end;
    if (cursor > high + mountingTolerance) return;
  }
  yield (start: cursor, end: math.max(cursor, high));
}

extension on DinRail {
  double along(RectUnits box) => vertical ? box.y : box.x;
  double across(RectUnits box) => vertical ? box.x : box.y;
  double length(RectUnits box) => vertical ? box.height : box.width;
  double breadth(RectUnits box) => vertical ? box.width : box.height;
  double get origin => vertical ? startMm.y : startMm.x;
  double get line => vertical ? startMm.x : startMm.y;

  RectUnits zoneFootprint(RectUnits box, double axis) {
    final start = math.min(across(box), axis - widthMm / 2);
    final end = math.max(across(box) + breadth(box), axis + widthMm / 2);
    return vertical
        ? box.copyWith(x: start, width: end - start)
        : box.copyWith(y: start, height: end - start);
  }
}

typedef _Body =
    ({MountingPlacement placement, RectUnits box, RectUnits envelope});

class _Bands {
  _Bands(Iterable<RectUnits> boxes, bool vertical) {
    double start(RectUnits b) => vertical ? b.x : b.y;
    ordered = boxes.toList()..sort((a, b) => start(a).compareTo(start(b)));
    var end = double.negativeInfinity;
    for (final box in ordered) {
      end = math.max(end, start(box) + (vertical ? box.width : box.height));
      furthest.add(end);
    }
  }

  late final List<RectUnits> ordered;
  final furthest = <double>[];

  Iterable<RectUnits> intersecting(DinRail rail) sync* {
    final area = rail.bounds;
    final from = rail.across(area) + mountingTolerance;
    final until = rail.across(area) + rail.breadth(area) - mountingTolerance;
    var low = 0, high = ordered.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (furthest[mid] <= from) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var i = low; i < ordered.length; i++) {
      final box = ordered[i];
      if (rail.across(box) >= until) break;
      if (mountingOverlap(area, box)) yield box;
    }
  }
}

class CabinetAnalysis {
  CabinetAnalysis(this.resolver, this.layout);
  final ProjectResolver resolver;
  final MountingLayout layout;
  late final rails = Map<String, DinRail>.unmodifiable(<String, DinRail>{
    for (final r in layout.rails) r.id: r,
  });
  late final _bodies = <_Body>[
    for (final p in layout.placements)
      if (resolver.mountingBounds(p) case final box?)
        (placement: p, box: box, envelope: p.clearanceMm.expand(box)),
  ];

  late final ducts = <InstalledDuct>[
    for (final d in layout.ducts)
      if (resolver.components[d.materialComponentId] case final c?
          when c.canBeRailStock)
        if (resolver.articles[c.articleId] case final a?
            when a.ductAreaMm2 != null &&
                a.dimensionsMm?.width != null &&
                a.dimensionsMm?.depth != null)
          InstalledDuct(d, a),
  ];
  static Map<String, double> ductLengths(EcadProject project) => _sumCuts(
    project.mountingLayouts.expand(
      (l) => l.ducts.map((d) => (d.materialComponentId, d.lengthMm)),
    ),
  );
  late final geometry = MountingGeometry(layout);
  Iterable<RectUnits> get _obstacles sync* {
    yield* layout.keepoutsMm;
    for (final body in _bodies) yield body.envelope;
    for (final d in ducts) yield d.bounds;
    for (final bar in layout.busbars) yield bar.envelope;
    for (final h in geometry.holes) yield h.envelope;
  }

  late final _rows = _Bands(_obstacles, false);
  late final _columns = _Bands(_obstacles, true);

  static Map<String, double> barLengths(EcadProject project) => _sumCuts(
    project.mountingLayouts.expand(
      (l) => l.busbars.map((b) => (b.materialComponentId, b.lengthMm)),
    ),
  );

  static Map<String, double> cutLengths(EcadProject project) => _sumCuts(
    project.mountingLayouts.expand(
      (l) => l.rails.map((r) => (r.materialComponentId, r.lengthMm)),
    ),
  );

  static Map<String, double> _sumCuts(Iterable<(String?, double)> cuts) {
    final lengths = <String, double>{};
    final errors = <String, double>{};
    for (final (id, length) in cuts) {
      if (id == null) continue;
      // Accumulated rounding must not turn a matching cut list into surplus.
      final sum = lengths[id] ?? 0.0;
      final increment = length - (errors[id] ?? 0);
      final next = sum + increment;
      errors[id] = (next - sum) - increment;
      lengths[id] = next;
    }
    return lengths;
  }

  bool obstructed(RectUnits box, [DinRail? rail]) {
    final area = rail == null ? box : rail.zoneFootprint(box, rail.line);
    return layout.keepoutsMm.any((z) => mountingOverlap(z, area));
  }

  static const labelSize = 9.0;
  ({String text, Vec2 center})? printedRailLabel(
    DinRail rail,
    MountingTransform view,
  ) {
    final span = space(rail).longest;
    if (span == null) return null;
    final text = rail.name.replaceAll(RegExp(r'\s+'), ' ');
    final width = frameTextWidth(text, labelSize, false);
    final height = (labelSize * 1.25).roundToDouble();
    final scale = view.unitsPerMm;
    if (width + 4 > (span.end - span.start) * scale ||
        height + 1 > rail.widthMm * scale * .72)
      return null;
    final center = rail.point((span.start + span.end) / 2);
    final w = (rail.vertical ? height : width) / scale;
    final h = (rail.vertical ? width : height) / scale;
    final bounds = RectUnits(
      x: center.x - w / 2,
      y: center.y - h / 2,
      width: w,
      height: h,
    );
    if (!visibleInMountingView(bounds, view.sheet)) return null;
    return (text: text, center: center);
  }

  RailSpace space(DinRail rail) {
    final blocked = <RailSpan>[];
    final bands = rail.vertical ? _columns : _rows;
    for (final box in bands.intersecting(rail)) {
      final start = rail.along(box) - rail.origin;
      blocked.add((start: start, end: start + rail.length(box)));
    }
    return RailSpace(
      _gaps(
        rail.reserveStartMm,
        rail.lengthMm - rail.reserveEndMm,
        blocked,
      ).where((span) => span.end - span.start > mountingTolerance),
    );
  }

  ({double minimumMm, bool complete}) depthFor(
    MountingPlacement p,
    DinRail? rail,
  ) {
    final component = resolver.components[p.componentId];
    final depth =
        component == null ? null : resolver.dimensionsFor(component).depth;
    return (
      minimumMm: (depth ?? 0) + (rail?.depthMm ?? 0) + p.requirements.frontMm,
      complete: depth != null && (rail == null || rail.depthMm != null),
    );
  }

  bool seated(MountingPlacement p, DinRail rail, RectUnits envelope) {
    final axis = (rail.vertical ? p.centerMm.x : p.centerMm.y);
    final start = rail.along(envelope) - rail.origin;
    return (axis - rail.line).abs() <= mountingTolerance &&
        start >= rail.reserveStartMm - mountingTolerance &&
        start + rail.length(envelope) <=
            rail.lengthMm - rail.reserveEndMm + mountingTolerance;
  }

  MountingPlacement? suggest(
    MountingPlacement item, {
    String? railId,
    Vec2? near,
  }) {
    if (!item.requirements.valid ||
        !const {0, 90, 180, 270}.contains(item.rotation))
      return null;
    final size = resolver.mountingBounds(item.copyWith(centerMm: Vec2.zero));
    if (size == null) return null;
    final envelope = item.clearanceMm.expand(size);
    final movingHoles = [
      for (final h in layout.openings)
        if (h.ownerId == item.id)
          geometry.at(h, (origin: Vec2.zero, rotation: item.rotation)),
    ];
    final fixedHoles =
        geometry.holes.where((h) => h.opening.ownerId != item.id).toList();
    late final obstacles = [
      for (final r in layout.rails) (r.bounds, r.bounds),
      for (final z in layout.keepoutsMm) (z, z),
      for (final d in ducts) (d.bounds, d.bounds),
      for (final b in layout.busbars) (b.bounds, b.envelope),
      for (final b in _bodies)
        if (b.placement.id != item.id) (b.box, b.envelope),
    ];
    bool holesFit(Vec2 center) {
      if (fixedHoles.isNotEmpty) {
        final body = size.copyWith(x: size.x + center.x, y: size.y + center.y);
        final reserve = item.clearanceMm.expand(body);
        if (fixedHoles.any((h) => h.obstructedBy(body, reserve))) return false;
      }
      for (final h in movingHoles) {
        final moved = geometry.at(h.opening, (
          origin: center,
          rotation: item.rotation,
        ));
        if (!fitsInside(layout.usableArea, moved.envelope) ||
            fixedHoles.any(moved.overlaps) ||
            obstacles.any((o) => moved.obstructedBy(o.$1, o.$2)))
          return false;
      }
      return true;
    }

    final needed = item.requirements;
    if (needed.requiresHeight && layout.floorOffsetMm == null) return null;
    final floor = (layout.floorOffsetMm ?? 0) + layout.heightMm;
    final minY = needed.maxHeightMm == null ? 0.0 : floor - needed.maxHeightMm!;
    final maxY =
        needed.minHeightMm == null
            ? layout.heightMm
            : floor - needed.minHeightMm!;
    final bottom = needed.entry == CableEntry.bottom;
    final preferHigh =
        needed.entry == CableEntry.top || (needed.lossWatts ?? 0) > 0;
    MountingPlacement? best;
    double score(Vec2 v) =>
        near != null
            ? (v - near).lengthSquared
            : bottom
            ? -v.y
            : preferHigh
            ? v.y
            : 0;
    bool better(Vec2 v, MountingPlacement previous, String id) {
      final old = previous.centerMm;
      final order = score(v).compareTo(score(old));
      if (order != 0) return order < 0;
      if (near == null && !bottom && !preferHigh) return false;
      if (v.y != old.y) return v.y < old.y;
      if (v.x != old.x) return v.x < old.x;
      return id.compareTo(previous.railId!) < 0;
    }

    for (final rail in layout.rails) {
      if (railId != null && rail.id != railId) continue;
      final usable = layout.usableArea;
      if (!needed.accepts(rail) || !fitsInside(usable, rail.bounds)) continue;
      if (!rail.vertical &&
          (rail.line < minY - mountingTolerance ||
              rail.line > maxY + mountingTolerance))
        continue;
      if (layout.usableDepthMm != null &&
          depthFor(item, rail).minimumMm >
              layout.usableDepthMm! + mountingTolerance)
        continue;
      final top = rail.line + rail.across(envelope);
      if (top < rail.across(usable) - mountingTolerance ||
          top + rail.breadth(envelope) >
              rail.across(usable) + rail.breadth(usable) + mountingTolerance)
        continue;
      var low = rail.reserveStartMm - rail.along(envelope);
      var high =
          rail.lengthMm -
          rail.reserveEndMm -
          rail.along(envelope) -
          rail.length(envelope);
      if (rail.vertical) {
        low = math.max(low, minY - rail.origin);
        high = math.min(high, maxY - rail.origin);
      }
      if (low > high + mountingTolerance) continue;
      final blocked = <RailSpan>[];
      void exclude(RectUnits obstacle, RectUnits moving, [double radius = 0]) {
        final edge = rail.line + rail.across(moving);
        final start = rail.across(obstacle);
        final separation = math.max(
          edge - start - rail.breadth(obstacle),
          start - edge - rail.breadth(moving),
        );
        if (separation >= radius - mountingTolerance) return;
        // A circle cuts a narrower chord at the corners of a rectangle.
        final reach =
            separation <= 0
                ? radius
                : math.sqrt(radius * radius - separation * separation);
        final base = rail.along(obstacle) - rail.origin - rail.along(moving);
        blocked.add((
          start: base - rail.length(moving) - reach,
          end: base + rail.length(obstacle) + reach,
        ));
      }

      RectUnits core(DrillingPoint h) =>
          h.round
              ? RectUnits(x: h.centerMm.x, y: h.centerMm.y, width: 0, height: 0)
              : h.bounds;
      double radius(DrillingPoint h) => h.round ? h.widthMm / 2 : 0;

      final footprint = rail.zoneFootprint(envelope, 0);
      for (final zone in layout.keepoutsMm) {
        exclude(zone, footprint);
      }
      for (final d in ducts) {
        exclude(d.bounds, envelope);
      }
      for (final bar in layout.busbars) {
        exclude(bar.envelope, size);
        exclude(bar.bounds, envelope);
        if (needed.heatSensitive && (bar.lossWatts ?? 0) > 0) {
          exclude(bar.bounds.copyWith(y: 0, height: bar.bounds.y), size);
        }
      }
      for (final h in fixedHoles) {
        exclude(
          h.round ? core(h) : h.envelope,
          size,
          h.round ? radius(h) + h.gap : 0,
        );
        exclude(core(h), envelope, radius(h));
      }
      for (final hole in movingHoles) {
        final area = hole.envelope;
        low = math.max(
          low,
          rail.along(usable) - rail.origin - rail.along(area),
        );
        high = math.min(
          high,
          rail.along(usable) +
              rail.length(usable) -
              rail.origin -
              rail.along(area) -
              rail.length(area),
        );
        for (final (body, reserve) in obstacles) {
          exclude(
            body,
            hole.round ? core(hole) : area,
            hole.round ? radius(hole) + hole.gap : 0,
          );
          exclude(reserve, core(hole), radius(hole));
        }
        for (final fixed in fixedHoles) {
          final gap = math.max(hole.gap, fixed.gap);
          if (fixed.round || hole.round) {
            exclude(
              core(fixed),
              core(hole),
              radius(fixed) + radius(hole) + gap,
            );
          } else {
            exclude(expandedMm(fixed.bounds, gap), hole.bounds);
          }
        }
      }
      for (final other in _bodies) {
        if (other.placement.id == item.id) continue;
        // A shared gap has to satisfy both limits, without adding them.
        exclude(other.envelope, size);
        exclude(other.box, envelope);
        final rules = other.placement.requirements;
        final box = other.box;
        if (needed.heatSensitive && (rules.lossWatts ?? 0) > 0) {
          exclude(
            RectUnits(x: box.x, y: 0, width: box.width, height: box.y),
            size,
          );
        }
        if ((needed.lossWatts ?? 0) > 0 && rules.heatSensitive) {
          final y = box.y + box.height;
          exclude(
            RectUnits(
              x: box.x,
              y: y,
              width: box.width,
              height: layout.heightMm - y,
            ),
            size,
          );
        }
      }
      for (final gap in _gaps(low, high, blocked)) {
        final offset =
            near != null
                ? rail.offsetOf(near).clamp(gap.start, gap.end).toDouble()
                : bottom && rail.vertical
                ? gap.end
                : gap.start;
        final point = rail.point(offset);
        if ((best == null || better(point, best, rail.id)) && holesFit(point)) {
          best = item.copyWith(centerMm: point, railId: rail.id);
        }
      }
    }
    return best;
  }
}
