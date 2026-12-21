// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// openecraft/src/app/numbering_ui/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/inventory.dart';

EcadProject _project() {
  final demo = DemoProject.create();
  final other = createBuiltinComponent(
    componentId: 'other',
    deviceId: 'dev_other',
    kind: DeviceKind.coil,
    designation: 'K1',
    position: const Vec2(850, 330),
  );
  return demo.copyWith(
    components: [
      demo.components.first.copyWith(
        designation: null,
        reference: ComponentReference(localDesignation: 'K8'),
      ),
      ...demo.components.skip(1),
      other.component.copyWith(
        designation: null,
        reference: ComponentReference(localDesignation: 'K1'),
      ),
    ],
    pages: [
      demo.pages.first,
      demo.pages[1].copyWith(devices: [...demo.pages[1].devices, other.device]),
      ...demo.pages.skip(2),
    ],
  );
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<EditorController> _open(
  WidgetTester tester,
  String language, {
  bool literalOnly = false,
}) async {
  final previous = Languages.current;
  addTearDown(() => Languages.current = previous);
  Languages.current = language;
  final app = EditorController(
    initialProject: literalOnly ? DemoProject.create() : _project(),
    autosaveEnabled: false,
  )..select({'dev_coil'});
  addTearDown(app.dispose);
  await tester.pumpWidget(
    MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
  );
  await _tap(
    tester,
    language == 'cs' ? 'Přečíslovat přístroje' : 'Renumber devices',
  );
  return app;
}

void main() {
  for (final language in ['cs', 'en']) {
    testWidgets('preview, scope, reservation and one undo step ($language)', (
      tester,
    ) async {
      final app = await _open(tester, language);
      final original = app.project;
      expect(find.text('-K8 → -K1'), findsOneWidget);
      expect(find.text('-K1 → -K2'), findsOneWidget);
      expect(find.text(l10n.changesOneHistoryStep(2)), findsOneWidget);
      await _tap(tester, l10n.onlyCurrentSheet);
      expect(find.text('-K8 → -K2'), findsOneWidget);
      expect(find.byKey(const ValueKey('other')), findsNothing);
      await _tap(tester, l10n.onlyCurrentSheet);
      await _tap(tester, '-K1 → -K2');
      expect(find.text('-K8 → -K2'), findsOneWidget);
      expect(find.text(l10n.changesOneHistoryStep(1)), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, '0');
      await tester.pumpAndSettle();
      expect(
        find.text(Msg.invalidNumberingStep.render(language)),
        findsOneWidget,
      );
      await _tap(tester, l10n.applyChanges);
      expect(app.canUndo, isFalse);
      await tester.enterText(find.byType(TextFormField).last, '3');
      await tester.pumpAndSettle();
      expect(find.text('-K8 → -K4'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '12');
      await tester.pumpAndSettle();
      expect(find.text('-K8 → -K12'), findsOneWidget);
      expect(app.project, same(original));
      await _tap(tester, l10n.applyChanges);
      expect(find.byType(Dialog), findsNothing);
      expect(app.project.components.first.designation, '-K12');
      expect(app.project.componentById('other')!.designation, '-K1');
      expect(app.undoLabel, l10n.devicesRenumbered);
      expect(app.selectedIds, {'dev_coil'});
      app.undo();
      expect(app.project.sameContent(original), isTrue);
      expect(app.canUndo, isFalse);
      await tester.pump(const Duration(milliseconds: 500));
    });
  }

  testWidgets('no changes and cancel keep selection and history', (
    tester,
  ) async {
    final app = await _open(tester, 'cs');
    final original = app.project;
    await _tap(tester, '-K8 → -K1');
    expect(find.text(l10n.noChanges), findsOneWidget);
    await _tap(tester, l10n.applyChanges);
    expect(find.byType(Dialog), findsOneWidget);
    await _tap(tester, l10n.cancel);
    expect(app.project, same(original));
    expect(app.selectedIds, {'dev_coil'});
    expect(app.canUndo, isFalse);
  });

  testWidgets('an opaque project explains why no devices are eligible', (
    tester,
  ) async {
    final app = await _open(tester, 'en', literalOnly: true);
    expect(find.text(l10n.noNumberedDevices), findsOneWidget);
    await _tap(tester, l10n.cancel);
    expect(app.canUndo, isFalse);
  });

  testWidgets(
    'a replacement document can reuse the same project ID and revision',
    (tester) async {
      final app = await _open(tester, 'cs');
      final original = app.project;
      app.newProject(demo: true);
      final replacement = app.project;
      expect(replacement.id, original.id);
      expect(replacement.revision, original.revision);
      await _tap(tester, l10n.applyChanges);
      expect(find.text(l10n.numberingOutdated), findsOneWidget);
      expect(app.project, same(replacement));
      expect(app.canUndo, isFalse);
      await _tap(tester, l10n.cancel);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

  testWidgets('undo invalidates the displayed proposal and preserves redo', (
    tester,
  ) async {
    final app = await _open(tester, 'en');
    expect(app.execute([const RenameProject('Temporary')], 'Edit'), isTrue);
    app.undo();
    final restored = app.project;
    await _tap(tester, l10n.applyChanges);
    expect(find.text(l10n.numberingOutdated), findsOneWidget);
    expect(app.project, same(restored));
    expect(app.canUndo, isFalse);
    expect(app.canRedo, isTrue);
    await _tap(tester, l10n.cancel);
    await tester.pump(const Duration(milliseconds: 500));
  });
}
