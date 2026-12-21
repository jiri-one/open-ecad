// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart' show McpSession;
import 'package:test/test.dart';

import 'cable_fixture.dart';
import 'support.dart';
import 'wire_property_scene.dart';

Matcher fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

Component cable(int n, {String id = 'lead'}) => Component(
  id: id,
  designation: '-$id',
  kind: ComponentKind.material,
  quantity: const Quantity.millimetres(null),
  cable: CableSpec(type: 'Control', coreCount: n),
);

EcadProject runs(int count, {bool reverse = false, int wires = 5}) {
  final endpoints = [const Vec2(360, 120), const Vec2(360, 520)];
  final p = syntheticProject(
    id: 'test',
    name: 'Rack',
    pages: [
      Sheet(
        id: 'panel',
        name: 'Panel',
        number: '1',
        devices: [
          for (var i = 1; i <= wires; i++) ...[
            block('L$i', Vec2(100, 100 + i * 70), PortSide.right),
            block('R$i', Vec2(600, 100 + i * 70), PortSide.left),
          ],
        ],
        wires: [
          for (var i = 1; i <= wires; i++)
            Wire(
              id: 'wire$i',
              from: TerminalRef(deviceId: 'L$i', portId: 'port'),
              to: TerminalRef(deviceId: 'R$i', portId: 'port'),
            ),
        ],
        graphics: [
          drawingFromPoints(
            'line',
            DrawingGeometry(
              DrawingShape.line,
              reverse ? endpoints.reversed.toList() : endpoints,
            ),
          ),
        ],
      ),
    ],
  );
  return p.copyWith(
    components: [...p.components, cable(count)],
    documentLanguage: 'en',
  );
}

CableEdit across(EcadProject project) =>
    CableAssignments(project).across('lead', 'panel', 'line');

EcadProject assigned(EcadProject p) {
  final edit = across(p);
  return (ProjectEngine(
    p,
  )..execute(edit.commandsFor(p), expectedRevision: edit.baseRevision)).project;
}

void main() {
  test('cable totals use only filtered rows and preserve unknown lengths', () {
    final seed = assigned(runs(3, wires: 2));
    final sheet = Sheet(
      id: 'list',
      name: 'Cables',
      number: '2',
      type: SheetType.billOfMaterials,
      report: BomTableSpec(
        kind: BomReportKind.cables,
        template: ReportTemplate(
          columns: const [
            ReportColumn(ReportField.cableLength, header: 'm'),
            ReportColumn(ReportField.cable),
            ReportColumn(ReportField.assigned),
            ReportColumn(ReportField.cores),
          ],
          filterBy: ReportField.cableType,
          filter: 'Cont*',
          totals: true,
        ),
      ),
    );
    final p = seed.copyWith(
      components: [
        ...seed.components,
        cable(
          1,
          id: 'spare',
        ).copyWith(quantity: const Quantity.millimetres(2750)),
        cable(
          4,
          id: 'power',
        ).copyWith(cable: const CableSpec(type: 'Power', coreCount: 4)),
      ],
      pages: [...seed.pages, sheet],
    );
    requireValidProject(p);
    final data = buildReport(p, sheet);
    expect(data.columns.first, 'm');
    expect(data.rows.map((r) => r.sourceKey), [
      'cable:lead',
      'cable:spare',
      '@total',
    ]);
    expect(data.rows.first.cells.skip(1), ['-lead', '2', '3']);
    expect(data.rows.last.cells, [
      Msg.partiallySpecified('2.75 m').render('en'),
      Msg.reportTotalRows(2).render('en'),
      '2 ${Msg.pcs.render('en')}',
      '4 ${Msg.pcs.render('en')}',
    ]);
    expect(buildReport(p, sheet, forCsv: true), same(data));
    final result = ProjectReadTools(
      p,
    ).call('list_report_rows', {'sheetId': sheet.id});
    expect(
      result['availableFields'],
      containsAll(['glandFrom', 'glandTo', 'shield']),
    );
    expect(result['items'], [for (final row in data.rows) row.toJson()]);
  });

  test('a core template keeps one page per cable when numbering is added', () {
    final seed = assigned(runs(2, wires: 1));
    final sheet = Sheet(
      id: 'cores',
      name: 'Cores',
      number: '2',
      type: SheetType.billOfMaterials,
      report: BomTableSpec(
        kind: BomReportKind.cableCores,
        template: ReportTemplate(
          columns: const [
            ReportColumn(ReportField.core, header: 'ID'),
            ReportColumn(ReportField.to),
            ReportColumn(ReportField.from),
            ReportColumn(ReportField.wireNumber),
          ],
          groupBy: ReportField.cable,
          pagePerGroup: true,
        ),
      ),
    );
    final p = seed.copyWith(
      components: [...seed.components, cable(1, id: 'spare')],
      pages: [...seed.pages, sheet],
    );
    final engine = ProjectEngine(p);
    engine.execute([
      WireNumbering(
        p,
      ).preview(fixed: [(wireId: 'wire1', number: '106')]).command,
    ], expectedRevision: p.revision);
    for (final project in [p, engine.project]) {
      final raw = buildWiringTable(project, BomReportKind.cableCores);
      final data = buildReport(project, sheet);
      final row = data.rows[1];
      expect(row.componentIds, raw.rows.first.componentIds);
      expect(row.cells, [
        raw.rows.first.cells[1],
        '-R1:port',
        '-L1:port',
        project.wireNumbers == null ? '' : '106',
      ]);
      expect(data.rows[2].cells[2], 'Free');
      final printed = PrintedDocument(project).sheet(sheet);
      expect(printed.report, same(data));
      expect(printed.reportPages.map((p) => p.number), ['2', '2.2']);
      expect(printed.reportPages.last.rowFragments.first.sourceKey, '@group:2');
      expect(buildReport(project, sheet, forCsv: true), same(data));
      final result = ProjectReadTools(
        project,
      ).call('list_report_rows', {'sheetId': sheet.id});
      expect(result['fields'], ['core', 'to', 'from', 'wireNumber']);
      expect(result['items'], [for (final r in data.rows) r.toJson()]);
    }
  });

  test(
    'aligned core names follow their intersections after a swap and a move',
    () {
      final p = assigned(runs(2, wires: 2));
      final e = ProjectEngine(p);
      final rows = p.componentById('lead')!.cable!.rows;
      void assign(List<CableCore> next) {
        final current = e.project;
        e.execute(
          CableAssignments(
            current,
          ).preview('lead', next, shield: null).commandsFor(current),
        );
      }

      PrintedSheet page() =>
          PrintedDocument(e.project).sheet(e.project.pages.single);
      Vec2 center(CableCore row) =>
          page().annotations.cableLabels[('line', row.id)]!.bounds.center;
      final a = rows.first.rename('BN'), b = rows.last.rename('BK');
      assign([a, b]);
      e.execute([UpdateGraphic('panel', page().alignCableLabels('line'))]);
      final top = center(a), bottom = center(b);
      assign([a.rename('BU'), b]);
      expect(center(a), top);
      assign([a.assign(b.connection), b.assign(a.connection)]);
      expect(center(a).y, closeTo(top.y + 70, 1e-6));
      expect(center(b).y, closeTo(bottom.y - 70, 1e-6));
      e.execute([
        MoveDevices('panel', {
          'L1': const Vec2(100, 310),
          'R1': const Vec2(600, 310),
        }),
      ]);
      expect(center(b).y, closeTo(bottom.y + 70, 1e-6));
      expect(center(a).y, closeTo(top.y + 70, 1e-6));
    },
  );

  test(
    'a transverse mark follows a moving pair and respects an explicit position',
    () {
      final p = assigned(runs(2, wires: 2));
      final e = ProjectEngine(p);
      final sheet = p.pages.single, mark = sheet.graphics.single;
      const shift = Vec2(40, 70);
      final positions = {
        for (final d in sheet.devices) d.id: d.position + shift,
      };
      e.execute([MoveDevices('panel', positions)]);
      final moved = e.project.pages.single;
      expect(moved.graphics.single.position, mark.position + shift);
      expect(
        PrintedDocument(e.project).sheet(moved).annotations.cableLabels,
        hasLength(3),
      );
      e.undo();
      expect(e.project.sameContent(p), isTrue);
      final adjusted = moveSchematicSelection(sheet, {
        ...positions,
        'line': mark.position + const Vec2(20, 0),
      }, project: p);
      expect(
        adjusted.graphics.single.position,
        mark.position + const Vec2(20, 0),
      );
      final stretched = moveSchematicSelection(sheet, {
        'R1': const Vec2(740, 170),
      }, project: p);
      expect(stretched.graphics.single, same(mark));
      final shorter = moveSchematicSelection(sheet, {
        'R1': const Vec2(300, 170),
      }, project: p);
      expect(shorter.graphics.single.position.x, lessThan(300));
      final wider = moveSchematicSelection(sheet, {
        'L2': const Vec2(100, 560),
        'R2': const Vec2(600, 560),
      }, project: p);
      expect(wider.graphics.single.height, greaterThan(mark.height));
    },
  );

  EcadProject pairedCircuit() {
    final base = DemoProject.create();
    return base.copyWith(
      components: [...base.components, cable(2)],
      continuationLinks: [
        base.continuationLinks.first.copyWith(mode: ContinuationMode.pairs),
        base.continuationLinks.last,
      ],
      pages: [
        for (final s in base.pages.take(2))
          s.copyWith(
            continuations: [
              for (final m in s.continuations)
                if (m.linkId == 'link_signal')
                  m.copyWith(pairGroup: 'signal')
                else
                  m,
            ],
          ),
      ],
    );
  }

  test('a mark follows the local part of a paired conductor', () {
    final base = pairedCircuit();
    final second = base.pages[1];
    final line = drawingFromPoints(
      'line',
      DrawingGeometry(DrawingShape.line, const [
        Vec2(230, 180),
        Vec2(370, 180),
      ]),
    ).copyWith(cableId: 'lead');
    final p = base.copyWith(
      pages: [
        base.pages.first,
        second.copyWith(graphics: [line]),
      ],
    );
    final index = CableAssignments(p);
    final rows = p.componentById('lead')!.cable!.editableRows();
    final edit = index.preview('lead', [
      rows.first.rename('BK').assign(index.connection('wire_coil')),
      rows.last,
    ], shield: null);
    final e = ProjectEngine(p)..execute(edit.commandsFor(p));
    final page = e.project.pages[1];
    const delta = Vec2(150, 0);
    final moved = moveSchematicSelection(page, {
      for (final d in page.devices.where(
        (d) => d.mode == OccurrenceMode.wiring,
      ))
        d.id: d.position + delta,
      for (final m in page.continuations.where(
        (m) => m.linkId == 'link_signal',
      ))
        m.id: m.position + delta,
    }, project: e.project);
    e.execute([UpdateSheet(moved)]);
    expect(moved.graphics.single.position, line.position + delta);
    final labels =
        PrintedDocument(
          e.project,
        ).sheet(e.project.pages[1]).annotations.cableLabels;
    expect(labels[('line', rows.first.id)]?.text, 'BK');
  });

  test(
    'one physical conductor through paired markers has one owner on both sheets',
    () {
      final p = pairedCircuit();
      final index = CableAssignments(p);
      final link = index.connection('wire_coil');
      final rows = p.components.last.cable!.editableRows();
      expect(
        () => index.preview('lead', [
          rows[0].assign(link),
          rows[1].assign(index.connection('wire_contact')),
        ], shield: null),
        fails('wire_already_assigned'),
      );
      final edit = index.preview('lead', [
        rows[0].assign(link),
        rows[1],
      ], shield: ShieldTermination.open);
      final e = ProjectEngine(p)..execute(edit.commandsFor(p));
      final a = e.project;
      expect(CableAssignments(a).owner('wire_contact')!.core.id, rows[0].id);
      final second = a.pages[1];
      final marker = second.continuations.single;
      expect(
        () => e.execute([
          UpdateContinuationMarker(
            second.id,
            marker.copyWith(pairGroup: 'other'),
          ),
        ]),
        fails('stale_core_connection'),
      );
      expect(e.project, same(a));
      final fragment = SheetTemplates.capture(a, a.pages.first, 'Half');
      expect(fragment.content.componentById('lead'), isNull);
    },
  );

  test(
    'copying an automatic conductor regenerates the anchor from the copied ports',
    () {
      final base = terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 350),
      });
      final p = base.copyWith(components: [...base.components, cable(1)]);
      final index = CableAssignments(p);
      final w = index.wires.targets.single.firstWireId;
      final edit = index.preview('lead', [
        p.components.last.cable!.editableRows().single.assign(
          index.connection(w),
        ),
      ], shield: ShieldTermination.to);
      final a = (ProjectEngine(p)..execute(edit.commandsFor(p))).project;
      final selected = SchematicSelection.capture(a, a.pages.single, {
        'a',
        'b',
      });
      final target = EcadProject(
        id: 'other',
        name: 'Other',
        pages: [Sheet(id: 'new', number: '1', name: 'Empty')],
      );
      final copy =
          selected
              .prepareCopy(target, target.pages.single, sameDocument: false)
              .preview;
      requireValidProject(copy);
      final wire = AutoConnect.automaticWires(copy.pages.single).single;
      expect(wire.id, isNot(w));
      expect(
        CableAssignments(copy).owner(wire.id)!.core.connection!.wireId,
        wire.id,
      );
    },
  );

  test('cut and local move keep the same core identity', () {
    final p = assigned(runs(2, wires: 1));
    final selected = SchematicSelection.capture(p, p.pages.single, {
      'line',
      'L1',
      'R1',
    });
    final e = ProjectEngine(p);
    e.execute([
      ...selected.cutConnections(p),
      DeleteGraphics('panel', {'line'}),
      DeleteDevices('panel', {'L1', 'R1'}),
    ]);
    final cut = e.project;
    expect(cut.components.last.cable!.rows.first.connection, isNull);
    final move = selected.prepareMove(cut, cut.pages.single);
    e.execute([
      ...move.dependencies,
      ...insertSchematicObjects(
        move.preview.pages.single,
        Vec2.zero,
        copy: false,
      ),
    ]);
    expect(
      CableAssignments(e.project).owner('wire1')!.core.id,
      p.components.last.cable!.rows.first.id,
    );
    expect(e.project.pages.single.graphics.single.cableId, 'lead');
    expect(e.project.components.where((c) => c.cable != null), hasLength(1));
  });

  for (final reverse in [false, true]) {
    test('five crossings never consume four cores, reverse=$reverse', () {
      final p = runs(4, reverse: reverse);
      final engine = ProjectEngine(p);
      expect(() => across(p), fails('cable_capacity'));
      expect(engine.project, same(p));
      expect(engine.canUndo, isFalse);
      final enough = runs(5, reverse: reverse);
      final before = jsonEncode(enough);
      final preview = across(enough);
      expect(jsonEncode(enough), before);
      final e = ProjectEngine(enough);
      e.execute(
        preview.commandsFor(enough),
        expectedRevision: preview.baseRevision,
      );
      final result = e.project;
      expect(result.pages.single.graphics.single.cableId, 'lead');
      final rows = result.components.last.cable!.rows;
      expect(rows.map((r) => r.connection!.wireId), [
        for (var i = 1; i <= 5; i++) 'wire${reverse ? 6 - i : i}',
      ]);
      expect(rows.map((r) => r.name), ['1', '2', '3', '4', '5']);
      expect(rows.clear, throwsUnsupportedError);
      expect(() => preview.commandsFor(result), fails('stale_preview'));
      expect(e.undo(), isTrue);
      expect(e.project.sameContent(enough), isTrue);
      expect(e.canUndo, isFalse);
      expect(e.redo(), isTrue);
      expect(e.project.sameContent(result), isTrue);
      expect(
        EcadProject.fromJson(
          jsonDecode(jsonEncode(result)),
        ).sameContent(result),
        isTrue,
      );
    });
  }

  test(
    'a rerouted path through two corners occupies one core and shares reported properties',
    () {
      final base = propertyRun();
      final line = drawingFromPoints(
        'mark',
        DrawingGeometry(DrawingShape.line, const [
          Vec2(150, 225),
          Vec2(310, 225),
        ]),
      );
      final p = base.copyWith(
        documentLanguage: 'en',
        components: [...base.components, cable(3), cable(1, id: 'other')],
        pages: [
          base.pages.single.copyWith(graphics: [line]),
        ],
      );
      final edit = CableAssignments(p).across('lead', 'sheet', 'mark');
      final engine = ProjectEngine(p)..execute(edit.commandsFor(p));
      final a = engine.project;
      final core = CableAssignments(a).owner('middle')!.core;
      expect(CableAssignments(a).owner('right')!.core, same(core));
      expect(CableAssignments(a).owner('left')!.core, same(core));
      final spec = a.componentById('lead')!.cable!;
      final rows = [spec.rows[1], core.rename('A1'), spec.rows[2]];
      final assignment = CableAssignments(
        a,
      ).preview('lead', rows, shield: ShieldTermination.both);
      engine.execute(assignment.commandsFor(a));
      final b = engine.project;
      final saved = EcadProject.fromJson(jsonDecode(jsonEncode(b)));
      expect(saved.sameContent(b), isTrue);
      final installed = saved.componentById('lead')!.cable!;
      expect(installed.rows[1].id, core.id);
      expect(installed.rows[1].connection!.wireId, 'middle');
      expect(installed.shield!.termination, ShieldTermination.both);
      final reports = buildWiringTable(saved, BomReportKind.cableCores);
      final row = reports.rows.singleWhere((r) => r.cells[1] == 'A1');
      expect(
        row.cells.skip(2).take(2),
        unorderedEquals(['-west:port', '-east:port']),
      );
      expect(row.cells.skip(5), ['2.5', 'BN', 'Lighting']);
      expect(reports.rows.where((r) => r.cells[2] == 'Free'), hasLength(3));
      final list = buildWiringTable(saved, BomReportKind.cables);
      final lead = list.rows.singleWhere((r) => r.sourceKey == 'cable:lead');
      expect(lead.cells[3], '1');
      expect(lead.cells.last, Msg.shieldBoth.render('en'));
      final index = CableAssignments(saved);
      expect(
        () => index.preview('other', [
          cable(1).cable!.editableRows().first.assign(index.connection('left')),
        ], shield: null),
        fails('wire_already_assigned'),
      );
      expect(
        () => index.preview('lead', [
          rows[0].rename('a1'),
          ...rows.skip(1),
        ], shield: null),
        fails('invalid_core_name'),
      );
      expect(
        () => engine.execute([const DeleteWire('sheet', 'middle')]),
        fails('stale_core_connection'),
      );
      expect(engine.project, same(b));
      final unassign = CableAssignments(b).preview('lead', [
        for (final row in rows) row.assign(null),
      ], shield: ShieldTermination.from);
      engine.execute(unassign.commandsFor(b));
      expect(CableAssignments(engine.project).owner('right'), isNull);
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(b), isTrue);
    },
  );

  test(
    'a duplicate, a missing endpoint and an inconsistent row count fail atomically',
    () {
      final p = assigned(runs(2, wires: 2));
      final c = p.components.last;
      final spec = c.cable!;
      final rows = spec.rows;
      final link = rows.first.connection!;
      final e = ProjectEngine(p);
      for (final (items, code) in [
        ([rows.first, rows.last.assign(link)], 'wire_already_assigned'),
        (
          [
            rows.first,
            rows.last.assign(CoreConnection('wire2', link.from, link.to)),
          ],
          'stale_core_connection',
        ),
        ([rows.first], 'cable_capacity'),
        ([rows.last, rows.first.rename('2')], 'invalid_core_name'),
        ([rows.first, CableCore(rows.first.id, 'B')], 'duplicate_id'),
      ]) {
        final invalid = c.copyWith(
          cable: spec.copyWith(cores: CableCores(items)),
        );
        expect(() => e.execute([UpdateComponent(invalid)]), fails(code));
        expect(e.project, same(p));
        expect(e.canUndo, isFalse);
      }
      expect(() => spec.editableRows(1), fails('cable_capacity'));
    },
  );

  test(
    'a gland keeps its other holes and material after releasing one cable',
    () {
      final p = cableProject();
      final e = ProjectEngine(p);
      final other = cable(2);
      Component using(int n) => other.copyWith(
        cable: other.cable!.copyWith(
          to: CableEnd(glandComponentId: 'gland', glandHole: n),
        ),
      );
      for (final n in [0, 1, 2]) {
        expect(
          () => e.execute([AddComponent(using(n))]),
          fails('occupied_gland_hole'),
        );
      }
      final gland = p.componentById('gland')!;
      e.execute([
        UpdateComponent(gland.copyWith(glandHoles: 2)),
        AddComponent(using(2)),
      ]);
      final both = e.project;
      expect(
        EcadProject.fromJson(jsonDecode(jsonEncode(both))).sameContent(both),
        isTrue,
      );
      expect(
        () => e.execute([UpdateComponent(gland)]),
        fails('occupied_gland_hole'),
      );
      e.execute([const DeleteComponent('run')]);
      expect(e.project.componentById('gland')!.glandHoles, 2);
      expect(e.project.componentById(other.id)!.cable!.to.glandHole, 2);
      e.execute([const AddComponent(testCable)]);
      expect(e.project.componentById('run')!.cable!.from.glandHole, 1);
    },
  );

  test('existing cores and assignments on another cable are respected', () {
    final source = runs(3, wires: 3);
    final p = source.copyWith(
      components: [...source.components, cable(2, id: 'other')],
    );
    final e = ProjectEngine(p);
    final index = CableAssignments(p);
    final rows = p.componentById('lead')!.cable!.editableRows();
    final initial = index.preview('lead', [
      rows[0],
      rows[1],
      rows[2].assign(index.connection('wire1')),
    ], shield: null);
    e.execute(initial.commandsFor(p));
    final first = e.project;
    final proposal = across(first);
    expect(proposal.cable.cable!.rows.map((r) => r.connection!.wireId), [
      'wire2',
      'wire3',
      'wire1',
    ]);
    final alternative = CableAssignments(first);
    final free = first.components.last.cable!.editableRows();
    e.execute(
      alternative
          .preview('other', [
            free.first.assign(alternative.connection('wire3')),
            free.last,
          ], shield: ShieldTermination.to)
          .commandsFor(first),
    );
    expect(() => proposal.commandsFor(e.project), fails('stale_preview'));
    expect(() => across(e.project), fails('wire_already_assigned'));
    e.undo();
    expect(() => proposal.commandsFor(e.project), fails('stale_preview'));
  });
  test(
    'full and partial clipboard transfers allocate independent identities and explicit destinations',
    () {
      final start = assigned(runs(3, wires: 2));
      final first = start.components.last;
      final original = first.cable!.rows;
      final editor = ProjectEngine(start);
      editor.execute(
        CableAssignments(start)
            .preview(first.id, original, shield: ShieldTermination.both)
            .commandsFor(start),
      );
      final p = editor.project;
      final target = EcadProject(
        id: 'another',
        name: 'Target',
        pages: [Sheet(id: 'empty', number: '9', name: 'Empty')],
        components: [cable(4), cable(1, id: 'small')],
      );
      final all = SchematicSelection.capture(p, p.pages.single, {
        'L1',
        'R1',
        'L2',
        'R2',
        'line',
      });
      final part = SchematicSelection.capture(p, p.pages.single, {
        'L1',
        'R1',
        'L2',
        'line',
      });
      final mark = SchematicSelection.capture(p, p.pages.single, {'line'});
      for (final (clip, count) in [(all, 2), (part, 1), (mark, 0)]) {
        requireValidProject(clip.data);
        final copy = clip.prepareCopy(
          target,
          target.pages.single,
          sameDocument: false,
        );
        requireValidProject(copy.preview);
        final sheet = copy.preview.pages.single;
        final c = copy.preview.components.singleWhere((c) => c.cable != null);
        expect(c.id, isNot(first.id));
        expect(sheet.graphics.single.cableId, c.id);
        expect(
          c.cable!.ids.toSet().intersection(
            p.components.last.cable!.ids.toSet(),
          ),
          isEmpty,
        );
        expect(c.cable!.shield!.termination, ShieldTermination.both);
        expect(
          c.cable!.rows.where((r) => r.connection != null),
          hasLength(count),
        );
        for (final w in sheet.wires) {
          final link =
              CableAssignments(copy.preview).owner(w.id)!.core.connection!;
          expect(w.joins(link.from, link.to), isTrue);
        }
      }
      expect(
        () => all.prepareCopy(
          target,
          target.pages.single,
          sameDocument: false,
          cableTargets: {'lead': 'small'},
        ),
        fails('cable_capacity'),
      );
      final dest = all.prepareCopy(
        target,
        target.pages.single,
        sameDocument: false,
        cableTargets: {'lead': 'lead'},
      );
      final e = ProjectEngine(target);
      e.execute([
        ...dest.dependencies,
        ...insertSchematicObjects(
          dest.preview.pages.single,
          Vec2.zero,
          copy: true,
        ),
      ]);
      expect(e.project.components.where((c) => c.cable != null), hasLength(2));
      final bound = e.project.componentById('lead')!.cable!;
      expect(bound.rows.where((r) => r.connection != null), hasLength(2));
      expect(bound.shield, isNull);
      expect(e.project.pages.single.graphics.single.cableId, 'lead');
      expect(e.undo(), isTrue);
      expect(e.project.sameContent(target), isTrue);
      final sheet = SheetTemplates.capture(p, p.pages.single, 'Source');
      e.execute(
        SheetTemplates.copyContents(
          target,
          sheet.sheet,
          sheet.sheet.copyWith(id: 'inserted', number: '11'),
          origin: sheet.content,
          sameDocument: false,
        ),
      );
      expect(
        CableAssignments(
          e.project,
        ).owner(e.project.pages.last.wires.first.id)!.cable.id,
        isNot('lead'),
      );
    },
  );

  test(
    'the printed cable name and visible core are protected by the sheet lock',
    () {
      final p = assigned(runs(2, wires: 1));
      final drawing = PrintedDocument(p).sheet(p.pages.single);
      expect(
        drawing.annotations.cableLabels.values.map((r) => r.text),
        unorderedEquals(['-lead', '1']),
      );
      final e = ProjectEngine(p);
      e.execute([const SetSheetLocked('panel', true)]);
      final locked = e.project;
      final c = locked.components.last;
      final rows = c.cable!.rows;
      final index = CableAssignments(locked);
      expect(
        () => e.execute([UpdateComponent(c.copyWith(designation: '-W7'))]),
        fails('locked_sheet'),
      );
      expect(
        () => e.execute(
          index
              .preview('lead', [rows[0].rename('L'), rows[1]], shield: null)
              .commandsFor(locked),
        ),
        fails('locked_sheet'),
      );
      e.execute(
        index
            .preview('lead', [
              rows[0],
              rows[1].rename('reserve'),
            ], shield: ShieldTermination.to)
            .commandsFor(locked),
      );
      expect(
        e.project.components.last.cable!.shield!.termination,
        ShieldTermination.to,
      );
      final report = Sheet(
        id: 'report',
        number: '2',
        name: 'Schedule',
        type: SheetType.billOfMaterials,
        report: const BomTableSpec(kind: BomReportKind.cableCores),
        locked: true,
      );
      final withReport = p.copyWith(pages: [...p.pages, report]);
      final e2 = ProjectEngine(withReport);
      expect(
        () => e2.execute([UpdateComponent(c.copyWith(designation: '-W7'))]),
        fails('locked_sheet'),
      );
      final removal = ProjectEngine(p)
        ..execute([ComponentRemoval(p, 'lead').command]);
      expect(removal.project.pages.single.graphics, isEmpty);
      expect(removal.project.pages.single.wires, hasLength(1));
    },
  );

  test(
    'a live mark applies only the approved preview and undoes both changes',
    () async {
      final source = runs(3, wires: 2);
      final engine = ProjectEngine(source);
      final session = McpSession(
        current: () => engine.project,
        busy: () => false,
        changed: () {},
      );
      addTearDown(session.close);
      final status = await session.call('editor_status', {});
      final reply = await session.call('propose_actions', {
        'documentId': source.id,
        'sessionId': status['sessionId'],
        'requestId': 'mark',
        'issuedAt': status['now'],
        'baseRevision': source.revision,
        'sheetId': 'panel',
        'selectedDeviceIds': <String>[],
        'actions': [
          {'op': 'mark_cable', 'graphicId': 'line', 'cableId': 'lead'},
        ],
      });
      expect(reply['status'], 'pending', reason: reply.toString());
      expect(engine.project, same(source));
      final proposal = session.pending!;
      expect(
        proposal.affected.map((r) => r.id),
        unorderedEquals(['line', 'lead']),
      );
      expect(
        session.approve(proposal, () {
          engine.execute(
            proposal.plan.commands,
            expectedRevision: proposal.before.revision,
          );
          return true;
        }),
        isTrue,
      );
      expect(engine.project.sameContent(proposal.after), isTrue);
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(source), isTrue);
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'assistant changes and a line preview use the same validated assignments',
    () {
      final p = runs(3, wires: 2);
      final tools = ProjectReadTools(p);
      final action = {
        'op': 'set_cable_cores',
        'cableId': 'lead',
        'cores': [
          {'position': 2, 'name': 'B', 'wireId': 'wire1'},
        ],
        'shield': 'from',
      };
      final args = {
        'baseRevision': p.revision,
        'actions': [action],
      };
      final preview = tools.call('preview_actions', args);
      expect(preview['valid'], isTrue);
      expect(p.components.last.cable!.rows, isEmpty);
      final e = ProjectEngine(p);
      final operations = AssistantActions.decodeBatch([action]);
      final edits = ActionPlan.build(operations, project: p, sheetId: 'panel');
      e.execute(edits.commands, expectedRevision: p.revision);
      expect(CableAssignments(e.project).owner('wire1')!.core.name, 'B');
      expect(
        e.project.components.last.cable!.shield!.termination,
        ShieldTermination.from,
      );
      final items =
          ProjectReadTools(
                e.project,
              ).call('get_sheet', {'sheetId': 'panel'})['items']
              as List;
      expect(items.singleWhere((r) => r['id'] == 'wire1')['coreName'], 'B');
      expect(items.singleWhere((r) => r['type'] == 'line')['id'], 'line');
      expect(
        () => ProjectReadTools(e.project).call('preview_actions', args),
        fails('stale_revision'),
      );
      final mark = {'op': 'mark_cable', 'graphicId': 'line', 'cableId': 'lead'};
      expect(
        tools.call('preview_actions', {
          'baseRevision': p.revision,
          'actions': [mark],
        })['valid'],
        isTrue,
      );
      expect(
        () => AssistantActions.decodeBatch([action, mark]),
        fails('invalid_schema'),
      );
      expect(e.undo(), isTrue);
      expect(e.project.sameContent(p), isTrue);
      expect(e.canUndo, isFalse);
    },
  );
}
