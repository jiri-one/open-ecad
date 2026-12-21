// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-analysis/tests/it/model_crate/graphics.rs and
// crates/openecraft-canvas/src/editor/tests.rs. See THIRD_PARTY_NOTICES.md.
// openecraft/src/app/drawing_ui/steps/tests.rs.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:open_ecad/app/theme.dart';
import 'mounting_report_integration_test.dart' show denseTerminals;
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/widgets/drawing_layers_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'clipboard_service_test.dart' show capture, prepare;
import 'localization_test.dart' show pdfText;
import 'mirror_test.dart' show mountEditor, screenPoint;

DrawingElement caption(String id, String text, String layer, double y) =>
    DrawingElement(
      id: id,
      kind: DrawingKind.text,
      position: Vec2(220, y),
      width: 180,
      height: 44,
      text: text,
      rotation: 10,
      layerId: layer,
    );

EcadProject page() => EcadProject(
  id: 'p',
  name: 'Drawing',
  pages: [
    Sheet(
      id: 's',
      name: 'Sheet',
      number: '1',
      showFrame: false,
      drawingLayers: const [
        DrawingLayer(
          id: 'locked',
          name: 'Notes',
          locked: true,
          colour: '#338855',
          bold: true,
        ),
        DrawingLayer(id: 'hidden', name: 'Helpers', visible: false),
        DrawingLayer(id: 'screen', name: 'Guides', printable: false),
      ],
      graphics: [
        caption('a', 'Přívod & vývod\nŘízení', 'locked', 150),
        caption('b', 'HIDDEN', 'hidden', 250),
        caption('c', 'SCREEN', 'screen', 350),
      ],
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'cabinet graphics use layer visibility and pens on screen and in print',
    (tester) async {
      final base = denseTerminals(1);
      const hidden = '#B94587', pen = '#2BDE54', raw = '#55A9BD';
      final box = drawingFromPoints(
        'box',
        DrawingGeometry(DrawingShape.rectangle, const [
          Vec2(60, 115),
          Vec2(125, 190),
        ]),
      );
      final project = base.copyWith(
        pages: [
          base.pages.single.copyWith(
            drawingLayers: const [
              DrawingLayer(id: 'off', name: 'Off', visible: false),
              DrawingLayer(id: 'on', name: 'Pen', colour: pen, lineWidth: 12),
            ],
            graphics: [
              box.copyWith(layerId: 'off', fill: hidden),
              box.copyWith(
                id: 'visible',
                layerId: 'on',
                stroke: raw,
                position: const Vec2(146, 115),
              ),
            ],
          ),
        ],
      );
      final app = await mountEditor(tester, project);
      await app.setAppearance(EcadAppearance.studio);
      await tester.pumpAndSettle();
      final view = find.byKey(const ValueKey('mounting-surface'));
      final size = tester.getSize(view);
      final painter = tester.widget<CustomPaint>(view).painter!;
      final colors = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        painter.paint(Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(
          size.width.ceil(),
          size.height.ceil(),
        );
        final bytes = (await image.toByteData())!;
        final values = {
          for (var i = 0; i < bytes.lengthInBytes; i += 4)
            bytes.getUint32(i) >> 8,
        };
        image.dispose();
        picture.dispose();
        return values;
      });
      final svg = ProjectExportService().svg(project);
      expect(svg, contains(pen));
      for (final absent in [hidden, raw]) {
        expect(svg, isNot(contains(absent)));
        expect(
          colors!.contains(int.parse(absent.substring(1), radix: 16)),
          isFalse,
        );
      }
      expect(colors!.contains(0x2bde54), isTrue);
    },
  );

  testWidgets(
    'locked and hidden graphics have no hit, bounding selection or clipboard access',
    (tester) async {
      final app = await mountEditor(tester, page());
      for (final y in [175.0, 275.0]) {
        final pt = Vec2(245, y);
        expect(app.viewport.hitIds(pt), isEmpty);
        await tester.tapAt(screenPoint(tester, app, pt));
        await tester.pump();
        expect(app.selectedIds, isEmpty);
      }
      expect(app.viewport.hitIds(const Vec2(245, 375)), ['c']);
      expect(app.viewport.selectionBounds('a'), isNull);
      final left = screenPoint(tester, app, const Vec2(140, 110));
      final right = screenPoint(tester, app, const Vec2(460, 470));
      for (final (start, end) in [(left, right), (right, left)]) {
        app.select({});
        await tester.pumpAndSettle();
        await tester.dragFrom(start, end - start);
        await tester.pumpAndSettle();
        expect(app.selectedIds, {'c'});
      }
      final locked = app.sheet.graphics.first;
      expect(app.updateGraphic(locked.copyWith(text: 'Changed')), isFalse);
      expect(app.sheet.graphics.first, same(locked));
      expect(app.undoHistory, isEmpty);

      app.select({'a', 'b'});
      expect(app.selectedIds, isEmpty);
      app.selectAll();
      expect(app.selectedIds, {'c'});
      expect(() => capture(app.project, {'a'}), throwsFormatException);
      final paste = prepare(capture(app.project, {'c'}), app.project);
      expect(paste.preview.pages.single.graphics.single.layerId, 'screen');
      app.deleteSelection();
      expect(app.sheet.graphics.map((g) => g.id), ['a', 'b']);
      app.undo();
      expect(app.sheet.graphics, hasLength(3));
    },
  );

  test(
    'layer colour, line breaks and rotated Czech text reach SVG and PDF',
    () async {
      final p = page(), exporter = ProjectExportService();
      final svg = exporter.svg(p);
      expect(svg, contains('Přívod &amp; vývod'));
      expect(svg, contains('Řízení'));
      expect(svg, contains('fill="#338855"'));
      expect(svg, contains('font-weight="600"'));
      expect(svg, contains('rotate(10'));
      expect(svg, isNot(contains('HIDDEN')));
      expect(svg, isNot(contains('SCREEN')));
      final pdf = await exporter.pdf(p);
      expect(pdf, isNotEmpty);
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        final content = await pdfText(pdf, python);
        expect(content, contains('Přívod & vývod'));
        expect(content, contains('Řízení'));
        expect(content, isNot(contains('HIDDEN')));
        expect(content, isNot(contains('SCREEN')));
      }
    },
  );

  testWidgets(
    'a locked layer must be unlocked before changing its pen or name',
    (tester) async {
      final app = await mountEditor(tester, page());
      showDrawingLayers(tester.element(find.byType(SchematicCanvas)), app);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.editDrawingLayer).first);
      await tester.pumpAndSettle();
      bool enabled(String label) =>
          tester
              .widget<TextField>(
                find.byWidgetPredicate(
                  (w) => w is TextField && w.decoration?.labelText == label,
                ),
              )
              .enabled !=
          false;
      expect(enabled(l10n.name), isFalse);
      expect(enabled(l10n.colour), isFalse);
      await tester.tap(find.text(l10n.layerLocked));
      await tester.pumpAndSettle();
      expect(enabled(l10n.name), isTrue);
      expect(enabled(l10n.colour), isTrue);
      await tester.tap(find.text(l10n.apply).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.apply));
      await tester.pumpAndSettle();
      expect(app.sheet.drawingLayer('locked')!.locked, isFalse);
      expect(app.undoHistory, hasLength(1));
      expect(app.viewport.hitIds(const Vec2(245, 175)), ['a']);
      app.undo();
      await tester.pumpAndSettle();
      expect(app.viewport.hitIds(const Vec2(245, 175)), isEmpty);
    },
  );

  for (final (language, document, prefix) in [
    ('en', 'cs', 'Vrstva'),
    ('cs', 'en', 'Layer'),
  ]) {
    testWidgets('new layer names use $document in the $language interface', (
      tester,
    ) async {
      final old = Languages.current;
      Languages.current = language;
      addTearDown(() => Languages.current = old);
      final base = page();
      final sheet = base.pages.single;
      final app = await mountEditor(
        tester,
        base.copyWith(
          documentLanguage: document,
          pages: [
            sheet.copyWith(
              drawingLayers: [
                ...sheet.drawingLayers,
                DrawingLayer(id: 'one', name: '${prefix.toLowerCase()} 1'),
              ],
            ),
          ],
        ),
      );
      showDrawingLayers(tester.element(find.byType(SchematicCanvas)), app);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.newDrawingLayer));
      await tester.pumpAndSettle();
      expect(find.text('$prefix 2'), findsOneWidget);
      await tester.tap(find.text(l10n.apply).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.apply));
      await tester.pumpAndSettle();
      expect(app.sheet.drawingLayers.last.name, '$prefix 2');
    });
  }

  testWidgets(
    'a new layer is active in one undo step and locking clears the selection',
    (tester) async {
      final app = await mountEditor(tester, page());
      showDrawingLayers(tester.element(find.byType(SchematicCanvas)), app);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.newDrawingLayer));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.apply).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.apply));
      await tester.pumpAndSettle();
      final layer = app.sheet.drawingLayers.last;
      expect(app.sheet.activeLayerId, layer.id);
      expect(app.undoHistory, hasLength(1));
      app.createGraphic(caption('new', 'Value', '', 480));
      expect(app.sheet.graphics.last.layerId, layer.id);
      expect(app.selectedIds, {'new'});
      final original = app.sheet;
      expect(
        app.applyDrawingLayers(original, [
          ...original.drawingLayers.take(3),
          DrawingLayer(id: layer.id, name: layer.name, locked: true),
        ], ''),
        isTrue,
      );
      expect(app.selectedIds, isEmpty);
      app.undo();
      expect(app.sheet.activeLayerId, layer.id);
      expect(
        app.applyDrawingLayers(
          app.sheet,
          app.sheet.drawingLayers.take(3).toList(),
          '',
        ),
        isTrue,
      );
      expect(app.sheet.graphics.last.layerId, '');
    },
  );

  test(
    'a stale inspector cannot overwrite an edit and saving unchanged writes nothing',
    () {
      final app = EditorController(
        initialProject: page(),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      final g = app.sheet.graphics.last;
      expect(app.updateGraphic(g.copyWith(), original: g), isTrue);
      expect(app.canUndo, isFalse);
      expect(app.updateGraphic(g.copyWith(text: 'B'), original: g), isTrue);
      expect(app.updateGraphic(g.copyWith(text: 'C'), original: g), isFalse);
      expect(app.sheet.graphics.last.text, 'B');
      expect(app.undoHistory, hasLength(1));
    },
  );
}
