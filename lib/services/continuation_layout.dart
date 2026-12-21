// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'schematic_annotations.dart';

class ContinuationRun {
  ContinuationRun(
    this.text,
    this.target,
    this.size,
    this.baseline,
    this.center,
    this.angle,
  );
  final String text;
  final ContinuationTarget? target;
  final Size size;
  final double baseline;
  final Offset center;
  final int angle;
  double get radians => -angle * math.pi / 180;
  Offset get origin => Offset(-size.width / 2, -size.height / 2);
  Rect get bounds => _turnedBounds(center, size, angle);

  bool contains(Offset point) =>
      (origin & size).contains(_rotate(point - center, -angle));
}

Offset _rotate(Offset offset, int angle) {
  final r = -angle * math.pi / 180;
  return Offset(
    offset.dx * math.cos(r) - offset.dy * math.sin(r),
    offset.dx * math.sin(r) + offset.dy * math.cos(r),
  );
}

Rect _turnedBounds(Offset center, Size size, int angle) {
  final r = angle * math.pi / 180;
  final x = math.cos(r).abs(), y = math.sin(r).abs();
  return Rect.fromCenter(
    center: center,
    width: size.width * x + size.height * y,
    height: size.height * x + size.width * y,
  );
}

class ContinuationCrossReference {
  ContinuationCrossReference(
    this.markerId,
    this.nameBounds,
    this.referenceBounds,
    this.names,
    this.references,
  );
  final String markerId;
  final Rect nameBounds, referenceBounds;
  final List<ContinuationRun> names, references;
  Rect get bounds => referenceBounds;
}

class _BlockGeometry {
  static final _metrics = <(ExportFonts?, String), (Size, double)>{};

  Iterable<void> measure(List<String> labels, ExportFonts? fonts) sync* {
    double x = 0, y = 0, width = 0, height = 0;
    for (final (index, text) in labels.indexed) {
      yield null;
      for (final line in wrapSchematicText(text, 48)) {
        final key = (fonts, line);
        var metrics = _metrics[key];
        if (metrics == null) {
          yield null;
          final span = reportTextSpan(line, 10);
          final style = span.style!.getParagraphStyle(
            textAlign: TextAlign.start,
            textDirection: TextDirection.ltr,
            textScaler: TextScaler.noScaling,
          );
          yield null;
          final builder = ui.ParagraphBuilder(style);
          yield null;
          span.build(builder, textScaler: TextScaler.noScaling);
          yield null;
          final paragraph = builder.build();
          yield null;
          try {
            paragraph.layout(
              const ui.ParagraphConstraints(width: double.infinity),
            );
            metrics = (
              Size(paragraph.maxIntrinsicWidth, paragraph.height),
              paragraph.alphabeticBaseline,
            );
          } finally {
            paragraph.dispose();
          }
          if (_metrics.length >= 2048) _metrics.remove(_metrics.keys.first);
          _metrics[key] = metrics;
          yield null;
        }
        final (size, baseline) = metrics;
        if (x > 0 && x + size.width > 280) {
          x = 0;
          y = height + 3;
        }
        final area = Offset(x, y) & size;
        pieces.add((line, index, area, baseline));
        x = area.right + 8;
        width = math.max(width, area.right);
        height = math.max(height, area.bottom);
      }
    }
    size = Size(width, height);
  }

  final pieces = <(String, int, Rect, double)>[];
  late final Size size;
}

class ContinuationPreview {
  ContinuationPreview(this.resolver, this.sheet);

  final ProjectResolver resolver;
  final Sheet sheet;
  late ContinuationIndex _links = resolver.continuations;
  final _references = <String, _TextBlock>{};
  Map<String, String?> _zones = const {};

  Map<String, ContinuationCrossReference> labels(
    Map<String, ContinuationMarker> moved,
  ) {
    final groups = moved.values.map((m) => m.linkId).toSet();
    final local = [
      for (final marker in sheet.continuations)
        if (groups.contains(marker.linkId)) moved[marker.id] ?? marker,
    ];
    // Crossing a zone changes the text without changing partners.
    if (!_links.matchesDrawingOrder(local)) {
      final original = resolver.continuations;
      _links =
          original.matchesDrawingOrder(local)
              ? original
              : ContinuationIndex.movedLinks(original, moved);
      _references.clear();
    }
    final zones = {
      for (final marker in moved.values)
        marker.id:
            frameAddress(
              resolver.project,
              sheet,
              marker.position,
              clamp: false,
            )?.label,
    };
    if (!mapEquals(_zones, zones)) {
      _zones = zones;
      _references.clear();
    }
    final affected = sheet.copyWith(
      devices: const [],
      corners: const [],
      wires: const [],
      graphics: const [],
      continuations: local,
    );
    return SchematicLayout._(
      resolver,
      affected,
      symbolsOnly: true,
      preview: this,
    ).markerLabels;
  }
}

class _TextBlock {
  _TextBlock(this.entries, this.angle) : _current = null;

  _TextBlock.preview(_TextBlock template, this.angle, this._current)
    : entries = template.entries,
      geometry = template.geometry;

  final List<(String, ContinuationTarget?)> entries;
  final int angle;
  late final _BlockGeometry geometry;
  static final _blocks = <(ExportFonts?, String), _BlockGeometry>{};

  Iterable<void> prepare() sync* {
    final labels = [for (final e in entries) e.$1];
    final key = (ExportFonts.loaded, labels.join('\u0000'));
    if (_blocks[key] case final known?) {
      geometry = known;
      return;
    }
    geometry = _BlockGeometry();
    yield* geometry.measure(labels, key.$1);
    // An abandoned layout must never publish an incomplete block.
    if (key.$2.length <= 4096) {
      if (_blocks.length >= 1024) _blocks.remove(_blocks.keys.first);
      _blocks[key] = geometry;
    }
  }

  final ContinuationTarget Function(ContinuationTarget)? _current;
  late Rect bounds = _turnedBounds(Offset.zero, geometry.size, angle);

  ContinuationTarget? _target(int index) {
    final t = entries[index].$2;
    return t == null ? null : _current?.call(t) ?? t;
  }

  void move(Offset center) => bounds = bounds.shift(center - bounds.center);
  List<ContinuationRun> get runs => [
    for (final (text, index, area, baseline) in geometry.pieces)
      ContinuationRun(
        text,
        _target(index),
        area.size,
        baseline,
        bounds.center +
            _rotate(area.center - geometry.size.center(Offset.zero), angle),
        angle,
      ),
  ];
}

class _MarkerPlacement {
  _MarkerPlacement(
    this.marker,
    this.name,
    this.refs,
    Rect body,
    Rect paper,
    SpatialIndex<Rect> occupied,
  ) {
    final pin = Offset(marker.position.x, marker.position.y);
    final nw = name.bounds.width / 2, nh = name.bounds.height / 2;
    final rw = refs.bounds.width / 2, rh = refs.bounds.height / 2;
    const gap = 4.0;
    switch (marker.textSide) {
      case ContinuationSide.automatic when !marker.vertical:
        final sign = marker.direction == PortSide.left ? -1.0 : 1.0;
        name.move(pin + Offset(sign * (nw + gap), -nh - gap));
        refs.move(pin + Offset(sign * (rw + gap), rh + gap));
      case ContinuationSide.automatic
          when marker.nameAngle != 0 || marker.referenceAngle != 0:
        final sign = marker.direction == PortSide.top ? -1.0 : 1.0;
        final x = pin.dx + gap + math.max(nw, rw);
        name.move(Offset(x, pin.dy + sign * nh));
        refs.move(Offset(x, pin.dy + sign * (2 * nh + gap + rh)));
      case ContinuationSide.automatic:
        final left = body.right + gap + 2 * math.max(nw, rw) > paper.right;
        final sign = left ? -1.0 : 1.0;
        final x = left ? body.left - gap : body.right + gap;
        name.move(Offset(x + sign * nw, body.center.dy));
        refs.move(Offset(x + sign * rw, body.center.dy + nh + gap + rh));
      case ContinuationSide.above || ContinuationSide.below:
        final above = marker.textSide == ContinuationSide.above;
        final dy = gap + math.max(nh, rh);
        final y = above ? body.top - dy : body.bottom + dy;
        name.move(Offset(body.center.dx - gap - nw, y));
        refs.move(Offset(body.center.dx + gap + rw, y));
      case ContinuationSide.left || ContinuationSide.right:
        final left = marker.textSide == ContinuationSide.left;
        final alongWire =
            marker.direction == (left ? PortSide.left : PortSide.right);
        final y = alongWire ? pin.dy - gap - math.max(nh, rh) : body.center.dy;
        final x = left ? body.left - gap : body.right + gap;
        final sign = left ? -1.0 : 1.0;
        name.move(Offset(x + sign * nw, y));
        refs.move(Offset(x + sign * (2 * nw + gap + rw), y));
    }
    void pinText(_TextBlock block, Vec2? anchor) {
      if (anchor == null) return;
      block.move(_center(marker.labelTransform, anchor));
      occupied.insert(block.bounds, block.bounds);
    }

    pinText(name, marker.nameAnchor);
    pinText(refs, marker.referenceAnchor);
  }

  final ContinuationMarker marker;
  final _TextBlock name, refs;

  ContinuationCrossReference place(SpatialIndex<Rect> occupied, Rect paper) {
    void reserve(_TextBlock block, Vec2? anchor) {
      if (anchor != null) return;
      var area = block.bounds;
      if (area.width <= paper.width) {
        area = area.translate(
          area.left.clamp(paper.left, paper.right - area.width) - area.left,
          0,
        );
      }
      if (area.height <= paper.height) {
        area = area.translate(
          0,
          area.top.clamp(paper.top, paper.bottom - area.height) - area.top,
        );
      }
      final offset = _placeText(occupied, paper, area, area);
      block.bounds = area.shift(offset);
    }

    reserve(name, marker.nameAnchor);
    reserve(refs, marker.referenceAnchor);
    return ContinuationCrossReference(
      marker.id,
      name.bounds,
      refs.bounds,
      name.runs,
      refs.runs,
    );
  }
}
