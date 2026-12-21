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
        specification: 'Test coil',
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
                          component: app.project.components.first,
                        ),
                    child: const Text('Relay'),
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

SchematicFragment _capture(EcadProject project) => SchematicFragment.capture(
  project: project,
  sheet: project.pages.first,
  selectedIds: {'dev_coil'},
  sessionId: 's',
  instanceId: 'i',
  generation: 1,
);

ProjectEngine _destination() => ProjectEngine(
  EcadProject(
    id: 'target',
    name: 'Target',
    pages: [Sheet(id: 'target_sheet', name: 'Sheet', number: '1')],
  ),
);

ClipboardPlacement _placement(SchematicFragment fragment, EcadProject target) =>
    fragment.prepare(
      project: target,
      target: target.pages.first,
      sessionId: 'target',
      instanceId: 'target',
      generation: 1,
    );

void main() {
  testWidgets('a locked caption disables confirmation before the user saves', (
    tester,
  ) async {
    final app = await _show(tester, 'en');
    app.executeEdit([
      const SetSheetLocked('sheet_control', true),
    ], () => 'Lock');
    final before = app.project;
    await _select(tester);
    expect(find.text(Msg.lockedSheetEdit.render()), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, l10n.articleReplace);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await _tap(tester, find.text(l10n.cancel));
    expect(app.project, same(before));
    expect(app.undoHistory, hasLength(1));
  });

  testWidgets('a full component can still accept the part without reserves', (
    tester,
  ) async {
    final app = await _show(tester, 'cs');
    final relay = app.project.components.first;
    final model = relay.electrical!;
    app.saveComponent(
      relay.copyWith(
        electrical: model.copyWith(
          terminals: [
            ...model.terminals,
            for (var n = model.terminals.length; n < 256; n++)
              ComponentTerminal(id: 'spare_$n', designation: 'X$n'),
          ],
        ),
      ),
    );
    await _select(tester);
    expect(find.text(l10n.articleAddUnused), findsNothing);
    expect(
      find.text(
        l10n.articleReserveProblem(
          Msg.projectExceedsDomainCollectionLimits.render(),
        ),
      ),
      findsOneWidget,
    );
    await _tap(tester, find.widgetWithText(FilledButton, l10n.articleReplace));
    final updated = app.project.components.first;
    expect(updated.articleId, 'replacement');
    expect(updated.electrical!.terminals, hasLength(256));
    expect(updated.electrical!.functions, hasLength(2));
  });

  testWidgets('removing an assignment also requires confirmation', (
    tester,
  ) async {
    final app = await _show(tester, 'en');
    final original = app.project;
    await _tap(tester, find.text('Material'));
    await _tap(
      tester,
      find.byKey(
        const ValueKey('article-article_material-ComponentKind.material'),
      ),
    );
    await _tap(tester, find.text(l10n.unassignedArticle));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
    expect(app.project, same(original));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.articleUnassign));
    expect(app.project.components[1].articleId, isNull);
    expect(app.undoHistory.single.label, l10n.articleUnassign);
    app.undo();
    expect(app.project.sameContent(original), isTrue);
  });

  for (final language in ['cs', 'en']) {
    testWidgets(
      'component form previews the complete draft and keeps it on cancel in $language',
      (tester) async {
        final app = await _show(tester, language);
        final before = app.project;
        await _tap(tester, find.text('Relay'));
        final note = find.widgetWithText(TextField, l10n.note);
        await tester.ensureVisible(note);
        await tester.enterText(note, 'Keep this draft');
        await _tap(
          tester,
          find.byKey(
            const ValueKey('article-article_relay-ComponentKind.physical'),
          ),
        );
        await _tap(tester, find.textContaining('Přístroj Łódź').last);
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
        expect(
          find.text(l10n.articleRoleEntry(l10n.articleRequiredAccessory, '3')),
          findsOneWidget,
        );
        expect(
          find.text(l10n.articleRoleEntry(l10n.articleAssemblyMember, '6')),
          findsOneWidget,
        );
        expect(app.project, same(before));
        await _tap(tester, find.text(l10n.cancel).last);
        expect(app.undoHistory, isEmpty);
        expect(
          tester.widget<TextField>(note).controller!.text,
          'Keep this draft',
        );
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
        await _tap(tester, find.text(l10n.articleAddUnused));
        await _tap(
          tester,
          find.widgetWithText(FilledButton, l10n.articleReplace),
        );
        expect(find.byType(AlertDialog), findsNothing);
        final updated = app.project.components.first;
        expect(updated.articleId, 'replacement');
        expect(updated.electrical!.functions, hasLength(3));
        expect(updated.note, 'Keep this draft');
        expect(app.undoHistory.single.label, l10n.articleReplace);
        app.undo();
        expect(app.project.sameContent(before), isTrue);
      },
    );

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
        final expand = find.descendant(
          of: row,
          matching: find.byIcon(Icons.expand_more),
        );
        await tester.ensureVisible(expand);
        await tester.pumpAndSettle();
        await tester.tap(expand);
        await tester.pumpAndSettle();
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

  test(
    'repeated cross-project paste keeps distinct equal leaves in their original roles',
    () {
      final p = DemoProject.create();
      const leaf = Article(id: 'a', name: 'Spare', unit: QuantityUnit.piece);
      final fragment = _capture(
        p.copyWith(
          articles: [
            p.articles.first.copyWith(
              composition: ArticleComposition(
                parts: const [
                  ArticlePart(
                    articleId: 'a',
                    role: ArticlePartRole.assemblyMember,
                  ),
                  ArticlePart(
                    articleId: 'b',
                    role: ArticlePartRole.requiredAccessory,
                    count: 2,
                  ),
                ],
              ),
            ),
            ...p.articles.skip(1),
            leaf,
            leaf.copyWith(id: 'b'),
          ],
        ),
      );
      final engine = _destination();
      final first = _placement(fragment, engine.project);
      engine.execute(first.commandsAt(const Vec2(300, 250)));
      final original = engine.project;
      expect(original.articles, hasLength(3));
      final parent = original.components.single.articleId!;
      final second = _placement(fragment, original);
      expect(second.dependencies.whereType<AddArticles>(), isEmpty);
      engine.execute(second.commandsAt(const Vec2(450, 250)));
      final target = engine.project;
      expect(target.articles, same(original.articles));
      expect(target.components.map((c) => c.articleId), [parent, parent]);
      final rows = ArticleRelations(target).partsFor(parent);
      expect(rows.map((row) => row.articleId).toSet(), hasLength(2));
      expect(
        rows.singleWhere((r) => r.role == ArticlePartRole.assemblyMember).count,
        1,
      );
      expect(
        rows
            .singleWhere((r) => r.role == ArticlePartRole.requiredAccessory)
            .count,
        2,
      );
    },
  );

  test(
    'one symbol with more parts than the command limit copies and replays atomically',
    () {
      final p = DemoProject.create();
      final depth = ProjectLimits.maxCommands + 1;
      ArticleComposition next(int n) => ArticleComposition(
        parts: [
          if (n < depth)
            ArticlePart(
              articleId: 'part_${n + 1}',
              role: ArticlePartRole.assemblyMember,
            ),
        ],
      );
      final fragment = _capture(
        p.copyWith(
          articles: [
            p.articles.first.copyWith(composition: next(0)),
            ...p.articles.skip(1),
            for (var n = 1; n <= depth; n++)
              Article(
                id: 'part_$n',
                name: 'Part $n',
                unit: QuantityUnit.piece,
                composition: next(n),
              ),
          ],
        ),
      );
      expect(fragment.data.articles, hasLength(depth + 1));
      expect(fragment.sheet.devices, hasLength(1));
      final engine = _destination();
      final commands = _placement(
        fragment,
        engine.project,
      ).commandsAt(const Vec2(300, 250));
      expect(
        commands.whereType<AddArticles>().single.articles,
        hasLength(depth + 1),
      );
      engine.execute([
        for (final c in commands) EcadCommand.fromJson(c.toJson()),
      ]);
      final target = engine.project;
      final parent = target.components.single.articleId!;
      expect(ArticleRelations(target).partsFor(parent), hasLength(depth));
      expect(engine.undoHistory, hasLength(1));
      engine.undo();
      expect(engine.project.articles, isEmpty);
      engine.redo();
      expect(engine.project.sameContent(target), isTrue);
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
    final fragment = _capture(q);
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
