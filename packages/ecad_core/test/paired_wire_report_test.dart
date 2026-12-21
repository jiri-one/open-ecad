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
                number: '$i',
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
        expect(route.id, 'w1');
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
