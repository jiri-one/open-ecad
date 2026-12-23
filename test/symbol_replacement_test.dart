// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/widgets/project_panel.dart';
import 'package:open_ecad/widgets/properties_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'continuation_fixtures.dart';

Future<EditorController> _mount(
  WidgetTester tester,
  Set<String> selected,
) async {
  final seeds = [
    for (final (i, id) in ['a', 'b'].indexed)
      createBuiltinComponent(
        componentId: 'c$id',
        deviceId: id,
        kind: DeviceKind.coil,
        designation: '-K${i + 1}',
        position: Vec2(230, 150 + i * 200.0),
      ),
  ];
  final project = EcadProject(
    id: 'p',
    name: 'Test',
    components: seeds.map((s) => s.component).toList(),
    pages: [
      Sheet(
        id: 's',
        name: 'Test',
        number: '1',
        devices: seeds.map((s) => s.device).toList(),
      ),
    ],
  );
  final app = continuationController(project);
  await mountContinuations(tester, app, panel: true);
  app.setPanel(SidePanel.properties);
  app.select(selected);
  await tester.pumpAndSettle();
  return app;
}

Future<void> _pick(WidgetTester tester) async {
  final open = find.text(l10n.replaceSymbols);
  await tester.ensureVisible(open);
  await tester.tap(open);
  await tester.pumpAndSettle();
  final dialog = find.byType(AlertDialog);
  expect(find.text(l10n.chooseReplacement), findsOneWidget);
  await tester.enterText(
    find.descendant(of: dialog, matching: find.byType(TextField)),
    'lamp',
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey(DeviceKind.lamp)));
  await tester.pumpAndSettle();
}

class _MissingSymbolFile extends ContinuationMemoryPersistence {
  @override
  Future<LoadedProject> loadPath(String path) async {
    final json = jsonDecode(jsonEncode(continuationProject().toJson()));
    json['pages'][0]['devices'][0]['symbol']['kind'] = 'unlisted';
    return LoadedProject(decode(jsonEncode(json)));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'a renamed automatic pin requires a replacement and clears the warning when mapped',
    (tester) async {
      final app = await _mount(tester, {});
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      final library = find.descendant(
        of: find.byType(ProjectPanel),
        matching: find.text(l10n.projectSymbols),
      );
      await tap(find.widgetWithText(Tab, l10n.symbols));
      await tap(library);
      await tap(find.text(l10n.newProjectSymbol));
      await tester.enterText(find.byType(TextFormField).first, 'Relay');
      await tap(find.text(l10n.copyIecUses));
      await tap(find.text(l10n.libraryChanges));
      await tap(find.widgetWithText(FilledButton, l10n.apply));
      final before = app.project;
      expect(app.sheet.devices.map((d) => d.snapshot!.revision), [1, 1]);
      await tap(library);
      await tap(find.text(l10n.editProjectSymbol));
      final key = find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == 'a2',
      );
      await tester.enterText(key, 'return');
      await tap(find.text(l10n.libraryChanges));
      expect(find.text(l10n.symbolPinMappingHint), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, l10n.apply));
      final warning = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(Msg.mapSymbolPin('a2', 'a').render()),
      );
      expect(warning, findsOneWidget);
      expect(app.project, same(before));
      await tap(find.byType(DropdownButton<String>));
      await tap(find.text('return').last);
      expect(warning, findsNothing);
      await tap(find.widgetWithText(FilledButton, l10n.apply));
      final wire = AutoConnect.wires(app.sheet).single;
      expect([
        wire.from,
        wire.to,
      ], contains(const TerminalRef(deviceId: 'a', portId: 'return')));
      expect(app.sheet.devices.map((d) => d.snapshot!.revision), [2, 2]);
      app.undo();
      expect(app.project.sameContent(before), isTrue);
      await unmountContinuations(tester);
    },
  );

  testWidgets('a file with an unknown symbol opens for validation only', (
    tester,
  ) async {
    final app = EditorController(
      startEmpty: true,
      persistence: _MissingSymbolFile(),
    );
    await mountContinuations(tester, app, panel: true);
    expect(await app.openProject(path: 'synthetic'), isTrue);
    await tester.pumpAndSettle();
    expect(app.readOnly, isTrue);
    expect(find.text(l10n.missingSymbolsReadOnly), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.projectWithDetails(app.project.name)));
    await tester.pumpAndSettle();
    expect(find.text(l10n.attachSheetDocument), findsNothing);
    expect(find.text(l10n.sheetTemplates), findsNothing);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    final options = find.byTooltip(l10n.sheetProperties);
    await tester.ensureVisible(options);
    await tester.pumpAndSettle();
    await tester.tap(options);
    await tester.pumpAndSettle();
    expect(find.text(l10n.openSheet), findsOneWidget);
    expect(find.text(l10n.duplicateSheet), findsNothing);
    expect(find.text(l10n.saveSheetTemplate), findsNothing);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.validateProject));
    await tester.pumpAndSettle();
    final issue = app.diagnostics.singleWhere(
      (f) => f.key.code == 'missing_symbol',
    );
    expect(issue.deviceId, 'symbol');
    expect(find.textContaining('unlisted'), findsWidgets);
    final opened = app.project;
    expect(app.execute([const RenameProject('Changed')], 'Edit'), isFalse);
    expect(app.project, same(opened));
    expect(app.canUndo, isFalse);
    expect(app.changesSaved, isTrue);
    app.newProject();
    await tester.pumpAndSettle();
    expect(app.readOnly, isFalse);
    expect(app.execute([const RenameProject('Changed')], 'Edit'), isTrue);
    await unmountContinuations(tester);
  });

  testWidgets('the one-pole filter retains basic pushbuttons', (tester) async {
    await mountContinuations(tester, continuationController(), panel: true);
    await tester.tap(find.widgetWithText(Tab, l10n.symbols));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.singlePoleSymbols));
    for (final kind in [
      DeviceKind.pushbuttonNo,
      DeviceKind.pushbuttonNc,
      DeviceKind.estop,
    ]) {
      await tester.enterText(
        find.descendant(
          of: find.byType(ProjectPanel),
          matching: find.byType(TextField),
        ),
        kind.key,
      );
      await tester.pumpAndSettle();
      expect(find.text(definitionFor(kind).label), findsOneWidget);
    }
    await unmountContinuations(tester);
  });

  testWidgets(
    'only an explicit mapped preview changes the component function',
    (tester) async {
      final app = await _mount(tester, {'a'});
      final before = app.project;
      await _pick(tester);
      expect(find.text(l10n.previewPinMapping), findsOneWidget);
      await tester.tap(find.text(l10n.changeFunctionType));
      await tester.pumpAndSettle();
      expect(find.text(l10n.functionTypeHint), findsOneWidget);
      final original = before.componentById('ca')!.electrical!.functions.single;
      final next = original.copyWith(symbolKind: DeviceKind.lamp);
      expect(
        find.textContaining(
          l10n.functionTypePreview(
            '${original.name} → ${next.name}',
            original.functionKind!.text.render(),
            next.functionKind!.text.render(),
          ),
        ),
        findsOneWidget,
      );
      expect(app.project, same(before));
      await tester.tap(find.text(l10n.replaceSelected));
      await tester.pumpAndSettle();
      expect(
        app.project
            .componentById('ca')!
            .electrical!
            .functions
            .single
            .symbolKind,
        DeviceKind.lamp,
      );
      expect(AutoConnect.wires(app.sheet), hasLength(1));
      app.undo();
      expect(app.project.sameContent(before), isTrue);
      await tester.pump(const Duration(seconds: 1));
    },
  );
  for (final ids in [
    {'a'},
    {'a', 'b'},
  ]) {
    testWidgets(
      'replace ${ids.length} selected symbols in a named step and undo',
      (tester) async {
        final app = await _mount(tester, ids);
        await _pick(tester);
        await tester.tap(find.text(l10n.replaceSelected));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.sheet.devices.map((d) => d.kind), [
          DeviceKind.lamp,
          ids.length == 2 ? DeviceKind.lamp : DeviceKind.coil,
        ]);
        expect(app.selectedIds, ids);
        expect(app.undoLabel, l10n.symbolReplaced);
        expect(AutoConnect.wires(app.sheet), hasLength(1));
        app.undo();
        await tester.pumpAndSettle();
        expect(
          app.sheet.devices.every((d) => d.kind == DeviceKind.coil),
          isTrue,
        );
        expect(app.undoLabel, isNull);
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }
  testWidgets('different selection cannot receive a pending replacement', (
    tester,
  ) async {
    final app = await _mount(tester, {'a'});
    final snapshot = app.project;
    await _pick(tester);
    app.select({'b'});
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.replaceSelected));
    await tester.pumpAndSettle();
    expect(find.text(l10n.replacementStale), findsOneWidget);
    expect(app.project, same(snapshot));
    expect(app.undoLabel, isNull);
  });
  testWidgets(
    'replacement preserves uncommitted property text and excludes mixed selections',
    (tester) async {
      final app = await _mount(tester, {'a'});
      await tester.enterText(
        find
            .descendant(
              of: find.byType(PropertiesPanel),
              matching: find.byType(TextField),
            )
            .first,
        '-K99',
      );
      await tester.tap(find.text(l10n.replaceSymbols));
      await tester.pumpAndSettle();
      expect(find.text(l10n.applyBeforeReplacing), findsOneWidget);
      expect(find.text('-K99'), findsOneWidget);
      app.select({'a', AutoConnect.wires(app.sheet).single.id});
      await tester.pumpAndSettle();
      expect(find.text(l10n.replaceSymbols), findsNothing);
      expect(app.undoLabel, isNull);
    },
  );
  testWidgets('used symbols and counts follow replacement and undo', (
    tester,
  ) async {
    final app = await _mount(tester, {});
    await tester.tap(find.widgetWithText(Tab, l10n.symbols));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.usedSymbolsOnly));
    await tester.pumpAndSettle();
    expect(find.text(l10n.symbolOccurrences(2)), findsOneWidget);
    final coil = find.text(definitionFor(DeviceKind.coil).label);
    final lamp = find.text(definitionFor(DeviceKind.lamp).label);
    expect(coil, findsOneWidget);
    expect(lamp, findsNothing);
    expect(
      app.executeEdit([
        ReplaceSymbols('s', ['a', 'b'], DeviceKind.lamp),
      ], () => l10n.symbolReplaced),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(lamp, findsOneWidget);
    expect(coil, findsNothing);
    app.undo();
    await tester.pumpAndSettle();
    expect(coil, findsOneWidget);
    expect(lamp, findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });
}
