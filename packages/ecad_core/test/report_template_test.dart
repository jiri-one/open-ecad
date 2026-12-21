// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'single_line_fixture.dart' show feederViews;
import 'wire_insertion_test.dart' show failsWith;

Sheet _report(
  String id,
  ReportTemplate? template, {
  BomReportKind kind = BomReportKind.components,
  bool prices = false,
}) => Sheet(
  id: id,
  name: id,
  number: id,
  type: SheetType.billOfMaterials,
  paperSizeMm: SizeMm.a4Landscape,
  report: BomTableSpec(kind: kind, template: template, showPrices: prices),
);

Component _part(
  String id,
  String group,
  Quantity quantity, {
  String? article,
}) => Component(
  id: id,
  description: id,
  location: group,
  quantity: quantity,
  articleId: article,
  kind: ComponentKind.material,
);

EcadProject _book(ReportTemplate template, {String language = 'en'}) =>
    EcadProject(
      id: 'template',
      name: 'Reports',
      documentLanguage: language,
      components: [
        _part('K10', 'A2', const Quantity.pieces(2)),
        _part('K3', 'A2', const Quantity.pieces(null)),
        _part('K1', 'A10', const Quantity.millimetres(2750)),
        _part('K4', 'A10', const Quantity.millimetres(5)),
        _part('K6', 'B3', const Quantity.pieces(300)),
      ],
      pages: [
        _report('R1', template),
        _report('R2', null),
        _report('R3', ReportTemplate.fromJson(template.toJson())),
      ],
    );

ReportTemplate _grouped({bool separate = true}) => ReportTemplate(
  columns: const [
    ReportColumn(
      ReportField.quantity,
      header: 'Q',
      width: 10,
      alignment: ReportAlignment.right,
    ),
    ReportColumn(ReportField.device, header: 'ID', width: 30),
  ],
  filterBy: ReportField.location,
  filter: 'a?; A10',
  sortBy: ReportField.device,
  groupBy: ReportField.location,
  pagePerGroup: separate,
  totals: true,
);

void main() {
  for (final language in ['cs', 'en']) {
    test('filtered detail, group breaks and typed totals in $language', () {
      final p = _book(_grouped(), language: language);
      requireValidProject(p);
      final page = p.pages.first;
      final data = buildReport(p, page);
      expect(data.columns, ['Q', 'ID']);
      expect(data.rows.map((r) => r.sourceKey), [
        '@group:1',
        'K3',
        'K10',
        '@subtotal:1',
        '@group:2',
        'K1',
        'K4',
        '@subtotal:2',
        '@total',
      ]);
      expect(data.rows[1].componentIds, ['K3']);
      expect(data.rows.first.cells.first, contains('A2'));
      expect(data.rows[4].cells.first, contains('A10'));
      final pieces = Msg.partiallySpecified(
        '2 ${Msg.pcs.render(language)}',
      ).render(language);
      final length = language == 'cs' ? '2,755 m' : '2.755 m';
      expect(data.rows[3].cells, [
        pieces,
        Msg.reportSubtotalRows(2).render(language),
      ]);
      expect(data.rows[7].cells.first, length);
      expect(data.rows.last.cells, [
        '$pieces\n$length',
        Msg.reportTotalRows(4).render(language),
      ]);
      expect(
        data.rows
            .where((r) => r.kind != ReportRowKind.item)
            .expand((r) => r.componentIds),
        isEmpty,
      );
      expect(buildReport(p, page, forCsv: true), same(data));
      expect(buildReport(p, p.pages[1]).rows, hasLength(5));
      final copy = buildReport(p, p.pages.last);
      expect(copy.rows, same(data.rows));
      expect(copy.sheetId, 'R3');
      expect(copy.spec, same(p.pages.last.report));
      final printed = PrintedDocument(p).sheet(page);
      expect(printed.report, same(data));
      expect(printed.reportPages.map((p) => p.number), ['R1', 'R1.2']);
      expect(printed.reportPages.last.rowFragments.first.sourceKey, '@group:2');
      for (final part in printed.reportPages) {
        expect(part.texts.where((t) => t.source == 'ID'), hasLength(1));
        expect(printed.frame(part.index).error, isNull);
        final heading = part.boxes[1].rect;
        final row = part.rowFragments[1];
        expect(row.referenceBounds!.x, closeTo(heading.x, 0.001));
        expect(row.referenceBounds!.width, closeTo(heading.width, 0.001));
        expect(printed.reportComponent(row.rowIndex), row.sourceKey);
        expect(part.rowFragments.first.referenceBounds, isNull);
        expect(part.rowFragments.last.referenceBounds, isNull);
      }
    });

    test('all built-in reports expose their declared fields in $language', () {
      final seed = DemoProject.create(language: language);
      final p = seed.copyWith(
        pages: [
          ...seed.pages.where((s) => s.report == null),
          for (final kind in BomReportKind.values) ...[
            _report('R${kind.index}', null, kind: kind),
            _report(
              'S${kind.index}',
              ReportTemplate(
                columns: [
                  for (final field
                      in BomTableSpec(
                        kind: kind,
                      ).defaultFields(seed).toList().reversed)
                    ReportColumn(field),
                ],
              ),
              kind: kind,
            ),
          ],
        ],
      );
      requireValidProject(p);
      for (final kind in BomReportKind.values) {
        final raw = buildReport(p, p.sheetById('R${kind.index}')!);
        final sheet = p.sheetById('S${kind.index}')!;
        final table = buildReport(p, sheet);
        expect(table.columns, raw.columns.reversed);
        expect(table.rows.map((r) => r.cells), [
          for (final r in raw.rows) r.cells.reversed.toList(),
        ]);
        expect(
          table.rows.map((r) => r.sourceKey),
          raw.rows.map((r) => r.sourceKey),
        );
        expect(PrintedDocument(p).sheet(sheet).reportError, isNull);
      }
    });
  }

  test('a sheet list with commas matches as one filter pattern', () {
    final seed = DemoProject.create(language: 'cs');
    final sheet = _report(
      'R',
      ReportTemplate(filterBy: ReportField.sheets, filter: '01, 02, 03'),
    );
    final p = seed.copyWith(pages: [...seed.pages, sheet]);
    expect(buildReport(p, sheet).rows.single.sourceKey, 'component_relay');
  });

  test('an unpriced group counts its items only in the totals', () {
    for (final (language, label) in [('cs', 'Bez ceny'), ('en', 'No price')]) {
      final seed = DemoProject.create(language: language);
      final sheet = _report(
        'R',
        ReportTemplate(
          columns: const [
            ReportColumn(ReportField.name),
            ReportColumn(ReportField.amount),
          ],
          groupBy: ReportField.amount,
          totals: true,
        ),
        kind: BomReportKind.purchase,
        prices: true,
      );
      final p = seed.copyWith(pages: [...seed.pages, sheet]);
      final rows = buildReport(p, sheet).rows;
      expect(
        rows.first.cells.first,
        Msg.reportGroupValue(
          Msg.purchaseAmount.render(language),
          label,
        ).render(language),
      );
      expect(rows.where((r) => r.kind == ReportRowKind.item), hasLength(3));
      final count = '${Msg.purchaseUnpriced.render(language)} · 3';
      expect(rows.skip(4).map((r) => r.cells.last), [count, count]);
    }
  });

  test('pole lengths stay in their own column across wire numbering', () {
    final seed = feederViews(multi: false);
    final sheet = _report(
      'W',
      ReportTemplate(
        columns: const [
          ReportColumn(ReportField.diagramLength),
          ReportColumn(ReportField.wireNumber),
          ReportColumn(ReportField.to),
        ],
        filterBy: ReportField.diagramLength,
        filter: '?*',
      ),
      kind: BomReportKind.wiring,
    );
    final before = seed.copyWith(pages: [...seed.pages, sheet]);
    final engine = ProjectEngine(before);
    engine.execute([
      WireNumbering(before).preview(prefix: 'K').command,
    ], expectedRevision: before.revision);
    for (final p in [before, engine.project]) {
      final page = p.sheetById(sheet.id)!;
      final table = buildWiringTable(p, BomReportKind.wiring);
      final data = buildReport(p, page);
      expect(data.rows, hasLength(6));
      expect(
        data.rows.map((r) => r.sourceKey),
        table.rows.map((r) => r.sourceKey),
      );
      expect(data.rows.map((r) => r.cells), [
        for (final row in table.rows)
          [
            row.cells.last,
            p.wireNumbers == null ? '' : row.cells[8],
            row.cells[1],
          ],
      ]);
      expect(data.header['totalDiagramLengthMm'], table.totalDiagramLengthMm);
      expect(
        data.header['diagramNote'],
        Msg.reportProjectSummary(table.diagramNote!).render('en'),
      );
      expect(buildReport(p, page, forCsv: true), same(data));
      final printed = PrintedDocument(p).sheet(page);
      expect(printed.reportError, isNull);
      expect(printed.report, same(data));
    }
  });

  test('selected wire number fields survive assignment and undo', () {
    final seed = DemoProject.create(language: 'en');
    final template = ReportTemplate(
      columns: const [
        ReportColumn(ReportField.wireNumber),
        ReportColumn(ReportField.to),
        ReportColumn(ReportField.wireNumberKind),
      ],
      sortBy: ReportField.wireNumber,
    );
    final sheet = _report('W', template, kind: BomReportKind.wiring);
    final project = seed.copyWith(pages: [...seed.pages, sheet]);
    final engine = ProjectEngine(project);
    ReportData read() =>
        buildReport(engine.project, engine.project.sheetById(sheet.id)!);
    final before = read();
    expect(before.rows.map((r) => r.cells.first), ['', '']);
    engine.execute([
      WireNumbering(project)
          .preview(prefix: 'K', fixed: [(wireId: 'wire_coil', number: 'TW09')])
          .command,
    ], expectedRevision: project.revision);
    final after = read();
    expect(after.rows.map((r) => r.cells.first), ['K1', 'TW09']);
    expect(after.rows.last.cells.last, Msg.reportNumberFixed.render('en'));
    expect(after.rows.last.sourceKey, before.rows.first.sourceKey);
    expect(
      PrintedDocument(
        engine.project,
      ).sheet(engine.project.sheetById(sheet.id)!).reportError,
      isNull,
    );
    expect(engine.undo(), isTrue);
    expect(read().rows.map((r) => r.cells), before.rows.map((r) => r.cells));
  });

  test('decimal quantities sort by value with equal groups kept together', () {
    for (final grouped in [false, true]) {
      final template = ReportTemplate(
        groupBy: grouped ? ReportField.quantity : null,
        sortBy: ReportField.quantity,
        descending: true,
      );
      final p = _book(template, language: 'cs').copyWith(
        components: [
          _part('K1', '', const Quantity.millimetres(1250)),
          _part('K2', '', const Quantity.millimetres(1500)),
          _part('K3', '', const Quantity.millimetres(1250)),
        ],
      );
      final data = buildReport(p, p.pages.first);
      expect(data.rows.map((r) => r.sourceKey), [
        if (grouped) '@group:1',
        'K2',
        if (grouped) '@group:2',
        'K1',
        'K3',
      ]);
    }
  });

  test(
    'a hidden group remains visible on every continuation and keeps all details',
    () {
      final t = ReportTemplate(
        groupBy: ReportField.location,
        columns: const [
          ReportColumn(
            ReportField.note,
            header: 'Long heading with several words',
            width: 2,
          ),
          ReportColumn(ReportField.device, width: 35),
        ],
      );
      final p = _book(t).copyWith(
        components: [
          for (var i = 0; i < 80; i++)
            _part(
              'row$i',
              'Board 12',
              const Quantity.pieces(1),
            ).copyWith(note: i == 1 ? 'note ' * 210 : ''),
        ],
      );
      final printed = PrintedDocument(p).sheet(p.pages.first);
      final pages = printed.reportPages;
      expect(pages.length, greaterThan(3));
      final data = printed.report!;
      expect(
        pages
            .expand((p) => p.rowFragments)
            .where((r) => !r.continuesBefore)
            .map((r) => r.sourceKey),
        data.rows.map((r) => r.sourceKey),
      );
      for (final page in pages) {
        final sources = page.texts.map((t) => t.source);
        expect(sources, contains(data.columns.first));
        expect(sources, contains(data.rows.first.cells.first));
      }
      final fragments = pages
          .expand((p) => p.rowFragments)
          .where((r) => r.sourceKey == 'row1');
      expect(fragments.length, greaterThan(1));
      expect(
        fragments.skip(1).map((r) => r.referenceBounds),
        everyElement(isNull),
      );
      expect(
        pages.expand((p) => p.texts).where((t) => t.source == 'note ' * 210),
        hasLength(1),
      );
    },
  );

  test(
    'the filter and totals follow the current snapshot including undo and redo',
    () {
      final seed = _book(_grouped(separate: false));
      final engine = ProjectEngine(seed);
      final page = seed.pages.first;
      final original = buildReport(seed, page);
      final component = seed.componentById('K3')!;
      engine.execute([
        UpdateComponent(component.copyWith(location: 'B3')),
      ], expectedRevision: 0);
      final edited = buildReport(engine.project, page);
      expect(edited.rows.last.cells.first, '2 pcs\n2.755 m');
      expect(original.rows.last.cells.first, contains('unspecified'));
      expect(engine.undo(), isTrue);
      expect(
        buildReport(engine.project, engine.project.pages.first).rows.last.cells,
        original.rows.last.cells,
      );
      expect(engine.redo(), isTrue);
      expect(
        buildReport(engine.project, engine.project.pages.first).rows.last.cells,
        edited.rows.last.cells,
      );
    },
  );

  test(
    'filters use hidden columns and an empty result has no totals or links',
    () {
      final p = _book(
        ReportTemplate(
          filterBy: ReportField.device,
          filter: 'x*, Q?',
          columns: const [ReportColumn(ReportField.note)],
          totals: true,
        ),
      );
      final sheet = PrintedDocument(p).sheet(p.pages.first);
      expect(sheet.report!.rows, isEmpty);
      expect(sheet.report!.deviceColumn, -1);
      expect(sheet.reportPages.single.rowFragments, isEmpty);
      expect(
        sheet.reportPages.single.texts.map((t) => t.text),
        contains(Msg.noItems.render('en')),
      );
    },
  );

  test(
    'amounts are filtered before pack and currency totals, without summing unit prices',
    () {
      final spec = ReportTemplate(
        columns: const [
          ReportColumn(ReportField.name),
          ReportColumn(ReportField.unitPrice),
          ReportColumn(ReportField.amount),
          ReportColumn(ReportField.order),
        ],
        filterBy: ReportField.manufacturer,
        filter: 'Lab',
        totals: true,
      );
      final sheet = _report(
        'R',
        spec,
        kind: BomReportKind.purchase,
        prices: true,
      );
      final p = EcadProject(
        id: 'test',
        name: 'Orders',
        documentLanguage: 'en',
        articles: [
          for (final (id, price, currency) in [
            ('one', '0.50', 'EUR'),
            ('two', '1.75', 'CZK'),
            ('three', '150', 'EUR'),
          ])
            Article(
              id: id,
              name: id,
              manufacturer: id == 'three' ? 'Not selected' : 'Lab',
              partNumber: id,
              unit: QuantityUnit.piece,
              packSize: const Quantity.pieces(4),
              unitPrice: ArticlePrice(amount: price, currency: currency),
            ),
          const Article(
            id: 'four',
            name: 'Four',
            manufacturer: 'Lab',
            unit: QuantityUnit.piece,
          ),
        ],
        components: [
          for (final id in ['one', 'two', 'three', 'four'])
            _part('c$id', '', const Quantity.pieces(5), article: id),
        ],
        pages: [sheet],
      );
      final data = buildReport(p, sheet);
      expect(data.rows, hasLength(4));
      final total = data.rows.last.cells;
      expect(total[1], '');
      expect(
        total[2].split('\n'),
        unorderedEquals(['4.00 EUR', '14.00 CZK', 'Rows without a price · 1']),
      );
      expect(total[3], '21 pcs');
      final saved = SheetTemplates.capture(p, sheet, 'Orders').sheet.report!;
      expect(saved.showPrices, isFalse);
      expect(saved.visibleColumns(p).map((c) => c.field), [
        ReportField.name,
        ReportField.order,
      ]);
      expect(saved.template!.error(saved), isNull);
      final priced = saved.copyWith(showPrices: true);
      expect(priced.visibleColumns(p).map((c) => c.field), [
        ReportField.name,
        ReportField.order,
        ReportField.unitPrice,
        ReportField.currency,
        ReportField.amount,
      ]);
      expect(priced.template!.error(priced), isNull);
    },
  );

  test(
    'invalid templates reject the entire edit, including stale revisions',
    () {
      final initial = _book(_grouped());
      final engine = ProjectEngine(initial);
      final page = initial.pages.first;
      for (final invalid in [
        ReportTemplate(columns: const []),
        ReportTemplate(
          columns: const [
            ReportColumn(ReportField.note),
            ReportColumn(ReportField.note),
          ],
        ),
        ReportTemplate(columns: const [ReportColumn(ReportField.amount)]),
        ReportTemplate(
          columns: const [ReportColumn(ReportField.article, width: 101)],
        ),
        ReportTemplate(filterBy: ReportField.note),
        ReportTemplate(groupBy: ReportField.crossSection),
        ReportTemplate(pagePerGroup: true),
        ReportTemplate(descending: true),
      ]) {
        final edit = UpdateSheet(
          page.copyWith(report: page.report!.copyWith(template: invalid)),
        );
        expect(
          () => engine.execute([edit], expectedRevision: 0),
          throwsA(isA<EcadException>()),
        );
        expect(engine.canUndo, isFalse);
        expect(engine.project, same(initial));
      }
      expect(
        () => engine.execute([UpdateSheet(page)], expectedRevision: 42),
        failsWith('stale_revision'),
      );
    },
  );

  test(
    'an issued report protects visible data and ignores unrelated hidden notes',
    () {
      final p = _book(_grouped());
      final first = p.pages.first.copyWith(locked: true);
      final locked = p.copyWith(pages: [first]);
      final engine = ProjectEngine(locked);
      final part = p.components.first;
      engine.execute([
        UpdateComponent(part.copyWith(note: 'not printed')),
      ], expectedRevision: 0);
      expect(
        () => engine.execute([
          UpdateComponent(part.copyWith(description: 'New')),
        ], expectedRevision: 1),
        failsWith('locked_sheet'),
      );
      expect(
        () => engine.execute([
          UpdateSheet(
            first.copyWith(
              report: first.report!.copyWith(
                template: _grouped(separate: false),
              ),
            ),
          ),
        ], expectedRevision: 1),
        failsWith('locked_sheet'),
      );
      expect(engine.undoHistory, hasLength(1));
    },
  );

  test(
    'the stored sheet template round-trips and participates in content comparison',
    () {
      final p = _book(_grouped());
      final sheet = p.pages.first;
      final different = sheet.copyWith(
        report: sheet.report!.copyWith(template: _grouped(separate: false)),
      );
      expect(different.sameContent(sheet), isFalse);
      expect(
        p.sameContent(p.copyWith(pages: [different, ...p.pages.skip(1)])),
        isFalse,
      );
      final captured = SheetTemplates.capture(p, sheet, 'Grouped');
      final withTemplate = p.copyWith(sheetTemplates: [captured]);
      final loaded = EcadProject.fromJson(jsonDecode(jsonEncode(withTemplate)));
      expect(loaded.sameContent(withTemplate), isTrue);
      expect(
        loaded.sheetTemplates.single.sheet.report!.template!.toJson(),
        _grouped().toJson(),
      );
      final original = jsonEncode(p);
      expect(
        () => BomTableSpec.fromJson({
          'kind': 'components',
          'template': {'sortBy': 'mystery'},
        }),
        throwsA(isA<EcadException>()),
      );
      expect(jsonEncode(p), original);
    },
  );
}
