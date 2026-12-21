// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';

import 'support.dart' show terminalProject;

Device blockOccurrence(
  Device original, {
  String? id,
  String portId = 'block_port',
}) => original.copyWith(
  id: id,
  symbol: PortBlockSpec(
    width: 80,
    height: 40,
    ports: [
      BlockPort(
        id: portId,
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

Map<String, EcadProject> visibleSources(String language) {
  final base = addressScene(AddressCase.scope, language);
  EcadProject names(String first, String second) => base.copyWith(
    continuationLinks: [
      ContinuationLink(id: 'high', label: first),
      ContinuationLink(id: 'low', label: second),
    ],
  );
  final literal = _plug('literal', '-XC');
  return {
    'spaces': names('24  V', '24 V'),
    'accents': names('Větev', 'Ve\u030ctev'),
    'invisible': names('L1', 'L\u200b1'),
    'invisible only': names('\u200b', '[1]'),
    'two invisible': names('\u2800', '\u2060'),
    'control': names('24\u0001 V', '24 V'),
    'apostrophe': names('-24 V', "'-24 V"),
    'brackets': base.copyWith(
      continuationLinks: [
        base.continuationLinks.first,
        const ContinuationLink(id: 'low', label: '24 V [A]', scope: 'B'),
      ],
    ),
    'suffix': base.copyWith(
      components: [...base.components, literal.component],
      continuationLinks: [
        ...base.continuationLinks,
        const ContinuationLink(id: 'a_literal', label: '24 V [A]'),
      ],
      pages: [
        ...base.pages,
        suppliedSheet(
          'third',
          '3',
          literal.device,
          geometryFor(literal.device).ports.single.id,
          link: 'a_literal',
        ),
      ],
    ),
  };
}

EcadProject previewConflict(String language, String original) {
  final base = addressScene(AddressCase.scope, language);
  final a = base.pages.first, b = base.pages.last;
  return base.copyWith(
    continuationLinks: [
      ContinuationLink(id: 'zz_high', label: original),
      const ContinuationLink(id: 'low', label: '5 V'),
    ],
    pages: [
      a.copyWith(
        devices: [
          a.devices.single,
          b.devices.single.copyWith(position: const Vec2(480, 450)),
        ],
        continuations: [
          a.continuations.single.copyWith(linkId: 'zz_high'),
          b.continuations.single.copyWith(position: const Vec2(120, 450)),
        ],
        wires: [...a.wires, ...b.wires],
      ),
    ],
  );
}

EcadProject relativeReference(
  String language, {
  required bool collision,
  bool block = false,
  String name = '24 V',
  bool scoped = true,
}) {
  final base = addressScene(AddressCase.scope, language);
  final context = StructureContext(functionPath: ['A']);
  final first = base.pages.first;
  final device = first.devices.single;
  final ref = ComponentReference(localDesignation: 'XA', context: context);
  return base.copyWith(
    continuationFormat: '{address.short}',
    components: [
      base.components.first.copyWith(reference: ref, designation: null),
      if (collision)
        base.components.last.copyWith(
          reference: ComponentReference(localDesignation: 'XA'),
          designation: null,
        )
      else
        base.components.last,
    ],
    continuationLinks: [
      ContinuationLink(id: 'high', label: name, scope: scoped ? 'A' : ''),
      ContinuationLink(
        id: 'low',
        label: scoped ? name : '5 V',
        scope: scoped ? 'B' : '',
      ),
    ],
    pages: [
      suppliedSheet(
        first.id,
        first.number,
        block ? blockOccurrence(device) : device,
        block ? 'block_port' : '1',
        link: 'high',
      ).copyWith(structure: context),
      base.pages.last,
      Sheet(
        id: 'source',
        number: '3',
        name: 'Source',
        structure: context,
        continuations: const [
          ContinuationMarker(
            id: 'source_marker',
            linkId: 'high',
            position: Vec2(200, 200),
          ),
        ],
      ),
    ],
  );
}

EcadProject remoteFunction(String language, String format) {
  final base = relativeReference(language, collision: false);
  final a = base.components.first, b = base.components.last;
  final model =
      Connector.of(a)!.insertPin(b.electrical!, designation: '2').component;
  final local = base.pages[1], source = base.pages.last;
  return base.copyWith(
    continuationFormat: format,
    components: [model],
    pages: [
      base.pages.first,
      source.copyWith(
        devices: [local.devices.single.copyWith(componentId: a.id)],
        continuations: [...source.continuations, ...local.continuations],
        wires: local.wires,
      ),
    ],
  );
}

EcadProject unplacedTier(String language) {
  final base = printedForms(language);
  return base.copyWith(
    components: base.components.take(2).toList(),
    pages: [base.pages.first],
    continuationLinks: [base.continuationLinks.first],
  );
}

EcadProject shortShadow(String language) {
  final base = relativeReference(language, collision: false);
  final context = StructureContext(functionPath: ['B']);
  final second = base.components.last;
  final model = second.electrical!;
  final sheet = base.pages[1];
  return base.copyWith(
    components: [
      base.components.first,
      second.copyWith(
        reference: ComponentReference(context: context, localDesignation: 'XA'),
        designation: null,
        electrical: model.copyWith(
          terminals: [model.terminals.single.copyWith(designation: '2')],
        ),
      ),
    ],
    pages: [
      base.pages.first,
      sheet.copyWith(
        structure: context,
        devices: [blockOccurrence(sheet.devices.single, portId: '1')],
      ),
      base.pages.last,
    ],
  );
}

EcadProject localPortShadow(
  String language, {
  required String pin,
  required bool block,
}) {
  final base = relativeReference(language, collision: false, block: block);
  final first = base.components.first, second = base.components.last;
  Component named(Component c, String name) => c.copyWith(
    electrical: c.electrical!.copyWith(
      terminals: [c.electrical!.terminals.single.copyWith(designation: name)],
    ),
  );
  final local = base.pages[1];
  final source = base.pages.last;
  return base.copyWith(
    components: [
      named(first, pin),
      named(second, '2').copyWith(
        reference: ComponentReference(localDesignation: 'XA'),
        designation: null,
      ),
    ],
    pages: [
      base.pages.first,
      source.copyWith(
        devices: [blockOccurrence(local.devices.single, portId: pin)],
        continuations: [...source.continuations, ...local.continuations],
        wires: [
          local.wires.single.copyWith(
            to: TerminalRef(deviceId: local.devices.single.id, portId: pin),
          ),
        ],
      ),
    ],
  );
}

EcadProject printedForms(String language) {
  final tiers = [
    for (final id in ['a', 'b'])
      createTerminalComponent(
        componentId: 'terminal_$id',
        deviceId: 'tier_$id',
        stripId: 'strip_$id',
        number: '1',
        position: const Vec2(480, 300),
      ),
  ];
  const labels = [
    '-24 V',
    "'-24 V",
    "''-24 V",
    '1',
    '-X 1',
    '-X 1:1',
    "'-24 V [2]",
  ];
  final plugs = [
    for (var i = 0; i < labels.length; i++) _plug('plug$i', '-XP$i'),
  ];
  return EcadProject(
    id: 'forms',
    name: 'Forms',
    documentLanguage: language,
    terminalStrips: [
      for (final (i, label) in ['X  1', 'X 1'].indexed)
        TerminalStrip(
          id: i == 0 ? 'strip_a' : 'strip_b',
          reference: ComponentReference(localDesignation: label),
        ),
    ],
    components: [
      for (final part in [...tiers, ...plugs]) part.component,
    ],
    continuationLinks: [
      const ContinuationLink(id: 'supply_a', label: '24 V'),
      const ContinuationLink(id: 'supply_b', label: '5 V'),
      for (final (i, label) in labels.indexed)
        ContinuationLink(id: 'feed$i', label: label),
    ],
    pages: [
      suppliedSheet('left', '1', tiers.first.device, 'top', link: 'supply_a'),
      suppliedSheet(
        'right',
        '2',
        tiers.last.device,
        'bottom',
        link: 'supply_b',
      ),
      for (final (i, part) in plugs.indexed)
        suppliedSheet('page$i', '${i + 3}', part.device, '1', link: 'feed$i'),
    ],
  );
}

EcadProject nameCollision(
  String language, {
  required bool accent,
  required bool block,
}) {
  final base = printedForms(language);
  final tier = base.pages.first, plug = base.pages[2], supply = base.pages[3];
  final device = plug.devices.single;
  final part = base.componentById(device.componentId)!;
  final strip = base.terminalStrips.first;
  return base.copyWith(
    terminalStrips: [
      strip.copyWith(
        reference: ComponentReference(
          localDesignation: accent ? 'Ve\u030ctev' : 'X  1',
        ),
      ),
    ],
    components: [
      base.components.first,
      part.copyWith(designation: accent ? '-Větev' : '-X 1'),
      base.components[3],
    ],
    continuationLinks: [
      base.continuationLinks.first,
      base.continuationLinks[2],
      ContinuationLink(id: 'feed1', label: accent ? '-Větev' : '-X\u00a01'),
    ],
    pages: [
      tier,
      if (block)
        suppliedSheet(
          plug.id,
          plug.number,
          blockOccurrence(device),
          'block_port',
          link: 'feed0',
        )
      else
        plug,
      supply,
    ],
  );
}

EcadProject blockReference(String language) {
  final base = terminalProject(const {'upper': Vec2(480, 300)});
  final engine = ProjectEngine(base)..execute(
    TerminalStripIndex(
      base,
    ).addLevel(base.components.single.id, 2).commandsFor(base),
  );
  final p = engine.project;
  final upper = p.pages.single.devices.single;
  final f = p.components.single.electrical!.functions.last;
  final lower = upper.copyWith(
    id: 'lower',
    functionId: f.id,
    symbol: TerminalSymbolSpec(terminalId: f.terminalIds.single),
  );
  final qualifier = Msg.reportUnassignedSide.render(language);
  return p.copyWith(
    documentLanguage: language,
    continuationFormat: '{device}:{pin}',
    continuationLinks: [
      const ContinuationLink(id: 'upper_net', label: '24 V', scope: 'A'),
      const ContinuationLink(id: 'lower_net', label: '24 V', scope: 'B'),
      ContinuationLink(id: 'literal', label: '-X1:1@2:-X1:1@2 [$qualifier]'),
    ],
    pages: [
      suppliedSheet('upper_sheet', '10', upper, 'top', link: 'upper_net'),
      suppliedSheet(
        'lower_sheet',
        '20',
        lower,
        'bottom',
        link: 'lower_net',
      ).copyWith(locked: true),
      suppliedSheet(
        'landing_sheet',
        '30',
        blockOccurrence(lower, id: 'landing'),
        'block_port',
        link: 'lower_net',
        glyph: ContinuationGlyph.arrow,
      ),
      Sheet(
        id: 'literal_sheet',
        number: '40',
        name: 'Auxiliary',
        continuations: const [
          ContinuationMarker(
            id: 'literal_marker',
            linkId: 'literal',
            position: Vec2(120, 300),
          ),
        ],
      ),
    ],
  );
}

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
