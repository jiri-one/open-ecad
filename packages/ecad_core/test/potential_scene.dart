// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'support.dart';

EcadProject potentialChain(
  List<DeviceKind> kinds, {
  String name = 'Supply',
  ContinuationGlyph glyph = ContinuationGlyph.potential,
  String? other,
  bool automatic = false,
}) {
  final devices = [
    for (final (i, kind) in kinds.indexed)
      syntheticDevice(
        id: 'part$i',
        kind: kind,
        position: Vec2(320, 220 + 160.0 * i),
      ),
  ];
  assert(devices.every((device) => geometryFor(device).ports.length == 2));
  final ends = <WireEndpoint>[
    const ContinuationRef(markerId: 'start'),
    for (final device in devices)
      for (final port in geometryFor(device).ports)
        TerminalRef(deviceId: device.id, portId: port.id),
    const ContinuationRef(markerId: 'end'),
  ];
  final sheet = Sheet(
    id: 'diagram',
    number: '1',
    name: 'Supply',
    devices: devices,
    continuations: [
      ContinuationMarker(
        id: 'start',
        linkId: 'input',
        position: const Vec2(320, 90),
        direction: PortSide.bottom,
        glyph: glyph,
      ),
      ContinuationMarker(
        id: 'end',
        linkId: 'output',
        position: Vec2(320, 200 + 160.0 * devices.length),
        direction: PortSide.top,
        glyph:
            other == null
                ? ContinuationGlyph.arrow
                : ContinuationGlyph.potential,
      ),
    ],
    wires: [
      if (!automatic)
        for (var i = 0; i < ends.length; i += 2)
          Wire(id: 'wire${i ~/ 2}', from: ends[i], to: ends[i + 1]),
    ],
  );
  return syntheticProject(
    id: 'project',
    name: 'Potential',
    pages: [sheet],
  ).copyWith(
    continuationLinks: [
      ContinuationLink(id: 'input', label: name, scope: 'A'),
      ContinuationLink(id: 'output', label: other ?? 'Exit', scope: 'B'),
    ],
  );
}
