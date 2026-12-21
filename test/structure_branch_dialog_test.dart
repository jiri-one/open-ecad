// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// openecraft/src/app/structure_ui/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/sheet_settings.dart';
import 'package:open_ecad/widgets/structure_tree.dart';

EcadProject _project() {
  final demo = DemoProject.create();
  final here = StructureContext(functionPath: ['A'], locationPath: ['N', 'R']);
  final other = StructureContext(
    functionPath: ['B'],
    locationPath: ['N', 'R', 'Cab'],
  );
  final terminal = createTerminalComponent(
    componentId: 'piece',
    deviceId: 'terminal',
    stripId: 'strip',
    position: const Vec2(850, 200),
  );
  return demo.copyWith(
    pages: [
      demo.pages.first.copyWith(structure: here),
      demo.pages[1].copyWith(structure: other),
      ...demo.pages.skip(2),
    ],
    components: [
      demo.components.first.copyWith(
        designation: null,
        reference: ComponentReference(context: here, localDesignation: 'K4'),
      ),
      ...demo.components.skip(1),
      terminal.component,
      const Component(id: 'literal', designation: '=A+N+Alias-K4'),
      Component(
        id: 'unplaced',
        reference: ComponentReference(context: other, localDesignation: 'Q9'),
      ),
      Component(
        id: 'busy',
        reference: ComponentReference(
          context: StructureContext(locationPath: ['N', 'Taken']),
          localDesignation: 'F1',
        ),
      ),
    ],
    terminalStrips: [
      TerminalStrip(
        id: 'strip',
        reference: ComponentReference(context: other, localDesignation: 'X2'),
      ),
    ],
  );
}

Future<EditorController> _open(WidgetTester tester, String language) async {
  final previous = Languages.current;
  addTearDown(() => Languages.current = previous);
  Languages.current = language;
  final app = EditorController(
    initialProject: _project(),
    autosaveEnabled: false,
  )..select({'dev_coil'});
  addTearDown(app.dispose);
  await tester.pumpWidget(const MaterialApp(home: Scaffold()));
  renameStructureBranchDialog(
    tester.element(find.byType(Scaffold)),
    app,
    StructureAspect.location,
    ['N', 'R'],
  );
  await tester.pumpAndSettle();
  return app;
}

Future<void> _save(WidgetTester tester, String value) async {
  await tester.enterText(find.byType(TextField), value);
  await tester.tap(find.text(l10n.save));
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['cs', 'en']) {
    testWidgets(
      'one confirmation saves the area and proposed paths ($language)',
      (tester) async {
        final previous = Languages.current;
        addTearDown(() => Languages.current = previous);
        Languages.current = language;
        await tester.binding.setSurfaceSize(const Size(1100, 950));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final demo = DemoProject.create(language: language);
        final project = demo.copyWith(
          components: [
            demo.components.first.copyWith(
              designation: null,
              reference: ComponentReference(localDesignation: 'K1'),
            ),
            ...demo.components.skip(1),
          ],
        );
        final app = EditorController(
          initialProject: project,
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        editSheetSettings(tester.element(find.byType(Scaffold)), app);
        await tester.pumpAndSettle();
        Future<void> tap(String label) async {
          final field = find.text(label).last;
          await tester.ensureVisible(field);
          await tester.tap(field);
          await tester.pumpAndSettle();
        }

        Finder field(String label) =>
            find
                .byWidgetPredicate(
                  (w) => w is TextField && w.decoration?.labelText == label,
                )
                .last;
        await tester.enterText(field(l10n.functionDesignation), 'A');
        await tap(l10n.addStructureArea);
        await tester.enterText(field(l10n.locationDesignation), 'R');
        await tap(l10n.save);
        await tap(l10n.adoptStructure);
        expect(app.project, same(project));
        expect(find.text('-K1 → =A+R-K1'), findsOneWidget);
        await tap(l10n.applyAndSaveSheet);
        expect(app.project.components.first.reference!.full, '=A+R-K1');
        expect(app.sheet.structureAreas.single.structure.prefix, '+R');
        app.undo();
        expect(app.project.sameContent(project), isTrue);
        await tester.pump(const Duration(milliseconds: 500));
      },
    );

    testWidgets('a move previews descendant labels before saving ($language)', (
      tester,
    ) async {
      final app = await _open(tester, language);
      final original = app.project;
      await tester.ensureVisible(find.text(l10n.moveStructureBranch));
      await tester.tap(find.text(l10n.moveStructureBranch));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Else');
      await tester.tap(find.text('${l10n.moveStructureBranch}…'));
      await tester.pumpAndSettle();
      expect(app.project, same(original));
      expect(find.textContaining('=B+Else+R+Cab-Q9'), findsOneWidget);
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
      expect(
        app.project.componentById('unplaced')!.designation,
        '=B+Else+R+Cab-Q9',
      );
      app.undo();
      expect(app.project.sameContent(original), isTrue);
      await tester.pump(const Duration(milliseconds: 500));
    });
    testWidgets(
      'rename covers all matching paths across groups and counts each piece once ($language)',
      (tester) async {
        final app = await _open(tester, language);
        final original = app.project;
        expect(find.text('+N+R'), findsOneWidget);
        expect(
          find.text(
            language == 'cs'
                ? 'Listy 2 · Komponenty 3 · Svorkovnice 1'
                : 'Sheets 2 · Components 3 · Terminal strips 1',
          ),
          findsOneWidget,
        );

        await _save(tester, 'Taken');
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.textContaining(
            language == 'cs' ? 'Větev „+N+Taken“' : 'Branch “+N+Taken”',
          ),
          findsOneWidget,
        );
        expect(app.project, same(original));
        expect(app.selectedIds, {'dev_coil'});
        expect(app.canUndo, isFalse);

        await _save(tester, 'Alias');
        expect(find.textContaining('=A+N+Alias-K4'), findsOneWidget);
        expect(app.project, same(original));
        expect(app.selectedIds, {'dev_coil'});
        expect(app.canUndo, isFalse);

        await _save(tester, 'Free');
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.project.pages.take(2).map(fullPageDesignation), [
          '=A+N+Free/01',
          '=B+N+Free+Cab/02',
        ]);
        expect(
          app.resolver.fullDesignation(app.project.componentById('piece')!),
          '=B+N+Free+Cab-X2:1',
        );
        expect(
          app.project.componentById('unplaced')!.designation,
          '=B+N+Free+Cab-Q9',
        );
        expect(app.selectedIds, {'dev_coil'});
        app.undo();
        expect(app.canUndo, isFalse);
        expect(app.project.sameContent(original), isTrue);
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  }

  testWidgets(
    'a change and undo invalidate the counted branch even in the same document',
    (tester) async {
      final app = await _open(tester, 'en');
      expect(app.execute([const RenameProject('Temporary')], 'Edit'), isTrue);
      app.undo();
      final before = app.project;
      await _save(tester, 'Free');
      expect(app.project, same(before));
      expect(app.canRedo, isTrue);
      expect(app.canUndo, isFalse);
      expect(find.textContaining('revision 2'), findsOneWidget);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
    },
  );
}
