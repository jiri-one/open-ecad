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
import 'package:open_ecad/app/workspace_controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/keyboard_shortcuts.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/project_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import '../packages/ecad_core/test/support.dart';
import 'mirror_test.dart' show mountEditor;
import 'tooltip_finder.dart';

EcadProject _project() => EcadProject(
  id: 'command-search',
  name: 'Search',
  pages: [Sheet(id: 'sheet', name: 'Sheet', number: '1')],
);

class _NoProjects extends WorkspaceController {
  _NoProjects(super.initial);

  @override
  List<EditorController> get documents => const [];
}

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

void _language(String value) {
  final old = Languages.current;
  Languages.current = value;
  addTearDown(() => Languages.current = old);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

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
    expect(
      find.text(l10n.theOriginalProjectSheetOrLinkChanged),
      findsOneWidget,
    );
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

  testWidgets(
    'only creation, opening and preferences remain without projects',
    (tester) async {
      final app = EditorController(initialProject: _project());
      addTearDown(app.dispose);
      final workspace = _NoProjects(app);
      addTearDown(workspace.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildEcadTheme(app.appearance),
          home: EditorWorkspace(controller: app, workspace: workspace),
        ),
      );
      await tester.pumpAndSettle();
      await _open(tester);
      final commands =
          tester.widget<CommandPalette>(find.byType(CommandPalette)).commands;
      expect(
        commands.map((c) => c.title),
        unorderedEquals([
          l10n.newProject,
          l10n.openProjectLabel,
          l10n.interfacePreferencesMenu,
          l10n.keyboardShortcuts,
          l10n.drawingCursor,
        ]),
      );
      await _search(tester, l10n.keyboardShortcuts);
      await _click(tester, _item(l10n.keyboardShortcuts));
      expect(find.byKey(const ValueKey('shortcuts-search')), findsOneWidget);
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
    expect(app.project.articles, hasLength(1));
    expect(other.project.articles, isEmpty);
  });

  testWidgets('a project without a tab cannot modify its last sheet', (
    tester,
  ) async {
    final app = await mountEditor(tester, _project());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    workspace.closeTab(workspace.activeTab!);
    await tester.pumpAndSettle();
    await _click(tester, _button);
    await _search(tester, l10n.sheetLocked);
    expect(tester.widget<ListTile>(_item(l10n.sheetLocked)).enabled, isFalse);
    expect(find.text(l10n.openASheetFromTheProjectTree), findsWidgets);
    await _search(tester, l10n.openSheet);
    await _click(tester, _item(l10n.openSheet));
    expect(workspace.activeTab?.sheetId, app.activeSheetId);
  });
}
