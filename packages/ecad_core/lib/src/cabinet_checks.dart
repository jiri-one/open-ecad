// SPDX-License-Identifier: GPL-3.0-or-later
part of 'validation.dart';

typedef _MountedBox =
    ({MountingPlacement item, RectUnits box, RectUnits envelope});

extension _CabinetChecks on _Validation {
  bool _distance(double v) => v == 0 || positive(v);

  Iterable<void> validateMounting() sync* {
    final placed = <String>{};
    final supports = {
      for (final l in project.mountingLayouts) ...[
        if (l.surfaceComponentId case final id?) id,
        if (l.enclosureComponentId case final id?) id,
      ],
    };
    final railCuts = CabinetAnalysis.cutLengths(project);
    final bars = CabinetAnalysis.barLengths(project);
    final otherStock = {...railCuts.keys, ...bars.keys};
    for (final l in project.mountingLayouts) {
      yield null;
      id(l.id);
      if (!text(l.name, 200, required: true) ||
          !positive(l.widthMm) ||
          !positive(l.heightMm)) {
        add(
          'invalid_geometry',
          Msg.mountingSurfaceRequiresANameAndPositive,
          layoutId: l.id,
        );
      }
      if (!l.marginsMm.valid ||
          !rect(l.usableArea) ||
          l.usableDepthMm != null && !positive(l.usableDepthMm!)) {
        add('invalid_cabinet_area', Msg.invalidCabinetArea, layoutId: l.id);
      }
      if (l.floorOffsetMm != null && !_distance(l.floorOffsetMm!)) {
        add('invalid_floor_offset', Msg.cabinetFloorInvalid, layoutId: l.id);
      }
      final surface = RectUnits(
        x: 0,
        y: 0,
        width: l.widthMm,
        height: l.heightMm,
      );
      for (final zone in l.keepoutsMm) {
        if (!rect(zone) || !fitsInside(surface, zone)) {
          add('invalid_mounting_zone', Msg.cabinetZoneInvalid, layoutId: l.id);
        }
      }
      for (final part
          in {
            l.surfaceComponentId,
            l.enclosureComponentId,
          }.whereType<String>()) {
        final c = resolver.components[part];
        final plate = part == l.surfaceComponentId;
        if (c == null || !c.canBeCabinetPart) {
          add(
            plate ? 'invalid_surface_component' : 'invalid_enclosure_component',
            plate
                ? Msg.mountingSurfaceMustReferenceAnInstalledPhysical
                : Msg.invalidCabinetPart,
            layoutId: l.id,
            componentId: part,
          );
          continue;
        }
        if (!plate) continue;
        final size = resolver.dimensionsFor(c);
        if (size.width != null && l.widthMm > size.width! + mountingTolerance ||
            size.height != null &&
                l.heightMm > size.height! + mountingTolerance) {
          add(
            'cabinet_size_exceeded',
            Msg.cabinetSizeExceeded,
            layoutId: l.id,
            componentId: part,
            warning: true,
          );
        }
      }
      final analysis = CabinetAnalysis(resolver, l);
      final profiles = <RectUnits>[];
      for (final (i, rail) in l.rails.indexed) {
        if (i % 128 == 0) yield null;
        id(rail.id);
        if (!validRailType(rail.profileType)) {
          add(
            'invalid_rail_type',
            Msg.railTypeInvalid,
            layoutId: l.id,
            railId: rail.id,
          );
        }
        if (!text(rail.name, 200, required: true) ||
            !point(rail.startMm) ||
            !positive(rail.lengthMm) ||
            !positive(rail.widthMm) ||
            rail.depthMm != null && !positive(rail.depthMm!) ||
            !_distance(rail.reserveStartMm) ||
            !_distance(rail.reserveEndMm) ||
            rail.reserveStartMm + rail.reserveEndMm >
                rail.lengthMm + mountingTolerance) {
          add(
            'invalid_rail',
            Msg.invalidDinRail,
            layoutId: l.id,
            railId: rail.id,
          );
        } else {
          if (l.usableDepthMm case final depth?) {
            if ((rail.depthMm ?? 0) > depth + mountingTolerance) {
              add(
                'rail_depth_exceeded',
                Msg.mountDepthExceeded,
                layoutId: l.id,
                railId: rail.id,
              );
            }
          }
          if (!fitsInside(l.usableArea, rail.bounds)) {
            add(
              'rail_outside_surface',
              Msg.railOutside(rail.name),
              layoutId: l.id,
              railId: rail.id,
            );
          }
          profiles.add(rail.bounds);
        }
        if (rail.materialComponentId case final stock?) {
          if (resolver.components[stock]?.canBeRailStock != true) {
            add(
              'invalid_rail_material',
              Msg.railStockInvalid,
              railId: rail.id,
              componentId: stock,
              layoutId: l.id,
            );
          }
        } else {
          add(
            'missing_rail_material',
            Msg.railStockMissing(rail.name),
            layoutId: l.id,
            warning: true,
            railId: rail.id,
          );
        }
      }
      yield* _checkRails(profiles, l.id);

      final boxes = <_MountedBox>[];
      final blocked = <String>{};
      for (final (i, p) in l.placements.indexed) {
        if (i % 128 == 0) yield null;
        id(p.id);
        final c = resolver.components[p.componentId];
        if (c == null ||
            c.kind != ComponentKind.physical ||
            c.usage != ComponentUsage.installed ||
            supports.contains(c.id)) {
          add(
            'invalid_placement',
            Msg.placementMustReferenceAnInstalledPhysicalComponent,
            layoutId: l.id,
            componentId: p.componentId,
          );
        }
        if (!placed.add(p.componentId)) {
          add(
            'duplicate_placement',
            Msg.aPhysicalComponentMayBePlacedOnly,
            layoutId: l.id,
            componentId: p.componentId,
          );
        }
        if (!point(p.centerMm) || !rotation(p.rotation)) {
          add(
            'invalid_geometry',
            Msg.placementRequiresMmCoordinatesAndAQuarter,
            layoutId: l.id,
          );
          continue;
        }
        final rules = p.requirements;
        if (!rules.valid) {
          add(
            'invalid_mounting_requirements',
            !rules.validHeight
                ? Msg.cabinetHeightInvalid
                : !rules.validType
                ? Msg.railTypeInvalid
                : Msg.mountingNeedsInvalid,
            layoutId: l.id,
            componentId: p.componentId,
          );
          continue;
        }
        final box = resolver.mountingBounds(p);
        if (box == null) {
          add(
            'missing_mounting_dimensions',
            Msg.aPlacedComponentRequiresWidthAndHeight,
            componentId: p.componentId,
          );
          continue;
        }
        void warn(String code, CoreText msg) => add(
          code,
          msg,
          warning: true,
          componentId: p.componentId,
          layoutId: l.id,
        );
        final envelope = p.clearanceMm.expand(box);
        final rail = analysis.rails[p.railId];
        if (analysis.obstructed(envelope, rail)) {
          add(
            'restricted_mounting_zone',
            Msg.cabinetZoneBlocked,
            layoutId: l.id,
            componentId: p.componentId,
          );
        }
        if (rules.requiresHeight) {
          final h = l.heightAboveFloor(p.centerMm);
          if (h == null) {
            warn('unknown_mounting_height', Msg.cabinetFloorUnknown);
          } else if (rules.minHeightMm != null &&
                  h < rules.minHeightMm! - mountingTolerance ||
              rules.maxHeightMm != null &&
                  h > rules.maxHeightMm! + mountingTolerance) {
            add(
              'mounting_height_exceeded',
              Msg.cabinetHeightExceeded,
              layoutId: l.id,
              componentId: p.componentId,
            );
          }
        }
        boxes.add((item: p, box: box, envelope: envelope));
        if (p.railId == null && rules.railType != null) {
          warn('unknown_rail_type', Msg.railRequired);
        }
        if (p.railId != null && rail == null) {
          add(
            'missing_rail',
            Msg.railNotOnSurface,
            railId: p.railId,
            componentId: p.componentId,
            layoutId: l.id,
          );
        }
        if (rail != null) {
          if (!rules.accepts(rail)) {
            if (rail.profileType == null) {
              warn('unknown_rail_type', Msg.railTypeUnspecified);
            } else {
              add(
                'rail_type_mismatch',
                Msg.railTypeMismatch,
                layoutId: l.id,
                railId: rail.id,
                componentId: p.componentId,
              );
            }
          }
          final axis =
              rail.vertical
                  ? (p.centerMm.x - rail.startMm.x)
                  : (p.centerMm.y - rail.startMm.y);
          if (axis.abs() > mountingTolerance) {
            add(
              'off_rail_axis',
              Msg.railPositionInvalid,
              railId: p.railId,
              componentId: p.componentId,
              layoutId: l.id,
            );
          } else if (!analysis.seated(p, rail, envelope)) {
            blocked.add(p.componentId);
          }
        }
        if (!fitsInside(surface, box)) {
          warn(
            'placement_outside_surface',
            Msg.componentOutlineExceedsTheMountingSurface,
          );
        }
        if (!fitsInside(l.usableArea, envelope) &&
            (rail != null || !l.marginsMm.isEmpty || !p.clearanceMm.isEmpty)) {
          blocked.add(p.componentId);
        }
        if (l.usableDepthMm case final depth?) {
          final total = analysis.depthFor(p, rail);
          if (!total.complete) {
            warn('unknown_mounting_depth', Msg.mountDepthMissing);
          }
          if (total.minimumMm > depth + mountingTolerance) {
            if (rail == null) {
              warn('mounting_depth_exceeded', Msg.mountDepthExceeded);
            } else {
              blocked.add(p.componentId);
            }
          }
        }
        final y = p.centerMm.y;
        if (resolver.mountingEntry(p) == CableEntry.unknown) {
          warn('unknown_cable_entry', Msg.mountEntryUnknown);
        } else if (rules.entry == CableEntry.top &&
                y > l.heightMm / 2 + mountingTolerance ||
            rules.entry == CableEntry.bottom &&
                y < l.heightMm / 2 - mountingTolerance) {
          warn('distant_cable_entry', Msg.mountEntryDistance);
        }
      }
      if (!_distance(l.wiring.reserveMm) || !positive(l.wiring.loopMm)) {
        add('invalid_cabinet_wiring', Msg.wiringInvalid, layoutId: l.id);
      }
      yield* checkMechanics(l, boxes, railCuts, otherStock);
      yield* _checkNeighbours(l, boxes, blocked);
    }
    for (final cut in CabinetAnalysis.ductLengths(project).entries) {
      final installed = resolver.components[cut.key]?.quantity.baseUnits;
      if (RailStockStatus.compare(cut.value, installed) !=
          RailStockStatus.exact) {
        add(
          'duct_stock_mismatch',
          Msg.ductStockMismatch(cut.value),
          componentId: cut.key,
          warning: true,
        );
      }
    }
    for (final cut in bars.entries) {
      final stock = resolver.components[cut.key];
      if (stock == null || !stock.canBeRailStock) continue;
      final installed = stock.quantity.baseUnits;
      if (installed == null) {
        add(
          'unknown_busbar_stock',
          Msg.barStockUnknown,
          componentId: cut.key,
          warning: true,
        );
      } else if (RailStockStatus.compare(cut.value, installed) !=
          RailStockStatus.exact) {
        add(
          'busbar_stock_mismatch',
          Msg.barStockMismatch(cut.value, installed),
          componentId: cut.key,
          warning: true,
        );
      }
    }
    for (final cut in railCuts.entries) {
      final stock = resolver.components[cut.key];
      if (stock == null || !stock.canBeRailStock) continue;
      final status = RailStockStatus.compare(
        cut.value,
        stock.quantity.baseUnits,
      );
      final code = switch (status) {
        RailStockStatus.unknown => 'unknown_rail_stock',
        RailStockStatus.insufficient => 'insufficient_rail_stock',
        RailStockStatus.excess => 'excess_rail_stock',
        _ => null,
      };
      if (code != null)
        add(
          code,
          RailStockStatus.message(cut.value, stock.quantity.baseUnits)!,
          componentId: stock.id,
          warning: true,
        );
    }
  }

  Iterable<void> _checkRails(List<RectUnits> profiles, String layoutId) sync* {
    if (profiles.length < 2) return;
    profiles.sort((a, b) => a.x.compareTo(b.x));
    yield null;
    final ends =
        profiles.toList()
          ..sort((a, b) => (a.x + a.width).compareTo(b.x + b.width));
    final active = SplayTreeMap<double, RectUnits>();
    var end = 0;
    for (final (i, box) in profiles.indexed) {
      if (i % 128 == 0) yield null;
      while (end < ends.length &&
          ends[end].x + ends[end].width <= box.x + mountingTolerance) {
        final old = ends[end++];
        if (identical(active[old.y], old)) active.remove(old.y);
        if (end % 128 == 0) yield null;
      }
      // Until the first overlap, active intervals are disjoint in Y.
      for (final key in [
        active.lastKeyBefore(box.y),
        box.y,
        active.firstKeyAfter(box.y),
      ]) {
        final other = key == null ? null : active[key];
        if (other != null && mountingOverlap(box, other)) {
          add('rail_overlap', Msg.railOverlap, layoutId: layoutId);
          return;
        }
      }
      if (box.width > mountingTolerance) active[box.y] = box;
    }
  }

  Iterable<void> _checkNeighbours(
    MountingLayout l,
    List<_MountedBox> boxes,
    Set<String> blocked,
  ) sync* {
    var overlap = false;
    final heated = <String>{};
    void heat(RectUnits source, _MountedBox b) {
      if (b.item.requirements.heatSensitive &&
          b.box.y + b.box.height <= source.y + mountingTolerance &&
          b.box.x < source.x + source.width - mountingTolerance &&
          source.x < b.box.x + b.box.width - mountingTolerance) {
        heated.add(b.item.componentId);
      }
    }

    var comparisons = 0;
    for (final bar in l.busbars) {
      if ((bar.lossWatts ?? 0) <= 0) continue;
      final source = bar.bounds;
      for (final body in boxes) {
        if (++comparisons % 2048 == 0) yield null;
        heat(source, body);
      }
    }
    boxes.sort((a, b) => a.envelope.x.compareTo(b.envelope.x));
    for (final (i, a) in boxes.indexed) {
      for (var j = i + 1; j < boxes.length; j++) {
        if (++comparisons % 2048 == 0) yield null;
        final b = boxes[j];
        if (b.envelope.x >= a.envelope.x + a.envelope.width - mountingTolerance)
          break;
        if ((a.item.requirements.lossWatts ?? 0) > 0) heat(a.box, b);
        if ((b.item.requirements.lossWatts ?? 0) > 0) heat(b.box, a);
        if (mountingOverlap(a.box, b.box)) {
          overlap = true;
          if (a.item.railId != null) blocked.add(a.item.componentId);
          if (b.item.railId != null) blocked.add(b.item.componentId);
        } else if (mountingOverlap(a.box, b.envelope) ||
            mountingOverlap(b.box, a.envelope)) {
          blocked.add(a.item.componentId);
          blocked.add(b.item.componentId);
        }
      }
    }
    if (overlap)
      add(
        'mounting_overlap',
        Msg.componentOutlinesOverlapOnThisSurface,
        warning: true,
        layoutId: l.id,
      );
    for (final p in l.placements) {
      final id = p.componentId;
      if (blocked.contains(id)) {
        final free = p.railId == null;
        add(
          free ? 'mounting_clearance' : 'no_rail_space',
          free ? Msg.mountingGapConflict : Msg.railSpaceInsufficient,
          componentId: id,
          layoutId: l.id,
          railId: p.railId,
          warning: free,
        );
      }
      if (heated.contains(id)) {
        add(
          'mounting_rising_heat',
          Msg.mountHeatRises,
          componentId: id,
          layoutId: l.id,
          warning: true,
        );
      }
    }
  }
}
