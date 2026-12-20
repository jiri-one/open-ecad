// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'support.dart' show block;

class CountedWire extends Wire {
  CountedWire({
    required super.id,
    required super.from,
    required super.to,
    required super.waypoints,
  });

  int reads = 0;
  int endpointReads = 0;

  @override
  WireEndpoint get from {
    endpointReads++;
    return super.from;
  }

  @override
  WireEndpoint get to {
    endpointReads++;
    return super.to;
  }

  @override
  List<Vec2> get waypoints {
    reads++;
    return super.waypoints;
  }
}

(Sheet, List<CountedWire>) anchoredSheet({
  int extraCorners = 0,
  int distant = 0,
}) {
  final devices = <Device>[];
  final wires = <CountedWire>[];
  for (var row = 0; row < 5; row++) {
    final y = 160.0 + 140 * row;
    for (var col = 0; col < 17; col++) {
      final x = 150.0 + 600 * col;
      final id = 'q_${row}_$col';
      final seed = createBuiltinComponent(
        componentId: 'owner_$id',
        deviceId: id,
        designation: '-Q${devices.length + 1}',
        kind: DeviceKind.breaker,
        position: Vec2(x, y),
      );
      devices.add(seed.device.copyWith(rotation: 270));
      if (col == 0) continue;
      wires.add(
        CountedWire(
          id: 'w_$id',
          from: TerminalRef(deviceId: 'q_${row}_${col - 1}', portId: 'out'),
          to: TerminalRef(deviceId: id, portId: 'in'),
          waypoints: [
            for (var i = 1; i <= 220; i++) Vec2(x - 580 + i * 2.0, y),
          ],
        ),
      );
    }
  }
  for (var i = 0; i < 15; i++) {
    devices.add(
      block(
        'spare$i',
        Vec2(160.0 + i * 570, 950),
        PortSide.top,
        mode: OccurrenceMode.reference,
      ),
    );
  }
  for (var i = 0; i < distant; i++) {
    final x = 200.0 + 600 * (i % 16);
    final y = 2500.0 + 160 * (i ~/ 16);
    final a = 'remote_a$i', b = 'remote_b$i';
    devices.add(block(a, Vec2(x, y), PortSide.right));
    devices.add(block(b, Vec2(x + 510, y), PortSide.left));
    wires.add(
      CountedWire(
        id: 'remote$i',
        from: TerminalRef(deviceId: a, portId: 'port'),
        to: TerminalRef(deviceId: b, portId: 'port'),
        waypoints: [for (var j = 0; j < 220; j++) Vec2(x + 25 + j * 2, y)],
      ),
    );
  }
  final original = Sheet(
    id: 'sheet',
    name: 'Synthetic',
    number: '1',
    showFrame: false,
    width: 10000,
    height: 5000,
    devices: devices,
    wires: wires,
    corners: [
      const ConnectionCorner(
        id: 'turn',
        position: Vec2(9650, 770),
        orientation: CornerOrientation.topRight,
      ),
      for (var i = 1; i <= extraCorners; i++)
        ConnectionCorner(id: 'extra$i', position: Vec2(9000 - i * 100.0, 900)),
    ],
  );
  return (original, wires);
}
