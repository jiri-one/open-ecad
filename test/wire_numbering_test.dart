// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/properties_panel.dart';

Future<EditorController> _open(
  WidgetTester tester,
  String language, {
  bool second = false,
}) async {
  final old = Languages.current;
  Languages.current = language;
  addTearDown(() => Languages.current = old);
  await tester.binding.setSurfaceSize(const Size(920, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final app = EditorController(
    initialProject: DemoProject.create(language: language),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  if (second) app.setSheet('sheet_contact');
  app.select({second ? 'wire_contact' : 'wire_coil'});
  await tester.pumpWidget(
    MaterialApp(
      theme: buildEcadTheme(EcadAppearance.paper),
      home: Scaffold(body: PropertiesPanel(controller: app)),
    ),
  );
  await tester.tap(find.text(l10n.wireNumberPreview));
  await tester.pumpAndSettle();
  return app;
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _input(WidgetTester tester, Finder field, String value) async {
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump(const Duration(milliseconds: 150));
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['cs', 'en']) {
    testWidgets(
      'a fixed number preempts the series and closing discards it ($language)',
      (tester) async {
        final app = await _open(tester, language);
        final original = app.project;
        expect(find.text(l10n.wireNumberHint), findsOneWidget);
        await _input(tester, _field(l10n.wireNumberPrefix), 'W');
        await _input(tester, _field(l10n.wireNumberDigits), '3');
        await _input(tester, _field(l10n.sheetStart), '10');
        await _input(tester, _field(l10n.sheetStep), '10');
        final reserved = _field(l10n.wireNumberReserved);
        await _input(tester, reserved, 'W020, W050');
        expect(find.text('W010'), findsOneWidget);
        expect(find.text('W030'), findsOneWidget);
        final fixed = find.byKey(
          const ValueKey(('wire-fixed', 'wire_contact')),
        );
        await _input(tester, fixed, 'W010');
        expect(
          tester.getTopLeft(find.text('W030')).dy,
          lessThan(tester.getTopLeft(fixed).dy),
        );
        await _input(tester, reserved, 'W010');
        expect(
          find.text(Msg.wireNumberInUse('W010').render(language)),
          findsOneWidget,
        );
        expect(find.text('W030'), findsNothing);
        await _input(tester, fixed, '');
        expect(find.text('W020'), findsOneWidget);
        expect(find.text('W030'), findsOneWidget);
        await tester.tap(find.text(l10n.close));
        await tester.pumpAndSettle();
        expect(app.project, same(original));
        expect(app.canUndo, isFalse);
        await tester.tap(find.text(l10n.wireNumberPreview));
        await tester.pumpAndSettle();
        expect(find.text('W020'), findsNothing);
        expect(
          tester
              .widget<TextField>(_field(l10n.wireNumberPrefix))
              .controller!
              .text,
          isEmpty,
        );
      },
    );
  }

  testWidgets(
    'the selected run stays first without renumbering and changes invalidate the dialog',
    (tester) async {
      final app = await _open(tester, 'en', second: true);
      final first = find.byKey(const ValueKey(('wire-fixed', 'wire_coil')));
      final second = find.byKey(const ValueKey(('wire-fixed', 'wire_contact')));
      await _input(tester, _field(l10n.wireNumberPrefix), 'K');
      expect(
        tester.getTopLeft(second).dy,
        lessThan(tester.getTopLeft(first).dy),
      );
      expect(
        tester.getTopLeft(find.text('K2')).dy,
        lessThan(tester.getTopLeft(find.text('K1')).dy),
      );
      await tester.enterText(first, 'R8');
      app.saveComponent(
        app.project.components.first.copyWith(description: 'Changed'),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text(l10n.numberingOutdated), findsOneWidget);
      expect(first, findsNothing);
      expect(find.text('K2'), findsNothing);
      await tester.tap(find.text(l10n.close));
      await tester.pumpAndSettle();
      expect(app.undoHistory, hasLength(1));
    },
  );
}
