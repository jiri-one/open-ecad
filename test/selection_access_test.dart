// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui' show SemanticsAction;
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/drawing_cursor_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'continuation_fixtures.dart' show continuationProject;
import 'mirror_test.dart' show mountEditor;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final canvas = find.byType(SchematicCanvas);
  for (final semantics in [false, true]) {
    testWidgets(
      'open overlapping objects without pointing via ${semantics ? 'semantics' : 'keyboard'}',
      (tester) async {
        final project = continuationProject(sameSheet: 0);
        final page = project.pages.first;
        final app = await mountEditor(
          tester,
          project.copyWith(
            pages: [
              page.copyWith(
                wires: const [],
                continuations: const [],
                graphics: [
                  for (final id in ['under', 'above'])
                    DrawingElement(
                      id: id,
                      kind: DrawingKind.text,
                      position: Vec2(
                        page.width * .5 - 50,
                        page.height * .5 - 20,
                      ),
                      width: 100,
                      height: 40,
                      text: 'ABC',
                    ),
                ],
              ),
              ...project.pages.skip(1),
            ],
          ),
        );
        app.viewport.focus();
        await tester.pumpAndSettle();
        if (semantics) {
          final node = tester.getSemantics(
            find.bySemanticsLabel('${page.type.label}, ${page.name}'),
          );
          final data = node.getSemanticsData();
          expect(data.hasAction(SemanticsAction.customAction), isTrue);
          node.owner!.performAction(
            node.id,
            SemanticsAction.customAction,
            data.customSemanticsActionIds!.single,
          );
        } else {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.f10);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('select-above')), findsOneWidget);
        expect(find.byKey(const ValueKey('select-under')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(app.selectedIds, {'above'});
        app.viewport.chooseOverlap();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('select-under')), findsOneWidget);
        expect(app.selectedIds, {'above'});
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('select-above')), findsNothing);
        expect(app.selectedIds, {'above'});
      },
    );
  }

  testWidgets('zoom and pan move a full crosshair at a stationary mouse', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      DrawingCursorPreferences.storageKey:
          '{"enabled":true,"fullCrosshair":true}',
    });
    final app = await mountEditor(tester, continuationProject());
    app.viewport.reset();
    app.setMode(CanvasMode.drawLine);
    await tester.pumpAndSettle();
    final cursor = find.byKey(const ValueKey('drawing-cursor-overlay'));
    final global = tester.getCenter(canvas) + const Offset(13, 13);
    final local = global - tester.getTopLeft(canvas);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: global);
    await mouse.moveTo(global);
    await tester.pump();
    final initial = app.viewport.workingPoint(local);
    app.viewport.zoomIn();
    await tester.pumpAndSettle();
    Offset check(Offset previous) {
      final point = app.viewport.workingPoint(local);
      expect(point, isNot(previous));
      final size = tester.getSize(cursor);
      final painter = tester.widget<CustomPaint>(cursor).painter!;
      expect(
        (Canvas c) => painter.paint(c, size),
        paints
          ..line(p1: Offset(0, point.dy), p2: Offset(size.width, point.dy))
          ..line(p1: Offset(point.dx, 0), p2: Offset(point.dx, size.height)),
      );
      return point;
    }

    check(initial);
    app.viewport.reset();
    await tester.pumpAndSettle();
    final trackpad = await tester.createGesture(
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.panZoomStart(global);
    await trackpad.panZoomUpdate(global, pan: const Offset(3, 4));
    await trackpad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(app.viewport.zoom, 1);
    final panned = check(initial);
    app.viewport.reset();
    await tester.pumpAndSettle();
    expect(check(panned), initial);
    await mouse.removePointer();
  });
}
