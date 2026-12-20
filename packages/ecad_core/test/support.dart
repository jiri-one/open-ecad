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

Device block(
  String id,
  Vec2 at,
  PortSide side, {
  OccurrenceMode mode = OccurrenceMode.wiring,
}) => Device(
  id: id,
  componentId: 'component_$id',
  functionId: 'function_$id',
  position: at,
  mode: mode,
  symbol: PortBlockSpec(
    width: 20,
    height: 20,
    ports: [
      BlockPort(
        id: 'port',
        terminalId: 'terminal_$id',
        side: side,
        fraction: .5,
      ),
    ],
  ),
);

({Sheet sheet, Map<String, Vec2> positions}) movingCornerCrossing({
  required bool created,
}) {
  final corners =
      created
          ? const [
            ConnectionCorner(
              id: 'end',
              position: Vec2(400, 270),
              orientation: CornerOrientation.topRight,
            ),
            ConnectionCorner(
              id: 'drop',
              position: Vec2(400, 340),
              orientation: CornerOrientation.topRight,
            ),
          ]
          : const [
            ConnectionCorner(id: 'drop', position: Vec2(280, 250)),
            ConnectionCorner(id: 'top', position: Vec2(340, 100)),
            ConnectionCorner(
              id: 'bottom',
              position: Vec2(340, 500),
              orientation: CornerOrientation.bottomLeft,
            ),
          ];
  final delta = created ? const Vec2(-60, -140) : const Vec2(60, -50);
  return (
    sheet: Sheet(
      id: 'sheet',
      name: 'Crossing',
      number: '1',
      showFrame: false,
      devices: [
        block('a', const Vec2(120, 200), PortSide.right),
        block('b', const Vec2(600, 200), PortSide.left),
        if (created) block('d', const Vec2(340, 500), PortSide.top),
      ],
      corners: corners,
      wires: [
        Wire(
          id: 'ab',
          from: const TerminalRef(deviceId: 'a', portId: 'port'),
          to: const TerminalRef(deviceId: 'b', portId: 'port'),
        ),
        Wire(
          id: 'cd',
          from:
              created
                  ? const CornerRef(cornerId: 'end', portId: 'a')
                  : const CornerRef(cornerId: 'top', portId: 'b'),
          to:
              created
                  ? const TerminalRef(deviceId: 'd', portId: 'port')
                  : const CornerRef(cornerId: 'bottom', portId: 'a'),
        ),
      ],
    ),
    positions: {for (final c in corners) c.id: c.position + delta},
  );
}
