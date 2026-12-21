// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'assistant_actions.dart';
import 'autoconnect.dart';
import 'cable_assignments.dart';
import 'commands.dart';
import 'model.dart';
import 'resolver.dart';
import 'routing.dart';
import 'schematic_selection.dart';
import 'sheet_routing.dart';
import 'wire_insertion.dart';

class ActionPlacement {
  const ActionPlacement();

  List<EcadCommand> place(
    EcadProject project,
    Sheet sheet,
    Sheet source,
    Vec2? position,
    Vec2? cursor,
  ) {
    final occupied = _areas(sheet).toList();
    if (position != null) {
      for (final body in SheetRouting(source).bodies.values) {
        if (_advance(occupied, body, position) > 0) {
          throw const EcadException(Msg.occupied, code: 'symbol_overlap');
        }
      }
      return insertSchematicObjects(source, position);
    }
    final offset = _freeOffset(
      project,
      sheet,
      source,
      occupied,
      cursor: cursor,
    );
    if (offset == null) {
      throw const EcadException(
        Msg.insufficientSpaceToPasteWhilePreservingConnections,
        code: 'no_space',
      );
    }
    return insertSchematicObjects(source, offset);
  }

  ({InsertIntoWire command, Sheet sheet}) insertIntoWire(
    ProjectResolver resolver,
    Sheet sheet,
    Device device,
    WireEndpoint from,
    WireEndpoint to,
    Vec2? position,
  ) {
    final insertion = WireInsertion(sheet);
    final wire = insertion.between(from, to);
    final bounds = _content(resolver.project, sheet);
    final occupied = _areas(sheet, except: wire.id).toList();
    for (final candidate in insertion.placements(
      wire,
      device,
      at: position,
      bounds: bounds,
    )) {
      final box = WireRouter.body(candidate);
      if (box.left < bounds.left ||
          box.right > bounds.right ||
          box.top < bounds.top ||
          box.bottom > bounds.bottom ||
          _advance(occupied, box, Vec2.zero) > 0) {
        if (position != null) {
          throw const EcadException(
            Msg.occupied,
            code: 'wire_insertion_occupied',
          );
        }
        continue;
      }
      final command = InsertIntoWire(
        sheet.id,
        from: from,
        to: to,
        device: candidate,
      );
      try {
        return (command: command, sheet: insertion.apply(command).sheet);
      } on EcadException catch (error) {
        if (position != null ||
            !{'wire_insertion_occupied', 'no_route'}.contains(error.code))
          rethrow;
      }
    }
    throw const EcadException(Msg.clearSegment, code: 'invalid_wire_insertion');
  }

  List<EcadCommand> duplicate(
    EcadProject project,
    Sheet sheet,
    Set<String> ids,
  ) {
    final selection = SchematicSelection.capture(project, sheet, ids);
    final source = selection.sheet;
    if (source.devices.length +
            selection.data.components.length +
            source.wires.length >
        AssistantActions.maxCommands) {
      throw EcadException(
        Msg.copiesExceedTheLimitOfChangesReduce(AssistantActions.maxCommands),
        code: 'limit_exceeded',
      );
    }
    final copy = selection.prepareCopy(project, sheet, sameDocument: true);
    final xs = source.devices.map((d) => d.position.x);
    final incoming = copy.preview.pages.single;
    final delta = _freeOffset(
      project,
      sheet,
      incoming,
      _areas(sheet).toList(),
      rightOf: xs.reduce(math.max) - xs.reduce(math.min) + 160,
    );
    if (delta == null) {
      throw const EcadException(Msg.noFreeSpaceToTheRightOf, code: 'no_space');
    }
    final placed = shiftSchematicObjects(incoming, delta);
    final wires = CopiedCableWires(incoming, copy.dependencies);
    return [
      ...wires.commandsOn(
        () =>
            SchematicSelection.withIncoming(
              copy.destination,
              placed,
            ).sheetById(sheet.id)!,
      ),
      ...insertSchematicObjects(placed, Vec2.zero, copy: true),
    ];
  }
}

RouteBox _content(EcadProject project, Sheet sheet) {
  final frame = layoutFrameGeometry(
    sheet.paperSizeMm,
    resolveSheetFrame(project, sheet),
  );
  final area = frameContentUnits(sheet, frame);
  return RouteBox(area.x, area.y, area.x + area.width, area.y + area.height);
}

Iterable<RouteBox> _areas(Sheet sheet, {String? except}) sync* {
  final routing = SheetRouting(sheet);
  yield* routing.bodies.values;
  for (final path in [
    for (final corner in sheet.corners) ...corner.paths,
    for (final wire in AutoConnect.wires(sheet))
      if (wire.id != except) routing.route(wire).points,
  ]) {
    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      yield RouteBox(
        math.min(a.x, b.x) - 1,
        math.min(a.y, b.y) - 1,
        math.max(a.x, b.x) + 1,
        math.max(a.y, b.y) + 1,
      );
    }
  }
}

double _advance(List<RouteBox> occupied, RouteBox box, Vec2 delta) {
  var shift = 0.0;
  const e = AutoConnect.tolerance;
  for (final hit in occupied) {
    if (box.top + delta.y < hit.bottom - e &&
        box.bottom + delta.y > hit.top + e &&
        box.left + delta.x < hit.right - e &&
        box.right + delta.x > hit.left + e) {
      shift = math.max(shift, hit.right - (box.left + delta.x));
    }
  }
  return (shift / 10).ceil() * 10.0;
}

Vec2? _freeOffset(
  EcadProject project,
  Sheet sheet,
  Sheet source,
  List<RouteBox> occupied, {
  Vec2? cursor,
  double? rightOf,
}) {
  final paper = _content(project, sheet);
  final areas = _areas(source).toList();
  final bounds = areas.reduce(
    (a, b) => RouteBox(
      math.min(a.left, b.left),
      math.min(a.top, b.top),
      math.max(a.right, b.right),
      math.max(a.bottom, b.bottom),
    ),
  );
  final box = RouteBox(
    bounds.left - 6,
    bounds.top - 6,
    bounds.right + 6,
    bounds.bottom + 6,
  );
  final left = rightOf ?? ((paper.left - box.left) / 10).ceil() * 10.0;
  final top =
      rightOf == null ? ((paper.top - box.top) / 10).ceil() * 10.0 : 0.0;
  final right =
      rightOf == null
          ? paper.right - box.right
          : occupied.fold(
            left,
            (x, area) => math.max(x, area.right - box.left + 10),
          );
  final bottom =
      rightOf == null
          ? paper.bottom - box.bottom
          : math.max(0.0, paper.bottom - box.bottom);
  final connections = SchematicConnections(sheet, source);
  double advance(Vec2 offset) {
    var dx = 0.0;
    for (final area in areas) {
      dx = math.max(dx, _advance(occupied, area, offset));
    }
    if (dx > 0) return dx;
    return connections.allowsOffset(offset) ? 0 : 10;
  }

  if (cursor != null &&
      cursor.x >= left &&
      cursor.x <= right &&
      cursor.y >= top &&
      cursor.y <= bottom &&
      advance(cursor) == 0)
    return cursor;
  for (var y = top; y <= bottom; y += 10) {
    var x = left;
    while (x <= right) {
      final offset = Vec2(x, y);
      final dx = advance(offset);
      if (dx == 0) return offset;
      x += dx;
    }
  }
  return null;
}
