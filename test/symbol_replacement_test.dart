// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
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

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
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
