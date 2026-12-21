// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-analysis/tests/it/model_crate/graphics.rs and
// crates/openecraft-canvas/src/editor/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'clipboard_service_test.dart' show capture, prepare;
import 'continuation_fixtures.dart' show continuationProject;
import 'export_print_test.dart' show svgWithJoinedSpans;
import 'localization_test.dart' show pdfText;
import 'mirror_test.dart' show mountEditor, screenPoint;

EcadProject _source([List<DrawingElement> graphics = const []]) {
  final project = continuationProject(sameSheet: 0);
  return project.copyWith(
    pages: [
      project.pages.first.copyWith(graphics: graphics),
      ...project.pages.skip(1),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const a = Vec2(400, 300),
      b = Vec2(620, 300),
      c = Vec2(650, 520),
      d = Vec2(490, 510);

  testWidgets('a turn grip stays in the same angle step across a full turn', (
    tester,
  ) async {
    final original = drawingFromPoints(
      'box',
      DrawingGeometry(DrawingShape.rectangle, [a, c]),
    ).turned(270);
    final app = await mountEditor(tester, _source([original]));
    app.select({original.id});
    await tester.pumpAndSettle();
    final center =
        original.grips(turnDistance: 24 / app.viewport.zoom).first.position;
    final gesture = await tester.startGesture(screenPoint(tester, app, center));
    await gesture.moveBy(const Offset(-2, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      app.updateGraphic(original.copyWith(rotation: -90), original: original),
      isTrue,
    );
    expect(app.sheet.graphics.single, same(original));
    expect(app.undoHistory, isEmpty);
  });

  for (final mode in [CanvasMode.drawArc, CanvasMode.drawSector]) {
    testWidgets('a coincident direction leaves $mode waiting for its end', (
      tester,
    ) async {
      final app = await mountEditor(tester, _source());
      app.setMode(mode);
      await tester.pumpAndSettle();
      for (final point in [a, b, const Vec2(750, 300)]) {
        await tester.tapAt(screenPoint(tester, app, point));
        await tester.pump();
      }
      expect(app.sheet.graphics, isEmpty);
      expect(app.undoHistory, isEmpty);
      await tester.tapAt(screenPoint(tester, app, c));
      await tester.pumpAndSettle();
      expect(app.sheet.graphics.single.geometry!.shape, mode.shape);
      expect(app.undoHistory, hasLength(1));
    });
  }

  for (final shape in [
    DrawingShape.spline,
    DrawingShape.polyline,
    DrawingShape.arc,
  ]) {
    testWidgets('F4 edits individual handles of $shape in sheet coordinates', (
      tester,
    ) async {
      final item = drawingFromPoints(
        'g',
        DrawingGeometry(shape, [a, b, c]),
      ).turned(30);
      final app = await mountEditor(tester, _source([item]));
      app.select({item.id});
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f4);
      await tester.pumpAndSettle();
      final open = find.byKey(const ValueKey('edit-drawing-points'));
      expect(open, findsOneWidget);
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      Future<void> change(String name, String value) async {
        final field = find.byKey(ValueKey(name));
        await tester.ensureVisible(field);
        await tester.enterText(field, value);
      }

      if (shape.isArc) {
        await change('arc-start', '45');
        await change('arc-end', '405');
        await tester.tap(find.text(l10n.save));
        await tester.pumpAndSettle();
        expect(app.undoHistory, isEmpty);
        await change('arc-end', '135');
      } else {
        await change('point-1-x', '597');
        await change('point-1-y', '322.5');
      }
      await tester.tap(find.text(l10n.save));
      await tester.pumpAndSettle();
      final result = app.sheet.graphics.single;
      final points = result.geometry!.points.map(result.toSheet).toList();
      final original = item.geometry!.points.map(item.toSheet).toList();
      expect(points.first.distanceTo(original.first), lessThan(1e-7));
      if (shape.isArc) {
        expect(
          (points[1] - points.first).distanceTo(const Vec2(220, 0).rotated(45)),
          lessThan(1e-7),
        );
        final end = points.last - points.first;
        expect(
          end.distanceTo(Vec2(end.length, 0).rotated(135)),
          lessThan(1e-7),
        );
      } else {
        expect(points[1].distanceTo(const Vec2(597, 322.5)), lessThan(1e-7));
        expect(points.last.distanceTo(original.last), lessThan(1e-7));
      }
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(jsonEncode(app.sheet.graphics.single), jsonEncode(item));
    });
  }

  testWidgets('a semantic grip action edits that point without a pointer', (
    tester,
  ) async {
    final item = drawingFromPoints(
      'g',
      DrawingGeometry(DrawingShape.spline, [a, b, c]),
    );
    final app = await mountEditor(tester, _source([item]));
    app.select({item.id});
    await tester.pumpAndSettle();
    final tree = tester.getSemantics(find.byType(SchematicCanvas));
    final handles = tree.toStringDeep();
    expect(handles, contains(RegExp(r'(grip|úchyt)', caseSensitive: false)));
    tester.semantics.tap(
      find.semantics.byLabel(RegExp(r'(grip|úchyt).*2', caseSensitive: false)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('point-1-x')), '615');
    await tester.tap(find.text(l10n.save));
    await tester.pumpAndSettle();
    final result = app.sheet.graphics.single;
    expect(result.toSheet(result.geometry!.points[1]).x, closeTo(615, 1e-7));
    expect(app.undoHistory, hasLength(1));
  });

  for (final (shape, axis) in [
    (DrawingShape.horizontalDimension, 'y'),
    (DrawingShape.verticalDimension, 'x'),
    (DrawingShape.alignedDimension, 'y'),
  ]) {
    testWidgets(
      'F4 and Tab adjust the $shape line without moving its endpoints',
      (tester) async {
        final item = drawingFromPoints(
          'measure',
          DrawingGeometry(shape, const [
            Vec2(291, 257),
            Vec2(481, 321),
            Vec2(572, 358),
          ], unit: 'mm'),
        );
        final app = await mountEditor(tester, _source([item]));
        app.select({item.id});
        await tester.pumpAndSettle();
        Future<void> key(LogicalKeyboardKey k) async {
          await tester.sendKeyEvent(k);
          await tester.pumpAndSettle();
        }

        Future<void> tabTo(Finder target) async {
          expect(target, findsOneWidget);
          final node = target.evaluate().single;
          for (var i = 0; i < 100; i++) {
            final focus =
                FocusManager.instance.primaryFocus?.context as Element?;
            if (focus == node) return;
            var found = false;
            focus?.visitAncestorElements((e) {
              found = e == node;
              return !found;
            });
            if (found) return;
            await key(LogicalKeyboardKey.tab);
          }
          fail('Could not tab to $target');
        }

        await key(LogicalKeyboardKey.f4);
        await tabTo(
          find.widgetWithText(OutlinedButton, l10n.editDimensionLine),
        );
        await key(LogicalKeyboardKey.enter);
        await tabTo(find.byKey(ValueKey('point-2-$axis')));
        tester.testTextInput.updateEditingValue(
          const TextEditingValue(
            text: '429',
            selection: TextSelection.collapsed(offset: 3),
          ),
        );
        await tester.pump();
        await tabTo(find.widgetWithText(FilledButton, l10n.save));
        await key(LogicalKeyboardKey.enter);
        final result = app.sheet.graphics.single;
        final line = result.geometry!.dimensionLine;
        if (shape == DrawingShape.alignedDimension) {
          final start = result.toSheet(line.start);
          final end = result.toSheet(line.end);
          final old = item.geometry!.dimensionLine;
          final middle = item.toSheet((old.start + old.end) / 2);
          final expected = Vec2(middle.x, 429) - start;
          final along = end - start;
          expect(along.x * expected.y - along.y * expected.x, closeTo(0, 1e-8));
        } else {
          for (final p in [line.start, line.end]) {
            final at = result.toSheet(p);
            expect(axis == 'x' ? at.x : at.y, 429);
          }
        }
        for (final i in [0, 1]) {
          expect(
            result.toSheet(result.geometry!.points[i]),
            item.toSheet(item.geometry!.points[i]),
          );
        }
        expect(app.undoHistory, hasLength(1));
        app.undo();
        expect(app.sheet.graphics.single.toJson(), item.toJson());
        app.redo();
        expect(app.sheet.graphics.single.toJson(), result.toJson());
      },
    );
  }

  testWidgets('the shape menu and properties keep a dimension editable', (
    tester,
  ) async {
    final app = await mountEditor(tester, _source());
    app.setMode(CanvasMode.drawLine);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shape-tools')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(
        CheckedPopupMenuItem<CanvasMode>,
        l10n.drawHorizontalDimension,
      ),
    );
    await tester.pumpAndSettle();
    expect(app.mode, CanvasMode.drawHorizontalDimension);
    for (final p in [a, b, c]) {
      await tester.tapAt(screenPoint(tester, app, p));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    Future<void> enter(String label, String value) async {
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == label,
      );
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
    }

    await enter(l10n.dimensionScale, '0.5');
    await enter(l10n.unit, 'cm');
    await enter(l10n.graphicFontSize, '16');
    await enter(l10n.graphicOpacity, '0.8');
    final button = find.text(l10n.applyProperties);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(app.undoHistory, hasLength(2));
    final result = app.sheet.graphics.single;
    expect(
      result.dimensionLabel(app.project.documentLanguage)!.text,
      localDecimal('110.0 cm', app.project.documentLanguage),
    );
    expect(result.dimensionLabel(app.project.documentLanguage)!.fontSize, 16);
    expect(result.dimensionLabel(app.project.documentLanguage)!.opacity, .8);
    app.undo();
    expect(
      app.sheet.graphics.single
          .dimensionLabel(app.project.documentLanguage)!
          .text,
      endsWith(' mm'),
    );
  });

  testWidgets(
    'a polygon finishes on Enter and a cancelled spline has no history',
    (tester) async {
      final app = await mountEditor(tester, _source());
      final original = jsonEncode(app.sheet);
      Future<void> point(Vec2 p) async {
        await tester.tapAt(screenPoint(tester, app, p));
        await tester.pump();
      }

      app.setMode(CanvasMode.drawPolygon);
      await tester.pumpAndSettle();
      for (final p in [a, b, c]) {
        await point(p);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await point(d);
      expect(jsonEncode(app.sheet), original);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final polygon = app.sheet.graphics.single;
      expect(polygon.path.last.verb, PathVerb.close);
      expect(polygon.geometry!.points.map(polygon.toSheet), [a, b, d]);
      expect(app.undoHistory, hasLength(1));
      app.setMode(CanvasMode.drawSpline);
      await tester.pumpAndSettle();
      for (final p in [a, b, c]) {
        await point(p);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(app.sheet.graphics.single.id, polygon.id);
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(jsonEncode(app.sheet), original);
    },
  );

  testWidgets(
    'three clicks create dimensions and sectors without rerouting a wire',
    (tester) async {
      final app = await mountEditor(tester, _source());
      final before = jsonEncode(app.sheet.wires);
      final routing = SheetRouting(app.sheet).route(app.sheet.wires.single);
      for (final mode in [
        CanvasMode.drawSector,
        CanvasMode.drawHorizontalDimension,
        CanvasMode.drawVerticalDimension,
        CanvasMode.drawAlignedDimension,
      ]) {
        app.setMode(mode);
        await tester.pumpAndSettle();
        final count = app.undoHistory.length;
        for (final p in [
          const Vec2(900, 600),
          const Vec2(1300, 900),
          const Vec2(1100, 500),
        ]) {
          await tester.tapAt(screenPoint(tester, app, p));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(app.undoHistory, hasLength(count + 1));
        final item = app.sheet.graphics.last;
        expect(item.geometry!.shape, mode.shape);
        if (mode == CanvasMode.drawSector) {
          expect(item.path.last.verb, PathVerb.close);
        } else {
          expect(
            item.dimensionLabel(app.project.documentLanguage)!.text,
            endsWith(' mm'),
          );
        }
        expect(jsonEncode(app.sheet.wires), before);
        expect(
          SheetRouting(app.sheet).route(app.sheet.wires.single).points,
          routing.points,
        );
      }
    },
  );

  testWidgets(
    'a grip resizes only in preview until release and Escape discards it',
    (tester) async {
      final item = drawingFromPoints(
        'frame',
        DrawingGeometry(DrawingShape.rectangle, [a, c]),
      );
      final app = await mountEditor(tester, _source([item]));
      app.select({item.id});
      await tester.pumpAndSettle();
      final before = jsonEncode(app.sheet);
      final original = app.viewport.selectionBounds(item.id)!;
      for (final cancel in [true, false]) {
        final gesture = await tester.startGesture(screenPoint(tester, app, c));
        await gesture.moveTo(screenPoint(tester, app, const Vec2(750, 570)));
        await tester.pump();
        expect(jsonEncode(app.sheet), before);
        expect(
          app.viewport.selectionBounds(item.id)!.right,
          closeTo(original.right + 100, .01),
        );
        expect(app.viewport.hitIds(const Vec2(750, 500)), contains(item.id));
        if (cancel) await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await gesture.up();
        await tester.pumpAndSettle();
        if (cancel) {
          expect(app.undoHistory, isEmpty);
          expect(app.viewport.selectionBounds(item.id), original);
        }
      }
      expect(app.undoHistory, hasLength(1));
      expect(app.sheet.graphics.single.width, 350);
      expect(app.sheet.graphics.single.height, 270);
      app.undo();
      expect(jsonEncode(app.sheet), before);
      app.redo();
      expect(app.sheet.graphics.single.width, 350);
    },
  );

  test(
    'an open curve has no closing stroke and its closed counterpart does',
    () {
      for (final shape in [DrawingShape.spline, DrawingShape.closedSpline]) {
        final curve = drawingFromPoints(
          'curve',
          DrawingGeometry(shape, [a, b, c, d]),
        );
        final visual = DrawingVisual(curve);
        addTearDown(visual.dispose);
        final box = pathBounds(curve.path);
        expect(
          visual.inkBounds.left,
          closeTo(curve.position.x + box.min.x - (shape.isClosed ? .5 : 0), .1),
        );
        expect(
          visual.inkBounds.bottom,
          closeTo(curve.position.y + box.max.y + .5, .2),
        );
        expect(visual.hitTest(const Offset(400, 300), .1), isTrue);
        expect(visual.hitTest(const Offset(540, 405), 0), isFalse);
        final boundary = drawingFromPoints(
          'boundary',
          DrawingGeometry(DrawingShape.closedSpline, [a, b, c, d]),
        );
        final controls = boundary.path[4].points;
        final mid =
            (d +
                a +
                (boundary.toSheet(controls[0]) +
                        boundary.toSheet(controls[1])) *
                    3) /
            8;
        expect(visual.hitTest(Offset(mid.x, mid.y), .1), shape.isClosed);
        final filled = DrawingVisual(curve.copyWith(fill: '#FFEEDD'));
        addTearDown(filled.dispose);
        expect(filled.hitTest(const Offset(540, 405), 0), isTrue);
      }
    },
  );

  test('reflection keeps an editable arc and reverses the sweep', () {
    final arc = drawingFromPoints(
      'curve',
      DrawingGeometry(DrawingShape.arc, [a, b, d]),
    );
    final base = _source([arc]);
    final paste = prepare(capture(base, {'curve'}), base);
    final reflected = paste.transformed(const SymbolTransform(mirrored: true));
    final result = reflected.preview.pages.single.graphics.single;
    expect(result.geometry!.clockwise, isTrue);
    expect(result.width, closeTo(arc.width, 1e-6));
    expect(result.height, closeTo(arc.height, 1e-6));
  });

  test('scaled dimension text reaches both SVG and searchable PDF', () async {
    final dimension = drawingFromPoints(
      'dim',
      DrawingGeometry(
        DrawingShape.horizontalDimension,
        [a, b, c],
        unit: 'cm',
        scale: .2,
      ),
    );
    final document = _source([dimension]);
    final export = ProjectExportService();
    final previous = Languages.current;
    addTearDown(() => Languages.current = previous);
    for (final (language, caption) in [('en', '44.0 cm'), ('cs', '44,0 cm')]) {
      Languages.current = language == 'en' ? 'cs' : 'en';
      final translated = document.copyWith(documentLanguage: language);
      expect(
        svgWithJoinedSpans(export.svg(translated)),
        contains('>$caption</text>'),
      );
      final bytes = await export.pdf(translated);
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        expect(await pdfText(bytes, python), contains(caption));
      }
    }
  });
  test('arrowheads remain selectable and solid in a dashed SVG stroke', () {
    final item = drawingFromPoints(
      'arrow',
      DrawingGeometry(DrawingShape.line, [a, b], endArrow: DrawingArrow.filled),
    ).copyWith(strokeWidth: 3, dash: [8, 4], stroke: '#ABC123');
    final visual = DrawingVisual(item);
    addTearDown(visual.dispose);
    expect(visual.inkBounds.bottom, 308);
    expect(visual.hitTest(const Offset(598, 306), 0), isTrue);
    final svg = ProjectExportService().svg(_source([item]));
    expect(svg, contains('fill="#ABC123"'));
    expect(svg, contains('stroke-dasharray="8 4"'));
  });
}
