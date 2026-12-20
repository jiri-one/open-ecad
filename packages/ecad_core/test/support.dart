// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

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
