// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'address_scene.dart';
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
  final resolver = ProjectResolver(p);
  final tools = ProjectReadTools(p);
  final addresses = <String, Object>{};
  final contacts = {for (final c in reports.contacts) c.pointId: c};
  expect(contacts, hasLength(reports.contacts.length));
  void register(String text, Object point) {
    expect(printedText(text), text);
    expect(
      addresses.putIfAbsent(printedTextKey(text), () => point),
      point,
      reason: text,
    );
    expect(facts.putIfAbsent(('address', point), () => text), text);
  }

  final tables = <BomReportKind, Map<String, List<String>>>{};
  for (final kind in BomReportKind.wiringReports) {
    final table = buildWiringTable(p, kind);
    final rows = table.rows;
    final serialized = [for (final row in rows) row.toJson()];
    facts[('rows', kind)] = serialized;
    final read = tools.call('list_report_rows', {'kind': kind.name});
    expect(read['items'], serialized, reason: kind.name);
    final csv = reportCsv(table.columns, rows);
    facts[('csv', kind)] = csv;
    final parsed = RegExp(r'"((?:[^"]|"")*)"(?=,|\r\n)')
        .allMatches(csv)
        .map(
          (m) => m[1]!
              .replaceAll('""', '"')
              .replaceFirst(RegExp(r"^'(?=['=+@\-\t\r\n])"), ''),
        );
    expect(parsed, [...table.columns, for (final row in rows) ...row.cells]);
    tables[kind] = {for (final row in rows) row.sourceKey: row.cells};
    expect(tables[kind], hasLength(rows.length));
  }
  Map<String, List<String>> cells(BomReportKind kind) => tables[kind]!;
  final labels = cells(BomReportKind.labels);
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
      final printed = row[end.side == WireSide.from ? 0 : 1];
      expect(printed, point.text);
      final identity = point.pointId ?? point.link?.id ?? point.ref;
      register(printed, identity);
      final label = labels['label:wireEnd:${end.key}:${wire.id}']!;
      expect(label[1], end.opposite.text);
      expect(label[2], printed);
      final sheet = end.section.sheet;
      expect(
        resolver.addresses.occurrences(printed),
        contains((text: printed, sheet: sheet, ref: point.ref)),
      );
      final found = resolver.endpointByDesignation(
        sheet.id,
        printed,
        forNet: true,
      );
      expect(
        resolver.addresses.point(found)?.identity ??
            resolver.nodeFor(sheet, found)?.linkId ??
            found,
        identity,
      );
      expect(
        tools.call('get_net', {'designation': printed})['items'],
        tools.call('get_net', {'endpoint': point.ref.toJson()})['items'],
      );
      final matches =
          PropertySearch(printed).preview(resolver, p.documentLanguage).matches;
      expect(matches.map((m) => m.property.endpoint), contains(point.ref));
      if (point.pointId case final id?) {
        final ref = point.ref as TerminalRef;
        final device = sheet.deviceById(ref.deviceId)!;
        final port = resolver.port(device, ref.portId)!;
        expect(port.address, printed);
        expect(
          resolver.pinLabels(device).map((l) => l.text),
          contains(contains(port.label)),
        );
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
        expect(row[2], contains(end.opposite.text));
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
    final single = tier.$3.where((c) => c.portId.isEmpty).singleOrNull;
    register(row.first, single?.pointId ?? ('terminal', tier.$2));
    if (single != null) expect(row.first, single.address);
    final matches =
        PropertySearch(
          row.first,
          caseSensitive: true,
        ).preview(resolver, p.documentLanguage).matches;
    for (final c in tier.$3) {
      for (final o in c.occurrences) {
        expect(
          matches.map((m) => (m.property.value, m.property.endpoint)),
          contains((row.first, o.port.ref)),
        );
      }
    }
    final ids = {for (final c in tier.$3) c.pointId};
    expect(
      ids,
      unorderedEquals(contacts.keys.where((id) => id.terminalId == tier.$2)),
    );
    for (final c in tier.$3) {
      expect(c, same(contacts[c.pointId]));
      expect(_potentialId(c.potential), _potentialId(tier.$4));
      for (final end in [...c.ends, ...c.pinEnds]) {
        expect(row[3], contains(end.opposite.text));
      }
    }
    facts[(tier.$1, tier.$2)] = [_potentialId(tier.$4), ids];
  }
  final netWires = <String>{};
  for (final n in reports.nets) {
    final row = nets['net:${n.netId}']!;
    if (n.potential case (source: final source, conflict: null, distance: _)) {
      register(row.first, source.linkId);
      final ref = ContinuationRef(markerId: source.markerId);
      expect(
        tools.call('get_net', {'designation': row.first})['items'],
        tools.call('get_net', {'endpoint': ref.toJson()})['items'],
      );
      expect(
        PropertySearch(row.first)
            .preview(resolver, p.documentLanguage)
            .matches
            .map((m) => m.property.endpoint),
        contains(ref),
      );
    }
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
        if (addresses[printedTextKey(a)] case final WiringPointId id) id,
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

List<List<String>> _cells(EcadProject project, BomReportKind kind) =>
    buildWiringTable(project, kind).rows.map((row) => row.cells).toList();

void _verifyForms(EcadProject project) {
  requireValidProject(project);
  final resolver = ProjectResolver(project);
  final registry = resolver.addresses;
  final tools = ProjectReadTools(project);
  final seen = <String, String>{};
  final ones = {
    const ContinuationRef(markerId: 'marker_page3'),
    for (final id in ['tier_a', 'tier_b'])
      for (final side in ['top', 'bottom'])
        TerminalRef(deviceId: id, portId: side),
  };
  void check(
    String label,
    String id,
    Set<WireEndpoint> refs, {
    String? stripId,
  }) {
    for (final text in {label, csvCellText(label)}) {
      final expected = text == '1' ? ones : refs;
      final key = printedTextKey(text);
      if (stripId == null) {
        expect(seen.putIfAbsent(key, () => id), id, reason: text);
      }
      expect(
        registry.occurrences(text).map((o) => o.ref).toSet(),
        expected,
        reason: text,
      );
      final matches =
          PropertySearch(
            text,
            caseSensitive: true,
          ).preview(resolver, project.documentLanguage).matches;
      expect(
        matches.map((m) => m.property.endpoint).nonNulls.toSet(),
        expected,
        reason: text,
      );
      final byId =
          tools.call('get_net', {'endpoint': refs.first.toJson()})['items'];
      if (expected.length > refs.length) {
        expect(
          () => tools.call('get_net', {'designation': text}),
          throwsA(
            isA<AmbiguousPort>().having(
              (e) => e.candidates,
              'candidates',
              unorderedEquals(expected),
            ),
          ),
        );
      }
      final sheet =
          registry
              .occurrences(text)
              .firstWhere((o) => refs.contains(o.ref))
              .sheet;
      for (final context in [
        if (stripId != null) {'stripId': stripId},
        if (expected.length == refs.length) <String, Object>{},
        {'sheetId': sheet.id},
      ]) {
        expect(
          tools.call('get_net', {'designation': text, ...context})['items'],
          byId,
          reason: '$text $context',
        );
      }
    }
  }

  for (final sheet in project.pages) {
    final marker = sheet.continuations.single;
    check(registry.continuation(marker.linkId)!, marker.id, {
      sheet.wires.single.from,
    });
    final device = sheet.devices.single;
    final component = resolver.components[device.componentId]!;
    final refs = <WireEndpoint>{};
    for (final port in resolver.ports(device)) {
      refs.add(port.ref);
      check(port.address, port.ref.orderKey, {port.ref});
    }
    if (component.terminal case final assignment?) {
      final strip = project.terminalStripById(assignment.stripId)!;
      final label = registry.stripLabel(strip);
      check(label, strip.id, refs);
      final tier = component.electrical!.terminals.single;
      expect(registry.terminalNumber(tier.id), '1');
      expect(registry.terminal(tier.id), '$label:1');
      check(registry.terminal(tier.id), tier.id, refs);
      check('1', tier.id, refs, stripId: strip.id);
      expect(
        tools.call('get_net', {
          'endpoint': refs.first.toJson(),
          'stripId':
              project.terminalStrips.firstWhere((s) => s.id != strip.id).id,
        })['items'],
        isEmpty,
      );
    }
  }
}

void main() {
  for (final language in ['cs', 'en']) {
    test('an unplaced tier still owns its label in $language', () {
      final p = unplacedTier(language);
      requireValidProject(p);
      final resolver = ProjectResolver(p);
      final row = _cells(p, BomReportKind.labels).singleWhere(
        (cells) => cells[2] == resolver.fullDesignation(p.components.last),
      );
      expect(row[1], '1');
      final hits =
          PropertySearch(
            row[1],
            key: DeviceProperty.designation,
          ).preview(resolver, language).matches;
      expect(hits.map((hit) => hit.property.component?.id).toSet(), {
        'terminal_a',
        'terminal_b',
      });
      final unplaced =
          hits.singleWhere((hit) => hit.property.endpoint == null).property;
      expect(unplaced.component!.id, 'terminal_b');
      expect(unplaced.unplacedDesignation, row[2]);
      expect(unplaced.occurrence, isNull);
      expect(
        () => resolver.endpointByDesignation(null, row[1], forNet: true),
        throwsA(isA<AmbiguousPort>()),
      );
      expect(
        () => resolver.endpointByDesignation(
          null,
          row[1],
          stripId: 'strip_b',
          forNet: true,
        ),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'invalid_port'),
        ),
      );
    });

    test('exact component labels precede numeric aliases in $language', () {
      final base = addressScene(AddressCase.scope, language);
      final p = base.copyWith(
        components: [
          base.components.first.copyWith(designation: '-X01'),
          base.components.last.copyWith(designation: '-X\u200b1'),
        ],
      );
      requireValidProject(p);
      final resolver = ProjectResolver(p);
      final tools = ProjectReadTools(p);
      final a = p.components.first.id, b = p.components.last.id;
      for (final (label, ids) in [
        ('-X01', [a]),
        ('-X1', [b]),
        ('-X001', [a, b]),
      ]) {
        for (final form in [label, csvCellText(label)]) {
          final rows =
              tools.call('list_components', {'designation': form})['items']
                  as List;
          expect(
            rows.map((r) => r['componentId']),
            unorderedEquals(ids),
            reason: form,
          );
          final matches =
              PropertySearch(
                form,
                key: DeviceProperty.designation,
              ).preview(resolver, language).matches;
          expect(
            matches.map((m) => m.property.component!.id),
            unorderedEquals(ids),
            reason: form,
          );
          if (ids.length > 1) {
            expect(
              () => tools.call('get_net', {'designation': form}),
              throwsA(isA<AmbiguousPort>()),
            );
          } else {
            final sheet = p.pages.singleWhere(
              (s) => s.devices.single.componentId == ids.single,
            );
            expect(
              resolver.endpointByDesignation(null, form, forNet: true),
              sheet.wires.single.to,
            );
          }
        }
      }
    });

    test('global and contextual forms keep their owners in $language', () {
      final p = printedForms(language);
      _verifyForms(p);
      _verifyForms(
        p.copyWith(
          components: p.components.reversed.toList(),
          terminalStrips: p.terminalStrips.reversed.toList(),
          continuationLinks: p.continuationLinks.reversed.toList(),
          pages: p.pages.reversed.toList(),
        ),
      );
    });

    test(
      'a sheet-local port ID takes precedence over a remote short name in $language',
      () {
        final p = shortShadow(language);
        requireValidProject(p);
        final resolver = ProjectResolver(p);
        final tools = ProjectReadTools(p);
        final source = p.pages.last;
        final marker = source.continuations.single;
        final label = ContinuationText(resolver).reference(
          source,
          marker,
          resolver.continuationTargets(marker).single,
        );
        expect(label, '-XA:1');
        for (final (sheet, id) in [
          ('first', 'symbol_a'),
          ('second', 'symbol_b'),
        ]) {
          final ref = TerminalRef(deviceId: id, portId: '1');
          expect(resolver.endpointByDesignation(sheet, label), ref);
          expect(
            tools.call('get_net', {
              'sheetId': sheet,
              'designation': label,
            })['items'],
            tools.call('get_net', {'endpoint': ref.toJson()})['items'],
          );
        }
      },
    );
  }

  test(
    'address keys match whitespace, composition and invisible characters in print',
    () {
      for (final mark in [
        '\u200b',
        '\u2060',
        '\u00ad',
        '\ufeff',
        '\u034f',
        '\u202e',
        '\ufe0f',
        '\u0001',
        '\u2800',
      ]) {
        expect(printedTextKey('  Ve\u030c${mark}tev\t   A '), 'větev a');
      }
    },
  );
  test('an unfinished marker stays unnamed until a label is entered', () {
    final base = addressScene(AddressCase.scope, 'en');
    for (final label in ['', ' \n ', '\u00a0', '\u200b']) {
      final draft = base.copyWith(
        continuationLinks: [
          ContinuationLink(id: 'high', label: label),
          base.continuationLinks.last,
        ],
      );
      expect(
        ProjectResolver(draft).addresses.continuation('high'),
        label == '\u200b' ? '[1]' : isNull,
      );
    }
  });
  test('a printed name or another structure can reserve a short address', () {
    final base = relativeReference('en', collision: false);
    final second = base.pages[1];
    final context = StructureContext(functionPath: ['B']);
    final structured = base.copyWith(
      components: [
        base.components.first,
        base.components.last.copyWith(
          designation: null,
          reference: ComponentReference(
            context: context,
            localDesignation: 'XA',
          ),
        ),
      ],
      pages: [
        base.pages.first,
        second.copyWith(structure: context),
        base.pages.last,
      ],
    );
    final named = base.copyWith(
      continuationLinks: [
        base.continuationLinks.first,
        const ContinuationLink(id: 'low', label: '-XA:1'),
      ],
    );
    for (final p in [structured, named]) {
      requireValidProject(p);
      final resolver = ProjectResolver(p);
      final source = p.pages.last;
      final marker = source.continuations.single;
      final label = ContinuationText(
        resolver,
      ).reference(source, marker, resolver.continuationTargets(marker).single);
      expect(label, '=A-XA:1');
      expect(
        resolver.endpointByDesignation(null, label, forNet: true).ownerId,
        'symbol_a',
      );
    }
  });
  for (final language in ['cs', 'en']) {
    test(
      'preview conflict sources identify their own revision in $language',
      () {
        const connect = {'op': 'connect', 'from': '-XA:1', 'to': '-XB:1'};
        for (final original in [
          '24  V',
          '24\u200b V',
          '24\u0001 V',
          'Ve\u030ctev',
        ]) {
          final insert = <String, Object>{
            'op': 'insert_device',
            'kind': 'pot',
            'designation': printedText(original),
            'x': 680.0,
            'y': 220.0,
          };
          final p = previewConflict(language, original);
          EcadProject apply(List<Map<String, Object>> actions) {
            final plan = ActionPlan.build(
              AssistantActions.decodeBatch(actions),
              project: p,
              sheetId: 'first',
            );
            return (ProjectEngine(p)..execute(plan.commands)).project;
          }

          final joined = apply([connect]);
          for (final resolved in [false, true]) {
            final before = resolved ? joined : p;
            final actions = [
              insert,
              if (resolved) {'op': 'delete_selected'} else connect,
            ];
            final preview = ProjectReadTools(before).call('preview_actions', {
              'baseRevision': before.revision,
              'sheetId': 'first',
              'actions': actions,
              if (resolved) 'selectedDeviceIds': ['symbol_b'],
            });
            final revision = resolved ? before : apply(actions);
            final names = ProjectResolver(revision).addresses;
            final tools = ProjectReadTools(revision);
            final conflicts =
                preview[resolved ? 'resolved' : 'introduced'] as List;
            final ids = <String>{};
            for (final item in conflicts) {
              final potential = item['potential'];
              if (potential == null || potential['conflict'] == null) continue;
              for (final key in ['source', 'conflict']) {
                final source = potential[key];
                final name = source['name'] as String;
                final id = source['markerId'] as String;
                ids.add(id);
                expect(item['message'], contains(name));
                expect(names.occurrences(name).single.ref.ownerId, id);
                expect(names.continuation(source['linkId'] as String), name);
                expect(
                  tools.call('get_net', {'designation': name})['items'],
                  tools.call('get_net', {
                    'endpoint': ContinuationRef(markerId: id).toJson(),
                  })['items'],
                );
                expect(
                  PropertySearch(name)
                      .preview(ProjectResolver(revision), language)
                      .matches
                      .map((m) => m.property.endpoint?.ownerId)
                      .nonNulls,
                  [id],
                );
              }
            }
            expect(ids, {'marker_first', 'marker_second'});
          }
        }
      },
    );
    for (final collision in [false, true]) {
      test(
        'short references resolve their own port in $language, collision $collision',
        () {
          final p = relativeReference(language, collision: collision);
          requireValidProject(p);
          final resolver = ProjectResolver(p);
          final source = p.pages.last;
          final m = source.continuations.single;
          final target = resolver.continuationTargets(m).single;
          const ref = TerminalRef(deviceId: 'symbol_a', portId: '1');
          for (final format in ['{device.short}:{pin}', '{address.short}']) {
            final text = ContinuationText(
              resolver,
            ).reference(source, m.copyWith(referenceFormat: format), target);
            expect(text, collision ? '=A-XA:1' : '-XA:1');
            expect(
              resolver.endpointByDesignation(null, text, forNet: true),
              ref,
            );
            expect(
              PropertySearch(text, caseSensitive: true)
                  .preview(resolver, language)
                  .matches
                  .map((m) => m.property.endpoint)
                  .nonNulls,
              [ref],
            );
          }
        },
      );
    }
    for (final entry in visibleSources(language).entries) {
      test(
        'unique printed potential names and reverse lookup in $language, ${entry.key}',
        () {
          final p = entry.value;
          requireValidProject(p);
          _everyOrder(p);
          final names =
              _cells(
                p,
                BomReportKind.potentials,
              ).map((cells) => cells.first).toSet();
          expect(names, hasLength(p.continuationLinks.length));
          final pins =
              ProjectReadTools(p).call('list_connector_pins', {})['items']
                  as List;
          expect(pins.map((row) => row['potential']), unorderedEquals(names));
          final resolver = ProjectResolver(p);
          for (final sheet in p.pages) {
            final marker = sheet.continuations.single;
            final name = resolver.addresses.continuation(marker.linkId)!;
            final alternate =
                name.replaceAll(' ', '   ').replaceAll('ě', 'e\u030c') +
                '\u200b';
            expect(
              resolver.endpointByDesignation(null, alternate).ownerId,
              marker.id,
            );
            expect(
              PropertySearch(alternate)
                  .preview(resolver, language)
                  .matches
                  .single
                  .property
                  .endpoint
                  ?.ownerId,
              marker.id,
            );
          }
        },
      );
    }
    test(
      'a complete reference to a block names exactly its port in $language',
      () {
        final p = blockReference(language);
        requireValidProject(p);
        _everyOrder(p);
        final resolver = ProjectResolver(p);
        final source = p.pages[1];
        final m = source.continuations.single;
        final target = resolver.continuationTargets(m).single;
        final label = ContinuationText(resolver).reference(source, m, target);
        const ref = TerminalRef(deviceId: 'landing', portId: 'block_port');
        expect(label, resolver.addresses.endpoint(ref));
        for (final format in ['{device.short}:{pin}', '{address}']) {
          expect(
            ContinuationText(
              resolver,
            ).reference(source, m.copyWith(referenceFormat: format), target),
            label,
          );
        }
        expect(resolver.endpointByDesignation(null, label, forNet: true), ref);
        expect(label, '-X1:1@2 [${Msg.reportUnassignedSide.render(language)}]');
      },
    );
    for (final variant in AddressCase.values) {
      test(
        'printed addresses, cells and reverse lookup in $language, ${variant.name}',
        () {
          final project = addressScene(variant, language);
          requireValidProject(project);
          _everyOrder(project);
          final contacts = _cells(project, BomReportKind.connectionPoints);
          final pins = _cells(project, BomReportKind.terminals);
          switch (variant) {
            case AddressCase.block:
              const ref = TerminalRef(deviceId: 'first', portId: 'in');
              final resolver = ProjectResolver(project);
              expect(resolver.endpointByDesignation(null, '-XP:1.1'), ref);
              expect(
                resolver.endpointByDesignation(null, '-XP:1.1', forNet: true),
                ref,
              );
              expect(
                resolver
                    .pinLabels(project.pages.first.devices.single)
                    .map((p) => p.text),
                containsAll(['1.1', '1.2']),
              );
            case AddressCase.suffix:
              final literal = '-XP:1.1 [${Msg.reportPin.render(language)}]';
              expect(pins.map((r) => r.first).toSet(), hasLength(3));
              expect(pins.singleWhere((r) => r[5] == '12 V').first, literal);
              expect(
                pins.singleWhere((r) => r[5] == '5 V').first,
                '$literal [2]',
              );
            case AddressCase.single:
              final byPin = {for (final row in pins) row[5]: row.first};
              expect(byPin, {for (final row in contacts) row[3]: row.first});
              expect(byPin.values.toSet(), {'-XP:1:1', '-XP:1:1 [2]'});
              expect(
                _cells(
                  project.copyWith(
                    components: project.components.reversed.toList(),
                  ),
                  BomReportKind.terminals,
                ),
                pins,
              );
            case AddressCase.scope:
              final labels = _cells(project, BomReportKind.labels);
              expect(
                {
                  for (final row in labels)
                    if (row[2].startsWith('-X')) row[2]: row[1],
                },
                {'-XA:1': '24 V [A]', '-XB:1': '24 V [B]'},
              );
            case AddressCase.catalogue:
              expect(
                {for (final row in contacts) row[0]: row[2]},
                {'-X1:1': '24 V', '-X1:2': 'Feed'},
              );
            case AddressCase.repeated:
              expect(contacts.map((c) => c[4]), everyElement('1, 10, 20'));
              expect(pins.single[3], contains('24 V, Service'));
              final engine = ProjectEngine(project);
              final reorder = ReorderSheets([
                'symbol_sheet',
                'locked',
                'normal',
              ]);
              expect(
                () => engine.execute([reorder]),
                throwsA(
                  isA<EcadException>().having(
                    (e) => e.code,
                    'code',
                    'locked_sheet',
                  ),
                ),
              );
              engine.execute([const SetSheetLocked('locked', false)]);
              engine.execute([reorder]);
              expect(_identities(engine.project), _identities(project));
          }
        },
      );
    }
  }

  test('padded component queries retain pin text and assigned suffixes', () {
    final base = addressScene(AddressCase.suffix, 'en');
    final p = base.copyWith(
      components: [base.components.single.copyWith(designation: '-XP001')],
    );
    requireValidProject(p);
    _everyOrder(p);
    final resolver = ProjectResolver(p);
    const first = TerminalRef(deviceId: 'first', portId: 'in');
    const second = TerminalRef(deviceId: 'second', portId: 'in');
    const alias = 'xp1:1.1';
    expect(resolver.endpointByDesignation(null, alias), first);
    expect(
      resolver.endpointByDesignation(
        null,
        '-XP01:1.1 [Connector pin] [2]',
        forNet: true,
      ),
      second,
    );
    final matches = PropertySearch(alias).preview(resolver, 'en').matches;
    expect(matches.map((m) => m.property.endpoint), contains(first));
    expect(resolver.addresses.occurrences('xp1:01.1'), isEmpty);
  });

  test('an unplaced literal name still wins over a dashless port alias', () {
    final base = addressScene(AddressCase.scope, 'en');
    final p = base.copyWith(
      components: [
        base.components.first.copyWith(designation: '-XA01'),
        base.components.last.copyWith(designation: 'XA1'),
      ],
      pages: [base.pages.first],
    );
    requireValidProject(p);
    final resolver = ProjectResolver(p);
    expect(
      resolver.endpointByDesignation(null, '-xa001:1', forNet: true).ownerId,
      'symbol_a',
    );
    expect(
      () => resolver.endpointByDesignation(null, 'xa001:1', forNet: true),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'invalid_port'),
      ),
    );
  });

  test('padded continuation labels stay literal', () {
    final base = addressScene(AddressCase.scope, 'en');
    final p = base.copyWith(
      continuationLinks: const [
        ContinuationLink(id: 'high', label: 'L01'),
        ContinuationLink(id: 'low', label: 'L1'),
      ],
    );
    requireValidProject(p);
    final resolver = ProjectResolver(p);
    expect(resolver.endpointByDesignation(null, 'L01').ownerId, 'marker_first');
    expect(resolver.endpointByDesignation(null, 'L1').ownerId, 'marker_second');
    expect(
      () => resolver.endpointByDesignation(null, 'L001'),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'invalid_port'),
      ),
    );
  });

  test(
    'a connector pin and a side with the same designation remain distinct',
    () {
      final project = addressScene(AddressCase.block, 'en');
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
      final block = suppliedSheet(
        'block',
        '2',
        blockOccurrence(clamp, id: 'block_view'),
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
          suppliedSheet(
            'block',
            '1',
            blockOccurrence(clamp.device),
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
            final other = suppliedSheet(
              'block',
              '3',
              blockOccurrence(upper, id: 'upperBlock'),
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
            _everyOrder(project.copyWith(documentLanguage: 'cs'));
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
              _everyOrder(duplicateName.copyWith(documentLanguage: 'cs'));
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

  test('a number on a block follows the pin when its side is unknown', () {
    final p = _model(_Pair.block, true, true, true);
    final engine = ProjectEngine(p)..execute([
      WireNumbering(
        p,
      ).preview(fixed: [(wireId: 'field', number: 'TW09')]).command,
    ]);
    final saved = engine.project;
    List<ReportRow> pairRows(BomReportKind kind) =>
        buildWiringTable(
          saved,
          kind,
        ).rows.where((r) => r.componentIds.contains('pair')).toList();
    const detail = 'Connector pin -XP:1 [side undetermined] → -X1:1@2:1 (TW09)';
    expect(pairRows(BomReportKind.wiring).single.cells[8], 'TW09');
    expect(
      pairRows(BomReportKind.terminals).single.cells[3],
      '1.1 → Undetermined\n1.2 → Undetermined\n$detail',
    );
    expect(
      pairRows(BomReportKind.connectionPoints).map((r) => r.cells[2]),
      List.filled(2, 'Undetermined\n$detail'),
    );
  });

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
