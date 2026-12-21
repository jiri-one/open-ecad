// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/single_line_fixture.dart';
import 'mirror_test.dart' show mountEditor;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<EditorController> _open(WidgetTester tester, EcadProject project) async {
  final app = await mountEditor(tester, project);
  await _tap(tester, find.text(l10n.devices).first);
  await _tap(tester, find.byKey(const ValueKey('compare-line-views')));
  expect(find.text(l10n.lineDialogTitle), findsOneWidget);
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('comparison paints its controls before building the index', (
    tester,
  ) async {
    final app = await mountEditor(tester, feederViews());
    await _tap(tester, find.text(l10n.devices).first);
    await tester.tap(find.byKey(const ValueKey('compare-line-views')));
    await tester.pump();
    expect(find.text(l10n.lineDialogTitle), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, l10n.linePreviewMulti),
          )
          .onPressed,
      isNull,
    );
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const ValueKey('line-view-m_Q1')), findsOneWidget);
    expect(app.undoHistory, isEmpty);
  });

  testWidgets('keyboard zoom, pan, fit and Escape stay within the preview', (
    tester,
  ) async {
    final app = await _open(tester, feederViews(single: false));
    final original = app.viewport.worldViewport;
    await _tap(tester, find.text(l10n.linePreviewSingle));
    final preview = find.byKey(const ValueKey('line-view-preview'));
    final viewport = tester.widget<SchematicCanvas>(preview).controller;
    final fitted = viewport.zoom;
    await tester.sendKeyEvent(LogicalKeyboardKey.numpadAdd);
    await tester.pumpAndSettle();
    expect(viewport.zoom, greaterThan(fitted));
    final center = viewport.worldViewport!.center;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(viewport.worldViewport!.center.dx, greaterThan(center.dx));
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(viewport.zoom, closeTo(fitted, 1e-6));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(app.viewport.worldViewport, original);
    expect(app.undoHistory, isEmpty);
  });

  for (final (language, single) in [('en', true), ('cs', false)]) {
    testWidgets('preview, create and undo the opposite view ($language)', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final project = feederViews(single: single, multi: !single);
      final app = await _open(tester, project);
      final before = app.project;
      final preview = single ? l10n.linePreviewMulti : l10n.linePreviewSingle;
      await _tap(tester, find.text(preview));
      final canvas = tester.widget<SchematicCanvas>(
        find.byKey(const ValueKey('line-view-preview')),
      );
      expect(canvas.readOnly, isTrue);
      expect(canvas.sheet.graphics, hasLength(single ? 6 : 2));
      expect(app.project, same(before));
      expect(app.undoHistory, isEmpty);
      await _tap(tester, find.text(l10n.lineBack));
      expect(app.project, same(before));
      await _tap(tester, find.text(preview));
      await _tap(tester, find.text(l10n.lineCreateView));
      expect(app.project.pages, hasLength(2), reason: app.status);
      expect(
        app.sheet.type,
        single ? SheetType.multiLine : SheetType.singleLine,
      );
      expect(app.sheet.wires, isEmpty);
      expect(app.status, contains(app.sheet.name));
      expect(app.undoHistory.single.label, app.status);
      final target = app.sheet.id;
      final export = ProjectExportService();
      expect(export.svg(app.project, sheetId: target), contains('-Q1'));
      final pdf = await tester.runAsync(() => export.pdf(app.project));
      expect(pdf, isNotEmpty);
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.pages, hasLength(1));
      app.redo();
      app.setSheet(before.pages.single.id);
      await tester.pumpAndSettle();
      expect(app.project.sheetById(target), isNotNull);
      await _tap(tester, find.byKey(const ValueKey('compare-line-views')));
      await _tap(tester, find.text(preview));
      expect(find.text(Msg.lineNothing.render()), findsOneWidget);
      expect(app.undoHistory, hasLength(1));
      expect(app.sheet.id, before.pages.single.id);
    });
  }

  testWidgets('a stale preview cannot add a sheet or a second undo step', (
    tester,
  ) async {
    final app = await _open(tester, feederViews(multi: false));
    await _tap(tester, find.text(l10n.linePreviewMulti));
    expect(app.execute([const SetSheetLocked('s', true)], 'Lock'), isTrue);
    final edited = app.project;
    await _tap(tester, find.text(l10n.lineCreateView));
    expect(find.text(Msg.lineStale.render()), findsOneWidget);
    expect(app.project, same(edited));
    expect(app.undoHistory, hasLength(1));
  });

  testWidgets(
    'differences identify the original device and both views are reachable',
    (tester) async {
      final project = feederViews(phases: 2);
      final app = await _open(tester, project);
      final issue = SingleLineIndex(project).differences.first;
      await _tap(tester, find.text(issue.text.render()));
      expect(app.selectedIds, {issue.deviceId});
      expect(app.sheet.id, issue.sheetId);
      await _tap(tester, find.byKey(const ValueKey('compare-line-views')));
      await _tap(tester, find.byKey(const ValueKey('line-view-m_Q1')));
      expect(app.sheet.id, 'm');
      expect(app.selectedIds, {'m_Q1'});
      expect(app.undoHistory, isEmpty);
    },
  );

  testWidgets(
    'editing a shared description is one named step, unchanged text adds none',
    (tester) async {
      final app = await mountEditor(tester, feederViews());
      final component = app.project
          .componentById('K1')!
          .copyWith(description: 'Fan');
      expect(app.saveComponent(component), isTrue);
      expect(app.undoHistory.single.label, l10n.componentSaved);
      final index = SingleLineIndex(app.project);
      final row = index.rows.singleWhere((r) => r.device.componentId == 'K1');
      for (final occurrence in [row.single!, row.multi!]) {
        expect(
          app.project.componentById(occurrence.device.componentId)!.description,
          'Fan',
        );
      }
      app.saveComponent(component);
      expect(app.undoHistory, hasLength(1));
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.componentById('K1')!.description, 'Pump');
    },
  );
}
