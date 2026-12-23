// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/command_palette.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/keyboard_shortcuts.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/project_panel.dart';
import 'package:open_ecad/widgets/workspace_start.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import '../packages/ecad_core/test/support.dart';
import 'device_editing_feedback_test.dart'
    as editing
    show click, editingProject, field;
import 'linked_block_fixture.dart';
import 'mirror_test.dart' show mountEditor;
import 'tooltip_finder.dart';

EcadProject _project() => EcadProject(
  id: 'command-search',
  name: 'Search',
  pages: [Sheet(id: 'sheet', name: 'Sheet', number: '1')],
);

Finder get _button => find.byType(CommandSearchButton);
Finder _item(String title) => find.descendant(
  of: find.byType(CommandPalette),
  matching: find.widgetWithText(ListTile, title),
);

Future<void> _open(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
  expect(find.byType(CommandPalette), findsOneWidget);
}

Future<void> _click(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(
    find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == l10n.searchCommands,
    ),
    query,
  );
  await tester.pumpAndSettle();
}

Future<void> _cancel(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _launch(
  WidgetTester tester,
  String menu,
  String title, {
  String? query,
}) async {
  await _click(tester, _button);
  await _search(tester, query ?? title);
  final item = find.descendant(
    of: find.byType(CommandPalette),
    matching: find.widgetWithText(ListTile, '$menu → $title'),
  );
  final tile = tester.widget<ListTile>(item);
  expect((tile.title! as Text).data, title);
  expect(tile.enabled, isTrue);
  await _click(tester, item);
}

EcadProject _remoteDevices() {
  final first = syntheticDevice(
    id: 'L1',
    kind: DeviceKind.coil,
    position: const Vec2(200, 300),
  );
  final second = syntheticDevice(
    id: 'L2',
    kind: DeviceKind.coil,
    position: const Vec2(200, 400),
  );
  return _project().copyWith(
    components: [
      syntheticComponent(first).copyWith(
        designation: null,
        reference: ComponentReference(
          context: StructureContext(locationPath: ['Bay', 'Row']),
          localDesignation: 'L1',
        ),
      ),
      syntheticComponent(second),
    ],
    pages: [
      _project().pages.first,
      Sheet(id: 'north', name: 'North', number: '2', devices: [first]),
      Sheet(
        id: 'south',
        name: 'South',
        number: '3',
        devices: [
          second,
          first.copyWith(
            id: 'alias',
            mode: OccurrenceMode.reference,
            isMainFunction: false,
          ),
        ],
      ),
    ],
  );
}

void _language(String value) {
  final old = Languages.current;
  Languages.current = value;
  addTearDown(() => Languages.current = old);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Finder results() => find.descendant(
    of: find.byType(CommandPalette),
    matching: find.byType(ListTile),
  );

  testWidgets('exact, prefix and ordered names precede reversed words', (
    tester,
  ) async {
    const names = [
      'Spínací tlačítko',
      'Spínací tlačítko s aretací',
      'Spínací zelené tlačítko',
      'Tlačítko spínací',
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEcadTheme(EcadAppearance.paper),
        home: CommandPalette([
          for (final name in names.reversed)
            PaletteCommand(
              l10n.symbols,
              l10n.insertWithDetails(name),
              () {},
              item: name,
            ),
        ]),
      ),
    );
    await _search(tester, 'SPINACI tlacitko');
    expect(
      tester.widgetList<ListTile>(results()).map((w) => (w.title as Text).data),
      names.map(l10n.insertWithDetails),
    );
  });

  for (final (query, kind) in [
    ('spinaci tlacitko', DeviceKind.pushbuttonNo),
    ('rozpinaci tlacitko', DeviceKind.pushbuttonNc),
  ]) {
    testWidgets('Enter picks the exact symbol for $query', (tester) async {
      final app = await mountEditor(tester, _project());
      await _open(tester);
      await _search(tester, query);
      final title = l10n.insertWithDetails(definitionFor(kind).label);
      expect(
        (tester.widget<ListTile>(results().first).title as Text).data,
        title,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(app.placingKind, kind);
      expect(app.canUndo, isFalse);
    });
  }

  testWidgets('kusovnik offers a new sheet before changing the current type', (
    tester,
  ) async {
    final app = await mountEditor(tester, _project());
    final original = app.project;
    await _open(tester);
    await _search(tester, 'kusovnik');
    final label = SheetType.billOfMaterials.label;
    expect(
      (tester.widget<ListTile>(results().first).title as Text).data,
      l10n.newSheetWithDetails(label),
    );
    expect(_item(l10n.currentSheetType(label)), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text(l10n.createSheet), findsOneWidget);
    expect(app.project, same(original));
  });

  for (final lang in ['cs', 'en']) {
    testWidgets(
      'assistant motor suggestion opens a review before applying ($lang)',
      (tester) async {
        _language(lang);
        final app = await mountEditor(tester, _project());
        final before = app.project;
        await _click(tester, findTooltip(l10n.showAssistant));
        await _launch(
          tester,
          l10n.assistant,
          l10n.addAMotorBranch,
          query: lang == 'cs' ? 'motorovy vyvod' : 'motor branch',
        );
        expect(app.sidePanel, SidePanel.assistant);
        expect(app.conversation.first.text, l10n.addAMotorBranch);
        expect(app.showingProposal, isTrue, reason: app.status);
        expect(app.project, same(before));
        expect(app.canUndo, isFalse);
        final apply = find.widgetWithText(FilledButton, l10n.applyChanges);
        await tester.ensureVisible(apply);
        await _click(tester, apply);
        expect(app.sheet.devices, isNotEmpty);
        expect(app.undoHistory, hasLength(1));
      },
    );
  }

  testWidgets(
    'assistant suggestions can be found by terminal and validation keywords',
    (tester) async {
      final app = await mountEditor(tester, _project());
      await _launch(
        tester,
        l10n.assistant,
        l10n.validateProjectLabel,
        query: 'kontrola projektu',
      );
      expect(app.diagnosticsVisible, isTrue);
      await _launch(
        tester,
        l10n.assistant,
        l10n.insertTerminalLabel,
        query: 'svorka',
      );
      expect(app.showingProposal, isTrue);
      expect(app.sheet.devices, isEmpty);
      expect(app.canUndo, isFalse);
      app.toggleProposalPreview();
      await tester.pumpAndSettle();
      await _open(tester);
      await _search(tester, 'motorovy vyvod');
      expect(
        tester.widget<ListTile>(_item(l10n.addAMotorBranch)).enabled,
        isFalse,
      );
      expect(
        find.text(l10n.proposalReadyForReview).hitTestable(),
        findsWidgets,
      );
    },
  );

  testWidgets('search aliases find sheet, symbol and property commands', (
    tester,
  ) async {
    await mountEditor(tester, _project());
    await _open(tester);
    for (final word in ['najit', 'hledat', 'vyhledat']) {
      await _search(tester, word);
      for (final title in [
        l10n.findSymbol,
        l10n.findSheetOrType,
        l10n.findProperties,
      ]) {
        expect(_item(title), findsOneWidget, reason: '$word - $title');
      }
    }
    await _search(tester, 'vyhledat znacku');
    await _click(tester, _item(l10n.findSymbol));
    final input = tester.widget<TextField>(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == l10n.findSymbol,
      ),
    );
    expect(input.focusNode!.hasPrimaryFocus, isTrue);
  });

  testWidgets(
    'commands that request an input keep focus after the palette closes',
    (tester) async {
      await mountEditor(tester, _project());
      await _launch(tester, l10n.commandToolbar, l10n.showAssistant);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        l10n.assistantInput,
      );
      await _launch(tester, l10n.sheets, l10n.findSheetOrType);
      final input = tester.widget<TextField>(
        find.byWidgetPredicate(
          (w) =>
              w is TextField && w.decoration?.hintText == l10n.findSheetOrType,
        ),
      );
      expect(input.focusNode!.hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('structure area command is discoverable in the sheet dialog', (
    tester,
  ) async {
    await mountEditor(tester, _project());
    await _click(tester, findTooltip(l10n.sheetProperties));
    await _click(tester, find.text(l10n.numberPaperAndProperties));
    expect(find.text(l10n.adoptStructure), findsOneWidget);
    expect(find.text(l10n.structureAreas), findsOneWidget);
    await _cancel(tester);
  });

  testWidgets(
    'the command bar shows the current shortcut even in a small window',
    (tester) async {
      final shortcuts = const KeyboardShortcuts.defaults().withBindings(
        EditorCommand.commandPalette,
        [const ShortcutBinding(key: LogicalKeyboardKey.f8)],
      );
      SharedPreferences.setMockInitialValues({
        KeyboardShortcutPreferences.storageKey: shortcuts.encode(),
      });
      await mountEditor(tester, _project());
      for (final width in [960.0, 800.0, 680.0]) {
        tester.view.physicalSize = Size(width, 640);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Hledat příkaz… (F8)').hitTestable(), findsOneWidget);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pumpAndSettle();
      expect(find.byType(CommandPalette), findsOneWidget);
    },
  );

  for (final language in ['cs', 'en']) {
    testWidgets(
      'row actions retain their path and destination without selection ($language)',
      (tester) async {
        _language(language);
        final app = await mountEditor(tester, _remoteDevices());
        await _click(tester, find.widgetWithText(Tab, l10n.devices));
        expect(app.selectedIds, isEmpty);
        final destinations = <(String, String, String)>{};
        for (final c in app.project.components) {
          final menu = find.descendant(
            of: find.byKey(PageStorageKey('${app.documentSessionId}-${c.id}')),
            matching: find.byType(PopupMenuButton<String>),
          );
          final popup = tester.widget<PopupMenuButton<String>>(menu);
          for (final item
              in popup
                  .itemBuilder(tester.element(menu))
                  .whereType<PopupMenuItem<String>>()) {
            final action = item.value!;
            if (action.startsWith('goto:') || action == 'transfer') {
              destinations.add((c.id, action, (item.child! as Text).data!));
            }
          }
        }
        expect(destinations, hasLength(5));
        for (final (id, action, title) in destinations) {
          await _launch(tester, l10n.devices, title);
          final targets = destinations
              .where((item) => item.$2 == action)
              .map((item) => item.$1);
          for (final c in app.project.components) {
            final choice = find.byKey(ValueKey(('choose-component', c.id)));
            expect(
              choice,
              targets.contains(c.id) ? findsOneWidget : findsNothing,
            );
          }
          await _click(tester, find.byKey(ValueKey(('choose-component', id))));
          if (action == 'transfer') {
            final source = app.project.componentById(id)!;
            expect(find.text(l10n.transferFunctionHint), findsOneWidget);
            expect(
              find.widgetWithText(
                AlertDialog,
                app.resolver.fullDesignation(source),
              ),
              findsOneWidget,
            );
            await _cancel(tester);
          } else {
            expect(app.activeSheetId, action.substring(5));
            app.setSheet('sheet');
            await tester.pumpAndSettle();
          }
        }
        expect(app.canUndo, isFalse);
      },
    );

    testWidgets(
      'the device branch picker opens move mode and guards its preview ($language)',
      (tester) async {
        _language(language);
        final project = _remoteDevices();
        final app = await mountEditor(tester, project);
        expect(app.selectedIds, isEmpty);
        await _launch(
          tester,
          '${l10n.devices} → ${l10n.renameBranch}',
          l10n.moveStructureBranch,
        );
        await _click(tester, find.text('+Bay+Row'));
        final parent = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == l10n.branchParent,
        );
        expect(tester.widget<TextField>(parent).controller!.text, 'Bay');
        await tester.enterText(parent, 'Spare');
        await _click(
          tester,
          find.widgetWithText(FilledButton, '${l10n.moveStructureBranch}…'),
        );
        expect(find.textContaining('+Spare+Row'), findsWidgets);
        app.setSheet('south');
        await tester.pumpAndSettle();
        await _click(tester, find.widgetWithText(FilledButton, l10n.save));
        expect(find.text(l10n.commandTargetChanged), findsOneWidget);
        expect(app.project, same(project));
        expect(app.canUndo, isFalse);
        await _cancel(tester);
      },
    );

    testWidgets(
      'the palette covers the workspace menus and all project tabs ($language)',
      (tester) async {
        _language(language);
        final base = wiredPoles();
        final app = await mountEditor(
          tester,
          base.copyWith(
            wireNumbers: WireNumberBook.empty(),
            sections: const [
              SheetSection(id: 'group', name: 'Group', number: '1'),
            ],
            pages: [base.pages.single.copyWith(sectionId: 'group')],
            articles: const [
              Article(id: 'a', name: 'A', unit: QuantityUnit.piece),
            ],
          ),
        );
        tester.view.physicalSize = const Size(1600, 2000);
        app.select({'q', 'd0', 'd1'});
        app.showDocumentOrder(true);
        await tester.pumpAndSettle();
        final labels = <String>{};

        void readMenus() {
          for (final element in tester.elementList(
            find.byWidgetPredicate((w) => w is PopupMenuButton),
          )) {
            final menu = element.widget as PopupMenuButton;
            for (final item
                in menu.itemBuilder(element).whereType<PopupMenuItem>()) {
              if (item.value == null) continue;
              final child = item.child;
              final label = child is Column ? child.children.first : child;
              labels.add((label as Text).data!);
            }
          }
        }

        readMenus();
        for (final group in [l10n.drawingLabel, l10n.editing]) {
          await _click(tester, findTooltip(l10n.toolGroup));
          await _click(
            tester,
            find.widgetWithText(CheckedPopupMenuItem<Object>, group),
          );
          readMenus();
        }
        app.select({'q'});
        await tester.pumpAndSettle();
        for (final tab in ProjectTab.values) {
          final target = find.widgetWithText(Tab, tab.label);
          await tester.ensureVisible(target);
          await _click(tester, target);
          readMenus();
          final buttons = find.descendant(
            of: find.byType(ProjectPanel),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is OutlinedButton || w is FilledButton || w is TextButton,
            ),
          );
          final text = find.descendant(
            of: buttons,
            matching: find.byType(Text),
          );
          labels.addAll(tester.widgetList<Text>(text).map((w) => w.data!));
          final icons = find.descendant(
            of: find.byType(ProjectPanel),
            matching: find.byType(IconButton),
          );
          for (final icon in tester.widgetList<IconButton>(icons)) {
            final popup = find.ancestor(
              of: find.byWidget(icon),
              matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
            );
            if (popup.evaluate().isEmpty && icon.tooltip != null) {
              labels.add(icon.tooltip!);
            }
          }
        }
        expect(
          labels,
          containsAll([
            l10n.saveProjectTemplate,
            l10n.keyboardShortcuts,
            l10n.editHistory,
            l10n.wireShowNumbers,
            l10n.drawingLayers,
            l10n.teeJunction,
            l10n.renumberDevices,
            l10n.copyArticle,
            l10n.deleteWholeComponent,
            l10n.sheetLocked,
            l10n.sectionProperties,
            l10n.linkedBlocks,
          ]),
        );

        await _click(tester, _button);
        final commands =
            tester.widget<CommandPalette>(find.byType(CommandPalette)).commands;
        final indexed = <String>{};
        for (final command in commands) {
          final label = command.path.split(' → ').last;
          indexed.addAll([
            label,
            command.title,
            if (command.shortcut.isNotEmpty) '$label · ${command.shortcut}',
          ]);
        }
        expect(labels.difference(indexed), isEmpty);
      },
    );

    testWidgets(
      'a hidden panel command opens directly with its menu path ($language)',
      (tester) async {
        _language(language);
        final app = await mountEditor(tester, _project());
        await _click(tester, findTooltip(l10n.showProjectAndLibrary));
        expect(find.byType(ProjectPanel), findsNothing);
        await _click(tester, find.text('${l10n.searchCommands} (Ctrl+K)'));
        await _search(
          tester,
          language == 'cs' ? 'pRiSTROJ   PREcISL' : 'DEV renUm',
        );
        expect(
          find.text('${l10n.devices} → ${l10n.renumberDevices}'),
          findsOneWidget,
        );
        expect(
          tester.widget<ListTile>(_item(l10n.renumberDevices)).enabled,
          isTrue,
        );
        await _click(tester, _item(l10n.renumberDevices));
        expect(find.text(l10n.deviceNumberingHint), findsOneWidget);
        expect(app.canUndo, isFalse);
        await _cancel(tester);
        await _click(tester, _button);
        await _search(tester, l10n.devices);
        await _click(tester, _item(l10n.devices));
        expect(find.byType(InventoryPanel), findsOneWidget);
        expect(find.text(l10n.renumberDevices), findsOneWidget);
      },
    );

    testWidgets(
      'sheet properties scroll to the requested section ($language)',
      (tester) async {
        _language(language);
        final app = await mountEditor(tester, _project());
        tester.view.physicalSize = const Size(1024, 640);
        await tester.pumpAndSettle();
        await _open(tester);
        await _search(
          tester,
          language == 'cs' ? 'oblast STRUKTU' : 'STRUC AREAS',
        );
        await _click(tester, _item(l10n.structureAreas));
        expect(find.text(l10n.structureAreas).hitTestable(), findsOneWidget);
        expect(find.text(l10n.adoptStructure).hitTestable(), findsOneWidget);
        await _cancel(tester);
        await _click(tester, _button);
        await _search(
          tester,
          language == 'cs' ? 'jednorazove prevzit' : 'suggested paths',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.text(l10n.adoptStructure).hitTestable(), findsOneWidget);
        await _click(tester, find.text(l10n.adoptStructure));
        expect(find.text(l10n.noStructureTargets), findsOneWidget);
        expect(app.canUndo, isFalse);
        await _cancel(tester);
        await _cancel(tester);
      },
    );
  }

  testWidgets(
    'reference commands reveal the intended controls on a small screen',
    (tester) async {
      final app = await mountEditor(tester, _remoteDevices());
      tester.view.physicalSize = const Size(960, 640);
      app.setSheet('north');
      await tester.pumpAndSettle();
      await _open(tester);
      await _search(tester, 'textove odkazy u teto funkce');
      expect(
        tester.widget<ListTile>(_item(l10n.referenceFunction)).enabled,
        isFalse,
      );
      await _cancel(tester);
      app.select({'L1'});
      await tester.pumpAndSettle();
      await _launch(
        tester,
        '${l10n.properties} → ${l10n.referenceSettings}',
        l10n.referenceFunction,
      );
      expect(find.text(l10n.referenceFunction).hitTestable(), findsOneWidget);
      await _cancel(tester);
      final menu = '${l10n.properties} → ${l10n.referenceSettings}';
      await _launch(tester, menu, l10n.preferredOccurrence);
      expect(
        find.byKey(const ValueKey('preferred-occurrence')).hitTestable(),
        findsOneWidget,
      );
      await _cancel(tester);
      await _launch(
        tester,
        '$menu → ${l10n.referenceOrder}',
        l10n.referenceOrderNumber,
      );
      expect(
        find.byKey(const ValueKey('reference-order')).hitTestable(),
        findsOneWidget,
      );
      await _cancel(tester);
      await _launch(tester, menu, l10n.automaticContactImages);
      expect(
        find.text(l10n.automaticContactImages).hitTestable(),
        findsOneWidget,
      );
      await _cancel(tester);
      app.setSheet('south');
      app.select({'L2'});
      await tester.pumpAndSettle();
      await _click(tester, _button);
      await _search(tester, l10n.preferredOccurrence);
      expect(find.text(l10n.commandNoOtherOccurrence), findsOneWidget);
      expect(app.canUndo, isFalse);
    },
  );

  testWidgets('custom properties open the requested tab or a new caption', (
    tester,
  ) async {
    final app = await mountEditor(
      tester,
      _project().copyWith(
        propertyBook: PropertyBook(
          specs: [
            PropertySpec(
              id: 'limit',
              key: 'limit',
              name: 'Limit',
              scope: PropertyScope.component,
              type: CustomType.text,
            ),
          ],
        ),
      ),
    );
    final menu = '${l10n.devices} → ${l10n.customProperties}';
    for (final (query, title) in [
      ('pristroje vlastni vlastnosti hodnoty', l10n.propertyValues),
      ('zrusit vyjimku', l10n.propertyValues),
      ('definice vlastni vlastnosti', l10n.propertyDefinitions),
      ('schemata popisu', l10n.captionSchemes),
    ]) {
      await _click(tester, _button);
      await _search(tester, query);
      final result =
          find
              .descendant(
                of: find.byType(CommandPalette),
                matching: find.byType(ListTile),
              )
              .first;
      expect(
        find.descendant(of: result, matching: find.text('$menu → $title')),
        findsOneWidget,
      );
      expect(_item(l10n.referenceSettings), findsNothing);
      await _click(tester, result);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, title))
            .selected,
        isTrue,
      );
      if (title == l10n.propertyValues) {
        expect(find.text(l10n.propertyOwner), findsOneWidget);
      }
      await _cancel(tester);
    }
    await _launch(
      tester,
      '$menu → ${l10n.captionSchemes}',
      l10n.captionNew,
      query: 'nove schema popisu',
    );
    expect(
      find.widgetWithText(FilledButton, l10n.captionPreview),
      findsOneWidget,
    );
    await _cancel(tester);
    expect(
      tester
          .widget<ChoiceChip>(
            find.widgetWithText(ChoiceChip, l10n.captionSchemes),
          )
          .selected,
      isTrue,
    );
    expect(app.canUndo, isFalse);
  });

  testWidgets('IEC copy and project symbol editing open the intended form', (
    tester,
  ) async {
    final symbol = CustomSymbol(
      key: 'winding',
      name: 'Winding',
      library: 'Local',
      revision: 1,
      drawing: definitionFor(DeviceKind.coil),
    );
    final app = await mountEditor(
      tester,
      _project().copyWith(customSymbols: [symbol]),
    );
    final menu = '${l10n.symbols} → ${l10n.projectSymbols}';
    await _launch(tester, menu, l10n.newProjectSymbol);
    expect(find.text(l10n.copyIecUses), findsOneWidget);
    expect(find.byType(DropdownButton<DeviceKind>), findsOneWidget);
    await _cancel(tester);
    await _launch(tester, menu, l10n.editProjectSymbol);
    await _click(tester, find.text('Local / Winding').hitTestable());
    expect(
      find.widgetWithText(AlertDialog, l10n.editProjectSymbol),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextFormField, symbol.name), findsOneWidget);
    expect(find.text(l10n.copyIecUses), findsNothing);
    expect(app.canUndo, isFalse);
  });

  testWidgets(
    'block commands open a definition, a visible template and an update preview',
    (tester) async {
      final base = placedTextBlock().project;
      final d = base.blockDefinitions.single;
      final project = base.copyWith(blockDefinitions: [d, d.revise()]);
      final app = await mountEditor(tester, project);
      final menu = '${l10n.symbols} → ${l10n.linkedBlocks}';
      final pick = find.text('${d.name} · ${d.variant}').hitTestable();
      await _launch(tester, menu, l10n.editBlockDefinition);
      await _click(tester, pick);
      expect(find.text(l10n.blockVariant).hitTestable(), findsOneWidget);
      await _cancel(tester);
      await _click(tester, _button);
      await _search(tester, 'upravit sablonu');
      final result =
          find
              .descendant(
                of: find.byType(CommandPalette),
                matching: find.byType(ListTile),
              )
              .first;
      expect(
        find.descendant(
          of: result,
          matching: find.text(
            '$menu → ${l10n.editBlockDefinition} → ${l10n.blockTemplateEditor}',
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<ListTile>(_item(l10n.reportTemplateEdit)).enabled,
        isFalse,
      );
      await _click(tester, result);
      await _click(tester, pick);
      expect(find.text(l10n.blockTemplateEditor).hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey(('blockText', 'coil', 0))),
        findsOneWidget,
      );
      await _cancel(tester);

      await _launch(tester, menu, l10n.blockRefreshAll);
      await _click(tester, pick);
      expect(find.text(l10n.blockReview), findsOneWidget);
      expect(app.project, same(project));
      app.select({app.sheet.devices.single.id});
      await tester.pumpAndSettle();
      await _click(tester, find.widgetWithText(FilledButton, l10n.apply));
      expect(find.text(l10n.commandTargetChanged), findsOneWidget);
      expect(app.project, same(project));
      expect(app.canUndo, isFalse);
      await _cancel(tester);

      await _launch(tester, menu, l10n.blockRefreshAll);
      await _click(tester, pick);
      await _click(tester, find.widgetWithText(FilledButton, l10n.apply));
      expect(
        app.sheet.blocks.single.revisionId,
        project.blockDefinitions.last.revisionId,
      );
      expect(app.undoHistory, hasLength(1));
      await _click(tester, _button);
      await _search(tester, l10n.blockRefreshAll);
      expect(find.text(l10n.commandNoBlockUpdate), findsOneWidget);
    },
  );

  testWidgets(
    'a disabled action cannot be submitted, lock aliases follow the active sheet',
    (tester) async {
      final app = await mountEditor(tester, _project());
      await _open(tester);
      await _search(tester, 'vlastnosti pristroje');
      expect(
        tester.widget<ListTile>(_item(l10n.deviceProperties)).enabled,
        isFalse,
      );
      expect(find.text(l10n.commandSelectDevice), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byType(CommandPalette), findsOneWidget);
      await _search(tester, 'zAmek');
      expect(tester.widget<ListTile>(_item(l10n.unlockSheet)).enabled, isFalse);
      expect(find.text(l10n.commandUnlocked), findsOneWidget);
      await _click(tester, _item(l10n.sheetLocked));
      expect(app.sheet.locked, isTrue, reason: app.status);
      await _click(tester, _button);
      await _search(tester, 'PŘEJMENOVAT LIST');
      final locked = tester.widget<ListTile>(_item(l10n.renameSheet));
      expect(locked.enabled, isFalse);
      expect(locked.onTap, isNull);
      expect(find.text(l10n.commandLocked), findsOneWidget);
      await tester.tap(_item(l10n.renameSheet));
      await tester.pumpAndSettle();
      expect(find.byType(CommandPalette), findsOneWidget);
      await _search(tester, 'zámeK');
      expect(tester.widget<ListTile>(_item(l10n.unlockSheet)).enabled, isTrue);
      await _click(tester, _item(l10n.unlockSheet));
      expect(app.sheet.locked, isFalse);
      expect(app.undoHistory, hasLength(2));
    },
  );

  testWidgets('wire number settings identify the sheet blocking the change', (
    tester,
  ) async {
    final base = wiredPoles();
    final engine =
        ProjectEngine(base)
          ..execute([WireNumbering(base).preview().command])
          ..execute([SetSheetLocked(base.pages.single.id, true)]);
    final app = await mountEditor(tester, engine.project);
    await _open(tester);
    await _search(tester, l10n.wireShowNumbers);
    final item = _item(l10n.wireShowNumbers);
    expect(tester.widget<ListTile>(item).enabled, isFalse);
    expect(
      find.descendant(
        of: item,
        matching: find.text(lockedSheetError(app.sheet).message),
      ),
      findsOneWidget,
    );
  });

  testWidgets('disabled commands stay visibly distinct in each appearance', (
    tester,
  ) async {
    for (final appearance in EcadAppearance.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildEcadTheme(appearance),
          home: Scaffold(
            body: CommandPalette([
              PaletteCommand(l10n.sheets, l10n.sheetLocked, () {}),
              PaletteCommand(
                l10n.sheets,
                l10n.unlockSheet,
                () {},
                reason: l10n.commandUnlocked,
              ),
            ]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Color textColor(String label) =>
          tester
              .renderObject<RenderParagraph>(find.text(label))
              .text
              .style!
              .color!;
      final disabled = textColor(l10n.unlockSheet);
      expect(
        disabled,
        isNot(textColor(l10n.sheetLocked)),
        reason: appearance.name,
      );
      final panel = EcadColors.forAppearance(appearance).panel;
      final light =
          (panel.computeLuminance() + .05) /
          (disabled.computeLuminance() + .05);
      expect(light > 1 ? light : 1 / light, greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('remapped action, empty results and changed selection', (
    tester,
  ) async {
    final shortcuts = const KeyboardShortcuts.defaults().withBindings(
      EditorCommand.deleteSelection,
      [const ShortcutBinding(key: LogicalKeyboardKey.f8)],
    );
    SharedPreferences.setMockInitialValues({
      KeyboardShortcutPreferences.storageKey: shortcuts.encode(),
    });
    final app = await mountEditor(tester, wiredPoles());
    app.select({'q'});
    await tester.pumpAndSettle();
    await _open(tester);
    await _search(tester, 'yzxxxyzz');
    expect(find.text(l10n.noMatchingCommand), findsOneWidget);
    await _search(tester, 'F8');
    expect(_item(l10n.deleteSelection), findsOneWidget);
    expect(
      find.descendant(
        of: _item(l10n.deleteSelection),
        matching: find.text('F8'),
      ),
      findsOneWidget,
    );
    app.select({'d0'});
    await tester.pumpAndSettle();
    await _click(tester, _item(l10n.deleteSelection));
    expect(app.sheet.devices, hasLength(4));
    expect(app.canUndo, isFalse);
    expect(find.text(l10n.menuContextChanged), findsOneWidget);
  });

  testWidgets('the active canvas exposes wire and pin label context actions', (
    tester,
  ) async {
    final app = await mountEditor(tester, wiredPoles());
    app.select({'w0'});
    await tester.pumpAndSettle();
    await _open(tester);
    await _search(tester, l10n.wireProperties);
    await _click(tester, _item(l10n.wireProperties));
    expect(find.text(l10n.wireCurrentValues), findsOneWidget);
    await _cancel(tester);
    app.select({'q'});
    await tester.pumpAndSettle();
    await _click(tester, _button);
    await _search(tester, l10n.hidePinLabel);
    await _click(tester, _item(l10n.hidePinLabel).first);
    expect(
      app.sheet.deviceById('q')!.labels.pins.values.where((p) => p.hidden),
      hasLength(1),
    );
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pumpAndSettle();
    expect(
      app.sheet.deviceById('q')!.labels.pins.values.where((p) => p.hidden),
      isEmpty,
    );
  });

  testWidgets('Enter uses the latest edit even before the next frame', (
    tester,
  ) async {
    await mountEditor(tester, wiredPoles());
    await _open(tester);
    await _search(tester, 'pristroje seskupit');
    tester.testTextInput.enterText('pristroje seskupit umist');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final groups = tester.widget<DropdownButton<StructureAspect>>(
      find.byType(DropdownButton<StructureAspect>),
    );
    expect(groups.value, StructureAspect.location);
  });

  testWidgets('a grouping command opens the device tab and sets the dropdown', (
    tester,
  ) async {
    await mountEditor(tester, wiredPoles());
    await _open(tester);
    await _search(tester, 'pristroje seskupit umist');
    await _click(tester, _item(l10n.locationDesignation));
    final groups = tester.widget<DropdownButton<StructureAspect>>(
      find.byType(DropdownButton<StructureAspect>),
    );
    expect(groups.value, StructureAspect.location);
    await _click(tester, _button);
    await _search(tester, l10n.findSymbol);
    await _click(tester, _item(l10n.findSymbol));
    final input = tester.widget<TextField>(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == l10n.findSymbol,
      ),
    );
    expect(input.focusNode!.hasFocus, isTrue);
  });

  testWidgets('report navigation and template settings use the active report', (
    tester,
  ) async {
    final project = _project().copyWith(
      pages: [
        Sheet(
          id: 'report',
          name: 'Report',
          number: '1',
          type: SheetType.billOfMaterials,
          report: const BomTableSpec(kind: BomReportKind.components),
        ),
      ],
      components: [
        for (var i = 1; i <= 100; i++)
          Component(
            id: 'k$i',
            reference: ComponentReference(localDesignation: 'K$i'),
          ),
      ],
    );
    layoutDocument(project);
    final app = await mountEditor(tester, project);
    await _open(tester);
    await _search(tester, l10n.previousReportPage);
    expect(
      tester.widget<ListTile>(_item(l10n.previousReportPage)).enabled,
      isFalse,
    );
    await _search(tester, l10n.nextReportPage);
    await _click(tester, _item(l10n.nextReportPage));
    expect(app.viewport.currentView!.page, 1);
    tester.view.physicalSize = const Size(1024, 640);
    await tester.pumpAndSettle();
    await _click(tester, _button);
    await _search(tester, l10n.reportTemplateEdit);
    await _click(tester, _item(l10n.reportTemplateEdit));
    expect(find.text(l10n.reportTemplateEdit).hitTestable(), findsOneWidget);
    await _cancel(tester);
  });

  testWidgets('cabinet commands expand the requested content', (tester) async {
    await mountEditor(tester, cabinetProject());
    tester.view.physicalSize = const Size(1024, 640);
    await tester.pumpAndSettle();
    await _click(tester, _button);
    await _search(tester, 'rezerva na vodic');
    await _click(tester, _item(Msg.cabinetWiring.render()));
    expect(find.text(l10n.wireReserve).hitTestable(), findsOneWidget);
    await _cancel(tester);
    await _click(tester, _button);
    await _search(tester, l10n.cabinetBreakdown);
    await _click(tester, _item(l10n.cabinetBreakdown));
    expect(find.text(l10n.cabinetScope).hitTestable(), findsOneWidget);
    await _cancel(tester);
  });

  testWidgets('closing the last project leaves search on the start screen', (
    tester,
  ) async {
    await mountEditor(tester, _project());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    await _launch(tester, l10n.file, l10n.closeActiveProject);
    expect(workspace.activeOrNull, isNull);
    expect(find.byType(WorkspaceStart), findsOneWidget);
    expect(_button.hitTestable(), findsOneWidget);
    await _open(tester);
    final commands =
        tester.widget<CommandPalette>(find.byType(CommandPalette)).commands;
    expect(
      commands.map((c) => c.title),
      unorderedEquals([
        l10n.newProject,
        l10n.openProjectLabel,
        l10n.recentProjects,
        l10n.interfacePreferencesMenu,
        l10n.keyboardShortcuts,
        l10n.drawingCursor,
        for (final theme in EcadAppearance.values) l10n.theme(theme.label),
      ]),
    );
    await _search(tester, l10n.keyboardShortcuts);
    await _click(tester, _item(l10n.keyboardShortcuts));
    expect(find.byKey(const ValueKey('shortcuts-search')), findsOneWidget);
    await _click(tester, find.widgetWithText(TextButton, l10n.cancel));
    await _click(tester, _button);
    await _search(tester, l10n.recentProjects);
    await _click(tester, _item(l10n.recentProjects));
    expect(find.text(l10n.localProjectsLabel), findsOneWidget);
    await _cancel(tester);
    await _launch(tester, l10n.file, l10n.newProject);
    expect(workspace.activeOrNull, isNotNull);
    expect(find.byType(WorkspaceStart), findsNothing);
  });

  testWidgets('closing all through search resolves unsaved properties first', (
    tester,
  ) async {
    final app = await mountEditor(tester, wiredPoles());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    app
      ..select({'q'})
      ..setPanel(SidePanel.properties);
    await tester.pumpAndSettle();
    final description = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == l10n.descriptionLabel,
    );
    await tester.enterText(description, 'Main switch');
    await _launch(tester, l10n.file, l10n.newProject);
    final projects = workspace.documents;
    expect(projects, hasLength(2));
    await _launch(tester, l10n.file, l10n.closeAllProjects);
    expect(find.text(l10n.unappliedProperties), findsOneWidget);
    expect(find.widgetWithText(TextButton, l10n.discard), findsOneWidget);
    await _click(tester, find.widgetWithText(TextButton, l10n.cancel));
    expect(workspace.documents, projects);
    expect(
      tester.widget<TextField>(description).controller!.text,
      'Main switch',
    );
    await _launch(tester, l10n.file, l10n.closeAllProjects);
    await _click(tester, find.widgetWithText(FilledButton, l10n.apply));
    expect(workspace.documents, isEmpty);
    expect(
      app.project.componentById('component_q')!.description,
      'Main switch',
    );
    expect(find.byType(WorkspaceStart), findsOneWidget);
  });

  testWidgets('search rejects an action after switching away and back', (
    tester,
  ) async {
    final app = await mountEditor(tester, _project());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    await _open(tester);
    await _search(tester, l10n.closeActiveProject);
    workspace.add(
      EditorController(
        initialProject: _project().copyWith(name: 'Other'),
        autosaveEnabled: false,
      ),
    );
    workspace.openSheet(app, app.activeSheetId);
    await tester.pumpAndSettle();
    await _click(tester, _item(l10n.closeActiveProject));
    expect(find.text(l10n.menuContextChanged), findsOneWidget);
    expect(workspace.documents, hasLength(2));
    expect(workspace.active, app);
  });

  testWidgets(
    'a device destination reopens its sheet after closing the last tab',
    (tester) async {
      final app = await mountEditor(tester, _remoteDevices());
      final workspace =
          tester
              .widget<EditorWorkspace>(find.byType(EditorWorkspace))
              .workspace!;
      app.setSheet('north');
      await tester.pumpAndSettle();
      for (final tab in workspace.tabs) {
        workspace.closeTab(tab);
      }
      await tester.pumpAndSettle();
      expect(workspace.activeTab, isNull);
      await _launch(
        tester,
        l10n.devices,
        l10n.goToSheet(fullPageDesignation(app.sheet)),
      );
      final id = app.project.components.first.id;
      await _click(tester, find.byKey(ValueKey(('choose-component', id))));
      expect(workspace.activeTab?.sheetId, 'north');
    },
  );

  testWidgets('validation-only projects still show unavailable commands', (
    tester,
  ) async {
    final json = jsonDecode(jsonEncode(wiredPoles().toJson()));
    json['pages'][0]['devices'][0]['symbol']['kind'] = 'unlisted';
    final app = await mountEditor(tester, EcadProject.fromJson(json));
    expect(app.readOnly, isTrue);
    await _open(tester);
    await _search(tester, l10n.renameSheet);
    expect(tester.widget<ListTile>(_item(l10n.renameSheet)).enabled, isFalse);
    expect(find.text(l10n.commandReadOnly), findsOneWidget);
    await _search(tester, l10n.devices);
    expect(tester.widget<ListTile>(_item(l10n.devices)).enabled, isFalse);
    await _search(tester, l10n.openProjectLabel);
    expect(
      tester.widget<ListTile>(_item(l10n.openProjectLabel)).enabled,
      isTrue,
    );
  });

  testWidgets('an article chosen after a project switch is ignored', (
    tester,
  ) async {
    final app = await mountEditor(
      tester,
      _project().copyWith(
        articles: const [Article(id: 'a', name: 'A', unit: QuantityUnit.piece)],
      ),
    );
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    await _open(tester);
    await _search(tester, l10n.copyArticle);
    await _click(tester, _item(l10n.copyArticle));
    final other = EditorController(
      initialProject: _project().copyWith(name: 'Other'),
      autosaveEnabled: false,
    );
    workspace.add(other);
    await tester.pumpAndSettle();
    await _click(tester, find.byKey(const ValueKey(('choose-article', 'a'))));
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(l10n.commandTargetChanged), findsOneWidget);
    expect(app.project.articles, hasLength(1));
    expect(other.project.articles, isEmpty);
  });

  for (final change in ['project', 'sheet', 'selection', 'assignment']) {
    testWidgets(
      'a stale article draft cannot be saved after a change of $change',
      (tester) async {
        final base = wiredPoles();
        final project = base.copyWith(
          pages: [
            ...base.pages,
            Sheet(id: 'second', name: 'Other', number: '2'),
          ],
          articles: const [
            Article(id: 'a', name: 'Relay', unit: QuantityUnit.piece),
          ],
        );
        final app = await mountEditor(tester, project);
        final workspace =
            tester
                .widget<EditorWorkspace>(find.byType(EditorWorkspace))
                .workspace!;
        app.select({'q'});
        await tester.pumpAndSettle();
        await _open(tester);
        final command =
            change == 'assignment' ? l10n.articleAssign : l10n.copyArticle;
        await _search(tester, command);
        await _click(tester, _item(command));
        await _click(
          tester,
          find.byKey(const ValueKey(('choose-article', 'a'))),
        );
        final save = find.widgetWithText(FilledButton, l10n.save);
        expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
        switch (change) {
          case 'sheet':
            workspace.openSheet(app, 'second');
          case 'selection':
            app.select({'d0'});
          default:
            workspace.add(
              EditorController(
                initialProject: _project(),
                autosaveEnabled: false,
              ),
            );
        }
        await tester.pumpAndSettle();
        final other = workspace.active.project;
        await _click(tester, save);
        expect(find.text(l10n.commandTargetChanged), findsOneWidget);
        expect(app.project, same(project));
        expect(workspace.active.project, same(other));
        expect(app.canUndo || workspace.active.canUndo, isFalse);
      },
    );
  }

  testWidgets(
    'forms from search do not change a project after switching away',
    (tester) async {
      final project = _remoteDevices();
      final app = await mountEditor(tester, project);
      final workspace =
          tester
              .widget<EditorWorkspace>(find.byType(EditorWorkspace))
              .workspace!;
      final other = EditorController(
        initialProject: _project(),
        autosaveEnabled: false,
      );
      workspace.add(other);
      for (final (title, confirm) in [
        (l10n.renameProject, l10n.saveName),
        (l10n.renameSheet, l10n.saveName),
        (l10n.addSheet, l10n.createSheet),
        (l10n.deleteSheet, l10n.deleteSheetLabel),
      ]) {
        workspace.openSheet(app, 'sheet');
        await tester.pumpAndSettle();
        await _click(tester, _button);
        await _search(tester, title);
        await _click(tester, _item(title));
        if (title != l10n.deleteSheet) {
          await tester.enterText(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            ),
            'Edited',
          );
        }
        workspace.openSheet(other, 'sheet');
        await tester.pumpAndSettle();
        await _click(tester, find.widgetWithText(FilledButton, confirm));
        expect(find.text(l10n.commandTargetChanged), findsOneWidget);
        expect(app.project, same(project));
        expect(app.canUndo || other.canUndo, isFalse);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
      }
    },
  );

  for (final ports in [true, false]) {
    testWidgets(
      'nested ${ports ? 'port' : 'component'} editor from search rejects a changed target',
      (tester) async {
        final project = editing.editingProject();
        final app = await mountEditor(tester, project);
        app.select({'symbol'});
        await tester.pumpAndSettle();
        await _open(tester);
        final title = ports ? l10n.deviceProperties : l10n.selectionProperties;
        await _search(tester, title);
        await _click(tester, _item(title));
        await editing.click(
          tester,
          ports
              ? l10n.functionBlockAndTerminals
              : l10n.componentArticleAndAvailability,
        );
        await tester.enterText(
          editing.field(ports ? l10n.functionName : l10n.designation).last,
          ports ? 'New function' : '-K7',
        );
        final workspace =
            tester
                .widget<EditorWorkspace>(find.byType(EditorWorkspace))
                .workspace!;
        if (ports) {
          app.setSheet('other');
        } else {
          workspace.add(
            EditorController(
              initialProject: project.copyWith(name: 'Other'),
              autosaveEnabled: false,
            ),
          );
        }
        await tester.pumpAndSettle();
        await editing.click(tester, l10n.save);
        expect(find.text(l10n.commandTargetChanged), findsOneWidget);
        expect(app.project, same(project));
        expect(workspace.documents.any((doc) => doc.canUndo), isFalse);
      },
    );
  }

  testWidgets('canvas commands stay available after closing search', (
    tester,
  ) async {
    await mountEditor(tester, wiredPoles());
    await _launch(tester, l10n.navigation, l10n.coordinateEntry);
    expect(
      find.widgetWithText(AlertDialog, l10n.coordinateEntry),
      findsOneWidget,
    );
    await _cancel(tester);
    await _launch(tester, l10n.navigation, l10n.chooseOverlappingObjects);
    expect(find.byType(PopupMenuItem<String>), findsWidgets);
  });

  testWidgets('panel commands recheck the width on activation', (tester) async {
    await mountEditor(tester, _project());
    tester.view.physicalSize = const Size(960, 640);
    await tester.pumpAndSettle();
    await _open(tester);
    await _search(tester, l10n.devices);
    expect(tester.widget<ListTile>(_item(l10n.devices)).enabled, isTrue);
    tester.view.physicalSize = const Size(900, 640);
    await tester.pumpAndSettle();
    await _click(tester, _item(l10n.devices));
    expect(find.byType(ProjectPanel), findsNothing);
    expect(find.text(l10n.commandWideWindow), findsOneWidget);
  });

  testWidgets('an empty drawing has no overlap picker', (tester) async {
    await mountEditor(tester, _project());
    await _open(tester);
    final title = EditorCommand.chooseOverlap.label;
    await _search(tester, title);
    expect(tester.widget<ListTile>(_item(title)).enabled, isFalse);
    expect(find.text(l10n.commandNoVisibleObject), findsOneWidget);
  });

  testWidgets('rotation needs an origin and mounting needs a placement', (
    tester,
  ) async {
    final app = await mountEditor(tester, wiredPoles(automatic: true));
    app.select({AutoConnect.automaticWires(app.sheet).first.id});
    await tester.pumpAndSettle();
    await _open(tester);
    await _search(tester, l10n.rotateSelection);
    expect(
      tester.widget<ListTile>(_item(l10n.rotateSelection)).enabled,
      isFalse,
    );
    expect(find.text(l10n.commandNoRotation), findsOneWidget);
    await _cancel(tester);
    app.select({'q'});
    await tester.pumpAndSettle();
    await _open(tester);
    await _search(tester, l10n.rotateSelection);
    expect(
      tester.widget<ListTile>(_item(l10n.rotateSelection)).enabled,
      isTrue,
    );
    await _search(tester, l10n.chooseMountingView);
    expect(
      tester.widget<ListTile>(_item(l10n.chooseMountingView)).enabled,
      isFalse,
    );
    expect(find.text(l10n.commandNoMounting), findsOneWidget);
  });

  testWidgets('a project without a tab cannot modify its last sheet', (
    tester,
  ) async {
    final app = await mountEditor(tester, wiredPoles());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    app
      ..renameSheet('Renamed')
      ..select({'q'});
    expect(app.canUndo, isTrue);
    workspace.closeTab(workspace.activeTab!);
    await tester.pumpAndSettle();
    await _click(tester, _button);
    final commands =
        tester.widget<CommandPalette>(find.byType(CommandPalette)).commands;
    for (final title in [
      l10n.showAssistant,
      l10n.undo,
      l10n.editHistory,
      l10n.wireNumberPreview,
      l10n.referenceFunction,
    ]) {
      expect(
        commands.singleWhere((c) => c.title == title).reason,
        l10n.openASheetFromTheProjectTree,
        reason: title,
      );
    }
    await _search(tester, l10n.sheetLocked);
    expect(tester.widget<ListTile>(_item(l10n.sheetLocked)).enabled, isFalse);
    expect(find.text(l10n.openASheetFromTheProjectTree), findsWidgets);
    await _search(tester, l10n.openSheet);
    await _click(tester, _item(l10n.openSheet));
    expect(workspace.activeTab?.sheetId, app.activeSheetId);
  });
}
