// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';

EcadProject feederViews({
  bool single = true,
  bool multi = true,
  int phases = 3,
  bool branch = false,
}) {
  final parts = [
    for (final (id, kind, point) in [
      ('Q1', DeviceKind.threePoleBreaker, const Vec2(200, 120)),
      ('K1', DeviceKind.main3, const Vec2(200, 300)),
      ('M1', DeviceKind.motor, const Vec2(320, 480)),
      if (branch) ('M2', DeviceKind.motor, Vec2(single ? 100 : 600, 300)),
    ])
      createBuiltinComponent(
        componentId: id,
        deviceId: 'm_$id',
        kind: kind,
        designation: '-$id',
        position: point,
        description: id == 'K1' ? 'Pump' : '',
      ),
  ];
  Sheet sheet(bool overview) {
    final prefix = overview ? 's' : 'm';
    final devices = <Device>[];
    for (final item in parts) {
      final d = item.device;
      final symbol = d.symbol as BuiltinSymbolSpec;
      final ports = definitionFor(symbol.kind).ports;
      devices.add(
        d.copyWith(
          id: '${prefix}_${d.componentId}',
          manualPorts: ManualPorts(symbol.bindings.keys),
          symbol:
              overview
                  ? PortBlockSpec(
                    width: 32,
                    height: 28,
                    ports: [
                      for (final (i, p) in ports.indexed)
                        BlockPort(
                          id: p.id,
                          terminalId: symbol.bindings[p.id]!,
                          side:
                              i < 3
                                  ? PortSide.top
                                  : symbol.kind == DeviceKind.motor
                                  ? PortSide.right
                                  : PortSide.bottom,
                          fraction: .5,
                        ),
                    ],
                  )
                  : symbol,
        ),
      );
    }
    TerminalRef end(int device, int pin) => TerminalRef(
      deviceId: devices[device].id,
      portId: geometryFor(devices[device]).ports[pin].id,
    );
    return Sheet(
      id: prefix,
      number: overview ? '1' : '2',
      name: prefix,
      type: overview ? SheetType.singleLine : SheetType.multiLine,
      devices: devices,
      wires: [
        for (final (a, b) in [(0, 1), (1, 2), if (branch) (0, 3)])
          for (var i = 0; i < (overview ? 1 : phases); i++)
            Wire(
              id: '${prefix}_${a}_${b}_$i',
              from: end(a, i + 3),
              to: end(b, i),
            ),
      ],
    );
  }

  return EcadProject(
    id: 'feed',
    name: 'Feed',
    documentLanguage: 'en',
    components: [for (final v in parts) v.component],
    pages: [if (single) sheet(true), if (multi) sheet(false)],
  );
}
