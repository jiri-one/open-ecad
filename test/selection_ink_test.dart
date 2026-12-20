// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/editor/schematic_selection.dart';

void main() {
  SelectionIndex drawing(
    List<Vec2> points, {
    StrokeCap cap = StrokeCap.butt,
    bool filled = false,
    double rotation = 0,
    bool stroked = true,
  }) {
    final visual = DrawingVisual(
      DrawingElement(
        id: 'ink',
        position: Vec2.zero,
        kind: DrawingKind.path,
        width: 80,
        height: 80,
        stroke: stroked ? '#456789' : null,
        strokeWidth: 20,
        lineCap: cap.index,
        fill: filled ? '#765432' : null,
        rotation: rotation,
        path: [
          PathSegment(verb: PathVerb.moveTo, points: [points.first]),
          for (final v in points.skip(1))
            PathSegment(verb: PathVerb.lineTo, points: [v]),
        ],
      ),
    );
    addTearDown(visual.dispose);
    return SelectionIndex()..addGraphic(visual);
  }

  test('a filled subpath closes for crossing without adding a stroke', () {
    const triangle = [Vec2.zero, Vec2(80, 0), Vec2(80, 80)];
    final ink = drawing(triangle, filled: true, stroked: false);
    expect(ink.window(const Offset(43, 50), const Offset(24, 41)), {'ink'});
    expect(ink.window(const Offset(40, 50), const Offset(24, 41)), isEmpty);
    expect(
      drawing(triangle).window(const Offset(43, 50), const Offset(24, 41)),
      isEmpty,
    );
  });

  test('diagonal strokes measure the distance normal to their axis', () {
    final diagonal = drawing([Vec2.zero, const Vec2(80, 80)]);
    expect(
      diagonal.window(const Offset(40, 70), const Offset(36, 55)),
      isEmpty,
    );
    expect(diagonal.window(const Offset(40, 70), const Offset(36, 54)), {
      'ink',
    });
    expect(
      diagonal.window(const Offset(-7.08, -7.08), const Offset(87.08, 87.08)),
      {'ink'},
    );
    expect(
      diagonal.window(const Offset(-7.07, -7.08), const Offset(87.08, 87.08)),
      isEmpty,
    );
  });
  test(
    'containment respects a rotated flat cap and the full round or square cap',
    () {
      const line = [Vec2.zero, Vec2(80, 0)];
      final vertical = drawing(line, rotation: 90);
      expect(vertical.window(const Offset(-10, 0), const Offset(10, 80)), {
        'ink',
      });
      expect(
        vertical.window(const Offset(1, 81), const Offset(-1, 80.01)),
        isEmpty,
      );
      for (final cap in [StrokeCap.round, StrokeCap.square]) {
        final index = drawing(line, cap: cap);
        expect(index.window(const Offset(-10, -10), const Offset(90, 10)), {
          'ink',
        });
        expect(
          index.window(const Offset(-10, -10), const Offset(89.99, 10)),
          isEmpty,
        );
        expect(
          index.window(const Offset(90, 10), const Offset(89, 9)),
          cap == StrokeCap.square ? {'ink'} : isEmpty,
        );
        expect(index.window(const Offset(91, 1), const Offset(90, 0)), {'ink'});
      }
    },
  );
}
