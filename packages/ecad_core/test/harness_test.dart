// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart' show McpSession;
import 'package:test/test.dart';

import 'cable_fixture.dart';
import 'cabinet_route_fixture.dart';
import 'single_line_fixture.dart';
import 'support.dart';

Matcher fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

EcadProject wired() {
  final p = cableProject();
  final d = [
    block('A', const Vec2(100, 300), PortSide.right),
    block('B', const Vec2(350, 300), PortSide.left),
  ];
  final s = p.pages.single;
  final source = p.copyWith(
    components: [...p.components, ...d.map(syntheticComponent)],
    pages: [
      s.copyWith(
        devices: [...s.devices, ...d],
        wires: [
          ...s.wires,
          Wire(
            id: 'second',
            from: const TerminalRef(deviceId: 'A', portId: 'port'),
            to: const TerminalRef(deviceId: 'B', portId: 'port'),
          ),
        ],
      ),
    ],
  );
  final a = CableAssignments(source);
  final edit = a.preview(
    'run',
    CableAssignments.fillFree(testCable.cable!.editableRows(), [
      a.connection('link'),
      a.connection('second'),
    ]),
    shield: null,
  );
  return (ProjectEngine(source)..execute(
    edit.commandsFor(source),
    expectedRevision: source.revision,
  )).project;
}

WireHarness withParts(EcadProject p) {
  final h = HarnessIndex(p).select('H1', ['link']);
  return h.copyWith(
    branches: [
      h.branches.first.copyWith(
        name: 'Left',
        lengthMm: 425,
        parts: const [
          HarnessPart(HarnessPartKind.braid, 'round'),
          HarnessPart(HarnessPartKind.fixing, 'seal', count: 3),
          HarnessPart(HarnessPartKind.termination, 'seal', wireId: 'link'),
        ],
      ),
      h.branches.last,
    ],
  );
}

void main() {
  test(
    'cabinet routes feed branches, protection, the drawing and locked output',
    () {
      final p = routedPanel();
      final index = HarnessIndex(p);
      final h = withParts(p);
      final board = index.nailboard(h, p.pages.last).sheet;
      final project = p.copyWith(harnesses: [h], pages: [...p.pages, board]);
      final engine = ProjectEngine(project);
      final layout = p.mountingLayouts.single;
      final branch = h.branches.first;
      final view = HarnessIndex(project).topology(h);
      expect(view.routeLength(branch), 145);
      expect(view.lengthOf(branch), 145);
      expect(view.runs.single.lengthMm, 290);
      expect(view.routeFor(h.wires.single)!.legs.single.ductIds, {'feed'});
      final rows =
          buildWiringTable(project, BomReportKind.harnessBranches).rows;
      expect(rows.first.cells[2], '145');
      expect(rows.first.cells[3], Msg.harnessFromRoute.render('en'));
      int braid(EcadProject project) =>
          buildBom(project).articles
              .singleWhere((r) => r.articleId == 'round')
              .installed
              .knownBaseUnits;
      expect(braid(project), 145);
      final text = PrintedDocument(project).sheet(board).nailboard!.texts;
      expect(text.where((t) => t.run.source.contains('145 mm')), hasLength(2));
      final changed = UpdateMountingLayout(
        layout.copyWith(wiring: const CabinetWiring(reserveMm: 38)),
      );
      engine.execute([changed], expectedRevision: project.revision);
      expect(braid(engine.project), 164);
      expect(HarnessIndex(engine.project).topology(h).lengthMm, 328);
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(project), isTrue);
      engine.execute([
        UpdateMountingLayout(layout.copyWith(placements: [])),
      ], expectedRevision: engine.project.revision);
      expect(braid(engine.project), 425);
      expect(HarnessIndex(engine.project).topology(h).lengthMm, 675);
      for (final locked in [
        board.copyWith(locked: true),
        Sheet(
          id: 'frozen',
          name: 'BOM',
          number: '4',
          locked: true,
          type: SheetType.billOfMaterials,
          report: const BomTableSpec(kind: BomReportKind.articles),
        ),
      ]) {
        final frozen = p.copyWith(harnesses: [h], pages: [...p.pages, locked]);
        expect(
          () => ProjectEngine(
            frozen,
          ).execute([changed], expectedRevision: frozen.revision),
          fails('locked_sheet'),
        );
        final schematic = ProjectEngine(frozen);
        expect(
          () => schematic.execute([
            const DeleteWire('s', 'link'),
          ], expectedRevision: frozen.revision),
          fails('locked_sheet'),
        );
        expect(schematic.canUndo, isFalse);
      }
    },
  );

  test(
    'manual overrides retain the route minimum and can follow the route again',
    () {
      final source = routedPanel();
      final h = withParts(source);
      final p = source.copyWith(harnesses: [h]);
      final e = ProjectEngine(p);
      void update(Map<String, Object> fields) {
        final actions = AssistantActions.decodeBatch([
          {
            'op': 'set_harness_branch',
            'harnessId': h.id,
            'branchId': h.branches.first.id,
            ...fields,
          },
        ]);
        final plan = ActionPlan.build(
          actions,
          project: e.project,
          sheetId: 's',
        );
        e.execute(plan.commands, expectedRevision: e.project.revision);
      }

      update({'lengthMm': 100});
      final manual = EcadProject.fromJson(jsonDecode(jsonEncode(e.project)));
      expect(manual.sameContent(e.project), isTrue);
      expect(manual.harnesses.single.branches.first.useRoute, isFalse);
      final data =
          ProjectReadTools(
                manual,
              ).call('list_harness_topology', {'harnessId': h.id})['items']
              as List;
      expect(data.first['manualLengthMm'], 100);
      expect(data.first['routeLengthMm'], 145);
      expect(data.first['lengthMm'], 100);
      expect(data.last['routeId'], 'link');
      expect(data.last['routeLengthMm'], 290);
      expect(data.last['lengthMm'], 245);
      expect(
        validateProject(manual).where((d) => d.code == 'short_harness_branch'),
        hasLength(2),
      );
      update({'useRoute': true});
      final changed = e.project.harnesses.single;
      expect(HarnessIndex(e.project).topology(changed).lengthMm, 290);
      expect(changed.branches.first.lengthMm, 100);
      expect(e.undo(), isTrue);
      expect(e.project.sameContent(manual), isTrue);
    },
  );

  test(
    'a door harness splits at the hinge and counts loop and reserve once',
    () {
      final p = routedPanel(withDuct: false);
      final layout = p.mountingLayouts.single;
      final h = withParts(p);
      final project = p.copyWith(
        harnesses: [h],
        mountingLayouts: [
          layout.copyWith(placements: [layout.placements.first]),
          layout.copyWith(
            id: 'door',
            name: 'Door',
            surfaceComponentId: null,
            placements: [layout.placements.last],
            wiring: const CabinetWiring(
              hinge: DoorHinge.left,
              reserveMm: 15,
              loopMm: 250,
            ),
          ),
        ],
      );
      final view = HarnessIndex(project).topology(h);
      final route = CabinetRouting(project).routes.values.single;
      final start = h.branches.singleWhere(
        (b) => b.ownerId == route.connection.from!.ref.ownerId,
      );
      expect(view.lengthOf(start), (route.legs.first.lengthMm + 132.5).round());
      expect(view.lengthMm, route.lengthMm.ceil());
      expect(view.runs.single.lengthMm, view.lengthMm);
      expect(view.problem(start), isNull);
    },
  );

  test('selected wires alone survive renaming, reordering and file reload', () {
    final source = wired();
    final index = HarnessIndex(source);
    final h = index.select('H1', ['link', 'link']);
    expect(h.wires, hasLength(1));
    expect(h.branches, hasLength(2));
    final engine = ProjectEngine(source);
    final add = index.nailboard(h, source.pages.first);
    engine.execute([
      for (final cmd in [AddHarness(h), add])
        EcadCommand.fromJson(jsonDecode(jsonEncode(cmd))),
    ], expectedRevision: source.revision);
    final prior = engine.project;
    final snapshot = HarnessIndex(prior).topology(h);
    expect(snapshot.runs.single.core!.cable.id, 'run');
    expect(snapshot.runs.single.lengthMm, 500);
    final changed = prior
        .componentById('component_B2')!
        .copyWith(designation: '-M28');
    engine.execute([
      UpdateComponent(changed),
      ReorderSheets([add.sheet.id, 's']),
    ], expectedRevision: prior.revision);
    final saved = EcadProject.fromJson(jsonDecode(jsonEncode(engine.project)));
    requireValidProject(saved);
    expect(saved.sameContent(engine.project), isTrue);
    expect(saved.harnesses.single.id, h.id);
    expect(saved.pages.first.harnessId, h.id);
    expect(
      saved.pages.first.sameContent(
        saved.pages.first.copyWith(harnessId: 'other'),
      ),
      isFalse,
    );
    final view = HarnessIndex(saved).topology(saved.harnesses.single);
    expect(view.stale, isEmpty);
    expect(
      view.ends.values.expand((e) => e).map((p) => p.address).join(),
      contains('M28'),
    );
    expect(
      snapshot.ends.values.expand((e) => e).map((p) => p.address).join(),
      isNot(contains('M28')),
    );
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(prior), isTrue);
    expect(engine.redo(), isTrue);
    expect(engine.project.sameContent(saved), isTrue);
  });

  test('branch lengths count individual cores and the cable only once', () {
    final source = wired();
    final h = HarnessIndex(source).select('H1', ['link', 'second']);
    final p = source.copyWith(harnesses: [h]);
    final summary = HarnessIndex(p).topology(h);
    expect(summary.runs, hasLength(2));
    expect(summary.coreLengthMm, 1000);
    expect(summary.wireLengthMm, 0);
    expect(summary.cableLengthMm, 2375);
    expect(buildWiringTable(p, BomReportKind.harnesses).rows.single.cells, [
      'H1',
      '2',
      '1000',
      '0',
      '1000',
      '2375',
      '',
    ]);
    final unknown = p.copyWith(
      components: [
        for (final c in p.components)
          c.cable == null
              ? c
              : c.copyWith(quantity: const Quantity.millimetres(null)),
      ],
    );
    expect(HarnessIndex(unknown).topology(h).cableLengthMm, isNull);
    expect(
      buildBom(p).articles
          .singleWhere((a) => a.articleId == 'flex')
          .installed
          .knownBaseUnits,
      2375,
    );
  });

  test(
    'a cable shared across harnesses counts once in each filtered total',
    () {
      final p = wired();
      final index = HarnessIndex(p);
      final first = withParts(p);
      final a = first.copyWith(
        branches: [
          first.branches.first.copyWith(lengthMm: 400),
          first.branches.last,
        ],
      );
      final b = index.select('H2', ['second']);
      List<ReportRow> rows({
        ReportField? group,
        String? filter,
        bool unknown = false,
      }) {
        final sheet = Sheet(
          id: 'list',
          number: '2',
          name: 'Table',
          type: SheetType.billOfMaterials,
          report: BomTableSpec(
            kind: BomReportKind.harnesses,
            template: ReportTemplate(
              groupBy: group,
              filterBy: filter == null ? null : ReportField.harness,
              filter: filter ?? '',
              totals: true,
            ),
          ),
        );
        final project = p.copyWith(
          pages: [...p.pages, sheet],
          harnesses: [a, b],
          documentLanguage: 'en',
          components: [
            for (final c in p.components)
              if (unknown && c.id == 'run')
                c.copyWith(quantity: const Quantity.millimetres(null))
              else
                c,
          ],
        );
        return buildReport(project, sheet).rows;
      }

      final all = rows();
      expect(all.take(2).map((r) => r.cells[5]), ['2375', '2375']);
      expect(all.last.cells.sublist(4, 6), ['1150 mm', '2375 mm']);
      for (final group in [ReportField.harness, ReportField.harnessCount]) {
        final grouped = rows(group: group);
        final subtotals = grouped.where(
          (r) => r.kind == ReportRowKind.subtotal,
        );
        expect(subtotals, hasLength(group == ReportField.harness ? 2 : 1));
        expect(subtotals.map((r) => r.cells[5]), everyElement('2375 mm'));
        expect(grouped.last.cells[5], '2375 mm');
      }
      expect(rows(filter: 'H2').last.cells.sublist(4, 6), [
        '500 mm',
        '2375 mm',
      ]);
      expect(
        rows(unknown: true).last.cells[5],
        '${Msg.unspecified.render('en')} mm',
      );
    },
  );

  for (final priority in [
    null,
    WiringPriority.singleLine,
    WiringPriority.multiLine,
  ]) {
    test('harness connections follow the physical wiring for $priority', () {
      final p = feederViews(
        multi: priority != null,
      ).copyWith(wiringPriority: priority ?? WiringPriority.unset);
      final index = HarnessIndex(p);
      final h = index.select(
        'H1',
        priority == null
            ? ['s_0_1_0']
            : p.pages.expand((s) => s.wires.map((w) => w.id)),
      );
      final engine = ProjectEngine(p);
      engine.execute([AddHarness(h)], expectedRevision: p.revision);
      final q = EcadProject.fromJson(jsonDecode(jsonEncode(engine.project)));
      final saved = q.harnesses.single;
      final view = HarnessIndex(q).topology(saved);
      final expected = WiringReports(q).connections.where(
        (c) => priority != null || c.target.firstWireId == 's_0_1_0',
      );
      expect(
        view.runs.map((r) => (r.from, r.to)),
        unorderedEquals(expected.map((r) => (r.from!.text, r.to!.text))),
      );
      expect(view.stale, isEmpty);
      expect(view.wireLengthMm, priority == null ? 1500 : 3000);
      expect(
        saved.wires.map((w) => w.wireId).toSet(),
        hasLength(expected.length),
      );
      final row = buildWiringTable(q, BomReportKind.harnesses).rows.single;
      expect(row.cells[1], '${expected.length}');
      expect(row.cells[3], '${view.wireLengthMm}');
      if (priority != null) {
        final changed = q.copyWith(
          wiringPriority:
              priority == WiringPriority.singleLine
                  ? WiringPriority.multiLine
                  : WiringPriority.singleLine,
        );
        expect(HarnessIndex(changed).topology(saved).runs, isEmpty);
        expect(
          validateProject(changed).where((d) => d.code == 'stale_harness_wire'),
          hasLength(6),
        );
      }
    });
  }

  test(
    'MCP can select a whole single line or just one of its physical poles',
    () {
      final p = feederViews(multi: false);
      final engine = ProjectEngine(p);
      void assign(List<Map<String, Object>> wires) {
        final current = engine.project;
        final actions = AssistantActions.decodeBatch([
          {
            'op': 'set_harness',
            'name': 'H1',
            if (current.harnesses.isNotEmpty)
              'harnessId': current.harnesses.single.id,
            'wires': wires,
          },
        ]);
        final plan = ActionPlan.build(actions, project: current, sheetId: 's');
        engine.execute(plan.commands, expectedRevision: current.revision);
      }

      const group = 's_0_1_0';
      assign([
        {'wireId': group, 'minimumMm': 450},
      ]);
      final before = engine.project;
      final items =
          ProjectReadTools(before).call('list_harness_topology', {})['items']
              as List;
      final wires = items.where((i) => i['type'] == 'wire').toList();
      final expected = WiringReports(
        before,
      ).connections.where((c) => c.target.firstWireId == group);
      expect(wires.map((r) => r['wireId']), expected.map((r) => r.id));
      expect(wires.map((r) => r['minimumMm']), [450, 450, 450]);
      final pole = wires[1]['wireId'] as String;
      expect(
        () => assign([
          {'wireId': group},
          {'wireId': pole},
        ]),
        fails('harness_wire_taken'),
      );
      expect(engine.project, same(before));
      assign([
        {'wireId': pole},
      ]);
      final saved = engine.project.harnesses.single;
      expect(saved.wires.single.minimumMm, 450);
      final run = HarnessIndex(engine.project).topology(saved).runs.single;
      expect((run.from, run.to), ('-K1:3', '-Q1:4'));
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(before), isTrue);
    },
  );

  test(
    'missing connections leave blind branches and never rebind by label or id alone',
    () {
      final p = cableProject();
      final original = HarnessIndex(p).select('H1', ['link']);
      final h = original.copyWith(
        wires: [HarnessWire(original.wires.single.connection, minimumMm: 700)],
      );
      final engine = ProjectEngine(p.copyWith(harnesses: [h]));
      final before = engine.project;
      expect(
        validateProject(before).where((d) => d.code == 'short_harness_branch'),
        hasLength(2),
      );
      engine.execute([
        const DeleteWire('s', 'link'),
      ], expectedRevision: before.revision);
      final after = engine.project;
      final checks = validateProject(after);
      expect(checks.where((d) => d.code == 'stale_harness_wire'), hasLength(1));
      expect(
        checks.where((d) => d.code == 'blind_harness_branch'),
        hasLength(2),
      );
      expect(checks.where((d) => d.code == 'short_harness_branch'), isEmpty);
      expect(HarnessIndex(after).topology(h).runs, isEmpty);
      expect(
        ProjectFindings(
          after,
        ).items.where((f) => f.key.code == 'blind_harness_branch'),
        hasLength(2),
      );
      final damaged = h.copyWith(
        wires: [
          const HarnessWire(
            CoreConnection(
              'link',
              TerminalRef(deviceId: 'W1', portId: 'other'),
              TerminalRef(deviceId: 'B2', portId: 'port'),
            ),
          ),
        ],
      );
      expect(HarnessIndex(p).topology(damaged).stale, hasLength(1));
      expect(
        () => ProjectEngine(
          p,
        ).execute([AddHarness(damaged)], expectedRevision: p.revision),
        fails('stale_harness_wire'),
      );
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(before), isTrue);
    },
  );

  test(
    'accessories use branch metres and individual pieces in all projections',
    () {
      final p = cableProject();
      final h = withParts(p);
      final engine = ProjectEngine(p);
      engine.execute([AddHarness(h)], expectedRevision: p.revision);
      final next = engine.project;
      final bom = buildBom(next);
      int installed(String id) =>
          bom.articles
              .singleWhere((a) => a.articleId == id)
              .installed
              .knownBaseUnits;
      expect(installed('round'), 425);
      expect(installed('seal'), 5);
      expect(
        bom.purchase.lines
            .singleWhere((r) => r.row.articleId == 'round')
            .row
            .toPurchase
            .knownBaseUnits,
        425,
      );
      expect(
        bom.installation.materials
            .singleWhere((r) => r.articleId == 'round')
            .installed
            .knownBaseUnits,
        425,
      );
      expect(
        bomChanges(p, next).map((r) => r.row.articleId),
        unorderedEquals(['round', 'seal']),
      );
      for (final kind in BomReportKind.harnessReports) {
        final report = Sheet(
          id: 'report',
          number: '9',
          name: 'List',
          type: SheetType.billOfMaterials,
          report: BomTableSpec(kind: kind),
        );
        final project = next.copyWith(pages: [...next.pages, report]);
        final rows =
            buildWiringTable(
              project,
              kind,
            ).rows.map((r) => r.toJson()).toList();
        expect(rows, isNotEmpty);
        expect(
          buildReport(
            project,
            report,
            forCsv: true,
          ).rows.map((r) => r.toJson()),
          rows,
        );
        expect(
          ProjectReadTools(
            project,
          ).call('list_report_rows', {'sheetId': 'report'})['items'],
          rows,
        );
        expect(PrintedDocument(project).sheet(report).reportPages, isNotEmpty);
      }
      final edited = h.copyWith(
        branches: [h.branches.first.copyWith(lengthMm: 512), h.branches.last],
      );
      engine.execute([UpdateHarness(edited)], expectedRevision: next.revision);
      expect(
        buildBom(engine.project).articles
            .singleWhere((r) => r.articleId == 'round')
            .installed
            .knownBaseUnits,
        512,
      );
      engine.execute([
        DeleteHarness(h.id),
      ], expectedRevision: engine.project.revision);
      expect(engine.project.sameContent(p), isTrue);
    },
  );

  test(
    'parts follow sorted and filtered templates with separate unit totals',
    () {
      final p = cableProject();
      final report = Sheet(
        id: 'parts',
        name: 'Parts',
        number: '5',
        type: SheetType.billOfMaterials,
        report: BomTableSpec(
          kind: BomReportKind.harnessParts,
          template: ReportTemplate(
            columns: const [
              ReportColumn(ReportField.branch),
              ReportColumn(ReportField.quantity),
            ],
            filterBy: ReportField.branch,
            filter: 'Le*',
            sortBy: ReportField.quantity,
            totals: true,
          ),
        ),
      );
      final project = p.copyWith(
        harnesses: [withParts(p)],
        pages: [...p.pages, report],
        documentLanguage: 'en',
      );
      final rows = buildReport(project, report).rows;
      expect(rows.where((r) => r.cells.first == 'Left'), hasLength(3));
      expect(rows.last.cells.join(), contains('0.425 m'));
      expect(rows.last.cells.join(), contains('4 '));
    },
  );

  test(
    'editing the selection keeps matching branches and their accessories',
    () {
      final p = wired(), index = HarnessIndex(p);
      final first = withParts(p);
      final both = index.select('H1', ['second', 'link'], previous: first);
      expect(both.id, first.id);
      expect(both.branches, hasLength(4));
      expect(both.branches.first.id, first.branches.first.id);
      expect(both.branches.first.lengthMm, 425);
      expect(both.branches.first.parts.last.wireId, 'link');
      final reduced = index.select('H1', ['second'], previous: both);
      expect(
        reduced.branches.map((b) => b.id),
        both.branches.skip(2).map((b) => b.id),
      );
      expect(reduced.branches.expand((b) => b.parts), isEmpty);
    },
  );

  test('branch totals and group keys stay in the declared millimetres', () {
    final p = cableProject();
    final report = Sheet(
      id: 'table',
      number: '2',
      name: 'Table',
      type: SheetType.billOfMaterials,
      report: BomTableSpec(
        kind: BomReportKind.harnessBranches,
        template: ReportTemplate(
          columns: const [
            ReportColumn(ReportField.branch),
            ReportColumn(ReportField.branchLength),
          ],
          groupBy: ReportField.branchLength,
          totals: true,
        ),
      ),
    );
    final project = p.copyWith(
      harnesses: [withParts(p)],
      pages: [...p.pages, report],
    );
    final rows = buildReport(project, report).rows;
    expect(rows.last.cells.join(), contains('675 mm'));
    expect(rows.expand((r) => r.cells).join(), contains('425 mm'));
  });

  test('assignment and part errors reject the entire batch', () {
    final p = cableProject(), e = ProjectEngine(p);
    final h = withParts(p);
    expect(
      () => e.execute([
        AddHarness(h),
        AddHarness(HarnessIndex(p).select('H2', ['link'])),
      ]),
      fails('harness_wire_taken'),
    );
    for (final part in const [
      HarnessPart(HarnessPartKind.tube, 'seal'),
      HarnessPart(HarnessPartKind.termination, 'seal', wireId: 'other'),
      HarnessPart(HarnessPartKind.fixing, 'missing'),
    ]) {
      expect(
        () => e.execute([
          AddHarness(
            h.copyWith(
              branches: [
                h.branches.first.copyWith(parts: [part]),
                h.branches.last,
              ],
            ),
          ),
        ]),
        fails('invalid_harness_part'),
      );
    }
    expect(e.project, same(p));
    expect(e.canUndo, isFalse);
  });

  test('nailboard scales with paper and protects only visible changes', () {
    final p = cableProject();
    final h = withParts(p);
    final sheet = HarnessIndex(
      p,
    ).nailboard(h, p.pages.first).sheet.copyWith(locked: true);
    final project = p.copyWith(harnesses: [h], pages: [...p.pages, sheet]);
    final printed = PrintedDocument(project);
    final board = printed.sheet(sheet).nailboard!;
    expect(board.omitted, isEmpty);
    expect(board.branches, hasLength(2));
    expect(board.pins, hasLength(3));
    for (final line in board.branches) {
      final b = h.branches.singleWhere((v) => v.id == line.id);
      expect(
        line.start.distanceTo(line.end) * board.denominator,
        closeTo(b.lengthMm, 1e-6),
      );
    }
    final small =
        printed
            .sheet(sheet.copyWith(paperSizeMm: SizeMm.a4Landscape))
            .nailboard!;
    expect(small.denominator, greaterThan(board.denominator));
    final e = ProjectEngine(project);
    expect(
      () => e.execute([
        UpdateComponent(
          project.componentById('component_B2')!.copyWith(designation: '-K5'),
        ),
      ]),
      fails('locked_sheet'),
    );
    expect(
      () => e.execute([const DeleteWire('s', 'link')]),
      fails('locked_sheet'),
    );
    expect(
      () => e.execute([
        UpdateHarness(
          h.copyWith(
            branches: [
              h.branches.first.copyWith(lengthMm: 555),
              h.branches.last,
            ],
          ),
        ),
      ]),
      fails('locked_sheet'),
    );
    expect(() => e.execute([DeleteHarness(h.id)]), fails('harness_in_use'));
    e.execute([
      UpdateHarness(
        h.copyWith(
          branches: [h.branches.first.copyWith(parts: []), h.branches.last],
        ),
      ),
    ]);
    expect(e.project.harnesses.single.branches.first.parts, isEmpty);
  });

  test(
    'live proposals are atomic and topology reads have no history',
    () async {
      final source = cableProject();
      final e = ProjectEngine(source);
      final session = McpSession(
        current: () => e.project,
        busy: () => false,
        changed: () {},
      );
      addTearDown(session.close);
      var n = 0;
      Future<void> apply(Map<String, Object> action) async {
        final p = e.project;
        final status = await session.call('editor_status', {});
        final reply = await session.call('propose_actions', {
          'documentId': p.id,
          'sessionId': status['sessionId'],
          'requestId': 'harness-${n++}',
          'issuedAt': status['now'],
          'baseRevision': p.revision,
          'sheetId': 's',
          'selectedDeviceIds': <String>[],
          'actions': [action],
        });
        expect(reply['status'], 'pending', reason: reply.toString());
        final proposal = session.pending!;
        expect(e.project, same(p));
        expect(proposal.affected, isNotEmpty);
        expect(
          session.approve(proposal, () {
            e.execute(proposal.plan.commands, expectedRevision: p.revision);
            return true;
          }),
          isTrue,
        );
        expect(e.project.sameContent(proposal.after), isTrue);
      }

      await apply({
        'op': 'set_harness',
        'name': 'WH1',
        'wires': [
          {'wireId': 'link', 'minimumMm': 480},
        ],
      });
      final before = e.project;
      final h = before.harnesses.single;
      final items = (await session.call('list_harnesses', {}))['items'] as List;
      expect(items.single['wireLengthMm'], 500);
      final rows =
          (await session.call('list_harness_topology', {
                'harnessId': h.id,
              }))['items']
              as List;
      expect(rows, hasLength(3));
      expect(rows.last['minimumMm'], 480);
      expect(e.project, same(before));
      await apply({
        'op': 'set_harness_branch',
        'harnessId': h.id,
        'branchId': rows.first['branchId'] as String,
        'lengthMm': 380,
        'name': 'B15',
        'parts': [
          {'kind': 'tube', 'articleId': 'round'},
        ],
      });
      final edited = e.project;
      expect(edited.harnesses.single.branches.first.lengthMm, 380);
      await apply({'op': 'add_nailboard', 'harnessId': h.id});
      expect(e.project.pages.last.harnessId, h.id);
      expect(e.undo(), isTrue);
      expect(e.project.sameContent(edited), isTrue);
      expect(e.undo(), isTrue);
      expect(e.project.sameContent(before), isTrue);
      expect(e.undo(), isTrue);
      expect(e.project.sameContent(source), isTrue);
      expect(e.canUndo, isFalse);
    },
  );
}
