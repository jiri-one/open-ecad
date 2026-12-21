// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/inventory.dart';

import 'tooltip_finder.dart';

Future<EditorController> _show(
  WidgetTester tester,
  String language, {
  List<Article> extra = const [],
}) async {
  final before = Languages.current;
  Languages.current = language;
  addTearDown(() => Languages.current = before);
  final wire = Article(
    id: 'wire',
    name: 'Vodič',
    partNumber: 'XY-2',
    manufacturer: 'Lab',
    unit: QuantityUnit.metre,
    packSize: const Quantity.millimetres(1250),
    attachments: ArticleAttachments([
      SheetDocument('sheet.txt', Uint8List.fromList([42])),
    ]),
  );
  final app = EditorController(
    initialProject: EcadProject(
      id: 'project',
      name: 'Synthetic',
      articles: [
        wire,
        wire.copyWith(
          id: 'other',
          name: 'Páska',
          partNumber: 'xy-2',
          manufacturer: 'LAB',
        ),
        const Article(id: 'missing', name: 'Čidlo', unit: QuantityUnit.piece),
        ...extra,
      ],
      components: const [
        Component(
          id: 'item',
          kind: ComponentKind.material,
          quantity: Quantity.millimetres(2501),
          articleId: 'wire',
        ),
      ],
      pages: [Sheet(id: 'page', name: 'Diagram', number: '1')],
    ),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 280,
          child: ListenableBuilder(
            listenable: app,
            builder: (context, _) => InventoryPanel(app: app, articles: true),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'a large catalogue drops obsolete searches and handles long suffixes',
    (tester) async {
      final repeated = 'a' * 2048;
      await _show(
        tester,
        'en',
        extra: [
          for (var i = 0; i < 5000; i++)
            Article(
              id: 'item$i',
              name: 'Test $i',
              partNumber: 'ZX-${5000 - i}',
              manufacturer: 'Lab',
              unit: QuantityUnit.piece,
              specification: '$repeated $i',
            ),
        ],
      );
      final input = find.byType(TextField);
      await tester.enterText(input, 'ZX-4999');
      await tester.pumpAndSettle();
      expect(find.text('Test 1'), findsOneWidget);
      final mask = '*${'a' * 127}b';
      await tester.enterText(input, mask);
      await tester.pumpAndSettle();
      expect(find.text(l10n.noMatchingArticles), findsOneWidget);
      final change = tester.widget<TextField>(input).onChanged!;
      change('*a?a*a*');
      change('ZX-4998');
      await tester.pumpAndSettle();
      expect(find.text('Test 2'), findsOneWidget);
      expect(find.text('Test 1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('manufacturer and unit filters apply together', (tester) async {
    final app = await _show(tester, 'en');
    final manufacturer = ArticleCatalog(app.project).manufacturers.single;
    await _tap(tester, findTooltip(l10n.articleFilter));
    await _tap(tester, find.byType(DropdownButtonFormField<String>));
    await _tap(tester, find.text(manufacturer).last);
    await _tap(tester, find.byType(DropdownButtonFormField<QuantityUnit>));
    await _tap(tester, find.text(l10n.pieces).last);
    await _tap(tester, find.text(l10n.applyFilter));
    expect(find.text(l10n.noMatchingArticles), findsOneWidget);
    await _tap(tester, findTooltip(l10n.articleFilter));
    await _tap(tester, find.byType(DropdownButtonFormField<QuantityUnit>));
    await _tap(tester, find.text('m').last);
    await _tap(tester, find.text(l10n.applyFilter));
    expect(find.text('Čidlo'), findsNothing);
    expect(find.text('Vodič'), findsOneWidget);
    expect(find.text('Páska'), findsOneWidget);
  });

  for (final language in ['cs', 'en']) {
    testWidgets(
      'word, mask and quality filters combine and reset in $language',
      (tester) async {
        final app = await _show(tester, language);
        expect(find.textContaining(l10n.articlePackCount(3)), findsOneWidget);
        expect(find.textContaining(l10n.articleDuplicate), findsNWidgets(2));
        await tester.enterText(find.byType(TextField), 'vodic xy-?');
        await tester.pumpAndSettle();
        expect(find.text('Vodič'), findsOneWidget);
        expect(find.text('Páska'), findsNothing);
        await _tap(tester, findTooltip(l10n.articleFilter));
        await _tap(tester, find.text(l10n.articleMissingData));
        await _tap(tester, find.text(l10n.applyFilter));
        expect(find.text(l10n.noMatchingArticles), findsOneWidget);
        await _tap(tester, findTooltip(l10n.clearCriteria));
        expect(find.text('Čidlo'), findsOneWidget);
        await _tap(tester, findTooltip(l10n.articleFilter));
        await _tap(tester, find.text(l10n.articleDuplicate));
        await _tap(tester, find.text(l10n.applyFilter));
        expect(find.text('Čidlo'), findsNothing);
        expect(find.text('Páska'), findsOneWidget);
        app.saveArticle(
          app.project.articles.first.copyWith(partNumber: 'XY-3'),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining(l10n.noMatchingArticles), findsOneWidget);
        app.undo();
        await tester.pumpAndSettle();
        expect(find.text('Páska'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'pack size and attachment edits are one local transaction in $language',
      (tester) async {
        final app = await _show(tester, language);
        final original = app.project;
        await _tap(tester, find.text('Vodič'));
        await _tap(tester, findTooltip(l10n.articleDetach));
        expect(find.text('sheet.txt'), findsNothing);
        await _tap(tester, find.text(l10n.cancel));
        expect(app.project, same(original));
        await _tap(tester, find.text('Vodič'));
        final pack = find.widgetWithText(TextField, l10n.articlePackSize('m'));
        await tester.ensureVisible(pack);
        expect(
          tester.widget<TextField>(pack).controller!.text,
          language == 'cs' ? '1,25' : '1.25',
        );
        await tester.enterText(pack, language == 'cs' ? '0,625' : '0.625');
        await tester.pumpAndSettle();
        await _tap(tester, findTooltip(l10n.articleDetach));
        await _tap(tester, find.text(l10n.save));
        final changed = app.project.articles.first;
        expect(changed.packSize!.baseUnits, 625);
        expect(changed.attachments.files, isEmpty);
        expect(
          app.project.articleById('other')!.attachments.files.single.name,
          'sheet.txt',
        );
        expect(find.textContaining(l10n.articlePackCount(5)), findsOneWidget);
        expect(app.undoHistory, hasLength(1));
        app.undo();
        await tester.pumpAndSettle();
        expect(app.project.sameContent(original), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'an older article dialog cannot overwrite a newer attachment edit',
    (tester) async {
      final app = await _show(tester, 'en');
      await _tap(tester, find.text('Vodič'));
      final replacement = app.project.articles.first.copyWith(
        attachments: const ArticleAttachments.empty(),
      );
      expect(app.saveArticle(replacement), isTrue);
      await tester.pumpAndSettle();
      await _tap(tester, find.text(l10n.save));
      expect(find.text(l10n.articleChanged), findsOneWidget);
      expect(app.project.articles.first, same(replacement));
      expect(app.undoHistory, hasLength(1));
    },
  );
}
