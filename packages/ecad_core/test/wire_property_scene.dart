// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'support.dart';

EcadProject propertyRun({bool automatic = false, String? otherColor}) =>
    syntheticProject(
      id: 'properties',
      name: 'Wire properties',
      pages: [
        Sheet(
          id: 'sheet',
          name: 'Light',
          number: '1',
          devices: [
            block('west', const Vec2(100, 120), PortSide.right),
            block('east', const Vec2(480, 320), PortSide.left),
          ],
          corners: const [
            ConnectionCorner(
              id: 'a',
              position: Vec2(240, 120),
              orientation: CornerOrientation.topRight,
            ),
            ConnectionCorner(
              id: 'b',
              position: Vec2(240, 320),
              orientation: CornerOrientation.bottomLeft,
            ),
          ],
          wires: [
            Wire(
              id: 'left',
              from: const TerminalRef(deviceId: 'west', portId: 'port'),
              to: const CornerRef(cornerId: 'a', portId: 'b'),
              colorCode: 'BN',
              wireClass: 'Lighting',
            ),
            Wire(
              id: 'middle',
              from: const CornerRef(cornerId: 'a', portId: 'a'),
              to: const CornerRef(cornerId: 'b', portId: 'a'),
            ),
            if (!automatic)
              Wire(
                id: 'right',
                from: const CornerRef(cornerId: 'b', portId: 'b'),
                to: const TerminalRef(deviceId: 'east', portId: 'port'),
                crossSectionMm2: 2.5,
                colorCode: otherColor,
              ),
          ],
        ),
      ],
    );
