// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/editor/schematic_selection.dart';

DrawingVisual _stroke(
  List<Vec2> points, {
  StrokeCap cap = StrokeCap.butt,
  StrokeJoin join = StrokeJoin.miter,
  bool cubic = false,
}) {
  final visual = DrawingVisual(
    DrawingElement(
      id: 'stroke',
      kind: DrawingKind.path,
      position: Vec2.zero,
      width: 180,
      height: 150,
      stroke: '#000000',
      strokeWidth: 20,
      lineCap: cap.index,
      lineJoin: join.index,
      path: [
        PathSegment(verb: PathVerb.moveTo, points: [points.first]),
        if (cubic)
          PathSegment(verb: PathVerb.cubicTo, points: points.sublist(1))
        else
          for (final point in points.skip(1))
            PathSegment(verb: PathVerb.lineTo, points: [point]),
      ],
    ),
  );
  addTearDown(visual.dispose);
  return visual;
}

Future<void> _checkPixel(DrawingVisual v, Offset point, bool expected) async {
  final recorder = PictureRecorder();
  const white = Color(0xffffffff);
  final canvas =
      Canvas(recorder)
        ..drawColor(white, BlendMode.src)
        ..scale(8);
  v.paint(canvas, ink: const Color(0xff000000), paper: white, displayScale: 8);
  final picture = recorder.endRecording();
  final image = await picture.toImage(1440, 1200);
  final bytes = (await image.toByteData())!;
  final index =
      4 * ((point.dy * 8).floor() * image.width + (point.dx * 8).floor());
  image.dispose();
  picture.dispose();
  expect(bytes.getUint8(index) < 128, expected, reason: 'raster at $point');
  expect(v.hitTest(point, 0), expected);
  final selection = SelectionIndex()..addGraphic(v);
  const delta = Offset(.15, .15);
  expect(selection.window(point + delta, point - delta).isNotEmpty, expected);
}

class _CountedVisual extends DrawingVisual {
  _CountedVisual(super.element);
  int measurements = 0;
  @override
  Rect get inkBounds {
    measurements++;
    return super.inkBounds;
  }
}

void main() {
  test('an enclosing window measures the stroke only at its boundary', () {
    final v = _CountedVisual(
      _stroke([const Vec2(61, 70), const Vec2(137, 70)]).element,
    );
    addTearDown(v.dispose);
    final index = SelectionIndex()..addGraphic(v);
    expect(index.window(Offset.zero, const Offset(200, 201)), {'stroke'});
    expect(v.measurements, 0);
    expect(index.window(const Offset(61, 60), const Offset(137, 80)), {
      'stroke',
    });
    expect(
      index.window(const Offset(61, 60.01), const Offset(137, 80)),
      isEmpty,
    );
    expect(v.measurements, 2);
  });

  for (final cap in StrokeCap.values) {
    test(
      'a zero length $cap stroke agrees with its pixels and bounds',
      () async {
        const p = Vec2(100, 100);
        final v = _stroke([p, p], cap: cap);
        await _checkPixel(v, const Offset(105, 100), cap != StrokeCap.butt);
        await _checkPixel(v, const Offset(108, 108), cap == StrokeCap.square);
        final index = SelectionIndex()..addGraphic(v);
        expect(
          index.window(const Offset(90, 90), const Offset(110, 110)).isNotEmpty,
          cap != StrokeCap.butt,
        );
        expect(
          index.window(const Offset(91, 90), const Offset(110, 110)),
          isEmpty,
        );
      },
    );
  }

  test('the tangent at a tight cubic start defines its flat cap', () async {
    final v = _stroke([
      const Vec2(50, 100),
      const Vec2(50, 102),
      const Vec2(140, 50),
      const Vec2(150, 100),
    ], cubic: true);
    const sample = Offset(44.0625, 101.0625);
    await _checkPixel(v, sample, true);
    await _checkPixel(v, const Offset(54.0625, 96.0625), false);
    expect(v.inkBounds.contains(sample), isTrue);
  });

  test('a short round join paints only its outer sector', () async {
    final v = _stroke([
      const Vec2(98, 100),
      const Vec2(100, 100),
      const Vec2(102, 99),
    ], join: StrokeJoin.round);
    await _checkPixel(v, const Offset(92, 100), false);
    await _checkPixel(v, const Offset(102, 109), true);
    final index = SelectionIndex()..addGraphic(v);
    expect(index.window(const Offset(95, 89), const Offset(108, 111)), {
      'stroke',
    });
  });

  test('mouse tolerance starts at the painted cap and join', () {
    const line = [Vec2(40, 100), Vec2(100, 100)];
    expect(_stroke(line).hitTest(const Offset(106, 100), 5), isFalse);
    final square = _stroke(line, cap: StrokeCap.square);
    expect(square.hitTest(const Offset(114, 109), 5), isTrue);
    expect(square.hitTest(const Offset(114, 114), 5), isFalse);
    final corner = _stroke([...line, const Vec2(100, 40)]);
    expect(corner.hitTest(const Offset(113, 114), 5), isTrue);
    expect(corner.hitTest(const Offset(113.01, 114), 5), isFalse);
  });
}
