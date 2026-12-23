// SPDX-License-Identifier: GPL-3.0-or-later
import 'commands.dart';
import 'model.dart';
import 'resolver.dart';

final class ComponentRemoval {
  ComponentRemoval(EcadProject project, String componentId)
    : command = RemoveWholeComponent(project.id, project.revision, componentId),
      _resolver = ProjectResolver(project) {
    if (!_resolver.components.containsKey(componentId)) {
      throw const EcadException(
        Msg.componentEditInvalid,
        code: 'missing_component',
      );
    }
    for (final item in _resolver.occurrencesOf(componentId)) {
      (_images[item.sheet] ??= {}).add(item.device.id);
    }
    if (_resolver.components[componentId]!.cable != null) {
      for (final sheet in project.pages) {
        for (final g in sheet.graphics) {
          if (g.cableId == componentId) (_marks[sheet] ??= {}).add(g.id);
        }
      }
    }
    for (final layout in project.mountingLayouts) {
      if (layout.placements.any((p) => p.componentId == componentId)) {
        _layouts.add(layout);
      }
    }
    final locked =
        lockedComponents(
          project,
        ).where((item) => item.componentId == componentId).firstOrNull;
    if (locked != null) {
      blocker = lockedSheetError(locked.sheet);
    } else if (_resolver.hasDependentComponents(componentId) ||
        project.mountingLayouts.any(
          (l) => l.surfaceComponentId == componentId,
        ) ||
        _resolver.hasElectricalLinks(componentId)) {
      blocker = const EcadException(
        Msg.componentRemovalBlocked,
        code: 'component_in_use',
      );
    } else {
      blocker = null;
    }
  }

  final RemoveWholeComponent command;
  final ProjectResolver _resolver;
  late final EcadException? blocker;
  final _marks = <Sheet, Set<String>>{};
  final _images = <Sheet, Set<String>>{};
  final _layouts = <MountingLayout>[];

  Iterable<MountingLayout> get layouts => _layouts;
  Iterable<({Sheet sheet, int images, int wires})> get impact sync* {
    for (final entry in _marks.entries) {
      yield (sheet: entry.key, images: entry.value.length, wires: 0);
    }
    for (final entry in _images.entries) {
      bool touches(WireEndpoint ref) =>
          ref is TerminalRef && entry.value.contains(ref.deviceId);
      yield (
        sheet: entry.key,
        images: entry.value.length,
        wires:
            _resolver
                .wires(entry.key)
                .where((w) => touches(w.from) || touches(w.to))
                .length,
      );
    }
  }

  List<EcadCommand> _expand() {
    if (blocker case final error?) throw error;
    return [
      for (final entry in _marks.entries)
        DeleteGraphics(entry.key.id, entry.value),
      for (final entry in _images.entries)
        DeleteDevices(entry.key.id, entry.value),
      for (final layout in _layouts)
        UpdateMountingLayout(
          layout.copyWith(
            placements: [
              for (final p in layout.placements)
                if (p.componentId != command.componentId) p,
            ],
          ),
        ),
      DeleteComponent(command.componentId),
    ];
  }
}

List<EcadCommand> expandComponentOperation(
  EcadProject project,
  ComponentOperation operation,
) => switch (operation) {
  RemoveWholeComponent() =>
    ComponentRemoval(project, operation.componentId)._expand(),
  TransferFunction() => _transfer(project, operation),
};

List<EcadCommand> _transfer(EcadProject project, TransferFunction operation) {
  const invalid = EcadException(
    Msg.functionTransferInvalid,
    code: 'invalid_function_transfer',
  );
  const wired = EcadException(
    Msg.functionTransferConnected,
    code: 'connected_terminal',
  );
  final resolver = ProjectResolver(project);
  final source = resolver.components[operation.componentId];
  final target = resolver.components[operation.targetId];
  final from = source?.electrical, to = target?.electrical;
  if (source == null ||
      target == null ||
      source == target ||
      from == null ||
      to == null ||
      source.terminal != null ||
      target.terminal != null ||
      target.kind != ComponentKind.physical ||
      target.usage == ComponentUsage.spare)
    throw invalid;
  final function =
      from.functions.where((f) => f.id == operation.functionId).firstOrNull;
  final mapping = operation.terminals;
  final destinations = mapping.values.toSet();
  if (function == null ||
      function.terminalLevel != null ||
      to.functions.any((f) => f.id == function.id) ||
      function.terminalIds.length != mapping.length ||
      !function.terminalIds.every(mapping.containsKey) ||
      destinations.length != mapping.length ||
      !to.terminals.map((t) => t.id).toSet().containsAll(destinations))
    throw invalid;
  final involved = {source.id: mapping.keys.toSet(), target.id: destinations};
  for (final item in lockedComponents(project)) {
    if (involved.containsKey(item.componentId))
      throw lockedSheetError(item.sheet);
  }
  if (project.electricalLinks.pairs.any(
        (p) => involved.keys.any((id) => p.other(id) != null),
      ) ||
      project.electricalLinks.bridges.any(
        (b) => [b.a, b.b].any(
          (end) => involved[end.componentId]?.contains(end.terminalId) == true,
        ),
      ))
    throw wired;
  final moved = <String, List<Device>>{};
  for (final sheet in project.pages) {
    if (!sheet.devices.any((d) => involved.containsKey(d.componentId)))
      continue;
    for (final wire in resolver.wires(sheet)) {
      for (final end in [wire.from, wire.to]) {
        final node = resolver.nodeFor(sheet, end);
        if (node != null &&
            involved[node.componentId]?.contains(node.terminalId) == true)
          throw wired;
      }
    }
    for (final d in sheet.devices) {
      if (d.componentId != source.id || d.functionId != function.id) continue;
      if (d.isMainFunction &&
          resolver.occurrencesOf(target.id).any((o) => o.device.isMainFunction))
        throw invalid;
      String mapped(String id) => mapping[id] ?? (throw invalid);
      final symbol = switch (d.symbol) {
        BuiltinSymbolSpec s => s.copyWith(
          bindings: s.bindings.map((k, v) => MapEntry(k, mapped(v))),
        ),
        PortBlockSpec s => s.copyWith(
          ports: [
            for (final p in s.ports)
              p.copyWith(terminalId: mapped(p.terminalId)),
          ],
        ),
        TerminalSymbolSpec() => throw invalid,
      };
      (moved[sheet.id] ??= []).add(
        d.copyWith(componentId: target.id, symbol: symbol),
      );
    }
  }
  return [
    UpdateComponent(
      source.copyWith(
        electrical: from.copyWith(
          functions: [
            for (final f in from.functions)
              if (f != function) f,
          ],
        ),
      ),
    ),
    UpdateComponent(
      target.copyWith(
        electrical: to.copyWith(
          functions: [
            ...to.functions,
            function.copyWith(
              terminalIds: [
                for (final id in function.terminalIds) mapping[id]!,
              ],
            ),
          ],
        ),
      ),
    ),
    for (final entry in moved.entries) UpdateDevices(entry.key, entry.value),
  ];
}
