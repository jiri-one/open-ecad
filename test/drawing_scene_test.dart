// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/editor/drawing_scene.dart';
import 'package:open_ecad/editor/schematic_selection.dart';

void main() {
  test('changing the document language refreshes retained dimensions', () {
    final scene = DrawingScene();
    addTearDown(scene.dispose);
    final sheet = Sheet(
      id: 's',
      name: 'S',
      number: '1',
      graphics: [
        drawingFromPoints(
          'dim',
          DrawingGeometry(DrawingShape.horizontalDimension, const [
            Vec2.zero,
            Vec2(25.5, 0),
            Vec2(0, 10),
          ]),
        ),
        drawingFromPoints(
          'edge',
          DrawingGeometry(DrawingShape.line, const [Vec2.zero, Vec2(25.5, 0)]),
        ),
      ],
    );
    scene.update(sheet, language: 'en');
    final dim = scene.graphics['dim'];
    final edge = scene.graphics['edge'];
    scene.update(sheet, language: 'en');
    expect(scene.graphics['dim'], same(dim));
    scene.update(sheet, language: 'cs');
    expect(scene.graphics['dim'], isNot(same(dim)));
    expect(scene.graphics['edge'], same(edge));
  });

  test(
    'movement keeps a graphic between lower and higher fills and clears cancelled previews',
    () async {
      final scene = DrawingScene();
      final images = DrawingImageCache();
      addTearDown(scene.dispose);
      addTearDown(images.dispose);
      DrawingElement box(String id, double x, String color) =>
          drawingFromPoints(
            id,
            DrawingGeometry(DrawingShape.rectangle, [
              Vec2(x, 0),
              Vec2(x + 20, 20),
            ]),
          ).copyWith(fill: color, stroke: null);
      scene.update(
        Sheet(
          id: 's',
          name: 'Sheet',
          number: '1',
          graphics: [
            box('bottom', 0, '#0000FF'),
            box('moving', 60, '#FF0000'),
            box('top', 20, '#00FF00'),
          ],
        ),
      );
      Future<List<int>> pixels(
        Map<String, Vec2> positions, {
        DrawingVisual? turned,
      }) async {
        final recorder = PictureRecorder();
        scene.paint(
          Canvas(recorder),
          const Rect.fromLTWH(0, 0, 40, 20),
          ink: const Color(0xff000000),
          paper: const Color(0xffffffff),
          highContrast: false,
          scale: 1,
          images: images,
          positions: positions,
          turned: turned == null ? null : {'moving': turned},
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(40, 20);
        final bytes = (await image.toByteData())!;
        final values = [
          for (final x in [5, 15, 25]) bytes.getUint32(4 * (400 + x)) >> 8,
        ];
        image.dispose();
        picture.dispose();
        return values;
      }

      const original = [0x0000ff, 0x0000ff, 0x00ff00];
      expect(await pixels({}), original);
      expect(await pixels({'moving': const Vec2(10, 0)}), [
        0x0000ff,
        0xff0000,
        0x00ff00,
      ]);
      expect(await pixels({'moving': Vec2.zero}), [
        0xff0000,
        0xff0000,
        0x00ff00,
      ]);
      final turned = DrawingVisual(
        scene.graphics['moving']!.element.turned(90),
      );
      addTearDown(turned.dispose);
      const position = {'moving': Vec2(30, 0)};
      expect(await pixels(position, turned: turned), [
        0x0000ff,
        0xff0000,
        0x00ff00,
      ]);
      expect(await pixels(position), original);
      expect(await pixels({}), original);
    },
  );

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
