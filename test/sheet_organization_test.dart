// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/sheet_navigator.dart';
import 'package:open_ecad/widgets/sheet_organization.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EditorController open() {
    final app = EditorController(
      initialProject: EcadProject(
        id: 'p',
        name: 'P',
        sections: const [
          SheetSection(id: 's', name: 'Supply', number: '1'),
          SheetSection(id: 'c', name: 'Control', number: '2'),
        ],
        pages: [
          Sheet(id: 'root', name: 'Cover', number: '1'),
          Sheet(id: 'a', name: 'A', number: '1.1', sectionId: 's'),
          Sheet(id: 'b', name: 'B', number: '2.1', sectionId: 'c'),
        ],
      ),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  test('sheets, subpages and copies stay inside their section', () {
    final app = open()..setSheet('a');
    app.addSheet();
    expect(app.sheet.number, '1.2');
    app.addSheet(subpage: true);
    expect(app.sheet.number, '1.2.a');
    app.addSheet(subpage: true);
    expect(app.sheet.number, '1.2.b');
    expect(app.duplicateSheet(), isTrue);
    expect(app.sheet.sectionId, 's');
    expect(app.project.pages.map((p) => p.number), [
      '1',
      '1.1',
      '1.2',
      '1.2.a',
      '1.2.b',
      '1.3',
      '2.1',
    ]);
    final previous = app.project;
    expect(
      app.moveSheet(app.activeSheetId, before: 'b', sectionId: 's'),
      isFalse,
    );
    expect(app.project, same(previous));
    app.addSheet(sectionId: '');
    expect(app.project.pages[1].number, '2');
  });

  testWidgets('the keyboard moves a section before a sibling in one step', (
    tester,
  ) async {
    final app = open();
    const section = SheetSection(id: 'last', name: 'Last', number: '3');
    app.arrangeSheets((o) => o.setSection(section), () => 'Add');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEcadTheme(EcadAppearance.paper),
        home: Scaffold(
          body: Builder(
            builder:
                (ctx) => TextButton(
                  autofocus: true,
                  onPressed: () => moveSectionDialog(ctx, app, section),
                  child: Text(l10n.moveSection),
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.enter,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.project.sections.map((s) => s.id), ['s', 'last', 'c']);
    expect(app.undoHistory, hasLength(2));
    app.undo();
    expect(app.project.sections.map((s) => s.id), ['s', 'c', 'last']);
  });

  testWidgets('a page drops onto another section and before a sibling', (
    tester,
  ) async {
    final app = open();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEcadTheme(EcadAppearance.paper),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: app,
            builder:
                (_, _) => SheetNavigator(
                  controller: app,
                  onAddSheet: () {},
                  onRenameSheet: () {},
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1  Supply'), findsOneWidget);
    final handle = find.byIcon(Icons.drag_indicator);
    Future<void> drag(Finder from, Finder to) async {
      final pointer = await tester.startGesture(tester.getCenter(from));
      await pointer.moveBy(const Offset(20, 0));
      await tester.pump();
      await pointer.moveTo(tester.getCenter(to));
      await tester.pump();
      await pointer.up();
      await tester.pumpAndSettle();
    }

    await drag(handle.at(2), find.text('2  Control'));
    expect(app.project.pages.last.id, 'a');
    expect(app.project.pages.last.number, '2.2');
    expect(app.undoHistory, hasLength(1));
    await drag(handle.last, find.text('2.1 · B'));
    expect(app.project.pages.last.id, 'b');
    expect(app.undoHistory, hasLength(2));
    app.undo();
    app.undo();
    expect(app.project.pages[1].number, '1.1');
    await tester.pumpAndSettle();
  });

  testWidgets('adding a subsection and changing the separator is undoable', (
    tester,
  ) async {
    final app = open();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildEcadTheme(EcadAppearance.paper),
        home: Scaffold(
          body: Builder(
            builder:
                (ctx) => Column(
                  children: [
                    TextButton(
                      onPressed: () => editSection(ctx, app, parent: 's'),
                      child: Text(l10n.newSheetSection),
                    ),
                    TextButton(
                      onPressed: () => editSheetNumbering(ctx, app),
                      child: Text(l10n.sheetNumbers),
                    ),
                  ],
                ),
          ),
        ),
      ),
    );
    await tester.tap(find.text(l10n.newSheetSection));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Input');
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    final child = app.project.sections.firstWhere((s) => s.name == 'Input');
    expect(child.parentId, 's');
    app.addSheet(sectionId: child.id);
    expect(app.sheet.number, '1.1.1');
    await tester.tap(find.text(l10n.sheetNumbers));
    await tester.pumpAndSettle();
    await tester.tap(find.text('.').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('-').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    expect(app.sheet.number, '1.1-1');
    app.undo();
    expect(app.sheet.number, '1.1.1');
  });
}
