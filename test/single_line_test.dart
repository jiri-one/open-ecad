// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/single_line_fixture.dart';
import 'mirror_test.dart' show mountEditor, screenPoint;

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

  testWidgets('one click per grouped point draws a single three-pole line', (
    tester,
  ) async {
    final p = feederViews(multi: false);
    final sheet = p.pages.single;
    final app = await mountEditor(
      tester,
      p.copyWith(pages: [sheet.copyWith(wires: [])]),
    );
    app.setMode(CanvasMode.wire);
    await tester.pumpAndSettle();
    final wire = sheet.wires.first;
    for (final ref in [wire.from, wire.to]) {
      final point = SheetRouting(app.sheet).ports[ref]!.point;
      await tester.tapAt(screenPoint(tester, app, point));
      await tester.pumpAndSettle();
    }
    expect(app.sheet.wires, hasLength(1), reason: app.status);
    expect(WiringReports(app.project).connections, hasLength(3));
    app.undo();
    await tester.pumpAndSettle();
    expect(app.sheet.wires, isEmpty);
  });

  testWidgets('choosing the physical diagram is one undoable change', (
    tester,
  ) async {
    final p = feederViews();
    final app = await _open(tester, p);
    expect(find.text(Msg.wiringPriorityRequired.render()), findsOneWidget);
    expect(WiringReports(app.project).connections, isEmpty);
    await _tap(tester, find.byKey(const ValueKey('wiring-priority')));
    await _tap(tester, find.text(SheetType.singleLine.label).last);
    expect(
      app.project.wiringPriority,
      WiringPriority.singleLine,
      reason: app.status,
    );
    expect(WiringReports(app.project).connections, hasLength(6));
    expect(app.undoHistory.single.label, l10n.linePriorityChanged);
    app.undo();
    await tester.pumpAndSettle();
    expect(app.project.wiringPriority, WiringPriority.unset);
  });

  for (final lang in ['cs', 'en']) {
    test(
      'each pole and its diagram length reach all wiring outputs in $lang',
      () async {
        final p = feederViews(multi: false);
        final page = Sheet(
          id: 'table',
          name: 'Report',
          number: '2',
          type: SheetType.billOfMaterials,
          report: const BomTableSpec(kind: BomReportKind.wiring),
        );
        final project = p.copyWith(
          documentLanguage: lang,
          pages: [...p.pages, page],
        );
        final table = buildWiringTable(project, BomReportKind.wiring);
        expect(table.rows, hasLength(6));
        final printed = PrintedDocument(project).sheet(page).reportPages;
        expect(
          printed.expand((pg) => pg.rowFragments).map((r) => r.sourceKey),
          table.rows.map((r) => r.sourceKey),
        );
        final export = ProjectExportService();
        final svg = export.svg(project, sheetId: page.id);
        final csv = export.csv(project, sheetId: page.id);
        expect(csv.split('\r\n'), hasLength(8));
        for (final row in table.rows) {
          expect(row.cells.last, isNotEmpty);
          for (final cell in [row.cells.first, row.cells[1], row.cells.last]) {
            expect(svg, contains('>$cell</text>'));
            expect(csv, contains(cell));
          }
        }
        expect(await export.pdf(project), isNotEmpty);
      },
    );
  }

  test('a refresh survives saving the same model in the editor', () async {
    final p = SingleLineIndex(feederViews(single: false)).preview('m').result;
    final view = p.pages.last;
    final before = p.copyWith(
      documentFields: {'title': 'Motor', 'author': 'Test'},
      pages: [p.pages.first.copyWith(wires: []), view],
    );
    final preview = SingleLineIndex(before).compare(view.id).preview();
    final commands = decodeCommands(jsonDecode(jsonEncode(preview.commands)));
    final persistence = ProjectPersistence();
    final saved = await persistence.prepareProject(before);
    final restored = persistence.decode(saved.source);
    expect(restored.documentFields.keys, ['author', 'title']);
    expect(restored.sameContent(before), isTrue);
    expect((commands.single as RefreshLineView).sourceFingerprint, saved.hash);
    final engine = ProjectEngine(restored)
      ..execute(commands, expectedRevision: before.revision);
    expect(engine.project.sameContent(preview.result), isTrue);
  });

  test(
    'clipboard remaps complete linked lines and detaches incomplete copies',
    () {
      final p = SingleLineIndex(feederViews(single: false)).preview('m').result;
      final view = p.pages.last;
      final target = Sheet(
        id: 'empty',
        name: 'Empty',
        number: '5',
        type: view.type,
      );
      final project = p.copyWith(pages: [...p.pages, target]);
      SchematicFragment fragment(Set<String> ids) => SchematicFragment.capture(
        project: project,
        sheet: view,
        selectedIds: ids,
        sessionId: 'session',
        instanceId: 'instance',
        generation: 1,
      );
      final copy = fragment({
        for (final d in view.devices) d.id,
        for (final g in view.graphics) g.id,
      });
      expect(copy.sheet.lineSourceId, 'm');
      final placement = copy.prepare(
        project: project,
        target: target,
        sessionId: 'session',
        instanceId: 'instance',
        generation: 1,
      );
      final engine = ProjectEngine(project)
        ..execute(placement.commandsAt(placement.anchor + const Vec2(30, 40)));
      final pasted = engine.project.pages.last;
      expect(pasted.lineSourceId, 'm');
      expect(pasted.graphics.first.lineEnds!.to.deviceId, pasted.devices[1].id);
      expect(
        pasted.graphics.first.lineEnds!.from.deviceId,
        pasted.devices.first.id,
      );
      expect(pasted.devices.first.id, isNot(view.devices.first.id));
      expect(engine.project.components, p.components);
      expect(
        SingleLineIndex(engine.project).compare(pasted.id).differences,
        isEmpty,
      );
      final partial = fragment({view.devices.first.id, view.graphics.first.id});
      expect(partial.sheet.graphics.single.lineEnds, isNull);
      final foreign =
          copy
              .prepare(
                project: project,
                target: target,
                sessionId: 'different',
                instanceId: 'instance',
                generation: 1,
              )
              .preview
              .pages
              .single;
      expect(foreign.lineSourceId, isNull);
      expect(foreign.graphics.first.lineEnds, isNull);
      expect(
        foreign.devices.first.componentId,
        isNot(view.devices.first.componentId),
      );
    },
  );

  for (final language in ['cs', 'en']) {
    testWidgets('a linked drawing refreshes only on confirmation ($language)', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final p = SingleLineIndex(feederViews(single: false)).preview('m').result;
      final view = p.pages.last.copyWith(
        graphics: p.pages.last.graphics.skip(1).toList(),
      );
      final before = p.copyWith(pages: [view, p.pages.first]);
      final app = await _open(tester, before);
      final change =
          SingleLineIndex(before).compare(view.id).differences.single;
      expect(find.text(change.text.render()), findsOneWidget);
      expect(find.text(l10n.lineCreateView), findsNothing);
      await _tap(tester, find.text(l10n.linePreviewRefresh));
      final canvas = tester.widget<SchematicCanvas>(
        find.byKey(const ValueKey('line-view-preview')),
      );
      expect(canvas.readOnly, isTrue);
      expect(canvas.sheet.graphics, hasLength(2));
      expect(app.sheet.graphics, hasLength(1));
      await _tap(tester, find.text(l10n.lineBack));
      expect(app.undoHistory, isEmpty);
      await _tap(tester, find.text(l10n.linePreviewRefresh));
      await _tap(tester, find.text(l10n.lineRefresh));
      expect(app.sheet.id, view.id);
      expect(app.sheet.graphics, hasLength(2));
      expect(
        app.undoHistory.single.label,
        Msg.lineRefreshed(view.number, 1).render(),
      );
      await _tap(tester, find.byKey(const ValueKey('compare-line-views')));
      expect(find.text(l10n.lineCurrent), findsOneWidget);
      expect(find.text(l10n.linePreviewRefresh), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.sameContent(before), isTrue);
    });
  }

  testWidgets('a detached overview offers no refresh', (tester) async {
    final p = SingleLineIndex(feederViews(single: false)).preview('m').result;
    final view = p.pages.last.copyWith(lineSourceId: null, graphics: []);
    final app = await _open(tester, p.copyWith(pages: [view, p.pages.first]));
    expect(find.text(l10n.linePreviewRefresh), findsNothing);
    expect(find.text(l10n.linePreviewMulti), findsOneWidget);
    expect(app.undoHistory, isEmpty);
  });

  testWidgets(
    'a deleted source is identified by its stored id without a substitute',
    (tester) async {
      final p = SingleLineIndex(feederViews(single: false)).preview('m').result;
      final app = await _open(
        tester,
        p.copyWith(pages: [p.pages.last, p.pages.first.copyWith(id: 'other')]),
      );
      expect(find.text(Msg.lineInvalidSource('m').render()), findsOneWidget);
      expect(find.text(l10n.linePreviewRefresh), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(app.undoHistory, isEmpty);
    },
  );

  testWidgets('a removed line opens the endpoint still on the sheet', (
    tester,
  ) async {
    final p = SingleLineIndex(feederViews(single: false)).preview('m').result;
    final view = p.pages.last.copyWith(
      devices: p.pages.last.devices.skip(1).toList(),
    );
    final project = p.copyWith(pages: [view, p.pages.first]);
    final app = await _open(tester, project);
    final removed = SingleLineIndex(project)
        .compare(view.id)
        .differences
        .singleWhere((d) => d.code == 'connector_removed');
    await _tap(tester, find.text(removed.text.render()));
    expect(app.sheet.id, view.id);
    expect(app.selectedIds, {view.devices.first.id});
    expect(app.undoHistory, isEmpty);
  });

  testWidgets('a stale linked preview cannot replace drawing lines', (
    tester,
  ) async {
    final p = SingleLineIndex(feederViews(single: false)).preview('m').result;
    final app = await _open(
      tester,
      p.copyWith(pages: [p.pages.last.copyWith(graphics: []), p.pages.first]),
    );
    await _tap(tester, find.text(l10n.linePreviewRefresh));
    expect(app.execute([const SetSheetLocked('m', true)], 'Lock'), isTrue);
    final edited = app.project;
    await _tap(tester, find.text(l10n.lineRefresh));
    expect(find.text(Msg.lineStale.render()), findsOneWidget);
    expect(app.project, same(edited));
    expect(app.sheet.graphics, isEmpty);
    expect(app.undoHistory, hasLength(1));
  });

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
