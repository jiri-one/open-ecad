// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';

import '../services/report_layout.dart' show reportTextPainter;
import '../services/schematic_annotations.dart';
import '../services/wire_strokes.dart';
import 'drawing_graphics.dart';
import 'spatial_index.dart';

enum SelectionKind { corner, continuation, device, wire, graphic }

const wireWarningRadius = 7.0;

Offset _offset(Vec2 v) => Offset(v.x, v.y);

class SelectionTarget {
  SelectionTarget(
    this.id,
    this.kind,
    this.searchBounds,
    this.hit,
    this.crosses, {
    this.visual,
    this.origin,
    this.route,
    this.warning,
  });

  final String id;
  final SelectionKind kind;
  final Rect searchBounds;
  final DrawingVisual? visual;
  Rect get bounds => visual?.inkBounds ?? searchBounds;
  final bool Function(Offset, double) hit;
  final bool Function(Rect) crosses;
  final Vec2? origin;
  final List<Offset>? route;
  final Offset? warning;

  bool hitWireEnd(Offset point, double radius) {
    final path = route;
    return path != null &&
        path.length >= 2 &&
        ((point - path.first).distance <= radius ||
            (point - path.last).distance <= radius);
  }

  SelectionTarget moved(Vec2 position) {
    final delta = _offset(position - origin!);
    return SelectionTarget(
      id,
      kind,
      bounds.shift(delta),
      (point, radius) => hit(point - delta, radius),
      (area) => crosses(area.shift(-delta)),
      origin: position,
    );
  }
}

class SelectionIndex {
  final _grid = SpatialIndex<SelectionTarget>();
  final _targets = <String, SelectionTarget>{};
  final _order = <String, int>{};

  SelectionIndex({SelectionIndex? graphics})
    : _base = graphics,
      _hidden = const {};
  SelectionIndex._preview(this._base, this._hidden);

  final SelectionIndex? _base;
  final Set<String> _hidden;

  SelectionTarget? operator [](String id) =>
      _targets[id] ?? (_hidden.contains(id) ? null : _base?[id]);

  int? _findOrder(String id) => _base?._findOrder(id) ?? _order[id];
  int order(String id) => _findOrder(id)!;

  void removeGraphic(String id) {
    final old = _targets.remove(id);
    if (old != null) _grid.remove(old);
    _order.remove(id);
  }

  void reorderGraphic(String id, int order) {
    if (_targets.containsKey(id)) _order[id] = order;
  }

  void _add(SelectionTarget target) {
    _order[target.id] = (_base?._targets.length ?? 0) + _targets.length;
    _targets[target.id] = target;
    _grid.insert(target, target.searchBounds);
  }

  SelectionIndex preview(
    Map<String, Vec2> positions,
    MovePreview? move, {
    DrawingVisual? graphic,
    SelectionIndex? rotated,
    Sheet? sheet,
  }) {
    final overlay = SelectionIndex._preview(this, {
      ...positions.keys,
      if (graphic != null) graphic.element.id,
      for (final wire in move?.removed ?? const <Wire>[]) wire.id,
    });
    if (graphic != null) overlay.addGraphic(graphic);
    for (final MapEntry(key: id, value: position) in positions.entries) {
      final target = rotated?[id] ?? this[id];
      if (target?.origin != null) overlay._add(target!.moved(position));
    }
    if (move != null) {
      final jumps = sheet == null ? null : WireJumps.forMove(sheet, move);
      for (final MapEntry(key: wire, value: route) in move.changedRoutes) {
        overlay._hidden.add(wire.id);
        overlay.addWire(
          wire.id,
          route.points.map(_offset).toList(),
          route.conflict,
          strokes: jumps?[wire.id],
        );
      }
      if (jumps != null) {
        for (final id in jumps.changed) {
          if (!overlay._hidden.add(id)) continue;
          final points = _targets[id]?.route;
          if (points != null) {
            overlay.addWire(id, points, null, strokes: jumps[id]);
          }
        }
      }
    }
    return overlay;
  }

  Iterable<SelectionTarget> nearby(Rect area) sync* {
    if (_base case final base?) {
      for (final target in base.nearby(area)) {
        if (!_hidden.contains(target.id)) yield target;
      }
    }
    yield* _grid.query(area, inclusive: true);
  }

  List<SelectionTarget> hits(
    Offset point,
    double tolerance, {
    double? wireTolerance,
    double wireEndTolerance = 0,
  }) {
    final result = [
      for (final target in nearby(
        Rect.fromCircle(
          center: point,
          radius:
              wireTolerance != null && wireTolerance > tolerance
                  ? wireTolerance
                  : tolerance,
        ),
      ))
        if (target.hit(
          point,
          target.route != null ? wireTolerance ?? tolerance : tolerance,
        ))
          target,
    ];
    if (result.any((item) => item.hit(point, 0))) {
      result.removeWhere(
        (item) =>
            item.route != null &&
            !item.hit(point, 0) &&
            !item.hitWireEnd(point, wireEndTolerance),
      );
    }
    result.sort((a, b) {
      final kind = a.kind.index.compareTo(b.kind.index);
      return kind != 0 ? kind : order(b.id).compareTo(order(a.id));
    });
    return result;
  }

  Set<String> window(Offset start, Offset end) {
    final area = Rect.fromPoints(start, end);
    return {
      for (final target in nearby(area))
        if (target.visual != null && encloses(area, target.searchBounds) ||
            (end.dx < start.dx
                ? target.crosses(area)
                : encloses(area, target.bounds)))
          target.id,
    };
  }

  Offset? snap(Offset point, double radius) => nearestWirePoint(
    point,
    radius,
    nearby(
      Rect.fromCircle(center: point, radius: radius),
    ).map((t) => t.route).whereType<List<Offset>>(),
  );

  void addGraphic(DrawingVisual visual) {
    final graphic = visual.element;
    if (!visual.hasInk ||
        graphic.opacity == 0 ||
        graphic.kind == DrawingKind.path &&
            graphic.fill == null &&
            graphic.stroke == null) {
      return;
    }
    _add(
      SelectionTarget(
        graphic.id,
        SelectionKind.graphic,
        visual.searchBounds,
        visual.hitTest,
        visual.intersects,
        visual: visual,
        origin: graphic.position,
      ),
    );
  }

  void addWire(
    String id,
    List<Offset> points,
    Vec2? conflict, {
    List<List<Vec2>>? strokes,
  }) {
    if (points.length < 2 && conflict == null) return;
    final warning = conflict == null ? null : _offset(conflict);
    final icon =
        warning == null
            ? null
            : Rect.fromCircle(center: warning, radius: wireWarningRadius);
    final ink =
        strokes == null
            ? [points]
            : [for (final path in strokes) path.map(_offset).toList()];
    final line =
        points.length < 2
            ? null
            : ink
                .map(_extent)
                .reduce((a, b) => a.expandToInclude(b))
                .inflate(.675);
    _add(
      SelectionTarget(
        id,
        SelectionKind.wire,
        icon == null ? line! : line?.expandToInclude(icon) ?? icon,
        (point, radius) =>
            warning != null &&
                (point - warning).distance <= wireWarningRadius ||
            ink.any((path) => _onLine(path, point, radius + .675)),
        (area) =>
            warning != null && _diskTouches(area, warning, wireWarningRadius) ||
            ink.any((path) => _crosses(path, area.inflate(.675))),
        route: points,
        warning: warning,
      ),
    );
  }

  void addCorner(ConnectionCorner corner, {TeeDot dot = TeeDot.normal}) {
    final paths = [for (final path in corner.paths) path.map(_offset).toList()];
    final center = _offset(corner.position);
    final r = corner.dotRadius(dot);
    final extent = paths
        .map(_extent)
        .reduce((a, b) => a.expandToInclude(b))
        .inflate(.9);
    _add(
      SelectionTarget(
        corner.id,
        SelectionKind.corner,
        r == 0
            ? extent
            : extent.expandToInclude(
              Rect.fromCircle(center: center, radius: r),
            ),
        (point, radius) =>
            r > 0 && (point - center).distance <= r + radius ||
            paths.any((path) => _onLine(path, point, radius + .9)),
        (area) =>
            r > 0 && _diskTouches(area, center, r) ||
            paths.any((path) => _crosses(path, area.inflate(.9))),
        origin: corner.position,
      ),
    );
  }

  void addMarker(ContinuationMarker marker) {
    final center = _offset(marker.position);
    final bounds = continuationBounds(
      marker,
    ).expandToInclude(Rect.fromCircle(center: center, radius: 3));
    _add(
      SelectionTarget(
        marker.id,
        SelectionKind.continuation,
        bounds,
        (point, radius) => bounds.inflate(radius).contains(point),
        (area) =>
            _diskTouches(area, center, 3) ||
            _symbolTouches(
              orientSymbol(
                marker.definition.graphics,
                SymbolTransform(rotation: marker.rotation),
              ),
              area.shift(-_offset(marker.symbolOrigin)),
            ),
        origin: marker.position,
      ),
    );
  }

  void addDevice(
    Device d,
    ProjectResolver? resolver, {
    List<SymbolPrimitive>? graphics,
  }) {
    if (d.symbol case TerminalSymbolSpec(:final sides)) {
      final terminal = TerminalSymbolGeometry(
        sides: sides,
        center: d.position,
        quarterTurns: d.rotation ~/ 90,
        mirrored: d.mirrored,
      );
      final box = terminal.bounds;
      _add(
        SelectionTarget(
          d.id,
          SelectionKind.device,
          Rect.fromLTWH(
            box.x,
            box.y,
            box.width,
            box.height,
          ).inflate(_halfStroke),
          (point, radius) =>
              terminal.hitTest(Vec2(point.dx, point.dy), tolerance: radius),
          (area) =>
              _diskTouches(
                area,
                _offset(d.position),
                terminal.radius + _halfStroke,
              ) ||
              terminal.arms.any(
                (arm) => segmentIntersects(
                  _offset(arm.start),
                  _offset(arm.end),
                  area.inflate(_halfStroke),
                ),
              ),
          origin: d.position,
        ),
      );
      return;
    }
    final bounds = symbolBounds(d);
    _add(
      SelectionTarget(
        d.id,
        SelectionKind.device,
        bounds,
        (point, radius) => bounds.inflate(radius).contains(point),
        (area) =>
            d.kind == null ||
            _symbolTouches(
              graphics ??
                  orientSymbol(
                    resolver?.builtinGraphics(d) ??
                        definitionFor(d.kind!).graphics,
                    d.transform,
                  ),
              area.shift(-_offset(d.position)),
            ),
        origin: d.position,
      ),
    );
  }
}

const _halfStroke = SymbolDefinition.strokeWidth / 2;

Rect _extent(List<Offset> points) => points.fold(
  Rect.fromPoints(points.first, points.first),
  (box, point) => box.expandToInclude(Rect.fromPoints(point, point)),
);

bool _onLine(List<Offset> points, Offset point, double radius) {
  for (var i = 1; i < points.length; i++) {
    if (distanceToSegment(point, points[i - 1], points[i]) <= radius) {
      return true;
    }
  }
  return false;
}

bool _crosses(List<Offset> points, Rect area) {
  for (var i = 1; i < points.length; i++) {
    if (segmentIntersects(points[i - 1], points[i], area)) return true;
  }
  return false;
}

bool _diskTouches(Rect area, Offset center, double radius) {
  final nearest = Offset(
    center.dx.clamp(area.left, area.right),
    center.dy.clamp(area.top, area.bottom),
  );
  return (center - nearest).distanceSquared <= radius * radius;
}

bool _symbolTouches(List<SymbolPrimitive> shapes, Rect area) {
  for (final shape in shapes) {
    switch (shape) {
      case SymbolPath():
        final points = shape.points.map(_offset).toList();
        if (points.isEmpty) continue;
        if (shape.closed || shape.filled) points.add(points.first);
        if (_crosses(points, area.inflate(_halfStroke)) ||
            shape.filled &&
                (Path()..addPolygon(points, true)).contains(area.center)) {
          return true;
        }
      case SymbolCircle():
        final center = _offset(shape.center);
        if (!_diskTouches(area, center, shape.radius + _halfStroke)) continue;
        if (shape.filled ||
            [
              area.topLeft,
              area.topRight,
              area.bottomLeft,
              area.bottomRight,
            ].any(
              (point) =>
                  (point - center).distance >= shape.radius - _halfStroke,
            )) {
          return true;
        }
      case SymbolText():
        if (multilineSymbolRows(shape) case final rows?) {
          if (rows.any((row) => touches(area, row.bounds))) return true;
          continue;
        }
        final painter = reportTextPainter(shape.text, shape.size);
        final box = Rect.fromLTWH(
          shape.position.x - (shape.centered ? painter.width / 2 : 0),
          shape.baseline -
              painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
          painter.width,
          painter.height,
        );
        painter.dispose();
        if (touches(area, box)) return true;
    }
  }
  return false;
}
