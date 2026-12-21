// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'support.dart';

EcadProject pairedBook({int? spareOn}) {
  const link = ContinuationLink(
    id: 'pairs',
    label: 'Paired',
    mode: ContinuationMode.pairs,
  );
  return syntheticProject(
    id: 'paired',
    name: 'Paired',
    pages: [
      for (final i in [0, 1, if (spareOn != 1) 2])
        Sheet(
          id: 'sheet$i',
          number: '${i + 1}',
          name: 'S${i + 1}',
          devices: [
            block('d$i', const Vec2(120, 200), PortSide.right),
            if (i == spareOn)
              block('spare', const Vec2(120, 450), PortSide.right),
          ],
          continuations: [
            ContinuationMarker(
              id: 'm$i',
              linkId: link.id,
              pairGroup: i < 2 ? 'original' : 'spare',
              position: const Vec2(520, 200),
              direction: PortSide.left,
            ),
            if (i == spareOn)
              const ContinuationMarker(
                id: 'extra',
                linkId: 'extraLink',
                position: Vec2(520, 450),
                direction: PortSide.left,
              ),
          ],
          wires: [
            Wire(
              id: 'w$i',
              from: TerminalRef(deviceId: 'd$i', portId: 'port'),
              to: ContinuationRef(markerId: 'm$i'),
            ),
            if (i == spareOn)
              Wire(
                id: 'extraWire',
                from: TerminalRef(deviceId: 'spare', portId: 'port'),
                to: ContinuationRef(markerId: 'extra'),
              ),
          ],
        ),
    ],
  ).copyWith(
    continuationLinks: [
      link,
      if (spareOn != null)
        const ContinuationLink(id: 'extraLink', label: 'Other'),
    ],
  );
}
