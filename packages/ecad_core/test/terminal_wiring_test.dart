// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

BridgeEnd _end(Component c) =>
    BridgeEnd(c.id, c.electrical!.terminals.first.id);

extension on ProjectEngine {
  WiringReports get reports => WiringReports(project);
  TerminalStripIndex get index => TerminalStripIndex(project);
  void apply(TerminalStripEdit edit) => execute(edit.commandsFor(project));
}

void main() {
  test(
    'a neutral terminal carrying a protective supply reports the conflict',
    () {
      final p = terminalProject(const {'a': Vec2(200, 300)});
      final n = createTerminalComponent(
        componentId: 'n',
        deviceId: 'neutral',
        stripId: 'strip',
        position: const Vec2(400, 300),
        number: '2',
        kind: DeviceKind.termN,
      );
      final source = p.copyWith(
        documentLanguage: 'en',
        components: [...p.components, n.component],
        continuationLinks: const [ContinuationLink(id: 'supply', label: 'PE')],
        pages: [
          p.pages.single.copyWith(
            devices: [...p.pages.single.devices, n.device],
            continuations: const [
              ContinuationMarker(
                id: 'input',
                linkId: 'supply',
                position: Vec2(200, 100),
                direction: PortSide.bottom,
                glyph: ContinuationGlyph.earth,
              ),
            ],
          ),
        ],
        electricalLinks: ElectricalLinks(
          bridges: [
            TerminalBridge(_end(p.components.single), _end(n.component)),
          ],
        ),
      );
      expect(
        validateProject(source).map((d) => d.code),
        contains('incompatible_protective_contact'),
      );
      final row = buildWiringTable(source, BomReportKind.terminals).rows.last;
      expect(row.cells[5], 'PE');
      expect(row.cells[6], 'Incompatible contacts');
      expect(WiringReports(source).terminals.last.protective, isFalse);
    },
  );

  test(
    'a potential reaches a bridged level and a mated pin without their own wire',
    () {
      final p = contactProject(linked: true);
      final sheet = p.pages.single;
      final source = p.copyWith(
        continuationLinks: const [
          ContinuationLink(id: 'supply', label: '24 V'),
        ],
        pages: [
          sheet.copyWith(
            continuations: const [
              ContinuationMarker(
                id: 'input',
                linkId: 'supply',
                position: Vec2(200, 100),
                direction: PortSide.bottom,
                glyph: ContinuationGlyph.potential,
              ),
            ],
            wires: [
              for (final device in [sheet.devices.first, sheet.devices[2]])
                Wire(
                  id: 'feed_${device.id}',
                  from: const ContinuationRef(markerId: 'input'),
                  to: TerminalRef(
                    deviceId: device.id,
                    portId: geometryFor(device).ports.first.id,
                  ),
                ),
            ],
          ),
        ],
      );
      final row =
          buildWiringTable(source, BomReportKind.potentials).rows.single;
      expect(row.cells[0], '24 V');
      expect(row.cells[3].split(', '), containsAll(['-X1:2', '-F:1']));
      expect(row.componentIds, unorderedEquals(p.components.map((c) => c.id)));
      expect(WiringReports(source).connections, hasLength(2));
    },
  );

  test(
    'rail order and levels follow moves, reserves and undo without duplicating bodies',
    () {
      const article = Article(
        id: 'body',
        name: 'Feed',
        unit: QuantityUnit.piece,
        dimensionsMm: DimensionsMm(width: 5.2),
      );
      final p = terminalProject(const {
        'a': Vec2(200, 300),
        'b': Vec2(500, 300),
      });
      final first = p.components.first;
      final engine = ProjectEngine(
        p.copyWith(
          articles: [article],
          components: [
            first.copyWith(
              articleId: 'body',
              terminal: first.terminal!.copyWith(number: '10'),
            ),
            p.components.last,
          ],
        ),
      );
      engine.apply(engine.index.addLevel(first.id, 3));
      engine.apply(
        engine.index.addReserves('strip', count: 1, articleId: 'body'),
      );
      List<String> keys() =>
          engine.reports.terminals.map((t) => t.tier.key).toList();
      expect(keys(), ['2', '10', '10@3', '11']);
      final layout = engine.reports.strips.single;
      expect(layout.reserves, 1);
      expect(layout.bodies, hasLength(3));
      expect(layout.unknownWidths, 1);
      expect(layout.knownWidthMm, 10.4);
      final rows = engine.reports.terminals;
      expect(rows.map((t) => t.position), [1, 2, 2, 3]);
      expect(rows[1].body, same(rows[2].body));
      expect(rows[1].contacts, hasLength(2));
      expect(rows[2].contacts.single.occurrences, isEmpty);
      expect(rows[2].designation, endsWith(':10@3'));
      expect(rows.last.contacts.single.occurrences, isEmpty);
      expect(rows.last.body.assignment.installedReserve, isTrue);
      engine.apply(engine.index.moveBefore(first.id, 'component_b'));
      expect(keys(), ['10', '10@3', '2', '11']);
      engine.undo();
      expect(keys(), ['2', '10', '10@3', '11']);
      engine.redo();
      expect(keys(), ['10', '10@3', '2', '11']);
    },
  );

  test('each clamp keeps all directly wired targets after symbol rotation', () {
    final p = terminalProject(const {'a': Vec2(300, 300)});
    final sheet = p.pages.single;
    final terminal = sheet.devices.single;
    final symbol = terminal.symbol as TerminalSymbolSpec;
    final ports = ['top', 'top', 'bottom', 'left', 'right'];
    final devices = [
      for (final (i, _) in ports.indexed)
        block('d$i', Vec2(120 + i * 120.0, 100), PortSide.bottom),
    ];
    final project = p.copyWith(
      components: [...p.components, ...devices.map(syntheticComponent)],
      pages: [
        sheet.copyWith(
          devices: [
            terminal.copyWith(
              rotation: 90,
              symbol: symbol.copyWith(sides: PortSide.values.toSet()),
            ),
            ...devices,
          ],
          wires: [
            for (final (i, port) in ports.indexed)
              Wire(
                id: 'w$i',
                from: TerminalRef(deviceId: 'a', portId: port),
                to: TerminalRef(deviceId: 'd$i', portId: 'port'),
                crossSectionMm2: i + 1.0,
              ),
          ],
        ),
      ],
    );
    final rows = WiringReports(project);
    final only = rows.terminals.single;
    expect(only.contacts, hasLength(4));
    expect(only.tier.wireEnds, 5);
    expect(rows.nets, hasLength(1));
    expect(only.contacts.map((c) => c.label), ['1', '2', '3', '4']);
    for (final c in only.contacts) {
      final expected = [
        for (final (i, port) in ports.indexed)
          if (c.portId == port) ('-d$i', i + 1.0),
      ];
      expect(
        c.ends.map(
          (e) => (e.opposite.designation, e.connection.crossSectionMm2),
        ),
        unorderedEquals(expected),
      );
      expect(
        c.ends.every((e) => e.point.designation == only.designation),
        isTrue,
      );
      expect(rows.contacts, contains(same(c)));
    }
    expect(only.contacts.clear, throwsUnsupportedError);
  });

  test(
    'bridge kinds and protective supply follow direct neighbours only on their own level',
    () {
      final p = terminalProject(const {
        'a': Vec2(200, 300),
        'b': Vec2(400, 300),
        'c': Vec2(600, 300),
      });
      final sheet = p.pages.single;
      final [a, b, c] = p.components;
      final engine = ProjectEngine(
        p.copyWith(
          continuationLinks: const [
            ContinuationLink(id: 'supply', label: 'PE'),
          ],
          pages: [
            sheet.copyWith(
              continuations: const [
                ContinuationMarker(
                  id: 'input',
                  linkId: 'supply',
                  position: Vec2(200, 100),
                  direction: PortSide.bottom,
                  glyph: ContinuationGlyph.earth,
                ),
              ],
            ),
          ],
          electricalLinks: ElectricalLinks(
            bridges: [
              TerminalBridge(_end(b), _end(a), kind: BridgeKind.busbar),
              TerminalBridge(_end(b), _end(c), kind: BridgeKind.saddle),
            ],
          ),
        ),
      );
      engine.apply(engine.index.addLevel(b.id, 2));
      final [one, two, upper, three] = engine.reports.terminals;
      expect(one.bridges.single.opposite, _end(b));
      expect(one.bridges.single.kind, BridgeKind.busbar);
      expect(two.bridges.map((b) => b.designation), [
        one.designation,
        three.designation,
      ]);
      expect(two.bridges.map((b) => b.position), [1, 2]);
      expect(two.bridges.map((b) => b.chain), [1, 1]);
      expect(three.bridges.single.kind, BridgeKind.saddle);
      expect(three.bridges.single.opposite, _end(b));
      expect(upper.bridges, isEmpty);
      expect(upper.protective, isFalse);
      expect(upper.potential, isNull);
      expect(one.tier.wireEnds, 1);
      expect(
        one.contacts.expand((c) => c.ends).single.opposite.link!.label,
        'PE',
      );
      expect(two.contacts.expand((c) => c.ends), isEmpty);
      for (final t in [one, two, three]) {
        expect(t.protective, isFalse);
        expect(t.incompatible, isFalse);
        expect(t.potential?.name, 'PE');
      }
      expect(three.tier.wireEnds, 0);
      expect(engine.reports.connections.single.drawn, isFalse);
      expect(engine.reports.connections.single.automatic, isTrue);
    },
  );

  test(
    'connector rows preserve free pins and match a counterpart by pin name, not position',
    () {
      final p = contactProject(linked: true);
      final engine = ProjectEngine(p);
      final first = engine.reports.pins.singleWhere(
        (r) => r.connector.id == 'M',
      );
      final peer = first.mate!;
      expect(first.contacts.single.ends, isEmpty);
      final seed = createBuiltinComponent(
        componentId: 'extra',
        deviceId: 'unused',
        kind: DeviceKind.plugM,
        designation: '-Extra',
        position: Vec2.zero,
      );
      engine.execute([
        first.connector.insertPin(
          seed.component.electrical!,
          designation: 'PE',
        ),
      ]);
      final plug = LinkIndex(engine.project).connectors['M']!;
      final extra = plug.pin('PE')!;
      engine.execute([
        plug.moveBefore(extra.terminal.id, first.pin.terminal.id),
      ]);
      final rows =
          engine.reports.pins.where((r) => r.connector.id == 'M').toList();
      expect(rows.map((r) => r.position), [1, 2]);
      expect(rows.first.counterpart!.id, 'F');
      expect(rows.first.mate, isNull);
      expect(rows.first.protective, isTrue);
      expect(rows.first.contacts.single.occurrences, isEmpty);
      expect(rows.last.mate!.terminal.id, peer.terminal.id);
      expect(rows.last.contacts.single.terminalId, first.pin.terminal.id);
      engine.undo();
      engine.undo();
      expect(engine.reports.pins, hasLength(2));
      expect(engine.reports.pins.every((r) => r.mate != null), isTrue);
    },
  );
}
