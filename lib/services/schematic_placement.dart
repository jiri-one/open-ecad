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

Iterable<Rect> placementAreas(
  Device device,
  ProjectResolver? resolver,
  SchematicCaptions captions,
) sync* {
  final body = symbolBounds(device);
  yield body;
  if (device.symbol is TerminalSymbolSpec) return;
  final ports =
      resolver == null
          ? const <PortAnnotation>[]
          : layoutPortAnnotations(resolver, device);
  yield captions.forDevice(body, device, resolver, ports);
  if (resolver != null && resolver.components.containsKey(device.componentId)) {
    yield* exportCaptionBounds(resolver, device, body, ports);
  }
}

class SchematicOccupancy {
  SchematicOccupancy(this.sheet, this.resolver) {
    for (final device in sheet.devices) {
      final areas = placementAreas(device, resolver, _captions).toList();
      _devices[device.id] = areas;
      for (final area in areas) {
        _index.insert((device.id, area), area);
      }
    }
  }

  final Sheet sheet;
  final ProjectResolver? resolver;
  final _index = SpatialIndex<(String, Rect)>();
  final _devices = <String, List<Rect>>{};
  final _captions = SchematicCaptions();
  final _previews = <DeviceKind, List<Rect>>{};

  List<Rect> _preview(DeviceKind kind) {
    final body = placementBounds(kind, Vec2.zero);
    if (kind == DeviceKind.terminal || definitionFor(kind).isLogical) {
      return [body];
    }
    final project = resolver?.project;
    if (project == null) return [body, _captions.bounds(body, kind, '', '')];
    final seed = nextSchematicDevice(project, sheet, kind, Vec2.zero);
    final preview = EcadProject(
      id: 'preview',
      name: '',
      pages: const [],
      components: [seed.component],
    );
    return placementAreas(
      seed.device,
      ProjectResolver(preview),
      _captions,
    ).toList();
  }

  // Neighbouring terminals may share an edge after a quarter turn.
  Set<(String, Rect)> _hits(Rect area) => _index.query(area.deflate(1e-6));

  bool _blocks(
    Iterable<Rect> areas,
    Offset offset, {
    bool Function(String)? ignore,
  }) {
    for (final area in areas) {
      for (final (id, _) in _hits(area.shift(offset))) {
        if (ignore == null || !ignore(id)) return true;
      }
    }
    return false;
  }

  bool blocksInsertion(DeviceKind kind, Rect body) =>
      _blocks(_previews.putIfAbsent(kind, () => _preview(kind)), body.center);

  Vec2? freeOccurrencePosition(Device device) {
    final areas = placementAreas(device, resolver, _captions).toList();
    for (var y = 200.0; y < sheet.height - 130; y += 180) {
      for (var x = 190.0; x < sheet.width - 190; x += 300) {
        final delta = Offset(x - device.position.x, y - device.position.y);
        if (!_blocks(areas, delta)) return Vec2(x, y);
      }
    }
    return null;
  }

  late final _internalOverlap = _devices.entries.any(
    (entry) =>
        _blocks(entry.value, Offset.zero, ignore: (id) => id == entry.key),
  );

  bool blocksPaste(SchematicOccupancy source, Offset offset) =>
      source._internalOverlap ||
      _blocks(source._devices.values.expand((areas) => areas), offset);

  bool blocksMove(Map<String, Vec2> positions) {
    for (final entry in positions.entries) {
      final areas = _devices[entry.key];
      if (areas == null) continue;
      final offset = Offset(entry.value.x, entry.value.y) - areas.first.center;
      if (_blocks(areas, offset, ignore: positions.containsKey)) return true;
    }
    return false;
  }

  double freeOffsetToRight(Iterable<Device> copies, double start) {
    final areas =
        copies.expand((d) => placementAreas(d, resolver, _captions)).toList();
    var dx = start;
    while (dx <= ProjectLimits.maxCoordinate * 2) {
      var next = dx;
      for (final area in areas) {
        for (final (_, other) in _hits(area.translate(dx, 0))) {
          if (other.right > area.left + next) next = other.right - area.left;
        }
      }
      if (next == dx) return dx;
      dx += ((next - dx) / 10).ceil() * 10;
    }
    throw const FormatException('Vpravo od výběru není volné místo.');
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
    final moved = <String, Vec2>{};
    final changed = <String>[];
    for (final device in sheet.devices) {
      final prior = old[device.id];
      if (prior != null) {
        if (identical(prior, device) ||
            symbolBounds(prior) == symbolBounds(device)) {
          continue;
        }
        if (prior.symbol == device.symbol &&
            prior.rotation == device.rotation) {
          moved[device.id] = device.position - prior.position;
        }
      }
      changed.add(device.id);
    }
    if (changed.isEmpty) continue;
    final occupied = SchematicOccupancy(sheet, resolver);
    for (final id in changed) {
      final delta = moved[id];
      // A rigid translation preserves overlaps already in the drawing.
      if (occupied._blocks(
        occupied._devices[id]!,
        Offset.zero,
        ignore:
            (other) => id == other || (delta != null && moved[other] == delta),
      )) {
        throw const EcadException(occupiedMessage, code: 'symbol_overlap');
      }
    }
  }
}
