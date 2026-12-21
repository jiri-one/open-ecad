// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

class _Caption {
  _Caption(this.text) {
    final painter = reportTextPainter(text, CabinetGuides.labelSize);
    size = painter.size;
    baseline = painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    painter.dispose();
  }

  final String text;
  late final Size size;
  late final double baseline;

  GuideLabel label(
    String kind,
    String id,
    Offset origin, {
    bool outside = false,
  }) => GuideLabel(
    kind,
    id,
    text,
    origin,
    baseline,
    bounds: origin & size,
    outside: outside,
  );
}

class _CabinetCallouts {
  _CabinetCallouts(this.drawing) : space = _CalloutSpace(drawing._clip);

  final CabinetGuides drawing;
  final _CalloutSpace space;
  final bodies = <String, Rect>{};
  final fallback = <String, List<String>>{};
  final graphics = <Rect>[];
  ProjectResolver get resolver => drawing._resolver;
  String get language => resolver.project.documentLanguage;
  Rect get clip => drawing._clip;

  Rect _box(RectUnits b) => Rect.fromPoints(
    drawing._at(b.topLeft),
    drawing._at(b.topLeft + Vec2(b.width, b.height)),
  ).intersect(clip);

  String _name(MountingPlacement p) =>
      resolver.fullDesignation(resolver.components[p.componentId]!);

  void layout() {
    for (final graphic in drawing._view.sheet.visibleGraphics()) {
      final visual = DrawingVisual(graphic, language: language);
      graphics.addAll(visual.inkAreas);
      visual.dispose();
    }
    for (final area in graphics) {
      space.reserve(area);
    }
    for (final p in drawing.visible) {
      final body = _box(resolver.mountingBounds(p)!);
      bodies[p.id] = body;
      space.reserve(body, owner: p.id);
    }
    final named = <String>{};
    for (final a in drawing.annotations) {
      named.add(a.placementId);
      space.reserve(a.bounds);
      if (a.leaderStart case final start?) {
        space.reserve(Rect.fromPoints(start, a.leaderEnd!).inflate(.5));
      }
    }
    for (final label in drawing.labels) {
      space.reserve(label.bounds);
    }
    for (final label in drawing._railLabels.values.nonNulls) {
      if (!space.free(label.bounds)) continue;
      drawing.labels.add(label);
      space.reserve(label.bounds);
    }
    for (final rail in drawing.layout.rails) {
      if (mountingOverlap(rail.bounds, drawing._window)) {
        space.reserve(_box(rail.bounds));
      }
    }
    for (final p in drawing.visible) {
      if (!named.contains(p.id)) {
        fallback[p.id] = ['X ${_mm(p.centerMm.x)}  Y ${_mm(p.centerMm.y)} mm'];
      }
      if (drawing._view.view.showComponentDimensions) {
        final size = resolver.dimensionsFor(
          resolver.components[p.componentId]!,
        );
        final dimensions = '${_mm(size.width!)} × ${_mm(size.height!)}';
        final text = '$dimensions mm';
        if (!_callout(p.id, _Caption(text), diamond: false)) {
          (fallback[p.id] ??= []).add(text);
        }
      }
    }
    final pending = <String>[];
    for (final p in drawing.visible) {
      final entry = resolver.mountingEntry(p);
      if (entry == null) continue;
      if (entry == CableEntry.unknown) {
        pending.add(p.id);
      } else {
        final top = entry == CableEntry.top;
        if (!_arrow(p, top)) {
          final t = translations(language);
          (fallback[p.id] ??= []).add(
            '${t.cabinetEntry} · ${top ? t.cabinetEntryTop : t.cabinetEntryBottom}',
          );
        }
      }
    }
    if (pending.isNotEmpty) {
      final caption = _Caption(Msg.mountEntryPending.render(language));
      for (final id in pending) {
        if (!_callout(id, caption, diamond: true) && !_compact(id)) {
          (fallback[id] ??= []).add(caption.text);
        }
      }
    }
    if (fallback.isNotEmpty) _legend();
  }

  String _mm(double n) => localDecimal(
    n.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''),
    language,
  );

  void _line(String kind, String id, Offset a, Offset b) {
    drawing.lines.add((kind: kind, id: id, a: a, b: b, dashed: false));
  }

  Offset _nearest(Rect target, Offset at) => Offset(
    at.dx.clamp(target.left, target.right).toDouble(),
    at.dy.clamp(target.top, target.bottom).toDouble(),
  );

  bool _connect(String id, Rect slot, String kind) {
    if (!space.free(slot)) return false;
    final start = _nearest(bodies[id]!, slot.center);
    final end = _nearest(slot, start);
    // Reserve the entire corridor so later labels cannot cut the leader.
    final corridor = Rect.fromPoints(start, end).inflate(.5).intersect(clip);
    if (!space.free(corridor, owner: id)) return false;
    final delta = end - start;
    _line(kind, id, start, end - delta / delta.distance);
    space.reserve(corridor);
    return true;
  }

  bool _callout(String id, _Caption caption, {required bool diamond}) {
    final body = bodies[id]!;
    final width = caption.size.width + (diamond ? 14 : 0);
    final height = caption.size.height;
    final kind = diamond ? 'entry' : 'component';
    for (final slot in space.candidates(body, width, height, below: !diamond)) {
      if (!_connect(id, slot, '$kind-leader')) continue;
      space.reserve(slot);
      if (diamond) _diamond(id, Offset(slot.left + 5, slot.center.dy));
      drawing.labels.add(
        caption.label(
          diamond ? 'entry-label' : 'component-dimensions',
          id,
          slot.topLeft + Offset(diamond ? 14 : 0, 0),
        ),
      );
      return true;
    }
    return false;
  }

  void _diamond(String id, Offset centre) {
    final corners = [
      centre + const Offset(-4, 0),
      centre + const Offset(0, 4),
      centre + const Offset(4, 0),
      centre + const Offset(0, -4),
    ];
    for (var i = 0; i < 4; i++) {
      _line('entry-unknown', id, corners[i], corners[(i + 1) % 4]);
    }
  }

  Iterable<Rect> _inside(
    Rect body,
    double width,
    double height,
    bool top,
  ) sync* {
    final room = body.deflate(2);
    if (room.width < width || room.height < height) return;
    final first = room.top, last = room.bottom - height;
    for (final y in [
      top ? first : last,
      top ? last : first,
      (first + last) / 2,
    ]) {
      for (final x in [
        room.center.dx - width / 2,
        room.left,
        room.right - width,
      ]) {
        yield Rect.fromLTWH(x, y, width, height);
      }
    }
  }

  bool _compact(String id) {
    final body = bodies[id]!;
    for (final slot in _inside(body, 9, 9, true)) {
      if (!space.free(slot, owner: id)) continue;
      space.reserve(slot);
      _diamond(id, slot.center);
      return true;
    }
    for (final slot in space.candidates(body, 9, 9)) {
      if (!_connect(id, slot, 'entry-leader')) continue;
      space.reserve(slot);
      _diamond(id, slot.center);
      return true;
    }
    return false;
  }

  bool _arrow(MountingPlacement p, bool top) {
    final id = p.id;
    final body = bodies[id]!;
    final scale = drawing._view.unitsPerMm;
    final edge = drawing._at(Vec2(0, top ? 0 : drawing.layout.heightMm)).dy;
    final envelope = _box(p.clearanceMm.expand(resolver.mountingBounds(p)!));
    final gap =
        top
            ? body.top - math.max(edge, clip.top)
            : math.min(edge, clip.bottom) - body.bottom;
    final kind = top ? 'entry-top' : 'entry-bottom';
    void draw(Rect slot) {
      final start = top ? slot.topCenter : slot.bottomCenter;
      final end = top ? slot.bottomCenter : slot.topCenter;
      _line(kind, id, start, end);
      for (final side in [-1, 1]) {
        _line(
          kind,
          id,
          end,
          end + Offset(side * slot.width / 2, (start.dy - end.dy) / 3),
        );
      }
      space.reserve(slot);
    }

    for (final length in {math.max(9.0, 14 * scale), 9.0}) {
      final width = math.min(8.0, length / 2);
      if (gap >= length + 3 && body.width >= width) {
        final slot = Rect.fromLTWH(
          body.center.dx - width / 2,
          top ? body.top - length - 3 : body.bottom + 3,
          width,
          length,
        );
        if (space.free(slot)) {
          draw(slot);
          return true;
        }
      }
      if (length <= body.height) {
        for (final x in [envelope.right + 3, envelope.left - 3 - width]) {
          final slot = Rect.fromLTWH(
            x,
            top ? body.top : body.bottom - length,
            width,
            length,
          );
          if (!_connect(id, slot, 'entry-leader')) continue;
          draw(slot);
          return true;
        }
      }
      for (final slot in _inside(body, width, length, top)) {
        if (!space.free(slot, owner: id)) continue;
        draw(slot);
        return true;
      }
    }
    return false;
  }

  void _legend() {
    final sheet = drawing._view.sheet;
    final area = frameContentUnits(
      sheet,
      layoutFrameGeometry(
        sheet.paperSizeMm,
        resolveSheetFrame(resolver.project, sheet),
      ),
    );
    final frame = Rect.fromLTWH(
      area.x,
      area.y,
      area.width,
      area.height,
    ).deflate(3);
    final outside = _CalloutSpace(frame);
    outside.reserve(clip);
    if (drawing._view.view.showSurfaceDimensions) {
      outside.reserve(
        Rect.fromLTWH(
          clip.left,
          clip.bottom,
          frame.width,
          mountingCaptionGap + 20,
        ),
      );
    }
    for (final area in graphics) {
      outside.reserve(area);
    }
    for (final p in drawing.visible) {
      final parts = fallback[p.id];
      if (parts == null) continue;
      final name = _name(p);
      final caption = _Caption([name, ...parts].join(' · '));
      final external = outside.legendSlot(clip, caption.size);
      final slot = external ?? space.legendSlot(bodies[p.id]!, caption.size);
      if (slot == null) {
        drawing.unplacedDesignation ??= name;
        continue;
      }
      (external != null ? outside : space).reserve(slot);
      drawing.labels.add(
        caption.label(
          'component-legend',
          p.id,
          slot.topLeft,
          outside: external != null,
        ),
      );
    }
  }
}

typedef _Obstacle = ({Rect bounds, String? owner});

class _CalloutSpace {
  _CalloutSpace(this.clip);
  final Rect clip;
  final _cells = <(int, int), List<_Obstacle>>{};
  final _large = <_Obstacle>[];

  Iterable<(int, int)> _keys(Rect r) sync* {
    for (var x = (r.left / 80).floor(); x <= (r.right / 80).floor(); x++) {
      for (var y = (r.top / 32).floor(); y <= (r.bottom / 32).floor(); y++) {
        yield (x, y);
      }
    }
  }

  void reserve(Rect bounds, {String? owner}) {
    final r = bounds.intersect(clip);
    if (r.isEmpty) return;
    final item = (bounds: r.inflate(2), owner: owner);
    if (r.width > 640 || r.height > 256) {
      _large.add(item);
      return;
    }
    for (final cell in _keys(item.bounds)) {
      (_cells[cell] ??= []).add(item);
    }
  }

  bool free(Rect r, {String? owner}) {
    if (r.left < clip.left ||
        r.right > clip.right ||
        r.top < clip.top ||
        r.bottom > clip.bottom) {
      return false;
    }
    bool blocked(_Obstacle o) =>
        (owner == null || o.owner != owner) && r.overlaps(o.bounds);
    return !_large.any(blocked) &&
        !_keys(r).any((key) => _cells[key]?.any(blocked) == true);
  }

  Iterable<Rect> candidates(
    Rect body,
    double width,
    double height, {
    bool below = false,
  }) sync* {
    if (width > clip.width || height > clip.height) return;
    final x =
        (body.center.dx - width / 2)
            .clamp(clip.left, clip.right - width)
            .toDouble();
    final y =
        (body.center.dy - height / 2)
            .clamp(clip.top, clip.bottom - height)
            .toDouble();
    if (below) {
      yield Rect.fromLTWH(x, body.bottom + 5, width, height);
      yield Rect.fromLTWH(x, body.top - height - 5, width, height);
    }
    for (final left in [body.right + 5, body.left - 5 - width]) {
      yield Rect.fromLTWH(left, y, width, height);
    }
    for (var i = 0; i < 12; i++) {
      final d = 5 + i * (height + 4);
      for (final top in [body.top - d - height, body.bottom + d]) {
        for (final left in [x, x - width - 4, x + width + 4]) {
          yield Rect.fromLTWH(left, top, width, height);
        }
      }
    }
  }

  Rect? legendSlot(Rect anchor, Size size) {
    final w = size.width, h = size.height;
    if (w > clip.width || h > clip.height) return null;
    final first = anchor.top.clamp(clip.top, clip.bottom - h).toDouble();
    final xs = {
      anchor.right + 6,
      anchor.left - w - 6,
      clip.left,
      clip.right - w,
    };
    for (final x in xs) {
      if (x < clip.left || x + w > clip.right) continue;
      for (final dir in [1, -1]) {
        for (
          var y = first;
          y >= clip.top && y + h <= clip.bottom;
          y += dir * (h + 4)
        ) {
          final slot = Rect.fromLTWH(x, y, w, h);
          if (free(slot)) return slot;
        }
      }
    }
    return null;
  }
}
