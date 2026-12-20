// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:math' as math;
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;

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
  Vec2 position,
) {
  final prefix = SymbolCatalog.definitionFor(kind).prefix;
  final designation = nextLocalDesignation(project, sheet.structure, prefix);
  final seed = createBuiltinComponent(
    componentId: newId('component'),
    deviceId: newId('device'),
    kind: kind,
    designation: designation,
    position: position,
  );
  return (
    component: seed.component.copyWith(
      designation: null,
      reference: ComponentReference(
        context: sheet.structure,
        localDesignation: designation,
      ),
    ),
    device: seed.device,
  );
}

String get noSpaceMessage =>
    l10n.insufficientSpaceToPasteWhilePreservingConnections;

List<EcadCommand> insertSchematicObjects(Sheet source, Vec2 delta) => [
  for (final d in source.devices)
    AddDevice(source.id, d.copyWith(position: d.position + delta)),
  for (final m in source.continuations)
    AddContinuationMarker(source.id, m.copyWith(position: m.position + delta)),
  for (final c in source.corners)
    AddConnectionCorner(source.id, c.copyWith(position: c.position + delta)),
  if (source.graphics.isNotEmpty)
    AddGraphics(source.id, [
      for (final g in source.graphics) g.copyWith(position: g.position + delta),
    ]),
  for (final w in source.wires)
    AddWire(
      source.id,
      w.copyWith(
        waypoints: w.waypoints.map((p) => p + delta).toList(),
        fromLeadLimit: w.fromLeadLimit,
        toLeadLimit: w.toLeadLimit,
      ),
    ),
];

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
    if (layout.terminals.containsKey(id)) {
      yield (
        id: id,
        part: _Part.spacing,
        rect: Rect.fromCenter(
          center: entry.value.first.center,
          width: 80,
          height: 40,
        ),
      );
    }
  }
  for (final route in layout.routes.entries) {
    for (final rect in strokeAreas(route.value)) {
      yield (id: route.key.id, part: _Part.route, rect: rect);
    }
  }
}

bool fitsDrawingArea(
  EcadProject project,
  Sheet target,
  EcadProject preview,
  Vec2 delta,
) {
  final area = schematicContent(
    project,
    target,
  ).shift(Offset(-delta.x, -delta.y));
  final source = preview.pages.single;
  final layout = SchematicLayout(ProjectResolver(preview), source);
  bool fits(Rect rect) =>
      rect.left >= area.left &&
      rect.right <= area.right &&
      rect.top >= area.top &&
      rect.bottom <= area.bottom;
  return _areas(
        layout,
      ).where((a) => a.part != _Part.spacing).every((a) => fits(a.rect)) &&
      source.graphics.every((g) => fits(DrawingVisual(g).inkBounds));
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
    for (final area in _areas(layout)) {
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

  bool blocksPaste(SchematicOccupancy source, Offset offset) {
    for (final entry in source.layout.bodies.entries) {
      for (final body in entry.value) {
        if (_blocksBody(body.shift(offset))) return true;
      }
    }
    return false;
  }

  bool blocksMove(Map<String, Vec2> positions, {Wire? into}) {
    final moving = positions.keys.toSet();
    for (final entry in positions.entries) {
      final id = entry.key;
      final origin = _origins[id];
      if (origin == null) continue;
      final delta = entry.value - origin;
      for (final rect in layout.bodies[id]!) {
        if (_blocksBody(
          rect.translate(delta.x, delta.y),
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
    final areas = _areas(incoming).map((a) => a.rect).toList();
    final box = areas.reduce((a, b) => a.expandToInclude(b)).inflate(6);
    final firstX = ((paper.left - box.left) / 10).ceil() * 10.0;
    final firstY = ((paper.top - box.top) / 10).ceil() * 10.0;
    return _firstFree(
      incoming,
      areas,
      Rect.fromLTRB(
        firstX,
        firstY,
        paper.right - box.right,
        paper.bottom - box.bottom,
      ),
      (delta) => insertSchematicObjects(source, delta),
      cursor: cursor?.snapped(10),
    );
  }

  Vec2 freeOffsetToRight(
    EcadProject preview,
    double start,
    List<EcadCommand> Function(Vec2) commands,
  ) {
    final incoming = SchematicLayout(
      ProjectResolver(preview),
      preview.pages.single,
    );
    final areas =
        _areas(
          incoming,
        ).where((a) => a.part != _Part.spacing).map((a) => a.rect).toList();
    final paper = schematicContent(resolver.project, sheet);
    final box = areas.reduce((a, b) => a.expandToInclude(b));
    final right = _areas(
      layout,
    ).fold(start + box.left, (x, area) => math.max(x, area.rect.right));
    final offset = _firstFree(
      incoming,
      areas,
      Rect.fromLTRB(
        start,
        math.min(0, paper.top - box.top),
        right - box.left + 10,
        math.max(0, paper.bottom - box.bottom),
      ),
      commands,
    );
    if (offset == null) {
      throw LocalizedFormatException(() => l10n.noFreeSpaceToTheRightOf);
    }
    return offset;
  }

  Vec2? _firstFree(
    SchematicLayout incoming,
    List<Rect> areas,
    Rect offsets,
    List<EcadCommand> Function(Vec2) commands, {
    Vec2? cursor,
  }) {
    (String, WireEndpoint, WireEndpoint) connection(Wire w) => (
      w.id,
      w.from,
      w.to,
    );
    final expected = {
      ...layout.routes.keys.map(connection),
      ...incoming.routes.keys.map(connection),
    };
    double advance(Vec2 delta) {
      var dx = 0.0;
      for (final area in areas) {
        final moved = area.translate(delta.x, delta.y);
        for (final hit in _hits(moved)) {
          dx = math.max(dx, hit.rect.right - moved.left);
        }
      }
      if (dx > 0) return (dx / 10).ceil() * 10;
      // Only this sheet can gain or lose automatic wires as the offset changes.
      final added = commands(delta);
      final candidate = sheet.copyWith(
        devices: [
          ...sheet.devices,
          ...added.whereType<AddDevice>().map((c) => c.device),
        ],
        continuations: [
          ...sheet.continuations,
          ...added.whereType<AddContinuationMarker>().map((c) => c.marker),
        ],
        corners: [
          ...sheet.corners,
          ...added.whereType<AddConnectionCorner>().map((c) => c.corner),
        ],
        wires: [
          ...sheet.wires,
          ...added.whereType<AddWire>().map((c) => c.wire),
        ],
      );
      final wires = AutoConnect.wires(candidate).map(connection).toSet();
      return setEquals(wires, expected) ? 0 : 10;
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
    // Wire edits leave all body bounds intact, even when labels move.
    if (previous != null &&
        listEquals(previous.devices, sheet.devices) &&
        listEquals(previous.continuations, sheet.continuations) &&
        listEquals(previous.corners, sheet.corners)) {
      continue;
    }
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
