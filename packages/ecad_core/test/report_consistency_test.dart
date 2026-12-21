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
  List<ReportRow> rows(BomReportKind kind) => buildWiringTable(p, kind).rows;
  final wires = rows(BomReportKind.wiring);
  final terminals = rows(BomReportKind.terminals);
  final points = rows(BomReportKind.connectionPoints);
  final nets = rows(BomReportKind.potentials);
  final linked = view != _Pair.unplaced;
  final ambiguous = linked && view != _Pair.symbol;
  final pin = ambiguous ? '-XP:1' : '-XP:1.1';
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
  final targets = <String, String>{
    for (final w in wires) ...{w.cells[0]: w.cells[1], w.cells[1]: w.cells[0]},
  };
  expect(targets.length, wires.length * 2);
  expect(
    points.map((r) => r.cells.first),
    unorderedEquals([...expected.keys, '-load:port']),
  );
  expect(terminals, hasLength(5));
  final members = {
    for (final net in nets)
      for (final point in net.cells[3].split(', ')) point: net.cells[0],
  };
  expect(members.keys, unorderedEquals(targets.keys));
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
    const detail = 'Connector pin 1 → -X1:1@2:1';
    expect(point[2], uncertain ? '$value\n$detail' : value);
    final lines = tier[3].split('\n');
    expect(lines, contains('$side → $value'));
    expect(lines, hasLength(uncertain ? 3 : 2));
    if (uncertain) {
      expect(lines.last, detail);
      expect(targets[pin], '-X1:1@2:1');
    }
    final connected = !uncertain && value != 'Free';
    expect(targets[address], connected ? value : null);
    final powered =
        designation == '-X1:2' ||
        designation == '-X1:1' ||
        bridge && (designation == '-X1:1@2' || connector && linked);
    expect(point[3], powered ? '24 V' : '');
    expect(tier[5], point[3]);
    if (connected) {
      expect(members[address], point[3]);
      expect(members[value], point[3]);
    } else {
      expect(members.containsKey(address), isFalse);
    }
  }
}

void main() {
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
