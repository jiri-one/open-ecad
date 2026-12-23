// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/app/workspace_controller.dart';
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
import 'tooltip_finder.dart';
import 'workspace_isolation_test.dart' show screen, syntheticProject;

class _Files extends MemoryPersistence {
  @override
  Future<List<String>> listRecoveryIds() async => [];

  bool fail = false;

  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async {
    if (fail) throw StateError('Disk full');
    return super.saveWorkingCopy(copy, encoded: encoded);
  }

  LoadedProject? next;
  int picks = 0;

  @override
  Future<LoadedProject?> pickAndLoad() async {
    picks++;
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

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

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
    });
  }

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
    'close all leaves only workspace actions, settings and recoverable projects',
    (tester) async {
      final doc = EditorController(initialProject: syntheticProject('First'));
      final workspace = await _mount(tester, doc);
      final second = EditorController(
        initialProject: syntheticProject('Second'),
      );
      workspace.add(second);
      second.renameProject('Last edit');
      second.showDiagnostics();
      await tester.pumpAndSettle();
      await _file(tester, l10n.closeAllProjects);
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
