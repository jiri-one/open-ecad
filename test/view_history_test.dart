// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/editor/view_history.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'page_navigation_test.dart' show mount;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  SheetView view(int n, {String id = 's'}) => (
    sheetId: id,
    center: Offset.zero,
    zoom: n.toDouble(),
    page: 0,
  );
  bool exists(String id) => id != 'deleted';
  void check(SheetView? current, SheetView target) {
    expect(current?.sheetId, target.sheetId);
    expect(current?.zoom, closeTo(target.zoom, 1e-8));
    expect((current!.center - target.center).distance, lessThan(1e-6));
    expect(current.page, target.page);
  }

  test(
    'wheel groups end on pauses and jumps, and a new view cuts the forward path',
    () {
      final history = ViewHistory();
      for (var i = 1; i <= 3; i++) {
        history.record(view(i), continuous: Duration(milliseconds: i * 100));
      }
      history.record(view(4), continuous: const Duration(seconds: 2));
      history.record(view(5));
      history.record(view(6), continuous: const Duration(milliseconds: 2100));
      expect(history.step(false, view(7), exists), view(6));
      expect(history.step(false, view(6), exists), view(5));
      expect(history.step(false, view(5), exists), view(4));
      expect(history.step(false, view(4), exists), view(1));
      expect(history.step(false, view(1), exists), isNull);
      expect(history.step(true, view(1), exists), view(4));
      history.record(view(4));
      expect(history.step(true, view(10), exists), isNull);
    },
  );

  test(
    'repeated views, removed sheets and the oldest excess entries are skipped',
    () {
      final history = ViewHistory();
      for (var i = 1; i <= ViewHistory.capacity + 9; i++) {
        history.record(view(i));
        history.record(view(i));
      }
      history.record(view(70, id: 'deleted'));
      var current = view(71);
      for (var i = ViewHistory.capacity + 9; i >= 11; i--) {
        current = history.step(false, current, exists)!;
        expect(current, view(i));
      }
      expect(history.canStep(false, current, exists), isFalse);
      history.clear();
      expect(history.canStep(true, current, exists), isFalse);
    },
  );

  testWidgets('a view returns to its sheet and world center after a resize', (
    tester,
  ) async {
    final workspace = await mount(tester);
    final app = workspace.active;
    final viewport = app.viewport;
    final original = app.project;
    expect(viewport.canStep(false, app.project), isFalse);
    final canvas = find.byType(SchematicCanvas);
    final pointer = tester.getCenter(canvas) + const Offset(90, -40);
    final fit = viewport.currentView!;
    for (var i = 0; i < 3; i++) {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: pointer,
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pump();
    }
    final zoomed = viewport.currentView!;
    expect(zoomed.zoom, greaterThan(fit.zoom));
    workspace.openSheet(app, 'last');
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1380, 860);
    await tester.pumpAndSettle();
    final last = viewport.currentView!;
    await tester.tap(find.byTooltip(l10n.previousView));
    await tester.pumpAndSettle();
    check(viewport.currentView, zoomed);
    expect(workspace.activeTab?.sheetId, 'first');
    app.stepView();
    await tester.pumpAndSettle();
    check(viewport.currentView, fit);
    expect(viewport.canStep(false, app.project), isFalse);
    app.stepView(forward: true);
    app.stepView(forward: true);
    await tester.pumpAndSettle();
    check(viewport.currentView, last);
    expect(app.project, same(original));
    expect(app.canUndo, isFalse);
  });

  testWidgets(
    'rapid steps keep the pending destination and do not cross documents',
    (tester) async {
      final workspace = await mount(tester, twoDocuments: true);
      final app = workspace.active;
      final vp = app.viewport;
      vp.zoomIn();
      final first = vp.currentView!;
      workspace.openSheet(app, 'last');
      await tester.pumpAndSettle();
      final second = vp.currentView!;
      vp.zoomIn();
      final third = vp.currentView!;
      workspace.openSheet(app, 'second');
      await tester.pumpAndSettle();
      app.stepView();
      app.stepView();
      await tester.pumpAndSettle();
      check(vp.currentView, second);
      app.stepView();
      await tester.pumpAndSettle();
      check(vp.currentView, first);
      app.stepView(forward: true);
      app.stepView(forward: true);
      await tester.pumpAndSettle();
      check(vp.currentView, third);
      workspace.openSheet(workspace.documents.last, 'first');
      await tester.pumpAndSettle();
      expect(
        workspace.active.viewport.canStep(false, workspace.active.project),
        isFalse,
      );
    },
  );

  testWidgets(
    'reports and mounting pages return to their own zoom, then a new project starts empty',
    (tester) async {
      final app = (await mount(tester, project: DemoProject.create())).active;
      final vp = app.viewport;
      for (final id in ['sheet_bom', 'sheet_mounting']) {
        app.setSheet(id);
        await tester.pumpAndSettle();
        vp.zoomIn();
        await tester.pumpAndSettle();
        final previous = vp.currentView!;
        app.setSheet('sheet_control');
        await tester.pumpAndSettle();
        app.stepView();
        await tester.pumpAndSettle();
        check(vp.currentView, previous);
      }
      app.newProject();
      await tester.pumpAndSettle();
      expect(vp.canStep(false, app.project), isFalse);
      expect(vp.canStep(true, app.project), isFalse);
    },
  );
  testWidgets(
    'a pan blocks history navigation, then fit and deletion skip stale views',
    (tester) async {
      final app = (await mount(tester)).active;
      final vp = app.viewport;
      vp.zoomIn();
      await tester.pumpAndSettle();
      final before = vp.currentView!;
      app.setMode(CanvasMode.pan);
      await tester.pumpAndSettle();
      final pointer = await tester.startGesture(
        tester.getCenter(find.byType(SchematicCanvas)),
      );
      await pointer.moveBy(const Offset(45, -25));
      final moved = vp.currentView!;
      expect(moved.center, isNot(before.center));
      app.stepView();
      check(vp.currentView, moved);
      await pointer.up();
      await tester.pumpAndSettle();
      vp.fit();
      await tester.pumpAndSettle();
      app.stepView();
      check(vp.currentView, moved);
      app.stepView();
      check(vp.currentView, before);
      app.setSheet('last');
      await tester.pumpAndSettle();
      vp.zoomIn();
      app.deleteSheet();
      await tester.pumpAndSettle();
      app.stepView();
      await tester.pumpAndSettle();
      check(vp.currentView, before);
      expect(app.undoHistory, hasLength(1));
    },
  );
}
