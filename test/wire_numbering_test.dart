// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/properties_panel.dart';
import 'package:open_ecad/widgets/wire_numbering.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/junction_scene.dart' as junction;
import 'localization_test.dart' show pdfText;
import 'mirror_test.dart' show mountEditor, screenPoint, rightClick;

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
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) setUpAll(ExportFonts.load);

  testWidgets(
    'a split keeps the insertion preview and selects the new terminal after approval',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final p = junction.scene(crossing: false);
      final engine = ProjectEngine(p)..execute([
        WireNumbering(
          p,
        ).preview(fixed: [(wireId: 'rail', number: 'TW09')]).command,
      ]);
      final app = await mountEditor(tester, engine.project);
      app.setTerminalTool({PortSide.left, PortSide.right}, strip: null);
      await tester.pumpAndSettle();
      expect(
        app.previewWireInsertion(DeviceKind.terminal, junction.center)?.id,
        'rail',
      );
      app.placeTerminal(junction.center);
      await tester.pumpAndSettle();
      expect(app.project, same(engine.project));
      expect(
        find.text(l10n.wireNumberSplit),
        findsOneWidget,
        reason: app.status,
      );
      await tester.tap(find.widgetWithText(FilledButton, l10n.apply));
      await tester.pumpAndSettle();
      expect(app.sheet.devices, hasLength(4), reason: app.status);
      expect(app.selectedIds.single, app.sheet.devices.last.id);
      expect(
        app.project.wireNumbers!.bindings.map((v) => v.number),
        unorderedEquals(['TW09', '1']),
      );
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.sameContent(engine.project), isTrue);
    },
  );

  testWidgets('settings hide saved labels in a single undo step', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final p = junction.scene(crossing: false);
    final engine = ProjectEngine(p)
      ..execute([WireNumbering(p).preview().command]);
    final app = await mountEditor(tester, engine.project);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, l10n.wireShowNumbers),
    );
    await tester.pumpAndSettle();
    expect(app.project.wireNumbers!.visible, isFalse);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pumpAndSettle();
    expect(app.project.sameContent(engine.project), isTrue);
  });

  for (final manual in [true, false]) {
    testWidgets(
      'drag and reset the label without changing the route, manual=$manual',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final base = junction.scene(crossing: false, manualRail: manual);
        final issued = ProjectEngine(base)
          ..execute([WireNumbering(base).preview(prefix: 'TW').command]);
        final app = await mountEditor(tester, issued.project);
        Rect bounds() =>
            SchematicLayout(
              ProjectResolver(app.project),
              app.sheet,
            ).wireNumbers.values.single.bounds;
        Offset screen(Offset point) =>
            screenPoint(tester, app, Vec2(point.dx, point.dy));
        final start = bounds();
        final drag = await tester.startGesture(screen(start.center));
        final end = start.center + const Offset(102, 72);
        await drag.moveTo(screen(end));
        await drag.up();
        await tester.pumpAndSettle();
        expect(
          (bounds().center - end).distance,
          lessThan(.001),
          reason: app.status,
        );
        expect(app.sheet, same(base.pages.single));
        expect(app.undoHistory, hasLength(1));
        await rightClick(tester, screen(bounds().center));
        await tester.tap(find.text(l10n.resetLabel));
        await tester.pumpAndSettle();
        expect(bounds(), start);
        expect(app.project.wireNumbers!.bindings.single.offsets, isEmpty);
      },
    );
  }

  testWidgets('ranges, fixed labels and clearing use one confirmed edit each', (
    tester,
  ) async {
    final app = await _open(tester, 'cs');
    await _input(
      tester,
      find.byKey(const ValueKey(('wire-fixed', 'wire_coil'))),
      'R02',
    );
    await tester.tap(find.text(l10n.wireNumberSettings));
    await tester.pumpAndSettle();
    await _input(tester, _field(l10n.wireCounterRanges), '8-1');
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, l10n.wireApplyNumbers),
          )
          .onPressed,
      isNull,
    );
    await _input(tester, _field(l10n.wireCounterRanges), '1–12, 14-50');
    expect(app.canUndo, isFalse);
    await tester.tap(find.text(l10n.wireApplyNumbers));
    await tester.pumpAndSettle();
    final saved = app.project;
    expect(saved.wireNumbers!.bindings.map((b) => (b.number, b.fixed)), [
      ('R02', true),
      ('13', false),
    ]);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.project.wireNumbers, isNull);
    app.redo();
    expect(app.project.sameContent(saved), isTrue);
    app.select({'wire_coil'});
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.wireNumberPreview));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey(('wire-fixed', 'wire_coil'))),
          )
          .initialValue,
      'R02',
    );
    await tester.tap(find.text(l10n.wireClearNumbers));
    await tester.pumpAndSettle();
    expect(find.text(l10n.wireClearWarning), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.wireClearNumbers));
    await tester.pumpAndSettle();
    expect(app.project.wireNumbers, isNull);
    app.undo();
    expect(app.project.sameContent(saved), isTrue);
  });

  testWidgets(
    'deletion asks before reserving and never replays over a newer edit',
    (tester) async {
      final app = await _open(tester, 'en');
      await tester.tap(find.text(l10n.wireApplyNumbers));
      await tester.pumpAndSettle();
      final saved = app.project;
      app.reviewNumbers =
          (review) => reviewWireNumbers(
            tester.element(find.byType(PropertiesPanel)),
            review,
          );
      bool remove() => app.executeEdit([
        DeleteWiring('sheet_control', markerIds: {'marker_a'}),
      ], () => l10n.wireRemoved);
      expect(remove(), isFalse);
      await tester.pumpAndSettle();
      expect(find.text(l10n.wireNumberDeleted), findsOneWidget);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      expect(app.project, same(saved));
      expect(remove(), isFalse);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.apply));
      await tester.pumpAndSettle();
      expect(app.project.wireNumbers!.series.reserved, ['1']);
      expect(app.undoHistory, hasLength(2));
      app.undo();
      expect(app.project.sameContent(saved), isTrue);
      final wait = Completer<void>();
      app.reviewNumbers = (review) async {
        await wait.future;
        return review.approve([0]);
      };
      expect(remove(), isFalse);
      app.saveComponent(
        app.project.components.first.copyWith(description: 'Changed'),
      );
      final updated = app.project;
      wait.complete();
      await tester.pumpAndSettle();
      expect(app.project, same(updated));
      expect(app.project.wireNumbers!.series.reserved, isEmpty);
    },
  );

  test(
    'paired wires print twice, move independently and hide together',
    () async {
      final p = DemoProject.create();
      final engine = ProjectEngine(p)..execute([
        UpdateContinuationLink(
          p.continuationLinks.first.copyWith(mode: ContinuationMode.pairs),
        ),
        for (final page in p.pages.take(2))
          UpdateContinuationMarker(
            page.id,
            page.continuations
                .firstWhere((m) => m.linkId == 'link_signal')
                .copyWith(pairGroup: 'pair'),
          ),
      ]);
      engine.execute([
        WireNumbering(
          engine.project,
        ).preview(fixed: [(wireId: 'wire_coil', number: 'TW09')]).command,
      ]);
      final exporter = ProjectExportService();
      SchematicLayout layout(int i) => SchematicLayout(
        ProjectResolver(engine.project),
        engine.project.pages[i],
      );
      SchematicLabel label(int i) {
        final scene = layout(i);
        final line = scene.wireNumbers.values.single;
        expect(line.text, 'TW09');
        return scene.labels
            .query(line.bounds)
            .singleWhere((l) => l.part == LabelPart.wireNumber);
      }

      final first = label(0), second = label(1);
      for (final page in engine.project.pages.take(2)) {
        final svg = exporter.svg(engine.project, sheetId: page.id);
        expect(svg, contains('data-wire-number='));
        expect(svg, contains('>TW09</text>'));
      }
      if (!kIsWeb) {
        final pdf = await exporter.pdf(engine.project);
        expect(pdf, isNotEmpty);
        if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
          expect('TW09'.allMatches(await pdfText(pdf, python)), hasLength(2));
        }
      }
      final center = first.bounds.center + const Offset(5, -9);
      engine.execute([first.move(engine.project.pages.first, center)]);
      expect(label(0).bounds.center, center);
      expect(label(1).bounds, second.bounds);
      expect(label(0).hasAnchor(engine.project.pages.first), isTrue);
      engine.execute([label(0).move(engine.project.pages.first, null)]);
      expect(label(0).bounds, first.bounds);
      engine.execute([const SetWireNumberVisibility(false)]);
      for (final i in [0, 1]) {
        expect(layout(i).wireNumbers, isEmpty);
        expect(
          exporter.svg(engine.project, sheetId: engine.project.pages[i].id),
          isNot(contains('data-wire-number=')),
        );
      }
      expect(engine.project.wireNumbers!.bindings.single.number, 'TW09');
      engine.undo();
      expect(label(0).bounds, first.bounds);
    },
  );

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
