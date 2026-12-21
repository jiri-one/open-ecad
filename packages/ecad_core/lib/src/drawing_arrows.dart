// SPDX-License-Identifier: GPL-3.0-or-later
part of 'graphics.dart';

enum DrawingArrow { none, open, outline, filled }

typedef DrawingPresentation =
    ({DrawingElement body, List<DrawingElement> decorations});

extension DrawingAppearance on DrawingElement {
  DrawingPresentation presentation(String language) {
    final g = geometry;
    if (g == null ||
        stroke == null ||
        g.startArrow == DrawingArrow.none && g.endArrow == DrawingArrow.none) {
      final label = dimensionLabel(language);
      return (body: this, decorations: label == null ? const [] : [label]);
    }
    final heads = <DrawingElement>[];
    final length = math.max(6.0, strokeWidth * 8);
    var bodyPath = path;
    var trimmed = true;
    for (final atStart in [true, false]) {
      final style = atStart ? g.startArrow : g.endArrow;
      if (style == DrawingArrow.none) continue;
      final source = atStart ? path : _reversePath(path);
      final tip = source.first.points.first;
      final cut = _headBase(source, length);
      if (cut == null) continue;
      final side = (cut.base - tip).rotated(90) / 3;
      final filled = style == DrawingArrow.filled;
      heads.add(
        copyWith(
          path: [
            _move(cut.base + side),
            _line(tip),
            _line(cut.base - side),
            if (style != DrawingArrow.open) _close,
          ],
          fill: filled ? stroke : null,
          stroke: filled ? null : stroke,
          dash: const [],
          lineJoin: 1,
          lineCap: 0,
        ),
      );
      if (!trimmed || style == DrawingArrow.open || fill != null) continue;
      final remaining =
          atStart || identical(bodyPath, path)
              ? cut
              : _headBase(_reversePath(bodyPath), length);
      // Overlapping heads must not reverse the shaft of a short line.
      if (remaining == null || remaining.rest.length < 2) {
        trimmed = false;
        bodyPath = path;
      } else {
        bodyPath = atStart ? remaining.rest : _reversePath(remaining.rest);
      }
    }
    return (
      body: identical(bodyPath, path) ? this : copyWith(path: bodyPath),
      decorations: heads,
    );
  }
}

List<PathSegment> _reversePath(List<PathSegment> segments) => [
  _move(segments.last.points.last),
  for (var i = segments.length - 1; i > 0; i--)
    if (segments[i].verb == PathVerb.cubicTo)
      _cubic(
        segments[i].points[1],
        segments[i].points.first,
        segments[i - 1].points.last,
      )
    else
      _line(segments[i - 1].points.last),
];

({Vec2 base, List<PathSegment> rest})? _headBase(
  List<PathSegment> path,
  double length,
) {
  final tip = path.first.points.first;
  Vec2? direction;
  for (var i = 1; i < path.length; i++) {
    final a = path[i - 1].points.last;
    final segment = path[i];
    final d = segment.points.last;
    final delta = d - tip;
    if (delta.length > 0) direction ??= delta / delta.length;
    if (delta.length < length) continue;
    Vec2 base;
    PathSegment tail;
    if (segment.verb == PathVerb.cubicTo) {
      final b = segment.points[0], c = segment.points[1];
      // Split the original cubic at the head base to keep the remaining curve exact.
      (Vec2, Vec2, Vec2) split(double t) {
        Vec2 mix(Vec2 p, Vec2 q) => p + (q - p) * t;
        final ab = mix(a, b), bc = mix(b, c), cd = mix(c, d);
        final abc = mix(ab, bc), bcd = mix(bc, cd);
        return (mix(abc, bcd), bcd, cd);
      }

      var lo = 0.0, hi = 1.0;
      for (var j = 0; j < 40; j++) {
        final t = (hi + lo) / 2;
        if (split(t).$1.distanceTo(tip) < length) {
          lo = t;
        } else {
          hi = t;
        }
      }
      final (point, p, q) = split(hi);
      base = point;
      tail = _cubic(p, q, d);
    } else {
      final axis = (d - a) / d.distanceTo(a);
      final offset = a - tip;
      final projection = offset.x * axis.x + offset.y * axis.y;
      final advance =
          math.sqrt(
            math.max(
              0,
              projection * projection + length * length - offset.lengthSquared,
            ),
          ) -
          projection;
      base = a + axis * advance;
      tail = _line(d);
    }
    return (
      base: base,
      rest: [
        _move(base),
        if (base.distanceTo(d) > 1e-8) tail,
        ...path.skip(i + 1),
      ],
    );
  }
  return direction == null
      ? null
      : (base: tip + direction * length, rest: const []);
}
