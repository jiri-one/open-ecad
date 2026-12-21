// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'junction_scene.dart' as junction;
import 'support.dart';

TerminalRef _pin(String id, [String port = 'port']) =>
    TerminalRef(deviceId: id, portId: port);
CornerRef _arm(String id, String port) => CornerRef(cornerId: id, portId: port);
Wire _wire(String id, WireEndpoint a, WireEndpoint b) =>
    Wire(id: id, from: a, to: b);
Sheet _sheet(
  List<Wire> wires, {
  List<ConnectionCorner> corners = const [],
  List<Device> devices = const [],
}) => Sheet(
  id: 's',
  name: 'Wiring',
  number: '1',
  devices: devices,
  corners: corners,
  wires: wires,
);

EcadProject _project(Sheet sheet) =>
    syntheticProject(id: 'p', name: 'Physical', pages: [sheet]);

ConnectionCorner _bend(String id, double x, double y) => ConnectionCorner(
  id: id,
  position: Vec2(x, y),
  manualPorts: ManualPorts(['a', 'b']),
);

List<(String, WireEndpoint, WireEndpoint)> _steps(PhysicalConnection path) => [
  for (final s in path.steps) (s.wire.id, s.from, s.to),
];

Sheet _parallel() => _sheet(
  [
    for (final id in ['upper', 'lower']) ...[
      _wire('${id}_out', _pin('b'), _arm(id, 'b')),
      _wire('${id}_in', _pin('a'), _arm(id, 'a')),
    ],
  ],
  corners: [_bend('upper', 250, 150), _bend('lower', 250, 350)],
  devices: [
    block('a', const Vec2(100, 250), PortSide.right),
    block('b', const Vec2(500, 250), PortSide.left),
  ],
);

void main() {
  test(
    'parallel paths with identical endpoints keep every wire in its own path',
    () {
      final sheet = _parallel();
      final index = PhysicalConnections(sheet);
      expect(index.connections, hasLength(2));
      final q = ProjectQueries(_project(sheet));
      final net = q.terminals('component_a').items.single.netId!;
      expect(q.netWires(net).items, hasLength(4));
      for (final id in ['upper', 'lower']) {
        final path = index.ofWire('${id}_in')!;
        expect(index.ofWire('${id}_out'), same(path));
        expect((path.from, path.to), (_pin('a'), _pin('b')));
        expect(_steps(path), [
          ('${id}_in', _pin('a'), _arm(id, 'a')),
          ('${id}_out', _arm(id, 'b'), _pin('b')),
        ]);
        expect(_steps(path.reversed), [
          ('${id}_out', _pin('b'), _arm(id, 'b')),
          ('${id}_in', _arm(id, 'a'), _pin('a')),
        ]);
        final rows =
            q.physicalConnections(netId: net, wireId: '${id}_out').items;
        expect(rows.map((r) => r.step.wire.id), ['${id}_in', '${id}_out']);
        expect(rows.map((r) => r.step.reversed), [false, true]);
        final targets = q.connectionTargets('${id}_out').items;
        expect(targets.map((t) => (t.side, t.endpoint, t.reachingWireId)), [
          (WireSide.from, _pin('b'), '${id}_out'),
          (WireSide.to, _pin('a'), '${id}_in'),
        ]);
        expect(
          rows.map((r) => r.fromNode!.componentId),
          everyElement('component_a'),
        );
        expect(
          rows.map((r) => r.toNode!.componentId),
          everyElement('component_b'),
        );
        expect(rows.map((r) => r.netId), everyElement(net));
        final next = sheet.copyWith(
          wires: [
            for (final w in sheet.wires.reversed)
              w.copyWith(from: w.to, to: w.from),
          ],
        );
        final reversed = PhysicalConnections(next).ofWire('${id}_out')!;
        expect(_steps(reversed), _steps(path));
      }
      expect(() => index.connections.clear(), throwsUnsupportedError);
      expect(
        () => index.connections.first.steps.clear(),
        throwsUnsupportedError,
      );
      expect(index.ofWire('missing'), isNull);
      expect(q.physicalConnections(wireId: 'missing').items, isEmpty);
      expect(q.physicalConnections(netId: 'absent').items, isEmpty);
      expect(q.connectionTargets('missing').items, isEmpty);
    },
  );

  test(
    'a feed-through terminal bridges a net without a third physical conductor',
    () {
      final project = terminalProject(
        const {'a': Vec2(200, 100), 'b': Vec2(200, 300), 'c': Vec2(200, 500)},
        wires: [
          _wire(
            'lead',
            _pin('a', 'bottom'),
            _pin('b', 'top'),
          ).copyWith(crossSectionMm2: 2.5),
        ],
      );
      final q = ProjectQueries(project);
      final net = q.terminals('component_b').items.single.netId!;
      expect(q.netTerminals(net).items, hasLength(3));
      final wires = q.netWires(net).items;
      expect(
        wires.singleWhere((w) => w.automatic).effectiveCrossSectionMm2,
        isNull,
      );
      final rows = q.physicalConnections(netId: net).items;
      expect(
        rows.map((r) => (r.from, r.to)),
        unorderedEquals([
          (_pin('a', 'bottom'), _pin('b', 'top')),
          (_pin('b', 'bottom'), _pin('c', 'top')),
        ]),
      );
      expect(
        rows.singleWhere((r) => r.step.wire.id == 'lead').toNode,
        rows.singleWhere((r) => r.step.wire.isAutomatic).fromNode,
      );
      expect(q.connectionTargets('lead').items.map((t) => t.endpoint), [
        _pin('a', 'bottom'),
        _pin('b', 'top'),
      ]);
      final automatic = rows.singleWhere((r) => r.step.wire.isAutomatic);
      expect(
        q
            .physicalConnections(wireId: automatic.step.wire.id)
            .items
            .single
            .stepCount,
        1,
      );
    },
  );

  test('each local continuation keeps its own marker, even on one net', () {
    final project = DemoProject.create();
    final q = ProjectQueries(project);
    final paths = q.physicalConnections(netId: 'link_signal').items;
    expect(paths.map((r) => r.sheetId).toSet(), hasLength(2));
    for (final (id, marker) in [
      ('wire_coil', 'marker_a'),
      ('wire_contact', 'marker_b'),
    ]) {
      final row = paths.singleWhere((r) => r.step.wire.id == id);
      expect([row.from, row.to], contains(ContinuationRef(markerId: marker)));
      expect(
        q.connectionTargets(id).items.map((t) => t.endpoint),
        unorderedEquals([row.from, row.to]),
      );
      expect(
        q
            .physicalConnections(sheetId: row.sheetId, wireId: id)
            .items
            .single
            .stepCount,
        1,
      );
    }
  });

  test('a branch stops at the first device pin on each side', () {
    final original = junction.scene(crossing: false);
    final engine = ProjectEngine(original)
      ..execute(JunctionPlacement(original, 'diagram', junction.tee).choices());
    final page = engine.project.pages.single;
    final wires = AutoConnect.wires(page);
    final lead = wires.singleWhere(
      (w) => [w.from, w.to].contains(junction.top),
    );
    final fromTop = lead.from == junction.top;
    final q = ProjectQueries(engine.project);
    final split = q.physicalConnections(wireId: lead.id).items.single;
    expect([split.from, split.to], contains(isA<CornerRef>()));
    final targets = q.connectionTargets(lead.id).items;
    expect(
      targets.map((t) => t.reachingWireId),
      unorderedEquals(wires.map((w) => w.id)),
    );
    expect(
      targets.map((t) => t.endpoint),
      unorderedEquals([junction.left, junction.top, junction.right]),
    );
    expect(
      targets
          .singleWhere((t) => t.side == (fromTop ? WireSide.from : WireSide.to))
          .endpoint,
      junction.top,
    );
    expect(targets.map((t) => t.netId), everyElement(split.netId));
    expect(targets.map((t) => t.node.terminalId), everyElement(isNotNull));
  });

  test('a wire may return to another arm of its original junction', () {
    final j = junction.tee;
    final page = _sheet(
      [
        _wire('tail', _pin('a'), _arm(j.id, 'branch')),
        _wire('first', _arm(j.id, 'inlet'), _arm('bend', 'a')),
        _wire('last', _arm('bend', 'b'), _arm(j.id, 'outlet')),
      ],
      devices: [block('a', const Vec2(300, 450), PortSide.top)],
      corners: [j, _bend('bend', 500, 240)],
    );
    final index = PhysicalConnections(page);
    expect(index.connections, hasLength(2));
    final loop = index.ofWire('first')!;
    expect(loop.closed, isFalse);
    expect((loop.from, loop.to), (_arm(j.id, 'inlet'), _arm(j.id, 'outlet')));
    expect(index.targets('tail').map((t) => t.endpoint), [_pin('a')]);
    expect(index.targets('first').map((t) => (t.side, t.endpoint)), [
      (WireSide.from, _pin('a')),
      (WireSide.to, _pin('a')),
    ]);
  });

  test(
    'a ring without a terminal is listed once without invented endpoints',
    () {
      final page = _sheet(
        [
          _wire('c', _arm('k', 'b'), _arm('j', 'a')),
          _wire('a', _arm('l', 'b'), _arm('k', 'a')),
          _wire('b', _arm('l', 'a'), _arm('j', 'b')),
        ],
        corners: [
          _bend('j', 100, 100),
          _bend('k', 300, 100),
          _bend('l', 300, 300),
        ],
      );
      final index = PhysicalConnections(page);
      final ring = index.connections.single;
      expect(ring.closed, isTrue);
      expect((ring.from, ring.to), (null, null));
      expect(index.targets('b'), isEmpty);
      final reopened = Sheet.fromJson(
        page
            .copyWith(
              wires: [
                for (final w in page.wires.reversed)
                  w.copyWith(from: w.to, to: w.from),
              ],
            )
            .toJson(),
      );
      expect(
        _steps(PhysicalConnections(reopened).connections.single),
        _steps(ring),
      );
      final queries = ProjectQueries(_project(page));
      const window = QueryWindow(limit: 2);
      final first = queries.physicalConnections(window: window);
      expect(first.nextOffset, 2);
      final last = queries.physicalConnections(
        window: const QueryWindow(offset: 2, limit: 2),
      );
      expect(last.nextOffset, isNull);
      final rows = [...first.items, ...last.items];
      expect(rows.map((r) => r.stepIndex), [0, 1, 2]);
      expect(rows.map((r) => r.firstWireId), everyElement('a'));
      expect(rows.map((r) => r.stepCount), everyElement(3));
      expect(rows.map((r) => r.step.wire.id), unorderedEquals(['a', 'b', 'c']));
      for (final r in rows) {
        expect((r.fromNode, r.toNode, r.from, r.to), (null, null, null, null));
      }
      final tools = ProjectReadTools(_project(page));
      final items =
          tools.call('list_physical_connections', {'wireId': 'c'})['items']
              as List;
      expect(items, hasLength(3));
      for (final row in items.cast<Map<String, Object?>>()) {
        expect(row['closed'], isTrue);
        expect(row, isNot(contains('from')));
        expect(row, isNot(contains('to')));
      }
    },
  );

  test(
    'a crossing in one net cannot bypass a terminal or create an attachment',
    () {
      final project = junction.scene();
      final page = project.pages.single;
      final crossing = page.copyWith(
        wires: [...page.wires, _wire('outside', junction.left, junction.top)],
      );
      for (final wire in page.wires) {
        final route = SheetRouting(crossing).route(wire);
        expect(route.problem, isNull);
        expect(route.points, hasLength(2));
        expect(
          WireRouter.onSegment(
            route.points.first,
            route.points.last,
            junction.center,
          ),
          isTrue,
        );
      }
      final sheet = page.copyWith(
        devices: [
          ...page.devices,
          page.devices.first.copyWith(
            id: 'drawing',
            mode: OccurrenceMode.reference,
            position: const Vec2(290, 240),
            isMainFunction: false,
          ),
        ],
      );
      final separate = ProjectQueries(project.copyWith(pages: [sheet]));
      expect(
        separate.physicalConnections().items.map((w) => w.netId).toSet(),
        hasLength(2),
      );
      expect(separate.ports('component_west').items.single.ref, junction.left);
      final q = ProjectQueries(project.copyWith(pages: [crossing]));
      final net = q.terminals('component_west').items.single.netId!;
      expect(q.netTerminals(net).items, hasLength(4));
      expect(q.physicalConnections(netId: net).items, hasLength(3));
      expect(q.connectionTargets('rail').items.map((t) => t.endpoint), [
        junction.left,
        junction.right,
      ]);
      expect(q.connectionTargets('drop').items.map((t) => t.endpoint), [
        junction.top,
        junction.bottom,
      ]);
      expect(q.ports('component_west').items.single.ref, junction.left);
      final stray = block('stray', const Vec2(220, 230), PortSide.bottom);
      final connected = _project(
        page.copyWith(devices: [...page.devices, stray]),
      );
      final other = ProjectQueries(connected);
      expect(other.ports('component_stray').items.single.wired, isFalse);
      expect(other.terminals('component_stray').items.single.netId, isNull);
      expect(other.connectionTargets('rail').items.map((t) => t.endpoint), [
        junction.left,
        junction.right,
      ]);
    },
  );

  test('contacts with manual ports require a real wire even when touching', () {
    final a = block('a', const Vec2(100, 200), PortSide.right);
    final b = block('b', const Vec2(120, 200), PortSide.left);
    final sheet = _sheet(
      [],
      devices: [
        a.copyWith(manualPorts: ManualPorts(['port'])),
        b,
      ],
    );
    expect(PhysicalConnections(sheet).connections, isEmpty);
    final wired = sheet.copyWith(devices: [a, b]);
    final path = PhysicalConnections(wired).connections.single;
    expect(path.steps.single.wire.isAutomatic, isTrue);
    expect((path.from, path.to), (_pin('a'), _pin('b')));
  });

  test('a directional pin on a through line keeps only its own lead', () {
    final page = junction.scene(crossing: false).pages.single;
    final sheet = page.copyWith(
      devices: [
        ...page.devices,
        block('tap', const Vec2(300, 250), PortSide.top),
      ],
      wires: [...page.wires, _wire('lead', junction.top, _pin('tap'))],
    );
    final q = ProjectQueries(_project(sheet));
    final left = q.terminals('component_west').items.single.netId!;
    final tap = q.terminals('component_tap').items.single.netId!;
    expect(tap, isNot(left));
    expect(q.physicalConnections(netId: tap).items.single.step.wire.id, 'lead');
    expect(q.connectionTargets('rail').items.map((t) => t.endpoint), [
      junction.left,
      junction.right,
    ]);
  });

  test(
    'read tools accept generated wire IDs longer than a document identifier',
    () {
      final a = 'a' * 80, b = 'b' * 80;
      final sheet = _sheet(
        [],
        devices: [
          block(a, const Vec2(100, 100), PortSide.right),
          block(b, const Vec2(400, 100), PortSide.left),
        ],
      );
      final wire = AutoConnect.automaticWires(sheet).single;
      expect(wire.id.length, greaterThan(128));
      final project = _project(sheet);
      final tools = ProjectReadTools(
        project.copyWith(
          components: [
            for (final (i, component) in project.components.indexed)
              component.copyWith(designation: '-V$i'),
          ],
        ),
      );
      final request = {'wireId': wire.id};
      final paths =
          tools.call('list_physical_connections', request)['items'] as List;
      expect(paths.single['wireId'], wire.id);
      final targets = tools.call('list_connection_targets', {
        ...request,
        'limit': 1,
      });
      expect(targets['nextOffset'], 1);
      expect((targets['items'] as List).single['endpoint'], wire.from.toJson());
      final last = tools.call('list_connection_targets', {
        ...request,
        'offset': 1,
      });
      expect((last['items'] as List).single['endpoint'], wire.to.toJson());
      expect(last.containsKey('nextOffset'), isFalse);
    },
  );

  test('two leads on one arm have no unique through path', () {
    final sheet = _sheet(
      [
        _wire('one', _pin('a'), _arm('j', 'a')),
        _wire('two', _pin('b'), _arm('j', 'a')),
      ],
      devices: [
        block('a', const Vec2(100, 100), PortSide.right),
        block('b', const Vec2(500, 200), PortSide.left),
      ],
      corners: [_bend('j', 300, 300)],
    );
    final index = PhysicalConnections(sheet);
    expect(index.connections, hasLength(2));
    expect(index.connections.map((p) => p.steps.length), [1, 1]);
  });

  test('a long ring is bounded by the number of wires', () {
    const n = 4000;
    final sheet = _sheet(
      [
        for (var i = 0; i < n; i++)
          _wire('w$i', _arm('c$i', 'b'), _arm('c${(i + 1) % n}', 'a')),
      ],
      corners: [
        for (var i = 0; i < n; i++)
          _bend('c$i', 40.0 + 30 * (i % 80), 30.0 + 30 * (i ~/ 80)),
      ],
    );
    final local = PhysicalConnections(sheet);
    expect(local.connections.single.steps, hasLength(n));
    expect(local.targets('w0'), isEmpty);
    expect(PhysicalConnections(sheet), same(local));
  });

  test(
    'edits, undo and replay yield the same physical wiring as a fresh build',
    () {
      final original = junction.scene(crossing: false, manualRail: false);
      final engine = ProjectEngine(original);
      var q = ProjectQueries(original);
      List<Object> signature(ProjectQueries query) => [
        for (final r in query.physicalConnections().items)
          (
            r.netId,
            r.sheetId,
            r.firstWireId,
            r.stepIndex,
            r.step.wire.id,
            r.step.from,
            r.step.to,
            r.from,
            r.to,
            r.fromNode,
            r.toNode,
            r.step.wire.isAutomatic,
            jsonEncode(
              query
                  .connectionTargets(r.step.wire.id)
                  .items
                  .map((t) => t.endpoint.orderKey)
                  .toList()
                ..sort(),
            ),
          ),
      ];
      void check(EcadProject project) {
        q = q.updated(project);
        final fresh = ProjectQueries(
          EcadProject.fromJson(jsonDecode(jsonEncode(project))),
        );
        expect(signature(q), signature(fresh));
      }

      check(original);
      final first = signature(q);
      final derived = q.physicalConnections().items.single.step.wire;
      engine.execute([
        Connect(
          'diagram',
          from: junction.right,
          to: junction.left,
          wireId: 'manual',
        ),
      ]);
      check(engine.project);
      expect(q.hasWire(derived.id), isFalse);
      final wire = engine.project.pages.single.wires.single;
      final before = signature(q);
      engine.execute([
        UpdateWire(
          'diagram',
          wire.copyWith(
            from: wire.to,
            to: wire.from,
            waypoints: const [
              Vec2(160, 240),
              Vec2(160, 320),
              Vec2(440, 320),
              Vec2(440, 240),
            ],
          ),
        ),
      ]);
      check(engine.project);
      expect(signature(q), before);
      final page = engine.project.pages.single;
      final renamed = engine.project.copyWith(
        components: [
          for (final c in engine.project.components)
            c == engine.project.components.first
                ? c.copyWith(designation: '-R9')
                : c,
        ],
      );
      check(renamed);
      expect(signature(q), before);
      expect(
        PhysicalConnections(renamed.pages.single),
        same(PhysicalConnections(page)),
      );
      engine.execute([DeleteWire('diagram', wire.id)]);
      check(engine.project);
      expect(signature(q), first);
      engine.undo();
      check(engine.project);
      expect(signature(q), before);
      engine.redo();
      check(engine.project);
      expect(signature(q), first);

      final draft = page.copyWith(profileId: 'draft');
      final changed = renamed.copyWith(
        pages: [draft],
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
      );
      check(changed);
      expect(signature(q), isEmpty);
      expect(q.hasWire(wire.id), isFalse);
      check(
        changed.copyWith(
          sheetProfiles: const [
            SheetProfile(
              id: 'draft',
              name: 'Draft',
              base: SheetType.multiLine,
              analysed: true,
            ),
          ],
        ),
      );
      expect(signature(q), before);
      check(
        renamed.copyWith(
          pages: [
            page.copyWith(
              wires: [_wire('manual', junction.left, junction.top)],
            ),
          ],
        ),
      );
      expect(q.connectionTargets('manual').items.map((r) => r.endpoint), [
        junction.left,
        junction.top,
      ]);
    },
  );

  test('a missing endpoint is rejected before a physical query can use it', () {
    final source = _parallel();
    final page = source.copyWith(
      wires: [_wire('missing', _pin('a'), _pin('gone'))],
    );
    expect(
      () => ProjectQueries(_project(page)),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'missing_device'),
      ),
    );
  });
}
