// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

enum _Pair { symbol, block, matchingId, unplaced }

EcadProject _model(_Pair view, bool bridge, bool cable, bool paired) {
  final base = terminalProject(const {
    'a': Vec2(400, 300),
    'b': Vec2(750, 300),
  });
  final engine = ProjectEngine(base);
  engine.execute(
    TerminalStripIndex(
      base,
    ).addLevel(base.components.first.id, 2).commandsFor(base),
  );
  final p = engine.project;
  final a = p.pages.single.devices.first;
  final tier = p.components.first.electrical!.functions.last;
  final vacant =
      createTerminalComponent(
        componentId: 'fixed',
        deviceId: 'unused',
        stripId: 'strip',
        position: const Vec2(100, 100),
        kind: DeviceKind.termN,
        number: '3',
      ).component;
  final pair = createBuiltinComponent(
    componentId: 'pair',
    deviceId: 'view',
    kind: DeviceKind.plugPair,
    designation: '-XP',
    position: const Vec2(185, 225),
  );
  final port = view == _Pair.block ? 'block_port' : 'in';
  final pairView =
      view == _Pair.symbol
          ? pair.device
          : pair.device.copyWith(
            symbol: PortBlockSpec(
              width: 160,
              height: 120,
              ports: [
                BlockPort(
                  id: port,
                  terminalId: pair.component.electrical!.terminals.single.id,
                  side: PortSide.left,
                  fraction: .5,
                ),
              ],
            ),
          );
  final load = block('load', const Vec2(200, 500), PortSide.right);
  final pin = TerminalRef(deviceId: 'view', portId: port);
  const upper = TerminalRef(deviceId: 'upper', portId: 'top');
  const end = TerminalRef(deviceId: 'load', portId: 'port');
  return p.copyWith(
    documentLanguage: 'en',
    components: [
      ...p.components,
      pair.component,
      syntheticComponent(load),
      vacant.copyWith(
        terminal: vacant.terminal!.copyWith(
          connectionPoints: {'top': 'C1', 'bottom': 'C2'},
        ),
      ),
      if (cable)
        Component(
          id: 'cable',
          designation: '-W1',
          kind: ComponentKind.material,
          description: 'Field cable',
          quantity: const Quantity.millimetres(null),
          cable: CableSpec(
            type: 'Signal',
            coreCount: 4,
            from: CableEnd(componentId: a.componentId),
            to: const CableEnd(),
          ),
        ),
    ],
    electricalLinks: ElectricalLinks(
      bridges: [
        if (bridge)
          TerminalBridge(
            BridgeEnd(a.componentId, tier.terminalIds.single),
            BridgeEnd(
              p.components.last.id,
              p.components.last.electrical!.terminals.single.id,
            ),
          ),
      ],
    ),
    continuationLinks: [
      const ContinuationLink(id: 'supply', label: '24 V'),
      if (paired)
        const ContinuationLink(
          id: 'link',
          label: 'Link',
          mode: ContinuationMode.pairs,
        ),
    ],
    pages: [
      p.pages.single.copyWith(
        devices: [
          ...p.pages.single.devices,
          load,
          if (!paired && view != _Pair.unplaced) pairView,
          a.copyWith(
            id: 'upper',
            functionId: tier.id,
            position: const Vec2(540, 300),
            symbol: TerminalSymbolSpec(
              terminalId: tier.terminalIds.single,
              sides: const {PortSide.top, PortSide.bottom},
            ),
          ),
        ],
        continuations: [
          const ContinuationMarker(
            id: 'source',
            linkId: 'supply',
            position: Vec2(810, 100),
            glyph: ContinuationGlyph.potential,
          ),
          if (paired)
            const ContinuationMarker(
              id: 'one',
              linkId: 'link',
              position: Vec2(610, 100),
              pairGroup: 'A',
            ),
        ],
        wires: [
          Wire(
            id: 'supplyLead',
            from: const ContinuationRef(markerId: 'source'),
            to: const TerminalRef(deviceId: 'b', portId: 'top'),
          ),
          Wire(
            id: 'through',
            from: const TerminalRef(deviceId: 'b', portId: 'bottom'),
            to: const TerminalRef(deviceId: 'a', portId: 'top'),
          ),
          Wire(
            id: 'loadLead',
            from: const TerminalRef(deviceId: 'upper', portId: 'bottom'),
            to: end,
          ),
          if (paired)
            Wire(
              id: 'across',
              from: upper,
              to: const ContinuationRef(markerId: 'one'),
            )
          else if (view != _Pair.unplaced)
            Wire(id: 'local', from: upper, to: pin),
        ],
      ),
      if (paired)
        Sheet(
          id: 'other',
          number: '2',
          name: 'Field',
          devices: [if (view != _Pair.unplaced) pairView],
          continuations: const [
            ContinuationMarker(
              id: 'two',
              linkId: 'link',
              position: Vec2(130, 100),
              pairGroup: 'A',
            ),
          ],
          wires: [
            if (view != _Pair.unplaced)
              Wire(
                id: 'field',
                from: const ContinuationRef(markerId: 'two'),
                to: pin,
              ),
          ],
        ),
    ],
  );
}

void _check(_Pair view, bool bridge, bool cable, bool paired) {
  final p = _model(view, bridge, cable, paired);
  requireValidProject(p);
  _everyOrder(p);
  List<ReportRow> rows(BomReportKind kind) => buildWiringTable(p, kind).rows;
  final wires = rows(BomReportKind.wiring);
  final terminals = rows(BomReportKind.terminals);
  final points = rows(BomReportKind.connectionPoints);
  final nets = rows(BomReportKind.potentials);
  final linked = view != _Pair.unplaced;
  final ambiguous = linked && view != _Pair.symbol;
  final pin = ambiguous ? '-XP:1 [side undetermined]' : '-XP:1.1';
  final expected = <String, String>{
    '-X1:1:1': '-X1:2:2',
    '-X1:1:2': 'Free',
    '-X1:1@2:1':
        linked
            ? pin
            : paired
            ? 'Link'
            : 'Free',
    '-X1:1@2:2': '-load:port',
    '-X1:2:1': '24 V',
    '-X1:2:2': '-X1:1:1',
    '-X1:3:C1': 'Free',
    '-X1:3:C2': 'Free',
    '-XP:1.1':
        ambiguous
            ? 'Undetermined'
            : linked
            ? '-X1:1@2:1'
            : 'Free',
    '-XP:1.2': ambiguous ? 'Undetermined' : 'Free',
  };
  final targets = <String, List<String>>{};
  for (final w in wires) {
    (targets[w.cells[0]] ??= []).add(w.cells[1]);
    (targets[w.cells[1]] ??= []).add(w.cells[0]);
  }
  expect(
    points.map((r) => r.cells.first),
    unorderedEquals([...expected.keys, '-load:port']),
  );
  expect(terminals, hasLength(5));
  final members = {for (final net in nets) ...net.cells[3].split(', ')};
  expect(members, unorderedEquals(targets.keys));
  for (final entry in expected.entries) {
    final address = entry.key;
    final value = entry.value;
    final connector = address.startsWith('-XP:');
    final split = address.lastIndexOf(':');
    final designation = connector ? '-XP:1' : address.substring(0, split);
    final side = address.substring(split + 1);
    final tier =
        terminals.singleWhere((r) => r.cells.first == designation).cells;
    final point = points.singleWhere((r) => r.cells.first == address).cells;
    final uncertain = value == 'Undetermined';
    const detail = 'Connector pin -XP:1 [side undetermined] → -X1:1@2:1';
    expect(point[2], uncertain ? '$value\n$detail' : value);
    final lines = tier[3].split('\n');
    expect(lines, contains('$side → $value'));
    expect(lines, hasLength(uncertain ? 3 : 2));
    if (uncertain) {
      expect(lines.last, detail);
      expect(targets[pin], ['-X1:1@2:1']);
    }
    final connected = !uncertain && value != 'Free';
    expect(targets[address], connected ? [value] : null);
    final powered =
        designation == '-X1:2' ||
        designation == '-X1:1' ||
        bridge && (designation == '-X1:1@2' || connector && linked);
    expect(point[3], powered ? '24 V' : '');
    expect(tier[5], point[3]);
    expect(members.contains(address), connected);
  }
}

Object? _potentialId(NetPotential? p) =>
    p == null
        ? null
        : (
          p.source.netId,
          p.source.linkId,
          p.source.markerId,
          p.conflict?.netId,
          p.conflict?.linkId,
          p.conflict?.markerId,
        );

Map<Object, Object?> _identities(EcadProject p) {
  final reports = WiringReports(p);
  final facts = <Object, Object?>{};
  final addresses = <String, WiringPointId>{};
  final contacts = {for (final c in reports.contacts) c.pointId: c};
  expect(contacts, hasLength(reports.contacts.length));
  void register(String text, WiringPointId point) {
    expect(addresses.putIfAbsent(text, () => point), point, reason: text);
    expect(facts.putIfAbsent(('address', point), () => text), text);
  }

  Map<String, List<String>> cells(BomReportKind kind) => {
    for (final row in buildWiringTable(p, kind).rows) row.sourceKey: row.cells,
  };
  final points = cells(BomReportKind.connectionPoints);
  final wires = cells(BomReportKind.wiring);
  final nets = cells(BomReportKind.potentials);
  final terminals = cells(BomReportKind.terminals);
  final endIds = <WiringPointId, Set<(String, Object)>>{};
  for (final wire in reports.connections) {
    final row = wires['wire:${wire.id}']!;
    final ends = <Object>{};
    for (final end in wire.ends) {
      final point = end.point;
      ends.add(point.pointId ?? point.node.id);
      if (point.pointId case final id?) {
        final printed = row[end.side == WireSide.from ? 0 : 1];
        expect(printed, point.text);
        register(printed, id);
        (endIds[id] ??= {}).add((
          wire.id,
          end.opposite.pointId ?? end.opposite.node.id,
        ));
      }
    }
    facts[('wire', wire.id)] = [wire.netId, _potentialId(wire.potential), ends];
  }
  final connected = <WiringPointId>{};
  for (final c in reports.contacts) {
    final id = c.pointId;
    final row =
        points['contact:${c.terminalId.length}:${c.terminalId}:${c.portId}']!;
    register(row.first, id);
    expect(row.first, c.address);
    facts[('contact', id)] = [c.state, c.netId, _potentialId(c.potential)];
    void verify(WiringPointId target, List<WiringEnd> ends) {
      final ids = <(String, Object)>{};
      for (final end in ends) {
        expect(end.point.pointId, target);
        expect(
          _potentialId(end.connection.potential),
          _potentialId(c.potential),
        );
        ids.add((
          end.connection.id,
          end.opposite.pointId ?? end.opposite.node.id,
        ));
        if (end.opposite.pointId != null)
          expect(row[2], contains(end.opposite.text!));
      }
      if (ids.isNotEmpty) connected.add(target);
      expect(ids, endIds[target] ?? const <(String, Object)>{});
      facts[('targets', target)] = ids;
    }

    verify(id, c.ends);
    verify((terminalId: c.terminalId, sideId: null), c.pinEnds);
  }
  expect(connected, unorderedEquals(endIds.keys));
  for (final tier in [
    for (final t in reports.terminals)
      ('terminal', t.tier.node.id, t.contacts, t.potential),
    for (final pin in reports.pins)
      ('pin', pin.pin.terminal.id, pin.contacts, pin.potential),
  ]) {
    final row = terminals['${tier.$1}:${tier.$2}']!;
    final ids = {for (final c in tier.$3) c.pointId};
    expect(
      ids,
      unorderedEquals(contacts.keys.where((id) => id.terminalId == tier.$2)),
    );
    for (final c in tier.$3) {
      expect(c, same(contacts[c.pointId]));
      expect(_potentialId(c.potential), _potentialId(tier.$4));
      for (final end in [...c.ends, ...c.pinEnds]) {
        if (end.opposite.text != null)
          expect(row[3], contains(end.opposite.text!));
      }
    }
    facts[(tier.$1, tier.$2)] = [_potentialId(tier.$4), ids];
  }
  final netWires = <String>{};
  for (final n in reports.nets) {
    final row = nets['net:${n.netId}']!;
    final ids = <WiringPointId>{};
    for (final w in n.connections) {
      expect(netWires.add(w.id), isTrue);
      expect(_potentialId(w.potential), _potentialId(n.potential));
      for (final e in w.ends) {
        if (e.point.pointId case final id?) ids.add(id);
      }
    }
    for (final c in n.linkedContacts) {
      expect(_potentialId(c.potential), _potentialId(n.potential));
      ids.add(c.pointId);
    }
    final printed = {
      for (final a in row[3].split(', '))
        if (addresses[a] case final id?) id,
    };
    expect(printed, ids);
    facts[('net', n.netId)] = [_potentialId(n.potential), ids];
  }
  expect(netWires, unorderedEquals(reports.connections.map((w) => w.id)));
  return facts;
}

Iterable<List<Sheet>> _permutations(List<Sheet> sheets) sync* {
  if (sheets.isEmpty) yield const [];
  for (final sheet in sheets) {
    for (final rest in _permutations([...sheets]..remove(sheet))) {
      yield [sheet, ...rest];
    }
  }
}

void _everyOrder(EcadProject project) {
  final expected = _identities(project);
  for (final order in _permutations(project.pages).skip(1)) {
    expect(
      _identities(project.copyWith(pages: order)),
      expected,
      reason: order.map((s) => s.id).join(', '),
    );
  }
}

Device _blockView(Device original, {String? id}) => original.copyWith(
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

Sheet _feed(
  String id,
  String number,
  Device device,
  String port, {
  required String link,
}) => Sheet(
  id: id,
  number: number,
  name: id,
  devices: [device],
  continuations: [
    ContinuationMarker(
      id: 'marker_$id',
      linkId: link,
      glyph: ContinuationGlyph.potential,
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

List<List<String>> _cells(EcadProject project, BomReportKind kind) =>
    buildWiringTable(project, kind).rows.map((row) => row.cells).toList();

void main() {
  test(
    'a connector pin and a side with the same designation remain distinct',
    () {
      final first = createBuiltinComponent(
        componentId: 'connector',
        deviceId: 'first',
        kind: DeviceKind.plugPair,
        designation: '-XP',
        position: const Vec2(480, 300),
      );
      final second = createBuiltinComponent(
        componentId: 'connector',
        deviceId: 'second',
        kind: DeviceKind.plugPair,
        designation: '-XP',
        position: const Vec2(480, 300),
      );
      final connector = Connector.of(first.component)!;
      final component =
          connector
              .insertPin(second.component.electrical!, designation: '1.1')
              .component;
      final project = EcadProject(
        id: 'connector_example',
        name: 'Connector example',
        documentLanguage: 'en',
        components: [component],
        continuationLinks: const [
          ContinuationLink(id: 'supply24', label: '24 V'),
          ContinuationLink(id: 'supply5', label: '5 V'),
        ],
        pages: [
          _feed('one', '1', first.device, 'in', link: 'supply24'),
          _feed(
            'two',
            '2',
            _blockView(second.device),
            'block_port',
            link: 'supply5',
          ),
        ],
      );
      requireValidProject(project);
      final points = _cells(project, BomReportKind.connectionPoints);
      final wiring = _cells(project, BomReportKind.wiring);
      final nets = _cells(project, BomReportKind.potentials);

      _everyOrder(project);
      expect(points.singleWhere((r) => r[0] == '-XP:1.1')[3], '24 V');
      const unknown = '-XP:1.1 [side undetermined]';
      final low = wiring.singleWhere((r) => r[3] == '5 V');
      expect(low.take(2), contains(unknown));
      expect(
        nets.singleWhere((r) => r[0] == '5 V')[3].split(', '),
        unorderedEquals(['5 V', unknown]),
      );
      final pins = _cells(project, BomReportKind.terminals);
      expect(
        pins.map((row) => row.first),
        unorderedEquals(['-XP:1', '-XP:1.1 [Connector pin]']),
      );
      expect(pins.singleWhere((r) => r[5] == '5 V')[3], contains(unknown));
    },
  );

  test(
    'a block before a configurable symbol leaves two undetermined sides',
    () {
      final base = terminalProject(const {'clamp': Vec2(480, 300)});
      final clamp = base.pages.single.devices.single;
      final symbol = Sheet(
        id: 'symbol',
        number: '1',
        name: 'Symbol',
        devices: [clamp],
      );
      final block = _feed(
        'block',
        '2',
        _blockView(clamp, id: 'block_view'),
        'block_port',
        link: 'supply',
      );
      final project = base.copyWith(
        documentLanguage: 'en',
        continuationLinks: const [
          ContinuationLink(id: 'supply', label: '24 V'),
        ],
        pages: [symbol, block],
      );
      requireValidProject(project);
      final engine = ProjectEngine(project);
      engine.execute([
        SheetOrganizer(project).movePage('block', '', before: 'symbol'),
      ]);
      final reversed = engine.project;
      expect(reversed.pages.map((sheet) => sheet.id), ['block', 'symbol']);
      requireValidProject(reversed);
      final points = _cells(project, BomReportKind.connectionPoints);
      final reversedPoints = _cells(reversed, BomReportKind.connectionPoints);
      final terminals = _cells(project, BomReportKind.terminals);
      final reversedTerminals = _cells(reversed, BomReportKind.terminals);

      expect(points, hasLength(2));
      expect(points.every((r) => r[2].startsWith('Undetermined')), isTrue);
      expect(reversedPoints, unorderedEquals(points));
      expect(reversedTerminals, unorderedEquals(terminals));
      expect(_identities(reversed), _identities(project));
      engine.undo();
      expect(_identities(engine.project), _identities(project));
    },
  );

  test(
    'a neutral terminal in a block reports the tier and no connector pin',
    () {
      final base = terminalProject(const {});
      final clamp = createTerminalComponent(
        componentId: 'clamp',
        deviceId: 'view',
        stripId: 'strip',
        kind: DeviceKind.termN,
        position: const Vec2(480, 300),
      );
      final project = base.copyWith(
        documentLanguage: 'cs',
        components: [clamp.component],
        continuationLinks: const [ContinuationLink(id: 'supply', label: 'N')],
        pages: [
          _feed(
            'block',
            '1',
            _blockView(clamp.device),
            'block_port',
            link: 'supply',
          ),
        ],
      );
      requireValidProject(project);
      final points = _cells(project, BomReportKind.connectionPoints);
      final terminals = _cells(project, BomReportKind.terminals);

      _everyOrder(project);
      const detail = 'Svorka -X1:1 [strana neurčena] → N';
      expect(points, hasLength(2));
      expect(points.map((p) => p[2]), everyElement(contains(detail)));
      expect(terminals.single[3], contains(detail));
      expect(
        _cells(project, BomReportKind.wiring).single.take(2),
        contains('-X1:1 [strana neurčena]'),
      );
    },
  );

  test('two leads at a single point have two targets in every report', () {
    final base = terminalProject(const {'clamp': Vec2(480, 300)});
    final p = base.copyWith(
      documentLanguage: 'en',
      continuationLinks: const [
        ContinuationLink(id: 'supply', label: '24 V'),
        ContinuationLink(id: 'remote', label: 'Supply extension'),
      ],
      pages: [
        base.pages.single.copyWith(
          continuations: const [
            ContinuationMarker(
              id: 'source',
              linkId: 'supply',
              position: Vec2(360, 150),
              glyph: ContinuationGlyph.potential,
            ),
            ContinuationMarker(
              id: 'extension',
              linkId: 'remote',
              position: Vec2(620, 150),
            ),
          ],
          wires: [
            Wire(
              id: 'first',
              from: const ContinuationRef(markerId: 'source'),
              to: const TerminalRef(deviceId: 'clamp', portId: 'top'),
            ),
            Wire(
              id: 'second',
              from: const ContinuationRef(markerId: 'extension'),
              to: const TerminalRef(deviceId: 'clamp', portId: 'top'),
            ),
          ],
        ),
      ],
    );
    _everyOrder(p);
    final addr =
        WiringReports(p).contacts.singleWhere((c) => c.portId == 'top').address;
    final wiring = _cells(p, BomReportKind.wiring);
    expect(wiring, hasLength(2));
    expect(wiring.map((r) => r.take(2).contains(addr)), [true, true]);
    final point = _cells(
      p,
      BomReportKind.connectionPoints,
    ).singleWhere((r) => r.first == addr);
    expect(point[2].split(', '), unorderedEquals(['24 V', 'Supply extension']));
    final terminal = _cells(p, BomReportKind.terminals).single;
    expect(terminal[3], contains(point[2]));
    expect(terminal[5], '24 V');
    final net = _cells(p, BomReportKind.potentials).single;
    expect(net[0], '24 V');
    expect(
      net[3].split(', '),
      unorderedEquals([addr, '24 V', 'Supply extension']),
    );
  });

  for (final view in _Pair.values) {
    for (final bridge in [true, false]) {
      for (final paired in [true, false]) {
        test(
          'mixed views and two tiers retain point and potential IDs for every sheet order, ${view.name}, bridge $bridge, pair $paired',
          () {
            final p = _model(view, bridge, false, paired);
            final upper = p.pages.first.deviceById('upper')!;
            final other = _feed(
              'block',
              '3',
              _blockView(upper, id: 'upperBlock'),
              'block_port',
              link: bridge ? 'supply' : 'low',
            );
            final project = p.copyWith(
              continuationLinks: [
                ...p.continuationLinks,
                if (!bridge) const ContinuationLink(id: 'low', label: '5 V'),
              ],
              pages: [...p.pages, other],
            );
            _everyOrder(project);
            final reports = WiringReports(project);
            final levels =
                reports.terminals
                    .where((t) => t.body.component.id == upper.componentId)
                    .toList();
            expect(levels, hasLength(2));
            expect(levels.map((t) => t.potential!.source.linkId), [
              'supply',
              bridge ? 'supply' : 'low',
            ]);
            expect(levels.last.contacts, hasLength(2));
            expect(
              levels.last.contacts.first.pinEnds.single.point.text,
              '-X1:1@2 [side undetermined]',
            );
            if (!bridge) {
              final duplicateName = project.copyWith(
                continuationLinks: [
                  project.continuationLinks.first.copyWith(scope: 'A'),
                  ...project.continuationLinks
                      .skip(1)
                      .take(project.continuationLinks.length - 2),
                  project.continuationLinks.last.copyWith(
                    label: '24 V',
                    scope: 'B',
                  ),
                ],
              );
              _everyOrder(duplicateName);
              final sources = WiringReports(duplicateName).nets
                  .where((n) => n.potential != null)
                  .map((n) => n.potential!.source.linkId);
              expect(sources, unorderedEquals(['supply', 'low']));
            }
          },
        );
      }
    }
  }

  for (final view in _Pair.values) {
    for (final bridge in [false, true]) {
      for (final cable in [false, true]) {
        for (final paired in [false, true]) {
          test(
            'physical sides agree across four reports for ${view.name}, bridge $bridge, cable $cable, continuation $paired',
            () => _check(view, bridge, cable, paired),
          );
        }
      }
    }
  }
}
