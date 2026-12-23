// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/app/workspace_controller.dart';
import 'package:open_ecad/editor/mounting_canvas.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/assistant_panel.dart';
import 'package:open_ecad/widgets/findings_panel.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/project_heading.dart';
import 'package:open_ecad/widgets/project_panel.dart';
import 'package:open_ecad/widgets/properties_panel.dart';
import 'package:open_ecad/widgets/sheet_context_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_editing_feedback_test.dart' show MemoryPersistence;
import 'function_reference_fixture.dart';
import 'mirror_test.dart' show screenPoint;
import 'mounting_navigation_test.dart' show navigationProject;
import 'tooltip_finder.dart';
import 'workspace_isolation_test.dart' show screen, syntheticProject;

class _Files extends MemoryPersistence {
  @override
  Future<List<String>> listRecoveryIds() async => [];

  bool fail = false;
  Completer<void>? saving;
  Completer<LoadedProject>? opening;

  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async {
    if (saving != null) await saving!.future;
    if (fail) throw StateError('Disk full');
    return super.saveWorkingCopy(copy, encoded: encoded);
  }

  LoadedProject? next;
  int picks = 0;

  @override
  Future<LoadedProject?> pickAndLoad() async {
    picks++;
    if (opening != null) return opening!.future;
    return next;
  }
}

Future<WorkspaceController> _mount(
  WidgetTester tester,
  EditorController doc,
) async {
  screen(tester);
  addTearDown(doc.dispose);
  await tester.pumpWidget(OpenEcadApp(controller: doc));
  await tester.pumpAndSettle();
  return tester
      .widget<EditorWorkspace>(find.byType(EditorWorkspace))
      .workspace!;
}

Finder _sheet(EditorController doc, {bool tab = false}) =>
    find.byWidgetPredicate(
      (w) =>
          w is SheetContextMenu &&
          w.controller == doc &&
          w.sheet.id == doc.activeSheetId &&
          (tab ? w.child is Container : w.child is ListTile),
    );

Future<void> _tap(
  WidgetTester tester,
  Finder target, {
  bool right = false,
}) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(
    target,
    kind: PointerDeviceKind.mouse,
    buttons: right ? kSecondaryMouseButton : kPrimaryMouseButton,
  );
  await tester.pumpAndSettle();
}

Future<void> _ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

Future<void> _file(WidgetTester tester, String item) async {
  await _tap(tester, findTooltip(l10n.file));
  await _tap(tester, find.widgetWithText(PopupMenuItem<String>, item));
}

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a section command survives completion of the working copy', (
    tester,
  ) async {
    final files = _Files()..saving = Completer<void>();
    final doc = EditorController(
      initialProject: EcadProject(
        id: 'cabinet',
        name: 'Cabinet',
        sections: const [SheetSection(id: 'io', name: 'Signals', number: '5')],
        pages: [
          Sheet(id: 'inputs', name: 'Inputs', number: '5.1', sectionId: 'io'),
        ],
      ),
      persistence: files,
    );
    await _mount(tester, doc);
    await _tap(tester, findTooltip(RegExp(r'^5 +Signals$')));
    expect(doc.changesSaved, isFalse);
    files.saving!.complete();
    await tester.pumpAndSettle();
    expect(doc.changesSaved, isTrue);
    await _tap(tester, find.text(l10n.addToSection));
    expect(doc.project.pages.map((s) => s.sectionId), ['io', 'io']);
    expect(doc.undoHistory, hasLength(1));
    expect(find.text(l10n.menuContextChanged), findsNothing);
  });

  for (final settings in [false, true]) {
    testWidgets(
      'opening a twin while ${settings ? 'Settings' : 'File'} is open warns and cancels',
      (tester) async {
        final files = _Files()..opening = Completer<LoadedProject>();
        final data = syntheticProject('Twin');
        final first = EditorController(
          initialProject: data,
          persistence: files,
        );
        final workspace = await _mount(tester, first);
        await _ctrl(tester, LogicalKeyboardKey.keyO);
        expect(files.picks, 1);
        await _tap(
          tester,
          findTooltip(settings ? l10n.applicationSettings : l10n.file),
        );
        files.opening!.complete(LoadedProject(data, fileName: 'copy.oecad'));
        await tester.pumpAndSettle();
        final second = workspace.active;
        expect(second, isNot(same(first)));
        final grids = [first.showGrid, second.showGrid];
        await _tap(
          tester,
          find.widgetWithText(
            settings ? CheckedPopupMenuItem<String> : PopupMenuItem<String>,
            settings ? l10n.showGrid : l10n.renameProject,
          ),
        );
        expect(find.byType(AlertDialog), findsNothing);
        expect([first.showGrid, second.showGrid], grids);
        expect(find.text(l10n.menuContextChanged), findsOneWidget);
      },
    );
  }

  for (final language in ['cs', 'en']) {
    testWidgets('row, tab and properties share the current lock ($language)', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final doc = EditorController(
        initialProject: syntheticProject('One'),
        persistence: MemoryPersistence(),
      );
      await _mount(tester, doc);
      final row = _sheet(doc);
      final tab = _sheet(doc, tab: true);
      Future<void> choose(String label) =>
          _tap(tester, find.widgetWithText(PopupMenuItem<String>, label));
      void checkLock() {
        expect(doc.sheet.locked, isTrue);
        for (final target in [row, tab]) {
          expect(
            find.descendant(
              of: target,
              matching: find.byIcon(Icons.lock_outline),
            ),
            findsOneWidget,
          );
        }
        expect(find.text(l10n.sheetIsLocked), findsOneWidget);
        expect(find.text(l10n.unlock), findsOneWidget);
      }

      await _tap(tester, findTooltip(l10n.sheetProperties));
      doc.reportStatus('Background update');
      await tester.pump();
      await choose(l10n.sheetLocked);
      checkLock();
      expect(doc.status, l10n.sheetLockedStatus('01'));
      await _tap(tester, row, right: true);
      await choose(l10n.unlockSheet);
      expect(doc.sheet.locked, isFalse);
      await _tap(tester, tab, right: true);
      await choose(l10n.sheetLocked);
      checkLock();
      await _tap(tester, find.text(l10n.unlock));
      expect(doc.sheet.locked, isFalse);
      expect(find.text(l10n.sheetIsLocked), findsNothing);
      await _tap(tester, find.text(l10n.properties));
      await _tap(tester, find.text(l10n.sheetLocked));
      checkLock();
      await _tap(tester, find.text(l10n.unlockSheet));
      expect(doc.sheet.locked, isFalse);
      expect(doc.undoHistory, hasLength(6));

      await _tap(tester, findTooltip(l10n.sheetProperties));
      doc.renameProject('Revised');
      await tester.pump();
      await choose(l10n.sheetLocked);
      expect(doc.sheet.locked, isFalse);
      expect(doc.undoHistory, hasLength(7));
      expect(find.text(l10n.menuContextChanged), findsOneWidget);
    });
  }

  testWidgets('a right-click command reports a changed revision', (
    tester,
  ) async {
    final doc = EditorController(
      initialProject: syntheticProject('One'),
      persistence: _Files(),
    );
    await _mount(tester, doc);
    await _tap(tester, _sheet(doc), right: true);
    doc.renameProject('Revised');
    await tester.pumpAndSettle();
    await _tap(tester, find.text(l10n.sheetLocked));
    expect(find.text(l10n.menuContextChanged), findsOneWidget);
    expect(doc.sheet.locked, isFalse);
    expect(doc.undoHistory, hasLength(1));
  });

  testWidgets(
    'a locked coil keeps its contact image destination after a remote edit',
    (tester) async {
      final seed = relayViews();
      final engine = ProjectEngine(
        seed.copyWith(
          pages: [...seed.pages.take(2), seed.pages.last.copyWith(number: '3')],
          referenceSettings: const ReferenceSettings(
            order: ReferenceOrder.number,
            automaticContactImages: true,
          ),
        ),
      );
      engine.execute(const [
        SetPreferredOccurrence('overview', 'copy1'),
      ], expectedRevision: 0);
      final doc = EditorController(
        initialProject: engine.project,
        persistence: MemoryPersistence(),
      );
      final workspace = await _mount(tester, doc);
      final other = EditorController(
        initialProject: engine.project,
        persistence: MemoryPersistence(),
      );
      workspace.add(other);
      await tester.pumpAndSettle();
      await _tap(tester, _sheet(doc, tab: true));
      await _tap(tester, _sheet(doc), right: true);
      await _tap(tester, find.text(l10n.sheetLocked));
      expect(other.sheet.locked, isFalse);
      final before = doc.project;
      expect(before.pages.first.locked, isTrue);
      await _tap(tester, find.textContaining('· Overview').first);
      expect(workspace.active, doc);
      await tester.tapAt(
        screenPoint(tester, doc, doc.sheet.deviceById('copy1')!.position),
      );
      await tester.pumpAndSettle();
      expect(doc.selectedIds, {'copy1'});
      if (doc.sidePanel != SidePanel.properties) {
        await _tap(tester, find.text(l10n.properties));
      }
      await _tap(tester, find.text(l10n.referenceSettings));
      await _tap(tester, find.byKey(const ValueKey('preferred-occurrence')));
      await _tap(tester, find.textContaining('· dev_contact').last);
      await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
      expect(find.text(Msg.lockedSheetPrint('1').render()), findsWidgets);
      expect(doc.status, contains(l10n.unlockSheet));
      expect(doc.project, same(before));
      expect(doc.undoHistory, hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('1 · Control').first);
      await _tap(tester, find.text(l10n.unlock));
      final link = SchematicLayout(doc.resolver, doc.sheet)
          .contactImages['dev_coil']!
          .references
          .singleWhere((r) => r.target.device.id == 'copy1');
      final p = link.bounds.center;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tapAt(screenPoint(tester, doc, Vec2(p.dx, p.dy)));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(doc.sheet.number, '3');
      expect(doc.selectedIds, {'copy1'});
    },
  );

  testWidgets(
    'last tab closes independently and can be reopened from the tree',
    (tester) async {
      final doc = EditorController(
        initialProject: syntheticProject('Open'),
        persistence: MemoryPersistence(),
      );
      final workspace = await _mount(tester, doc);
      doc.select({'q'});
      await tester.pumpAndSettle();
      await _tap(tester, findTooltip(l10n.closeTab('01')));
      expect(workspace.documents, [doc]);
      expect(workspace.activeTab, isNull);
      expect(workspace.tabs, isEmpty);
      expect(find.byType(SchematicCanvas), findsNothing);
      expect(find.text(l10n.openASheetFromTheProjectTree), findsOneWidget);
      expect(find.byType(AssistantPanel), findsNothing);
      expect(find.byType(PropertiesPanel), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await _ctrl(tester, LogicalKeyboardKey.keyL);
      expect(doc.canUndo, isFalse);
      expect(workspace.tabs, isEmpty);
      await _tap(tester, _sheet(doc));
      expect(find.byType(SchematicCanvas), findsOneWidget);
      expect(
        workspace.activeTab,
        SheetTab(doc.documentSessionId, doc.sheet.id),
      );
    },
  );

  testWidgets(
    'device commands reopen the selected sheet after its last tab closed',
    (tester) async {
      final project = navigationProject();
      final doc = EditorController(
        initialProject: project.copyWith(
          pages: project.pages.where((s) => s.id != 'auxiliary').toList(),
        ),
        persistence: _Files(),
      );
      final workspace = await _mount(tester, doc);
      await _tap(tester, find.widgetWithText(Tab, l10n.devices));
      final actions = find.descendant(
        of: find.byKey(PageStorageKey('${doc.documentSessionId}-relay')),
        matching: find.byType(PopupMenuButton<String>),
      );
      for (final (sheet, label, selection) in [
        ('mounting', l10n.chooseMountingView, {'placement-relay'}),
        ('schematic', l10n.goToSheet('3'), <String>{}),
        ('schematic', l10n.chooseSchematicOccurrence, {'main'}),
      ]) {
        workspace.openSheet(doc, sheet, newTab: false);
        await tester.pumpAndSettle();
        await _tap(tester, findTooltip(l10n.closeTab(doc.sheet.number)));
        doc.reportStatus('Background update');
        await tester.pumpAndSettle();
        expect(workspace.tabs, isEmpty);
        await _tap(tester, actions);
        await _tap(tester, find.text(label));
        expect(workspace.tabs, [SheetTab(doc.documentSessionId, sheet)]);
        expect(workspace.activeTab, workspace.tabs.single);
        expect(doc.selectedIds, selection);
        expect(
          find.byType(sheet == 'mounting' ? MountingCanvas : SchematicCanvas),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets(
    'a hidden draft survives cancel and invalid input until explicitly discarded',
    (tester) async {
      final doc = EditorController(
        initialProject: syntheticProject('Draft'),
        persistence: _Files(),
      );
      final workspace = await _mount(tester, doc);
      final original = doc.project;
      doc
        ..select({'q'})
        ..setPanel(SidePanel.properties);
      await tester.pumpAndSettle();
      final description = _field(l10n.descriptionLabel);
      final x = _field(l10n.xPosition);
      await tester.enterText(x, '400,');
      await _tap(tester, findTooltip(l10n.closeTab('01')));
      await _tap(tester, _sheet(doc));
      expect(tester.widget<TextField>(x).controller!.text, '400,');
      await tester.enterText(description, 'Main switch');
      await tester.pumpAndSettle();
      await _tap(tester, findTooltip(l10n.closeTab('01')));
      expect(workspace.tabs, isEmpty);
      await _tap(tester, _sheet(doc));
      expect(
        tester.widget<TextField>(description).controller!.text,
        'Main switch',
      );
      await tester.enterText(x, 'invalid');
      await _tap(tester, findTooltip(l10n.closeTab('01')));
      expect(await workspace.closeDocument(doc), isFalse);
      await _file(tester, l10n.closeActiveProject);
      expect(find.text(l10n.unappliedProperties), findsOneWidget);
      await _tap(tester, find.widgetWithText(TextButton, l10n.cancel));
      expect(
        tester.widget<TextField>(description).controller!.text,
        'Main switch',
      );
      await _file(tester, l10n.closeActiveProject);
      await _tap(tester, find.widgetWithText(FilledButton, l10n.apply));
      expect(workspace.active, doc);
      expect(doc.project, same(original));
      expect(tester.widget<TextField>(x).controller!.text, 'invalid');
      await _file(tester, l10n.closeActiveProject);
      await _tap(tester, find.widgetWithText(TextButton, l10n.discard));
      expect(workspace.documents, isEmpty);
      expect(doc.project, same(original));
    },
  );

  testWidgets('drawing and mounting drafts are applied on their own sheets', (
    tester,
  ) async {
    final seed = navigationProject();
    final doc = EditorController(
      initialProject: seed.copyWith(
        pages: [
          for (final page in seed.pages)
            if (page.id == 'schematic')
              page.copyWith(
                graphics: [
                  DrawingElement(
                    id: 'caption',
                    kind: DrawingKind.text,
                    position: const Vec2(100, 200),
                    width: 130,
                    height: 24,
                    text: 'Original',
                  ),
                ],
              )
            else
              page,
        ],
      ),
      persistence: _Files(),
    );
    final workspace = await _mount(tester, doc);
    doc
      ..select({'placement-relay'})
      ..setPanel(SidePanel.properties);
    await tester.pumpAndSettle();
    await tester.enterText(_field(l10n.centreXMm), '75');
    workspace.openSheet(doc, 'schematic', newTab: false);
    doc.select({'caption'});
    await tester.pumpAndSettle();
    await _tap(tester, find.text(l10n.applyProperties));
    expect(doc.canUndo, isFalse);
    await tester.enterText(_field(l10n.textTool), 'Output circuit');
    await _tap(tester, findTooltip(l10n.closeTab('3')));
    expect(doc.pendingProperties, hasLength(2));
    await _file(tester, l10n.closeActiveProject);
    for (final id in ['mounting', 'schematic']) {
      expect(workspace.activeTab?.sheetId, id);
      await _tap(tester, find.widgetWithText(FilledButton, l10n.apply));
    }
    expect(workspace.documents, isEmpty);
    expect(doc.project.mountingLayouts.single.placements.first.centerMm.x, 75);
    expect(
      doc.project.sheetById('schematic')!.graphics.single.text,
      'Output circuit',
    );
    expect(doc.undoHistory, hasLength(2));
  });

  testWidgets(
    'cancelling a draft during close all keeps every project and tab open',
    (tester) async {
      final first = EditorController(
        initialProject: syntheticProject('First'),
        persistence: _Files(),
      );
      final workspace = await _mount(tester, first);
      first
        ..select({'q'})
        ..setPanel(SidePanel.properties);
      await tester.pumpAndSettle();
      final description = _field(l10n.descriptionLabel);
      await tester.enterText(description, 'Main switch');
      await _file(tester, l10n.newProject);
      final projects = workspace.documents;
      final tabs = workspace.tabs;
      expect(projects, hasLength(2));
      expect(tabs, hasLength(2));

      await _file(tester, l10n.closeAllProjects);
      expect(find.text(l10n.unappliedProperties), findsOneWidget);
      expect(workspace.documents, projects);
      expect(workspace.tabs, tabs);
      await _tap(tester, find.widgetWithText(TextButton, l10n.cancel));
      expect(workspace.documents, projects);
      expect(workspace.tabs, tabs);
      expect(
        tester.widget<TextField>(description).controller!.text,
        'Main switch',
      );
    },
  );

  testWidgets(
    'close all leaves only workspace actions, settings and recoverable projects',
    (tester) async {
      final doc = EditorController(initialProject: syntheticProject('First'));
      final workspace = await _mount(tester, doc);
      final second = EditorController(
        initialProject: syntheticProject('Second'),
      );
      workspace.add(second);
      second.renameProject('Last edit');
      await tester.pumpAndSettle();
      final input = find.descendant(
        of: find.byType(AssistantPanel),
        matching: find.byType(TextField),
      );
      await tester.enterText(input, 'Find the contacts');
      second
        ..select({'q'})
        ..setPanel(SidePanel.properties);
      await tester.pumpAndSettle();
      await tester.enterText(
        _field(l10n.descriptionLabel),
        'Feeder protection',
      );
      second.showDiagnostics();
      await tester.pumpAndSettle();
      await _file(tester, l10n.closeAllProjects);
      expect(find.text(l10n.unappliedProperties), findsOneWidget);
      await _tap(tester, find.widgetWithText(FilledButton, l10n.apply));
      expect(workspace.documents, isEmpty);
      expect(workspace.activeOrNull, isNull);
      expect(workspace.tabs, isEmpty);
      expect(workspace.activeTab, isNull);
      expect(await workspace.exportProjectCopy(), isFalse);
      expect(workspace.adjacentSheet(1), isNull);
      for (final type in [
        ProjectPanel,
        AssistantPanel,
        PropertiesPanel,
        FindingsPanel,
        SchematicCanvas,
      ]) {
        expect(find.byType(type, skipOffstage: false), findsNothing);
      }
      expect(findTooltip(l10n.mcpTitle), findsNothing);
      expect(find.text(l10n.noOpenProject), findsOneWidget);
      expect(find.text(l10n.newProject), findsOneWidget);
      expect(find.text(l10n.openProjectLabel), findsOneWidget);
      expect(find.text(l10n.recentProjects), findsOneWidget);
      expect(find.text('First'), findsOneWidget);
      for (final key in [
        LogicalKeyboardKey.keyL,
        LogicalKeyboardKey.keyZ,
        LogicalKeyboardKey.keyV,
      ]) {
        await _ctrl(tester, key);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await _tap(tester, findTooltip(l10n.applicationSettings));
      expect(find.text(l10n.showGrid), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _tap(tester, findTooltip(l10n.file));
      expect(find.text(l10n.closeActiveProject), findsNothing);
      expect(find.text(l10n.validateProject), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Last edit'));
      expect(workspace.documents, hasLength(1));
      expect(workspace.active.project.name, 'Last edit');
      expect(workspace.active.documentSessionId, second.documentSessionId);
      expect(workspace.active, isNot(same(second)));
      expect(
        workspace.active.project.componentById('component_q')!.description,
        'Feeder protection',
      );
      expect(
        tester.widget<TextField>(input).controller!.text,
        'Find the contacts',
      );
      expect(find.byType(SchematicCanvas), findsOneWidget);
    },
  );

  testWidgets('a failed save stops close all without losing edits', (
    tester,
  ) async {
    final files = _Files();
    final first = EditorController(
      initialProject: syntheticProject('First'),
      persistence: files,
    );
    final workspace = await _mount(tester, first);
    workspace.create();
    final second = workspace.active;
    files.fail = true;
    second.renameProject('Pending');
    workspace.openSheet(first, first.activeSheetId);
    await tester.pumpAndSettle();
    await _file(tester, l10n.closeAllProjects);
    expect(find.text(l10n.couldNotSaveProject), findsOneWidget);
    await _tap(tester, find.text(l10n.continueEditing));
    expect(workspace.active, same(second));
    expect(workspace.documents, [first, second]);
    expect(second.project.name, 'Pending');
    expect(second.changesSaved, isFalse);
    files.fail = false;
    await _file(tester, l10n.closeAllProjects);
    expect(workspace.documents, isEmpty);
  });

  testWidgets(
    'folder menu closes the last project and open works from an empty workspace',
    (tester) async {
      final files = _Files();
      final doc = EditorController(
        initialProject: syntheticProject('First'),
        persistence: files,
      );
      final workspace = await _mount(tester, doc);
      await _tap(tester, findTooltip(l10n.projectWithDetails('First')));
      doc.reportStatus('Background update');
      await tester.pump();
      await _tap(tester, find.text(l10n.closeProject));
      expect(workspace.documents, isEmpty);
      await _tap(tester, find.text(l10n.openProjectLabel));
      expect(workspace.documents, isEmpty);
      expect(find.text(l10n.openCancelled), findsOneWidget);
      files.next = LoadedProject(syntheticProject('Picked'));
      await _ctrl(tester, LogicalKeyboardKey.keyO);
      expect(files.picks, 2);
      expect(workspace.active.project.name, 'Picked');
      await _file(tester, l10n.closeActiveProject);
      expect(workspace.documents, isEmpty);
      await _tap(tester, find.text(l10n.newProject));
      expect(workspace.documents, hasLength(1));
      expect(workspace.active.project.automaticName, isTrue);
      expect(find.byType(SchematicCanvas), findsOneWidget);
    },
  );

  testWidgets(
    'tabs and panel headings distinguish files with identical projects and sheet IDs',
    (tester) async {
      final files = _Files();
      final project = syntheticProject('Twin');
      files.next = LoadedProject(project, fileName: r'C:\drawings\left.oecad');
      final first = EditorController(startEmpty: true, persistence: files);
      expect(await first.openProject(), isTrue);
      final workspace = await _mount(tester, first);
      files.next = LoadedProject(project, fileName: '/drawings/right.oecad');
      await _ctrl(tester, LogicalKeyboardKey.keyO);
      final second = workspace.active;
      expect(second, isNot(same(first)));
      final input = find.descendant(
        of: find.byType(AssistantPanel),
        matching: find.byType(TextField),
      );
      await tester.enterText(input, 'Draft for the second project');
      for (final (doc, file) in [
        (first, 'left.oecad'),
        (second, 'right.oecad'),
      ]) {
        await _tap(tester, _sheet(doc, tab: true));
        expect(workspace.active, doc);
        expect(workspace.activeTab?.sessionId, doc.documentSessionId);
        expect(
          tester.widget<TextField>(input).controller!.text,
          doc == second ? 'Draft for the second project' : '',
        );
        expect(
          find.descendant(
            of: _sheet(doc, tab: true),
            matching: find.textContaining(file),
          ),
          findsOneWidget,
        );
        for (final label in [
          l10n.sheets,
          l10n.symbols,
          l10n.articles,
          l10n.devices,
        ]) {
          await _tap(tester, find.widgetWithText(Tab, label));
          expect(
            find.descendant(
              of: find.byType(ProjectHeading),
              matching: find.text('Twin'),
            ),
            findsNWidgets(2),
          );
          expect(
            find.descendant(
              of: find.byType(ProjectHeading),
              matching: find.text(file),
            ),
            findsNWidgets(2),
          );
          expect(
            tester.widget<ProjectPanel>(find.byType(ProjectPanel)).controller,
            doc,
          );
          if (label == l10n.articles || label == l10n.devices) {
            expect(
              tester.widget<InventoryPanel>(find.byType(InventoryPanel)).app,
              doc,
            );
          }
        }
        expect(
          tester
              .widget<AssistantPanel>(
                find.byType(AssistantPanel, skipOffstage: false),
              )
              .controller,
          doc,
        );
        expect(
          tester
              .widget<PropertiesPanel>(
                find.byType(PropertiesPanel, skipOffstage: false),
              )
              .controller,
          doc,
        );
        doc.showDiagnostics();
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(FindingsPanel),
            matching: find.text('Twin · $file'),
          ),
          findsOneWidget,
        );
      }
    },
  );
}
