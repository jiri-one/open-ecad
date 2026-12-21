// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:math' as math;
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../editor/drawing_graphics.dart';
import '../editor/spatial_index.dart';
import 'schematic_annotations.dart';

String get occupiedMessage => Msg.occupied.render();

Rect placementBounds(DeviceKind kind, Vec2 center) {
  final definition = SymbolCatalog.definitionFor(kind);
  const pitch = 2 * TerminalSymbolGeometry.defaultPortDistance;
  return Rect.fromCenter(
    center: Offset(center.x, center.y),
    width: kind == DeviceKind.terminal ? pitch : definition.width,
    height: kind == DeviceKind.terminal ? pitch : definition.height,
  );
}

({Component component, Device device}) nextSchematicDevice(
  EcadProject project,
  Sheet sheet,
  DeviceKind kind,
  Vec2 position, {
  CustomSymbol? snapshot,
}) {
  final prefix = project.designationProfile.prefix(
    kind.function,
    SymbolCatalog.definitionFor(kind).prefix,
  );
  final designation = nextLocalDesignation(project, sheet.structure, prefix);
  final seed = createBuiltinComponent(
    componentId: newId('component'),
    deviceId: newId('device'),
    kind: kind,
    designation: designation,
    snapshot: snapshot,
    position: position,
  );
  return (
    component: seed.component.copyWith(
      designation: null,
      reference: ComponentReference(
        context: sheet.structure,
        manual: const [],
        localDesignation: designation,
      ),
    ),
    device: seed.device,
  );
}

String get noSpaceMessage =>
    l10n.insufficientSpaceToPasteWhilePreservingConnections;

enum _Part { body, label, flexibleLabel, spacing, route }

typedef _Area = ({String id, _Part part, Rect rect});

Iterable<_Area> _areas(SchematicLayout layout) sync* {
  for (final entry in layout.bodies.entries) {
    final id = entry.key;
    for (final rect in entry.value) {
      yield (id: id, part: _Part.body, rect: rect);
    }
    final flexible =
        layout.markerLabels.containsKey(id) || layout.terminals.containsKey(id);
    for (final rect in layout.texts(id)) {
      yield (
        id: id,
        part: flexible ? _Part.flexibleLabel : _Part.label,
        rect: rect,
      );
    }
  }
  for (final route in layout.routes.entries) {
    for (final rect in strokeAreas(route.value)) {
      yield (id: route.key.id, part: _Part.route, rect: rect);
    }
  }
}

Iterable<_Area> _placementAreas(Sheet sheet, SchematicLayout layout) sync* {
  yield* _areas(layout);
  for (final device in sheet.devices) {
    if (device.kind != DeviceKind.terminal) continue;
    yield (
      id: device.id,
      part: _Part.spacing,
      rect: Rect.fromCenter(
        center: Offset(device.position.x, device.position.y),
        width: 80,
        height: 40,
      ),
    );
  }
}

class SchematicPastePreview {
  SchematicPastePreview(
    EcadProject destination,
    this.incoming, {
    required this.wiringAllowed,
  }) : project = SchematicSelection.withIncoming(destination, incoming);

  final Sheet incoming;
  final EcadProject project;
  final bool wiringAllowed;
  late final sheet = project.sheetById(incoming.id)!;
  // An obstructed automatic wire has no intersection for its core label.
  late final layout =
      !wiringAllowed && sheet.graphics.any((g) => g.cableId != null)
          ? SchematicLayout.symbols(ProjectResolver(project), sheet)
          : SchematicLayout(ProjectResolver(project), sheet);
  late final ids = {
    for (final d in incoming.devices) d.id,
    for (final m in incoming.continuations) m.id,
    for (final c in incoming.corners) c.id,
  };

  bool includesWire(Wire wire) =>
      ids.contains(wire.from.ownerId) && ids.contains(wire.to.ownerId);

  bool get fitsDrawingArea {
    final area = schematicContent(project, sheet);
    final printed = {
      ...ids,
      for (final w in layout.routes.keys)
        if (includesWire(w)) w.id,
    };
    bool fits(Rect rect) =>
        rect.left >= area.left &&
        rect.right <= area.right &&
        rect.top >= area.top &&
        rect.bottom <= area.bottom;
    return _areas(
          layout,
        ).where((a) => printed.contains(a.id)).every((a) => fits(a.rect)) &&
        incoming.graphics.every((g) {
          final visible = sheet.drawingLayer(g.layerId)?.resolve(g) ?? g;
          final visual = DrawingVisual(visible);
          final inside = fits(visual.inkBounds);
          visual.dispose();
          return inside;
        });
  }
}

class SchematicOccupancy {
  SchematicOccupancy(this.sheet, ProjectResolver? resolver)
    : resolver =
          resolver ??
          ProjectResolver(EcadProject(id: 'preview', name: '', pages: [sheet]));

  final Sheet sheet;
  final ProjectResolver resolver;
  late final layout = SchematicLayout(resolver, sheet);
  late final _index = _buildIndex();
  late final _origins = {
    for (final d in sheet.devices) d.id: d.position,
    for (final m in sheet.continuations) m.id: m.position,
    for (final c in sheet.corners) c.id: c.position,
  };
  late final _corners = sheet.corners.map((c) => c.id).toSet();
  late final _wires = {for (final w in layout.routes.keys) w.id: w};

  SpatialIndex<_Area> _buildIndex() {
    final index = SpatialIndex<_Area>();
    for (final area in _placementAreas(sheet, layout)) {
      index.insert(area, area.rect);
    }
    return index;
  }

  Set<_Area> _hits(Rect area) =>
      _index.query(area.deflate(AutoConnect.tolerance));

  bool _blocksBody(
    Rect body, {
    Set<String> moving = const {},
    String? corner,
    (WireEndpoint, WireEndpoint)? insertion,
  }) {
    for (final hit in _hits(body)) {
      if (moving.contains(hit.id)) continue;
      if (hit.part == _Part.flexibleLabel || hit.part == _Part.spacing) {
        continue;
      }
      if (corner != null &&
          (_corners.contains(hit.id) || hit.part == _Part.route)) {
        continue;
      }
      if (hit.part == _Part.route) {
        final wire = _wires[hit.id]!;
        if (insertion != null && wire.joins(insertion.$1, insertion.$2)) {
          continue;
        }
        if (moving.contains(wire.from.ownerId) ||
            moving.contains(wire.to.ownerId)) {
          continue;
        }
      }
      return true;
    }
    return false;
  }

  bool blocksInsertion(Rect body, {Wire? into}) =>
      _blocksBody(body, insertion: into == null ? null : (into.from, into.to));

  ({InsertIntoWire command, Sheet sheet}) insertIntoWire(
    Device device,
    WireEndpoint from,
    WireEndpoint to, {
    Vec2? position,
  }) {
    final insertion = WireInsertion(sheet);
    final wire = insertion.between(from, to);
    final area = schematicContent(resolver.project, sheet);
    final bounds = RouteBox(area.left, area.top, area.right, area.bottom);
    for (final candidate in insertion.placements(
      wire,
      device,
      at: position,
      bounds: bounds,
    )) {
      final rect = symbolBounds(candidate);
      if (!area.contains(rect.topLeft) ||
          !area.contains(rect.bottomRight) ||
          blocksInsertion(rect, into: wire)) {
        if (position != null) {
          throw const EcadException(
            Msg.occupied,
            code: 'wire_insertion_occupied',
          );
        }
        continue;
      }
      final cut = InsertIntoWire(
        sheet.id,
        from: from,
        to: to,
        device: candidate,
      );
      try {
        return (command: cut, sheet: insertion.apply(cut).sheet);
      } on EcadException catch (error) {
        if (position != null ||
            !{'wire_insertion_occupied', 'no_route'}.contains(error.code)) {
          rethrow;
        }
      }
    }
    throw const EcadException(Msg.clearSegment, code: 'invalid_wire_insertion');
  }

  bool blocksPaste(SchematicPastePreview preview) =>
      !preview.wiringAllowed ||
      preview.ids.any(
        (id) => preview.layout.bodies[id]!.any((rect) => _blocksBody(rect)),
      );

  bool blocksMove(
    Map<String, Vec2> positions, {
    Wire? into,
    Map<String, List<Rect>>? rotated,
  }) {
    final moving = positions.keys.toSet();
    final selected = rotated == null ? null : SpatialIndex<String>();
    for (final entry in positions.entries) {
      final id = entry.key;
      final origin = _origins[id];
      if (origin == null) continue;
      final delta = entry.value - origin;
      for (final rect in rotated?[id] ?? layout.bodies[id]!) {
        final body = rect.translate(delta.x, delta.y);
        if (selected != null) {
          for (final other in selected.query(
            body.deflate(AutoConnect.tolerance),
          )) {
            if (other == id ||
                _corners.contains(id) && _corners.contains(other)) {
              continue;
            }
            if (layout.bodies[id]!.any(
              (a) => layout.bodies[other]!.any(a.overlaps),
            )) {
              continue;
            }
            return true;
          }
          selected.insert(id, body);
        }
        if (_blocksBody(
          body,
          moving: moving,
          corner: _corners.contains(id) ? id : null,
          insertion: into == null ? null : (into.from, into.to),
        )) {
          return true;
        }
      }
    }
    return false;
  }

  Vec2? freeOccurrencePosition(Device device) => freePosition(
    Sheet(
      id: sheet.id,
      number: sheet.number,
      name: sheet.name,
      devices: [device],
    ),
  );

  Vec2? freePosition(Sheet source, {Vec2? cursor}) {
    final paper = schematicContent(resolver.project, sheet);
    final incoming = SchematicLayout(resolver, source);
    final areas = _placementAreas(source, incoming).map((a) => a.rect).toList();
    final box = areas.reduce((a, b) => a.expandToInclude(b)).inflate(6);
    final firstX = ((paper.left - box.left) / 10).ceil() * 10.0;
    final firstY = ((paper.top - box.top) / 10).ceil() * 10.0;
    return _firstFree(
      source,
      areas,
      Rect.fromLTRB(
        firstX,
        firstY,
        paper.right - box.right,
        paper.bottom - box.bottom,
      ),
      cursor: cursor?.snapped(10),
    );
  }

  Vec2 freeOffsetToRight(EcadProject preview, double start) {
    final incoming = SchematicLayout(
      ProjectResolver(preview),
      preview.pages.single,
    );
    final areas = _areas(incoming).map((a) => a.rect).toList();
    final paper = schematicContent(resolver.project, sheet);
    final box = areas.reduce((a, b) => a.expandToInclude(b));
    final right = _placementAreas(
      sheet,
      layout,
    ).fold(start + box.left, (x, area) => math.max(x, area.rect.right));
    final offset = _firstFree(
      preview.pages.single,
      areas,
      Rect.fromLTRB(
        start,
        math.min(0, paper.top - box.top),
        right - box.left + 10,
        math.max(0, paper.bottom - box.bottom),
      ),
    );
    if (offset == null) {
      throw LocalizedFormatException(() => l10n.noFreeSpaceToTheRightOf);
    }
    return offset;
  }

  Vec2? _firstFree(
    Sheet incoming,
    List<Rect> areas,
    Rect offsets, {
    Vec2? cursor,
  }) {
    final connections = SchematicConnections(sheet, incoming);
    double advance(Vec2 delta) {
      var dx = 0.0;
      for (final area in areas) {
        final moved = area.translate(delta.x, delta.y);
        for (final hit in _hits(moved)) {
          dx = math.max(dx, hit.rect.right - moved.left);
        }
      }
      if (dx > 0) return (dx / 10).ceil() * 10;
      return connections.allowsOffset(delta) ? 0 : 10;
    }

    if (cursor != null &&
        cursor.x >= offsets.left &&
        cursor.x <= offsets.right &&
        cursor.y >= offsets.top &&
        cursor.y <= offsets.bottom &&
        advance(cursor) == 0) {
      return cursor;
    }
    for (final y in _nearestRows(offsets)) {
      var x = offsets.left;
      while (x <= offsets.right) {
        final point = Vec2(x, y);
        final dx = advance(point);
        if (dx == 0) return point;
        x += dx;
      }
    }
    return null;
  }

  Iterable<double> _nearestRows(Rect offsets) sync* {
    final end = math.max(offsets.bottom, -offsets.top);
    for (var y = math.max(0.0, offsets.top); y <= end; y += 10) {
      if (y <= offsets.bottom) yield y;
      if (y > 0 && -y >= offsets.top && -y <= offsets.bottom) yield -y;
    }
  }
}

void checkSchematicPlacement(
  EcadProject before,
  EcadProject after, [
  List<EcadCommand> commands = const [],
]) {
  if (commands.isNotEmpty && commands.every((c) => c is PropertyEdit)) {
    SchematicLayout.reuseForProperties(before, after, commands);
    return;
  }
  final insertions = <String, (WireEndpoint, WireEndpoint)>{};
  for (final move in commands.whereType<MoveIntoWire>()) {
    final target = move.target;
    insertions[target.deviceId] = (target.from, target.to);
  }
  for (final cut in commands.whereType<InsertIntoWire>()) {
    // A later cut may target one half of a wire split earlier in this batch.
    insertions[cut.device.id] =
        insertions[cut.from.ownerId] ??
        insertions[cut.to.ownerId] ??
        (cut.from, cut.to);
  }
  final original = ProjectResolver(before);
  late final current = ProjectResolver(after);
  for (final sheet in after.pages) {
    final previous = original.sheets[sheet.id];
    if (identical(previous, sheet)) continue;
    // Background validation returns fresh objects even for unchanged devices.
    if (previous != null && previous.sameSchematicBodies(sheet)) continue;
    final old =
        previous == null ? null : SchematicOccupancy(previous, original);
    final next = SchematicOccupancy(sheet, current);
    final changed = <String>{
      for (final entry in next.layout.bodies.entries)
        if (!listEquals(old?.layout.bodies[entry.key], entry.value)) entry.key,
    };
    if (changed.isEmpty) continue;
    final moving = {
      ...changed,
      ...?old?._origins.keys.where((id) => !next._origins.containsKey(id)),
    };
    for (final id in changed) {
      final corner = next._corners.contains(id);
      for (final rect in next.layout.bodies[id]!) {
        if (old != null &&
            old._blocksBody(
              rect,
              moving: moving,
              corner: corner ? id : null,
              insertion: insertions[id],
            )) {
          throw const EcadException(Msg.occupied, code: 'symbol_overlap');
        }
        for (final other in next._hits(rect)) {
          if (other.id == id || other.part != _Part.body) continue;
          if (corner && next._corners.contains(other.id)) continue;
          final prior = old?._origins[id], priorOther = old?._origins[other.id];
          if (prior != null &&
              priorOther != null &&
              next._origins[id]! - prior ==
                  next._origins[other.id]! - priorOther &&
              old!.layout.bodies[id]!.any(
                (a) => old.layout.bodies[other.id]!.any(a.overlaps),
              )) {
            continue;
          }
          throw const EcadException(Msg.occupied, code: 'symbol_overlap');
        }
      }
    }
  }
}
