// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3, see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/block_review.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/services/schematic_placement.dart';
import 'package:open_ecad/widgets/inventory.dart' show InventoryPanel;
import 'package:shared_preferences/shared_preferences.dart';

import 'linked_block_fixture.dart';

EcadProject _placed({bool label = false}) {
  final library = blockLibrary();
  final d = library.blockDefinitions.single;
  final engine = ProjectEngine(
    label
        ? library.copyWith(
          blockDefinitions: [
            d.revise(
              templates: {
                ...d.templates,
                'label': BlockTextTemplate(['Voltage ', ' V'], ['V']),
              },
              source: SchematicSelection(
                d.source.data.copyWith(
                  pages: [
                    d.source.sheet.copyWith(
                      graphics: [
                        DrawingElement(
                          id: 'label',
                          kind: DrawingKind.text,
                          position: const Vec2(300, 200),
                          width: 140,
                          height: 30,
                          text: r'Voltage ${V} V',
                        ),
                      ],
                    ),
                  ],
                ),
                d.source.anchor,
              ),
            ),
          ],
        )
        : library,
  );
  engine.edit([
    InsertBlock(
      's',
      engine.project.blockDefinitions.single.revisionId,
      const SymbolTransform(origin: Vec2(200, 200)),
      values: {'V': '12'},
    ),
  ], expectedRevision: 0);
  return engine.project;
}

EcadProject _editText(
  EcadProject project,
  String? description, [
  String? label,
]) {
  final page = project.pages.single;
  final commands = [
    if (description != null)
      UpdateComponent(
        project.components.single.copyWith(description: description),
      ),
    if (label != null)
      UpdateGraphic(page.id, page.graphics.single.copyWith(text: label)),
  ];
  if (commands.isEmpty) return project;
  return (ProjectEngine(project)..edit(commands)).project;
}

SchematicFragment _fragment(EcadProject project, Sheet page) =>
    SchematicFragment.decode(
      SchematicFragment.capture(
        project: project,
        sheet: page,
        selectedIds: {page.devices.single.id},
        sessionId: 'session',
        instanceId: 'app',
        generation: 0,
      ).encode(),
    );

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<EditorController> _openEditor(
  WidgetTester tester,
  EcadProject original, {
  AssistantService? assistant,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = EditorController(
    initialProject: original,
    assistant: assistant,
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await tester.pumpAndSettle();
  return app;
}

Future<EditorController> _openLibrary(
  WidgetTester tester,
  EcadProject original,
) async {
  final app = await _openEditor(tester, original);
  await tester.tap(find.widgetWithText(Tab, 'Značky'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip(l10n.linkedBlocks));
  await tester.pumpAndSettle();
  return app;
}

Future<void> _waitForReview(WidgetTester tester) async {
  await tester.pump();
  for (
    var n = 0;
    n < 100 && find.text(l10n.blockUpdating).evaluate().isNotEmpty;
    n++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  expect(find.text(l10n.blockUpdating), findsNothing);
}

extension _EditorFixture on ProjectEngine {
  void edit(List<EcadCommand> commands, {int? expectedRevision}) => execute(
    commands,
    expectedRevision: expectedRevision ?? project.revision,
    confirmBlockText: (effect) => effect.confirm(),
  );
}

void main() {
  testWidgets(
    'the labelled block library explains an empty project and follows the active document',
    (tester) async {
      final empty = await _openEditor(tester, emptyBlockProject());
      final workspace =
          tester
              .widget<EditorWorkspace>(find.byType(EditorWorkspace))
              .workspace!;
      final populated = EditorController(
        initialProject: _placed(),
        autosaveEnabled: false,
      );
      workspace.add(populated);
      workspace.openSheet(empty, empty.sheet.id);
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(Tab, l10n.symbols));
      await _tap(tester, find.text(l10n.linkedBlocks));
      expect(find.text(l10n.noLinkedBlocks), findsOneWidget);
      expect(find.text(l10n.blockCapture), findsOneWidget);
      await _tap(tester, find.text(l10n.close));
      workspace.openSheet(populated, populated.sheet.id);
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(Tab, l10n.symbols));
      await _tap(tester, find.text(l10n.linkedBlocks));
      expect(find.text(l10n.noLinkedBlocks), findsNothing);
      expect(find.text(l10n.editBlockDefinition), findsOneWidget);
      expect(find.text(l10n.blockCurrent), findsOneWidget);
    },
  );

  testWidgets('choosing a block instance restores its closed sheet tab', (
    tester,
  ) async {
    final app = await _openEditor(tester, _placed());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    workspace.closeTab(workspace.activeTab!);
    await tester.pumpAndSettle();
    expect(find.byType(SchematicCanvas), findsNothing);
    await _tap(tester, find.widgetWithText(Tab, l10n.symbols));
    await _tap(tester, find.byTooltip(l10n.linkedBlocks));
    await _tap(tester, find.byTooltip(l10n.blockWhich));
    expect(workspace.activeTab?.sheetId, app.sheet.id);
    expect(workspace.activeTab?.sessionId, app.documentSessionId);
    expect(app.selectedIds, contains(app.sheet.devices.single.id));
    expect(find.byType(SchematicCanvas), findsOneWidget);
  });

  EditorController layeredBlock() {
    final source = placedTextBlock().project;
    final page = source.pages.single;
    final app = EditorController(
      initialProject: source.copyWith(
        pages: [
          page.copyWith(
            drawingLayers: const [DrawingLayer(id: 'labels', name: 'Labels')],
            graphics: [page.graphics.single.copyWith(layerId: 'labels')],
          ),
        ],
      ),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  testWidgets('a confirmed layer rename survives an immediate graphic edit', (
    tester,
  ) async {
    final app = layeredBlock();
    final before = app.project;
    final label = app.sheet.graphics.single;
    app.applyDrawingLayers(
      app.sheet,
      const [DrawingLayer(id: 'labels', name: 'Renamed')],
      '',
      review: (_, _) => fail('Renaming a layer did not change print'),
    );
    expect(
      app.updateGraphic(label.copyWith(text: 'New text'), original: label),
      isTrue,
    );
    final edited = app.project;
    await tester.pump(const Duration(milliseconds: 1));

    expect(app.sheet.drawingLayers.single.name, 'Renamed');
    expect(app.sheet.graphics.single.text, 'New text');
    expect(app.sheet.blocks.single.textStates['label'], 'New text');
    expect(app.undoHistory, hasLength(2));
    app.undo();
    expect(app.project.sameContent(edited), isTrue);
    app.undo();
    expect(app.project.sameContent(before), isTrue);
  });

  testWidgets('a retried layer edit asks about the current printed text', (
    tester,
  ) async {
    final app = layeredBlock();
    final label = app.sheet.graphics.single;
    late BlockTextEffect effect;
    late void Function() approve;
    app.applyDrawingLayers(
      app.sheet,
      const [DrawingLayer(id: 'labels', name: 'Labels', printable: false)],
      '',
      review: (effects, apply) {
        effect = effects.single;
        approve = apply;
      },
    );
    expect(app.updateGraphic(label.copyWith(text: 'New text')), isTrue);
    final edited = app.project;
    await tester.pump(const Duration(milliseconds: 1));

    expect(app.project, same(edited));
    expect(effect.project, same(edited));
    expect(effect.previousRendered, 'New text');
    approve();
    expect(app.sheet.drawingLayers.single.printable, isFalse);
    expect(app.sheet.graphics.single.text, 'New text');
    expect(app.undoHistory, hasLength(2));
  });

  testWidgets(
    'a conflicting layer edit is reported without replacing newer layers',
    (tester) async {
      final app = layeredBlock();
      app.applyDrawingLayers(
        app.sheet,
        const [DrawingLayer(id: 'labels', name: 'Renamed')],
        '',
        review: (_, _) => fail('Unexpected layer review'),
      );
      expect(
        app.updateSheet(
          app.sheet.copyWith(
            drawingLayers: const [DrawingLayer(id: 'labels', name: 'Other')],
          ),
        ),
        isTrue,
      );
      final edited = app.project;
      await tester.pump(const Duration(milliseconds: 1));

      expect(app.project, same(edited));
      expect(app.status, l10n.drawingLayersNotApplied);
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets('an interrupted deletion reports that it did not run', (
    tester,
  ) async {
    final app = layeredBlock();
    final label = app.sheet.graphics.single;
    app.select({label.id});
    app.deleteSelection(review: (_, _) => fail('Unexpected deletion review'));
    expect(app.updateGraphic(label.copyWith(text: 'New text')), isTrue);
    final edited = app.project;
    await tester.pump(const Duration(milliseconds: 1));

    expect(app.project, same(edited));
    expect(app.status, l10n.selectionRemovalNotApplied);
    expect(app.undoHistory, hasLength(1));
  });

  test(
    'prepared deletions bind the immutable batch, source, effects and revision',
    () async {
      final source = placedTextBlock().project;
      final page = source.pages.single;
      final commands = <EcadCommand>[
        DeleteGraphics(page.id, {page.graphics.single.id}),
      ];
      final pending = prepareDrawingEdit(source, commands);
      commands.clear();
      final preview = await pending;
      final effect = preview.effects.single;
      expect(effect.memberId, page.graphics.single.id);
      expect(effect.project, same(source));
      expect(() => preview.commands.clear(), throwsUnsupportedError);
      expect(() => preview.effects.clear(), throwsUnsupportedError);
      final engine = ProjectEngine(source);
      Matcher error(String code) =>
          throwsA(isA<EcadException>().having((e) => e.code, 'code', code));
      expect(
        () => engine.execute(preview.commands),
        error('block_editor_required'),
      );
      expect(
        () => engine.execute(
          preview.commands,
          confirmBlockText: (_) => effect.confirm(),
        ),
        error('stale_block'),
      );
      expect(
        () => engine.edit(
          preview.commands,
          expectedRevision: source.revision - 1,
        ),
        error('stale_revision'),
      );
      final other = ProjectEngine(source.copyWith(name: 'Other'));
      expect(() => other.edit(preview.commands), error('stale_block'));
      expect(engine.project, same(source));
      expect(engine.canUndo, isFalse);
      engine.edit(preview.commands);
      final again = ProjectEngine(source)..edit(preview.commands);
      expect(again.project, same(engine.project));
      expect(engine.project.pages.single.graphics, isEmpty);
      engine.undo(confirmBlockText: (effect) => effect.confirm());
      expect(engine.project.sameContent(source), isTrue);
      expect(() => engine.edit(preview.commands), error('stale_block'));
      expect(engine.canUndo, isFalse);
      expect(engine.canRedo, isTrue);
    },
  );

  test('an obsolete drawing review never approves another edit', () async {
    final source = placedTextBlock().project;
    final app = EditorController(
      initialProject: source,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    final label = app.sheet.graphics.single;
    app.select({label.id});
    final ready = Completer<void Function()>();
    app.deleteSelection(review: (_, _) => fail('superseded preview'));
    app.deleteSelection(
      review: (changes, apply) {
        expect(changes.single.memberId, label.id);
        ready.complete(apply);
      },
    );
    final approve = await ready.future;
    expect(app.project, same(source));
    expect(app.updateGraphic(label.copyWith(text: 'Newer')), isTrue);
    final changed = app.project;
    approve();
    expect(app.project, same(changed));
    expect(app.undoHistory, hasLength(1));
    expect(app.sheet.graphics.single.text, 'Newer');
  });

  testWidgets(
    'article deletion previews affected block parameters and supports cancellation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final source = _placed();
      final initial = source.copyWith(
        components: [source.components.single.copyWith(articleId: null)],
      );
      final app = EditorController(
        initialProject: initial,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: app,
              builder: (_, _) => InventoryPanel(app: app, articles: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      for (final confirm in [false, true]) {
        await tap(find.byType(PopupMenuButton<String>));
        await tap(find.text(l10n.deleteUnusedArticle));
        expect(
          find.textContaining('PART · Pilot → ${l10n.blockUnassigned}'),
          findsOneWidget,
        );
        expect(app.project, same(initial));
        await tap(find.text(confirm ? l10n.apply : l10n.cancel));
      }
      expect(app.sheet.blocks.single.values['PART'], '');
      expect(app.project.articles, isEmpty);
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  testWidgets('only the latest request can show or dismiss a block preview', (
    tester,
  ) async {
    final base = manyBlockSheets(90);
    final first = base.pages.first;
    final small = base.blockDefinitions.first.revise(
      name: 'Backup',
      familyId: 'alt-family',
      variantId: 'alt-variant',
    );
    final source = base.copyWith(
      blockDefinitions: [small, small.revise(), ...base.blockDefinitions],
      pages: [
        first.copyWith(
          blocks: [first.blocks.single.copyWith(revisionId: small.revisionId)],
        ),
        ...base.pages.skip(1),
      ],
    );
    final app = await _openLibrary(tester, source);
    final buttons = find.widgetWithText(TextButton, l10n.blockRefreshAll);
    for (final latestSmall in [false, true]) {
      final fast = tester.widget<TextButton>(buttons.first).onPressed!;
      final slow = tester.widget<TextButton>(buttons.last).onPressed!;
      (latestSmall ? slow : fast)();
      (latestSmall ? fast : slow)();
      await _waitForReview(tester);
      expect(find.text(l10n.apply), findsOneWidget);
      expect(
        find.textContaining(latestSmall ? 'Backup' : 'Main pump 24 V'),
        findsWidgets,
      );
      await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
      await tester.pumpAndSettle();
      if (latestSmall) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 800)),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text(l10n.apply), findsNothing);
      expect(buttons, findsNWidgets(2));
    }
    expect(app.project, same(source));
    expect(app.canUndo, isFalse);
  });

  testWidgets('a failed preview cannot show a conflict from an older project', (
    tester,
  ) async {
    final base = manyBlockSheets(45);
    final local = base.components.first;
    final source =
        (ProjectEngine(base)..edit([
          UpdateComponent(local.copyWith(description: 'Local edit')),
        ])).project;
    final app = await _openLibrary(tester, source);
    await tester.tap(find.widgetWithText(TextButton, l10n.blockRefreshAll));
    app.renameProject('Changed');
    final edited = app.project;
    await _waitForReview(tester);
    expect(find.text(Msg.blockLocalConflict(local.id).render()), findsNothing);
    expect(find.text(l10n.replacementStale), findsOneWidget);
    expect(find.text(l10n.apply), findsNothing);
    expect(app.project, same(edited));
  });

  test(
    'deleting an unassigned article clears optional block references in one step',
    () {
      final source = _placed();
      final engine = ProjectEngine(source);
      final part = source.components.single.articleId!;
      engine.execute([
        UpdateComponent(source.components.single.copyWith(articleId: null)),
      ]);
      final before = engine.project;
      expect(before.blockArticleUses({part}).single.parameter.key, 'PART');
      engine.execute([DeleteArticle(part)]);
      final clean = engine.project;
      expect(clean.pages.single.blocks.single.values['PART'], '');
      requireValidProject(clean);
      final app = EditorController(
        initialProject: emptyBlockProject(),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      expect(app.copySheetFrom(clean, 's'), isTrue, reason: app.status);
      expect(app.sheet.blocks.single.values['PART'], '');
      final target = ProjectEngine(emptyBlockProject());
      final copy = _fragment(clean, clean.pages.single).prepare(
        project: target.project,
        target: target.project.pages.single,
        sessionId: 'new',
        instanceId: 'app',
        generation: 0,
      );
      target.edit(copy.commandsAt(const Vec2(200, 300)));
      expect(target.project.pages.single.blocks.single.values['PART'], '');
      expect(target.project.articles, isEmpty);
      engine.undo();
      expect(engine.project.sameContent(before), isTrue);
      expect(
        () => requireValidProject(before.copyWith(articles: [])),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'block_missing_article',
          ),
        ),
      );
      final d = before.blockDefinitions.single;
      final required = d.revise(
        revisionId: d.revisionId,
        parameters: [
          d.parameters.first,
          const BlockParameter(
            'PART',
            BlockValue.article,
            required: true,
            target: 'coil',
          ),
        ],
      );
      final locked = ProjectEngine(
        before.copyWith(blockDefinitions: [required]),
      );
      expect(
        () => locked.execute([DeleteArticle(part)]),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'block_article_required',
          ),
        ),
      );
      expect(locked.canUndo, isFalse);
      const other = Article(
        id: 'alternative',
        name: 'Other',
        unit: QuantityUnit.piece,
      );
      locked.execute([
        AddArticle(other),
        UpdateComponent(before.components.single.copyWith(articleId: other.id)),
        DeleteArticle(part),
      ]);
      expect(
        locked.project.pages.single.blocks.single.values['PART'],
        other.id,
      );
    },
  );

  test(
    'sheet and clipboard transfers keep sibling revisions in either order',
    () {
      final first = _placed();
      final a = first.blockDefinitions.single;
      final b = a.revise();
      final engine = ProjectEngine(first);
      engine.edit([
        DefineBlock(b, basedOn: a.revisionId),
        AddSheet(Sheet(id: 't', number: '2', name: 'Other')),
      ]);
      engine.edit([
        InsertBlock(
          't',
          b.revisionId,
          const SymbolTransform(origin: Vec2(200, 200)),
        ),
      ]);
      final source = engine.project;
      for (final order in [source.pages, source.pages.reversed]) {
        final app = EditorController(
          initialProject: emptyBlockProject(),
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        final clip = ProjectEngine(emptyBlockProject());
        final active = b.revisionId;
        final firstCount =
            order.first.blocks.single.revisionId == active ? 1 : 2;
        for (final (i, sheet) in order.indexed) {
          expect(
            app.copySheetFrom(source, sheet.id),
            isTrue,
            reason: app.status,
          );
          final copy = _fragment(source, sheet).prepare(
            project: clip.project,
            target: clip.project.pages.single,
            sessionId: 'new',
            instanceId: 'app',
            generation: 0,
          );
          clip.edit(copy.commandsAt(Vec2(200.0 + i * 300, 300)));
          for (final result in [app.project, clip.project]) {
            expect(result.blockDefinitions, hasLength(i == 0 ? firstCount : 2));
            expect(
              result.pages.last.blocks.last.revisionId,
              sheet.blocks.single.revisionId,
            );
            expect(result.latestBlocks[a.variantId]!.revisionId, active);
            requireValidProject(result);
          }
        }
        app.undo();
        clip.undo(confirmBlockText: (effect) => effect.confirm());
        for (final result in [app.project, clip.project]) {
          expect(result.blockDefinitions, hasLength(firstCount));
          expect(result.latestBlocks[a.variantId]!.revisionId, active);
        }
      }
    },
  );

  test(
    'a transferred revision and its instances share a fresh ID on catalogue collision',
    () {
      final original = _placed();
      final id = original.blockDefinitions.single.revisionId;
      final target = emptyBlockProject().copyWith(
        articles: [Article(id: id, name: 'Other', unit: QuantityUnit.piece)],
      );
      final app = EditorController(
        initialProject: target,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      expect(app.copySheetFrom(original, 's'), isTrue, reason: app.status);
      final imported = app.project.blockDefinitions.single;
      expect(imported.revisionId, isNot(id));
      expect(app.sheet.blocks.single.revisionId, imported.revisionId);
      expect(app.project.articleById(id)!.name, 'Other');
      app.undo();
      expect(app.project.sameContent(target), isTrue);
    },
  );

  test(
    'the same source revision reuses its local ID after reopen and on return',
    () {
      final original = EditorController(
        initialProject: _placed(),
        autosaveEnabled: false,
      );
      addTearDown(original.dispose);
      expect(original.duplicateSheet(), isTrue);
      final source = original.project;
      final d = source.blockDefinitions.single;
      final target = emptyBlockProject().copyWith(
        articles: [
          Article(id: d.revisionId, name: 'Other', unit: QuantityUnit.piece),
        ],
      );
      final app = EditorController(
        initialProject: target,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      expect(app.copySheetFrom(source, 's'), isTrue, reason: app.status);
      final fresh = EcadProject.fromJson(jsonDecode(jsonEncode(app.project)));
      final local = fresh.blockDefinitions.single;
      expect(local.revisionId, isNot(d.revisionId));
      expect(local.revisionKey, d.revisionKey);
      expect(BlockDefinition.decode(local.encode()).revisionKey, d.revisionKey);
      final package = BlockTransferIndex(fresh);
      final resolved = package.resolve(BlockDefinition.decode(d.encode()));
      expect(package.contains(resolved), isTrue);
      expect(resolved.revisionId, local.revisionId);
      expect(
        fresh.sameContent(
          fresh.copyWith(
            blockDefinitions: [
              local.revise(
                revisionId: local.revisionId,
                sourceRevisionId: local.revisionId,
              ),
            ],
          ),
        ),
        isFalse,
      );
      final reopened = EditorController(
        initialProject: fresh,
        autosaveEnabled: false,
      );
      addTearDown(reopened.dispose);
      expect(
        reopened.copySheetFrom(source, source.pages.last.id),
        isTrue,
        reason: reopened.status,
      );
      final second = reopened.sheet;
      expect(
        reopened.project.blockDefinitions.single.revisionId,
        local.revisionId,
      );
      expect(second.blocks.single.revisionId, local.revisionId);
      final save = ProjectEngine(reopened.project);
      save.execute([SaveBlock(second.id, second.blocks.single.id)]);
      final next = save.project.latestBlocks[d.variantId]!;
      expect(next.sourceRevisionId, next.revisionId);
      expect(next.revisionKey, isNot(d.revisionKey));
      reopened.undo();
      expect(reopened.project.sameContent(fresh), isTrue);
      for (final (from, to) in [(source, fresh), (fresh, source)]) {
        final clip = ProjectEngine(to);
        final copy = _fragment(from, from.pages.last).prepare(
          project: to,
          target: to.pages.first,
          sessionId: 'new',
          instanceId: 'app',
          generation: 0,
        );
        clip.edit(copy.commandsAt(const Vec2(500, 300)));
        final installed = clip.project.blockDefinitions.single;
        expect(installed.revisionId, to.blockDefinitions.single.revisionId);
        expect(
          clip.project.pages.first.blocks.last.revisionId,
          installed.revisionId,
        );
        requireValidProject(clip.project);
      }
      final inconsistent = source.copyWith(
        blockDefinitions: [d.revise(name: 'Changed', revisionId: d.revisionId)],
      );
      expect(reopened.copySheetFrom(inconsistent, 's'), isFalse);
      expect(reopened.project.sameContent(fresh), isTrue);
    },
  );

  test('a round trip maps pinned and active revisions as one variant', () {
    for (final rename in [false, true]) {
      for (final collision in [false, true]) {
        final home = _placed();
        final d = home.blockDefinitions.single;
        final local = d.revise(familyId: 'foreign', variantId: 'foreign-A');
        final destination = emptyBlockProject().copyWith(
          blockDefinitions: [local],
          articles: [
            if (collision)
              Article(
                id: d.revisionId,
                name: 'Taken',
                unit: QuantityUnit.piece,
              ),
          ],
        );
        final adopted = BlockTransferIndex(
          destination,
        ).resolve(BlockDefinition.decode(d.encode()), adopt: local);
        final other =
            ProjectEngine(destination)
              ..edit([DefineBlock(adopted, basedOn: local.revisionId)])
              ..edit([
                InsertBlock(
                  's',
                  adopted.revisionId,
                  const SymbolTransform(origin: Vec2(200, 200)),
                ),
              ]);
        final newer = adopted.revise(name: rename ? 'Cooling' : d.name);
        other.edit([DefineBlock(newer, basedOn: adopted.revisionId)]);
        final from = EcadProject.fromJson(
          jsonDecode(jsonEncode(other.project)),
        );
        final app = EditorController(
          initialProject: home,
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        final receiver = ProjectEngine(home);
        for (var pass = 0; pass < 2; pass++) {
          expect(app.copySheetFrom(from, 's'), isTrue, reason: app.status);
          expect(app.project.blockDefinitions.single, same(d));
          expect(app.sheet.blocks.single.revisionId, d.revisionId);
          final paste = _fragment(from, from.pages.single).prepare(
            project: receiver.project,
            target: receiver.project.pages.single,
            sessionId: 'new',
            instanceId: 'app',
            generation: 0,
          );
          receiver.edit(paste.commandsAt(Vec2(500 + 200.0 * pass, 300)));
          expect(receiver.project.blockDefinitions.single, same(d));
          expect(
            receiver.project.pages.single.blocks.last.revisionId,
            d.revisionId,
          );
        }
        other.edit([
          UpdateBlock([from.pages.single.blocks.single.id]),
        ]);
        final refreshed = EcadProject.fromJson(
          jsonDecode(jsonEncode(other.project)),
        );
        for (var pass = 0; pass < 2; pass++) {
          expect(app.copySheetFrom(refreshed, 's'), isTrue, reason: app.status);
          final added = _fragment(refreshed, refreshed.pages.single).prepare(
            project: receiver.project,
            target: receiver.project.pages.single,
            sessionId: 'new',
            instanceId: 'app',
            generation: 0,
          );
          receiver.edit(added.commandsAt(Vec2(500 + 200.0 * pass, 500)));
          for (final (project, instance) in [
            (app.project, app.sheet.blocks.single),
            (receiver.project, receiver.project.pages.single.blocks.last),
          ]) {
            expect(project.latestBlocks.values.single, same(d));
            expect(project.blockDefinitions, hasLength(2));
            expect(
              project.blockRevision(instance.revisionId).revisionKey,
              newer.revisionKey,
            );
          }
        }

        final ambiguous = home.copyWith(
          blockDefinitions: [
            d,
            newer.revise(name: 'Local', revisionId: newer.revisionId),
          ],
        );
        expect(
          () => BlockTransferIndex(ambiguous).targetsFor([adopted, newer]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'block_name_conflict',
            ),
          ),
        );
      }
    }
  });

  test(
    'an exact source revision wins even when both variants have a local match',
    () {
      final original = _placed();
      final a = original.blockDefinitions.single;
      final b = a.revise(
        name: 'Independent',
        familyId: 'b',
        variantId: 'other',
      );
      final home = original.copyWith(blockDefinitions: [a, b]);
      final renamed = b.revise(name: a.name);
      final target = emptyBlockProject().copyWith(
        blockDefinitions: [b, renamed],
      );
      final adopted = BlockTransferIndex(target).resolve(a, adopt: renamed);
      final foreign =
          ProjectEngine(target)
            ..edit([DefineBlock(adopted, basedOn: renamed.revisionId)])
            ..edit([
              InsertBlock(
                's',
                adopted.revisionId,
                const SymbolTransform(origin: Vec2(200, 200)),
              ),
            ]);
      final from = foreign.project;
      final app = EditorController(
        initialProject: home,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      final receiver = ProjectEngine(home);
      for (var pass = 0; pass < 2; pass++) {
        expect(app.copySheetFrom(from, 's'), isTrue, reason: app.status);
        final paste = _fragment(from, from.pages.single).prepare(
          project: receiver.project,
          target: receiver.project.pages.single,
          sessionId: 'new',
          instanceId: 'app',
          generation: 0,
        );
        receiver.edit(paste.commandsAt(Vec2(500 + 200.0 * pass, 300)));
        for (final (project, instance) in [
          (app.project, app.sheet.blocks.single),
          (receiver.project, receiver.project.pages.single.blocks.last),
        ]) {
          expect(project.blockDefinitions, home.blockDefinitions);
          expect(instance.revisionId, a.revisionId);
        }
      }
    },
  );

  test(
    'adoption retains the full source identity and compares JSON structurally',
    () {
      final d = blockLibrary().blockDefinitions.single;
      final local = d.revise(name: 'Čerpadlo');
      final source = d.revise(
        name: 'čerpadlo',
        variant: 'a',
        familyId: 'foreign',
        variantId: 'other',
      );
      final target = emptyBlockProject().copyWith(
        blockDefinitions: [local],
        articles: [
          Article(
            id: source.revisionId,
            name: 'Taken',
            unit: QuantityUnit.piece,
          ),
        ],
      );
      final imported = BlockDefinition.decode(source.encode());
      final conflict = target.blockConflictFor(imported);
      expect(conflict, local);
      final adopted = BlockTransferIndex(
        target,
      ).resolve(imported, adopt: conflict);
      expect(adopted.revisionKey, source.revisionKey);
      expect(adopted.revisionId, isNot(source.revisionId));
      expect(
        (adopted.familyId, adopted.variantId),
        (local.familyId, local.variantId),
      );
      final engine = ProjectEngine(target)
        ..edit([DefineBlock(adopted, basedOn: local.revisionId)]);
      final project = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      final index = BlockTransferIndex(project);
      final package = jsonDecode(source.encode());
      final def = package['definition'];
      final pins = def['pins'] as Map;
      expect(pins.length, greaterThan(1));
      def['pins'] = Map.fromEntries(pins.entries.toList().reversed);
      final reordered = BlockDefinition.decode(jsonEncode(package));
      expect(reordered.same(imported), isTrue);
      final second = index.resolve(reordered);
      expect(index.contains(second), isTrue);
      expect(second, same(project.blockDefinitions.last));
      expect(project.blockDefinitions, hasLength(2));
      final distinct = second.revise(
        name: 'Copy',
        familyId: 'new-family',
        variantId: 'new-variant',
      );
      expect(distinct.revisionKey, (
        distinct.familyId,
        distinct.variantId,
        distinct.revisionId,
      ));
      expect(index.contains(distinct), isFalse);
      def['parameters'] = (def['parameters'] as List).reversed.toList();
      expect(
        () => index.resolve(BlockDefinition.decode(jsonEncode(package))),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'block_name_conflict',
          ),
        ),
      );
      final next = index.resolve(source.revise(name: 'New'));
      expect(
        (next.familyId, next.variantId),
        (local.familyId, local.variantId),
      );
      engine.undo();
      expect(engine.project.sameContent(target), isTrue);
      engine.redo();
      expect(engine.project.sameContent(project), isTrue);
    },
  );

  test(
    'only pinned history travels with the active name in either sheet order',
    () {
      final engine = ProjectEngine(_placed());
      final pinned = engine.project.blockDefinitions.single;
      final latest = pinned.revise(name: 'New');
      final other = pinned.revise(familyId: 'other', variantId: 'another');
      engine.edit([
        DefineBlock(latest, basedOn: pinned.revisionId),
        DefineBlock(other),
        AddSheet(Sheet(id: 't', number: '2', name: 'Other')),
      ]);
      engine.edit([
        InsertBlock(
          't',
          other.revisionId,
          const SymbolTransform(origin: Vec2(200, 200)),
        ),
      ]);
      final source = engine.project;
      for (final order in [source.pages, source.pages.reversed]) {
        final app = EditorController(
          initialProject: emptyBlockProject(),
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        final clip = ProjectEngine(emptyBlockProject());
        for (final (i, page) in [...order, ...order].indexed) {
          expect(
            app.copySheetFrom(source, page.id),
            isTrue,
            reason: app.status,
          );
          final prepared = _fragment(source, page).prepare(
            project: clip.project,
            target: clip.project.pages.single,
            sessionId: 'other',
            instanceId: 'app',
            generation: 0,
          );
          clip.edit(prepared.commandsAt(Vec2(100.0 + 300 * i, 300)));
          for (final current in [app.project, clip.project]) {
            expect(
              current.pages.last.blocks.last.revisionId,
              page.blocks.single.revisionId,
            );
            if (i > 0) {
              expect(current.blockDefinitions, hasLength(3));
              expect(
                current.latestBlocks[pinned.variantId]!.revisionId,
                latest.revisionId,
              );
              expect(current.latestBlocks[other.variantId]!.name, pinned.name);
            }
            requireValidProject(current);
          }
        }
        final beforeUndo = app.project;
        app.undo();
        app.redo();
        expect(app.project.sameContent(beforeUndo), isTrue);
      }
      final local = pinned.revise(name: 'Local');
      final localApp = EditorController(
        initialProject: emptyBlockProject().copyWith(blockDefinitions: [local]),
        autosaveEnabled: false,
      );
      addTearDown(localApp.dispose);
      expect(localApp.copySheetFrom(source, 's'), isTrue);
      expect(localApp.project.blockDefinitions.map((d) => d.revisionId), [
        pinned.revisionId,
        local.revisionId,
      ]);
    },
  );

  test('historical names cannot reserve the active name of another block', () {
    final original = _placed();
    final d = original.blockDefinitions.single;
    final incoming = d.revise(name: 'Reserve');
    final source =
        ProjectEngine(original)
          ..edit([DefineBlock(incoming, basedOn: d.revisionId)])
          ..execute([
            UpdateBlock([original.pages.single.blocks.single.id]),
          ]);
    final reserve = d.revise(name: 'Reserve', familyId: 'f2', variantId: 'v2');
    final target = ProjectEngine(
      emptyBlockProject().copyWith(blockDefinitions: [d, reserve]),
    )..edit([
      InsertBlock(
        's',
        reserve.revisionId,
        const SymbolTransform(origin: Vec2(200, 200)),
      ),
    ]);
    final page = target.project.pages.single;
    final save = SaveBlock('s', page.blocks.single.id);
    ProjectEngine(target.project).execute([save]);
    final app = EditorController(
      initialProject: target.project,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    expect(app.copySheetFrom(source.project, 's'), isTrue, reason: app.status);
    expect(app.sheet.blocks.single.revisionId, incoming.revisionId);
    expect(app.project.latestBlocks[d.variantId]!.name, 'Pump');
    final updated = ProjectEngine(app.project)..execute([save]);
    expect(updated.project.latestBlocks[reserve.variantId]!.name, 'Reserve');
    expect(
      updated.project.latestBlocks[reserve.variantId]!.revisionId,
      isNot(reserve.revisionId),
    );
    requireValidProject(updated.project);
  });

  test(
    'a sheet can carry a historical name already in use at the destination',
    () {
      final source = ProjectEngine(_placed());
      final old = source.project.blockDefinitions.single;
      final active = old.revise(name: 'New');
      source.edit([DefineBlock(active, basedOn: old.revisionId)]);
      source.edit([
        InsertBlock(
          's',
          active.revisionId,
          const SymbolTransform(origin: Vec2(500, 200)),
        ),
      ]);
      final local = old.revise(familyId: 'f2', variantId: 'v2');
      final target = emptyBlockProject().copyWith(blockDefinitions: [local]);
      final app = EditorController(
        initialProject: target,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      expect(
        app.copySheetFrom(source.project, 's'),
        isTrue,
        reason: app.status,
      );
      expect(
        app.sheet.blocks.map((b) => b.revisionId),
        unorderedEquals([old.revisionId, active.revisionId]),
      );
      expect(
        app.project.latestBlocks[old.variantId]!.revisionId,
        active.revisionId,
      );
      expect(app.project.latestBlocks[local.variantId]!.name, old.name);
      requireValidProject(app.project);
    },
  );

  testWidgets(
    'a cut restores its deleted definition together with the original instance',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      var text = '';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          text = (call.arguments as Map)['text'] as String;
        }
        if (call.method == 'Clipboard.getData') return {'text': text};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final source = _placed();
      final app = EditorController(
        initialProject: source,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      app.selectAll();
      await app.copySelectionToClipboard(cut: true);
      expect(app.sheet.blocks, isEmpty, reason: app.status);
      expect(
        app.confirmBlockEdit([
          DeleteBlock(source.blockDefinitions.single.variantId),
        ], () => l10n.libraryRemove),
        isTrue,
        reason: app.status,
      );
      final before = app.project;
      expect(before.blockDefinitions, isEmpty);
      await app.beginClipboardPaste(inPlace: true);
      expect(app.sheet.blocks, hasLength(1), reason: app.status);
      expect(
        app.sheet.blocks.single.toJson(),
        source.pages.single.blocks.single.toJson(),
      );
      expect(
        app.project.blockDefinitions.single.same(
          source.blockDefinitions.single.portable,
        ),
        isTrue,
      );
      app.undo();
      expect(app.project.sameContent(before), isTrue);
    },
  );

  test(
    'recapture and additional pasted text preserve the distinction between literals and bindings',
    () {
      final library = blockLibrary();
      final src = library.blockDefinitions.single;
      final raw = {
        'coil': BlockTextTemplate(['', ''], ['RAW']),
      };
      final d = src.revise(
        source: BlockDefinition.withText(src.source, raw),
        parameters: const [
          BlockParameter('RAW', BlockValue.text, initial: r'${V}'),
        ],
        templates: raw,
      );
      final e = ProjectEngine(
        emptyBlockProject().copyWith(blockDefinitions: [d]),
      );
      e.edit([
        InsertBlock(
          's',
          d.revisionId,
          const SymbolTransform(origin: Vec2(200, 200)),
        ),
      ]);
      final placed = e.project.pages.single.blocks.single;
      e.execute([SaveBlock('s', placed.id)]);
      final captured = BlockDefinition.capture(
        e.project,
        e.project.pages.single,
        {placed.ids['pin']!},
        name: 'Second',
        variant: 'B',
      );
      expect(captured.parameters.single.key, 'RAW');
      expect(captured.templates[placed.ids['coil']]!.parameters, ['RAW']);
      expect(
        captured
            .render(captured.resolve({}), 'en')
            .data
            .components
            .single
            .description,
        r'${V}',
      );
      final target = ProjectEngine(_placed(label: true));
      final page = target.project.pages.single;
      final b = page.blocks.single;
      final label = page.graphics.single;
      target.edit([UpdateGraphic('s', label.copyWith(text: r'${V}'))]);
      final fragment = SchematicFragment.decode(
        SchematicFragment.capture(
          project: target.project,
          sheet: target.project.pages.single,
          selectedIds: {label.id},
          sessionId: 'session',
          instanceId: 'app',
          generation: 0,
        ).encode(),
      );
      final paste = fragment.prepare(
        project: target.project,
        target: target.project.pages.single,
        sessionId: 'new',
        instanceId: 'app',
        generation: 0,
      );
      target.edit(paste.commandsAt(const Vec2(500, 400)));
      final copy = target.project.pages.single.graphics.last;
      expect(copy.id, isNot(label.id));
      expect(copy.text, r'${V}');
      final save = SaveBlock('s', b.id, members: {copy.id});
      try {
        expandBlock(target.project, save);
        fail('Edited label needs confirmation');
      } on BlockTextConflict catch (error) {
        expect(error.id, label.id);
        target.edit([save.confirm(error.keep())]);
      }
      final saved = BlockDefinition.decode(
        target.project.blockDefinitions.last.encode(),
      );
      expect(saved.templates.containsKey(copy.id), isFalse);
      final sheet = saved.render({'V': '48'}, 'en').sheet;
      expect(sheet.graphicById(copy.id)!.text, r'${V}');
      expect(sheet.graphicById(label.id)!.text, 'Voltage 48 V');
      final beforeUndo = jsonEncode(target.project.toJson());
      target.undo(confirmBlockText: (effect) => effect.confirm());
      target.redo(confirmBlockText: (effect) => effect.confirm());
      expect(
        jsonEncode(
          target.project
              .copyWith(revision: target.project.revision - 2)
              .toJson(),
        ),
        beforeUndo,
      );
    },
  );

  testWidgets(
    'definition editing keeps parameters whole in descriptions and drawing labels',
    (tester) async {
      final initial = _placed(label: true);
      final app = await _openLibrary(tester, initial);
      await _tap(tester, find.text(l10n.editBlockDefinition));
      expect(find.widgetWithText(Chip, r'${V}'), findsNWidgets(2));
      for (final (id, prefix) in [
        ('coil', 'Main cooling Pump '),
        ('label', 'Main cooling Voltage '),
      ]) {
        final left = find.byKey(ValueKey(('blockText', id, 0)));
        await tester.ensureVisible(left);
        await tester.enterText(left, prefix);
        await tester.enterText(
          find.byKey(ValueKey(('blockText', id, 1))),
          ' V DC',
        );
      }
      await _tap(tester, find.text(l10n.libraryChanges));
      expect(find.text(l10n.blockDefinitionPreview), findsOneWidget);
      expect(find.text(l10n.blockInstanceUpdateHint), findsOneWidget);
      expect(find.text(l10n.blockDefinitionSaved), findsNothing);
      expect(find.textContaining(r'Main cooling Pump ${V} V DC'), findsWidgets);
      expect(app.project, same(initial));
      await _tap(tester, find.text(l10n.apply));
      expect(app.project.components.single.description, 'Pump 12 V');
      expect(app.sheet.graphics.single.text, 'Voltage 12 V');
      final revision = app.project.blockDefinitions.last;
      expect(
        revision.source.data.components.single.description,
        r'Main cooling Pump ${V} V DC',
      );
      expect(
        revision.source.sheet.graphics.single.text,
        r'Main cooling Voltage ${V} V DC',
      );
      final updated = ProjectEngine(app.project)..edit([
        UpdateBlock([app.sheet.blocks.single.id], values: {'V': '48'}),
      ]);
      expect(
        updated.project.components.single.description,
        'Main cooling Pump 48 V DC',
      );
      expect(
        updated.project.pages.single.graphics.single.text,
        'Main cooling Voltage 48 V DC',
      );
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  test(
    'capturing a linked selection preserves the rendered text for every field',
    () {
      final exporter = ProjectExportService();
      String printSheet(EcadProject project) => exporter
          .svg(project)
          .replaceAll(
            'data-device="${project.pages.single.devices.single.id}"',
            'data-device="member"',
          )
          .replaceAll(RegExp('data-graphic="[^"]+"'), 'data-graphic="label"');
      const texts = [null, r'Local ${V}', '22e-9', '', 'Žárovka Ω'];
      for (final description in texts) {
        for (final label in texts) {
          final base = _placed(label: true);
          final sheet = base.pages.single;
          final member = base.components.single,
              graphic = sheet.graphics.single;
          final source = _editText(base, description, label);
          final captured = BlockDefinition.capture(
            source,
            source.pages.single,
            {sheet.devices.single.id, graphic.id},
            name: 'Copy',
            variant: 'B',
          );
          final d = BlockDefinition.decode(captured.encode());
          expect(d.initialOverrides, {
            if (description != null) member.id: description,
            if (label != null) graphic.id: label,
          });
          expect(d.templates.keys, unorderedEquals([member.id, graphic.id]));
          final expected = BlockDefinition.textFields(source);
          final rendered = d.render(d.resolve({}), source.documentLanguage);
          expect(BlockDefinition.textFields(rendered.data), expected);
          final target = ProjectEngine(
            emptyBlockProject().copyWith(blockDefinitions: [d]),
          );
          target.edit([
            InsertBlock(
              's',
              d.revisionId,
              SymbolTransform(origin: d.source.anchor),
            ),
          ]);
          expect(printSheet(target.project), printSheet(source));
          final b = target.project.pages.single.blocks.single;
          Map<String, String> printed() {
            final fields = BlockDefinition.textFields(target.project);
            return {for (final k in expected.keys) k: fields[b.ids[k]]!};
          }

          expect(printed(), expected);
          target.edit([
            UpdateBlock([b.id], values: {'V': '48'}),
          ]);
          expect(printed(), {
            member.id: description ?? 'Pump 48 V',
            graphic.id: label ?? 'Voltage 48 V',
          });
          target.undo(confirmBlockText: (effect) => effect.confirm());
          expect(printed(), expected);
        }
      }
    },
  );

  testWidgets(
    'removing a block label previews the lost print before applying',
    (tester) async {
      const local = 'Local drawing text';
      final initial = _editText(_placed(label: true), null, local);
      final app = await _openEditor(tester, initial);
      app.select({initial.pages.single.graphics.single.id});
      await tester.pumpAndSettle();
      for (final choice in [l10n.cancel, l10n.apply]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.delete);
        await tester.pumpAndSettle();
        expect(find.textContaining(l10n.blockPrintedText), findsOneWidget);
        expect(find.textContaining('“$local” → —'), findsOneWidget);
        expect(app.project, same(initial));
        await _tap(tester, find.text(choice));
      }
      expect(app.sheet.graphics, isEmpty);
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
      app.redo();
      expect(app.sheet.graphics, isEmpty);
    },
  );

  testWidgets('capture never stores the expansion hidden by a local label', (
    tester,
  ) async {
    final library = longLabelLibrary(9, local: 'Local label');
    final engine = ProjectEngine(library)..edit([
      InsertBlock(
        's',
        library.blockDefinitions.single.revisionId,
        const SymbolTransform(origin: Vec2(200, 200)),
      ),
    ]);
    final app = await _openEditor(tester, engine.project);
    app.selectAll();
    await _tap(tester, find.widgetWithText(Tab, 'Značky'));
    await _tap(tester, find.byTooltip(l10n.linkedBlocks));
    await _tap(tester, find.text(l10n.blockCapture));
    await tester.enterText(find.byType(TextFormField).first, 'Captured');
    await _tap(tester, find.text(l10n.libraryChanges));
    await _tap(tester, find.text(l10n.apply));
    final files = ProjectPersistence();
    final saved = await files.prepareProject(app.project);
    final reopened = files.decode(saved.source);
    expect(reopened.sameContent(app.project), isTrue);
    expect(reopened.blockDefinitions, hasLength(2));
    final d = reopened.blockDefinitions.last;
    final copy = BlockDefinition.decode(d.encode());
    expect(copy.same(d.portable), isTrue);
    final label = reopened.pages.single.graphics.single;
    expect(copy.initialOverrides[label.id], 'Local label');
    expect(copy.initialRenderings[label.id]!.toJson(), {'language': 'cs'});
    app.undo();
    expect(app.project.sameContent(engine.project), isTrue);
  });

  testWidgets(
    'capture shows and retains both local texts before confirmation',
    (tester) async {
      final source = _placed(label: true);
      const label = r'Local drawing ${V}', description = r'Local ${V}';
      final initial = _editText(source, description, label);
      final app = await _openEditor(tester, initial);
      app.selectAll();
      await _tap(tester, find.widgetWithText(Tab, 'Značky'));
      await _tap(tester, find.byTooltip(l10n.linkedBlocks));
      await _tap(tester, find.text(l10n.blockCapture));
      await tester.enterText(find.byType(TextFormField).first, 'Captured');
      for (final value in [description, label]) {
        expect(find.text(l10n.blockCapturedOverride(value)), findsOneWidget);
      }
      await _tap(tester, find.text(l10n.libraryChanges));
      expect(app.project, same(initial));
      await _tap(tester, find.text(l10n.apply));
      final d = app.project.blockDefinitions.last;
      expect(d.textOrigins.keys, unorderedEquals(d.initialOverrides.keys));
      expect(d.textOrigins.values.map((o) => o.instanceId).toSet(), {
        initial.pages.single.blocks.single.id,
      });
      expect(
        BlockDefinition.textFields(d.render(d.resolve({}), 'en').data),
        BlockDefinition.textFields(initial),
      );
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  testWidgets(
    'a prefix on the canvas is published only when entered around the token',
    (tester) async {
      const prefix = 'Main cooling Pump ';
      final source = _placed();
      final initial = _editText(source, '${prefix}12 V');
      final app = await _openLibrary(tester, initial);
      await _tap(tester, find.byTooltip(l10n.blockSaveBack));
      final left = find.byKey(
        ValueKey(('blockText', initial.components.single.id, 0)),
      );
      expect(tester.widget<TextFormField>(left).initialValue, 'Pump ');
      expect(find.widgetWithText(Chip, r'${V}'), findsOneWidget);
      await tester.enterText(left, prefix);
      await tester.pumpAndSettle();
      await _tap(tester, find.text(l10n.blockUseTemplate));
      expect(app.project, same(initial));
      expect(find.textContaining(r'Main cooling Pump ${V} V'), findsWidgets);
      await _tap(tester, find.text(l10n.apply));
      final d = app.project.blockDefinitions.last;
      expect(
        d.source.data.components.single.description,
        r'Main cooling Pump ${V} V',
      );
      expect(
        d.render({'V': '48'}, 'en').data.components.single.description,
        'Main cooling Pump 48 V',
      );
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  testWidgets(
    'changing an exponent cannot save until a separate text choice is confirmed',
    (tester) async {
      const edited = 'Pump 12e-3 V';
      final source = _placed();
      final initial = _editText(source, edited);
      final app = await _openLibrary(tester, initial);
      await _tap(tester, find.byTooltip(l10n.blockSaveBack));
      expect(find.text(edited), findsOneWidget);
      expect(find.text(l10n.apply), findsNothing);
      await _tap(tester, find.text(l10n.cancel).last);
      expect(app.project, same(initial));
      expect(app.undoHistory, isEmpty);
      await _tap(tester, find.byTooltip(l10n.blockSaveBack));
      await _tap(tester, find.text(l10n.blockKeepLiteral));
      expect(app.project, same(initial));
      await _tap(tester, find.text(l10n.apply));
      expect(
        app
            .project
            .blockDefinitions
            .last
            .source
            .data
            .components
            .single
            .description,
        edited,
      );
      expect(app.sheet.blocks.single.values['V'], '12');
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  testWidgets(
    'a provider cannot choose fixed text or send operations outside its schema',
    (tester) async {
      final source = _placed();
      final initial = _editText(source, 'Pump 36 V, previously 12 V.');
      final action = {
        'op': 'save_block',
        'instanceId': initial.pages.single.blocks.single.id,
      };
      var requests = 0;
      final client = MockClient((request) async {
        final schema = jsonDecode(request.body)['format'];
        expect(jsonEncode(schema), isNot(contains('save_block')));
        requests++;
        return http.Response(
          jsonEncode({
            'message': {
              'content': jsonEncode({
                'label': 'Save',
                'message': 'Save',
                'actions': [
                  {
                    ...action,
                    if (requests == 1)
                      'literalText': [initial.components.single.id],
                  },
                ],
              }),
            },
          }),
          200,
        );
      });
      addTearDown(client.close);
      final app = await _openEditor(
        tester,
        initial,
        assistant: AssistantService(httpClient: client),
      );
      app.useOllama = true;
      for (var i = 1; i <= 2; i++) {
        await tester.runAsync(
          () => app.sendPrompt('Save a new block revision'),
        );
        await tester.pumpAndSettle();
        expect(requests, i);
        expect(
          app.conversation.last.text,
          contains(l10n.ollamaInvalidProposal),
        );
        expect(app.proposal, isNull);
        expect(app.blockReviewId, isNull);
        expect(find.text(l10n.applyChanges), findsNothing);
        app.applyProposal();
        expect(app.project, same(initial));
        expect(app.undoHistory, isEmpty);
      }
      final local = app.assistant.fromActions(
        [action],
        project: initial,
        sheetId: 's',
      );
      expect(local.canApply, isFalse);
      expect(local.code, 'block_text_conflict');
      expect(local.reviewInstanceId, action['instanceId']);
      for (final choice in ['literalText', 'preserveText', 'templates']) {
        final rejected = app.assistant.fromActions(
          [
            {
              ...action,
              choice: [initial.components.single.id],
            },
          ],
          project: initial,
          sheetId: 's',
        );
        expect(rejected.code, 'invalid_schema');
        expect(rejected.commands, isEmpty);
        expect(rejected.reviewInstanceId, isNull);
      }
    },
  );

  test(
    'applying an unrelated proposal cannot decide a pending text conflict',
    () async {
      final source = _placed();
      final initial = _editText(source, 'Pump 12e-3 V');
      final app = EditorController(
        initialProject: initial,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await app.sendPrompt('Add fuse F9');
      final pending = app.proposal!;
      final id = app.sheet.blocks.single.id;
      final prompt = jsonEncode({
        'baseRevision': initial.revision,
        'actions': [
          {'op': 'save_block', 'instanceId': id},
        ],
      });
      await app.sendPrompt('Try $prompt');
      expect(app.blockReviewId, id);
      expect(app.proposal, same(pending));
      app.applyProposal();
      expect(
        app.project.blockDefinitions.single,
        initial.blockDefinitions.single,
      );
      expect(app.project.components, hasLength(2));
      expect(
        app.project.componentById(initial.components.single.id)!.description,
        'Pump 12e-3 V',
      );
      expect(app.blockReviewId, isNull);
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  testWidgets(
    'a read-only preview offers separate decisions for the drawing and component',
    (tester) async {
      final source = _placed(label: true);
      final page = source.pages.single;
      final initial = _editText(source, 'Local note 12 V', 'Voltage 12e-3 V');
      final app = await _openEditor(tester, initial);
      final action = {'op': 'save_block', 'instanceId': page.blocks.single.id};
      final prompt = jsonEncode({
        'baseRevision': initial.revision,
        'actions': [action],
      });
      await tester.runAsync(() => app.sendPrompt('Try $prompt'));
      await tester.pumpAndSettle();
      final response = jsonDecode(app.conversation.last.text);
      expect(response['valid'], isFalse);
      expect(response['confirmation']['edited'], 'Voltage 12e-3 V');
      expect(app.proposal, isNull);
      expect(find.text(l10n.applyChanges), findsNothing);
      app.applyProposal();
      expect(app.project, same(initial));
      await _tap(tester, find.text(l10n.blockReviewText));
      expect(find.text('Voltage 12e-3 V'), findsOneWidget);
      await _tap(tester, find.text(l10n.blockKeepBinding));
      expect(find.text('Local note 12 V'), findsOneWidget);
      expect(app.project, same(initial));
      await _tap(tester, find.text(l10n.blockKeepLiteral));
      expect(app.project, same(initial));
      await _tap(tester, find.text(l10n.apply));
      expect(app.blockReviewId, isNull);
      final d = app.project.blockDefinitions.last;
      expect(d.source.sheet.graphics.single.text, r'Voltage ${V} V');
      expect(d.source.data.components.single.description, 'Local note 12 V');
      expect(app.sheet.graphics.single.text, 'Voltage 12e-3 V');
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
      expect(app.blockReviewId, isNull);
    },
  );

  testWidgets(
    'a disputed binding defaults to keeping the template through review',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const edited = 'Pump 36 V, previously 12 V.';
      final source = _placed();
      final initial = _editText(source, edited);
      final app = EditorController(
        initialProject: initial,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(Tab, 'Značky'));
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.byTooltip(l10n.blockSaveBack));
      expect(find.text(edited), findsOneWidget);
      expect(find.text(l10n.blockKeepLiteral), findsOneWidget);
      final keep = find.widgetWithText(FilledButton, l10n.blockKeepBinding);
      expect(tester.widget<FilledButton>(keep).autofocus, isTrue);
      await tap(keep);
      expect(app.project, same(initial));
      expect(find.textContaining(r'Pump ${V} V'), findsWidgets);
      await tap(find.text(l10n.apply));
      expect(
        app
            .project
            .blockDefinitions
            .last
            .source
            .data
            .components
            .single
            .description,
        r'Pump ${V} V',
      );
      expect(app.project.components.single.description, edited);
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
    },
  );

  test(
    '300 linked instances on 300 sheets preview off the event loop and commit as one checked batch',
    () async {
      final source = manyBlockSheets(300);
      final engine = ProjectEngine(source);
      final update = UpdateBlock(source.pages.map((p) => p.blocks.single.id));
      var ticks = 0;
      final timer = Timer.periodic(
        const Duration(milliseconds: 10),
        (_) => ticks++,
      );
      addTearDown(timer.cancel);
      final watch = Stopwatch()..start();
      final review = await prepareBlockUpdate(source, update, BlockReview.new);
      watch.stop();
      timer.cancel();
      expect(ticks, greaterThan(0));
      expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
      expect(review.commands, hasLength(600));
      expect(review.changes.members, hasLength(300));
      expect(review.changes.drawing, isEmpty);
      expect(engine.project, same(source));
      expect(() => review.commands.clear(), throwsUnsupportedError);
      final other = ProjectEngine(source.copyWith(name: 'Different'));
      expect(
        () => other.execute(review.commands, expectedRevision: source.revision),
        throwsA(isA<EcadException>()),
      );
      watch
        ..reset()
        ..start();
      expect(review.effects, hasLength(300));
      engine.execute(
        review.commands,
        confirmBlockText: (effect) => effect.confirm(),
        expectedRevision: source.revision,
        validateCandidate:
            (candidate) =>
                checkSchematicPlacement(source, candidate, review.commands),
      );
      watch.stop();
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(
        engine.project.components.where(
          (c) => c.description == 'Main pump 24 V',
        ),
        hasLength(300),
      );
      expect(engine.project.revision, source.revision + 1);
      expect(
        engine.undo(confirmBlockText: (effect) => effect.confirm()),
        isTrue,
      );
      expect(engine.project.sameContent(source), isTrue);
      expect(engine.canUndo, isFalse);
      expect(
        () =>
            engine.execute(review.commands, expectedRevision: source.revision),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'stale_revision'),
        ),
      );
    },
  );

  test(
    'block review reports the shape of a pinned drawing and the wire route with unchanged endpoints',
    () {
      final symbol = CustomSymbol(
        key: 'local',
        name: 'Coil',
        revision: 1,
        drawing: definitionFor(DeviceKind.coil),
      );
      final pair = [
        for (var i = 1; i <= 2; i++)
          createBuiltinComponent(
            componentId: 'c$i',
            deviceId: 'd$i',
            kind: DeviceKind.coil,
            designation: '-K$i',
            position: Vec2(i * 200.0, i * 200.0),
            snapshot: symbol,
          ),
      ];
      EcadProject version(int scale, double via) {
        final ports = symbol.definition.ports;
        return emptyBlockProject().copyWith(
          components: [for (final v in pair) v.component],
          pages: [
            emptyBlockProject().pages.single.copyWith(
              devices: [
                for (final v in pair)
                  v.device.copyWith(
                    symbol: BuiltinSymbolSpec(
                      kind: DeviceKind.coil,
                      bindings: (v.device.symbol as BuiltinSymbolSpec).bindings,
                      snapshot: symbol.copyWith(scale: scale),
                    ),
                  ),
              ],
              wires: [
                Wire(
                  id: 'w',
                  from: TerminalRef(deviceId: 'd1', portId: ports.last.id),
                  to: TerminalRef(deviceId: 'd2', portId: ports.first.id),
                  waypoints: [Vec2(300, via)],
                ),
              ],
            ),
          ],
        );
      }

      final before = version(1, 280);
      final route = BlockReview(before, version(1, 320)).drawing;
      expect(route.single, contains(l10n.blockRoute));
      expect(route.single, contains('320'));
      final geometry = BlockReview(before, version(2, 280)).drawing;
      expect(
        geometry.where((s) => s.contains(l10n.blockGeometryChanged)),
        hasLength(2),
      );
      expect(geometry.first, contains('${l10n.symbolScale} 1 → 2'));
    },
  );

  testWidgets(
    'large block dialogs show progress and review changes before one undoable edit',
    (tester) async {
      final original = manyBlockSheets(45);
      final app = await _openLibrary(tester, original);
      await tester.tap(find.widgetWithText(TextButton, l10n.blockRefreshAll));
      await tester.pump();
      expect(find.text(l10n.blockUpdating), findsOneWidget);
      await _waitForReview(tester);
      expect(find.textContaining('Main pump 24 V'), findsWidgets);
      expect(app.project, same(original));
      await tester.tap(find.text(l10n.apply));
      await tester.pumpAndSettle();
      expect(
        app.project.components.where((c) => c.description == 'Main pump 24 V'),
        hasLength(45),
      );
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  testWidgets(
    'a block review shows the new text size at unchanged coordinates before applying',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final base = emptyBlockProject();
      final text = DrawingElement(
        id: 'g',
        kind: DrawingKind.text,
        text: 'Pump',
        position: const Vec2(200, 100),
        width: 150,
        height: 30,
      );
      final template = base.copyWith(
        pages: [
          base.pages.single.copyWith(graphics: [text]),
        ],
      );
      final d = BlockDefinition.capture(
        template,
        template.pages.single,
        {'g'},
        name: 'Pump',
        variant: 'A',
      );
      final engine = ProjectEngine(base.copyWith(blockDefinitions: [d]));
      engine.edit([
        InsertBlock(
          's',
          d.revisionId,
          const SymbolTransform(origin: Vec2(300, 300)),
        ),
      ], expectedRevision: 0);
      final next = d.revise(
        source: SchematicSelection(
          d.source.data.copyWith(
            pages: [
              d.source.sheet.copyWith(graphics: [text.copyWith(fontSize: 24)]),
            ],
          ),
          d.source.anchor,
        ),
      );
      engine.execute([
        DefineBlock(next, basedOn: d.revisionId),
      ], expectedRevision: 1);
      final app = EditorController(
        initialProject: engine.project,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(Tab, 'Značky'));
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.widgetWithText(TextButton, l10n.blockRefreshAll));
      expect(
        find.textContaining('${l10n.graphicFontSize} 12 → 24'),
        findsOneWidget,
      );
      expect(app.sheet.graphics.single.fontSize, 12);
      await tap(find.text(l10n.apply));
      expect(app.sheet.graphics.single.fontSize, 24);
      app.undo();
      expect(app.sheet.graphics.single.fontSize, 12);
    },
  );

  test(
    'mirroring a complete mixed selection moves its label and keeps the instance pose',
    () {
      final library = blockLibrary();
      final d = library.blockDefinitions.single;
      final text = DrawingElement(
        id: 'caption',
        kind: DrawingKind.text,
        text: 'Pump',
        position: const Vec2(300, 100),
        width: 100,
        height: 30,
      );
      final mixed = d.revise(
        source: SchematicSelection(
          d.source.data.copyWith(
            pages: [
              d.source.sheet.copyWith(graphics: [text]),
            ],
          ),
          d.source.anchor,
        ),
      );
      final engine = ProjectEngine(library.copyWith(blockDefinitions: [mixed]));
      engine.edit([
        InsertBlock(
          's',
          mixed.revisionId,
          const SymbolTransform(origin: Vec2(500, 400)),
        ),
      ], expectedRevision: 0);
      final app = EditorController(
        initialProject: engine.project,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      final x = app.sheet.graphics.single.position.x;
      app.select({app.sheet.devices.single.id, app.sheet.graphics.single.id});
      app.mirrorSelection();
      expect(
        app.sheet.blocks.single.transform.mirrored,
        isTrue,
        reason: app.status,
      );
      expect(app.sheet.devices.single.mirrored, isTrue);
      expect(app.sheet.graphics.single.position.x, 1000 - x - text.width);
      app.undo();
      expect(app.project.sameContent(engine.project), isTrue);
    },
  );

  test(
    'clipboard, sheet duplication and transfer retain links with fresh member and article IDs',
    () {
      final original = _placed();
      final page = original.pages.single;
      final initial = page.blocks.single;
      void check(EcadProject project, Sheet sheet, Vec2 origin) {
        final clone = sheet.blocks.last;
        expect(clone.id, isNot(initial.id));
        expect(clone.revisionId, initial.revisionId);
        expect(
          clone.ids.values.toSet().intersection(initial.ids.values.toSet()),
          isEmpty,
        );
        expect(clone.transform.origin, origin);
        expect(clone.values['V'], '12');
        final component = project.componentById(clone.ids['coil']!)!;
        expect(component.articleId, clone.values['PART']);
        expect(project.articleById(component.articleId!)!.name, 'Pilot');
        expect(sheet.deviceById(clone.ids['pin']!)!.componentId, component.id);
        expect(project.blockDefinitions.single.revisionId, initial.revisionId);
        requireValidProject(project);
      }

      final fragment = SchematicFragment.capture(
        project: original,
        sheet: page,
        selectedIds: {page.devices.single.id},
        sessionId: 'session',
        instanceId: 'app',
        generation: 0,
      );
      for (final local in [true, false]) {
        final engine = ProjectEngine(local ? original : emptyBlockProject());
        final copy = SchematicFragment.decode(fragment.encode()).prepare(
          project: engine.project,
          target: engine.project.pages.single,
          sessionId: local ? 'session' : 'new',
          instanceId: 'app',
          generation: 0,
        );
        engine.edit(
          copy.commandsAt(const Vec2(500, 400)),
          expectedRevision: engine.project.revision,
        );
        check(
          engine.project,
          engine.project.pages.single,
          const Vec2(500, 400),
        );
        engine.undo(confirmBlockText: (effect) => effect.confirm());
        expect(engine.project.pages.single.blocks.length, local ? 1 : 0);
      }
      final app = EditorController(
        initialProject: original,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      expect(app.duplicateSheet(), isTrue, reason: app.status);
      check(app.project, app.sheet, initial.transform.origin);
      app.undo();
      expect(app.project.pages, hasLength(1));
      final imported = EditorController(
        initialProject: emptyBlockProject().copyWith(
          articles: [
            Article(
              id: initial.values['PART']! as String,
              name: 'Other',
              unit: QuantityUnit.piece,
            ),
          ],
        ),
        autosaveEnabled: false,
      );
      addTearDown(imported.dispose);
      expect(
        imported.copySheetFrom(original, page.id),
        isTrue,
        reason: imported.status,
      );
      check(imported.project, imported.sheet, initial.transform.origin);
      expect(
        imported.sheet.blocks.single.values['PART'],
        isNot(initial.values['PART']),
      );
      imported.undo();
      expect(imported.project.blockDefinitions, isEmpty);
      expect(imported.project.pages, hasLength(1));
      final template = SheetTemplates.capture(original, page, 'Pump');
      requireValidProject(SheetTemplate.fromJson(template.toJson()).content);
      final d = original.blockDefinitions.single;
      final conflict = emptyBlockProject().copyWith(
        blockDefinitions: [d.revise(name: 'Other', revisionId: d.revisionId)],
      );
      expect(
        () => fragment.prepare(
          project: conflict,
          target: conflict.pages.single,
          sessionId: 'new',
          instanceId: 'app',
          generation: 0,
        ),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'block_name_conflict',
          ),
        ),
      );
    },
  );

  test(
    'copying a sheet installs its named library and preserves snapshots on conflict in one undo step',
    () {
      final original = _placed();
      final pinned = original.pages.single.devices.single.snapshot!;
      final active = pinned.copyWith(scale: 2, revision: 2);
      final origin = original.copyWith(customSymbols: [active]);
      for (final local in [false, true]) {
        final target = emptyBlockProject().copyWith(
          customSymbols: [if (local) pinned],
        );
        final app = EditorController(
          initialProject: target,
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        expect(app.copySheetFrom(origin, 's'), isTrue, reason: app.status);
        final installed = app.project.customSymbol(pinned.key)!;
        expect(installed.library, 'Motors');
        expect(installed.revision, local ? 1 : 2);
        expect(app.sheet.devices.single.snapshot!.same(pinned), isTrue);
        app.undo();
        expect(app.project.sameContent(target), isTrue);
      }
    },
  );

  testWidgets(
    'empty text, omitted value and default are distinct at insertion and update',
    (tester) async {
      final library = blockLibrary();
      final d = library.blockDefinitions.single.revise(
        parameters: const [
          BlockParameter('V', BlockValue.text, initial: 'DEFAULT'),
        ],
      );
      final source = library.copyWith(blockDefinitions: [d]);
      final e = ProjectEngine(source)..edit([
        InsertBlock(
          's',
          d.revisionId,
          const SymbolTransform(origin: Vec2(200, 200)),
          values: {'V': 'OLD'},
        ),
      ]);
      final initial = e.project;
      final id = initial.pages.single.blocks.single.id;
      final unchanged = ProjectEngine(initial)..execute([
        UpdateBlock([id]),
      ]);
      expect(unchanged.project.components.single.description, 'Pump OLD V');
      final app = await _openLibrary(tester, initial);
      await _tap(tester, find.byTooltip(l10n.blockRefresh));
      await tester.enterText(find.byType(TextFormField).first, '');
      await _tap(tester, find.text(l10n.apply));
      expect(app.sheet.blocks.single.values['V'], '');
      expect(app.project.components.single.description, 'Pump  V');
      await _tap(tester, find.byTooltip(l10n.linkedBlocks));
      await _tap(tester, find.byTooltip(l10n.blockRefresh).last);
      await _tap(tester, find.byTooltip(l10n.blockUseDefault));
      await _tap(tester, find.text(l10n.apply));
      expect(app.sheet.blocks.single.values['V'], 'DEFAULT');
      await _tap(tester, find.byTooltip(l10n.linkedBlocks));
      await _tap(tester, find.widgetWithText(FilledButton, l10n.blockPlace));
      await tester.enterText(find.byType(TextFormField).first, '');
      await _tap(tester, find.text(l10n.libraryChanges));
      await _tap(tester, find.widgetWithText(FilledButton, l10n.blockPlace));
      expect(
        app.placeClipboard(const Vec2(600, 300)),
        isTrue,
        reason: app.status,
      );
      expect(app.sheet.blocks.last.values['V'], '');
      expect(app.project.components.last.description, 'Pump  V');
      app.undo();
      app.undo();
      app.undo();
      expect(app.project.sameContent(initial), isTrue);
      expect(
        () => d
            .revise(
              parameters: const [
                BlockParameter('V', BlockValue.text, required: true),
              ],
            )
            .resolve({'V': ''}),
        throwsA(
          isA<EcadException>().having((v) => v.code, 'code', 'block_parameter'),
        ),
      );
    },
  );

  testWidgets('Apply expands the current instance values in one step', (
    tester,
  ) async {
    final initial = placedTextBlock().project;
    final app = await _openLibrary(tester, initial);
    await _tap(tester, find.byTooltip(l10n.blockRefresh));
    await tester.enterText(find.byType(TextFormField).first, '27');
    expect(find.text(l10n.libraryChanges), findsNothing);
    await _tap(tester, find.text(l10n.apply));
    await _waitForReview(tester);
    await tester.pumpAndSettle();
    expect(find.text(l10n.blockReview), findsNothing);
    expect(app.sheet.blocks.single.values['V'], '27');
    expect(app.project.components.single.description, 'Pump 27 V');
    expect(app.sheet.graphics.single.text, 'Voltage [27]');
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.project.sameContent(initial), isTrue);
  });

  testWidgets(
    'restoring inheritance still requires review on the current revision',
    (tester) async {
      final initial = _editText(placedTextBlock().project, null, 'Local');
      final app = await _openLibrary(tester, initial);
      await _tap(tester, find.byTooltip(l10n.blockRefresh));
      await _tap(tester, find.text(l10n.blockRestoreText));
      await _tap(tester, find.text(l10n.libraryChanges));
      await _waitForReview(tester);
      expect(find.text(l10n.blockReview), findsOneWidget);
      expect(app.project, same(initial));
      await _tap(tester, find.text(l10n.apply));
      expect(app.sheet.blocks.single.textStates['label'], isNull);
      expect(app.undoHistory, hasLength(1));
    },
  );

  testWidgets('decimal underflow stops the form before a preview', (
    tester,
  ) async {
    final initial = _placed();
    final app = await _openLibrary(tester, initial);
    await _tap(tester, find.byTooltip(l10n.blockRefresh));
    final input = find.byType(TextFormField).first;
    await tester.enterText(input, '1,25e-325');
    await _tap(tester, find.text(l10n.apply));
    expect(
      find.text(
        Msg.blockDecimalInvalid('${ProjectLimits.maxRevision}').render(),
      ),
      findsOneWidget,
    );
    expect(app.project, same(initial));
    await tester.enterText(input, '1,25000000000000000001');
    await _tap(tester, find.text(l10n.apply));
    expect(app.sheet.blocks.single.values['V'], '1.25000000000000000001');
  });

  testWidgets(
    'No article clears an optional default before the preview and placement',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = EditorController(
        initialProject: blockLibrary(),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(Tab, 'Značky'));
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.widgetWithText(FilledButton, l10n.blockPlace));
      await tap(find.text(l10n.blockUseDefault).first);
      await tap(find.text(l10n.blockUnassigned).last);
      await tap(find.text(l10n.libraryChanges));
      expect(find.textContaining('Pilot'), findsNothing);
      await tap(find.widgetWithText(FilledButton, l10n.blockPlace));
      expect(app.pastePreview!.preview.components.single.articleId, isNull);
      expect(
        app.placeClipboard(const Vec2(550, 360)),
        isTrue,
        reason: app.status,
      );
      expect(app.project.components.single.articleId, isNull);
      expect(app.sheet.blocks.single.values['PART'], '');
    },
  );

  testWidgets(
    'capture, review, rotate, place and detach as independent undo steps',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final seed = createBuiltinComponent(
        componentId: 'unit',
        deviceId: 'dev',
        kind: DeviceKind.coil,
        designation: '-K1',
        position: const Vec2(200, 200),
        description: r'${V}',
      );
      final app = EditorController(
        initialProject: EcadProject(
          id: 'p',
          name: 'P',
          components: [seed.component],
          pages: [
            Sheet(id: 's', name: 'S', number: '1', devices: [seed.device]),
          ],
        ),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      app.select({'dev'});
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(Tab, 'Značky'));
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.text(l10n.blockCapture));
      await tester.enterText(find.byType(TextFormField).first, 'Pump');
      expect(find.byType(Chip), findsNothing);
      await tap(find.text(l10n.blockAddParameter));
      await tester.enterText(find.byType(TextFormField).at(2), 'V');
      await tester.enterText(find.byType(TextFormField).at(3), '24');
      final literal = find.byKey(const ValueKey(('blockText', 'unit', 0)));
      expect(tester.widget<TextFormField>(literal).initialValue, r'${V}');
      await tester.enterText(literal, '');
      await tap(find.byKey(const ValueKey(('blockInsert', 'unit', 0))));
      await tap(find.text('V').last);
      expect(find.widgetWithText(Chip, r'${V}'), findsOneWidget);
      await tap(find.text(l10n.libraryChanges));
      expect(app.project.blockDefinitions, isEmpty);
      await tap(find.text(l10n.apply));
      expect(
        app.project.blockDefinitions.single.parameters.single.initial,
        '24',
      );
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.widgetWithText(FilledButton, l10n.blockPlace));
      await tap(find.text(l10n.libraryChanges));
      expect(find.text(l10n.blockBom), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, l10n.blockPlace));
      expect(app.pastePreview!.link, isNotNull);
      expect(app.sheet.devices, hasLength(1));
      app.rotateSelection();
      app.mirrorSelection();
      expect(
        app.placeClipboard(const Vec2(550, 360)),
        isTrue,
        reason: app.status,
      );
      await tester.pumpAndSettle();
      final link = app.sheet.blocks.single;
      final device = app.sheet.deviceById(link.ids['dev']!)!;
      expect(device.rotation, link.transform.rotation);
      expect(device.mirrored, isTrue);
      expect(app.project.componentById(device.componentId)!.description, '24');
      app.undo();
      expect(app.sheet.blocks, isEmpty);
      app.redo();
      expect(app.sheet.blocks.single.id, link.id);
      await tester.pumpAndSettle();
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.byTooltip(l10n.blockDetach));
      await tap(find.text(l10n.apply));
      expect(app.sheet.blocks, isEmpty);
      expect(app.sheet.devices, hasLength(2));
      app.undo();
      expect(app.sheet.blocks.single.id, link.id);
    },
  );
}
