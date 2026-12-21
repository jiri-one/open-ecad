// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'single_line_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

Sheet _report({bool locked = false}) => Sheet(
  id: 'list',
  name: 'Report',
  number: '3',
  type: SheetType.billOfMaterials,
  report: const BomTableSpec(kind: BomReportKind.wiring),
  locked: locked,
);

void main() {
  test('one drawn line connects independent poles in block order', () {
    final original = feederViews(multi: false);
    final sheet = original.pages.single;
    final w = sheet.wires.first;
    final from = sheet.groupedPins(w.from)!, to = sheet.groupedPins(w.to)!;
    final before = original.copyWith(pages: [sheet.copyWith(wires: [])]);
    final engine = ProjectEngine(before);
    engine.execute([
      Connect(sheet.id, wireId: w.id, from: from.last, to: to[1]),
    ], expectedRevision: before.revision);
    final p = engine.project;
    final graph = ConnectivityIndex.build(p);
    expect(p.pages.single.wires, hasLength(1));
    expect(ConnectivityIndex.forEditing(p).wires, hasLength(1));
    expect(graph.wires, hasLength(3));
    final queries = ProjectQueries(p);
    final physical = queries.physicalConnections(wireId: w.id).items;
    expect(physical, hasLength(3));
    expect(queries.connectionTargets(w.id).items, hasLength(6));
    expect(queries.ports('K1').items.where((p) => p.wired), hasLength(3));
    for (var i = 0; i < 3; i++) {
      final a = graph.portNodes[from[i]]!, b = graph.portNodes[to[i]]!;
      expect(graph.net(a), {a, b});
      final id = graph.netId(a)!;
      expect(queries.netWires(id).items.single.wireId, w.id);
      expect(queries.netTerminals(id).items, hasLength(2));
      expect(queries.physicalConnections(netId: id).items.single.netId, id);
      expect(
        queries.physicalConnections(terminalId: b.id).items.single.netId,
        id,
      );
    }
    expect(
      validateProject(p).where((d) => d.code == 'unconnected_port'),
      hasLength(
        p.components.fold<int>(
              0,
              (n, c) => n + c.electrical!.terminals.length,
            ) -
            6,
      ),
    );
    final rows = WiringReports(p);
    expect(rows.nets, hasLength(3));
    expect(rows.ends, hasLength(6));
    expect(rows.connections.map((r) => r.id).toSet(), hasLength(3));
    expect(
      rows.connections.map((r) => r.netId).toSet(),
      physical.map((x) => x.netId).toSet(),
    );
    expect(
      rows.connections.map((r) => r.diagramLengthMm),
      everyElement(isNotNull),
    );
    final length = (300 - 120 - 28) * SheetTransform(sheet).mmPerUnit;
    expect(rows.totalDiagramLengthMm, closeTo(3 * length, 1e-8));
    final view = SingleLineIndex(p).preview(sheet.id);
    expect(
      WiringReports(view.result).totalDiagramLengthMm,
      rows.totalDiagramLengthMm,
    );
    expect(WiringReports(view.result).connections, hasLength(3));
    expect(
      () => engine.execute([Connect(sheet.id, from: from.first, to: to.first)]),
      failsWith('duplicate_connection'),
    );
    engine.undo();
    expect(engine.project.sameContent(before), isTrue);
  });

  test(
    'the wiring table has one row with the original properties per pole',
    () {
      final base = feederViews(multi: false);
      final sheet = base.pages.single;
      final report = _report();
      final p = base.copyWith(
        pages: [
          sheet.copyWith(
            wires: [
              sheet.wires.first.copyWith(colorCode: 'BN', crossSectionMm2: 2.5),
            ],
          ),
          report,
        ],
      );
      final table = buildWiringTable(p, BomReportKind.wiring);
      expect(table.rows, hasLength(3));
      expect(
        table.totalDiagramLengthMm,
        closeTo(WiringReports(p).totalDiagramLengthMm!, 1e-8),
      );
      expect(table.diagramNote, contains('mm'));
      expect(table.rows.map((r) => r.sourceKey).toSet(), hasLength(3));
      expect(table.rows.map((r) => r.cells.first).toSet(), hasLength(3));
      expect(table.rows.map((r) => r.cells[1]).toSet(), hasLength(3));
      for (final row in table.rows) {
        expect(row.cells, hasLength(table.columns.length));
        expect(row.cells, containsAll(['BN', '2.5']));
        expect(row.cells[8], contains('estimate'));
        expect(double.parse(row.cells.last), greaterThan(0));
      }
      for (final csv in [false, true]) {
        final data = buildReport(p, report, forCsv: csv);
        expect(
          data.rows.map((row) => row.toJson()),
          table.rows.map((row) => row.toJson()),
        );
      }
      final doc = PrintedDocument(p).sheet(report);
      expect(doc.reportPages, isNotEmpty);
      expect(doc.reportError, isNull);
    },
  );

  test('printed poles keep the stored number of the drawn wire', () {
    final base = feederViews(multi: false);
    final sheet = base.pages.single;
    final p = base.copyWith(
      pages: [
        sheet.copyWith(wires: [sheet.wires.first]),
        _report(),
      ],
    );
    final engine = ProjectEngine(p);
    engine.execute([
      WireNumbering(p).preview(prefix: 'W').command,
    ], expectedRevision: p.revision);
    final saved = EcadProject.fromJson(jsonDecode(jsonEncode(engine.project)));
    final binding = saved.wireNumbers!.bindings.single;
    final report = saved.pages.last;
    final data = buildReport(saved, report);
    expect(data.columns, hasLength(12));
    expect(data.rows, hasLength(3));
    for (final row in data.rows) {
      expect(row.cells, hasLength(data.columns.length));
      expect(row.cells[8], binding.number);
      expect(row.cells[10], contains('estimate'));
      expect(double.parse(row.cells.last), greaterThan(0));
    }
    final doc = PrintedDocument(saved).sheet(report);
    expect(doc.reportError, isNull);
    expect(doc.reportPages, isNotEmpty);
  });

  test('priority is explicit, undoable and scoped to competing bundles', () {
    final p = feederViews(phases: 2);
    final s = p.pages.first, m = p.pages.last;
    final source = p.copyWith(
      pages: [s, m.copyWith(wires: m.wires.take(2).toList())],
    );
    expect(SingleLineIndex(source).hasWiringOverlap, isTrue);
    expect(
      validateProject(
        source,
      ).where((d) => d.code == 'wiring_priority_required').single.wireId,
      s.wires.first.id,
    );
    expect(WiringReports(source).connections, hasLength(3));
    final queries = ProjectQueries(source);
    expect(
      queries.physicalConnections(wireId: s.wires.first.id).items,
      isEmpty,
    );
    expect(queries.connectionTargets(m.wires.first.id).items, isEmpty);
    final engine = ProjectEngine(source);
    for (final priority in [
      WiringPriority.multiLine,
      WiringPriority.singleLine,
    ]) {
      final command = SetWiringPriority(priority);
      engine.execute([
        EcadCommand.fromJson(command.toJson()),
      ], expectedRevision: engine.project.revision);
      final current = engine.project;
      expect(current.sameContent(source), isFalse);
      final saved = EcadProject.fromJson(jsonDecode(jsonEncode(current)));
      expect(saved.sameContent(current), isTrue);
      expect(saved.wiringPriority, priority);
      final multi = priority == WiringPriority.multiLine;
      final rows = WiringReports(saved).connections;
      expect(rows, hasLength(multi ? 5 : 6));
      expect(rows.where((r) => r.sheet.id == 'm'), hasLength(multi ? 2 : 0));
      expect(ConnectivityIndex.build(saved).wires, hasLength(rows.length));
      expect(
        ProjectQueries(saved).physicalConnections().items,
        hasLength(rows.length),
      );
      expect(
        validateProject(
          saved,
        ).where((d) => d.code == 'wiring_priority_required'),
        isEmpty,
      );
      expect(
        () => engine.execute([command], expectedRevision: current.revision - 1),
        failsWith('stale_revision'),
      );
      engine.undo();
      expect(engine.project.sameContent(source), isTrue);
    }
  });

  test('overlap includes both sections of a paired multi-line run', () {
    final p = feederViews();
    final single = p.pages.first, multi = p.pages.last;
    final run = multi.wires.first;
    const link = ContinuationLink(
      id: 'supply',
      label: 'L1',
      mode: ContinuationMode.pairs,
    );
    const start = ContinuationMarker(
      id: 'left',
      linkId: 'supply',
      pairGroup: 'pair',
      position: Vec2(200, 225),
      manualOnly: true,
      direction: PortSide.top,
    );
    final end = start.copyWith(id: 'right', direction: PortSide.bottom);
    final mixed = p.copyWith(
      continuationLinks: [link],
      pages: [
        single.copyWith(wires: [single.wires.first]),
        multi.copyWith(
          devices: [multi.devices.first],
          continuations: [start],
          wires: [run.copyWith(to: const ContinuationRef(markerId: 'left'))],
        ),
        Sheet(
          id: 'rightSheet',
          name: 'End',
          number: '4',
          devices: multi.devices.skip(1).toList(),
          continuations: [end],
          wires: [
            run.copyWith(
              id: 'tail',
              from: const ContinuationRef(markerId: 'right'),
            ),
          ],
        ),
      ],
    );
    expect(WiringReports(mixed).connections, isEmpty);
    expect(WiringReports(mixed).totalDiagramLengthMm, isNull);
    expect(
      buildWiringTable(mixed, BomReportKind.wiring).diagramNote,
      Msg.reportWiringIncomplete.render('en'),
    );
    final one = mixed.copyWith(wiringPriority: WiringPriority.singleLine);
    expect(ConnectivityIndex.build(one).wires, hasLength(3));
    expect(
      ProjectQueries(one).physicalConnections(wireId: 'tail').items,
      isEmpty,
    );
    final many = mixed.copyWith(wiringPriority: WiringPriority.multiLine);
    final row = WiringReports(many).connections.single;
    expect(row.sections, hasLength(2));
    expect(ConnectivityIndex.build(many).wires, hasLength(2));
  });

  test(
    'unverified geometry has neither an estimated length nor a partial total',
    () {
      final p = feederViews(multi: false);
      final s = p.pages.single;
      final blocked = p.copyWith(
        pages: [
          s.copyWith(
            wires: [
              s.wires.first.copyWith(waypoints: const [Vec2(200, 120)]),
              s.wires.last,
            ],
          ),
        ],
      );
      final table = buildWiringTable(blocked, BomReportKind.wiring);
      expect(table.rows, hasLength(6));
      expect(table.rows.where((row) => row.cells.last.isEmpty), hasLength(3));
      expect(table.totalDiagramLengthMm, isNull);
      expect(table.diagramNote, Msg.reportMissingLengths.render('en'));
      expect(table.header, isNot(contains('totalDiagramLengthMm')));
    },
  );

  test('single-pole supplies stay separate from a competing feeder', () {
    final p = feederViews();
    final s = p.pages.first, m = p.pages.last;
    final sources = [
      for (var i = 0; i < 3; i++)
        ContinuationMarker(
          id: 'potential$i',
          linkId: 'line$i',
          position: Vec2(100, 190 + 25.0 * i),
          direction: PortSide.right,
          glyph: ContinuationGlyph.potential,
          manualOnly: true,
        ),
    ];
    final project = p.copyWith(
      pages: [
        s.copyWith(wires: [s.wires.first]),
        m.copyWith(
          continuations: sources,
          wires: [
            ...m.wires.take(3),
            for (final (i, marker) in sources.indexed)
              Wire(
                id: 'supply$i',
                from: ContinuationRef(markerId: marker.id),
                to: m.wires[i].from,
              ),
          ],
        ),
      ],
      continuationLinks: [
        for (final (i, source) in sources.indexed)
          ContinuationLink(id: source.linkId, label: 'L${i + 1}'),
      ],
    );
    final target = s.groupedPins(s.wires.first.to)!;
    for (final choice in [
      WiringPriority.singleLine,
      WiringPriority.unset,
      WiringPriority.multiLine,
    ]) {
      final current = project.copyWith(wiringPriority: choice);
      final active = choice != WiringPriority.unset;
      final rows = WiringReports(current).connections;
      expect(rows, hasLength(active ? 6 : 3));
      final potentials = PotentialIndex(current);
      for (final (i, ref) in target.indexed) {
        expect(potentials.at(ref)?.name, active ? 'L${i + 1}' : null);
      }
      expect(potentials.conflicts, isEmpty);
      expect(
        rows.where((r) => r.target.firstWireId.startsWith('supply')),
        hasLength(3),
      );
    }
  });

  test('locked wiring sheets protect both source and diagram length', () {
    final p = feederViews();
    final engine = ProjectEngine(
      p.copyWith(
        pages: [...p.pages, _report(locked: true)],
        wiringPriority: WiringPriority.singleLine,
      ),
    );
    final before = engine.project;
    expect(
      () => engine.execute([
        const SetWiringPriority(WiringPriority.multiLine),
      ], expectedRevision: before.revision),
      failsWith('locked_sheet'),
    );
    expect(
      () => engine.execute([
        MoveDevices('s', const {'s_Q1': Vec2(200, 100)}),
      ], expectedRevision: before.revision),
      failsWith('locked_sheet'),
    );
    expect(engine.project, same(before));
    expect(engine.canUndo, isFalse);
  });

  test(
    'drafts, ordinary pins and unequal groups do not create extra poles',
    () {
      final p = feederViews();
      final draft = p.copyWith(
        sheetProfiles: [
          SheetProfile(
            id: SheetType.multiLine.name,
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
      );
      expect(SingleLineIndex(draft).hasWiringOverlap, isFalse);
      expect(
        WiringReports(draft).connections.map((r) => r.sheet.id),
        orderedEquals(List.filled(6, 's')),
      );
      final ordinary = p.copyWith(
        pages: [p.pages.last.copyWith(type: SheetType.singleLine)],
      );
      expect(
        ConnectivityIndex.build(ordinary).wires,
        ordinary.pages.single.wires,
      );
      expect(
        buildWiringTable(ordinary, BomReportKind.wiring).columns,
        hasLength(9),
      );
      final s = p.pages.first, d = s.devices[1];
      final block = d.symbol as PortBlockSpec;
      final changed = d.copyWith(
        symbol: block.copyWith(ports: [...block.ports]..removeAt(2)),
        manualPorts: const ManualPorts.none(),
      );
      final bad = p.copyWith(
        pages: [
          s.copyWith(devices: [s.devices.first, changed, s.devices.last]),
        ],
      );
      expect(
        validateProject(bad).where((d) => d.code == 'pole_count').single.wireId,
        s.wires.first.id,
      );
      expect(
        WiringReports(bad).connections.map((r) => r.target.firstWireId),
        everyElement(s.wires.last.id),
      );
      expect(ConnectivityIndex.build(bad).wires, hasLength(3));
    },
  );
}
