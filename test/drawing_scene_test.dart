// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/editor/drawing_scene.dart';
import 'package:open_ecad/editor/schematic_selection.dart';

void main() {
  test(
    'visuals and spatial hits track moves, removals, ordering and layer changes',
    () {
      final scene = DrawingScene();
      addTearDown(scene.dispose);
      final box = drawingFromPoints(
        'box',
        DrawingGeometry(DrawingShape.rectangle, const [
          Vec2(10, 10),
          Vec2(50, 50),
        ]),
      ).copyWith(fill: '#445566');
      final second = box.copyWith(id: 'other', layerId: 'notes');
      final sheet = Sheet(
        id: 's',
        name: 'Drawing',
        number: '1',
        graphics: [box, second],
        drawingLayers: const [
          DrawingLayer(id: 'notes', name: 'Notes', colour: '#114422'),
        ],
      );
      scene.update(sheet);
      List<String> hits() =>
          SelectionIndex(
            graphics: scene.selection,
          ).hits(const Offset(20, 20), 0).map((t) => t.id).toList();
      expect(hits(), ['other', 'box']);
      final retained = scene.graphics['other']!;
      final previous = scene.selection['other'];
      final moved = box.copyWith(position: const Vec2(400, 200));
      scene.update(sheet.copyWith(graphics: [moved, second]));
      expect(scene.graphics['other'], same(retained));
      expect(scene.selection['other'], same(previous));
      expect(hits(), ['other']);
      expect(scene.query(const Rect.fromLTWH(400, 200, 40, 40)), {'box'});
      scene.update(
        sheet.copyWith(
          graphics: [second],
          drawingLayers: const [
            DrawingLayer(
              id: 'notes',
              name: 'Notes',
              locked: true,
              colour: '#CC4444',
            ),
          ],
        ),
      );
      expect(scene.graphics['other']!.element.stroke, '#CC4444');
      expect(scene.query(const Rect.fromLTWH(400, 200, 40, 40)), isEmpty);
      expect(hits(), isEmpty);
      scene.update(
        sheet.copyWith(
          drawingLayers: const [
            DrawingLayer(id: 'notes', name: 'Notes', visible: false),
          ],
        ),
      );
      expect(scene.graphics.keys, ['box']);
      expect(hits(), ['box']);
      final third = box.copyWith(id: 'third');
      scene.update(sheet.copyWith(graphics: [box, third]));
      expect(hits(), ['third', 'box']);
      scene.update(sheet.copyWith(graphics: [third, box]));
      expect(hits(), ['box', 'third']);
    },
  );

  test(
    'the spatial index covers rotated joins, arrows and text without clipping the ink',
    () {
      for (final shape in [
        DrawingShape.spline,
        DrawingShape.polyline,
        DrawingShape.alignedDimension,
      ]) {
        for (final angle in [0.0, 45.0, 110.0, 270.0]) {
          final visual = DrawingVisual(
            drawingFromPoints(
              'v',
              DrawingGeometry(
                shape,
                const [Vec2(-85, 51), Vec2(60, 4), Vec2(21, 62)],
                endArrow:
                    shape.acceptsArrows
                        ? DrawingArrow.filled
                        : DrawingArrow.none,
              ),
            ).copyWith(strokeWidth: 12).turned(angle),
          );
          addTearDown(visual.dispose);
          expect(
            visual.searchBounds.contains(visual.inkBounds.topLeft),
            isTrue,
          );
          expect(
            visual.searchBounds.contains(visual.inkBounds.bottomRight),
            isTrue,
          );
        }
      }
    },
  );
}
