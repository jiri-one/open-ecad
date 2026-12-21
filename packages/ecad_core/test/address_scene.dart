// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

Device blockOccurrence(Device original, {String? id}) => original.copyWith(
  id: id,
  symbol: PortBlockSpec(
    width: 80,
    height: 40,
    ports: [
      BlockPort(
        id: 'block_port',
        terminalId:
            terminalIdFor(original, geometryFor(original).ports.first.id)!,
        side: PortSide.left,
        fraction: .5,
      ),
    ],
  ),
);

Sheet suppliedSheet(
  String id,
  String number,
  Device device,
  String port, {
  required String link,
  ContinuationGlyph glyph = ContinuationGlyph.potential,
}) => Sheet(
  id: id,
  number: number,
  name: id,
  devices: [device],
  continuations: [
    ContinuationMarker(
      id: 'marker_$id',
      linkId: link,
      glyph: glyph,
      position: const Vec2(120, 300),
    ),
  ],
  wires: [
    Wire(
      id: 'lead_$id',
      from: ContinuationRef(markerId: 'marker_$id'),
      to: TerminalRef(deviceId: device.id, portId: port),
    ),
  ],
);

({Component component, Device device}) _plug(
  String id,
  String name, {
  bool pair = false,
}) => createBuiltinComponent(
  componentId: pair ? 'connector' : 'plug_$id',
  deviceId: id,
  kind: pair ? DeviceKind.plugPair : DeviceKind.plugM,
  designation: name,
  position: const Vec2(480, 300),
);

enum AddressCase { block, suffix, single, scope, repeated, catalogue }

EcadProject addressScene(AddressCase variant, String language) {
  final base = EcadProject(
    id: 'address',
    name: 'Wiring',
    documentLanguage: language,
    continuationLinks: const [
      ContinuationLink(id: 'high', label: '24 V'),
      ContinuationLink(id: 'low', label: '5 V'),
    ],
    pages: const [],
  );
  switch (variant) {
    case AddressCase.block:
    case AddressCase.suffix:
      final thirdPin = variant == AddressCase.suffix;
      final a = _plug('first', '-XP', pair: true);
      final b = _plug('second', '-XP', pair: true);
      final c = _plug('third', '-XP', pair: true);
      var model =
          Connector.of(
            a.component,
          )!.insertPin(b.component.electrical!, designation: '1.1').component;
      if (thirdPin) {
        final withLiteral =
            Connector.of(model)!
                .insertPin(
                  c.component.electrical!,
                  designation: '1.1 [${Msg.reportPin.render(language)}]',
                )
                .component;
        model =
            Connector.of(withLiteral)!
                .moveBefore(
                  c.component.electrical!.terminals.single.id,
                  b.component.electrical!.terminals.single.id,
                )
                .component;
      }
      return base.copyWith(
        components: [model],
        continuationLinks: [
          ...base.continuationLinks,
          if (thirdPin)
            const ContinuationLink(id: 'third_supply', label: '12 V'),
        ],
        pages: [
          suppliedSheet('symbol', '1', a.device, 'in', link: 'high'),
          if (thirdPin) ...[
            suppliedSheet('middle', '2', b.device, 'in', link: 'low'),
            suppliedSheet('last', '3', c.device, 'in', link: 'third_supply'),
          ] else
            suppliedSheet(
              'block',
              '2',
              blockOccurrence(b.device),
              'block_port',
              link: 'low',
            ),
        ],
      );
    case AddressCase.scope:
    case AddressCase.single:
      final scoped = variant == AddressCase.scope;
      final a = _plug('symbol_a', scoped ? '-XA' : '-XP');
      final b = _plug('symbol_b', scoped ? '-XB' : '-XP:1');
      final model = a.component.electrical!;
      return base.copyWith(
        components: [
          if (scoped)
            a.component
          else
            a.component.copyWith(
              electrical: model.copyWith(
                terminals: [
                  model.terminals.single.copyWith(designation: '1:1'),
                ],
              ),
            ),
          b.component,
        ],
        continuationLinks:
            scoped
                ? const [
                  ContinuationLink(id: 'high', label: '24 V', scope: 'A'),
                  ContinuationLink(id: 'low', label: '24 V', scope: 'B'),
                ]
                : base.continuationLinks,
        pages: [
          suppliedSheet(
            'first',
            '1',
            a.device,
            geometryFor(a.device).ports.single.id,
            link: 'high',
          ),
          suppliedSheet(
            'second',
            '2',
            b.device,
            geometryFor(b.device).ports.single.id,
            link: 'low',
          ),
        ],
      );
    case AddressCase.catalogue:
      final part = createBuiltinComponent(
        componentId: 'clamp',
        deviceId: 'top_view',
        kind: DeviceKind.terminal,
        designation: '-X1',
        position: const Vec2(480, 300),
      );
      return base.copyWith(
        components: [part.component],
        continuationLinks: const [
          ContinuationLink(id: 'high', label: '24 V'),
          ContinuationLink(id: 'out', label: 'Feed'),
        ],
        pages: [
          suppliedSheet('s1', '1', part.device, 'top', link: 'high'),
          suppliedSheet(
            's2',
            '2',
            part.device.copyWith(id: 'bottom_view'),
            'bottom',
            link: 'out',
            glyph: ContinuationGlyph.arrow,
          ),
        ],
      );
    case AddressCase.repeated:
      final clamp = createTerminalComponent(
        componentId: 'clamp',
        deviceId: 'symbol',
        stripId: 'strip',
        kind: DeviceKind.termN,
        position: const Vec2(480, 300),
      );
      return base.copyWith(
        components: [clamp.component],
        terminalStrips: [
          TerminalStrip(
            id: 'strip',
            reference: ComponentReference(localDesignation: 'X1'),
          ),
        ],
        continuationLinks: const [
          ContinuationLink(id: 'high', label: '24 V'),
          ContinuationLink(id: 'service', label: 'Service'),
        ],
        pages: [
          Sheet(
            id: 'symbol_sheet',
            number: '1',
            name: 'Terminal',
            devices: [clamp.device],
          ),
          suppliedSheet(
            'normal',
            '10',
            blockOccurrence(clamp.device, id: 'normal_clamp'),
            'block_port',
            link: 'high',
          ),
          suppliedSheet(
            'locked',
            '20',
            blockOccurrence(clamp.device, id: 'locked_clamp'),
            'block_port',
            link: 'service',
            glyph: ContinuationGlyph.arrow,
          ).copyWith(locked: true),
        ],
      );
  }
}
