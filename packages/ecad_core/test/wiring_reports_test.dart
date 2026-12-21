// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cable_fixture.dart';
import 'junction_scene.dart' as junction;
import 'potential_scene.dart';
import 'support.dart';
import 'wire_property_scene.dart';

CornerRef _arm(String id, String port) => CornerRef(cornerId: id, portId: port);

ConnectionCorner _bend(String id, double x, double y) => ConnectionCorner(
  id: id,
  position: Vec2(x, y),
  manualPorts: ManualPorts(['a', 'b']),
);

EcadProject _parallel() => syntheticProject(
  id: 'parallel',
  name: 'Parallel',
  pages: [
    Sheet(
      id: 'sheet',
      name: 'Circuit',
      number: '1',
      devices: [
        block('west', const Vec2(100, 250), PortSide.right),
        block('east', const Vec2(500, 250), PortSide.left),
      ],
      corners: [_bend('a', 250, 150), _bend('b', 250, 350)],
      wires: [
        for (final (id, value) in [('a', '007'), ('b', '1.20')]) ...[
          Wire(
            id: '${id}_in',
            from: junction.left,
            to: _arm(id, 'a'),
            colorCode: value,
          ),
          Wire(id: '${id}_out', from: junction.right, to: _arm(id, 'b')),
        ],
      ],
    ),
  ],
);

void main() {
  test(
    'marking sources keep destinations separate from an optional numbering preview',
    () {
      final p = _parallel();
      final reports = WiringReports(p);
      final plan = WireNumbering(
        p,
      ).preview(digits: 3, fixed: [(wireId: 'b_out', number: '007')]);
      final ends = reports
          .markings(numbering: plan)
          .where((r) => r.kind == MarkingKind.wireEnd);
      expect(ends.map((r) => r.key).toSet(), hasLength(4));
      expect(
        ends.map((r) => r.number),
        unorderedEquals(['001', '001', '007', '007']),
      );
      for (final row in ends) {
        final end = row.end!;
        expect(
          row.text,
          end.point.ref == junction.left ? '-east:port' : '-west:port',
        );
        expect(row.source!.component.id, end.point.node.componentId);
        expect(row.number, row.sourceId.startsWith('b_') ? '007' : '001');
      }
      expect(reports.markings().every((r) => r.number == null), isTrue);
      final changed = WiringReports(p.copyWith(name: 'Changed'));
      expect(
        () => changed.markings(numbering: plan).toList(),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'stale_preview'),
        ),
      );
    },
  );

  test(
    'devices, cables and strips keep their source identities and physical order',
    () {
      final rows = WiringReports(cableProject()).markings();
      final sameText = rows.where((r) => r.text == '-W1');
      expect(sameText.map((r) => r.kind), [
        MarkingKind.device,
        MarkingKind.cable,
      ]);
      expect(sameText.map((r) => r.sourceId), ['component_W1', 'run']);
      final p = terminalProject(const {
        'a': Vec2(200, 200),
        'b': Vec2(450, 200),
      });
      final engine = ProjectEngine(p);
      engine.execute(
        TerminalStripIndex(
          p,
        ).moveBefore('component_b', 'component_a').commandsFor(p),
      );
      final moved = engine.project;
      engine.execute(
        TerminalStripIndex(moved).addLevel('component_b', 2).commandsFor(moved),
      );
      final markings = WiringReports(engine.project).markings();
      expect(markings.map((r) => r.text), ['-X1', '2', '2@2', '1']);
      expect(markings.map((r) => r.key).toSet(), hasLength(4));
      final demo = WiringReports(DemoProject.create()).markings();
      expect(
        demo.singleWhere((r) => r.kind == MarkingKind.device).source!.layoutId,
        'layout_demo',
      );
      expect(demo.where((r) => r.text == 'SIGNAL-A'), hasLength(2));
    },
  );

  test(
    'a second block port is another view of the same installed terminal',
    () {
      final base = _parallel();
      final device = base.pages.single.devices.first;
      final symbol = device.symbol as PortBlockSpec;
      final second = device.copyWith(
        id: 'second',
        symbol: symbol.copyWith(
          ports: [symbol.ports.single.copyWith(id: 'other')],
        ),
      );
      final p = base.copyWith(
        pages: [
          ...base.pages,
          Sheet(id: 'extra', name: 'Other', number: '2', devices: [second]),
        ],
      );
      final contacts = WiringReports(p).contacts;
      final west = contacts.singleWhere(
        (c) => c.component.id == device.componentId,
      );
      expect(west.occurrences.map((o) => o.port.ref.portId), ['port', 'other']);
      expect(west.ends, hasLength(2));
      final inventory = WiringReports(
        base.copyWith(pages: [Sheet(id: 'empty', name: 'Empty', number: '3')]),
      );
      expect(inventory.contacts.map((c) => c.address), [
        '-east:port',
        '-west:port',
      ]);
      expect(
        inventory.contacts.every(
          (c) => c.occurrences.isEmpty && c.ends.isEmpty,
        ),
        isTrue,
      );
    },
  );

  test('physical points are unique across repeated wiring views', () {
    final p = terminalProject(const {'a': Vec2(200, 200)});
    final sheet = p.pages.single;
    final rows = WiringReports(
      p.copyWith(
        pages: [
          sheet,
          sheet.copyWith(
            id: 'copy',
            number: '2',
            devices: [sheet.devices.single.copyWith(id: 'second')],
          ),
        ],
      ),
    );
    expect(rows.contacts, hasLength(2));
    for (final contact in rows.contacts) {
      expect(contact.occurrences.map((o) => o.device.id), ['a', 'second']);
      expect(contact.ends, isEmpty);
      expect(contact.netId, isNull);
    }
  });

  test('net names sort naturally, separate scopes never merge', () {
    final p = EcadProject(
      id: 'networks',
      name: 'Supply',
      continuationLinks: [
        for (final (id, name) in [('A', 'L10'), ('B', 'L2'), ('C', 'L2')])
          ContinuationLink(id: id, label: name, scope: id),
      ],
      pages: [
        for (final id in ['A', 'C', 'B'])
          Sheet(
            id: 'sheet$id',
            name: id,
            number: id,
            continuations: [
              ContinuationMarker(
                id: 'start$id',
                linkId: id,
                position: const Vec2(200, 100),
                glyph: ContinuationGlyph.potential,
              ),
            ],
            corners: [_bend('bend$id', 400, 200)],
            wires: [
              Wire(
                id: 'w$id',
                from: ContinuationRef(markerId: 'start$id'),
                to: _arm('bend$id', 'a'),
              ),
            ],
          ),
      ],
    );
    for (final language in ['cs', 'en']) {
      final nets = WiringReports(p.copyWith(documentLanguage: language)).nets;
      expect(nets.map((n) => n.potential!.name), ['L2', 'L2', 'L10']);
      expect(nets.map((n) => n.potential!.source.scope), ['B', 'C', 'A']);
      expect(nets.map((n) => n.sheets.single.number), ['B', 'C', 'A']);
    }
  });

  test('edits update effective values and undo restores the old sources', () {
    final p = propertyRun();
    final engine = ProjectEngine(p);
    final before = WiringReports(p);
    final sheet = p.pages.single;
    final wire = sheet.wires.first;
    String? value() =>
        WiringReports(engine.project).connections.single.colorCode;
    expect(value(), 'BN');
    engine.execute([UpdateWire(sheet.id, wire.copyWith(colorCode: 'BK'))]);
    expect(value(), 'BK');
    expect(before.connections.single.colorCode, 'BN');
    engine.undo();
    expect(value(), 'BN');
    engine.redo();
    expect(value(), 'BK');
    final renamed = p.copyWith(
      components: [
        for (final c in p.components) c.copyWith(designation: '-R${c.id}'),
      ],
    );
    expect(renamed.revision, p.revision);
    expect(
      WiringReports(renamed).ends.map((e) => e.point.designation),
      everyElement(startsWith('-R')),
    );
  });

  test(
    'a second view adds no contacts, unused points remain in the report',
    () {
      final p = DemoProject.create();
      final before = jsonEncode(p.toJson());
      final reports = WiringReports(p);
      expect(WiringReports(p), same(reports));
      expect(
        reports.contacts.map((c) => c.label),
        unorderedEquals(['13', '14', 'A1', 'A2']),
      );
      expect(
        reports.contacts.where((c) => c.ends.isEmpty).map((c) => c.label),
        unorderedEquals(['14', 'A2']),
      );
      expect(
        reports.contacts.map((c) => c.occurrences.single.device.mode),
        everyElement(OccurrenceMode.wiring),
      );
      expect(reports.nets.single.sheets.map((s) => s.number), ['01', '02']);
      final linked = reports.ends.where(
        (end) => end.point.ref is ContinuationRef,
      );
      expect(linked.map((end) => end.point.link!.label), [
        'SIGNAL-A',
        'SIGNAL-A',
      ]);
      expect(linked.map((end) => end.point.ref.ownerId), [
        'marker_a',
        'marker_b',
      ]);
      expect(linked.map((end) => end.opposite.label), ['A1', '13']);
      expect(reports.ends, hasLength(4));
      expect(jsonEncode(p.toJson()), before);
      expect(() => reports.contacts.clear(), throwsUnsupportedError);
      expect(
        () => reports.nets.single.connections.clear(),
        throwsUnsupportedError,
      );
      expect(
        () => reports.ends.first.connection.sections.clear(),
        throwsUnsupportedError,
      );
    },
  );

  test(
    'draft occurrences do not connect installed contacts or pass on properties',
    () {
      final p = DemoProject.create();
      final sheet = p.pages.first;
      final draft = p.copyWith(
        pages: [
          sheet.copyWith(
            profileId: 'draft',
            wires: [sheet.wires.single.copyWith(colorCode: 'BU')],
          ),
          ...p.pages.skip(1),
        ],
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
      );
      final rows = WiringReports(draft);
      expect(rows.contacts.map((c) => c.label), ['13', '14', 'A1', 'A2']);
      expect(rows.contacts.skip(2).every((c) => c.occurrences.isEmpty), isTrue);
      expect(rows.connections.single.id, 'wire_contact');
      expect(rows.connections.single.colorCode, isNull);
      expect(rows.ends, hasLength(2));
      expect(rows.nets, hasLength(1));
    },
  );

  test('parallel paths retain their own values, both ends and stable keys', () {
    final p = _parallel();
    final sheet = p.pages.single;
    for (final project in [
      p,
      p.copyWith(
        documentLanguage: 'en',
        pages: [
          sheet.copyWith(
            wires: [
              for (final w in sheet.wires.reversed)
                w.copyWith(from: w.to, to: w.from),
            ],
          ),
        ],
      ),
    ]) {
      final rows = WiringReports(project);
      expect(rows.connections, hasLength(2));
      expect(rows.nets.single.connections, rows.connections);
      expect(rows.nets.single.points, hasLength(2));
      expect(rows.ends, hasLength(4));
      for (final c in rows.contacts) {
        expect(c.ends, hasLength(2));
        expect(
          c.ends.map((e) => e.opposite.node.componentId).toSet().single,
          isNot(c.component.id),
        );
        expect(
          c.ends.map((e) => e.connection.colorCode),
          unorderedEquals(['007', '1.20']),
        );
      }
      for (final path in rows.connections) {
        expect(path.colorCode, path.id.startsWith('a_') ? '007' : '1.20');
        expect(path.sections, hasLength(2));
        expect(path.ends.map((e) => e.side), WireSide.values);
        expect(path.ends.first.point, path.ends.last.opposite);
        expect(path.id, endsWith('_in'));
        expect(path.ends.first.section.step.wire.id, path.target.firstWireId);
        expect(
          path.ends.last.section.step.wire.id,
          isNot(path.target.firstWireId),
        );
        expect(path.drawn, isTrue);
        expect(path.automatic, isFalse);
      }
    }
  });

  test(
    'one route through bends exposes each section and its effective properties',
    () {
      final rows = WiringReports(propertyRun(automatic: true));
      final route = rows.connections.single;
      expect(route.sections, hasLength(3));
      expect(route.drawn, isTrue);
      expect(route.automatic, isTrue);
      expect(route.hasPropertyConflict, isFalse);
      expect(route.colorCode, 'BN');
      expect(route.crossSectionMm2, isNull);
      expect(route.wireClass, 'Lighting');
      expect(rows.ends, hasLength(2));
      final remote = route.ends.singleWhere(
        (e) => e.point.ref == junction.right,
      );
      expect(remote.section.step.wire.isAutomatic, isTrue);
      expect(remote.section.properties.colorCode!.origin, WireOrigin.connected);
      expect(remote.section.properties.colorCode!.source.wireId, 'left');
      final conflict =
          WiringReports(propertyRun(otherColor: 'BU')).connections.single;
      expect(conflict.hasPropertyConflict, isTrue);
      expect(conflict.crossSectionMm2, 2.5);
      expect(conflict.colorCode, isNull);
      expect(
        conflict.ends.map((e) => e.section.properties.colorCode!.value),
        unorderedEquals(['BN', 'BU']),
      );
      expect(
        conflict.sections[1].properties.colorCode!.origin,
        WireOrigin.conflict,
      );
    },
  );

  test('a ring stays in its net and has no end to label', () {
    final p = syntheticProject(
      id: 'ring',
      name: 'Ring',
      pages: [
        Sheet(
          id: 'sheet',
          name: 'Ring',
          number: '1',
          corners: [
            _bend('x', 100, 200),
            _bend('y', 300, 120),
            _bend('z', 420, 400),
          ],
          wires: [
            for (final (from, to) in [('x', 'y'), ('y', 'z'), ('z', 'x')])
              Wire(id: 'w$from', from: _arm(from, 'a'), to: _arm(to, 'b')),
          ],
        ),
      ],
    );
    final rows = WiringReports(p);
    expect(rows.nets.single.connections.single.sections, hasLength(3));
    expect(rows.connections.single.from, isNull);
    expect(rows.connections.single.to, isNull);
    expect(rows.ends, isEmpty);
    expect(rows.contacts, isEmpty);
  });

  test('two leads attached to a single corner arm share a junction', () {
    final p = _parallel();
    final s = p.pages.single;
    final joined = p.copyWith(
      documentLanguage: 'en',
      pages: [
        s.copyWith(
          corners: [s.corners.first],
          wires: [
            for (final end in [junction.left, junction.right])
              Wire(id: 'w_${end.deviceId}', from: end, to: _arm('a', 'a')),
          ],
        ),
      ],
    );
    final rows = buildWiringTable(joined, BomReportKind.wiring).rows;
    expect(rows, hasLength(2));
    for (final row in rows) {
      expect(row.cells, contains('Junction (a:a)'));
    }
  });

  test('an unfinished bend is an open end and a branch identifies its arm', () {
    final p = _parallel();
    final sheet = p.pages.single;
    final open = p.copyWith(
      documentLanguage: 'en',
      pages: [
        sheet.copyWith(
          devices: [sheet.devices.first],
          corners: [sheet.corners.first],
          wires: [sheet.wires.first],
        ),
      ],
    );
    final row = buildWiringTable(open, BomReportKind.wiring).rows.single;
    expect(row.cells, contains('Open end (a:a)'));
    final branch = junction.obstructedBranch().copyWith(documentLanguage: 'en');
    final arms = buildWiringTable(branch, BomReportKind.wiring).rows
        .expand((r) => r.cells.take(2))
        .where((c) => c.startsWith('Junction (junction:'));
    expect(arms.toSet(), hasLength(3));
  });

  test(
    'a branch retains the actual arm instead of listing all devices as targets',
    () {
      final rows = WiringReports(junction.obstructedBranch());
      final arms = rows.ends.where((e) => e.point.ref is CornerRef);
      expect(arms, isNotEmpty);
      expect(arms.map((e) => e.point.node.cornerId), everyElement('junction'));
      expect(arms.map((e) => e.opposite.ref), everyElement(isA<TerminalRef>()));
    },
  );

  test(
    'physical nets retain distinct ids when sharing a potential or a conflict',
    () {
      final p = potentialChain([DeviceKind.breaker, DeviceKind.fuse]);
      final rows = WiringReports(p);
      expect(rows.nets.map((n) => n.netId).toSet(), hasLength(3));
      expect(rows.nets.map((n) => n.potential!.name), everyElement('Supply'));
      expect(
        rows.nets.map((n) => n.potential!.distance),
        unorderedEquals([0, 1, 2]),
      );
      expect(
        rows.contacts.map((c) => c.potential!.source.scope),
        everyElement('A'),
      );
      final conflict = WiringReports(
        potentialChain([DeviceKind.breaker, DeviceKind.fuse], other: 'Other'),
      );
      expect(
        conflict.nets.where((n) => n.potential?.conflict != null),
        isNotEmpty,
      );
      expect(
        conflict.nets
            .where((n) => n.potential?.conflict != null)
            .first
            .potential!
            .name,
        isNull,
      );
    },
  );
}
