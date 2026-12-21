// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
import 'autoconnect.dart';
import 'catalog.dart';
import 'commands.dart';
import 'graphics.dart';
import 'model.dart';
import 'routing.dart';

bool _compatible(SymbolDefinition old, SymbolDefinition next) =>
    !old.isLogical &&
    !next.isLogical &&
    old.kind != DeviceKind.terminal &&
    next.kind != DeviceKind.terminal &&
    old.ports.length == next.ports.length &&
    old.ports.indexed.every(
      (entry) => reservedPin(entry.$2) == reservedPin(next.ports[entry.$1]),
    ) &&
    old.isTerminal == next.isTerminal &&
    old.isFeedthrough == next.isFeedthrough;

List<SymbolDefinition> symbolReplacements(
  Sheet sheet,
  Iterable<String> ids, {
  EcadProject? project,
}) {
  final selected = ids.toSet();
  if (selected.isEmpty) return const [];
  final sources = <SymbolDefinition>{};
  for (final d in sheet.devices) {
    if (!selected.remove(d.id)) continue;
    if (d.symbol is! BuiltinSymbolSpec || d.kind == null) return const [];
    sources.add(d.symbolDrawing);
  }
  if (selected.isNotEmpty) return const [];
  return List.unmodifiable(
    (project?.symbols ?? SymbolCatalog.definitions).where(
      (candidate) =>
          sources.any(
            (s) =>
                s.key != candidate.key ||
                s.snapshot != null && !s.snapshot!.same(candidate.snapshot),
          ) &&
          sources.every((s) => _compatible(s, candidate)),
    ),
  );
}

List<EcadCommand> symbolUpdate(
  EcadProject project,
  CustomSymbol next, {
  LibraryConflict? conflict,
  Set<String>? selected,
  DeviceKind? copyFrom,
  Map<String, String> ports = const {},
}) {
  final local = project.symbolConflict(next);
  if (local != null && !next.same(local)) {
    if (conflict == null)
      throw EcadException(
        Msg.symbolNameTaken(next.name),
        code: 'symbol_conflict',
      );
    if (conflict == LibraryConflict.keep) return const [];
    next = next.copyWith(key: local.key);
  }
  final grouped = <String, List<String>>{};
  final missing = selected?.toSet();
  for (final use in project.symbolUses(key: next.key, builtin: copyFrom)) {
    if (missing != null && !missing.remove(use.device.id)) continue;
    if (!next.same(use.snapshot))
      (grouped[use.page.id] ??= []).add(use.device.id);
  }
  if (missing != null && missing.isNotEmpty)
    throw EcadException(Msg.missingId(missing.first), code: 'missing_device');
  return [
    if (!next.same(local)) InstallSymbol(next, conflict: conflict),
    for (final e in grouped.entries)
      ReplaceSymbols(e.key, e.value, next.kind, snapshot: next, ports: ports),
  ];
}

const _incompatible = EcadException(
  Msg.incompatibleReplacement,
  code: 'incompatible_symbol',
);

Map<String, String> _revisionPins(
  Device d,
  SymbolDefinition target,
  Map<String, String> requested,
  Set<WireEndpoint> wired,
) {
  final old = d.symbolDrawing;
  if (old.isFeedthrough != target.isFeedthrough ||
      old.isTerminal != target.isTerminal)
    throw _incompatible;
  final available = {for (final p in target.ports) p.id: p};
  final map = <String, String>{};
  bool connected(PortDefinition p) =>
      wired.contains(TerminalRef(deviceId: d.id, portId: p.id));
  void assign(PortDefinition p, String id) {
    final next = available.remove(id);
    if (next == null || reservedPin(p) != reservedPin(next))
      throw _incompatible;
    map[p.id] = id;
  }

  for (final p in old.ports) {
    if (requested[p.id] case final id?) assign(p, id);
  }
  for (final p in old.ports) {
    if (map.containsKey(p.id)) continue;
    if (available.containsKey(p.id)) {
      assign(p, p.id);
    } else if (connected(p)) {
      throw EcadException(Msg.mapSymbolPin(p.id, d.id), code: 'connected_pin');
    }
  }
  for (final p in old.ports) {
    if (map.containsKey(p.id)) continue;
    final next =
        available.values
            .where((q) => reservedPin(p) == reservedPin(q))
            .firstOrNull;
    if (next != null) assign(p, next.id);
  }
  if (available.isNotEmpty) throw _incompatible;
  return map;
}

Set<WireEndpoint> _wiredPins(Sheet sheet) => {
  for (final w in AutoConnect.wires(sheet)) ...[w.from, w.to],
  for (final g in sheet.graphics)
    if (g.lineEnds case final ends?) ...[ends.from, ends.to],
};

Map<String, String> _replacementMap(
  Device device,
  SymbolDefinition target,
  Set<WireEndpoint> Function() wired, {
  Map<String, String> ports = const {},
}) {
  final original = device.symbolDrawing;
  if (target.snapshot != null && target.key == original.key) {
    return _revisionPins(device, target, ports, wired());
  }
  if (!_compatible(original, target)) throw _incompatible;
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
    CustomSymbol? snapshot,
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
    final target = snapshot?.definition ?? definitionFor(kind);
    if (target.kind != kind) throw invalid;
    final commands = <EcadCommand>[];
    final mappings =
        <({Sheet sheet, Device device, Map<String, String> ports})>[];
    final components = {for (final c in project.components) c.id: c};
    final changes = <String, ComponentFunction>{};
    final affected = <String>{};
    final selectedIds = ids.toSet();
    for (final sheet in changeFunction ? project.pages : [selected]) {
      late final wired = _wiredPins(sheet);
      final changed = <String>[];
      for (final d in sheet.devices) {
        if (changeFunction
            ? !functions.contains(d.functionId)
            : !selectedIds.contains(d.id))
          continue;
        if (d.symbol is PortBlockSpec && changeFunction) continue;
        final symbol = d.symbol;
        if (symbol is! BuiltinSymbolSpec) throw invalid;
        final map = _replacementMap(d, target, () => wired);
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
        if (d.kind != kind ||
            !(snapshot?.same(d.snapshot) ?? d.snapshot == null))
          changed.add(d.id);
      }
      if (changed.isNotEmpty)
        commands.add(
          ReplaceSymbols(sheet.id, changed, kind, snapshot: snapshot),
        );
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
  final target = command.snapshot?.definition ?? definitionFor(command.kind);
  if (target.kind != command.kind) throw _incompatible;
  late final wired = _wiredPins(sheet);
  final changes = <String, Map<String, String>>{};
  Device replace(Device d) {
    if (!ids.contains(d.id)) return d;
    final symbol = d.symbol;
    if (symbol is! BuiltinSymbolSpec) throw _incompatible;
    if (d.kind == command.kind &&
        (command.snapshot?.same(d.snapshot) ?? d.snapshot == null))
      return d;
    final map = _replacementMap(d, target, () => wired, ports: command.ports);
    changes[d.id] = map;
    if (history[d.id] case final previous?) {
      history[d.id] = {
        for (final e in previous.entries) e.key: map[e.value] ?? e.value,
      };
    } else {
      history[d.id] = map;
    }
    return d.copyWith(
      manualPorts: ManualPorts(
        d.manualPorts.ids.map((id) => map[id]).whereType<String>(),
      ),
      symbol: BuiltinSymbolSpec(
        kind: command.kind,
        snapshot: command.snapshot,
        bindings: {
          for (final e in map.entries)
            if (symbol.bindings[e.key] case final binding?) e.value: binding,
        },
      ),
      labels: d.labels.copyWith(
        pins: {
          for (final e in d.labels.pins.entries)
            if (map.containsKey(e.key)) map[e.key]!: e.value,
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
    result = result.copyWith(wires: wires);
  final pairs = expected.map((w) => w.orderedEnds).toSet();
  final actual = AutoConnect.automaticWires(result);
  if (actual.any((w) => !pairs.contains(w.orderedEnds))) {
    throw const EcadException(Msg.replacementChangesWiring, code: 'net_merge');
  }
  return result;
}
