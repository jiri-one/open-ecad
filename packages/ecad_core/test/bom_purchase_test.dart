// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart' show terminalProject;

Article _item(
  String id, {
  QuantityUnit unit = QuantityUnit.piece,
  int? pack,
  String? price,
  String currency = 'CZK',
  List<ArticlePart> parts = const [],
}) => Article(
  id: id,
  name: 'Test $id',
  manufacturer: 'Lab',
  partNumber: 'CODE-1',
  unit: unit,
  packSize: pack == null ? null : Quantity(unit: unit, baseUnits: pack),
  unitPrice:
      price == null ? null : ArticlePrice(amount: price, currency: currency),
  composition: ArticleComposition(parts: parts),
);

Component _use(
  String id,
  String? article,
  int? count, {
  QuantityUnit unit = QuantityUnit.piece,
  ComponentUsage usage = ComponentUsage.installed,
  Procurement procurement = const Procurement(),
}) => Component(
  id: id,
  kind: ComponentKind.material,
  articleId: article,
  quantity: Quantity(unit: unit, baseUnits: count),
  usage: usage,
  procurement: procurement,
);

Sheet _report(BomReportKind kind, {bool showPrices = false}) => Sheet(
  id: kind.name,
  name: kind.name,
  number: 'R${kind.index}',
  type: SheetType.billOfMaterials,
  report: BomTableSpec(kind: kind, showPrices: showPrices),
);

EcadProject _project(List<Article> articles, List<Component> components) =>
    EcadProject(
      id: 'test',
      name: 'BOM',
      documentLanguage: 'en',
      articles: articles,
      components: components,
      pages: [
        _report(BomReportKind.purchase, showPrices: true),
        _report(BomReportKind.breakdown),
        _report(BomReportKind.articles),
        _report(BomReportKind.components),
      ],
    );

const metre = QuantityUnit.metre;
const stock = Procurement(source: ProcurementSource.available);
const member = ArticlePartRole.assemblyMember;
const accessory = ArticlePartRole.requiredAccessory;

void main() {
  test(
    'one physical owner across functions, a reference and mounting views',
    () {
      final demo = DemoProject.create();
      final cabinet = demo.pages.singleWhere((s) => s.mountingView != null);
      final project = demo.copyWith(
        pages: [...demo.pages, cabinet.copyWith(id: 'more', number: 'M02')],
        components: [
          ...demo.components,
          const Component(id: 'aux', designation: '-X7', auxiliaryOnly: true),
        ],
      );
      final bom = buildBom(project);
      final relay = bom.components.singleWhere(
        (r) => r.component.id == 'component_relay',
      );
      expect(relay.occurrences, hasLength(3));
      expect(relay.mountingSheetIds, [cabinet.id, 'more']);
      final rows = bom.purchase.lines.map((l) => l.row);
      final physical = rows.singleWhere((r) => r.articleId == 'article_relay');
      expect(physical.componentIds, ['component_relay']);
      expect(physical.orderBaseUnits, 1);
      expect(rows.singleWhere((r) => r.article == null).componentIds, [
        'material_unknown',
      ]);
      expect(rows.expand((r) => r.componentIds), isNot(contains('aux')));
      final mountedOnly = project.copyWith(
        pages: [cabinet, _report(BomReportKind.purchase)],
        continuationLinks: const [],
      );
      expect(
        buildBom(mountedOnly).purchase.lines
            .firstWhere((l) => l.row.articleId == 'article_relay')
            .row
            .orderBaseUnits,
        1,
      );
    },
  );

  test(
    'a terminal shown later still counts once and loose spares stay literal',
    () {
      final strip = terminalProject(const {
        'one': Vec2(200, 200),
        'two': Vec2(300, 200),
      });
      final demo = DemoProject.create();
      final layout = demo.mountingLayouts.single;
      final view = demo.pages.singleWhere((s) => s.mountingView != null);
      final p = strip.copyWith(
        articles: [
          _item(
            'terminal',
            pack: 5,
          ).copyWith(dimensionsMm: const DimensionsMm(width: 6, height: 40)),
        ],
        components: [
          for (final c in strip.components) c.copyWith(articleId: 'terminal'),
          _use('loose', 'terminal', 2, usage: ComponentUsage.spare),
        ],
        mountingLayouts: [
          layout.copyWith(
            placements: [
              for (final (i, c) in strip.components.indexed)
                MountingPlacement(
                  id: 'placement_$i',
                  componentId: c.id,
                  centerMm: Vec2(65.0 + 6 * i, 55),
                ),
            ],
          ),
        ],
        pages: [
          strip.pages.single,
          view,
          view.copyWith(id: 'another', number: 'M02'),
        ],
      );
      final before = p.copyWith(
        pages: [
          strip.pages.single.copyWith(
            devices: [strip.pages.single.devices.first],
          ),
          ...p.pages.skip(1),
        ],
      );
      for (final project in [
        before,
        p,
        EcadProject.fromJson(jsonDecode(jsonEncode(p))),
      ]) {
        final row = buildBom(project).articles.single;
        expect(row.installed.knownBaseUnits, 2);
        expect(row.spare.knownBaseUnits, 2);
        expect(row.toPurchase.knownBaseUnits, 4);
        expect(row.orderBaseUnits, 5);
        expect(row.surplusBaseUnits, 1);
      }
    },
  );

  test(
    'missing assignments stay distinct and broken references fail validation',
    () {
      final p = _project([], [_use('first', null, 2), _use('second', null, 3)]);
      final rows = buildReport(p, p.pages.first).rows;
      expect(rows.map((r) => r.sourceKey), [
        'component:first',
        'component:second',
        'unpriced',
      ]);
      expect(rows.first.cells[2], 'first');
      expect(rows[1].cells[2], 'second');
      expect(rows.first.cells[7], '2');
      expect(rows[1].cells[7], '3');
      expect(rows.last.cells[4], '2');
      expect(
        () => buildBom(_project([], [_use('first', 'gone', 1)])),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'missing_article'),
        ),
      );
    },
  );

  test(
    'order only after pooling actual purchases, independent of source and usage totals',
    () {
      for (final (need, packs, extra) in [
        (1999, 1, 1),
        (2000, 1, 0),
        (2001, 2, 1999),
      ]) {
        final p = _project(
          [
            _item('rail', unit: metre, pack: 2000, price: '1.25'),
            _item('stock', pack: 9, price: '98'),
          ],
          [
            _use('installed', 'rail', 1137, unit: metre),
            _use(
              'spare',
              'rail',
              need - 1137,
              unit: metre,
              usage: ComponentUsage.spare,
            ),
            _use('shelf', 'rail', null, unit: metre, procurement: stock),
            _use(
              'withKit',
              'rail',
              800,
              unit: metre,
              procurement: const Procurement(
                source: ProcurementSource.included,
                includedInComponentId: 'other',
              ),
            ),
            _use('other', 'stock', 1, procurement: stock),
          ],
        );
        final bom = buildBom(p);
        final order = bom.purchase.lines.single;
        expect(order.row.purchaseComponentIds, ['installed', 'spare']);
        expect(order.row.toPurchase.knownBaseUnits, need);
        expect(order.row.spare.knownBaseUnits, need - 1137);
        expect(order.row.included.knownBaseUnits, 800);
        expect(order.row.available.unknownComponentIds, {'shelf'});
        expect(order.row.requiredTotal.knownBaseUnits, need + 800);
        expect(order.row.packsToPurchase, packs);
        expect(order.row.orderBaseUnits, packs * 2000);
        expect(order.row.surplusBaseUnits, extra);
        expect(order.knownCost, packs == 1 ? '2.50' : '5.00');
        final kept = bom.articles.singleWhere((r) => r.articleId == 'stock');
        expect(kept.packsToPurchase, 0);
        expect(kept.surplusBaseUnits, 0);
        expect(buildReport(p, p.pages.first).rows.first.componentIds, [
          'installed',
          'spare',
        ]);
      }
    },
  );

  test(
    'unknown length preserves the known demand but leaves the order open',
    () {
      final p = _project(
        [
          _item('lead', unit: metre, pack: 750, price: '9.99'),
          _item('fuse', price: '0.15'),
          _item('other', price: '1', currency: 'EUR'),
        ],
        [
          _use('measured', 'lead', 1251, unit: metre),
          _use('pending', 'lead', null, unit: metre),
          _use('one', 'fuse', 3),
          _use('unknown', 'other', null),
        ],
      );
      final bom = buildBom(p);
      final line = bom.purchase.lines.singleWhere(
        (l) => l.row.articleId == 'lead',
      );
      expect(line.row.toPurchase.unknownComponentIds, {'pending'});
      expect(line.row.toPurchase.knownBaseUnits, 1251);
      expect(line.row.packsToPurchase, isNull);
      expect(line.row.orderBaseUnits, isNull);
      expect(line.row.surplusBaseUnits, isNull);
      expect(line.knownCost, '14.985');
      expect(bom.purchase.totals, [
        (currency: 'CZK', knownAmount: '15.435', incomplete: true),
        (currency: 'EUR', knownAmount: null, incomplete: true),
      ]);
      final csv = buildReport(p, p.pages.first, forCsv: true);
      expect(
        csv.rows
            .singleWhere((r) => r.sourceKey == line.row.rowKey)
            .cells
            .sublist(4),
        ['1.251 + ?', '0.75', '', '', '', '9.99', 'CZK', '14.985 + ?'],
      );
      expect(
        csv.rows.singleWhere((r) => r.sourceKey == 'currency:CZK').cells.last,
        '15.435 + ?',
      );
      expect(
        csv.rows.singleWhere((r) => r.sourceKey == 'currency:EUR').cells.last,
        '?',
      );
      final resolved = p.copyWith(
        components: [
          for (final c in p.components)
            switch (c.id) {
              'pending' => c.copyWith(
                quantity: const Quantity.millimetres(249),
              ),
              'unknown' => c.copyWith(quantity: const Quantity.pieces(1)),
              _ => c,
            },
        ],
      );
      final complete = buildBom(resolved).purchase;
      expect(complete.totals, [
        (currency: 'CZK', knownAmount: '15.435', incomplete: false),
        (currency: 'EUR', knownAmount: '1.00', incomplete: false),
      ]);
      expect(
        complete.lines
            .singleWhere((l) => l.row.articleId == 'lead')
            .row
            .packsToPurchase,
        2,
      );
    },
  );

  test(
    'equal order codes keep separate IDs, currencies, zero and missing prices',
    () {
      final p = _project(
        [
          _item('micro', unit: metre, price: '0.000001'),
          _item('same', price: '0.1'),
          _item('other', price: '1.20', currency: 'EUR'),
          _item('free', price: '0', currency: 'USD'),
          _item('pending'),
        ],
        [
          _use('a', 'micro', 1, unit: metre),
          _use('b', 'same', 3),
          _use('c', 'other', 2),
          _use('d', 'free', 47),
          _use('e', 'pending', 9),
        ],
      );
      final purchase = buildBom(p).purchase;
      expect(purchase.lines, hasLength(5));
      expect(purchase.unpricedRows, 1);
      expect(purchase.totals, [
        (currency: 'CZK', knownAmount: '0.300000001', incomplete: false),
        (currency: 'EUR', knownAmount: '2.40', incomplete: false),
        (currency: 'USD', knownAmount: '0.00', incomplete: false),
      ]);
      final report = buildReport(p, p.pages.first);
      expect(report.rows.last.sourceKey, 'unpriced');
      expect(report.rows.last.cells[4], '1');
      expect(
        report.rows.singleWhere((r) => r.sourceKey == 'currency:USD').cells[2],
        Msg.purchaseSubtotal.render('en'),
      );
      for (final row in report.rows) {
        expect(row.cells, hasLength(report.columns.length));
      }
    },
  );

  test('renaming a heading retains currency and unpriced rows', () {
    final p = _project(
      [
        _item('lead', price: '2'),
        _item('fuse', price: '1'),
        _item('other', price: '3', currency: 'EUR'),
        _item('pending'),
      ],
      [
        _use('a', 'lead', 3),
        _use('b', 'fuse', 1),
        _use('c', 'other', null),
        _use('d', 'pending', 2),
      ],
    );
    final sheet = p.pages.first;
    final before = buildReport(p, sheet);
    ReportData edited({String filter = ''}) {
      final spec = sheet.report!;
      final template = ReportTemplate(
        columns: [
          for (final field in spec.availableFields.keys)
            ReportColumn(
              field,
              header: field == ReportField.manufacturer ? 'Brand' : '',
            ),
        ],
        filterBy: filter.isEmpty ? null : ReportField.name,
        filter: filter,
      );
      final next = sheet.copyWith(report: spec.copyWith(template: template));
      return buildReport(p.copyWith(pages: [next]), next);
    }

    final after = edited();
    expect(after.columns.first, 'Brand');
    expect(
      after.rows.map((r) => r.toJson()),
      before.rows.map((r) => r.toJson()),
    );
    final filtered = edited(filter: 'Test lead');
    expect(filtered.rows, hasLength(2));
    expect(filtered.rows.last.sourceKey, 'currency:CZK');
    expect(filtered.rows.last.cells.last, '6.00');
    expect(filtered.rows.last.cells[2], Msg.purchaseTotal.render('en'));
  });

  test('only documented quantities of supplied modules share their parts', () {
    final p = _project(
      [
        _item(
          'frame',
          parts: const [ArticlePart(articleId: 'unit', role: member, count: 2)],
        ),
        _item(
          'unit',
          parts: const [ArticlePart(articleId: 'clip', role: member, count: 3)],
        ),
        _item('clip'),
      ],
      [
        _use('owner', 'frame', 2),
        for (final id in ['left', 'right'])
          _use(
            id,
            'unit',
            3,
            procurement: const Procurement(
              source: ProcurementSource.included,
              includedInComponentId: 'owner',
            ),
          ),
      ],
    );
    expect(
      {
        for (final r in buildBom(p).breakdown)
          r.article.id: r.knownPieces.toInt(),
      },
      {'unit': 4, 'clip': 18},
    );
  });

  test(
    'shared subassemblies expand once per owner, retaining roles and unknowns',
    () {
      final p = _project(
        [
          _item(
            'module',
            parts: const [
              ArticlePart(articleId: 'kit', role: member, count: 2),
              ArticlePart(articleId: 'clip', role: member, count: 5),
            ],
          ),
          _item(
            'kit',
            parts: const [
              ArticlePart(articleId: 'clip', role: accessory, count: 3),
            ],
          ),
          _item('clip', price: '100'),
        ],
        [
          _use('owner', 'module', 4),
          _use('additional', 'kit', 1, procurement: stock),
          _use('unspecified', 'kit', null),
          _use('standalone', 'clip', 2),
        ],
      );
      final bom = buildBom(p);
      expect(
        bom.breakdown.map(
          (r) => (r.article.id, r.role, r.knownPieces.toString(), r.incomplete),
        ),
        [
          ('clip', accessory, '27', true),
          ('clip', member, '20', false),
          ('kit', member, '8', false),
        ],
      );
      expect(
        bom.purchase.lines
            .singleWhere((l) => l.row.articleId == 'clip')
            .knownCost,
        '200.00',
      );
      expect(
        buildReport(p, p.pages[1], forCsv: true).rows.first.cells.last,
        '27 + ?',
      );
      final reversed = p.copyWith(
        articles: p.articles.reversed.toList(),
        components: p.components.reversed.toList(),
      );
      for (final page in p.pages) {
        for (final csv in [false, true]) {
          List<Object> snapshot(EcadProject project) => [
            for (final r in buildReport(project, page, forCsv: csv).rows)
              [r.sourceKey, r.componentIds, r.cells],
          ];
          expect(snapshot(reversed), snapshot(p));
        }
      }
    },
  );

  test(
    'currency and project part totals exceed the exact integer range of a double',
    () {
      final p = _project(
        [
          _item(
            'case',
            parts: const [
              ArticlePart(articleId: 'clip', role: member, count: 100001),
            ],
          ),
          _item('clip', price: '999999999999.999999'),
        ],
        [
          _use('a', 'case', 50000000000),
          _use('b', 'case', 50000000001),
          _use('c', 'clip', 100000000000),
        ],
      );
      final bom = buildBom(p);
      expect(bom.breakdown.single.knownPieces.toString(), '10000100000100001');
      expect(
        bom.purchase.totals.single.knownAmount,
        '99999999999999999900000.00',
      );
    },
  );

  test(
    'project prototypes and instances omit prices including embedded sheets',
    () {
      final p = _project(
        [_item('pin', pack: 4, price: '53.75')],
        [_use('used', 'pin', 1)],
      );
      final embedded = SheetTemplate(
        p.copyWith(id: 'nested', pages: [p.pages.first]),
      );
      final source = p.copyWith(sheetTemplates: [embedded]);
      final saved = ProjectTemplates.capture(source, 'Prototype');
      final reopened = EcadProject.fromJson(jsonDecode(jsonEncode(saved)));
      for (final result in [
        saved,
        reopened,
        ProjectTemplates.instantiate(reopened, 'New'),
        ProjectTemplates.instantiate(source, 'From supplied prototype'),
      ]) {
        expect(jsonEncode(result), isNot(contains('unitPrice')));
        expect(jsonEncode(result), isNot(contains('showPrices')));
        expect(result.articles.single.packSize!.baseUnits, 4);
        expect(result.pages.first.report!.kind, BomReportKind.purchase);
        expect(
          buildReport(result, result.pages.first).rows.single.cells,
          hasLength(9),
        );
        expect(
          result.sheetTemplates.single.content.articles.single.unitPrice,
          isNull,
        );
      }
      expect(source.articles.single.unitPrice!.amount, '53.75');
      expect(source.pages.first.report!.showPrices, isTrue);
      expect(embedded.sheet.report!.showPrices, isTrue);
    },
  );

  test(
    'only an immutable project snapshot shares projections and report rows',
    () {
      final p = _project([_item('pin', price: '2')], [_use('used', 'pin', 2)]);
      final original = p.pages.first;
      final project = p.copyWith(
        pages: [
          ...p.pages,
          original.copyWith(
            id: 'second',
            number: 'S2',
            report: original.report!.copyWith(
              title: 'Other',
              note: 'Local note',
            ),
          ),
          original.copyWith(
            id: 'hidden',
            number: 'S3',
            report: original.report!.copyWith(showPrices: false),
          ),
        ],
      );
      final bom = buildBom(project);
      expect(buildBom(project), same(bom));
      final first = buildReport(project, original);
      final other = project.sheetById('second')!;
      final second = buildReport(project, other);
      expect(second.rows, same(first.rows));
      expect(second.spec.title, 'Other');
      expect(second.spec.note, 'Local note');
      expect(second.sheetId, other.id);
      expect(second.rows.first.cells.last, '4.00');
      final csv = buildReport(project, original, forCsv: true);
      expect(csv.rows, isNot(same(first.rows)));
      expect(buildReport(project, other, forCsv: true).rows, same(csv.rows));
      final hidden = buildReport(project, project.pages.last);
      expect(hidden.rows.single.cells, hasLength(9));
      final edited = project.copyWith(articles: [_item('pin', price: '3')]);
      expect(edited.revision, project.revision);
      expect(buildBom(edited), isNot(same(bom)));
      expect(buildReport(edited, other).rows.first.cells.last, '6.00');
      expect(buildReport(project, other).rows.first.cells.last, '4.00');
    },
  );

  test('a price or visibility change alone survives history and JSON', () {
    final original = _project([_item('pin')], [_use('pin1', 'pin', 1)]);
    final engine = ProjectEngine(original);
    engine.execute([
      UpdateArticle(
        original.articles.single.copyWith(
          unitPrice: ArticlePrice(amount: '00008.0001', currency: 'EUR'),
        ),
      ),
    ]);
    final priced = engine.project;
    expect(priced.sameContent(original), isFalse);
    expect(buildBom(priced).purchase.lines.single.knownCost, '8.0001');
    final sheet = priced.pages.first;
    engine.execute([
      UpdateSheet(
        sheet.copyWith(report: sheet.report!.copyWith(showPrices: false)),
      ),
    ]);
    final hidden = engine.project;
    expect(priced.sameContent(hidden), isFalse);
    expect(buildReport(hidden, hidden.pages.first).columns, hasLength(9));
    for (final p in [priced, hidden]) {
      final read = EcadProject.fromJson(jsonDecode(jsonEncode(p)));
      expect(read.sameContent(p), isTrue);
      expect(buildBom(read).purchase.lines.single.knownCost, '8.0001');
    }
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(priced), isTrue);
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(original), isTrue);
    expect(engine.redo(), isTrue);
    expect(engine.project.sameContent(priced), isTrue);
    final template = SheetTemplates.capture(priced, sheet, 'Purchase');
    expect(template.sheet.report!.showPrices, isFalse);
  });

  test(
    'only purchase reports may display prices, malformed prices never load',
    () {
      for (final amount in [
        '',
        '-0.01',
        '1e2',
        '1.2.3',
        '1.0000001',
        '1000000000000',
        'NaN',
      ]) {
        expect(
          () => ArticlePrice(amount: amount, currency: 'CZK'),
          throwsA(isA<EcadException>()),
        );
      }
      for (final currency in ['', 'US', 'CZ22', 'eur']) {
        expect(
          () => ArticlePrice(amount: '0', currency: currency),
          throwsA(isA<EcadException>()),
        );
      }
      expect(
        () => Article.fromJson({
          ..._item('base').toJson(),
          'unitPrice': {'amount': 5, 'currency': 'EUR'},
        }),
        throwsA(isA<EcadException>()),
      );
      final p = _project([], []);
      final invalid = p.copyWith(
        pages: [_report(BomReportKind.articles, showPrices: true)],
      );
      expect(
        () => buildBom(invalid),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'invalid_report'),
        ),
      );
    },
  );
}
