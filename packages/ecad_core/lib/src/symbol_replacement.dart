// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
import 'autoconnect.dart';
import 'catalog.dart';
import 'commands.dart';
import 'graphics.dart';
import 'model.dart';
import 'routing.dart';

String? _reservedPoint(PortDefinition port) => switch (port.label) {
  'N' || "N'" || 'PE' || 'PEN' => port.label,
  _ => null,
};

bool _compatible(SymbolDefinition old, SymbolDefinition next) =>
    !old.isLogical &&
    !next.isLogical &&
    old.kind != DeviceKind.terminal &&
    next.kind != DeviceKind.terminal &&
    old.ports.length == next.ports.length &&
    old.ports.indexed.every(
      (entry) =>
          _reservedPoint(entry.$2) == _reservedPoint(next.ports[entry.$1]),
    ) &&
    old.isTerminal == next.isTerminal &&
    old.isFeedthrough == next.isFeedthrough;

List<SymbolDefinition> symbolReplacements(Sheet sheet, Iterable<String> ids) {
  final selected = ids.toSet();
  if (selected.isEmpty) return const [];
  final kinds = <DeviceKind>{};
  for (final d in sheet.devices) {
    if (!selected.remove(d.id)) continue;
    if (d.symbol case BuiltinSymbolSpec(resolvedKind: final kind?)) {
      kinds.add(kind);
    } else {
      return const [];
    }
  }
  if (selected.isNotEmpty) return const [];
  final sources = kinds.map(definitionFor).toList();
  return List.unmodifiable(
    SymbolCatalog.definitions.where(
      (candidate) =>
          candidate.kind != kinds.singleOrNull &&
          sources.every((s) => _compatible(s, candidate)),
    ),
  );
}

Map<String, String> _replacementMap(
  BuiltinSymbolSpec symbol,
  SymbolDefinition target,
) {
  final original = definitionFor(symbol.kind);
  if (!_compatible(original, target)) {
    throw const EcadException(
      Msg.incompatibleReplacement,
      code: 'incompatible_symbol',
    );
  }
  return {
    for (final (i, p) in original.ports.indexed) p.id: target.ports[i].id,
  };
}

final class SymbolReplacementPreview {
  SymbolReplacementPreview(
    EcadProject project,
    String sheetId,
    List<String> ids,
    DeviceKind kind, {
    required bool changeFunction,
  }) {
    const invalid = EcadException(
      Msg.incompatibleReplacement,
      code: 'incompatible_symbol',
    );
    final selected = project.sheetById(sheetId) ?? (throw invalid);
    final functions = <String>{
      for (final id in ids)
        selected.deviceById(id)?.functionId ?? (throw invalid),
    };
    final target = definitionFor(kind);
    final commands = <EcadCommand>[];
    final mappings =
        <({Sheet sheet, Device device, Map<String, String> ports})>[];
    final components = {for (final c in project.components) c.id: c};
    final changes = <String, ComponentFunction>{};
    final affected = <String>{};
    final selectedIds = ids.toSet();
    for (final sheet in changeFunction ? project.pages : [selected]) {
      final changed = <String>[];
      for (final d in sheet.devices) {
        if (changeFunction
            ? !functions.contains(d.functionId)
            : !selectedIds.contains(d.id))
          continue;
        if (d.symbol is PortBlockSpec && changeFunction) continue;
        final symbol = d.symbol;
        if (symbol is! BuiltinSymbolSpec) throw invalid;
        final map = _replacementMap(symbol, target);
        if (changeFunction) {
          final f =
              components[d.componentId]!.electrical!.functionById(
                d.functionId,
              )!;
          final terminals =
              [
                for (final source in map.keys) symbol.bindings[source],
              ].toSet().toList();
          if (f.terminalLevel != null ||
              terminals.length != f.terminalIds.length ||
              terminals.indexed.any((e) => e.$2 != f.terminalIds[e.$1]))
            throw invalid;
          affected.add(d.componentId);
          changes[f.id] = f.copyWith(symbolKind: kind);
        }
        mappings.add((sheet: sheet, device: d, ports: Map.unmodifiable(map)));
        if (d.kind != kind) changed.add(d.id);
      }
      if (changed.isNotEmpty)
        commands.add(ReplaceSymbols(sheet.id, changed, kind));
    }
    for (final id in affected) {
      final c = components[id]!;
      final model = c.electrical!;
      commands.add(
        UpdateComponent(
          c.copyWith(
            electrical: model.copyWith(
              functions: [for (final f in model.functions) changes[f.id] ?? f],
            ),
          ),
        ),
      );
    }
    functionChanges = Map.unmodifiable(changes);
    this.commands = List.unmodifiable(commands);
    this.mappings = List.unmodifiable(mappings);
  }

  late final Map<String, ComponentFunction> functionChanges;
  late final List<EcadCommand> commands;
  late final List<({Sheet sheet, Device device, Map<String, String> ports})>
  mappings;
}

WireEndpoint remapPort(
  WireEndpoint ref,
  Map<String, Map<String, String>> changes,
) {
  if (ref is! TerminalRef) return ref;
  final port = changes[ref.deviceId]?[ref.portId];
  if (port == null || port == ref.portId) return ref;
  return TerminalRef(deviceId: ref.deviceId, portId: port);
}

Sheet replaceSymbols(
  Sheet sheet,
  ReplaceSymbols command,
  Map<String, Map<String, String>> history,
  Map<String, Wire> explicitWires,
) {
  final ids = command.ids.toSet();
  final target = definitionFor(command.kind);
  final changes = <String, Map<String, String>>{};
  Device replace(Device d) {
    if (!ids.contains(d.id)) return d;
    final symbol = d.symbol;
    if (symbol is! BuiltinSymbolSpec) {
      throw const EcadException(
        Msg.incompatibleReplacement,
        code: 'incompatible_symbol',
      );
    }
    if (d.kind == command.kind) return d;
    final map = _replacementMap(symbol, target);
    changes[d.id] = map;
    if (history[d.id] case final previous?) {
      history[d.id] = {
        for (final e in previous.entries) e.key: map[e.value] ?? e.value,
      };
    } else {
      history[d.id] = map;
    }
    return d.copyWith(
      manualPorts: ManualPorts(d.manualPorts.ids.map((id) => map[id] ?? id)),
      symbol: BuiltinSymbolSpec(
        kind: command.kind,
        bindings: {
          for (final e in map.entries)
            if (symbol.bindings[e.key] case final binding?) e.value: binding,
        },
      ),
      labels: d.labels.copyWith(
        pins: {
          for (final e in d.labels.pins.entries) map[e.key] ?? e.key: e.value,
        },
      ),
    );
  }

  final devices = sheet.devices.map(replace).toList();
  if (changes.isEmpty)
    throw const EcadException(
      Msg.unchangedReplacement,
      code: 'unchanged_symbol',
    );
  final before = {for (final d in sheet.devices) d.id: d};
  final after = {for (final d in devices) d.id: d};
  final markers = {for (final marker in sheet.continuations) marker.id: marker};
  final corners = {for (final c in sheet.corners) c.id: c};
  bool touches(Wire w) =>
      changes.containsKey(w.from.ownerId) || changes.containsKey(w.to.ownerId);
  Wire reconnect(Wire w) {
    if (!touches(w)) return w;
    final from = remapPort(w.from, changes), to = remapPort(w.to, changes);
    return WireRouter.follow(
      w,
      before,
      after,
      newFrom: from,
      newTo: to,
      beforeMarkers: markers,
      afterMarkers: markers,
      beforeCorners: corners,
      afterCorners: corners,
    ).copyWith(from: from, to: to);
  }

  final wires = sheet.wires.map(reconnect).toList();
  for (final (i, wire) in sheet.wires.indexed) {
    if (explicitWires[wire.id]?.joins(wire.from, wire.to) == true) {
      explicitWires[wire.id] = wires[i];
    }
  }
  DrawingElement remapLine(DrawingElement line) {
    final ends = line.lineEnds;
    if (ends == null) return line;
    final from = remapPort(ends.from, changes) as TerminalRef;
    final to = remapPort(ends.to, changes) as TerminalRef;
    if (from == ends.from && to == ends.to) return line;
    if (!sheet.canEditLayer(line.layerId)) {
      throw const EcadException(Msg.lockedDrawingLayer, code: 'locked_layer');
    }
    return line.copyWith(lineEnds: LineEnds(from, to));
  }

  var result = sheet.copyWith(
    devices: devices,
    wires: wires,
    graphics:
        sheet.lineSourceId == null
            ? null
            : sheet.graphics.map(remapLine).toList(),
  );
  final expected = AutoConnect.automaticWires(sheet).map(reconnect).toList();
  final derived =
      AutoConnect.automaticWires(result).map((w) => w.orderedEnds).toSet();
  // Only an automatic connection that lost its alignment needs a persistent wire.
  for (final (i, w) in expected.indexed) {
    if (derived.contains(w.orderedEnds)) continue;
    if (!touches(w))
      throw const EcadException(
        Msg.thisEditWouldBreakAnExistingConnection,
        code: 'net_split',
      );
    wires.add(w.copyWith(id: '${command.wirePrefix}-$i'));
  }
  if (wires.length != sheet.wires.length)
    result = sheet.copyWith(devices: devices, wires: wires);
  final pairs = expected.map((w) => w.orderedEnds).toSet();
  final actual = AutoConnect.automaticWires(result);
  if (actual.any((w) => !pairs.contains(w.orderedEnds))) {
    throw const EcadException(Msg.replacementChangesWiring, code: 'net_merge');
  }
  return result;
}
