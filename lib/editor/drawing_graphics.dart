import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import 'spatial_index.dart';

part 'drawing_ink.dart';

/// Retained geometry for one editable drawing object. PDF page frames are
/// tested against their strokes rather than their large, mostly empty bounds.
class DrawingVisual {
  DrawingVisual(this.element, {String? language}) {
    final appearance = element.presentation(language ?? Languages.current);
    final body = appearance.body;
    if (element.kind == DrawingKind.path) {
      path = _makePath(body.path)
        ..fillType =
            element.evenOdd ? PathFillType.evenOdd : PathFillType.nonZero;
      _ink = _PathInk(body);
    }
    if (appearance.decorations.isNotEmpty) {
      _decorations = appearance.decorations.map(DrawingVisual.new).toList();
    }
  }

  List<DrawingVisual> _decorations = const [];
  final DrawingElement element;
  late final Rect searchBounds = _searchBounds();
  late final _extents = _measure();
  Rect get bounds => _extents.bounds;
  Rect get inkBounds => _extents.ink;

  Iterable<Rect> get inkAreas sync* {
    if (element.opacity == 0 ||
        element.kind == DrawingKind.text && element.text.trim().isEmpty) {
      return;
    }
    final ink = _ink;
    if (ink == null || element.fill != null) {
      yield inkBounds;
      return;
    }
    // The inside of an unfilled frame is still usable.
    yield* ink.areas;
    for (final part in _decorations) {
      yield* part.inkAreas;
    }
  }

  Rect _searchBounds() {
    if (path == null) return bounds;
    // The control hull plus the maximum miter covers the stroke before flattening.
    var box = _worldBounds(
      element,
      path!.getBounds(),
    ).inflate(element.strokeWidth * 2 + .5);
    for (final part in _decorations) {
      box = box.expandToInclude(part.searchBounds);
    }
    return box;
  }

  ({Rect bounds, Rect ink}) _measure() {
    final Rect worldBounds;
    if (path == null) {
      worldBounds = _worldBounds(element);
    } else {
      final box = pathBounds(_ink!.element.path, rotation: element.rotation);
      final origin = Offset(element.position.x, element.position.y);
      worldBounds = Rect.fromLTRB(
        box.min.x,
        box.min.y,
        box.max.x,
        box.max.y,
      ).shift(origin);
    }
    var ink = _ink?.bounds ?? worldBounds;
    if (element.fill != null || element.strokeWidth == 0) {
      ink = ink.expandToInclude(worldBounds);
    }
    var extent = worldBounds.expandToInclude(ink).inflate(.5);
    for (final part in _decorations) {
      extent = extent.expandToInclude(part.bounds);
      ink = ink.expandToInclude(part.inkBounds);
    }
    return (bounds: extent, ink: ink);
  }

  Path? path;
  _PathInk? _ink;
  TextPainter? _textPainter;
  Color? _textColor;
  // Built on the first paint and reused while panning and zooming.
  late final _DashedStroke _dashed = _DashedStroke(path!, element);

  bool get hasInk =>
      _decorations.isNotEmpty ||
      _ink == null ||
      _ink!.hasLength ||
      _ink!.bounds != null;

  bool hitTest(Offset point, double tolerance) {
    if (element.opacity == 0) return false;
    if (_decorations.any((part) => part.hitTest(point, tolerance))) return true;
    if (path != null && element.fill == null) {
      return element.stroke != null && _ink!.near(point, tolerance);
    }
    final relative = point - Offset(element.position.x, element.position.y);
    final angle = -element.rotation * math.pi / 180;
    final local = Offset(
      relative.dx * math.cos(angle) - relative.dy * math.sin(angle),
      relative.dx * math.sin(angle) + relative.dy * math.cos(angle),
    );
    if (element.kind != DrawingKind.path) {
      return Rect.fromLTWH(
        0,
        0,
        element.width,
        element.height,
      ).inflate(tolerance).contains(local);
    }
    if (element.fill != null && path!.contains(local)) return true;
    return element.stroke != null && _ink!.near(point, tolerance);
  }

  // Gaps remain selectable in the editor but carry no ink on paper.
  DrawingVisual? printedStroke() {
    if (element.dash.isEmpty) return this;
    final path = _dashed._dashes;
    if (path == null) return this;
    final parts = <PathSegment>[];
    void add(PathVerb verb, Offset p) {
      parts.add(PathSegment(verb: verb, points: [Vec2(p.dx, p.dy)]));
    }

    for (final m in path.computeMetrics()) {
      if (m.length == 0) continue;
      Offset at(double t) => m.getTangentForOffset(t)!.position;
      void trace(double start, Offset a, double end, Offset b, int depth) {
        final length = end - start;
        if (depth >= 12 || length * length - (b - a).distanceSquared <= .04) {
          add(PathVerb.lineTo, b);
          return;
        }
        final t = (start + end) / 2;
        final mid = at(t);
        trace(start, a, t, mid, depth + 1);
        trace(t, mid, end, b, depth + 1);
      }

      final first = at(0);
      add(PathVerb.moveTo, first);
      trace(0, first, m.length, at(m.length), 0);
    }
    return parts.isEmpty
        ? null
        : DrawingVisual(element.copyWith(path: parts, dash: const []));
  }

  Iterable<Path> strokeOutlines() sync* {
    final ink = _ink;
    if (ink == null || ink.bounds == null) return;
    for (final piece in ink._pieces) {
      switch (piece) {
        case _Polygon(:final points):
          yield Path()..addPolygon(points, true);
        case _Sector(:final center, :final radius, :final from, :final to):
          final circle = Rect.fromCircle(center: center, radius: radius);
          if (from == Offset.zero) {
            yield Path()..addOval(circle);
          } else {
            final angle = (to.direction - from.direction) % (2 * math.pi);
            yield Path()
              ..moveTo(center.dx, center.dy)
              ..arcTo(circle, from.direction, angle, false)
              ..close();
          }
        case _Edge():
          break;
      }
    }
  }

  bool intersects(Rect area) {
    if (element.opacity == 0 || !touches(inkBounds, area)) return false;
    if (_decorations.any((part) => part.intersects(area))) return true;
    if (path == null) {
      final box = Rect.fromLTWH(0, 0, element.width, element.height);
      final corners =
          [
            box.topLeft,
            box.topRight,
            box.bottomRight,
            box.bottomLeft,
            box.topLeft,
          ].map(_world).toList();
      if (hitTest(area.center, 0)) return true;
      for (var i = 1; i < corners.length; i++) {
        if (segmentIntersects(corners[i - 1], corners[i], area)) return true;
      }
      return false;
    }
    if (element.fill != null && hitTest(area.center, 0)) return true;
    return _ink!.crosses(area);
  }

  Offset _world(Offset point) {
    final angle = element.rotation * math.pi / 180;
    return Offset(
      element.position.x +
          point.dx * math.cos(angle) -
          point.dy * math.sin(angle),
      element.position.y +
          point.dx * math.sin(angle) +
          point.dy * math.cos(angle),
    );
  }

  void paint(
    Canvas canvas, {
    required Color ink,
    required Color paper,
    bool highContrast = false,
    double displayScale = 1,
    Vec2? position,
    ui.Image? image,
  }) {
    if (element.opacity == 0) return;
    final origin = position ?? element.position;
    canvas.save();
    canvas.translate(origin.x, origin.y);
    canvas.rotate(element.rotation * math.pi / 180);
    Color color(String value) {
      final source = Color(
        int.parse(value.substring(1), radix: 16) | 0xff000000,
      );
      final mapped =
          highContrast
              ? (source.computeLuminance() > .65 ? paper : ink)
              : source;
      return mapped.withValues(alpha: element.opacity);
    }

    switch (element.kind) {
      case DrawingKind.path:
        if (element.fill != null) {
          canvas.drawPath(path!, Paint()..color = color(element.fill!));
        }
        if (element.stroke != null) {
          final paint =
              Paint()
                ..color = color(element.stroke!)
                ..style = PaintingStyle.stroke
                // PDF viewers enhance subpixel strokes to visible hairlines.
                // Keep the exact document width in storage and vector exports;
                // Flutter needs an explicit hairline for the same screen detail.
                ..strokeWidth =
                    element.strokeWidth * displayScale < .5
                        ? 0
                        : element.strokeWidth
                ..strokeCap = StrokeCap.values[element.lineCap]
                ..strokeJoin = StrokeJoin.values[element.lineJoin];
          if (element.dash.isEmpty) {
            canvas.drawPath(path!, paint);
          } else {
            _dashed.paint(canvas, path!, paint, displayScale);
          }
        }
      case DrawingKind.text:
        final textColor = color(element.fill ?? element.stroke ?? '#000000');
        if (_textPainter == null || textColor != _textColor) {
          _textPainter?.dispose();
          _textColor = textColor;
          _textPainter = TextPainter(
            text: TextSpan(
              text: element.text,
              style: TextStyle(
                fontFamily: 'NotoSans',
                fontSize: element.fontSize,
                fontWeight: element.bold ? FontWeight.w600 : FontWeight.w400,
                color: textColor,
                // PDF texttrace boxes use one em for their height. Using the
                // font's extra line leading here would shrink every glyph.
                height: 1,
                leadingDistribution: TextLeadingDistribution.proportional,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
        }
        final layout = _textPainter!;
        if (layout.width > 0 && layout.height > 0) {
          canvas.scale(
            element.width / layout.width,
            element.height / layout.height,
          );
          layout.paint(canvas, Offset.zero);
        }
      case DrawingKind.image:
        final destination = Rect.fromLTWH(0, 0, element.width, element.height);
        if (image != null) {
          canvas.drawImageRect(
            image,
            Rect.fromLTWH(
              0,
              0,
              image.width.toDouble(),
              image.height.toDouble(),
            ),
            destination,
            Paint()
              ..color = Colors.white.withValues(alpha: element.opacity)
              ..filterQuality = FilterQuality.medium,
          );
        } else {
          // The placeholder remains selectable while decoding, or for damaged
          // image data. It is never written into the document or an export.
          canvas.drawRect(
            destination,
            Paint()
              ..color = ink.withValues(alpha: .3)
              ..style = PaintingStyle.stroke
              ..strokeWidth = .5,
          );
          canvas.drawLine(
            destination.topLeft,
            destination.bottomRight,
            Paint()..color = ink.withValues(alpha: .15),
          );
        }
    }
    canvas.restore();
    for (final part in _decorations) {
      part.paint(
        canvas,
        ink: ink,
        paper: paper,
        highContrast: highContrast,
        displayScale: displayScale,
        position: part.element.position + (origin - element.position),
      );
    }
  }

  void dispose() {
    _textPainter?.dispose();
    for (final part in _decorations) {
      part.dispose();
    }
  }

  static Path _makePath(List<PathSegment> segments) {
    final result = Path();
    for (final segment in segments) {
      final points = segment.points;
      switch (segment.verb) {
        case PathVerb.moveTo:
          result.moveTo(points[0].x, points[0].y);
        case PathVerb.lineTo:
          result.lineTo(points[0].x, points[0].y);
        case PathVerb.cubicTo:
          result.cubicTo(
            points[0].x,
            points[0].y,
            points[1].x,
            points[1].y,
            points[2].x,
            points[2].y,
          );
        case PathVerb.close:
          result.close();
      }
    }
    return result;
  }

  static Rect _worldBounds(DrawingElement element, [Rect? hull]) {
    final angle = element.rotation * math.pi / 180;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    Offset transform(double x, double y) => Offset(
      element.position.x + x * cosine - y * sine,
      element.position.y + x * sine + y * cosine,
    );
    final local = hull ?? Rect.fromLTWH(0, 0, element.width, element.height);
    final corners = [
      transform(local.left, local.top),
      transform(local.right, local.top),
      transform(local.left, local.bottom),
      transform(local.right, local.bottom),
    ];
    var result = Rect.fromPoints(corners.first, corners.last);
    for (final corner in corners) {
      result = result.expandToInclude(Rect.fromPoints(corner, corner));
    }
    return result;
  }
}

/// Dash geometry in local units, built once with a bounded number of steps.
/// A pattern too fine for the screen, or too long for the bound, is drawn
/// solid at the opacity of its ink coverage, as a PDF viewer averages it.
class _DashedStroke {
  _DashedStroke(Path source, DrawingElement element)
    : _width = element.strokeWidth,
      _caps = element.lineCap != StrokeCap.butt.index {
    final dash = element.dash;
    final pattern = dash.length.isOdd ? [...dash, ...dash] : dash;
    var period = 0.0;
    var ink = 0.0;
    for (final (index, length) in pattern.indexed) {
      if (!length.isFinite || length < 0) return;
      period += length;
      if (index.isEven) ink += length;
    }
    // Like SVG, an unusable pattern leaves the stroke solid.
    if (!(period > 0) || !period.isFinite) return;
    _period = period;
    _ink = ink;
    _onCount = pattern.length ~/ 2;
    _dashes = _build(source, pattern);
  }

  /// Bounds the pattern steps of one element, including empty subpaths.
  static const maxSteps = 1 << 15;

  final double _width;
  final bool _caps;
  double _period = 0;
  double _ink = 0;
  int _onCount = 0;
  Path? _dashes;

  Path? _build(Path source, List<double> pattern) {
    final metrics = source.computeMetrics().toList();
    var steps = 0.0;
    for (final metric in metrics) {
      steps += ((metric.length / _period).ceilToDouble() + 1) * pattern.length;
      if (steps > maxSteps) return null;
    }
    final result = Path();
    var remaining = maxSteps;
    for (final metric in metrics) {
      var position = 0.0;
      for (var index = 0; position < metric.length; index++) {
        // Rounding cannot stall the walk beyond the precomputed bound.
        if (--remaining < 0) return null;
        final on = index.isEven;
        final end = math.min(
          position + pattern[index % pattern.length],
          metric.length,
        );
        if (on && end > position) {
          result.addPath(metric.extractPath(position, end), Offset.zero);
        } else if (on && _caps) {
          // A zero-length dash is a dot under round and square caps. A short
          // segment gives the cap the direction of the path.
          final tangent = metric.getTangentForOffset(position);
          if (tangent != null) {
            final half = tangent.vector * 5e-4;
            result
              ..moveTo(
                tangent.position.dx - half.dx,
                tangent.position.dy - half.dy,
              )
              ..lineTo(
                tangent.position.dx + half.dx,
                tangent.position.dy + half.dy,
              );
          }
        }
        position = end;
      }
    }
    return result;
  }

  void paint(Canvas canvas, Path source, Paint paint, double displayScale) {
    final dashes = _dashes;
    if (dashes != null && _period * displayScale >= 1) {
      canvas.drawPath(dashes, paint);
      return;
    }
    var coverage = 1.0;
    if (_period > 0) {
      final caps = _caps ? math.max(_width, 1 / displayScale) : 0.0;
      coverage = math.min(1.0, (_ink + _onCount * caps) / _period);
    }
    canvas.drawPath(
      source,
      paint..color = paint.color.withValues(alpha: paint.color.a * coverage),
    );
  }
}

/// Keeps decoded PNGs only for the active sheet and releases native resources
/// when a page changes. A late decoder cannot resurrect an obsolete image.
class DrawingImageCache extends ChangeNotifier {
  final Map<String, ui.Image> _images = {};
  final Set<String> _pending = {};
  final Set<String> _failed = {};
  Set<String> _wanted = {};
  bool _disposed = false;

  ui.Image? imageFor(DrawingElement element) => _images[element.imageData];

  void update(Iterable<DrawingElement> elements) {
    _wanted = {
      for (final element in elements)
        if (element.kind == DrawingKind.image) element.imageData,
    };
    for (final key
        in _images.keys.where((key) => !_wanted.contains(key)).toList()) {
      _images.remove(key)!.dispose();
    }
    _failed.removeWhere((key) => !_wanted.contains(key));
    for (final data in _wanted) {
      if (!_images.containsKey(data) &&
          !_pending.contains(data) &&
          !_failed.contains(data)) {
        _decode(data);
      }
    }
  }

  Future<void> _decode(String data) async {
    _pending.add(data);
    try {
      final codec = await ui.instantiateImageCodec(base64Decode(data));
      late ui.Image image;
      try {
        image = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      if (_disposed || !_wanted.contains(data)) {
        image.dispose();
      } else {
        _images[data] = image;
        notifyListeners();
      }
    } catch (_) {
      if (!_disposed && _wanted.contains(data)) _failed.add(data);
    } finally {
      _pending.remove(data);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _wanted.clear();
    super.dispose();
  }
}
