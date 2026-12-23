// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// openecraft/src/app/numbering_ui/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/schematic_placement.dart';
import 'package:open_ecad/widgets/device_numbering.dart';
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
  EcadProject? project,
}) async {
  final previous = Languages.current;
  addTearDown(() => Languages.current = previous);
  Languages.current = language;
  final app = EditorController(
    initialProject:
        project ?? (literalOnly ? DemoProject.create() : _project()),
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
  testWidgets(
    'profile edits refresh the open preview and keep reserved numbers and scope',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final base = _project();
      final book = base.copyWith(
        components: [
          base.components.first.copyWith(designationClass: SymbolFunction.coil),
          ...base.components.skip(1),
          Component(
            id: 'reserved',
            reference: ComponentReference(localDesignation: 'RY1'),
            designationProtected: true,
          ),
        ],
      );
      final app = await _open(tester, 'cs', project: book);
      await _tap(tester, l10n.onlyCurrentSheet);
      Future<void> changeLetters(String value) async {
        await _tap(tester, l10n.designationProfile);
        await tester.enterText(
          find.byKey(const ValueKey('prefix-coil')),
          value,
        );
        await _tap(tester, l10n.save);
      }

      await changeLetters('B');
      expect(find.text('Cívka → B'), findsOneWidget);
      expect(find.textContaining(l10n.numberingOnlyNumbers), findsOneWidget);
      expect(find.text('-K8 → -K2'), findsOneWidget);
      await _tap(tester, l10n.convertDesignationProfile);
      expect(find.text('-K8 → -B1'), findsOneWidget);
      await changeLetters('RY');
      expect(find.text('Cívka → RY'), findsOneWidget);
      expect(find.text('-K8 → -RY2'), findsOneWidget);
      expect(find.byKey(const ValueKey('other')), findsNothing);
      final saved = app.project;
      expect(saved.components.first.designation, '-K8');
      await _tap(tester, l10n.applyChanges);
      expect(app.project.components.first.designation, '-RY2');
      expect(app.project.componentById('reserved')!.designation, '-RY1');
      app.undo();
      expect(app.project.sameContent(saved), isTrue);
    },
  );

  testWidgets(
    'saving a draft profile leaves drawings alone until the preview is accepted',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = await _open(tester, 'en');
      await _tap(tester, l10n.cancel);
      final old = app.project;
      final context = tester.element(find.byType(InventoryPanel));
      showDesignationProfile(context, app);
      await tester.pumpAndSettle();
      expect(find.text(l10n.designationProfileDraft(1)), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('prefix-coil')), 'ZZ');
      await _tap(tester, l10n.designationAboveMaximum);
      await _tap(tester, l10n.save);
      expect(
        app.project.designationProfile.overrides[SymbolFunction.coil],
        'ZZ',
      );
      expect(app.project.designationProfile.aboveMaximum, isTrue);
      expect(
        app.project.components.map((c) => c.designation),
        old.components.map((c) => c.designation),
      );
      final newItem = nextSchematicDevice(
        app.project,
        app.sheet,
        DeviceKind.coil,
        const Vec2(100, 300),
      );
      expect(newItem.component.designation, '-ZZ1');
      final saved = app.project;
      await _tap(tester, l10n.renumberDevices);
      expect(find.text('-K8 → -K9'), findsOneWidget);
      await _tap(tester, l10n.convertDesignationProfile);
      expect(find.textContaining('→ -ZZ'), findsWidgets);
      expect(app.project, same(saved));
      await _tap(tester, l10n.applyChanges);
      expect(
        app.project.componentById('other')!.designation,
        startsWith('-ZZ'),
      );
      app.undo();
      expect(app.project.sameContent(saved), isTrue);
      app.undo();
      expect(app.project.sameContent(old), isTrue);
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'protection must be set and released explicitly on the component',
    (tester) async {
      final app = await _open(tester, 'cs');
      await _tap(tester, l10n.cancel);
      final context = tester.element(find.byType(InventoryPanel));
      for (final value in [true, false]) {
        editComponent(
          context,
          app,
          component: app.project.componentById('other'),
        );
        await tester.pumpAndSettle();
        final check = find.byKey(const ValueKey('designation-protected'));
        await tester.ensureVisible(check);
        await tester.pumpAndSettle();
        await tester.tap(check);
        await tester.pumpAndSettle();
        await _tap(tester, l10n.save);
        final current = app.project.componentById('other')!;
        expect(current.designationProtected, value);
        expect(current.designationClass, SymbolFunction.coil);
        expect(current.designation, '-K1');
        expect(
          DeviceNumbering(
            app.project,
          ).preview().command.componentIds.contains('other'),
          !value,
        );
      }
    },
  );
  testWidgets(
    'copying a maximum length prefix reports the problem without an edit',
    (tester) async {
      final original = const Component(
        id: 'long',
      ).copyWith(designation: 'A' * 64);
      final book = EcadProject(
        id: 'book',
        name: 'Control',
        components: [original],
        pages: [Sheet(id: 'first', name: 'Overview', number: '1')],
      );
      final app = EditorController(
        initialProject: book,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await _tap(tester, l10n.newPhysicalComponentBasedOnThis);
      expect(tester.takeException(), isNull);
      expect(
        app.status,
        contains(Msg.componentTextIsInvalidOrItsDesignation.render()),
      );
      expect(app.project, same(book));
      expect(app.canUndo, isFalse);
    },
  );

  testWidgets(
    'large previews yield, discard obsolete results and allow cancellation during validation',
    (tester) async {
      final components = <Component>[];
      final pages = <Sheet>[];
      for (var n = 0; n < 60; n++) {
        final devices = <Device>[];
        for (var i = 0; i < 30; i++) {
          final index = n * 30 + i;
          final name = 'K${5000 + index}';
          final part = createBuiltinComponent(
            componentId: 'coil$index',
            deviceId: 'symbol$index',
            kind: DeviceKind.coil,
            designation: name,
            position: Vec2(150 + (i ~/ 10) * 260, 100 + (i % 10) * 64),
          );
          components.add(
            part.component.copyWith(
              designation: null,
              reference: ComponentReference(localDesignation: name),
            ),
          );
          devices.add(part.device);
        }
        pages.add(
          Sheet(
            id: 'page$n',
            name: 'Output',
            number: '${n + 1}',
            devices: devices,
          ),
        );
      }
      final book = EcadProject(
        id: 'book',
        name: 'Control',
        components: components,
        pages: pages,
      );
      final app = EditorController(
        initialProject: book,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      void open() =>
          showDeviceNumbering(tester.element(find.byType(Scaffold)), app);
      const tick = Duration(milliseconds: 1);
      open();
      await tester.pump();
      await tester.pump(tick);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text(l10n.changesOneHistoryStep(1800)), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '10');
      await tester.pump(tick);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '16');
      await tester.pumpAndSettle();
      expect(find.text('-K5000 → -K16'), findsOneWidget);
      await tester.tap(find.text(l10n.applyChanges));
      await tester.pump(tick);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(app.canUndo, isFalse);
      await _tap(tester, l10n.cancel);
      expect(app.project, same(book));
      expect(app.canUndo, isFalse);
      open();
      await tester.pumpAndSettle();
      await _tap(tester, l10n.applyChanges);
      expect(app.project.components.first.designation, '-K1');
      expect(app.project.components.last.designation, '-K1800');
      expect(app.project.revision, 1);
      app.undo();
      expect(app.canUndo, isFalse);
      await tester.pump(const Duration(milliseconds: 500));
    },
  );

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

  for (final (language, message) in [
    ('cs', 'Ve výběru nejsou žádné přístroje, které lze přečíslovat.'),
    ('en', 'No devices in this selection can be renumbered.'),
  ]) {
    testWidgets(
      'the empty preview describes only the current selection ($language)',
      (tester) async {
        final app = await _open(tester, language, literalOnly: true);
        expect(find.text(message), findsOneWidget);
        await _tap(tester, l10n.cancel);
        expect(app.canUndo, isFalse);
      },
    );
  }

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
