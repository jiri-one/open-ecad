// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/widgets/inventory.dart';

import '../packages/ecad_core/test/cable_fixture.dart';

Future<EditorController> _show(
  WidgetTester tester,
  String lang, {
  bool withCable = true,
}) async {
  final old = Languages.current;
  Languages.current = lang;
  addTearDown(() => Languages.current = old);
  final app = EditorController(
    initialProject: cableProject(withCable: withCable),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  await tester.binding.setSurfaceSize(const Size(900, 1100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: app,
          builder: (_, _) => InventoryPanel(app: app),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = _field(label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) =>
    _tap(tester, find.widgetWithText(FilledButton, l10n.save));

void main() {
  test(
    'clipboard remaps cable dependencies without copying unrelated inventory',
    () {
      final p = cableDelivery();
      for (final cut in [false, true]) {
        final fragment = SchematicFragment.capture(
          project: p,
          sheet: p.pages.single,
          selectedIds: {'W1'},
          sessionId: 'session',
          instanceId: 'source',
          generation: 1,
          cut: cut,
        );
        expect(fragment.data.components, hasLength(3));
        final target = cableProject().copyWith(id: 'other');
        final copy =
            fragment
                .prepare(
                  project: target,
                  target: target.pages.single,
                  sessionId: 'other',
                  instanceId: 'other',
                  generation: 1,
                )
                .preview;
        final cable = copy.components.singleWhere((c) => c.cable != null);
        expect(
          cable.cable!.from.componentId,
          copy.pages.single.devices.single.componentId,
        );
        expect(
          cable.cable!.from.glandComponentId,
          copy.components.singleWhere((c) => c.canBeCableGland).id,
        );
        expect(cable.cable!.from.glandComponentId, isNot('gland'));
      }
    },
  );

  test('clipboard follows cable supplies through undrawn inventory', () {
    final p = cableDelivery();
    Procurement included(String id) => Procurement(
      source: ProcurementSource.included,
      includedInComponentId: id,
    );
    final source = p.copyWith(
      components: [
        for (final c in p.components)
          if (c.id == 'gland')
            c.copyWith(procurement: included('component_B2'))
          else if (c.id == 'component_B2')
            c.copyWith(procurement: included('kit'))
          else
            c,
        const Component(id: 'kit', designation: '-A1', note: 'Hidden'),
        const Component(id: 'unused', designation: '-A2'),
      ],
    );
    requireValidProject(source);
    for (final selection in [
      {'W1'},
      {'W1', 'B2'},
    ]) {
      final fragment = SchematicFragment.capture(
        project: source,
        sheet: source.pages.single,
        selectedIds: selection,
        sessionId: 'session',
        instanceId: 'source',
        generation: 1,
      );
      expect(
        fragment.data.components.map((c) => c.id),
        unorderedEquals([
          'component_W1',
          'run',
          'gland',
          'component_B2',
          'kit',
        ]),
      );
      expect(fragment.sheet.devices, hasLength(selection.length));
      final target = cableProject().copyWith(id: 'target');
      final copy =
          fragment
              .prepare(
                project: target,
                target: target.pages.single,
                sessionId: 'other',
                instanceId: 'target',
                generation: 1,
              )
              .preview;
      requireValidProject(copy);
      final gland = copy.components.singleWhere((c) => c.canBeCableGland);
      Component ownerOf(Component c) =>
          copy.componentById(c.procurement.includedInComponentId!)!;
      final device = ownerOf(gland);
      expect(device.id, isNot('component_B2'));
      expect(device.articleId, 'device');
      expect(ownerOf(device).designation, '-A1');
      expect(ownerOf(device).id, isNot('kit'));
      expect(ownerOf(device).note, isEmpty);
    }
  });

  for (final removeGland in [false, true]) {
    testWidgets(
      'an edit before first paint cannot ${removeGland ? 'break the gland link' : 'overwrite a newer type'}',
      (tester) async {
        final app = await _show(tester, 'en');
        await tester.tap(find.text(l10n.cableName('-W1 [2]')));
        final spec = testCable.cable!;
        final updated =
            removeGland
                ? spec.copyWith(
                  from: CableEnd(componentId: spec.from.componentId),
                )
                : spec.copyWith(type: 'Updated type');
        expect(
          app.executeEdit([
            UpdateComponent(testCable.copyWith(cable: updated)),
            if (removeGland) const DeleteComponent('gland'),
          ], () => 'Changed'),
          isTrue,
        );
        final current = app.project;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Flexible'), findsOneWidget);
        expect(find.text('Entry · Test seal'), findsOneWidget);
        await _enter(tester, l10n.cableCoreCount, '5');
        await _save(tester);
        expect(find.text(l10n.cableDraftExpired).hitTestable(), findsOneWidget);
        expect(app.project, same(current));
        expect(app.undoHistory, hasLength(1));
        await _tap(tester, find.text(l10n.cancel));
        await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
        await _enter(tester, l10n.cableCoreCount, '5');
        await _save(tester);
        expect(
          app.project.componentById('run')!.cable!.toJson(),
          updated.copyWith(coreCount: 5).toJson(),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('save reveals a rejected cable in a short dialog', (
    tester,
  ) async {
    final app = await _show(tester, 'cs');
    await tester.binding.setSurfaceSize(const Size(960, 640));
    await tester.pumpAndSettle();
    final initial = app.project;
    await _tap(tester, find.text(l10n.newCable));
    await _save(tester);
    final message = find.textContaining(Msg.invalidCableDesignation.render());
    expect(message.hitTestable(), findsOneWidget);
    expect(app.project, same(initial));
    await _enter(tester, l10n.cableDesignation, 'W3');
    await _enter(tester, l10n.cableType, 'Flexible');
    await _enter(tester, l10n.cableCoreCount, '3');
    await _save(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.project.components.last.designation, '-W3');
  });

  testWidgets(
    'a template keeps the cable type and article but starts with free ends',
    (tester) async {
      final app = await _show(tester, 'cs');
      final original = app.project;
      final row = find.byKey(PageStorageKey('${app.documentSessionId}-run'));
      final menu = find.descendant(
        of: row,
        matching: find.byType(PopupMenuButton<String>),
      );
      await _tap(tester, menu);
      await _tap(tester, find.text(l10n.copyCable));
      await _tap(tester, find.text(l10n.cancel));
      expect(app.project, same(original));
      await _tap(tester, menu);
      await _tap(tester, find.text(l10n.copyCable));
      await _enter(tester, l10n.cableDesignation, 'W3');
      await _save(tester);
      final copy = app.project.components.last;
      expect(copy.articleId, 'flex');
      expect(copy.cable!.type, 'Flexible');
      expect(copy.cable!.coreCount, 4);
      expect(copy.cable!.from.toJson(), isEmpty);
      expect(copy.cable!.to.toJson(), isEmpty);
      expect(copy.quantity.baseUnits, isNull);
      expect(copy.id, isNot(testCable.id));
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  testWidgets(
    'replacement confirms the edited cable, leaving the device untouched',
    (tester) async {
      final app = await _show(tester, 'en');
      final original = app.project;
      await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
      await _enter(tester, l10n.cableDesignation, '-W5');
      await _tap(tester, find.text('Test flex · Part-flex').last);
      await _tap(tester, find.text('Test round · Part-round').last);
      await _save(tester);
      expect(app.project, same(original));
      expect(find.text(l10n.cableName('-W5')), findsOneWidget);
      await _tap(
        tester,
        find.widgetWithText(FilledButton, l10n.articleReplace),
      );
      final changed = app.project.componentById('run')!;
      expect(changed.designation, '-W5');
      expect(changed.articleId, 'round');
      expect(changed.cable!.toJson(), testCable.cable!.toJson());
      expect(app.project.components.first, same(original.components.first));
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  for (final lang in ['cs', 'en']) {
    testWidgets(
      'a cable with a namesake, explicit end and gland is a single edit in $lang',
      (tester) async {
        final app = await _show(tester, lang, withCable: false);
        final original = app.project;
        await _tap(tester, find.text(l10n.newCable));
        await _enter(tester, l10n.cableDesignation, 'W1');
        await _enter(
          tester,
          l10n.cableLength,
          lang == 'cs' ? '2,375' : '2.375',
        );
        await _enter(tester, l10n.cableType, 'Flexible');
        await _enter(tester, l10n.cableCoreCount, '4');
        await _tap(tester, find.text(l10n.unassignedArticle));
        expect(find.text('Test device · Part-device'), findsNothing);
        await _tap(tester, find.text('Test flex · Part-flex').last);
        await _tap(tester, find.text(l10n.cableStart));
        expect(
          find.byKey(const ValueKey(('cable-item', 'gland'))),
          findsNothing,
        );
        await _tap(
          tester,
          find.byKey(const ValueKey(('cable-item', 'component_W1'))),
        );
        await _tap(tester, find.text(l10n.cableGland).first);
        expect(
          find.byKey(const ValueKey(('cable-item', 'component_W1'))),
          findsNothing,
        );
        await _tap(tester, find.byKey(const ValueKey(('cable-item', 'gland'))));
        await _enter(tester, l10n.cableExternalTarget, 'Bench');
        expect(app.project, same(original));
        await _save(tester);
        expect(tester.takeException(), isNull);
        final result = app.project;
        expect(app.undoHistory, hasLength(1));
        final cable = result.components.last;
        expect(cable.id, isNot('component_W1'));
        expect(cable.designation, '-W1');
        expect(cable.quantity.baseUnits, 2375);
        expect(cable.articleId, 'flex');
        expect(cable.cable!.toJson(), testCable.cable!.toJson());
        expect(result.components.first, same(original.components.first));
        expect(find.text(l10n.cableName('-W1 [2]')), findsOneWidget);
        app.undo();
        expect(app.project.sameContent(original), isTrue);
        app.redo();
        expect(app.project.sameContent(result), isTrue);
      },
    );

    testWidgets(
      'cancel, invalid count and stale rename do not write in $lang',
      (tester) async {
        final app = await _show(tester, lang);
        final initial = app.project;
        await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
        await _enter(tester, l10n.cableDesignation, '-W7');
        await _enter(tester, l10n.cableCoreCount, '0');
        await _save(tester);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(Msg.invalidCoreCount.render()),
          ),
          findsOneWidget,
        );
        expect(app.project, same(initial));
        await _tap(tester, find.text(l10n.cancel));
        expect(app.undoHistory, isEmpty);
        await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
        await _enter(tester, l10n.cableDesignation, '-W9');
        app.saveComponent(testCable.copyWith(designation: '-W8'));
        await tester.pumpAndSettle();
        await _save(tester);
        expect(find.text(l10n.cableDraftExpired), findsOneWidget);
        expect(app.project.componentById('run')!.designation, '-W8');
        expect(app.undoHistory, hasLength(1));
        await _tap(tester, find.text(l10n.cancel));
        await _tap(tester, find.text(l10n.cableName('-W8')));
        await _enter(tester, l10n.cableDesignation, '-W9');
        await _save(tester);
        expect(app.project.componentById('run')!.designation, '-W9');
        expect(app.project.components.first, same(initial.components.first));
        expect(
          app.project.componentById('run')!.cable!.toJson(),
          testCable.cable!.toJson(),
        );
        app.undo();
        expect(app.project.componentById('run')!.designation, '-W8');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
