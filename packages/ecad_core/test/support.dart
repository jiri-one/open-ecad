// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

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

EcadProject blockedAttachmentProject() => syntheticProject(
  id: 'p',
  name: 'Wiring',
  pages: [
    Sheet(
      id: 's',
      name: 'Wiring',
      number: '1',
      showFrame: false,
      devices: [
        block('a', const Vec2(120, 240), PortSide.right),
        block('b', const Vec2(480, 240), PortSide.left),
        syntheticDevice(
          id: 'f',
          kind: DeviceKind.fuse,
          position: const Vec2(300, 450),
          rotation: 270,
        ),
        block('d', const Vec2(850, 600), PortSide.left),
        block('wall', const Vec2(700, 600), PortSide.top),
      ],
      wires: [
        Wire(
          id: 'run',
          from: const TerminalRef(deviceId: 'a', portId: 'port'),
          to: const TerminalRef(deviceId: 'b', portId: 'port'),
        ),
        Wire(
          id: 'attached',
          from: const TerminalRef(deviceId: 'f', portId: 'out'),
          to: const TerminalRef(deviceId: 'd', portId: 'port'),
          waypoints: const [Vec2(600, 450), Vec2(700, 600)],
        ),
      ],
    ),
  ],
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

EcadProject denseMountingProject() {
  final count = sqrt(2 * ProjectFindings.maxOverlapPairs).ceil() + 1;
  return EcadProject(
    id: 'p',
    name: 'Plate',
    pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
    components: [
      for (var i = 0; i < count; i++)
        Component(
          id: 'c$i',
          designation: '-Q$i',
          mountingSizeOverrideMm: const DimensionsMm(width: 8, height: 8),
        ),
    ],
    mountingLayouts: [
      MountingLayout(
        id: 'plate',
        name: 'Plate',
        widthMm: 20,
        heightMm: 20,
        placements: [
          for (var i = 0; i < count; i++)
            MountingPlacement(
              id: 'b$i',
              componentId: 'c$i',
              centerMm: const Vec2(10, 10),
            ),
        ],
      ),
    ],
  );
}

EcadProject wiredPoles({bool automatic = false, bool anchored = true}) {
  final breaker = syntheticDevice(
    id: 'q',
    kind: DeviceKind.threePoleBreaker,
    position: const Vec2(300, 300),
  );
  final pins = geometryFor(breaker).ports.take(3);
  return syntheticProject(
    id: 'p',
    name: 'Poles',
    pages: [
      Sheet(
        id: 's',
        number: '1',
        name: 'S',
        showFrame: false,
        devices: [
          breaker,
          for (final (i, pin) in pins.indexed)
            block(
              'd$i',
              Vec2(300 + pin.position.x * (automatic ? 1 : 5), 100),
              PortSide.bottom,
            ),
        ],
        wires: [
          if (!automatic)
            for (final (i, pin) in pins.indexed)
              Wire(
                id: 'w$i',
                from: TerminalRef(deviceId: 'q', portId: pin.id),
                to: TerminalRef(deviceId: 'd$i', portId: 'port'),
                waypoints: [
                  if (anchored) ...[
                    Vec2(300 + pin.position.x, 180 + 30.0 * i),
                    if (i != 1) Vec2(300 + pin.position.x * 5, 180 + 30.0 * i),
                  ],
                ],
              ),
        ],
      ),
    ],
  );
}

EcadProject contactProject({bool linked = false}) {
  final p = terminalProject(const {'a': Vec2(200, 300), 'b': Vec2(500, 300)});
  final plugs = [
    for (final (id, kind) in [('M', DeviceKind.plugM), ('F', DeviceKind.plugF)])
      createBuiltinComponent(
        componentId: id,
        deviceId: 'pin$id',
        kind: kind,
        designation: '-$id',
        position: Vec2(id == 'M' ? 600 : 700, 300),
      ),
  ];
  final parts = [...p.components, for (final pair in plugs) pair.component];
  BridgeEnd end(Component c) =>
      BridgeEnd(c.id, c.electrical!.terminals.single.id);
  return p.copyWith(
    components: parts,
    pages: [
      p.pages.single.copyWith(
        devices: [
          ...p.pages.single.devices,
          for (final pair in plugs) pair.device,
        ],
      ),
    ],
    electricalLinks:
        linked
            ? ElectricalLinks(
              bridges: [TerminalBridge(end(parts[0]), end(parts[1]))],
              pairs: const [ConnectorPair('M', 'F')],
            )
            : null,
  );
}
