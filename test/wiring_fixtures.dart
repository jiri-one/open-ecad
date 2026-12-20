// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

EcadProject wiringScene({
  CornerOrientation orientation = CornerOrientation.topLeft,
  bool withCorner = false,
  bool rail = false,
  bool crossing = false,
  bool adjacentDrop = false,
}) {
  const position = Vec2(400, 300);
  final devices = <Device>[];
  final components = <Component>[];
  for (final (id, direction) in [
    ('a', orientation.a),
    ('b', orientation.b),
    if (rail) ('c', -orientation.a),
    if (crossing) ('d', -orientation.b),
  ]) {
    final terminal = ComponentTerminal(id: 'terminal_$id', designation: '1');
    final terminals = [
      terminal,
      if (adjacentDrop && (id == 'b' || id == 'd'))
        ComponentTerminal(id: 'second_$id', designation: '2'),
    ];
    final function = ComponentFunction(
      id: 'function_$id',
      name: 'Přívod',
      terminalIds: [for (final t in terminals) t.id],
    );
    final component = Component(
      id: 'component_$id',
      designation: '-${id.toUpperCase()}',
      electrical: ElectricalModel(terminals: terminals, functions: [function]),
    );
    components.add(component);
    devices.add(
      Device(
        id: id,
        componentId: component.id,
        functionId: function.id,
        position: position + direction * 150,
        symbol: PortBlockSpec(
          width: 20,
          height: 20,
          ports: [
            for (final (i, t) in terminals.indexed)
              BlockPort(
                id: i == 0 ? 'p' : 'q',
                terminalId: t.id,
                side:
                    direction.x > 0
                        ? PortSide.left
                        : direction.x < 0
                        ? PortSide.right
                        : direction.y > 0
                        ? PortSide.top
                        : PortSide.bottom,
                fraction: i == 0 ? .5 : .75,
              ),
          ],
        ),
      ),
    );
  }
  return EcadProject(
    id: 'synthetic',
    name: 'Synthetic corner',
    components: components,
    pages: [
      Sheet(
        id: 's',
        name: 'Synthetic',
        number: '1',
        showFrame: false,
        devices: devices,
        wires: [
          if (rail)
            Wire(
              id: 'rail',
              from: const TerminalRef(deviceId: 'c', portId: 'p'),
              to: const TerminalRef(deviceId: 'a', portId: 'p'),
            ),
          if (crossing)
            Wire(
              id: 'drop',
              from: const TerminalRef(deviceId: 'd', portId: 'p'),
              to: const TerminalRef(deviceId: 'b', portId: 'p'),
            ),
          if (adjacentDrop)
            Wire(
              id: 'adjacent',
              from: const TerminalRef(deviceId: 'd', portId: 'q'),
              to: const TerminalRef(deviceId: 'b', portId: 'q'),
            ),
        ],
        corners: [
          if (withCorner)
            ConnectionCorner(
              id: 'c',
              position: position,
              orientation: orientation,
            ),
        ],
      ),
    ],
  );
}
