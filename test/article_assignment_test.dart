// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/widgets/inventory.dart';

EcadProject _project() {
  final p = DemoProject.create();
  return p.copyWith(
    articles: [
      ...p.articles,
      Article(
        id: 'replacement',
        name: 'Přístroj Łódź',
        partNumber: 'TEST-05',
        unit: QuantityUnit.piece,
        dimensionsMm: p.articles.first.dimensionsMm,
        composition: ArticleComposition(
          functions: [
            ArticleFunctionTemplate(DeviceKind.coil, ['A1', 'A2']),
            ArticleFunctionTemplate(DeviceKind.contactNo, ['13', '14']),
            ArticleFunctionTemplate(DeviceKind.contactNo, ['23', '24']),
          ],
          parts: const [
            ArticlePart(
              articleId: 'bracket',
              role: ArticlePartRole.requiredAccessory,
              count: 3,
            ),
          ],
        ),
      ),
      Article(
        id: 'bracket',
        name: 'Montážní sada',
        unit: QuantityUnit.piece,
        note: 'Private note',
        sourceUrl: 'https://example.invalid',
        attachments: ArticleAttachments([
          SheetDocument('secret.txt', Uint8List.fromList([7])),
        ]),
        composition: ArticleComposition(
          parts: const [
            ArticlePart(
              articleId: 'bolt',
              role: ArticlePartRole.assemblyMember,
              count: 2,
            ),
          ],
        ),
      ),
      const Article(id: 'bolt', name: 'Šroub', unit: QuantityUnit.piece),
    ],
  );
}

Future<EditorController> _show(WidgetTester tester, String language) async {
  final old = Languages.current;
  Languages.current = language;
  addTearDown(() => Languages.current = old);
  final app = EditorController(
    initialProject: _project(),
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
                        () => replaceArticle(
                          context,
                          app,
                          app.project.components.first,
                        ),
                    child: const Text('Replace'),
                  ),
                  TextButton(
                    onPressed:
                        () => editArticle(
                          context,
                          app,
                          article: app.project.articleById('bolt'),
                        ),
                    child: const Text('Edit'),
                  ),
                  TextButton(
                    onPressed:
                        () => editComponent(
                          context,
                          app,
                          component: app.project.components[1],
                        ),
                    child: const Text('Material'),
                  ),
                ],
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

Future<void> _select(WidgetTester tester) async {
  await _tap(tester, find.text('Replace'));
  await tester.enterText(find.byType(TextField), 'lodz pristroj TEST-?5');
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey(('choose-article', 'bracket'))),
    findsNothing,
  );
  await _tap(
    tester,
    find.byKey(const ValueKey(('choose-article', 'replacement'))),
  );
}

void main() {
  for (final language in ['cs', 'en']) {
    testWidgets(
      'replacement previews all requirements and applies as one edit in $language',
      (tester) async {
        final app = await _show(tester, language);
        final original = app.project;
        await _select(tester);
        expect(
          find.text(l10n.articleRoleEntry(l10n.articleRequiredAccessory, '3')),
          findsOneWidget,
        );
        expect(
          find.text(l10n.articleRoleEntry(l10n.articleAssemblyMember, '6')),
          findsOneWidget,
        );
        await _tap(tester, find.text(l10n.articleAddUnused));
        expect(app.project, same(original));
        await _tap(
          tester,
          find.widgetWithText(FilledButton, l10n.articleReplace),
        );
        final updated = app.project.components.first;
        expect(updated.articleId, 'replacement');
        expect(updated.electrical!.functions, hasLength(3));
        expect(app.undoHistory.single.label, l10n.articleReplace);
        expect(app.project.pages, original.pages);
        app.undo();
        expect(app.project.sameContent(original), isTrue);
        app.redo();
        expect(app.project.components.first.articleId, 'replacement');
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
        );
        await tester.pumpAndSettle();
        final row = find.byKey(
          PageStorageKey('${app.documentSessionId}-${updated.id}'),
        );
        await _tap(
          tester,
          find.descendant(of: row, matching: find.byIcon(Icons.expand_more)),
        );
        expect(find.text(l10n.articleDerivedParts), findsOneWidget);
        expect(
          find.text(l10n.articleRoleEntry(l10n.articleAssemblyMember, '6')),
          findsOneWidget,
        );
        expect(app.undoHistory, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'article form keeps nested drafts local and rejects cycles in $language',
      (tester) async {
        final app = await _show(tester, language);
        final original = app.project;
        await _tap(tester, find.text('Edit'));
        await _tap(tester, find.text(l10n.articleComposition));
        await _tap(tester, find.text(l10n.articleAddTemplate));
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save).last);
        expect(find.textContaining('A1 / A2'), findsOneWidget);
        await _tap(tester, find.text(l10n.articleAddPart));
        await _tap(tester, find.text(l10n.articlePartPicker));
        expect(
          find.byKey(const ValueKey(('choose-article', 'bolt'))),
          findsNothing,
        );
        await _tap(
          tester,
          find.byKey(const ValueKey(('choose-article', 'bracket'))),
        );
        final count = find.widgetWithText(TextField, l10n.articlePiecesPerUnit);
        await tester.enterText(count, '0');
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save).last);
        expect(
          find.text(Msg.quantityIsOutsideTheSupportedRange.render()),
          findsOneWidget,
        );
        await tester.enterText(count, '3');
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save).last);
        expect(app.project, same(original));
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
        expect(find.textContaining('bracket → bolt → bracket'), findsOneWidget);
        expect(app.project, same(original));
        await _tap(tester, find.byIcon(Icons.delete_outline).last);
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
        final result = app.project.articleById('bolt')!.composition;
        expect(result.functions.single.kind, DeviceKind.coil);
        expect(result.parts, isEmpty);
        expect(app.undoHistory, hasLength(1));
        app.undo();
        expect(app.project.sameContent(original), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a changed project invalidates an open preview', (tester) async {
    final app = await _show(tester, 'en');
    await _select(tester);
    app.saveComponent(app.project.components.first.copyWith(note: 'Keep this'));
    final latest = app.project;
    await _tap(tester, find.widgetWithText(FilledButton, l10n.articleReplace));
    expect(find.text(Msg.articleAssignmentChanged.render()), findsOneWidget);
    expect(app.project, same(latest));
    expect(app.undoHistory, hasLength(1));
    await _tap(tester, find.text(l10n.cancel));
    expect(app.project, same(latest));
  });

  testWidgets(
    'the material editor cannot reinterpret a length as a piece count',
    (tester) async {
      await _show(tester, 'en');
      await _tap(tester, find.text('Material'));
      final field = find.byKey(
        const ValueKey('article-article_material-ComponentKind.material'),
      );
      await _tap(tester, field);
      expect(find.textContaining('Přístroj Łódź'), findsNothing);
      expect(find.text(l10n.unassignedArticle), findsOneWidget);
    },
  );

  test('clipboard includes only reachable parts without private data', () {
    final p = _project();
    final engine = ProjectEngine(p);
    final plan = ArticleAssignment(
      p,
      componentId: 'component_relay',
      articleId: 'replacement',
    );
    engine.execute([plan.command(p)]);
    final q = engine.project;
    final fragment = SchematicFragment.capture(
      project: q,
      sheet: q.pages.first,
      selectedIds: {'dev_coil'},
      sessionId: 's',
      instanceId: 'i',
      generation: 1,
    );
    expect(
      fragment.data.articles.map((a) => a.id),
      unorderedEquals(['replacement', 'bracket', 'bolt']),
    );
    final encoded = fragment.encode();
    for (final value in ['Private note', 'example.invalid', 'secret.txt']) {
      expect(encoded, isNot(contains(value)));
    }
    final injected = encoded.replaceFirst(
      '"articles":[',
      '"articles":[{"id":"extra","name":"x","unit":"piece"},',
    );
    expect(
      () => SchematicFragment.decode(injected),
      throwsA(isA<FormatException>()),
    );
  });
}
