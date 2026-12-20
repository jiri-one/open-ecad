// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'corner_wiring.dart';
import 'model.dart';
import 'routing.dart';
import 'sheet_routing.dart';

Sheet moveSchematicSelection(Sheet sheet, Map<String, Vec2> positions) {
  final devices = {for (final d in sheet.devices) d.id: d};
  final markers = {for (final m in sheet.continuations) m.id: m};
  final corners = {for (final c in sheet.corners) c.id: c};
  final movedDevices = {...devices};
  final movedMarkers = {...markers};
  final movedCorners = {...corners};
  var moveGraphics = false;
  for (final MapEntry(key: id, value: position) in positions.entries) {
    if (devices[id] case final d?) {
      movedDevices[id] = d.copyWith(position: position);
    } else if (markers[id] case final m?) {
      movedMarkers[id] = m.copyWith(position: position);
    } else if (corners[id] case final c?) {
      movedCorners[id] = c.copyWith(position: position);
    } else {
      moveGraphics = true;
    }
  }
  return sheet.copyWith(
    devices: movedDevices.values.toList(),
    continuations: movedMarkers.values.toList(),
    corners: movedCorners.values.toList(),
    graphics:
        moveGraphics
            ? [
              for (final g in sheet.graphics)
                if (positions[g.id] case final position?)
                  g.copyWith(position: position)
                else
                  g,
            ]
            : null,
    wires: [
      for (final wire in sheet.wires)
        if (positions.containsKey(wire.from.ownerId) ||
            positions.containsKey(wire.to.ownerId))
          WireRouter.follow(
            wire,
            devices,
            movedDevices,
            beforeMarkers: markers,
            afterMarkers: movedMarkers,
            beforeCorners: corners,
            afterCorners: movedCorners,
          )
        else
          wire,
    ],
  );
}

class MovePreview {
  MovePreview(Sheet sheet, Map<String, Vec2> positions) {
    var candidate = moveSchematicSelection(sheet, positions);
    final preview = RoutingPreview();
    final moved = positions.keys.toSet();
    EcadException? error;
    if (sheet.corners.isNotEmpty) {
      try {
        candidate = applyCornerChanges(
          sheet,
          candidate,
          (id) => '@preview:$id',
          [],
          previewMoves: moved,
        );
      } on EcadException catch (e) {
        error = e;
      }
    }
    problem = error;
    final before = {for (final w in AutoConnect.wires(sheet)) w.id: w};
    final after = {for (final w in AutoConnect.wires(candidate)) w.id: w};
    // A cut may reuse the ID of the old wire for a different pair of ends.
    Set<Wire> difference(Map<String, Wire> a, Map<String, Wire> b) => {
      for (final w in a.values)
        if (b[w.id]?.joins(w.from, w.to) != true) w,
    };
    removed = difference(before, after);
    added = difference(after, before);
    final routing = SheetRouting.forMove(
      sheet,
      candidate,
      moved,
      preview: preview,
    );
    routes = {for (final wire in after.values) wire: routing.route(wire)};
    reused = routing.reused;
    unverified = preview.unverified;
  }

  late final Set<Wire> removed, added;
  late final Set<String> reused;
  late final Map<Wire, WireRoute> routes;
  late final bool unverified;
  late final EcadException? problem;
}
