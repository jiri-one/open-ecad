// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-analysis/tests/it/model_crate/graphics.rs and
// crates/openecraft-core/src/grips/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  test('an arc needs two distinct rays even after moving a handle', () {
    const center = Vec2(12, 19), start = Vec2(16, 23);
    for (final shape in [DrawingShape.arc, DrawingShape.sector]) {
      expect(
        () => DrawingGeometry(shape, [center, start, const Vec2(20, 27)]),
        throwsA(isA<EcadException>()),
      );
      final half = drawingFromPoints(
        'arc',
        DrawingGeometry(shape, [center, start, const Vec2(8, 15)]),
      ).turned(53);
      final end = half.grips().last;
      final ray = half.geometry!.points;
      expect(
        half.pullGrip(end, half.toSheet(ray[1] * 2 - ray.first)),
        same(half),
      );
      expect(half.turned(413), same(half));
    }
  });

  const a = Vec2(12, 35), b = Vec2(52, 65), c = Vec2(70, 80);
  DrawingElement make(DrawingShape shape, [List<Vec2> points = const [a, b]]) =>
      drawingFromPoints('sample', DrawingGeometry(shape, points));
  void near(Vec2 actual, Vec2 expected) =>
      expect(actual.distanceTo(expected), lessThan(1e-8));
  Iterable<DrawingGrip> handles(DrawingElement e) => e.grips().skip(1);
  test('open and closed paths bound the cubic itself even after rotation', () {
    for (final closed in [false, true]) {
      final path = [
        PathSegment(verb: PathVerb.moveTo, points: [const Vec2(4, 5)]),
        PathSegment(
          verb: PathVerb.cubicTo,
          points: [const Vec2(4, 85), const Vec2(64, 85), const Vec2(64, 5)],
        ),
        if (closed) PathSegment(verb: PathVerb.close),
      ];
      expect(pathBounds(path), (
        min: const Vec2(4, 5),
        max: const Vec2(64, 65),
      ));
      expect(pathBounds(path, rotation: 90), (
        min: const Vec2(-65, 4),
        max: const Vec2(-5, 64),
      ));
    }
  });
  test('path bounds include interior minima and maxima on the same axis', () {
    final path = [
      PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
      PathSegment(
        verb: PathVerb.cubicTo,
        points: [const Vec2(5, -40), const Vec2(10, 40), const Vec2(15, 0)],
      ),
    ];
    expect(pathBounds(path).min.y, closeTo(-11.547005, 1e-6));
    expect(pathBounds(path).max.y, closeTo(11.547005, 1e-6));
  });
  test(
    'every shape keeps editable anchors and styling after serialization',
    () {
      for (final kind in DrawingShape.values) {
        final item = make(
          kind,
          [a, b, c].take(kind.minimumPoints).toList(),
        ).copyWith(dash: [3, 2], rotation: 72);
        requireValidDrawingElement(item);
        final encoded = jsonEncode(item);
        final read = DrawingElement.fromJson(jsonDecode(encoded));
        expect(jsonEncode(read), encoded, reason: kind.name);
        expect(jsonEncode(read.path), jsonEncode(item.path));
        expect(encoded, isNot(contains('"path":')));
      }
    },
  );
  test('invalid geometry cannot bypass path checks', () {
    for (final geometry in [
      {
        'shape': 'arc',
        'points': [a.toJson(), b.toJson()],
      },
      {
        'shape': 'polygon',
        'points': [a.toJson()],
      },
      {
        'shape': 'line',
        'points': [a.toJson(), b.toJson()],
        'scale': 0,
      },
    ]) {
      expect(
        () => DrawingElement.fromJson({
          ...make(DrawingShape.line).toJson(),
          'geometry': geometry,
        }),
        throwsA(isA<EcadException>()),
      );
    }
  });
  test('circle changes radius without moving the centre', () {
    final circle = make(DrawingShape.circle);
    near(circle.position, const Vec2(-38, -15));
    expect(circle.width, 100);
    expect(handles(circle), hasLength(4));
    final changed = circle.pullGrip(handles(circle).last, const Vec2(12, 16));
    near(changed.toSheet(changed.geometry!.points.first), a);
    expect(changed.width, 38);
  });
  test('arc and sector run counterclockwise and share radial end grips', () {
    for (final shape in [DrawingShape.arc, DrawingShape.sector]) {
      final arc = make(shape, [a, const Vec2(32, 35), const Vec2(12, 5)]);
      expect(arc.width, closeTo(20, 1e-8));
      expect(arc.height, closeTo(20, 1e-8));
      expect(handles(arc), hasLength(2));
      near(handles(arc).last.position, const Vec2(12, 15));
      final changed = arc.pullGrip(handles(arc).last, const Vec2(-14, 35));
      near(handles(changed).last.position, const Vec2(-8, 35));
      expect(changed.width, closeTo(40, 1e-8));
      expect(
        changed.path.last.verb == PathVerb.close,
        shape == DrawingShape.sector,
      );
    }
  });
  test(
    'splines pass through all grips and close smoothly without a loop at duplicates',
    () {
      for (final shape in [DrawingShape.spline, DrawingShape.closedSpline]) {
        const points = [a, b, b, c];
        final spline = make(shape, points);
        expect(handles(spline), hasLength(4));
        for (final (i, p) in points.indexed) {
          near(spline.toSheet(spline.path[i].points.last), p);
        }
        expect(spline.path[2].verb, PathVerb.lineTo);
        if (shape.isClosed) {
          final first = spline.path[1].points.first,
              last = spline.path[4].points[1];
          near((first + last) / 2, spline.path.first.points.first);
          expect(spline.path.last.verb, PathVerb.close);
        } else {
          expect(spline.path.last.verb, PathVerb.cubicTo);
        }
      }
    },
  );
  test(
    'dimension grips update projection, scale, unit and optional caption',
    () {
      for (final entry
          in {
            DrawingShape.horizontalDimension: '80.00 mm',
            DrawingShape.verticalDimension: '60.00 mm',
            DrawingShape.alignedDimension: '100.00 mm',
          }.entries) {
        final dim = drawingFromPoints(
          'measure',
          DrawingGeometry(
            entry.key,
            [a, b, c],
            unit: 'mm',
            scale: 2,
            precision: 2,
          ),
        );
        expect(dim.dimensionLabel('en')!.text, entry.value);
        expect(
          dim.presentation('cs').decorations.single.text,
          entry.value.replaceFirst('.', ','),
        );
        expect(handles(dim), hasLength(3));
        final moved = dim.pullGrip(handles(dim).last, const Vec2(4, 7));
        expect(moved.dimensionLabel('en')!.text, entry.value);
        expect(
          moved.dimensionLabel('en')!.position,
          isNot(dim.dimensionLabel('en')!.position),
        );
        expect(
          dim
              .copyWith(geometry: dim.geometry!.copyWith(label: 'Ø 9.5'))
              .dimensionLabel('cs')!
              .text,
          'Ø 9.5',
        );
      }
    },
  );
  test('side and corner grips keep opposite edges fixed in a turned frame', () {
    final rectangle = make(DrawingShape.rectangle).turned(37);
    expect(handles(rectangle), hasLength(8));
    near(rectangle.toSheet(const Vec2(20, 15)), (a + b) / 2);
    for (final grip in handles(rectangle)) {
      final fixed = handles(
        rectangle,
      ).singleWhere((g) => g.x == -grip.x && g.y == -grip.y);
      final next = rectangle.pullGrip(
        grip,
        grip.position + Vec2(grip.x * 8.0, grip.y * 5.0).rotated(37),
      );
      expect(next.width, closeTo(grip.x == 0 ? 40 : 48, 1e-8));
      expect(next.height, closeTo(grip.y == 0 ? 30 : 35, 1e-8));
      near(
        handles(
          next,
        ).singleWhere((g) => g.x == fixed.x && g.y == fixed.y).position,
        fixed.position,
      );
    }
  });
  test(
    'four image grips preserve the aspect ratio and turning preserves the centre',
    () {
      final image = DrawingElement(
        id: 'img',
        kind: DrawingKind.image,
        position: a,
        width: 40,
        height: 30,
      );
      expect(handles(image), hasLength(4));
      final changed = image.pullGrip(handles(image).last, c);
      expect(changed.width / changed.height, closeTo(4 / 3, 1e-8));
      final turned = image.pullGrip(image.grips().first, const Vec2(100, 50));
      expect(turned.rotation, 90);
      near(turned.toSheet(const Vec2(20, 15)), (a + b) / 2);
    },
  );
  test('heads trim the shaft and leave overlapping short arrows whole', () {
    DrawingElement shaft(double length) => drawingFromPoints(
      'line',
      DrawingGeometry(
        DrawingShape.line,
        [Vec2.zero, Vec2(length, 0)],
        startArrow: DrawingArrow.filled,
        endArrow: DrawingArrow.outline,
      ),
    );
    final long = DrawingElement.fromJson(jsonDecode(jsonEncode(shaft(80))));
    final result = long.presentation('en');
    expect(result.decorations, hasLength(2));
    expect(result.decorations.first.fill, long.stroke);
    expect(result.decorations.last.fill, isNull);
    near(result.body.path.first.points.single, const Vec2(8, 0));
    near(result.body.path.last.points.single, const Vec2(72, 0));
    final short = shaft(12);
    expect(short.presentation('en').body.path, same(short.path));
    expect(short.presentation('en').decorations, hasLength(2));
    expect(shaft(0).presentation('en').decorations, isEmpty);
    final wide = const DrawingLayer(
      id: 'pen',
      name: 'Pen',
      lineWidth: 2,
    ).resolve(long);
    near(
      wide.presentation('en').body.path.first.points.single,
      const Vec2(16, 0),
    );
    expect(
      () => DrawingGeometry(DrawingShape.sector, [
        a,
        b,
        c,
      ], endArrow: DrawingArrow.filled),
      throwsA(isA<EcadException>()),
    );
  });
  test('the trimmed dashed arc meets the solid head on its curve', () {
    final arc = drawingFromPoints(
      'arc',
      DrawingGeometry(DrawingShape.arc, [
        a,
        const Vec2(62, 35),
        const Vec2(12, -15),
      ], endArrow: DrawingArrow.filled),
    ).copyWith(dash: [3, 2]);
    final result = arc.presentation('en');
    final head = result.decorations.single;
    final tip = head.path[1].points.single;
    final base = (head.path[0].points.single + head.path[2].points.single) / 2;
    near(head.toSheet(tip), const Vec2(12, -15));
    near(result.body.path.last.points.last, base);
    expect(base.distanceTo(tip), closeTo(8, 1e-6));
    expect(head.toSheet(base).distanceTo(a), closeTo(50, .02));
    expect(result.body.path.last.verb, PathVerb.cubicTo);
    expect(result.body.dash, [3, 2]);
    expect(head.dash, isEmpty);
  });
}
