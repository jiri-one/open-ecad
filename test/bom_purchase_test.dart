// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/sheet_settings.dart';

EcadProject _project(String language) => EcadProject(
  id: 'test',
  name: 'Test',
  documentLanguage: language,
  articles: [
    Article(
      id: 'lead',
      name: 'Cable',
      manufacturer: 'Lab',
      partNumber: 'A17',
      unit: QuantityUnit.metre,
      packSize: const Quantity.millimetres(1250),
      unitPrice: ArticlePrice(amount: '0.125', currency: 'CZK'),
    ),
    Article(
      id: 'unit',
      name: 'Control',
      partNumber: 'U1',
      unit: QuantityUnit.piece,
      unitPrice: ArticlePrice(amount: '9.25', currency: 'EUR'),
      composition: ArticleComposition(
        parts: const [
          ArticlePart(
            articleId: 'clip',
            role: ArticlePartRole.requiredAccessory,
            count: 4,
          ),
        ],
      ),
    ),
    const Article(
      id: 'clip',
      name: 'Clip',
      partNumber: 'R3',
      unit: QuantityUnit.piece,
    ),
  ],
  components: const [
    Component(
      id: 'a',
      articleId: 'lead',
      kind: ComponentKind.material,
      quantity: Quantity.millimetres(2120),
    ),
    Component(id: 'b', articleId: 'unit', designation: '-B1'),
  ],
  pages: [
    for (final (i, kind)
        in [
          BomReportKind.articles,
          BomReportKind.purchase,
          BomReportKind.breakdown,
          BomReportKind.purchase,
        ].indexed)
      Sheet(
        id: 's$i',
        name: 'Summary',
        number: 'R$i',
        type: SheetType.billOfMaterials,
        paperSizeMm: SizeMm.a4Landscape,
        report: BomTableSpec(kind: kind, showPrices: i == 3),
      ),
  ],
);

Iterable<String> _svgLabels(String svg) =>
    RegExp(r'<text [^>]+>(.*?)</text>').allMatches(svg).map((m) => m[1]!);

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The browser test runner lacks the font manifest needed for PDF export.
  if (!kIsWeb) setUpAll(ExportFonts.load);

  for (final (margin, fits) in [(96.0, true), (111.0, false)]) {
    testWidgets(
      'priced purchase checks the A4 frame with $margin mm margins before saving',
      (tester) async {
        final p = _project('cs');
        final frame = FrameTemplate(
          id: 'narrow',
          name: 'Frame',
          titleBlock: FrameTitleBlock(widthMm: 30, heightMm: 15),
          marginsMm: FrameMargins(left: margin, right: margin),
          contentPaddingMm: 0,
        );
        final source = p.copyWith(
          defaultFrame: const FrameChoice.none(),
          frameTemplates: [frame],
          pages: [
            p.pages[1].copyWith(
              frame: const FrameChoice.template(
                'narrow',
                titleBlock: false,
                zones: false,
              ),
            ),
          ],
        );
        layoutDocument(source).requireExportable();
        final app = EditorController(
          initialProject: source,
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder:
                    (context) => TextButton(
                      onPressed: () => editSheetSettings(context, app),
                      child: const Text('Sheet'),
                    ),
              ),
            ),
          ),
        );
        await _tap(tester, find.text('Sheet'));
        await _tap(tester, find.text(l10n.showPurchasePrices));
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
        if (!fits) {
          expect(app.project, same(source));
          expect(app.undoHistory, isEmpty);
          expect(find.text(l10n.theUsableFrameAreaIsTooSmall), findsOneWidget);
          await _tap(tester, find.text(l10n.cancel));
          return;
        }
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.sheet.report!.showPrices, isTrue);
        layoutDocument(app.project).requireExportable();
        final exporter = ProjectExportService();
        expect(
          exporter.csv(app.project, sheetId: app.sheet.id),
          contains('0.3125'),
        );
        final labels = _svgLabels(exporter.svg(app.project)).join();
        expect('CZK0,3125'.allMatches(labels), hasLength(2));
        if (!kIsWeb) {
          final bytes = await tester.runAsync(() => exporter.pdf(app.project));
          expect(bytes, isNotEmpty);
        }
      },
    );
  }

  for (final language in ['cs', 'en']) {
    test(
      'purchase CSV, SVG, print layout and assembly rows in $language',
      () async {
        final p = _project(language);
        final exporter = ProjectExportService();
        final strings = translations(language);
        for (final page in p.pages) {
          final csv = exporter.csv(p, sheetId: page.id);
          final translated = p.copyWith(
            documentLanguage: language == 'cs' ? 'en' : 'cs',
          );
          expect(
            csv.split('\r\n').skip(1),
            exporter.csv(translated, sheetId: page.id).split('\r\n').skip(1),
          );
          final svg = exporter.svg(p, sheetId: page.id);
          final texts = layoutReport(
            p,
            page,
          ).pages.expand((pg) => pg.texts).map((t) => t.text);
          if (page.report!.showPrices) {
            expect(
              csv,
              contains('"2.12","1.25","2","2.5","0.38","0.125","CZK","0.3125"'),
            );
            expect(csv, contains('"EUR","9.25"'));
            final amount = language == 'cs' ? '0,3125' : '0.3125';
            expect(svg, contains('>$amount</text>'));
            expect(texts, contains(strings.purchaseReport));
            expect(texts.where((t) => t == 'EUR'), hasLength(2));
            expect(texts.where((t) => t == amount), hasLength(2));
          } else {
            for (final text in [csv, _svgLabels(svg).join(), texts.join(' ')]) {
              expect(text, isNot(contains('CZK')));
              expect(text, isNot(contains('EUR')));
              expect(text, isNot(contains('0.3125')));
              expect(text, isNot(contains('0,3125')));
            }
          }
          if (page.report!.kind == BomReportKind.breakdown) {
            expect(csv, contains('"R3","Clip","requiredAccessory","4"'));
            expect(texts, contains(strings.partsBreakdown));
            expect(svg, contains('>Clip</text>'));
          } else {
            expect(csv, isNot(contains('"R3"')));
          }
        }
        if (!kIsWeb) expect(await exporter.pdf(p), isNotEmpty);
        final shuffled = p.copyWith(
          components: p.components.reversed.toList(),
          articles: p.articles.reversed.toList(),
        );
        for (final page in p.pages) {
          expect(
            exporter.csv(shuffled, sheetId: page.id),
            exporter.csv(p, sheetId: page.id),
          );
        }
      },
    );

    testWidgets(
      'price entry and report visibility are distinct edits in $language',
      (tester) async {
        final old = Languages.current;
        Languages.current = language;
        addTearDown(() => Languages.current = old);
        final app = EditorController(
          initialProject: _project(language),
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder:
                    (context) => Column(
                      children: [
                        TextButton(
                          onPressed:
                              () => editArticle(
                                context,
                                app,
                                article: app.project.articles.first,
                              ),
                          child: const Text('Item'),
                        ),
                        TextButton(
                          onPressed: () => editSheetSettings(context, app),
                          child: const Text('Sheet'),
                        ),
                      ],
                    ),
              ),
            ),
          ),
        );
        final save = find.widgetWithText(FilledButton, l10n.save);
        final price = find.widgetWithText(
          TextField,
          l10n.articleUnitPrice(unitLabel(QuantityUnit.metre)),
        );
        final currency = find.widgetWithText(TextField, l10n.articleCurrency);
        Future<void> enter(Finder field, String value) async {
          await tester.ensureVisible(field);
          await tester.enterText(field, value);
          await tester.pumpAndSettle();
        }

        editArticle(
          tester.element(find.text('Item')),
          app,
          article: app.project.articles.last,
        );
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(
            TextField,
            language == 'cs' ? 'Cena za kus' : 'Price per piece',
          ),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(
            TextField,
            language == 'cs' ? 'Velikost balení (ks)' : 'Pack size (pcs)',
          ),
          findsOneWidget,
        );
        await _tap(tester, find.widgetWithText(TextButton, l10n.cancel));
        await _tap(tester, find.text('Item'));
        expect(
          tester.widget<TextField>(price).controller!.text,
          language == 'cs' ? '0,125' : '0.125',
        );
        await enter(price, language == 'cs' ? '2,45' : '2.45');
        await enter(currency, '');
        await _tap(tester, save);
        expect(
          find.text(Msg.invalidArticlePrice.render(language)),
          findsOneWidget,
        );
        expect(app.undoHistory, isEmpty);
        await enter(currency, 'czk');
        await _tap(tester, save);
        expect(app.project.articles.first.unitPrice!.amount, '2.45');
        expect(app.project.articles.first.unitPrice!.currency, 'CZK');
        expect(
          app.bom.purchase.lines
              .firstWhere((l) => l.row.articleId == 'lead')
              .knownCost,
          '6.125',
        );
        await _tap(tester, find.text('Sheet'));
        await _tap(tester, find.byType(DropdownButtonFormField<BomReportKind>));
        await _tap(tester, find.text(l10n.purchaseReport).last);
        expect(
          tester
              .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, l10n.showPurchasePrices),
              )
              .value,
          isFalse,
        );
        await _tap(tester, find.text(l10n.showPurchasePrices));
        await _tap(tester, save);
        expect(app.sheet.report!.kind, BomReportKind.purchase);
        expect(app.sheet.report!.showPrices, isTrue);
        expect(app.undoHistory, hasLength(2));
        await _tap(tester, find.text('Sheet'));
        await _tap(tester, find.byType(DropdownButtonFormField<BomReportKind>));
        await _tap(tester, find.text(l10n.partsBreakdown).last);
        await _tap(tester, save);
        expect(app.sheet.report!.kind, BomReportKind.breakdown);
        expect(app.sheet.report!.showPrices, isFalse);
        app.undo();
        expect(app.sheet.report!.showPrices, isTrue);
        await _tap(tester, find.text('Item'));
        await enter(price, '');
        await enter(currency, '');
        await _tap(tester, save);
        expect(app.project.articles.first.unitPrice, isNull);
        expect(app.bom.purchase.unpricedRows, 1);
      },
    );
  }

  test(
    'clipboard and sheet templates omit pricing and keep destination prices',
    () {
      final demo = DemoProject.create();
      EcadProject priced(String amount) => demo.copyWith(
        articles: [
          demo.articles.first.copyWith(
            unitPrice: ArticlePrice(amount: amount, currency: 'CZK'),
          ),
          ...demo.articles.skip(1),
        ],
      );
      final source = priced('512.75');
      final fragment = SchematicFragment.capture(
        project: source,
        sheet: source.pages.first,
        selectedIds: {'dev_coil'},
        sessionId: 's',
        instanceId: 'i',
        generation: 1,
      );
      final raw = fragment.encode();
      final template = SheetTemplates.capture(
        source,
        source.pages.first,
        'Template',
      );
      for (final text in [raw, jsonEncode(template)]) {
        expect(text, isNot(contains('unitPrice')));
        expect(text, isNot(contains('512.75')));
      }
      final injected = raw.replaceFirst(
        '"articles":[{',
        '"articles":[{"unitPrice":{"amount":"512.75","currency":"CZK"},',
      );
      expect(
        () => SchematicFragment.decode(injected),
        throwsA(isA<FormatException>()),
      );
      final target = priced('93');
      final copy = SchematicFragment.decode(
        raw,
      ).prepareCopy(target, target.pages.first, sameDocument: false);
      expect(copy.dependencies.whereType<AddArticle>(), isEmpty);
      expect(copy.preview.articles.single.unitPrice!.amount, '93.00');
    },
  );
}
