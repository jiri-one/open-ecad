// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'printed_annotations.dart';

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
  final LayoutSize size;
  final double baseline;
  final Vec2 center;
  final int angle;
  double get radians => -angle * math.pi / 180;
  Vec2 get origin => -size.center;
  LayoutRect get bounds => _turnedBounds(center, size, angle);
  bool contains(Vec2 point) {
    final local = _rotate(point - center, -angle) - origin;
    return local.x >= 0 &&
        local.y >= 0 &&
        local.x < size.width &&
        local.y < size.height;
  }
}

Vec2 _rotate(Vec2 offset, int angle) {
  final r = -angle * math.pi / 180;
  return Vec2(
    offset.x * math.cos(r) - offset.y * math.sin(r),
    offset.x * math.sin(r) + offset.y * math.cos(r),
  );
}

LayoutRect _turnedBounds(Vec2 center, LayoutSize size, int angle) {
  final r = angle * math.pi / 180;
  final x = math.cos(r).abs(), y = math.sin(r).abs();
  return LayoutRect.fromCenter(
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
  final LayoutRect nameBounds, referenceBounds;
  final List<ContinuationRun> names, references;
  LayoutRect get bounds => referenceBounds;
}

class _BlockGeometry {
  static final _blocks = <String, _BlockGeometry>{};
  factory _BlockGeometry(List<String> labels) {
    final key = labels.join('\u0000');
    if (key.length > 4096) return _BlockGeometry._(labels);
    if (_blocks[key] case final known?) return known;
    if (_blocks.length >= 1024) _blocks.remove(_blocks.keys.first);
    return _blocks[key] = _BlockGeometry._(labels);
  }

  _BlockGeometry._(List<String> labels) {
    double x = 0, y = 0, width = 0, height = 0;
    for (final (index, text) in labels.indexed) {
      for (final line in wrapSchematicText(text, 48)) {
        final (:size, ascent: baseline) = _measure(line, 10);
        if (x > 0 && x + size.width > 280) {
          x = 0;
          y = height + 3;
        }
        final area = Vec2(x, y) & size;
        pieces.add((line, index, area, baseline));
        x = area.right + 8;
        width = math.max(width, area.right);
        height = math.max(height, area.bottom);
      }
    }
    size = LayoutSize(width, height);
  }

  final pieces = <(String, int, LayoutRect, double)>[];
  late final LayoutSize size;
}

class ContinuationPreview {
  ContinuationPreview(this.resolver, this.sheet);

  final ProjectResolver resolver;
  final Sheet sheet;
  late final _document = PrintedDocument(resolver.project);
  late final _printed = _document.sheet(sheet);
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
    if (!sameJson(_zones, zones)) {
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
    return PrintedAnnotations(
      _document.sheet(affected),
      symbolsOnly: true,
      preview: this,
    ).markerLabels;
  }
}

class _TextBlock {
  _TextBlock(this.entries, this.angle)
    : geometry = _BlockGeometry([for (final e in entries) e.$1]),
      _current = null;

  _TextBlock.preview(_TextBlock template, this.angle, this._current)
    : entries = template.entries,
      geometry = template.geometry;

  final List<(String, ContinuationTarget?)> entries;
  final int angle;
  final _BlockGeometry geometry;
  final ContinuationTarget Function(ContinuationTarget)? _current;
  late LayoutRect bounds = _turnedBounds(Vec2.zero, geometry.size, angle);

  ContinuationTarget? _target(int index) {
    final t = entries[index].$2;
    return t == null ? null : _current?.call(t) ?? t;
  }

  void move(Vec2 center) => bounds = bounds.shift(center - bounds.center);
  List<ContinuationRun> get runs => [
    for (final (text, index, area, baseline) in geometry.pieces)
      ContinuationRun(
        text,
        _target(index),
        area.size,
        baseline,
        bounds.center + _rotate(area.center - geometry.size.center, angle),
        angle,
      ),
  ];
}

class _MarkerPlacement {
  _MarkerPlacement(
    this.marker,
    this.name,
    this.refs,
    LayoutRect body,
    LayoutRect paper,
    LayoutIndex<LayoutRect> occupied,
  ) {
    final pin = marker.position;
    final nw = name.bounds.width / 2, nh = name.bounds.height / 2;
    final rw = refs.bounds.width / 2, rh = refs.bounds.height / 2;
    const gap = 4.0;
    switch (marker.textSide) {
      case ContinuationSide.automatic when !marker.vertical:
        final sign = marker.direction == PortSide.left ? -1.0 : 1.0;
        name.move(pin + Vec2(sign * (nw + gap), -nh - gap));
        refs.move(pin + Vec2(sign * (rw + gap), rh + gap));
      case ContinuationSide.automatic
          when marker.nameAngle != 0 || marker.referenceAngle != 0:
        final sign = marker.direction == PortSide.top ? -1.0 : 1.0;
        final x = pin.x + gap + math.max(nw, rw);
        name.move(Vec2(x, pin.y + sign * nh));
        refs.move(Vec2(x, pin.y + sign * (2 * nh + gap + rh)));
      case ContinuationSide.automatic:
        final left = body.right + gap + 2 * math.max(nw, rw) > paper.right;
        final sign = left ? -1.0 : 1.0;
        final x = left ? body.left - gap : body.right + gap;
        name.move(Vec2(x + sign * nw, body.center.y));
        refs.move(Vec2(x + sign * rw, body.center.y + nh + gap + rh));
      case ContinuationSide.above || ContinuationSide.below:
        final above = marker.textSide == ContinuationSide.above;
        final dy = gap + math.max(nh, rh);
        final y = above ? body.top - dy : body.bottom + dy;
        name.move(Vec2(body.center.x - gap - nw, y));
        refs.move(Vec2(body.center.x + gap + rw, y));
      case ContinuationSide.left || ContinuationSide.right:
        final left = marker.textSide == ContinuationSide.left;
        final alongWire =
            marker.direction == (left ? PortSide.left : PortSide.right);
        final y = alongWire ? pin.y - gap - math.max(nh, rh) : body.center.y;
        final x = left ? body.left - gap : body.right + gap;
        final sign = left ? -1.0 : 1.0;
        name.move(Vec2(x + sign * nw, y));
        refs.move(Vec2(x + sign * (2 * nw + gap + rw), y));
    }
    void pinText(_TextBlock block, Vec2? anchor) {
      if (anchor == null) return;
      block.move(marker.labelTransform.toWorld(anchor));
      occupied.insert(block.bounds, block.bounds);
    }

    pinText(name, marker.nameAnchor);
    pinText(refs, marker.referenceAnchor);
  }

  final ContinuationMarker marker;
  final _TextBlock name, refs;

  ContinuationCrossReference place(
    LayoutIndex<LayoutRect> occupied,
    LayoutRect paper,
  ) {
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
