// SPDX-License-Identifier: GPL-3.0-or-later
part of 'validation.dart';

typedef _MountedBox =
    ({MountingPlacement item, RectUnits box, RectUnits envelope});

extension _CabinetChecks on _Validation {
  bool _distance(double v) => v == 0 || positive(v);

  Iterable<void> validateMounting() sync* {
    final placed = <String>{};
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
        final size = resolver.dimensionsFor(c);
        if (size.width != null && l.widthMm > size.width! + mountingTolerance ||
            size.height != null &&
                l.heightMm > size.height! + mountingTolerance ||
            part == l.enclosureComponentId &&
                size.depth != null &&
                (l.usableDepthMm ?? 0) > size.depth! + mountingTolerance) {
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
      for (final rail in l.rails) {
        id(rail.id);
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
      profiles.sort((a, b) => a.x.compareTo(b.x));
      if (_railOverlap(profiles))
        add('rail_overlap', Msg.railOverlap, layoutId: l.id);

      final boxes = <_MountedBox>[];
      final blocked = <String>{};
      for (final (i, p) in l.placements.indexed) {
        if (i % 128 == 0) yield null;
        id(p.id);
        final c = resolver.components[p.componentId];
        if (c == null ||
            c.kind != ComponentKind.physical ||
            c.usage != ComponentUsage.installed ||
            c.id == l.surfaceComponentId ||
            c.id == l.enclosureComponentId) {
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
            Msg.mountingNeedsInvalid,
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
        boxes.add((item: p, box: box, envelope: envelope));
        final rail = analysis.rails[p.railId];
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
        if (!fitsInside(
          RectUnits(x: 0, y: 0, width: l.widthMm, height: l.heightMm),
          box,
        )) {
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
        if (rules.entry == CableEntry.unknown) {
          warn('unknown_cable_entry', Msg.mountEntryUnknown);
        } else if (rules.entry == CableEntry.top &&
                y > l.heightMm / 2 + mountingTolerance ||
            rules.entry == CableEntry.bottom &&
                y < l.heightMm / 2 - mountingTolerance) {
          warn('distant_cable_entry', Msg.mountEntryDistance);
        }
      }
      yield* _checkNeighbours(l, boxes, blocked);
    }
    for (final cut in CabinetAnalysis.cutLengths(project).entries) {
      final stock = resolver.components[cut.key];
      if (stock == null || !stock.canBeRailStock) continue;
      final mm = stock.quantity.baseUnits;
      if (mm == null) {
        add(
          'unknown_rail_stock',
          Msg.railStockUnknown,
          componentId: stock.id,
          warning: true,
        );
      } else if (mm + mountingTolerance < cut.value) {
        add(
          'insufficient_rail_stock',
          Msg.railStockShort,
          componentId: stock.id,
          warning: true,
        );
      }
    }
  }

  bool _railOverlap(List<RectUnits> profiles) {
    for (final (i, a) in profiles.indexed) {
      for (var j = i + 1; j < profiles.length; j++) {
        final b = profiles[j];
        if (b.x >= a.x + a.width - mountingTolerance) break;
        if (mountingOverlap(a, b)) return true;
      }
    }
    return false;
  }

  Iterable<void> _checkNeighbours(
    MountingLayout l,
    List<_MountedBox> boxes,
    Set<String> blocked,
  ) sync* {
    var overlap = false;
    final heated = <String>{};
    void heat(_MountedBox a, _MountedBox b) {
      if ((a.item.requirements.lossWatts ?? 0) > 0 &&
          b.item.requirements.heatSensitive &&
          b.box.y + b.box.height <= a.box.y + mountingTolerance &&
          b.box.x < a.box.x + a.box.width - mountingTolerance &&
          a.box.x < b.box.x + b.box.width - mountingTolerance) {
        heated.add(b.item.componentId);
      }
    }

    boxes.sort((a, b) => a.envelope.x.compareTo(b.envelope.x));
    var comparisons = 0;
    for (final (i, a) in boxes.indexed) {
      for (var j = i + 1; j < boxes.length; j++) {
        if (++comparisons % 2048 == 0) yield null;
        final b = boxes[j];
        if (b.envelope.x >= a.envelope.x + a.envelope.width - mountingTolerance)
          break;
        heat(a, b);
        heat(b, a);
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
