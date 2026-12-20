// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'support.dart';

const center = Vec2(300, 240);
const left = TerminalRef(deviceId: 'west', portId: 'port');
const right = TerminalRef(deviceId: 'east', portId: 'port');
const top = TerminalRef(deviceId: 'north', portId: 'port');
const bottom = TerminalRef(deviceId: 'south', portId: 'port');
const tee = ConnectionCorner(
  id: 'junction',
  position: center,
  kind: JunctionKind.tee,
);
const cross = ConnectionCorner(
  id: 'junction',
  position: center,
  kind: JunctionKind.cross,
);

EcadProject scene({
  bool crossing = true,
  bool manualRail = true,
  bool manualDrop = true,
  List<Vec2> via = const [],
}) => syntheticProject(
  id: 'fixture',
  name: 'Wiring',
  pages: [
    Sheet(
      id: 'diagram',
      name: 'Circuit',
      number: '1',
      devices: [
        block('west', const Vec2(100, 240), PortSide.right),
        block('east', const Vec2(500, 240), PortSide.left),
        block('north', const Vec2(300, 100), PortSide.bottom),
        if (crossing) block('south', const Vec2(300, 380), PortSide.top),
      ],
      wires: [
        if (manualRail) Wire(id: 'rail', from: left, to: right, waypoints: via),
        if (crossing && manualDrop) Wire(id: 'drop', from: top, to: bottom),
      ],
    ),
  ],
);

EcadProject obstructedBranch() {
  final before = scene(crossing: false).pages.single;
  final project = syntheticProject(
    id: 'drawing',
    name: 'Branch',
    pages: [
      before.copyWith(
        devices: [
          ...before.devices,
          block('obstacle', const Vec2(340, 170), PortSide.right),
        ],
      ),
    ],
  );
  return (ProjectEngine(project)
    ..execute(JunctionPlacement(project, before.id, tee).choices())).project;
}
