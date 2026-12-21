// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';
import 'junction_scene.dart' as junction;

import 'support.dart';

Wire _lead() => Wire(
  id: 'lead',
  from: const TerminalRef(deviceId: 'x', portId: 'bottom'),
  to: const ContinuationRef(markerId: 'out'),
);

EcadProject _project() {
  Device block(String id, Vec2 position, PortSide side) => Device(
    id: id,
    componentId: 'component_$id',
    functionId: 'function_$id',
    position: position,
    symbol: PortBlockSpec(
      width: 20,
      height: 20,
      ports: [
        BlockPort(id: 'pin', terminalId: 'pin_$id', side: side, fraction: .5),
        if (id == 'k')
          const BlockPort(
            id: 'free',
            terminalId: 'spare_pin',
            side: PortSide.top,
            fraction: .5,
          ),
      ],
    ),
  );
  final k = block('k', const Vec2(100, 100), PortSide.right);
  final q = block('q', const Vec2(400, 300), PortSide.left);
  final x = Device(
    id: 'x',
    componentId: 'component_x',
    functionId: 'function_x',
    symbol: TerminalSymbolSpec(terminalId: 'pin_x'),
    position: const Vec2(260, 230),
  );
  Sheet view(String id, String number, double origin) => Sheet(
    id: id,
    name: id,
    number: number,
    type: SheetType.cabinetLayout,
    width: 200,
    height: 200,
    paperSizeMm: const SizeMm(width: 200, height: 200),
    mountingView: MountingView(
      layoutId: 'plate',
      originMm: Vec2(origin, 0),
      viewport: const RectUnits(x: 0, y: 0, width: 100, height: 100),
    ),
  );
  return EcadProject(
    id: 'panel',
    name: 'Panel',
    revision: 17,
    terminalStrips: [
      TerminalStrip(
        id: 'strip',
        reference: ComponentReference(localDesignation: 'X1'),
      ),
    ],
    articles: [
      for (final id in ['relay', 'switch', 'unused'])
        Article(id: id, name: id, unit: QuantityUnit.piece),
    ],
    components: [
      syntheticComponent(k).copyWith(designation: '-K1', articleId: 'relay'),
      syntheticComponent(q).copyWith(
        designation: '-Q1',
        articleId: 'switch',
        mountingSizeOverrideMm: const DimensionsMm(width: 4, height: 16),
      ),
      syntheticComponent(x).copyWith(
        designation: null,
        terminal: TerminalAssignment(stripId: 'strip', number: '3'),
      ),
      const Component(
        id: 'spare',
        designation: '-Q2',
        usage: ComponentUsage.spare,
        articleId: 'switch',
      ),
      const Component(id: 'surface', designation: '-U1'),
      const Component(
        id: 'hidden',
        designation: '-U2',
        mountingSizeOverrideMm: DimensionsMm(width: 10, height: 10),
      ),
      const Component(
        id: 'material',
        kind: ComponentKind.material,
        quantity: Quantity.millimetres(null),
      ),
    ],
    mountingLayouts: [
      MountingLayout(
        id: 'plate',
        name: 'Plate',
        widthMm: 300,
        heightMm: 200,
        surfaceComponentId: 'surface',
        placements: const [
          MountingPlacement(
            id: 'body',
            componentId: 'component_q',
            centerMm: Vec2(57, 30),
            rotation: 90,
          ),
          MountingPlacement(
            id: 'outside',
            componentId: 'hidden',
            centerMm: Vec2(250, 140),
          ),
        ],
      ),
    ],
    continuationLinks: const [
      ContinuationLink(id: 'link', label: 'L'),
      ContinuationLink(id: 'other', label: 'M'),
    ],
    pages: [
      Sheet(
        id: 'first',
        name: 'Source',
        number: '1',
        devices: [
          x,
          k,
          q.copyWith(
            id: 'ref',
            position: const Vec2(600, 100),
            mode: OccurrenceMode.reference,
          ),
        ],
        corners: const [
          ConnectionCorner(
            id: 'corner',
            position: Vec2(260, 100),
            orientation: CornerOrientation.topRight,
          ),
        ],
        continuations: const [
          ContinuationMarker(
            id: 'out',
            linkId: 'link',
            position: Vec2(360, 400),
            direction: PortSide.top,
          ),
        ],
        wires: [_lead()],
      ),
      Sheet(
        id: 'second',
        name: 'Load',
        number: '2',
        devices: [q],
        continuations: const [
          ContinuationMarker(
            id: 'in',
            linkId: 'link',
            position: Vec2(100, 300),
            direction: PortSide.right,
          ),
          ContinuationMarker(
            id: 'loose',
            linkId: 'other',
            position: Vec2(200, 500),
          ),
        ],
      ),
      view('left', '3', 0),
      view('right', '4', 60),
    ],
  );
}

List<T> _all<T>(ProjectQueries q, QueryPage<T> Function(QueryWindow) read) {
  final items = <T>[];
  int? offset = 0;
  while (offset != null) {
    final page = read(QueryWindow(offset: offset, limit: 1));
    expect(
      (page.projectId, page.revision, page.offset),
      (q.projectId, q.revision, offset),
    );
    expect(page.items.length, lessThanOrEqualTo(1));
    items.addAll(page.items);
    if (page.nextOffset != null) {
      expect(page.items, hasLength(1));
      expect(page.nextOffset, items.length);
    }
    offset = page.nextOffset;
  }
  return items;
}

class _ProbeWire extends Wire {
  _ProbeWire()
    : super(
        id: 'w0',
        from: const CornerRef(cornerId: 'a0', portId: 'a'),
        to: const CornerRef(cornerId: 'b0', portId: 'b'),
      );

  int reads = 0;
  @override
  WireEndpoint get from {
    reads++;
    return super.from;
  }
}

void main() {
  test(
    'a continuation carries the wire section across sheets but a terminal separates runs',
    () {
      final base = _project();
      final engine = ProjectEngine(
        base,
      )..execute([UpdateWire('first', _lead().copyWith(crossSectionMm2: 2.5))]);
      final wires = ProjectQueries(engine.project).netWires('corner').items;
      expect(
        wires
            .singleWhere((w) => w.sheetId == 'second')
            .effectiveCrossSectionMm2,
        2.5,
      );
      expect(
        wires
            .where((w) => w.automatic && w.sheetId == 'first')
            .map((w) => w.effectiveCrossSectionMm2),
        [null, null],
      );
      final rows =
          ProjectReadTools(
                engine.project,
              ).call('list_net_wires', {'netId': 'corner'})['items']
              as List;
      expect(
        rows.singleWhere(
          (r) => r['sheetId'] == 'second',
        )['effectiveCrossSectionMm2'],
        2.5,
      );
    },
  );

  test(
    'crossing joins real terminals and retains every arm through history and storage',
    () {
      final original = junction.scene(manualRail: false, manualDrop: false);
      final engine = ProjectEngine(original);
      var queries = ProjectQueries(original);
      void check(EcadProject project, int count) {
        queries = queries.updated(project);
        final net = queries.terminals('component_west').items.single.netId!;
        expect(queries.netTerminals(net).items, hasLength(count));
        expect(queries.netWires(net).items, hasLength(count == 4 ? 4 : 1));
        expect(queries.components().items, hasLength(4));
      }

      check(original, 2);
      engine.execute(
        JunctionPlacement(original, 'diagram', junction.cross).choices(),
      );
      check(engine.project, 4);
      final saved = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      check(saved, 4);
      final node = saved.pages.single.corners.single;
      expect(node.arms, ['inlet', 'outlet', 'branch', 'opposite']);
      expect(node.orientation, junction.cross.orientation);
      final read = ProjectReadTools(saved);
      List<Map<String, dynamic>> rows(String tool) =>
          (read.call(tool, const {'sheetId': 'diagram'})['items'] as List)
              .cast<Map<String, dynamic>>();
      expect(
        rows('get_sheet').singleWhere((r) => r['type'] == 'corner')['kind'],
        'cross',
      );
      expect([
        for (final row in rows('list_ports'))
          if (row['endpoint']['kind'] == 'corner') row['endpoint']['portId'],
      ], unorderedEquals(node.arms));
      expect(
        ProjectFindings(
          saved,
        ).changesSince(ProjectFindings(original)).introduced,
        isEmpty,
      );
      engine.execute([const DeleteConnectionCorner('diagram', 'junction')]);
      check(engine.project, 2);
      expect(engine.undo(), isTrue);
      check(engine.project, 4);
      expect(engine.undo(), isTrue);
      check(engine.project, 2);
      expect(engine.redo(), isTrue);
      check(engine.project, 4);
    },
  );

  test('a through terminal reaches both sheets via a corner and a link', () {
    final q = ProjectQueries(_project());
    final relay = q.components(designation: ' -k1 ').items.single;
    final pins = _all(q, (w) => q.terminals(relay.componentId, window: w));
    expect(pins.last.netId, isNull);
    final net = pins.first.netId!;
    expect(net, 'corner');
    final terminal = q.components(designation: '-X1:3').items.single;
    expect(q.components(stripId: 'strip', terminalNumber: '3').items, [
      terminal,
    ]);
    final physical = q.terminals(terminal.componentId).items.single;
    expect(physical.netId, net);
    final peers = _all(
      q,
      (w) =>
          q.netTerminals(net, exceptTerminalId: physical.terminalId, window: w),
    );
    expect(peers.map((p) => p.terminalId), ['pin_k', 'pin_q']);
    expect(
      q.components(componentId: peers.first.componentId).items.single,
      relay,
    );
    final sides = _all(
      q,
      (w) => q.ports(
        terminal.componentId,
        terminalId: physical.terminalId,
        window: w,
      ),
    );
    expect(sides.map((s) => (s.ref.portId, s.label, s.wired)), [
      ('bottom', '2', true),
      ('top', '1', true),
    ]);
    final wires = _all(q, (w) => q.netWires(net, window: w));
    expect(wires.where((w) => w.automatic), hasLength(3));
    expect(wires.singleWhere((w) => !w.automatic).wireId, 'lead');
    expect(wires.map((w) => w.sheetId).toSet(), {'first', 'second'});
    expect(q.netWires(net, terminalId: 'pin_x').items, hasLength(2));
    expect(q.ports('component_q').items.single.ref.deviceId, 'q');
    expect(
      q.ports('component_k', terminalId: 'spare_pin').items.single.wired,
      isFalse,
    );
    expect(q.netWires('unknown').items, isEmpty);
    expect(q.netTerminals('pin_q').items, isEmpty);
    expect(q.terminals('unknown').items, isEmpty);
    final target = q.continuations(fromMarkerId: 'out').items.single;
    expect(
      (target.markerId, target.sheetId, target.wired, target.netId),
      ('in', 'second', true, net),
    );
    expect(q.continuations(linkId: 'other').items.single.netId, isNull);
    expect(q.continuations(fromMarkerId: 'absent').items, isEmpty);
  });

  test('reference and mounting views count one physical part', () {
    final q = ProjectQueries(_project());
    final part = q.components(designation: '-Q1').items.single;
    expect((part.occurrences, part.mountingViews), (2, 2));
    final drawings = _all(q, (w) => q.occurrences(part.componentId, window: w));
    expect(drawings.map((d) => (d.sheetId, d.mode, d.isMain)), [
      ('second', OccurrenceMode.wiring, true),
      ('first', OccurrenceMode.reference, false),
    ]);
    expect(q.crossReferences('ref').items, [drawings.first]);
    expect(q.crossReferences('unknown').items, isEmpty);
    final mounts = _all(q, (w) => q.mounting(part.componentId, window: w));
    expect(mounts.map((m) => m.sheetId), ['left', 'right']);
    expect(
      mounts.map((m) => (m.placementId, m.layoutId, m.centerMm, m.rotation)),
      everyElement(('body', 'plate', const Vec2(57, 30), 90.0)),
    );
    final hidden = q.mounting('hidden').items.single;
    expect((hidden.placementId, hidden.sheetId), ('outside', null));
    expect(q.mounting('surface').items.map((m) => m.sheetId), [
      'left',
      'right',
    ]);
    expect(q.mounting('unknown').items, isEmpty);
    expect(q.mounting('material').items, isEmpty);
    final row = _all(
      q,
      (w) => q.bomItems(window: w),
    ).singleWhere((r) => r.rowKey == part.rowKey);
    expect((row.components, row.represented, row.knownBaseUnits), (2, 1, 2));
    expect(
      q.components(rowKey: row.rowKey, represented: false).items.single.usage,
      ComponentUsage.spare,
    );
    expect(q.components(articleId: 'switch').items, hasLength(2));
    expect(q.articles(assigned: false).items.single.articleId, 'unused');
    expect(
      q.components(represented: false).items.map((c) => c.componentId),
      unorderedEquals(['hidden', 'spare', 'material']),
    );
    final unused = q.bomItems(represented: false).items;
    expect(unused, hasLength(2));
    expect(
      unused.singleWhere((r) => r.unit == QuantityUnit.metre).unknownQuantities,
      1,
    );
  });

  test('paging is bounded, immutable, stable and scoped to one snapshot', () {
    final p = _project();
    final q = ProjectQueries(p);
    expect((q.projectId, q.revision), ('panel', 17));
    for (final window in const [
      QueryWindow(offset: -1),
      QueryWindow(limit: 0),
      QueryWindow(limit: QueryWindow.maxLimit + 1),
    ]) {
      expect(() => q.components(window: window), throwsRangeError);
    }
    expect(q.components(window: const QueryWindow(offset: 999)).items, isEmpty);
    expect(() => q.articles().items.clear(), throwsUnsupportedError);
    final many = q.updated(
      p.copyWith(
        articles: [
          ...p.articles,
          for (var i = 0; i < 100; i++)
            Article(id: 'part$i', name: 'Part', unit: QuantityUnit.piece),
        ],
      ),
    );
    final first = many.articles(
      window: const QueryWindow(limit: QueryWindow.maxLimit),
    );
    expect(first.items, hasLength(QueryWindow.maxLimit));
    final last = many.articles(window: QueryWindow(offset: first.nextOffset!));
    expect(last.items, hasLength(3));
    expect(last.nextOffset, isNull);
    expect({...first.items, ...last.items}, hasLength(103));
    expect(q.updated(p), same(q));
    expect(() => q.updated(p.copyWith(id: 'different')), throwsArgumentError);
    final reversed = q.updated(
      p.copyWith(
        pages: p.pages.reversed.toList(),
        components: p.components.reversed.toList(),
      ),
    );
    expect(
      _all(q, (w) => q.components(window: w)),
      reversed.components().items,
    );
    expect(_all(q, (w) => q.articles(window: w)), reversed.articles().items);
    expect(
      _all(q, (w) => q.continuations(window: w)),
      reversed.continuations().items,
    );
    expect(q.netWires('corner').items, reversed.netWires('corner').items);
    final alternate = q.updated(
      p.copyWith(
        pages: [p.pages.first.copyWith(wires: []), ...p.pages.skip(1)],
      ),
    );
    expect(alternate.revision, q.revision);
    expect(alternate.netWires('corner').items, hasLength(2));
    expect(q.netWires('corner').items, hasLength(4));
  });

  test('a large offset stops at the end of filtered results', () {
    final q = ProjectQueries(_project());
    const far = QueryWindow(offset: 1000000000, limit: 1);
    for (final page in <QueryPage<Object>>[
      q.components(window: far),
      q.components(represented: false, window: far),
      q.articles(assigned: false, window: far),
      q.bomItems(represented: true, window: far),
      q.netTerminals('corner', window: far),
      q.netWires('corner', window: far),
    ]) {
      expect(page.items, isEmpty);
      expect(page.offset, far.offset);
      expect(page.nextOffset, isNull);
    }
  });

  test('queries on 8000 disjoint nets do not revisit other nets', () {
    const size = 8000;
    const width = 32;
    final probe = _ProbeWire();
    final project = EcadProject(
      id: 'project',
      name: 'Isolated pairs',
      pages: [
        for (var start = 0; start < size; start += width)
          Sheet(
            id: 's$start',
            number: '$start',
            name: 'Pairs',
            corners: [
              for (var i = start; i < start + width; i++) ...[
                ConnectionCorner(
                  id: 'a$i',
                  position: Vec2(100, 50.0 + (i - start) * 15),
                ),
                ConnectionCorner(
                  id: 'b$i',
                  orientation: CornerOrientation.topRight,
                  position: Vec2(200, 50.0 + (i - start) * 15),
                ),
              ],
            ],
            wires: [
              for (var i = start; i < start + width; i++)
                if (i == 0)
                  probe
                else
                  Wire(
                    id: 'w$i',
                    from: CornerRef(cornerId: 'a$i', portId: 'a'),
                    to: CornerRef(cornerId: 'b$i', portId: 'b'),
                  ),
            ],
          ),
      ],
    );
    final q = ProjectQueries(project);
    expect(ConnectivityIndex.build(project).wiredNodes, hasLength(2 * size));
    const one = QueryWindow(limit: 1);
    expect(q.netTerminals('a0', window: one).items, isEmpty);
    expect(q.netWires('a0', window: one).items.single.wireId, 'w0');
    expect(
      q.physicalConnections(netId: 'a0', window: one).items.single.step.wire.id,
      'w0',
    );
    probe.reads = 0;
    for (var i = 1; i < size; i++) {
      final page = q.netTerminals('a$i', window: one);
      expect(page.items, isEmpty);
      expect(page.nextOffset, isNull);
      expect(q.netWires('a$i', window: one).items.single.wireId, 'w$i');
      expect(
        q
            .physicalConnections(netId: 'a$i', window: one)
            .items
            .single
            .step
            .wire
            .id,
        'w$i',
      );
    }
    expect(probe.reads, 0);
  });

  test(
    'cycles, parallel routes and two ends on one node preserve every wire',
    () {
      Wire route(String id, String a, String b) => Wire(
        id: id,
        from: TerminalRef(deviceId: a, portId: 'bottom'),
        to: TerminalRef(deviceId: b, portId: 'top'),
      );
      final p = terminalProject(
        const {
          'a': Vec2(100, 100),
          'b': Vec2(200, 200),
          'c': Vec2(300, 300),
          'd': Vec2(400, 400),
        },
        wires: [
          route('bc', 'b', 'c'),
          route('ca', 'c', 'a'),
          route('ab', 'a', 'b'),
          route('parallel', 'a', 'b'),
          route('loop', 'd', 'd'),
        ],
      );
      final q = ProjectQueries(p);
      final net = q.terminals('component_a').items.single.netId!;
      expect(
        q.netTerminals(net).items.map((t) => t.componentId),
        unorderedEquals(['component_a', 'component_b', 'component_c']),
      );
      expect(q.netWires(net).items.map((w) => w.wireId), [
        'ab',
        'bc',
        'ca',
        'parallel',
      ]);
      final loop = q.terminals('component_d').items.single;
      expect(q.netTerminals(loop.netId!).items, [loop]);
      expect(q.netWires(loop.netId!).items.single.wireId, 'loop');
    },
  );

  test('random transactions agree with full graph and inventory scans', () {
    final random = Random(213);
    final engine = ProjectEngine(_project());
    var queries = ProjectQueries(engine.project);
    for (var i = 0; i < 80; i++) {
      final p = engine.project;
      final sheet = p.sheetById('first')!;
      final marker = sheet.continuations.single;
      final layout = p.mountingLayouts.single;
      switch (random.nextInt(9)) {
        case 0 when engine.canUndo:
          engine.undo();
        case 1 when engine.canRedo:
          engine.redo();
        case 2:
          engine.execute([
            if (sheet.wires.isEmpty)
              AddWire('first', _lead())
            else
              const DeleteWire('first', 'lead'),
          ]);
        case 3:
          engine.execute([
            UpdateContinuationMarker(
              'first',
              marker.copyWith(
                linkId: marker.linkId == 'link' ? 'other' : 'link',
              ),
            ),
          ]);
        case 4:
          engine.execute([
            UpdateMountingLayout(
              layout.copyWith(
                placements: [
                  layout.placements.first.copyWith(
                    centerMm: Vec2(random.nextInt(220) + 10, 30),
                    rotation: random.nextBool() ? 0 : 90,
                  ),
                  layout.placements.last,
                ],
              ),
            ),
          ]);
        case 5:
          final component = p.components[random.nextInt(4)];
          engine.execute([
            UpdateComponent(
              component.copyWith(
                articleId:
                    [null, 'relay', 'switch', 'unused'][random.nextInt(4)],
              ),
            ),
          ]);
        case 6:
          final ref = sheet.deviceById('ref');
          engine.execute([
            if (ref != null)
              DeleteDevices('first', {'ref'})
            else
              AddDevice(
                'first',
                p
                    .sheetById('second')!
                    .devices
                    .single
                    .copyWith(
                      id: 'ref',
                      position: const Vec2(600, 100),
                      mode: OccurrenceMode.reference,
                    ),
              ),
          ]);
        case 7:
          engine.execute([
            ReorderSheets(p.pages.map((s) => s.id).toList()..shuffle(random)),
          ]);
        default:
          engine.execute([
            if (sheet.corners.isEmpty)
              AddConnectionCorner(
                'first',
                const ConnectionCorner(
                  id: 'corner',
                  position: Vec2(260, 100),
                  orientation: CornerOrientation.topRight,
                ),
              )
            else
              const DeleteConnectionCorner('first', 'corner'),
          ]);
      }
      queries = queries.updated(engine.project);
      expect(queries.revision, engine.project.revision);
      _checkGraph(engine.project, queries);
      _checkInventory(engine.project, queries);
    }
  });
}

void _checkGraph(EcadProject project, ProjectQueries q) {
  final edges = <(String, String)>[];
  final wires = <(String, WireEndpoint, WireEndpoint, bool)>[];
  final pins = <String>{};
  final markers = <String, String>{};
  for (final s in project.pages) {
    for (final m in s.continuations) {
      markers[m.id] = m.linkId;
    }
    String node(WireEndpoint ref) => switch (ref) {
      TerminalRef(:final deviceId, :final portId) =>
        terminalIdFor(s.deviceById(deviceId)!, portId)!,
      CornerRef(:final cornerId) => cornerId,
      ContinuationRef(:final markerId) => markers[markerId]!,
    };
    void add(WireEndpoint a, WireEndpoint b, bool automatic) {
      edges.add((node(a), node(b)));
      wires.add((s.id, a, b, automatic));
    }

    final occupied = <WireEndpoint>{};
    for (final w in s.wires) {
      add(w.from, w.to, false);
      occupied.addAll([w.from, w.to]);
    }
    // Aligned pairs in this fixture have no intervening ports or obstacles.
    final ports = SheetRouting(s).ports;
    for (final a in ports.entries) {
      if (occupied.contains(a.key)) continue;
      for (final b in ports.entries) {
        if (occupied.contains(b.key) || a.key.ownerId == b.key.ownerId)
          continue;
        final delta = b.value.point - a.value.point;
        if (delta.x < 0 || delta.y < 0 || delta == Vec2.zero) continue;
        if (a.value.direction * delta.length == delta &&
            a.value.direction == -b.value.direction) {
          add(a.key, b.key, true);
        }
      }
    }
  }
  for (final c in project.components) {
    final terminals = c.electrical?.terminals ?? const <ComponentTerminal>[];
    pins.addAll(terminals.map((t) => t.id));
    expect(
      q.terminals(c.id).items.map((t) => t.terminalId),
      unorderedEquals(terminals.map((t) => t.id)),
    );
  }
  for (final c in project.components) {
    for (final t in q.terminals(c.id).items) {
      final members = {t.terminalId};
      var count = 0;
      while (members.length > count) {
        count = members.length;
        for (final (a, b) in edges) {
          if (members.contains(a)) members.add(b);
          if (members.contains(b)) members.add(a);
        }
      }
      if (members.length == 1) {
        expect(t.netId, isNull);
      } else {
        expect(t.netId, (members.toList()..sort()).first);
        expect(
          q.netTerminals(t.netId!).items.map((p) => p.terminalId),
          unorderedEquals(members.where(pins.contains)),
        );
        expect(
          q
              .netWires(t.netId!)
              .items
              .map((w) => (w.sheetId, w.from, w.to, w.automatic)),
          unorderedEquals([
            for (final (i, edge) in edges.indexed)
              if (members.contains(edge.$1)) wires[i],
          ]),
        );
      }
    }
  }
  for (final m in markers.entries) {
    expect(
      q.continuations(fromMarkerId: m.key).items.map((r) => r.markerId),
      unorderedEquals(
        markers.keys.where((id) => id != m.key && markers[id] == m.value),
      ),
    );
  }
}

void _checkInventory(EcadProject p, ProjectQueries q) {
  final parts = q.components().items;
  expect(
    parts.map((r) => r.componentId),
    unorderedEquals(p.components.map((c) => c.id)),
  );
  for (final c in p.components) {
    final drawings = [
      for (final s in p.pages)
        for (final d in s.devices)
          if (d.componentId == c.id) (s.id, d.id, d.mode),
    ];
    expect(
      q.occurrences(c.id).items.map((d) => (d.sheetId, d.deviceId, d.mode)),
      unorderedEquals(drawings),
    );
    final part = parts.singleWhere((r) => r.componentId == c.id);
    expect((part.articleId, part.occurrences), (c.articleId, drawings.length));
    final group = p.components.where(
      (other) =>
          c.articleId == null
              ? c.id == other.id
              : c.articleId == other.articleId,
    );
    expect(
      q.components(rowKey: part.rowKey).items.map((r) => r.componentId),
      unorderedEquals(group.map((member) => member.id)),
    );
    expect(
      q.bomItems().items.singleWhere((r) => r.rowKey == part.rowKey).components,
      group.length,
    );
  }
  for (final a in q.articles().items) {
    expect(
      a.components,
      p.components.where((c) => c.articleId == a.articleId).length,
    );
  }
  final placement = p.mountingLayouts.single.placements.first;
  final x = placement.centerMm.x;
  final half = placement.rotation == 90 ? 8 : 2;
  final visible = [
    for (final page in p.pages)
      if (page.mountingView case final v?)
        if (x + half > v.originMm.x &&
            x - half < v.originMm.x + v.viewport.width)
          page.id,
  ];
  expect(
    q.mounting(placement.componentId).items.map((r) => r.sheetId),
    unorderedEquals(visible.isEmpty ? [null] : visible),
  );
}
