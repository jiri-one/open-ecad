// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

EcadProject terminalProject(
  Map<String, Vec2> positions, {
  List<Wire> wires = const [],
}) {
  final strip = TerminalStrip(
    id: 'strip',
    reference: ComponentReference(localDesignation: 'X1'),
  );
  final terminals = [
    for (final (i, entry) in positions.entries.indexed)
      createTerminalComponent(
        componentId: 'component_${entry.key}',
        deviceId: entry.key,
        stripId: strip.id,
        number: '${i + 1}',
        position: entry.value,
      ),
  ];
  return EcadProject(
    id: 'project',
    name: 'Terminals',
    terminalStrips: [strip],
    components: [for (final terminal in terminals) terminal.component],
    pages: [
      Sheet(
        id: 'sheet',
        name: 'Wiring',
        number: '1',
        devices: [for (final terminal in terminals) terminal.device],
        wires: wires,
      ),
    ],
  );
}

Device syntheticDevice({
  required String id,
  required DeviceKind kind,
  required Vec2 position,
  double rotation = 0,
}) => Device(
  id: id,
  componentId: 'component_$id',
  functionId: 'function_$id',
  position: position,
  rotation: rotation,
  symbol: BuiltinSymbolSpec(
    kind: kind,
    bindings: {
      for (final p in definitionFor(kind).ports)
        p.id:
            'terminal_${id}_${definitionFor(kind).isFeedthrough ? 'through' : p.id}',
    },
  ),
);

Component syntheticComponent(Device d) {
  final terminals = {
    for (final p in geometryFor(d).ports) terminalIdFor(d, p.id)!: p.id,
  };
  return Component(
    id: d.componentId,
    designation: '-${d.id}',
    electrical: ElectricalModel(
      terminals: [
        for (final t in terminals.entries)
          ComponentTerminal(id: t.key, designation: t.value),
      ],
      functions: [
        ComponentFunction(
          id: d.functionId,
          name: 'Synthetic function',
          terminalIds: terminals.keys.toList(),
        ),
      ],
    ),
  );
}

EcadProject syntheticProject({
  required String id,
  required String name,
  required List<Sheet> pages,
}) => EcadProject(
  id: id,
  name: name,
  components: [
    for (final s in pages)
      for (final d in s.devices) syntheticComponent(d),
  ],
  pages: pages,
);
