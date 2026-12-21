// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/properties_panel.dart';

import '../packages/ecad_core/test/wire_property_scene.dart';

Future<void> _open(WidgetTester tester) async {
  final button = find.text(l10n.wireProperties);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

Future<EditorController> _show(
  WidgetTester tester, {
  String language = 'en',
  bool locked = false,
  bool automatic = false,
  String? otherColor,
}) async {
  final original = Languages.current;
  Languages.current = language;
  addTearDown(() => Languages.current = original);
  await tester.binding.setSurfaceSize(const Size(960, 820));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final p = propertyRun(automatic: automatic, otherColor: otherColor);
  final sheet = p.pages.single.copyWith(locked: locked);
  final app = EditorController(
    initialProject: p.copyWith(pages: [sheet]),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  app.select({
    automatic ? AutoConnect.automaticWires(sheet).single.id : 'middle',
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildEcadTheme(EcadAppearance.paper),
      home: Scaffold(
        body: ListenableBuilder(
          listenable: app,
          builder: (_, _) => PropertiesPanel(controller: app),
        ),
      ),
    ),
  );
  await _open(tester);
  return app;
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _fill(WidgetTester tester, String label, String value) async {
  final input = _field(label);
  await tester.ensureVisible(input);
  await tester.enterText(input, value);
  await tester.pumpAndSettle();
}

Future<void> _apply(WidgetTester tester) async {
  await tester.tap(find.text(l10n.apply));
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['cs', 'en']) {
    testWidgets('only local properties are saved together ($language)', (
      tester,
    ) async {
      final app = await _show(tester, language: language);
      final page = fullPageDesignation(app.sheet);
      final original = app.project;
      Wire current() => app.sheet.wires.singleWhere((w) => w.id == 'middle');
      for (final (label, value, id) in [
        (l10n.wireSection, localDecimal('2.5'), 'right'),
        (l10n.wireColourCode, 'BN', 'left'),
        (l10n.wireClass, 'Lighting', 'left'),
      ]) {
        expect(
          find.text(l10n.wireConnectedValue(value, page, app.sheet.id, id)),
          findsOneWidget,
        );
        expect(
          tester.widget<TextField>(_field(label)).controller!.text,
          isEmpty,
        );
      }
      await _fill(tester, l10n.wireSection, language == 'cs' ? '0,75' : '0.75');
      await _fill(tester, l10n.wireColourCode, ' BK ');
      await _fill(tester, l10n.wireClass, 'Supply');
      await _apply(tester);
      expect(app.project.revision, original.revision + 1);
      expect(current().crossSectionMm2, 0.75);
      expect(current().colorCode, 'BK');
      expect(current().wireClass, 'Supply');
      app.undo();
      expect(app.project.sameContent(original), isTrue);
      app.redo();
      await tester.pumpAndSettle();
      await _open(tester);
      expect(find.text(l10n.wireLocalValue('BK')), findsOneWidget);
      await _fill(tester, l10n.wireColourCode, '');
      await _apply(tester);
      expect(current().colorCode, isNull);
      expect(current().crossSectionMm2, 0.75);
      expect(current().wireClass, 'Supply');
      final color = WirePropertyIndex(app.project).ofWire('middle').colorCode!;
      expect(color.origin, WireOrigin.connected);
      expect(color.value, 'BN');
    });

    testWidgets('pasting several rows cannot join values ($language)', (
      tester,
    ) async {
      final app = await _show(tester, language: language, otherColor: 'RD');
      final original = app.project;
      final page = fullPageDesignation(app.sheet);
      expect(
        find.text(l10n.wireConnectedValue('BN', page, app.sheet.id, 'left')),
        findsOneWidget,
      );
      expect(
        find.text(
          l10n.wireConflictingValue(
            l10n.wireConnectedValue('RD', page, app.sheet.id, 'right'),
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('(${app.sheet.id})'), findsNWidgets(4));
      final messenger = tester.binding.defaultBinaryMessenger;
      var pasted = '';
      messenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': pasted} : null,
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      for (final (label, text) in [
        (l10n.wireSection, '1\n5'),
        (l10n.wireColourCode, 'RD\nBU'),
        (l10n.wireClass, 'Line 1\r\nLine 2'),
      ]) {
        pasted = text;
        final field = _field(label);
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }
      await _apply(tester);
      for (final msg in [
        Msg.invalidWireCrossSection,
        Msg.invalidWireColor,
        Msg.invalidWireClass,
      ]) {
        expect(find.text(msg.render(language)), findsOneWidget);
      }
      expect(app.project, same(original));
      expect(app.canUndo, isFalse);
    });

    testWidgets(
      'invalid edits and stale dialogs cannot change a wire ($language)',
      (tester) async {
        final app = await _show(tester, language: language);
        final original = app.project;
        await _fill(
          tester,
          l10n.wireColourCode,
          'A' * (ProjectLimits.maxWireColor + 1),
        );
        await _fill(
          tester,
          l10n.wireClass,
          'A' * (ProjectLimits.maxWireClass + 1),
        );
        for (final invalid in ['NaN', '0', '1000001']) {
          await _fill(tester, l10n.wireSection, invalid);
          await _apply(tester);
          for (final msg in [
            Msg.invalidWireCrossSection,
            Msg.invalidWireColor,
            Msg.invalidWireClass,
          ]) {
            expect(find.text(msg.render(language)), findsOneWidget);
          }
          expect(app.project, same(original));
        }
        app.renameProject('Changed');
        await tester.pumpAndSettle();
        expect(
          find.text(l10n.projectOrSheetChangedCloseThisDialog),
          findsOneWidget,
        );
        expect(find.text(l10n.apply), findsNothing);
        expect(app.sheet.wires[1].crossSectionMm2, isNull);
      },
    );
  }

  for (final automatic in [false, true]) {
    testWidgets(
      'inspect wires without editing when automatic=$automatic or locked',
      (tester) async {
        final app = await _show(
          tester,
          automatic: automatic,
          locked: !automatic,
          otherColor: 'RD',
        );
        final page = fullPageDesignation(app.sheet);
        expect(
          find.text(l10n.wireConnectedValue('BN', page, app.sheet.id, 'left')),
          findsOneWidget,
        );
        if (!automatic) {
          expect(find.text(l10n.wireNoAgreement), findsOneWidget);
          expect(
            find.text(
              l10n.wireConflictingValue(
                l10n.wireConnectedValue('RD', page, app.sheet.id, 'right'),
              ),
            ),
            findsOneWidget,
          );
        }
        expect(find.byType(TextFormField), findsNothing);
        expect(find.text(l10n.apply), findsNothing);
        await tester.tap(find.text(l10n.close));
        await tester.pumpAndSettle();
        expect(app.canUndo, isFalse);
      },
    );
  }

  test(
    'local reads yield and report sources from the unsaved revision',
    () async {
      final app = EditorController(
        initialProject: propertyRun(),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      final wire = app.sheet.wires.first.copyWith(colorCode: 'GY');
      expect(
        app.executeEdit([UpdateWire('sheet', wire)], () => 'Edit'),
        isTrue,
      );
      final original = app.project;
      var dispatched = false;
      Timer.run(() => dispatched = app.busy);
      await app.sendPrompt('Čti list_physical_connections {"wireId":"middle"}');
      expect(dispatched, isTrue);
      final rows = jsonDecode(app.conversation.last.text)['items'] as List;
      final row = rows.singleWhere((r) => r['wireId'] == 'middle');
      expect(row['effectiveColorCode'], 'GY');
      expect(
        row['propertySources'],
        WirePropertyIndex(
          original,
        ).ofWire('middle').toJson()['propertySources'],
      );
      expect(app.project, same(original));
      expect(app.proposal, isNull);
      expect(app.undoHistory, hasLength(1));
    },
  );
}
