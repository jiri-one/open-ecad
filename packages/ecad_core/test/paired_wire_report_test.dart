// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

EcadProject _paired({
  bool explicit = true,
  bool branch = false,
  bool pairs = true,
}) {
  final p = DemoProject.create();
  return p.copyWith(
    continuationLinks: [
      p.continuationLinks.first.copyWith(
        mode: pairs ? ContinuationMode.pairs : ContinuationMode.all,
      ),
      p.continuationLinks.last,
    ],
    pages: [
      for (final (i, sheet) in p.pages.take(2).indexed)
        sheet.copyWith(
          continuations: [
            for (final m in sheet.continuations)
              if (m.linkId == 'link_signal' && explicit)
                m.copyWith(pairGroup: 'signal')
              else
                m,
          ],
          wires: [
            sheet.wires.single.copyWith(colorCode: i == 0 ? 'BK' : null),
            if (branch && i == 0)
              Wire(
                id: 'extra',
                from: const ContinuationRef(markerId: 'marker_a'),
                to: const TerminalRef(deviceId: 'dev_coil', portId: 'a2'),
              ),
          ],
        ),
    ],
  );
}

void main() {
  test('moving a sheet preserves the wire key and both end keys', () {
    final base = _paired();
    final first = base.pages.first.copyWith(number: '9.01', sectionId: 'old');
    final p = base.copyWith(
      sections: const [
        SheetSection(id: 'target', name: 'Target', number: '1'),
        SheetSection(id: 'old', name: 'Original', number: '9'),
        SheetSection(id: 'other', name: 'Other', number: '2'),
      ],
      pages: [
        first,
        base.pages.last.copyWith(number: '2.02', sectionId: 'other'),
      ],
    );
    Map<String, String> keys(EcadProject project) => {
      'wire':
          buildWiringTable(project, BomReportKind.wiring).rows.single.sourceKey,
      for (final row in buildWiringTable(project, BomReportKind.labels).rows)
        if (row.sourceKey.startsWith('label:wireEnd:'))
          row.cells[2]: row.sourceKey,
    };
    final before = keys(p);
    expect(before.values.toSet(), hasLength(3));
    final engine = ProjectEngine(p);
    engine.execute([SheetOrganizer(p).movePage(first.id, 'target')]);
    final after = WiringReports(engine.project).connections.single;
    expect(
      after.target.firstWireId,
      isNot(WiringReports(p).connections.single.target.firstWireId),
    );
    expect(keys(engine.project), before);
    expect(engine.undo(), isTrue);
    expect(keys(engine.project), before);
    final initial = WireNumbering(
      engine.project,
    ).preview(prefix: 'W', start: 42);
    engine.execute([initial.command]);
    final issued = engine.project;
    final binding = issued.wireNumbers!.bindings.single;
    engine.execute([SheetOrganizer(issued).movePage(first.id, 'target')]);
    final moved = engine.project;
    expect(keys(moved), before);
    expect(moved.wireNumbers!.bindings.single.id, binding.id);
    for (final project in [issued, moved]) {
      final reports = WiringReports(project);
      expect(reports.connections.single.binding!.number, 'W42');
      final proposal = WireNumbering(project).preview(prefix: 'P', start: 83);
      for (final plan in [null, proposal]) {
        expect(
          reports
              .markings(numbering: plan)
              .where((m) => m.kind == MarkingKind.wireEnd)
              .map((m) => m.number),
          List.filled(2, plan == null ? 'W42' : 'P83'),
        );
      }
    }
  });

  test(
    'each local value survives evidence of a conflicting value on a different conductor',
    () {
      final demo = DemoProject.create(language: 'en');
      final p = demo.copyWith(
        pages: [
          for (final (i, s) in demo.pages.take(2).indexed)
            s.copyWith(
              wires: [
                s.wires.single.copyWith(
                  crossSectionMm2: i == 0 ? 2.5 : 1.5,
                  colorCode: i == 0 ? 'BN' : 'BU',
                  wireClass: i == 0 ? 'One' : 'Two',
                ),
              ],
            ),
        ],
      );
      final rows = WiringReports(p).connections;
      expect(rows.map((r) => r.crossSectionMm2), [2.5, 1.5]);
      expect(rows.map((r) => r.colorCode), ['BN', 'BU']);
      expect(rows.map((r) => r.wireClass), ['One', 'Two']);
      expect(
        rows.first.sections.single.properties.crossSectionMm2!.conflict!.value,
        1.5,
      );
      expect(rows.first.sectionSizes.complete, isTrue);
      expect(rows.first.sectionSizes.conflict, isTrue);
      final paired = _paired();
      final joined = paired.copyWith(
        pages: [
          for (final (i, sheet) in paired.pages.indexed)
            sheet.copyWith(wires: p.pages[i].wires),
        ],
      );
      for (final language in ['cs', 'en']) {
        List<ReportRow> table(EcadProject model) =>
            buildWiringTable(
              model.copyWith(documentLanguage: language),
              BomReportKind.wiring,
            ).rows;
        final local = table(p).first.cells.skip(4).take(3);
        expect(
          local,
          everyElement(contains(Msg.reportOtherSource.render(language))),
        );
        expect(local.first, startsWith(language == 'cs' ? '2,5' : '2.5'));
        final conflict = table(joined).single.cells.skip(4).take(3);
        expect(
          conflict,
          everyElement(startsWith(Msg.reportConflict.render(language))),
        );
      }
      final partial = p.copyWith(pages: [p.pages.first, demo.pages[1]]);
      expect(WiringReports(partial).connections.last.crossSectionMm2, isNull);
      expect(
        WiringReports(
          partial,
        ).connections.last.sections.single.properties.crossSectionMm2,
        isNull,
      );
    },
  );

  test('conflicting sections preserve a separate missing-value indication', () {
    final base = _paired();
    EcadProject withSize(double? size) => base.copyWith(
      documentLanguage: 'en',
      pages: [
        for (final (i, s) in base.pages.indexed)
          s.copyWith(
            continuations: [
              for (final m in s.continuations)
                m.copyWith(glyph: ContinuationGlyph.earth),
            ],
            corners: [
              if (i == 0)
                ConnectionCorner(
                  id: 'c',
                  position: const Vec2(440, 460),
                  manualPorts: ManualPorts(['a', 'b']),
                ),
            ],
            wires: [
              if (i == 0) ...[
                Wire(
                  id: 'w1',
                  from: s.wires.single.from,
                  to: const CornerRef(cornerId: 'c', portId: 'a'),
                  crossSectionMm2: 1.5,
                ),
                Wire(
                  id: 'w2',
                  from: const CornerRef(cornerId: 'c', portId: 'b'),
                  to: s.wires.single.to,
                  crossSectionMm2: 2.5,
                ),
              ] else
                s.wires.single.copyWith(crossSectionMm2: size),
            ],
          ),
      ],
    );
    for (final size in [null, 1.5]) {
      final p = withSize(size);
      final v = WiringReports(p).connections.single.sectionSizes;
      expect(v.complete, size != null);
      expect(v.conflict, isTrue);
      expect(v.value, isNull);
      final cell =
          buildWiringTable(p, BomReportKind.wiring).rows.single.cells[4];
      expect(
        cell,
        allOf(contains('Conflict'), contains('1.5'), contains('2.5')),
      );
      expect(
        cell.contains(Msg.reportUnknownSection.render('en')),
        size == null,
      );
    }
  });

  test('a partial property cannot describe both sides of a paired wire', () {
    final base = _paired();
    final p = base.copyWith(
      pages: [
        for (final (i, s) in base.pages.indexed)
          s.copyWith(
            continuations: [
              for (final m in s.continuations)
                m.copyWith(glyph: ContinuationGlyph.earth),
            ],
            wires: [
              s.wires.single.copyWith(
                crossSectionMm2: i == 0 ? 2.5 : null,
                wireClass: i == 0 ? 'A' : null,
              ),
            ],
          ),
      ],
    );
    final route = WiringReports(p).connections.single;
    expect(route.sectionSizes.values, [2.5]);
    expect(route.crossSectionMm2, isNull);
    expect(route.colorCode, isNull);
    expect(route.wireClass, isNull);
    final row = buildWiringTable(p, BomReportKind.wiring).rows.single;
    expect(row.cells.skip(4).take(3), everyElement(isEmpty));
  });

  test(
    'only an explicit pair with one local lead on each sheet forms one wire',
    () {
      final p = _paired();
      final rows = WiringReports(p);
      expect(rows.connections.single.sections, hasLength(2));
      expect(
        rows.ends.map((e) => e.point.text),
        unorderedEquals(['-K1:A1', '-K1:13']),
      );
      expect(
        rows.ends.map((e) => e.section.sheet.number),
        unorderedEquals(['01', '02']),
      );
      expect(rows.nets.single.sheets, unorderedEquals(p.pages));
      final row = buildWiringTable(p, BomReportKind.wiring).rows.single;
      expect(row.cells.take(2), unorderedEquals(['-K1:A1', '-K1:13']));
      expect(
        row.cells[2].split(', '),
        unorderedEquals(p.pages.map(fullPageDesignation)),
      );
      final labels = buildWiringTable(p, BomReportKind.labels);
      final ends = labels.rows.where(
        (r) => r.cells.first == Msg.reportWireEnd.render(p.documentLanguage),
      );
      expect(
        ends.map((r) => r.cells[1]),
        unorderedEquals(['-K1:A1', '-K1:13']),
      );
      expect(
        ends.map((r) => r.cells[3]),
        unorderedEquals(p.pages.map(fullPageDesignation)),
      );
      expect(
        rows.ends.every((e) => e.section.properties.colorCode!.value == 'BK'),
        isTrue,
      );
      final fixed = WireNumbering(
        p,
      ).preview(fixed: [(wireId: 'wire_contact', number: '007')]);
      expect(fixed.rowsFor(p).single.number, '007');
      expect(
        rows
            .markings(numbering: fixed)
            .where((m) => m.end != null)
            .map((m) => m.number),
        ['007', '007'],
      );
      expect(
        () => WireNumbering(p).preview(
          fixed: [
            (wireId: 'wire_coil', number: '1'),
            (wireId: 'wire_contact', number: '2'),
          ],
        ),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'duplicate_wire_target',
          ),
        ),
      );
      for (final sheet in p.pages) {
        final result = ProjectReadTools(
          p,
        ).call('preview_wire_numbering', {'sheetId': sheet.id});
        final item = (result['items'] as List).single;
        expect(item['sheetIds'], unorderedEquals(p.pages.map((s) => s.id)));
        expect(item['fromSheetId'], isNot(item['toSheetId']));
        expect(item['stepCount'], 2);
      }
      for (final other in [_paired(explicit: false), _paired(pairs: false)]) {
        expect(WiringReports(other).connections, hasLength(2));
      }
      expect(WiringReports(_paired(branch: true)).connections, hasLength(3));
    },
  );

  test(
    'a middle sheet can anchor a route and a cross-sheet ring has no ends',
    () {
      for (final closed in [false, true]) {
        final p = EcadProject(
          id: 'pairs',
          name: 'Pairs',
          continuationLinks: [
            for (var i = 0; i < 4; i++)
              ContinuationLink(
                id: 'group$i',
                label: 'group$i',
                mode: ContinuationMode.pairs,
              ),
          ],
          pages: [
            for (final i in [1, 0, 2])
              Sheet(
                id: 'page$i',
                number: '${(i + 2) % 3}',
                name: 'Page $i',
                continuations: [
                  for (final side in [0, 1])
                    ContinuationMarker(
                      id: 'm${i}_$side',
                      linkId: 'group${(i + side) % (closed ? 3 : 4)}',
                      pairGroup: 'pair',
                      position: Vec2(200 + side * 300.0, 300),
                    ),
                ],
                wires: [
                  Wire(
                    id: 'w$i',
                    from: ContinuationRef(markerId: 'm${i}_0'),
                    to: ContinuationRef(markerId: 'm${i}_1'),
                  ),
                ],
              ),
          ],
        );
        final reports = WiringReports(p);
        final route = reports.connections.single;
        expect(route.target.sheets, unorderedEquals(p.pages));
        expect(route.sections, hasLength(3));
        expect(route.sheet, p.pages.first);
        final data = ProjectReadTools(p).call('preview_wire_numbering', {});
        final row = (data['items'] as List).single;
        expect(row['sheetId'], 'page1');
        expect(row['firstWireId'], 'w1');
        expect(route.target.firstWireId, 'w1');
        expect(route.id, 'w0');
        expect(route.target.path.closed, closed);
        expect(
          route.ends.map((e) => e.point.link!.label),
          unorderedEquals(closed ? <String>[] : ['group0', 'group3']),
        );
        for (final (i, step) in route.sections.skip(1).indexed) {
          final before = route.sections[i];
          final nodes = ConnectivityIndex.build(p).portNodes;
          expect(nodes[before.step.to], nodes[step.step.from]);
        }
      }
    },
  );
}
