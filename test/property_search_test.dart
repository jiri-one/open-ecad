// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/terminal_editor.dart';

import '../packages/ecad_core/test/address_scene.dart';
import '../packages/ecad_core/test/numbered_scene.dart';

Future<EditorController> _open(
  WidgetTester tester, {
  String language = 'en',
  bool locked = false,
  EcadProject? initial,
  bool showFrame = true,
}) async {
  final old = Languages.current;
  Languages.current = language;
  addTearDown(() => Languages.current = old);
  await tester.binding.setSurfaceSize(const Size(1000, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final demo = DemoProject.create(language: language);
  final project = demo.copyWith(
    pages: [
      for (final page in demo.pages)
        if (locked && page.id == 'sheet_contact')
          page.copyWith(locked: true, showFrame: showFrame)
        else
          page,
    ],
    components: [
      demo.components.first.copyWith(
        description: 'Pump 1',
        mountingSizeOverrideMm: const DimensionsMm(width: 46, height: 85),
      ),
      const Component(id: 'spare', designation: 'P2', description: 'Pump 2'),
      ...demo.components.skip(1),
    ],
  );
  final app = EditorController(
    initialProject: initial ?? project,
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  await tester.pumpWidget(
    MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
  );
  return app;
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _input(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey('property-$key')), text);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

Future<void> _prepare(WidgetTester tester) async {
  await _tap(tester, l10n.findProperties);
  await _tap(tester, l10n.allProperties);
  await _tap(tester, l10n.descriptionLabel);
  await _input(tester, 'query', 'pump');
  await _tap(tester, l10n.propertyReplace);
  await _input(tester, 'replacement', 'Fan');
}

void main() {
  testWidgets('a strip choice stays on its captured revision through undo', (
    tester,
  ) async {
    final app = await _open(tester, initial: blockReference('en'));
    final strip = TerminalStrip(
      id: 'extra',
      reference: ComponentReference(localDesignation: 'X9'),
    );
    expect(
      app.executeEdit([AddTerminalStrip(strip)], () => l10n.terminalStripSaved),
      isTrue,
    );
    final done = chooseTerminalTool(
      tester.element(find.byType(InventoryPanel)),
      app,
    );
    await tester.pumpAndSettle();
    final selector = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(DropdownButtonFormField<String>),
    );
    await tester.tap(selector);
    await tester.pumpAndSettle();
    app.undo();
    final before = app.project;
    expect(before.terminalStripById(strip.id), isNull);
    await _tap(tester, '-X9');
    expect(tester.takeException(), isNull);
    await _tap(tester, l10n.save);
    await done;
    expect(app.status, l10n.projectOrSheetChangedSelectTheTerminal);
    expect(app.project, same(before));
    expect(app.insertionStrip?.id, isNot(strip.id));
  });

  for (final language in ['cs', 'en']) {
    testWidgets(
      'a typed wire number distinguishes a marker and both wire parts in $language',
      (tester) async {
        final app = await _open(
          tester,
          language: language,
          initial: numberedCollision(),
        );
        await _tap(tester, l10n.findProperties);
        await _input(tester, 'query', '1');
        final titles = find.textContaining(l10n.wireNumberSearch);
        expect(titles, findsNWidgets(2));
        expect(find.text('1'), findsAtLeastNWidgets(3));
        await tester.tap(find.textContaining(' · w1'));
        await tester.pumpAndSettle();
        expect(app.activeSheetId, 'sheet1');
        expect(app.selectedIds, {'w1'});
      },
    );

    testWidgets(
      'unplaced terminal level from label CSV has no drawing link in $language',
      (tester) async {
        final base = blockReference(language);
        final project = base.copyWith(
          pages: [base.pages.first],
          continuationLinks: [base.continuationLinks.first],
        );
        final labels = buildWiringTable(project, BomReportKind.labels);
        final cells = reportCsv(labels.columns, labels.rows)
            .split('\r\n')
            .singleWhere((line) => line.contains(',"1@2",'))
            .split('","');
        expect(cells[2], "'-X1:1@2");
        final app = await _open(tester, language: language, initial: project);
        await _tap(tester, l10n.findProperties);
        final row = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(ListTile),
        );
        for (final query in [cells[1], cells[2]]) {
          await _input(tester, 'query', query);
          final tile = tester.widget<ListTile>(row);
          final title = (tile.title as Text).data!;
          expect(title, startsWith('-X1:1@2 ·'));
          expect(title, contains(l10n.noOccurrencesLabel));
          expect(tile.onTap, isNull);
          await tester.tap(row);
          await tester.pumpAndSettle();
          expect(row, findsOneWidget);
          expect(app.selectedIds, isEmpty);
        }
        await _input(tester, 'query', "'-X1:1");
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(app.selectedIds, {'upper'});
      },
    );
    testWidgets(
      'one distinct search choice per terminal level or marker in $language',
      (tester) async {
        final base = blockReference(language);
        final sheet = base.pages.first;
        final project = base.copyWith(
          continuationLinks: const [
            ContinuationLink(id: 'shared', label: 'Supply'),
          ],
          pages: [
            sheet.copyWith(
              devices: [
                sheet.devices.single,
                base.pages[1].devices.single.copyWith(
                  position: const Vec2(480, 460),
                ),
              ],
              continuations: [
                for (final i in [1, 2])
                  ContinuationMarker(
                    id: 'marker$i',
                    linkId: 'shared',
                    position: Vec2(120, 100.0 * i),
                  ),
              ],
              wires: const [],
            ),
          ],
        );
        final app = await _open(tester, language: language, initial: project);
        final rows = find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(ListTile),
        );
        for (final query in ['-X1', 'Supply']) {
          await _tap(tester, l10n.findProperties);
          await _input(tester, 'query', query);
          final choices = tester.widgetList<ListTile>(rows).toList();
          expect(choices, hasLength(2));
          final titles =
              choices
                  .map((row) => printedTextKey((row.title as Text).data!))
                  .toSet();
          expect(titles, hasLength(2));
          if (query == '-X1') {
            expect(
              titles,
              containsAll([startsWith('-x1:1 ·'), startsWith('-x1:1@2 ·')]),
            );
            await tester.tap(find.textContaining('-X1:1@2 ·').last);
            await tester.pumpAndSettle();
            expect(app.selectedIds, {'lower'});
          } else {
            await _tap(tester, l10n.close);
          }
        }
      },
    );
    testWidgets(
      'a printed pin and a continuation lead to their own sheets ($language)',
      (tester) async {
        final app = await _open(
          tester,
          language: language,
          initial: addressScene(AddressCase.suffix, language),
        );
        final pin = '-XP:1.1 [${Msg.reportPin.render(language)}] [2]';
        for (final (label, sheet, id) in [
          (pin, 'middle', 'second'),
          ('12 V', 'last', 'marker_last'),
        ]) {
          await _tap(tester, l10n.findProperties);
          await _input(tester, 'query', label.replaceAll(' ', '  '));
          await _tap(tester, label);
          expect(app.activeSheetId, sheet);
          expect(app.selectedIds, {id});
          expect(app.canUndo, isFalse);
        }
      },
    );
    testWidgets(
      'preview text edits, opt out and undo in one step ($language)',
      (tester) async {
        final app = await _open(tester, language: language);
        final before = app.project;
        await _prepare(tester);
        expect(app.project, same(before));
        expect(find.text('Pump 1 → Fan 1'), findsOneWidget);
        await _tap(tester, 'Pump 2 → Fan 2');
        expect(
          find.textContaining(l10n.changesOneHistoryStep(1)),
          findsOneWidget,
        );
        await _tap(tester, l10n.applyChanges);
        expect(app.project.components.first.description, 'Fan 1');
        expect(app.project.components[1].description, 'Pump 2');
        expect(app.undoLabel, l10n.propertyReplaced);
        app.undo();
        expect(app.project.sameContent(before), isTrue);
        expect(app.canUndo, isFalse);
      },
    );
  }

  testWidgets('editing only the replacement keeps skipped components', (
    tester,
  ) async {
    final app = await _open(tester);
    await _prepare(tester);
    await _tap(tester, 'Pump 2 → Fan 2');
    await _input(tester, 'replacement', 'Pump');
    expect(find.textContaining(l10n.changesOneHistoryStep(0)), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, l10n.applyChanges),
          )
          .onPressed,
      isNull,
    );
    await _input(tester, 'replacement', 'Heater');
    expect(find.textContaining(l10n.changesOneHistoryStep(1)), findsOneWidget);
    await _tap(tester, l10n.applyChanges);
    expect(app.project.components.first.description, 'Heater 1');
    expect(app.project.components[1].description, 'Pump 2');
    app.undo();
    expect(app.project.components.first.description, 'Pump 1');
    app.redo();
    expect(app.project.components[1].description, 'Pump 2');
  });

  testWidgets('a locked occurrence protects the shared component', (
    tester,
  ) async {
    final app = await _open(tester, locked: true, showFrame: false);
    await _prepare(tester);
    expect(find.textContaining(l10n.propertyLocked), findsOneWidget);
    final locked = app.project.sheetById('sheet_contact')!;
    expect(
      find.textContaining(lockedSheetError(locked).message),
      findsOneWidget,
    );
    await _tap(tester, l10n.applyChanges);
    expect(app.project.components.first.description, 'Pump 1');
    expect(app.project.components[1].description, 'Fan 2');
  });

  testWidgets('a locked page total allows edits that preserve pagination', (
    tester,
  ) async {
    final app = await _open(tester, locked: true);
    final before = app.project;
    await _prepare(tester);
    await _tap(tester, l10n.applyChanges);
    expect(app.project.components.first.description, 'Pump 1');
    expect(app.project.components[1].description, 'Fan 2');
    app.undo();
    expect(app.project.sameContent(before), isTrue);
  });

  testWidgets('changing the query invalidates pending changes immediately', (
    tester,
  ) async {
    final app = await _open(tester);
    final before = app.project;
    await _prepare(tester);
    final field = find.byKey(const ValueKey('property-query'));
    await tester.enterText(field, 'Pump 2');
    await tester.pump();
    expect(find.text('Pump 1 → Fan 1'), findsNothing);
    final apply = find.widgetWithText(FilledButton, l10n.applyChanges);
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await _input(tester, 'query', 'Pump 1');
    expect(find.text('Pump 1 → Fan'), findsOneWidget);
    expect(find.text('Pump 2 → Fan'), findsNothing);
    await _tap(tester, l10n.close);
    expect(app.project, same(before));
    expect(app.canUndo, isFalse);
  });

  testWidgets('outdated previews cannot apply over an intervening edit', (
    tester,
  ) async {
    final app = await _open(tester);
    await _prepare(tester);
    app.saveComponent(
      app.project.components.first.copyWith(description: 'Heater'),
    );
    await _tap(tester, l10n.applyChanges);
    expect(find.text(l10n.propertyStale), findsOneWidget);
    expect(app.project.components.first.description, 'Heater');
    expect(app.project.components[1].description, 'Pump 2');
    expect(app.undoHistory, hasLength(1));
  });

  testWidgets('article values lead to the main occurrence without editing', (
    tester,
  ) async {
    final app = await _open(tester);
    app.setSheet('sheet_contact');
    await _tap(tester, l10n.findProperties);
    await _input(tester, 'query', 'demo-1');
    expect(find.textContaining(l10n.articleLabel), findsWidgets);
    expect(find.text(l10n.propertyReplace), findsNothing);
    await _tap(tester, 'DEMO-1');
    expect(app.activeSheetId, 'sheet_control');
    expect(app.selectedIds, {'dev_coil'});
    expect(app.canUndo, isFalse);
  });

  testWidgets(
    'reset a single mounting dimension and leave the other override',
    (tester) async {
      final app = await _open(tester, language: 'cs');
      final before = app.project;
      editComponent(
        tester.element(find.byType(Scaffold)),
        app,
        component: before.components.first,
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('widthMmOverride'));
      await tester.ensureVisible(field);
      await tester.pumpAndSettle();
      expect(find.text(l10n.fromArticleMm(decimal(48.0))), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: field,
          matching: find.byTooltip(l10n.removeDimensionOverride),
        ),
      );
      await tester.pumpAndSettle();
      await _tap(tester, l10n.save);
      final component = app.project.components.first;
      expect(component.mountingSizeOverrideMm?.width, isNull);
      expect(app.resolver.dimensionsFor(component).width, 48);
      expect(app.resolver.dimensionsFor(component).height, 85);
      app.undo();
      expect(app.project.sameContent(before), isTrue);
    },
  );
}
