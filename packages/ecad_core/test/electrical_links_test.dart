// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/src/model.dart' show projectFileSizeBound;
import 'package:test/test.dart';

import 'support.dart';

EcadProject _strip([int size = 5]) => terminalProject({
  for (var i = 0; i < size; i++) 'd$i': Vec2(200 + 100.0 * i, 300),
});

BridgeEnd _end(EcadProject project, int i, {bool upper = false}) {
  final c = project.components[i];
  final pins = c.electrical!.terminals;
  return BridgeEnd(c.id, upper ? pins.last.id : pins.first.id);
}

Component _plug(String id, DeviceKind kind, List<String> labels) => Component(
  id: id,
  designation: '-$id',
  electrical: ElectricalModel(
    terminals: [
      for (final (i, label) in labels.indexed)
        ComponentTerminal(id: 't${id}_$i', designation: label),
    ],
    functions: [
      for (var i = 0; i < labels.length; i++)
        ComponentFunction.fromSymbol(
          id: 'f${id}_$i',
          kind: kind,
          terminalIds: ['t${id}_$i'],
        ),
    ],
  ),
);
EcadProject _plugs() {
  final p = _strip(0);
  return p.copyWith(
    components: [
      _plug('M', DeviceKind.plugM, ['10', '1', '2']),
      _plug('F', DeviceKind.plugF, ['2', '10', '3']),
      _plug('G', DeviceKind.plugF, ['2']),
      _plug('P', DeviceKind.plugPair, ['1']),
    ],
  );
}

EcadProject _feed(
  EcadProject project,
  List<String?> labels, {
  bool earth = false,
}) {
  final sheet = project.pages.single;
  final devices = sheet.devices;
  return project.copyWith(
    continuationLinks: [
      for (final (i, label) in labels.indexed)
        ContinuationLink(
          id: 'link$i',
          label: label ?? 'Out$i',
          scope: 'zone$i',
        ),
    ],
    pages: [
      sheet.copyWith(
        continuations: [
          for (final (i, label) in labels.indexed)
            ContinuationMarker(
              id: 'm$i',
              linkId: 'link$i',
              position: Vec2(devices[i].position.x, 120),
              direction: PortSide.bottom,
              glyph:
                  label == null
                      ? ContinuationGlyph.arrow
                      : earth
                      ? ContinuationGlyph.earth
                      : ContinuationGlyph.potential,
            ),
        ],
        wires: [
          for (final (i, _) in labels.indexed)
            Wire(
              id: 'w$i',
              from: ContinuationRef(markerId: 'm$i'),
              to: TerminalRef(
                deviceId: devices[i].id,
                portId: geometryFor(devices[i]).ports.first.id,
              ),
              crossSectionMm2: i == 0 ? 2.5 : null,
            ),
        ],
      ),
    ],
  );
}

Matcher _code(String code) =>
    isA<EcadException>().having((e) => e.code, 'code', code);
EcadProject _read(EcadProject p) =>
    EcadProject.fromJson(jsonDecode(jsonEncode(p.toJson())));
EcadCommand _command(EcadCommand c) =>
    EcadCommand.fromJson(jsonDecode(jsonEncode(c.toJson())));

void main() {
  _linkChecks();
  test(
    'changing a mate drops its former potential before checking the new supply',
    () {
      final p = contactProject();
      final other = createBuiltinComponent(
        componentId: 'G',
        deviceId: 'pinG',
        kind: DeviceKind.plugF,
        designation: '-G',
        position: const Vec2(800, 300),
      );
      final source = _feed(
        p.copyWith(
          components: [...p.components, other.component],
          pages: [
            p.pages.single.copyWith(
              devices: [...p.pages.single.devices.skip(2), other.device],
            ),
          ],
        ),
        [null, 'L', 'N'],
      );
      final e = ProjectEngine(source)
        ..execute([const PairConnectors(ConnectorPair('M', 'F'))]);
      String? value() =>
          PotentialIndex(
            e.project,
          ).ofWire(source.pages.single.wires.first)?.name;
      expect(value(), 'L');
      e.execute([const PairConnectors(ConnectorPair('M', 'G'))]);
      expect(value(), 'N');
      expect(LinkIndex(e.project).counterpart('F'), isNull);
      e.undo();
      expect(value(), 'L');
      e.redo();
      expect(value(), 'N');
    },
  );

  test(
    'an upper bridge follows its terminal through a changed level and a block copy',
    () {
      final e = ProjectEngine(_strip(2));
      for (final c in e.project.components) {
        e.execute(
          TerminalStripIndex(
            e.project,
          ).addLevel(c.id, 2).commandsFor(e.project),
        );
      }
      for (final (i, c) in e.project.components.indexed) {
        final f = c.electrical!.functions.last;
        e.execute([
          AddDevice(
            'sheet',
            Device(
              id: 'upper$i',
              componentId: c.id,
              functionId: f.id,
              position: Vec2(480 + 100.0 * i, 300),
              symbol: TerminalSymbolSpec(
                terminalId: f.terminalIds.single,
                sides: const {PortSide.top, PortSide.bottom},
              ),
            ),
          ),
        ]);
      }
      final p = e.project;
      final edge = TerminalBridge(
        _end(p, 0, upper: true),
        _end(p, 1, upper: true),
      );
      e.execute([AddTerminalBridge(edge)]);
      final first = p.components.first;
      e.execute([
        UpdateComponent(
          first.withTerminalLevel(first.electrical!.functions.last.id, 3),
        ),
      ]);
      expect(LinkIndex(e.project).address(edge.a), endsWith('@3'));
      final selection = SchematicSelection.capture(e.project, p.pages.single, {
        'upper0',
        'upper1',
      });
      final target = _strip(0);
      final copy =
          selection
              .prepareBlock(target, target.pages.single, sameDocument: false)
              .preview;
      final links = LinkIndex(copy);
      final ends = links.chains.single.ends;
      expect(ends.map(links.address), [endsWith('@3'), endsWith('@2')]);
      expect(
        ends.map((end) => end.terminalId),
        isNot(contains(edge.a.terminalId)),
      );
      expect(links.contacts.neighbors(_end(copy, 0).terminalId), isEmpty);
      expect(
        projectFileSizeBound(copy),
        greaterThanOrEqualTo(utf8.encode(jsonEncode(copy)).length),
      );
    },
  );

  test(
    'unknown bridge types and missing owners cannot silently create links',
    () {
      final p = _strip(2);
      final bridge = TerminalBridge(_end(p, 0), _end(p, 1));
      expect(
        () => TerminalBridge.fromJson({...bridge.toJson(), 'kind': 'unknown'}),
        throwsA(_code('invalid_schema')),
      );
      final bad = p.copyWith(
        electricalLinks: ElectricalLinks(
          bridges: [
            TerminalBridge(bridge.a, BridgeEnd('missing', bridge.b.terminalId)),
          ],
        ),
      );
      expect(
        () => requireValidProject(_read(bad)),
        throwsA(_code('invalid_bridge_ends')),
      );
    },
  );

  test(
    'the protective contact may be on a wired terminal beyond the bridge',
    () {
      final p = _strip(2);
      final pe = createTerminalComponent(
        componentId: 'pe',
        deviceId: 'ground',
        stripId: 'strip',
        position: const Vec2(200, 150),
        number: '3',
        kind: DeviceKind.termPe,
      );
      final source = p.copyWith(
        components: [...p.components, pe.component],
        pages: [
          p.pages.single.copyWith(
            devices: [...p.pages.single.devices, pe.device],
          ),
        ],
      );
      final connect = AddTerminalBridge(TerminalBridge(_end(p, 0), _end(p, 1)));
      final e = ProjectEngine(source)..execute([connect]);
      expect(LinkReport(e.project).bridges().single['protective'], isTrue);
      expect(
        validateProject(
          e.project,
        ).where((d) => d.code == 'check_protective_contact'),
        hasLength(2),
      );
      final n = createTerminalComponent(
        componentId: 'neutral',
        deviceId: 'neutralDevice',
        stripId: 'strip',
        position: const Vec2(300, 150),
        number: '4',
        kind: DeviceKind.termN,
      );
      final both = source.copyWith(
        components: [...source.components, n.component],
        pages: [
          source.pages.single.copyWith(
            devices: [...source.pages.single.devices, n.device],
          ),
        ],
      );
      expect(
        () => ProjectEngine(both).execute([connect]),
        throwsA(_code('link_potential_conflict')),
      );
    },
  );

  test(
    'a connector reports a missing PE contact even when no pin can mate',
    () {
      final p = _strip(0).copyWith(
        components: [
          _plug('M', DeviceKind.plugM, ['PE']),
          _plug('F', DeviceKind.plugF, ['1']),
        ],
      );
      final e = ProjectEngine(p)
        ..execute([const PairConnectors(ConnectorPair('M', 'F'))]);
      expect(LinkIndex(e.project).contacts.terminals, isEmpty);
      expect(
        validateProject(e.project).map((d) => d.code),
        containsAll(['check_protective_contact', 'missing_connector_pin']),
      );
      expect(
        LinkReport(e.project).pins(componentId: 'M').single['protective'],
        isTrue,
      );
      e.execute([const UnpairConnector('F')]);
      expect(
        validateProject(
          e.project,
        ).where((d) => d.code == 'check_protective_contact'),
        isEmpty,
      );
    },
  );

  test(
    'links stay on one strip and never join isolated levels of one body',
    () {
      final p = _strip(3);
      final strip = TerminalStrip(
        id: 'other',
        reference: ComponentReference(localDesignation: 'X2'),
      );
      final other = p.copyWith(
        terminalStrips: [...p.terminalStrips, strip],
        components: [
          ...p.components.take(2),
          p.components.last.copyWith(
            terminal: TerminalAssignment(stripId: 'other', number: '1'),
          ),
        ],
      );
      final e = ProjectEngine(other);
      expect(
        () => e.execute([
          AddTerminalBridge(TerminalBridge(_end(p, 0), _end(p, 2))),
        ]),
        throwsA(_code('invalid_bridge_ends')),
      );
      expect(
        () => e.execute([const UnpairConnector('component_d0')]),
        throwsA(_code('invalid_connector')),
      );
      e.execute(
        TerminalStripIndex(
          other,
        ).addLevel('component_d0', 2).commandsFor(other),
      );
      final a = _end(e.project, 0),
          b = _end(e.project, 0, upper: true),
          c = _end(e.project, 1);
      expect(
        () => e.execute([
          AddTerminalBridge(TerminalBridge(a, c)),
          AddTerminalBridge(TerminalBridge(c, b)),
        ]),
        throwsA(_code('invalid_bridge_ends')),
      );
    },
  );

  test(
    'a paired contact follows a rename and rejects a conflicting new match',
    () {
      final p = contactProject();
      final sides = p.pages.single.devices.skip(2).toList();
      final base = _feed(
        p.copyWith(pages: [p.pages.single.copyWith(devices: sides)]),
        ['L', 'N'],
      );
      final e = ProjectEngine(base);
      const pair = PairConnectors(ConnectorPair('M', 'F'));
      expect(
        () => e.execute([pair]),
        throwsA(_code('link_potential_conflict')),
      );
      final f = base.components.last;
      final pin = f.electrical!.terminals.single;
      final changed = f.copyWith(
        electrical: f.electrical!.copyWith(
          terminals: [pin.copyWith(designation: '2')],
        ),
      );
      e.execute([UpdateComponent(changed), pair]);
      expect(LinkIndex(e.project).missing, hasLength(2));
      expect(
        () => e.execute([UpdateComponent(f)]),
        throwsA(_code('link_potential_conflict')),
      );
      e.execute([UpdateComponent(changed.copyWith(designation: '-F5'))]);
      expect(
        LinkIndex(e.project).counterpart('M')!.component.designation,
        '-F5',
      );
    },
  );

  test(
    'pin order inserts new numbers by their predecessor without moving another family',
    () {
      final p = _strip(0).copyWith(
        components: [
          _plug('M', DeviceKind.plugPair, ['3', '2', '1']),
        ],
      );
      final e = ProjectEngine(p);
      for (final label in ['4', '0', 'PE']) {
        final seed = _plug('new$label', DeviceKind.plugPair, ['1']);
        final c = LinkIndex(e.project).connectors['M']!;
        e.execute([c.insertPin(seed.electrical!, designation: label)]);
      }
      expect(LinkReport(e.project).pins().map((p) => p['pin']), [
        '0',
        '3',
        '4',
        '2',
        '1',
        'PE',
      ]);
      expect(LinkIndex(e.project).counterpart('M'), isNull);
    },
  );

  test(
    'an installed reserve is occupied by a bridge even without a drawing symbol',
    () {
      final p = _strip(2);
      final first = p.components.first;
      final only = p.copyWith(
        components: [
          first.copyWith(
            terminal: first.terminal!.copyWith(installedReserve: true),
          ),
          p.components.last,
        ],
        pages: [
          p.pages.single.copyWith(devices: [p.pages.single.devices.last]),
        ],
      );
      final e = ProjectEngine(only)
        ..execute([AddTerminalBridge(TerminalBridge(_end(p, 0), _end(p, 1)))]);
      expect(
        validateProject(
          e.project,
        ).where((d) => d.code == 'connected_terminal_reserve'),
        hasLength(1),
      );
      expect(
        TerminalStripIndex(e.project).layouts.single.levels.first.wireEnds,
        0,
      );
    },
  );

  test(
    'a chain has two identified ends per edge and splits in strip order',
    () {
      final p = _strip();
      final row = [for (var i = 0; i < 5; i++) _end(p, i)];
      final engine = ProjectEngine(p);
      final edges = [
        for (var i = 0; i < 3; i++)
          TerminalBridge(row[i + 1], row[i], kind: BridgeKind.saddle),
      ];
      engine.execute([
        for (final edge in edges.reversed) _command(AddTerminalBridge(edge)),
      ]);
      expect(p.sameContent(engine.project), isFalse);
      final stored = _read(engine.project);
      expect(stored.sameContent(engine.project), isTrue);
      expect(LinkIndex(stored).chains.single.ends, row.take(4));
      expect(
        LinkIndex(stored).chains.single.bridges.first.kind,
        BridgeKind.saddle,
      );
      final inverse = TerminalBridge(row[1], row[2], kind: BridgeKind.saddle);
      engine.execute([_command(RemoveTerminalBridge(inverse))]);
      final split = LinkIndex(engine.project).chains;
      expect(split.map((c) => c.number), [1, 2]);
      expect(split.first.ends, row.take(2));
      expect(split.last.ends, row.skip(2).take(2));
      engine.undo();
      engine.execute([_command(BypassBridgeMember(row[1]))]);
      expect(LinkIndex(engine.project).chains.single.ends, [
        row[0],
        row[2],
        row[3],
      ]);
      engine.undo();
      expect(engine.project.sameContent(stored), isTrue);
      engine.redo();
      expect(
        LinkIndex(engine.project).chains.single.bridges.first.kind,
        BridgeKind.saddle,
      );
    },
  );

  test(
    'mismatched owners, repeats, branches, cycles and implicit bypasses fail atomically',
    () {
      final p = _strip();
      final e = ProjectEngine(p);
      final r = [for (var i = 0; i < 5; i++) _end(p, i)];
      e.execute([
        AddTerminalBridge(TerminalBridge(r[0], r[1])),
        AddTerminalBridge(TerminalBridge(r[1], r[2], kind: BridgeKind.wire)),
      ]);
      final before = e.project;
      for (final (cmd, error) in <(EcadCommand, String)>[
        (AddTerminalBridge(TerminalBridge(r[0], r[0])), 'invalid_bridge_ends'),
        (
          AddTerminalBridge(
            TerminalBridge(r[0], BridgeEnd(r[2].componentId, r[3].terminalId)),
          ),
          'invalid_bridge_ends',
        ),
        (AddTerminalBridge(TerminalBridge(r[1], r[0])), 'duplicate_bridge'),
        (AddTerminalBridge(TerminalBridge(r[2], r[0])), 'bridge_cycle'),
        (AddTerminalBridge(TerminalBridge(r[1], r[4])), 'branching_bridge'),
        (BypassBridgeMember(r[1]), 'invalid_bridge_bypass'),
        (BypassBridgeMember(r[0]), 'invalid_bridge_bypass'),
      ]) {
        expect(() => e.execute([cmd]), throwsA(_code(error)));
        expect(e.project, same(before));
      }
      e.execute([
        DeleteDevices('sheet', {'d1'}),
        DeleteComponent(r[1].componentId),
      ]);
      expect(e.project.electricalLinks.isEmpty, isTrue);
      expect(e.project.toJson(), isNot(contains('electricalLinks')));
      e.execute([AddComponent(p.components[1])]);
      expect(LinkIndex(e.project).chains, isEmpty);
    },
  );

  test(
    'upper tiers keep their own node after renumbering and cannot be dropped while bridged',
    () {
      final e = ProjectEngine(_strip(2));
      for (final c in e.project.components) {
        final edit = TerminalStripIndex(e.project).addLevel(c.id, 2);
        e.execute(edit.commandsFor(e.project));
      }
      final p = e.project;
      final edge = TerminalBridge(
        _end(p, 0, upper: true),
        _end(p, 1, upper: true),
      );
      e.execute([AddTerminalBridge(edge)]);
      final strips = TerminalStripIndex(e.project);
      expect(strips.layouts.single.levels.last.inUse, isTrue);
      final first = p.components.first;
      e.execute([
        UpdateComponent(
          first.copyWith(terminal: first.terminal!.copyWith(number: '77')),
        ),
      ]);
      final links = LinkIndex(e.project);
      expect(links.address(edge.a), contains('77'));
      expect(
        links.contacts.joins(edge.a.terminalId, edge.b.terminalId),
        isTrue,
      );
      expect(links.contacts.neighbors(_end(p, 0).terminalId), isEmpty);
      expect(
        SchematicSelection.capture(e.project, p.pages.single, {
          'd0',
          'd1',
        }).data.electricalLinks.isEmpty,
        isTrue,
      );
    },
  );

  test(
    'block copies preserve only selected edges and allocate both new identities',
    () {
      final p = _strip();
      final e = ProjectEngine(p)..execute([
        for (var i = 0; i < 4; i++)
          AddTerminalBridge(TerminalBridge(_end(p, i), _end(p, i + 1))),
      ]);
      final cut = SchematicSelection.capture(e.project, p.pages.single, {
        'd0',
        'd1',
        'd3',
        'd4',
      });
      expect(cut.data.electricalLinks.bridges, hasLength(2));
      for (final copy in [
        cut.prepareBlock(p, p.pages.single, sameDocument: true),
        cut.prepareCopy(p, p.pages.single, sameDocument: true),
      ]) {
        final preview = copy.preview;
        final index = LinkIndex(preview);
        expect(index.chains, hasLength(2));
        for (final row in index.chains) {
          expect(row.ends, hasLength(2));
          for (final end in row.ends) {
            expect(p.components.any((c) => c.id == end.componentId), isFalse);
            expect(
              index.resolver.components[end.componentId]!.electrical!
                  .terminalById(end.terminalId),
              isNotNull,
            );
          }
        }
      }
      final template = SheetTemplates.capture(e.project, p.pages.single, 'T');
      final commands = SheetTemplates.copyContents(
        p,
        template.sheet,
        Sheet(id: 'copy', number: '2', name: 'Copy'),
        origin: template.content,
        sameDocument: false,
      );
      final result = ProjectEngine(p)..execute(commands.map(_command).toList());
      expect(LinkIndex(result.project).chains.single.ends, hasLength(5));
    },
  );

  test(
    'a bridge carries potential through a floating member without merging wiring or wire sizes',
    () {
      final p = _feed(_strip(3), ['L', null]);
      final a = _end(p, 0), b = _end(p, 1), c = _end(p, 2);
      final edge = TerminalBridge(a, c);
      final e = ProjectEngine(p);
      final wire = p.pages.single.wires.last;
      expect(PotentialIndex(p).ofWire(wire), isNull);
      e.execute([
        AddTerminalBridge(edge),
        AddTerminalBridge(TerminalBridge(c, b)),
      ]);
      final linked = e.project;
      final graph = ConnectivityIndex.build(linked);
      final first =
          graph.netId(graph.portNodes[p.pages.single.wires.first.to])!;
      final second = graph.netId(graph.portNodes[wire.to])!;
      expect(first, isNot(second));
      expect(graph.crossSectionMm2(wire), isNull);
      final volt = PotentialIndex(linked);
      expect(volt.ofWire(wire)?.name, 'L');
      expect(volt.forNet(second)?.source.netId, first);
      expect(volt.atTerminal(c.terminalId)?.distance, 0);
      e.execute([RemoveTerminalBridge(edge)]);
      expect(PotentialIndex(e.project).ofWire(wire), isNull);
      e.undo();
      expect(PotentialIndex(e.project).ofWire(wire)?.name, 'L');
      e.redo();
      expect(PotentialIndex(e.project).ofWire(wire), isNull);
    },
  );

  test(
    'joining sources through a floating member fails and later source changes are diagnosed',
    () {
      final p = _feed(_strip(3), ['L', 'N']);
      final a = _end(p, 0), b = _end(p, 1), c = _end(p, 2);
      final batch = [
        AddTerminalBridge(TerminalBridge(a, c)),
        AddTerminalBridge(TerminalBridge(c, b)),
      ];
      final e = ProjectEngine(p);
      expect(() => e.execute(batch), throwsA(_code('link_potential_conflict')));
      expect(e.project, same(p));
      e.execute([
        UpdateContinuationLink(p.continuationLinks.last.copyWith(label: 'L')),
        ...batch,
      ]);
      expect(PotentialIndex(e.project).conflicts, isEmpty);
      e.execute([UpdateContinuationLink(p.continuationLinks.last)]);
      expect(
        validateProject(e.project).where((d) => d.code == 'potential_conflict'),
        hasLength(1),
      );
      e.execute([RemoveTerminalBridge(batch.last.bridge)]);
      expect(PotentialIndex(e.project).conflicts, isEmpty);
    },
  );

  test(
    'earth always requires checking bonding, contacts and compatibility',
    () {
      final p = _feed(_strip(2), ['Earth', null], earth: true);
      final a = _end(p, 0), b = _end(p, 1);
      final e = ProjectEngine(p)
        ..execute([AddTerminalBridge(TerminalBridge(a, b))]);
      expect(
        PotentialIndex(e.project).atTerminal(b.terminalId)?.source.protective,
        isTrue,
      );
      expect(
        validateProject(
          e.project,
        ).any((d) => d.code == 'check_protective_contact'),
        isTrue,
      );
      e.undo();
      expect(
        validateProject(
          e.project,
        ).any((d) => d.code == 'check_protective_contact'),
        isFalse,
      );
      final pe = createTerminalComponent(
        componentId: 'pe',
        deviceId: 'earth',
        stripId: 'strip',
        position: const Vec2(500, 500),
        number: '4',
        kind: DeviceKind.termPe,
      );
      final live = _feed(_strip(1), ['L']);
      final source = live.copyWith(
        components: [...live.components, pe.component],
      );
      expect(
        () => ProjectEngine(source).execute([
          AddTerminalBridge(TerminalBridge(_end(source, 0), _end(source, 1))),
        ]),
        throwsA(_code('link_potential_conflict')),
      );
    },
  );

  test(
    'pair, replace and disconnect by either side, with unmatched contacts visible',
    () {
      final p = _plugs();
      final e = ProjectEngine(p);
      const pair = PairConnectors(ConnectorPair('M', 'F'));
      e.execute([_command(pair)]);
      final stored = _read(e.project);
      expect(stored.sameContent(e.project), isTrue);
      expect(p.sameContent(stored), isFalse);
      final index = LinkIndex(stored);
      expect(index.contacts.joins('tM_0', 'tF_1'), isTrue);
      expect(index.contacts.joins('tM_2', 'tF_0'), isTrue);
      expect(index.contacts.neighbors('tM_1'), isEmpty);
      expect(index.counterpart('F')!.id, 'M');
      expect(index.missing.map((p) => p.name), ['1', '3']);
      expect(
        validateProject(stored).where((d) => d.code == 'missing_connector_pin'),
        hasLength(2),
      );
      e.execute([const PairConnectors(ConnectorPair('M', 'G'))]);
      expect(LinkIndex(e.project).counterpart('F'), isNull);
      expect(LinkIndex(e.project).counterpart('G')!.id, 'M');
      e.execute([_command(const UnpairConnector('G'))]);
      expect(LinkIndex(e.project).counterpart('M'), isNull);
      e.undo();
      expect(LinkIndex(e.project).counterpart('G')!.id, 'M');
      e.undo();
      expect(e.project.sameContent(stored), isTrue);
      e.execute([const DeleteComponent('F')]);
      expect(LinkIndex(e.project).counterpart('M'), isNull);
      expect(e.project.electricalLinks.isEmpty, isTrue);
      e.undo();
      expect(LinkIndex(e.project).counterpart('M')!.id, 'F');
      for (final bad in ['M', 'P', 'missing']) {
        expect(
          () => e.execute([PairConnectors(ConnectorPair('M', bad))]),
          throwsA(_code('invalid_connector')),
        );
      }
      expect(
        () => requireValidProject(
          p.copyWith(
            electricalLinks: ElectricalLinks(
              pairs: [pair.pair, const ConnectorPair('M', 'G')],
            ),
          ),
        ),
        throwsA(_code('invalid_connector')),
      );
    },
  );

  test(
    'natural pin order and moves survive undo without changing the paired contacts',
    () {
      final e = ProjectEngine(_plugs())
        ..execute([const PairConnectors(ConnectorPair('M', 'F'))]);
      Connector pins() => LinkIndex(e.project).connectors['M']!;
      List<String> order() =>
          pins().pins.map((p) => p.terminal.designation).toList();
      e.execute([pins().sorted()]);
      expect(order(), ['1', '2', '10']);
      e.execute([pins().moveBefore('tM_1', null)]);
      expect(order(), ['2', '10', '1']);
      e.execute([pins().moveBefore('tM_0', 'tM_2')]);
      expect(order(), ['10', '2', '1']);
      e.undo();
      expect(order(), ['2', '10', '1']);
      e.redo();
      expect(LinkIndex(e.project).contacts.joins('tM_0', 'tF_1'), isTrue);
    },
  );

  test(
    'only matching pins conduct and re-pairing releases the former supply',
    () {
      final p = _plugs();
      final devices = <Device>[];
      for (final (i, (c, n))
          in [
            (p.components[0], 0),
            (p.components[1], 1),
            (p.components[1], 0),
            (p.components[0], 2),
          ].indexed) {
        final f = c.electrical!.functions[n];
        final kind = f.symbolKind!;
        devices.add(
          Device(
            id: 'd$i',
            position: Vec2(200 + 100.0 * i, 300),
            componentId: c.id,
            functionId: f.id,
            symbol: BuiltinSymbolSpec(
              kind: kind,
              bindings: {
                definitionFor(kind).ports.single.id: f.terminalIds.single,
              },
            ),
          ),
        );
      }
      final base = _feed(
        p.copyWith(pages: [p.pages.single.copyWith(devices: devices)]),
        ['L', null, 'N', null],
      );
      final e = ProjectEngine(base);
      final wires = base.pages.single.wires;
      String? value(int i) => PotentialIndex(e.project).ofWire(wires[i])?.name;
      expect(value(1), isNull);
      e.execute([const PairConnectors(ConnectorPair('M', 'F'))]);
      expect(value(1), 'L');
      expect(value(3), 'N');
      final paths =
          ProjectQueries(
            e.project,
          ).physicalConnections(terminalId: 'tF_1').items;
      expect(paths.map((row) => row.step.wire.id), ['w1']);
      final pins = LinkReport(e.project).pins(componentId: 'F').toList();
      expect(pins.map((row) => row['wireEnds']), [1, 1, 0]);
      expect(pins.map((row) => row['potential']), [
        'N [zone2]',
        'L [zone0]',
        null,
      ]);
      expect(pins.last, isNot(contains('counterpartTerminalId')));
      final selection = SchematicSelection.capture(
        e.project,
        base.pages.single,
        {'d0', 'd1', 'd2', 'd3'},
      );
      final copy =
          selection
              .prepareCopy(base, base.pages.single, sameDocument: true)
              .preview;
      final pair = copy.electricalLinks.pairs.single;
      expect(pair.plugId, isNot('M'));
      expect(LinkIndex(copy).counterpart(pair.plugId)!.id, pair.socketId);
      e.execute([const PairConnectors(ConnectorPair('M', 'G'))]);
      expect(value(1), isNull);
      expect(value(3), isNull);
      e.undo();
      expect(value(3), 'N');
      e.execute([const UnpairConnector('M')]);
      expect(value(1), isNull);
      expect(value(3), isNull);
    },
  );
}

EcadProject _sides({
  bool pair = false,
  String? second,
  bool protective = false,
}) {
  final base = contactProject();
  final sheet = base.pages.single;
  final parts = pair ? base.components.skip(2) : base.components.take(2);
  final devices = pair ? sheet.devices.skip(2) : sheet.devices.take(2);
  final project = _feed(
    base.copyWith(
      components: parts.toList(),
      pages: [sheet.copyWith(devices: devices.toList())],
    ),
    ['L', second],
  );
  final drawing = project.pages.single;
  return project.copyWith(
    pages: [
      for (var i = 0; i < 2; i++)
        Sheet(
          id: 'page$i',
          name: 'Page $i',
          number: '${i + 1}',
          devices: [drawing.devices[i]],
          continuations: [
            i == 0 && protective
                ? drawing.continuations.first.copyWith(
                  glyph: ContinuationGlyph.earth,
                )
                : drawing.continuations[i],
          ],
          wires: [drawing.wires[i]],
        ),
    ],
  );
}

void _linkChecks() {
  test('a reference on a locked sheet leaves the actual contact editable', () {
    final p = contactProject();
    final page = p.pages.single;
    final reference = page.devices.last.copyWith(
      id: 'drawing',
      mode: OccurrenceMode.reference,
    );
    final project = p.copyWith(
      pages: [
        page,
        Sheet(
          id: 'reference',
          number: '2',
          name: 'Reference',
          locked: true,
          devices: [reference],
        ),
      ],
    );
    final e = ProjectEngine(project)
      ..execute([const PairConnectors(ConnectorPair('M', 'F'))]);
    expect(LinkIndex(e.project).counterpart('F')!.id, 'M');
  });

  test(
    'changing a pin label cannot indirectly disconnect the locked counterpart',
    () {
      final p = _sides(pair: true);
      final e = ProjectEngine(p)
        ..execute([const PairConnectors(ConnectorPair('M', 'F'))]);
      e.execute([const SetSheetLocked('page1', true)]);
      final c = p.components.first;
      final model = c.electrical!;
      final update = UpdateComponent(
        c.copyWith(
          electrical: model.copyWith(
            terminals: [model.terminals.single.copyWith(designation: '2')],
          ),
        ),
      );
      expect(() => e.execute([update]), throwsA(_code('locked_sheet')));
      expect(LinkIndex(e.project).missing, isEmpty);
    },
  );

  test(
    'a reused terminal ID on a different body denotes a new bridge contact',
    () {
      final p = _sides(second: 'N');
      final page = p.pages.last;
      final initial = p.copyWith(
        pages: [p.pages.first, page.copyWith(devices: [], wires: [])],
      );
      final a = _end(initial, 0), b = _end(initial, 1);
      final engine = ProjectEngine(initial)
        ..execute([AddTerminalBridge(TerminalBridge(a, b))]);
      final before = engine.project;
      final replacement = p.components.last.copyWith(id: 'replacement');
      expect(
        () => engine.execute([
          DeleteComponent(b.componentId),
          AddComponent(replacement),
          AddDevice(
            page.id,
            page.devices.single.copyWith(componentId: replacement.id),
          ),
          AddWire(page.id, page.wires.single),
          AddTerminalBridge(
            TerminalBridge(a, BridgeEnd(replacement.id, b.terminalId)),
          ),
        ]),
        throwsA(_code('link_potential_conflict')),
      );
      expect(engine.project, same(before));
      engine.undo();
      expect(engine.project.sameContent(initial), isTrue);
    },
  );

  for (final pair in [false, true]) {
    final kind = pair ? 'connector' : 'bridge';
    EcadCommand join(EcadProject p) =>
        pair
            ? const PairConnectors(ConnectorPair('M', 'F'))
            : AddTerminalBridge(TerminalBridge(_end(p, 0), _end(p, 1)));
    EcadCommand remove(EcadProject p) =>
        pair
            ? const UnpairConnector('M')
            : RemoveTerminalBridge(TerminalBridge(_end(p, 0), _end(p, 1)));

    test('a locked wiring occurrence protects either side of a $kind', () {
      final p = _sides(pair: pair);
      final engine = ProjectEngine(p);
      const lock = SetSheetLocked('page1', true);
      engine.execute([lock]);
      final locked = engine.project;
      expect(() => engine.execute([join(p)]), throwsA(_code('locked_sheet')));
      expect(engine.project, same(locked));
      engine.undo();
      engine.execute([join(p)]);
      engine.execute([lock]);
      final connected = engine.project;
      final wire = p.pages.last.wires.single;
      expect(PotentialIndex(connected).ofWire(wire)?.name, 'L');
      expect(() => engine.execute([remove(p)]), throwsA(_code('locked_sheet')));
      expect(engine.project, same(connected));
      expect(PotentialIndex(engine.project).ofWire(wire)?.name, 'L');
    });

    for (final pe in [true, false]) {
      test(
        '$kind rejects distinct supplies and names both sources in both languages (PE $pe)',
        () {
          final p = _sides(pair: pair, second: pe ? 'L' : 'N', protective: pe);
          final engine = ProjectEngine(p);
          try {
            engine.execute([join(p)]);
            fail('Expected rejection');
          } on EcadException catch (e) {
            expect(e.code, 'link_potential_conflict');
            for (final id in ['link0', 'link1', 'm0', 'm1']) {
              expect(e.parameters.values, contains(id));
              for (final lang in ['en', 'cs'])
                expect(e.text.render(lang), contains(id));
            }
            if (pe) {
              expect(e.text.render('cs'), contains('ochranný'));
              expect(e.text.render('en'), contains('protective'));
            }
          }
          expect(engine.project, same(p));
          expect(engine.canUndo, isFalse);
        },
      );
    }

    test(
      'a saved $kind with same-named ordinary and protective supplies retains the warning',
      () {
        final p = _sides(pair: pair, second: 'L');
        final engine = ProjectEngine(p)..execute([join(p)]);
        final marker = p.pages.first.continuations.single;
        final edited = marker.copyWith(glyph: ContinuationGlyph.earth);
        engine.execute([UpdateContinuationMarker('page0', edited)]);
        final checks = ContactChecks(engine.project);
        expect(checks.incompatible(_end(p, 1).terminalId), isTrue);
        final issue = validateProject(
          engine.project,
        ).firstWhere((d) => d.code == 'incompatible_protective_contact');
        expect(
          issue.parameters.values,
          containsAll(['m0', 'm1', 'link0', 'link1']),
        );
        engine.undo();
        expect(
          ContactChecks(engine.project).incompatible(_end(p, 1).terminalId),
          isFalse,
        );
      },
    );
  }

  test('a lock on another isolated level does not block a bridge', () {
    final e = ProjectEngine(_sides());
    final first = e.project.components.first,
        second = e.project.components.last;
    e.execute(
      TerminalStripIndex(
        e.project,
      ).addLevel(second.id, 2).commandsFor(e.project),
    );
    e.execute([const SetSheetLocked('page1', true)]);
    final edge = TerminalBridge(
      _end(e.project, 0),
      _end(e.project, 1, upper: true),
    );
    e.execute([AddTerminalBridge(edge)]);
    expect(LinkIndex(e.project).chains.single.ends.first.componentId, first.id);
    expect(
      PotentialIndex(e.project).ofWire(e.project.pages.last.wires.single),
      isNull,
    );
  });

  test(
    'metadata and remote link changes reuse unchanged potential regions',
    () {
      final p = _feed(_strip(4), ['L', null, 'N', null]);
      final e = ProjectEngine(p)
        ..execute([AddTerminalBridge(TerminalBridge(_end(p, 0), _end(p, 1)))]);
      final linked = e.project;
      final index = PotentialIndex(linked);
      final wires = p.pages.single.wires;
      final first = index.ofWire(wires[1])!, other = index.ofWire(wires[2])!;
      final metadata = linked.copyWith(description: 'Changed');
      expect(PotentialIndex(metadata).ofWire(wires[1]), same(first));
      expect(PotentialIndex(metadata).ofWire(wires[2]), same(other));
      final next = ProjectEngine(metadata)
        ..execute([AddTerminalBridge(TerminalBridge(_end(p, 2), _end(p, 3)))]);
      expect(PotentialIndex(next.project).ofWire(wires[1]), same(first));
      expect(PotentialIndex(next.project).ofWire(wires[3])?.name, 'N');
      next.execute([
        RemoveTerminalBridge(TerminalBridge(_end(p, 0), _end(p, 1))),
      ]);
      expect(PotentialIndex(next.project).ofWire(wires[1]), isNull);
    },
  );
}
