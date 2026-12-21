// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'model.dart';
import 'resolver.dart';

const mountingTolerance = 1e-8;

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

  bool crosses(RectUnits a, RectUnits b) =>
      across(a) < across(b) + breadth(b) - mountingTolerance &&
      across(b) < across(a) + breadth(a) - mountingTolerance;
}

typedef _Body =
    ({MountingPlacement placement, RectUnits box, RectUnits envelope});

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

  static Map<String, double> cutLengths(EcadProject project) {
    final lengths = <String, double>{};
    for (final l in project.mountingLayouts) {
      for (final r in l.rails) {
        if (r.materialComponentId case final id?) {
          lengths[id] = (lengths[id] ?? 0) + r.lengthMm;
        }
      }
    }
    return lengths;
  }

  RailSpace space(DinRail rail) {
    final blocked = <RailSpan>[];
    final area = rail.bounds;
    for (final item in _bodies) {
      final box = item.envelope;
      if (!rail.crosses(area, box)) continue;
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
    final needed = item.requirements;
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
      if (!fitsInside(usable, rail.bounds)) continue;
      if (layout.usableDepthMm != null &&
          depthFor(item, rail).minimumMm >
              layout.usableDepthMm! + mountingTolerance)
        continue;
      final top = rail.line + rail.across(envelope);
      if (top < rail.across(usable) - mountingTolerance ||
          top + rail.breadth(envelope) >
              rail.across(usable) + rail.breadth(usable) + mountingTolerance)
        continue;
      final low = rail.reserveStartMm - rail.along(envelope);
      final high =
          rail.lengthMm -
          rail.reserveEndMm -
          rail.along(envelope) -
          rail.length(envelope);
      if (low > high + mountingTolerance) continue;
      final blocked = <RailSpan>[];
      void exclude(RectUnits obstacle, RectUnits moving) {
        final edge = rail.line + rail.across(moving);
        if (edge >=
                rail.across(obstacle) +
                    rail.breadth(obstacle) -
                    mountingTolerance ||
            edge + rail.breadth(moving) <=
                rail.across(obstacle) + mountingTolerance)
          return;
        final base = rail.along(obstacle) - rail.origin - rail.along(moving);
        blocked.add((
          start: base - rail.length(moving),
          end: base + rail.length(obstacle),
        ));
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
        if (best == null || better(point, best, rail.id)) {
          best = item.copyWith(centerMm: point, railId: rail.id);
        }
      }
    }
    return best;
  }
}
