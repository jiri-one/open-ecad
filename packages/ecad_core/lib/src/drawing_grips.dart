// SPDX-License-Identifier: GPL-3.0-or-later
part of 'graphics.dart';

enum GripKind { turn, edge, point, radius }

class DrawingGrip {
  const DrawingGrip(
    this.kind,
    this.position, {
    this.index = 0,
    this.x = 0,
    this.y = 0,
  });
  final GripKind kind;
  final Vec2 position;
  final int index;
  final int x, y;
}

extension DrawingHandles on DrawingElement {
  DrawingBounds get localBounds =>
      kind == DrawingKind.path
          ? pathBounds(path)
          : (min: Vec2.zero, max: Vec2(width, height));

  Iterable<DrawingGrip> grips({double turnDistance = 24}) sync* {
    final box = localBounds;
    final mid = (box.min + box.max) / 2;
    yield DrawingGrip(
      GripKind.turn,
      toSheet(Vec2(mid.x, box.min.y - turnDistance)),
    );
    final g = geometry;
    if (g != null && !g.shape.isFrame) {
      final points = g.points;
      if (g.shape == DrawingShape.circle) {
        final radius = points[0].distanceTo(points[1]);
        for (var i = 0; i < 4; i++) {
          yield DrawingGrip(
            GripKind.radius,
            toSheet(points.first + Vec2(radius, 0).rotated(i * 90.0)),
          );
        }
        return;
      }
      for (var i = g.shape.isArc ? 1 : 0; i < points.length; i++) {
        var p = points[i];
        if (g.shape.isArc && i == 2) {
          p = path.lastWhere((s) => s.verb == PathVerb.cubicTo).points.last;
        }
        if (g.shape.isDimension && i == 2) {
          final line = g.dimensionLine;
          p = (line.start + line.end) / 2;
        }
        yield DrawingGrip(GripKind.point, toSheet(p), index: i);
      }
      return;
    }
    final half = (box.max - box.min) / 2;
    for (final dx in [-1, 0, 1]) {
      for (final dy in [-1, 0, 1]) {
        if (dx == 0 && dy == 0 ||
            kind == DrawingKind.image && (dx == 0 || dy == 0))
          continue;
        if (dx != 0 && half.x == 0 || dy != 0 && half.y == 0) continue;
        yield DrawingGrip(
          GripKind.edge,
          toSheet(mid + Vec2(dx * half.x, dy * half.y)),
          x: dx,
          y: dy,
        );
      }
    }
  }

  DrawingElement turned(double degrees) {
    if ((degrees - rotation) % 360 == 0) return this;
    final box = localBounds;
    final center = (box.min + box.max) / 2;
    return copyWith(
      rotation: degrees,
      position: toSheet(center) - center.rotated(degrees),
    );
  }

  DrawingElement resized(double w, double h) {
    if (w == width && h == height) return this;
    final sx = width == 0 ? 1.0 : w / width;
    final sy = height == 0 ? 1.0 : h / height;
    final g = geometry;
    if (kind == DrawingKind.image ||
        g?.shape == DrawingShape.circle ||
        g?.shape.isArc == true) {
      final scale = w == width ? sy : sx;
      if (g != null) return reshaped(g.map((p) => p * scale));
      return copyWith(width: width * scale, height: height * scale);
    }
    Vec2 scale(Vec2 p) => Vec2(p.x * sx, p.y * sy);
    if (g != null) return reshaped(g.map(scale));
    return copyWith(
      width: w,
      height: h,
      path: [
        for (final segment in path)
          PathSegment(
            verb: segment.verb,
            points: segment.points.map(scale).toList(),
          ),
      ],
    );
  }

  DrawingElement pullGrip(
    DrawingGrip grip,
    Vec2 target, {
    double angleStep = 15,
  }) {
    if (grip.position.distanceTo(target) < 1e-8) return this;
    final p = (target - position).rotated(-rotation);
    final g = geometry;
    switch (grip.kind) {
      case GripKind.turn:
        final box = localBounds;
        final d = target - toSheet((box.min + box.max) / 2);
        if (d.length < 1e-8) return this;
        final angle = math.atan2(d.y, d.x) * 180 / math.pi + 90;
        final snapped =
            angleStep > 0 ? (angle / angleStep).round() * angleStep : angle;
        return turned((snapped + 180) % 360 - 180);
      case GripKind.radius:
      case GripKind.point:
        final points = [...g!.points];
        final i = grip.kind == GripKind.radius ? 1 : grip.index;
        if ((g.shape.isArc || grip.kind == GripKind.radius) &&
            points.first == p)
          return this;
        points[i] = p;
        if (g.shape.isArc &&
            !DrawingGeometry.validArc(points[0], points[1], points[2]))
          return this;
        if (g.shape.isDimension) {
          final line = g.dimensionLine;
          if (i != 2) points[2] = (line.start + line.end) / 2;
        }
        if (points.every((point) => point == points.first)) return this;
        return reshaped(g.copyWith(points: points));
      case GripKind.edge:
        final box = localBounds;
        final size = box.max - box.min;
        final dx = grip.x, dy = grip.y;
        final fixed = Vec2(
          dx < 0 ? box.max.x : box.min.x,
          dy < 0 ? box.max.y : box.min.y,
        );
        var w = dx == 0 ? size.x : math.max(.01, dx * (p.x - fixed.x));
        var h = dy == 0 ? size.y : math.max(.01, dy * (p.y - fixed.y));
        if (kind == DrawingKind.image) {
          final scale = (w * size.x + h * size.y) / size.lengthSquared;
          w = size.x * scale;
          h = size.y * scale;
        }
        final offset = fixed - Vec2(dx < 0 ? w : 0, dy < 0 ? h : 0);
        if (g != null) {
          return reshaped(g.copyWith(points: [offset, offset + Vec2(w, h)]));
        }
        final sx = size.x == 0 ? 1.0 : w / size.x;
        final sy = size.y == 0 ? 1.0 : h / size.y;
        final scaled = resized(width * sx, height * sy);
        return scaled.copyWith(
          position: toSheet(offset - Vec2(box.min.x * sx, box.min.y * sy)),
        );
    }
  }
}
