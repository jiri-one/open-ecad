// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';

import '../editor/spatial_index.dart';
import 'schematic_annotations.dart';

const occupiedMessage =
    'Místo je obsazené značkou nebo popisem. Zvolte volné místo.';

Rect placementBounds(DeviceKind kind, Vec2 center) {
  final definition = SymbolCatalog.definitionFor(kind);
  const pitch = 2 * TerminalSymbolGeometry.defaultPortDistance;
  return Rect.fromCenter(
    center: Offset(center.x, center.y),
    width: kind == DeviceKind.terminal ? pitch : definition.width,
    height: kind == DeviceKind.terminal ? pitch : definition.height,
  );
}

class SchematicOccupancy {
  SchematicOccupancy(this.sheet, this.resolver) {
    for (final device in sheet.devices) {
      final body = symbolBounds(device);
      _areas.insert((device.id, false), body);
      if (device.symbol is TerminalSymbolSpec) continue;
      final caption = _captions.forDevice(body, device, resolver);
      _areas.insert((device.id, true), caption);
    }
  }

  final _areas = SpatialIndex<(String, bool)>();
  final _captions = SchematicCaptions();
  final _previews = <DeviceKind, String>{};
  final Sheet sheet;
  final ProjectResolver? resolver;

  String _nextLabel(DeviceKind kind) => _previews.putIfAbsent(kind, () {
    final project = resolver?.project;
    if (project == null) return '';
    final prefix = SymbolCatalog.definitionFor(kind).prefix;
    return ComponentReference(
      context: sheet.structure,
      localDesignation: nextLocalDesignation(project, sheet.structure, prefix),
    ).full;
  });

  // Neighbouring terminals may share an edge after a quarter turn.
  bool _occupied(Rect area, [String? except]) =>
      _areas.query(area.deflate(1e-6)).any((key) => key.$1 != except);

  bool blocksInsertion(DeviceKind kind, Rect body) =>
      _occupied(body) ||
      (kind != DeviceKind.terminal &&
          _occupied(_captions.bounds(body, kind, '', _nextLabel(kind))));

  bool overlaps(Device device) {
    final body = symbolBounds(device);
    if (_occupied(body, device.id)) return true;
    if (device.symbol is TerminalSymbolSpec) return false;
    return _occupied(_captions.forDevice(body, device, resolver), device.id);
  }
}

void checkSchematicPlacement(EcadProject before, EcadProject after) {
  final original = {for (final sheet in before.pages) sheet.id: sheet};
  late final resolver = ProjectResolver(after);
  for (final sheet in after.pages) {
    final previous = original[sheet.id];
    if (identical(sheet, previous) || sheet.devices.length < 2) continue;
    final old = {
      for (final d in previous?.devices ?? const <Device>[]) d.id: d,
    };
    late final occupied = SchematicOccupancy(sheet, resolver);
    for (final device in sheet.devices) {
      final prior = old[device.id];
      // Existing drawings with overlaps must remain editable.
      if (prior != null &&
          (identical(prior, device) ||
              symbolBounds(prior) == symbolBounds(device))) {
        continue;
      }
      if (occupied.overlaps(device)) {
        throw const EcadException(occupiedMessage, code: 'symbol_overlap');
      }
    }
  }
}
