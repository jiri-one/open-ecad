// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

class _Caption {
  _Caption(this.text, {required bool designation}) {
    final painter = reportTextPainter(
      text,
      designation ? mountingLabelSize : CabinetGuides.labelSize,
      bold: designation,
    );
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

enum _Omission {
  designation('mounting_designation_omitted', Msg.mountMissingLabel),
  dimensions('mounting_dimensions_omitted', Msg.mountMissingDimensions),
  entry('mounting_entry_label_omitted', Msg.mountMissingEntry);

  const _Omission(this.code, this.message);
  final String code;
  final CoreText message;
}

class _DrawingObstacles {
  _DrawingObstacles(CabinetGuides drawing)
    : inside = _CalloutSpace(drawing._clip) {
    final view = drawing._view;
    final sheet = view.sheet;
    final language = drawing._resolver.project.documentLanguage;
    final geometry = layoutFrameGeometry(
      sheet.paperSizeMm,
      resolveSheetFrame(drawing._resolver.project, sheet),
    );
    Rect project(RectMm bounds) {
      final a = view.paper.fromPaperMm(bounds.topLeft);
      final b = view.paper.fromPaperMm(bounds.bottomRight);
      return Rect.fromLTRB(a.x, a.y, b.x, b.y);
    }

    final padding = math.max(
      2.0,
      math.max(
            drawing.minimumStroke,
            (geometry.strokesMm.firstOrNull?.widthMm ?? 0) /
                view.paper.mmPerUnit,
          ) /
          2,
    );
    frame = project(
      geometry.borderRectMm ?? geometry.paperRectMm,
    ).deflate(padding);
    outside = _CalloutSpace(frame)..reserve(drawing._clip);
    if (geometry.titleBlockRectMm case final title?) {
      final block = project(title);
      inside.reserve(block);
      outside.reserve(block);
    }
    if (view.view.showSurfaceDimensions) {
      final caption = reportTextPainter(
        mountingSurfaceCaption(drawing.layout, language),
        mountingCaptionSize,
      );
      outside.reserve(
        Offset(drawing._clip.left, drawing._clip.bottom + mountingCaptionGap) &
            caption.size,
      );
      caption.dispose();
    }
    for (final g in sheet.visibleGraphics(printing: true)) {
      final visual = DrawingVisual(
        g.stroke != null && g.strokeWidth < drawing.minimumStroke
            ? g.copyWith(strokeWidth: drawing.minimumStroke)
            : g,
        language: language,
      );
      for (final area in visual.inkAreas) {
        inside.reserve(area);
        outside.reserve(area);
      }
      visual.dispose();
    }
    for (final zone in drawing.layout.keepoutsMm) {
      inside.reserve(drawing._box(zone));
    }
    for (final line in drawing.lines) {
      if (line.kind == 'usable-area') {
        inside.reserve(drawing._stroke(line.a, line.b));
      }
    }
  }

  late final Rect frame;
  final _CalloutSpace inside;
  late final _CalloutSpace outside;
}

typedef _Leader = ({Offset start, Offset end});

class _CabinetCallouts {
  _CabinetCallouts(this.drawing)
    : underlay = _CalloutSpace(drawing._clip, base: drawing._background.inside);

  final CabinetGuides drawing;
  final _CalloutSpace underlay;
  late final space = _CalloutSpace(clip, base: underlay);
  final bodies = <String, Rect>{};
  final fallback = <String, Map<_Omission, String>>{};
  final compact = <String>{};
  ProjectResolver get resolver => drawing._resolver;
  String get language => resolver.project.documentLanguage;
  Rect get clip => drawing._clip;

  String _name(MountingPlacement p) =>
      resolver.fullDesignation(resolver.components[p.componentId]!);

  _Caption _measure(String text, {bool designation = false}) =>
      drawing._metrics[(text, designation)] ??= _Caption(
        text,
        designation: designation,
      );

  void layout(CabinetGuides? original, List<RectUnits> changed) {
    for (final p in drawing.visible) {
      final body = drawing._box(resolver.mountingBounds(p)!).intersect(clip);
      bodies[p.id] = body;
      space.reserve(body, owner: p.id);
    }
    for (final line in drawing.lines) {
      if (line.kind == 'clearance') {
        underlay.reserve(drawing._stroke(line.a, line.b), owner: line.id);
      }
    }
    final fresh =
        original == null ? drawing.visible : _reuse(original, changed);
    final external = <MountingPlacement>[];
    for (final p in fresh) {
      if (!_designation(p, inside: true)) external.add(p);
    }
    for (final label in drawing._railLabels.values.nonNulls) {
      if (!space.free(label.bounds)) continue;
      drawing.labels.add(label);
      space.reserve(label.bounds);
    }
    for (final rail in drawing.layout.rails) {
      if (mountingOverlap(rail.bounds, drawing._window)) {
        underlay.reserve(drawing._box(rail.bounds));
      }
    }
    for (final p in external) {
      if (!_designation(p, inside: false)) {
        _fallback(
          p.id,
          _Omission.designation,
          'X ${_mm(p.centerMm.x)}  Y ${_mm(p.centerMm.y)} mm',
        );
      }
    }
    if (drawing._view.view.showComponentDimensions) {
      for (final p in fresh) {
        final size = resolver.dimensionsFor(
          resolver.components[p.componentId]!,
        );
        final dimensions = '${_mm(size.width!)} × ${_mm(size.height!)}';
        final text = '$dimensions mm';
        if (!_callout(p.id, _measure(text), diamond: false)) {
          _fallback(p.id, _Omission.dimensions, text);
        }
      }
    }
    final pending = <String>[];
    for (final p in fresh) {
      final entry = resolver.mountingEntry(p);
      if (entry == null) continue;
      if (entry == CableEntry.unknown) {
        pending.add(p.id);
      } else {
        final top = entry == CableEntry.top;
        if (!_arrow(p, top)) {
          final t = translations(language);
          _fallback(
            p.id,
            _Omission.entry,
            '${t.cabinetEntry} · ${top ? t.cabinetEntryTop : t.cabinetEntryBottom}',
          );
        }
      }
    }
    if (pending.isNotEmpty) {
      final caption = _measure(Msg.mountEntryPending.render(language));
      for (final id in pending) {
        if (!_callout(id, caption, diamond: true)) {
          if (_compact(id)) compact.add(id);
          _fallback(id, _Omission.entry, caption.text);
        }
      }
    }
    if (fallback.isNotEmpty) _legend(fresh, preview: original != null);
  }

  List<MountingPlacement> _reuse(
    CabinetGuides original,
    List<RectUnits> changed,
  ) {
    final dirty = changed.map((b) => drawing._box(b).inflate(3)).toList();
    final keep =
        original.visible
            .toSet()
            .intersection(drawing.visible.toSet())
            .map((p) => p.id)
            .toSet();
    void touch(String id, Rect area) {
      if (keep.contains(id) && dirty.any(area.overlaps)) keep.remove(id);
    }

    for (final a in original.annotations) {
      touch(a.placementId, a.bounds);
      if (a.leaderStart case final start?) {
        touch(a.placementId, drawing._stroke(start, a.leaderEnd!));
      }
    }
    for (final l in original.labels) {
      if (l.kind != 'rail-label' && !l.outside) touch(l.id, l.bounds);
    }
    for (final l in original.lines) {
      if (foregroundGuide(l.kind)) touch(l.id, drawing._stroke(l.a, l.b));
    }
    for (final a in original.annotations) {
      if (!keep.contains(a.placementId)) continue;
      drawing.annotations.add(a);
      space.reserve(a.bounds);
      if (a.leaderStart case final start?) {
        space.reserve(drawing._stroke(start, a.leaderEnd!));
      }
    }
    for (final l in original.labels) {
      if (!keep.contains(l.id)) continue;
      drawing.labels.add(l);
      if (!l.outside) space.reserve(l.bounds);
    }
    for (final l in original.lines) {
      if (!foregroundGuide(l.kind) || !keep.contains(l.id)) continue;
      drawing.lines.add(l);
      space.reserve(drawing._stroke(l.a, l.b));
    }
    return drawing.visible.where((p) => !keep.contains(p.id)).toList();
  }

  void _fallback(String id, _Omission field, String text) {
    (fallback[id] ??= {})[field] = text;
  }

  bool _designation(MountingPlacement p, {required bool inside}) {
    final body = bodies[p.id]!;
    final name = _measure(_name(p), designation: true);
    final vertical = body.height > body.width;
    for (final rotated in inside ? [false, true] : [vertical, !vertical]) {
      final size = rotated ? name.size.flipped : name.size;
      bool place(Rect box, _Leader? leader) {
        drawing.annotations.add(
          MountingAnnotation(
            placementId: p.id,
            text: name.text,
            bounds: box,
            textSize: name.size,
            baseline: name.baseline,
            rotated: rotated,
            leaderStart: leader?.start,
            leaderEnd: leader?.end,
          ),
        );
        space.reserve(box);
        return true;
      }

      if (inside) {
        if (size.width + 4 > body.width + 1e-7 ||
            size.height + 4 > body.height + 1e-7) {
          continue;
        }
        final box = Rect.fromCenter(
          center: body.center,
          width: size.width,
          height: size.height,
        );
        if (space.free(box, owner: p.id)) return place(box, null);
      } else {
        for (final box in space.candidates(
          body,
          size.width,
          size.height,
          below: vertical,
        )) {
          final path = _leader(p.id, box);
          if (path != null) return place(box, path);
        }
      }
    }
    return false;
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

  _Leader? _leader(String id, Rect slot) {
    if (!space.free(slot)) return null;
    final start = _nearest(bodies[id]!, slot.center);
    final end = _nearest(slot, start);
    // Reserve the entire corridor so later labels cannot cut the leader.
    final corridor = drawing._stroke(start, end).intersect(clip);
    if (!space.free(corridor, owner: id)) return null;
    final delta = end - start;
    // PDF font ascenders can extend past the Flutter paragraph box.
    final gap = 2.5 + drawing.minimumStroke / 2;
    if (delta.distance <= gap) return null;
    space.reserve(corridor);
    return (start: start, end: end - delta * (gap / delta.distance));
  }

  bool _connect(String id, Rect slot, String kind) {
    final path = _leader(id, slot);
    if (path == null) return false;
    _line(kind, id, path.start, path.end);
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
    final envelope = drawing._box(
      p.clearanceMm.expand(resolver.mountingBounds(p)!),
    );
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

  void _marker(String id) {
    final body = bodies[id]!;
    for (final relaxed in [false, true]) {
      final side = math.min(6.0, body.shortestSide * (relaxed ? .3 : .4));
      for (final corner in [
        body.bottomRight,
        body.bottomLeft,
        body.topRight,
        body.topLeft,
      ]) {
        final dx = (body.center.dx - corner.dx).sign * side;
        final dy = (body.center.dy - corner.dy).sign * side;
        final a = corner + Offset(dx, dy * .2);
        final b = corner + Offset(dx * .2, dy);
        final ink = drawing._stroke(a, b).intersect(clip);
        if (space._blocker(ink, id, foregroundOnly: relaxed) != null) {
          continue;
        }
        _line('component-marker', id, a, b);
        space.reserve(ink);
        return;
      }
    }
  }

  void _legend(List<MountingPlacement> fresh, {required bool preview}) {
    final bg = drawing._background;
    final outside = _CalloutSpace(bg.frame, base: bg.outside);
    final inner = clip.intersect(bg.frame);
    for (final p in fresh) {
      final parts = fallback[p.id];
      if (parts == null) continue;
      bool place(Iterable<String> values) {
        final caption = _measure([_name(p), ...values].join(' · '));
        final external = outside.legendSlot(caption.size);
        final slot = external ?? space.legendSlot(caption.size, limit: inner);
        if (slot == null) return false;
        (external != null ? outside : space).reserve(slot);
        drawing.labels.add(
          caption.label(
            'component-legend',
            p.id,
            slot.topLeft,
            outside: external != null,
          ),
        );
        return true;
      }

      if (!preview && place(parts.values)) continue;
      var marked = false;
      for (final part in parts.entries) {
        if (!preview && parts.length > 1 && place([part.value])) continue;
        if (!marked &&
            (part.key != _Omission.entry || !compact.contains(p.id))) {
          _marker(p.id);
          marked = true;
        }
        if (preview) continue;
        final view = drawing._view.view;
        drawing.warnings.add(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            code: part.key.code,
            sheetId: drawing._view.sheet.id,
            componentId: p.componentId,
            layoutId: drawing.layout.id,
            text: Msg.mountViewOmission(
              part.key.message,
              drawing.layout.name,
              view.originMm.x,
              view.originMm.y,
              view.scaleDenominator,
            ),
          ),
        );
      }
    }
  }
}

typedef _Obstacle = ({Rect bounds, String? owner});

class _CalloutSpace {
  _CalloutSpace(this.clip, {this.base});
  final _CalloutSpace? base;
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

  bool free(Rect r, {String? owner}) =>
      r.left >= clip.left &&
      r.right <= clip.right &&
      r.top >= clip.top &&
      r.bottom <= clip.bottom &&
      _blocker(r, owner) == null;

  Rect? _blocker(Rect r, String? owner, {bool foregroundOnly = false}) {
    // An inset mark can share the footprint of a rail hidden by the body.
    final fixed = foregroundOnly ? null : base?._blocker(r, owner);
    bool blocks(_Obstacle o) =>
        (owner == null || o.owner != owner) &&
        r.overlaps(foregroundOnly ? o.bounds.deflate(2) : o.bounds);
    if (fixed != null) return fixed;
    for (final o in _large) {
      if (blocks(o)) {
        return o.bounds;
      }
    }
    for (var x = (r.left / 80).floor(); x <= (r.right / 80).floor(); x++) {
      for (var y = (r.top / 32).floor(); y <= (r.bottom / 32).floor(); y++) {
        final entries = _cells[(x, y)];
        if (entries == null) continue;
        for (final o in entries) {
          if (blocks(o)) {
            return o.bounds;
          }
        }
      }
    }
    return null;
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

  final _failed = <double, double>{};

  Rect? legendSlot(Size size, {Rect? limit}) {
    final frame = limit ?? clip;
    final w = size.width, h = size.height;
    if (w > frame.width ||
        h > frame.height ||
        w >= (_failed[h] ?? double.infinity)) {
      return null;
    }
    // A row can only gain space when the bottom edge of a blocker is passed.
    var y = frame.top;
    while (y + h <= frame.bottom) {
      var next = double.infinity;
      var x = frame.left;
      while (x + w <= frame.right) {
        final r = Rect.fromLTWH(x, y, w, h);
        final obstruction = _blocker(r, null);
        if (obstruction == null) return r;
        next = math.min(next, obstruction.bottom);
        x = obstruction.right;
      }
      y = next;
    }
    _failed[h] = w;
    return null;
  }
}
