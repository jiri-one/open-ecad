// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

extension on LabelLayout {
  GuideLabel label(
    String kind,
    String id,
    Offset origin, {
    bool outside = false,
    double? ring,
    bool vertical = false,
    bool backed = false,
  }) => GuideLabel(
    kind,
    id,
    this,
    vertical ? origin + Offset(0, size.width) : origin,
    vertical: vertical,
    backed: backed,
    bounds: origin & (vertical ? size.flipped : size),
    outside: outside,
    ring: ring,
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
    if (view.view.showSurfaceDimensions) {
      final caption = reportTextPainter(
        mountingSurfaceCaption(drawing.layout, language, view.view.projection),
        mountingCaptionSize,
      );
      outside.reserve(
        Offset(
              view.view.viewport.x,
              view.view.viewport.y +
                  view.view.viewport.height +
                  mountingCaptionGap,
            ) &
            caption.size,
      );
      caption.dispose();
    }
    for (final area in printObstacles(
      sheet,
      geometry,
      language: language,
      minimumStroke: drawing.minimumStroke,
    )) {
      inside.reserve(area);
      outside.reserve(area);
    }
    if (view.view.projection.holesOnly) return;
    for (final zone in drawing.layout.keepoutsMm) {
      inside.reserve(drawing._box(zone));
    }
    for (final line in drawing._lines) {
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

class _PrintableBody {
  static const textMargin = .6;

  _PrintableBody(Rect visible, double border, this.id, this.space)
    : bounds = visible.deflate(border) {
    if (!visible.isEmpty) space.reserve(visible.inflate(border), owner: id);
  }

  final Rect bounds;
  final String id;
  final _CalloutSpace space;

  // A body may overlap several neighbours, leaving a non-rectangular interior.
  Rect? fit(Rect ink, {bool overBackground = false}) {
    if (ink.left < bounds.left ||
        ink.right > bounds.right ||
        ink.top < bounds.top ||
        ink.bottom > bounds.bottom) {
      return null;
    }
    return space._blocker(ink, id, foregroundOnly: overBackground) == null
        ? ink
        : null;
  }
}

class _CabinetCallouts {
  _CabinetCallouts(this.drawing)
    : underlay = _CalloutSpace(drawing._clip, base: drawing._background.inside);

  final CabinetGuides drawing;
  final _CalloutSpace underlay;
  late final outside = _CalloutSpace(
    drawing._background.frame,
    base: drawing._background.outside,
  );
  late final space = _CalloutSpace(clip, base: underlay);
  Map<String, Rect> get bodies => drawing._bodies;
  final fallback = <String, Map<_Omission, String>>{};
  final entryNumbers = <String, GuideLabel?>{};
  final printable = <String, _PrintableBody>{};
  ProjectResolver get resolver => drawing._resolver;
  String get language => resolver.project.documentLanguage;
  Rect get clip => drawing._clip;

  late final _printed =
      PrintedDocument(resolver.project).sheet(drawing._view.sheet).fields;
  String _name(MountingPlacement p) => _printed.mounting(p)!.text;

  LabelLayout _measure(
    String text, {
    bool designation = false,
    double fontSize = CabinetGuides.labelSize,
  }) {
    final size = designation ? mountingLabelSize : fontSize;
    return drawing._metrics[(text, designation, size)] ??= LabelLayout(
      text,
      size,
      bold: designation,
    );
  }

  Iterable<void> layout(
    CabinetGuides? original,
    List<RectUnits> changed,
  ) sync* {
    for (final p in drawing.visible) {
      yield null;
      printable[p.id] = _PrintableBody(
        bodies[p.id]!,
        drawing._border,
        p.id,
        space,
      );
    }
    for (final line in drawing._lines) {
      yield null;
      if (line.kind == 'cabinet-wire' || line.kind == 'duct-full') {
        space.reserve(drawing._stroke(line.a, line.b));
      }
      if (line.kind == 'clearance') {
        underlay.reserve(drawing._stroke(line.a, line.b), owner: line.id);
      }
    }
    late List<_MechanicalNote> notes;
    for (final step in _prepareMechanics(original, changed)) {
      if (step != null) notes = step;
      yield null;
    }
    final fresh =
        original == null ? drawing.visible : _reuse(original, changed);
    final pending = <MountingPlacement>[];
    for (final p in fresh) {
      yield null;
      final entry = resolver.mountingEntry(p);
      if (entry == null) continue;
      if (_entryMark(p, entry)) {
        if (entry == CableEntry.unknown) pending.add(p);
        continue;
      }
      final index = _marker(p, preview: original != null);
      entryNumbers[p.id] = index;
      if (original == null) {
        drawing._omit(
          'mounting_entry_mark_omitted',
          Msg.mountMissingEntryMark,
          componentId: p.componentId,
          index: index?.text,
        );
      }
      final t = translations(language);
      _fallback(
        p.id,
        _Omission.entry,
        entry == CableEntry.unknown
            ? Msg.mountEntryPending.render(language)
            : '${t.cabinetEntry} · ${entry == CableEntry.top ? t.cabinetEntryTop : t.cabinetEntryBottom}',
      );
    }
    final external = <MountingPlacement>[];
    for (final p in fresh) {
      yield null;
      if (!_designation(p, inside: true)) external.add(p);
    }
    for (final e in drawing._railLabels.entries) {
      yield null;
      final label = e.value;
      if (label == null || !space.free(label.bounds)) {
        if (original == null) {
          drawing._omit(
            'mounting_rail_label_omitted',
            Msg.mountMissingRailLabel(e.key.name),
            railId: e.key.id,
          );
        }
        continue;
      }
      drawing._labels.add(label);
      space.reserve(label.bounds);
    }
    if (!drawing._view.view.projection.holesOnly) {
      for (final rail in drawing.layout.rails) {
        yield null;
        if (mountingOverlap(rail.bounds, drawing._window)) {
          underlay.reserve(drawing._box(rail.bounds));
        }
      }
    }
    yield* _placeMechanics(notes, preview: original != null);
    for (final p in external) {
      yield null;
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
        yield null;
        final size = resolver.dimensionsFor(
          resolver.components[p.componentId]!,
        );
        final dimensions = '${_mm(size.width!)} × ${_mm(size.height!)}';
        final text = '$dimensions mm';
        if (!_callout(p.id, _measure(text), entry: false)) {
          _fallback(p.id, _Omission.dimensions, text);
        }
      }
    }
    for (final p in pending) {
      yield null;
      final caption = _measure(Msg.mountEntryPending.render(language));
      if (!_callout(p.id, caption, entry: true)) {
        _fallback(p.id, _Omission.entry, caption.text);
      }
    }
    if (fallback.isNotEmpty) {
      yield* _legend(fresh, preview: original != null);
    }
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
    for (final l in original._partLabels) {
      if (!l.outside) touch(l.id, l.ink(drawing._markStroke));
    }
    for (final l in original._partLines) {
      if (keep.contains(l.id)) {
        touch(l.id, drawing._stroke(l.a, l.b));
      }
    }
    for (final clip in original._clips.entries) {
      if (keep.contains(clip.key.$2)) drawing._clips[clip.key] = clip.value;
    }
    for (final a in original.annotations) {
      if (!keep.contains(a.placementId)) continue;
      drawing.annotations.add(a);
      space.reserve(a.bounds);
      if (a.leaderStart case final start?) {
        space.reserve(drawing._stroke(start, a.leaderEnd!));
      }
    }
    for (final l in original._partLabels) {
      if (!keep.contains(l.id)) continue;
      drawing._labels.add(l);
      if (!l.outside) space.reserve(l.ink(drawing._markStroke));
    }
    for (final l in original._partLines) {
      if (!keep.contains(l.id)) continue;
      drawing._lines.add(l);
      space.reserve(drawing._stroke(l.a, l.b));
    }
    return drawing.visible.where((p) => !keep.contains(p.id)).toList();
  }

  void _fallback(String id, _Omission field, String text) {
    (fallback[id] ??= {})[field] = text;
  }

  bool _designation(MountingPlacement p, {required bool inside}) {
    final body = bodies[p.id]!;
    if (body.isEmpty) return false;
    final name = _measure(_name(p), designation: true);
    final vertical = body.height > body.width;
    for (final rotated in inside ? [false, true] : [vertical, !vertical]) {
      final size = rotated ? name.size.flipped : name.size;
      bool place(Rect box, _Leader? leader) {
        drawing.annotations.add(
          MountingAnnotation(
            placementId: p.id,
            layout: name,
            bounds: box,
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
        if (printable[p.id]!.fit(box.inflate(1)) != null) {
          return place(box, null);
        }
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
    drawing._lines.add((kind: kind, id: id, a: a, b: b, dashed: false));
  }

  Offset _nearest(Rect target, Offset at) => Offset(
    at.dx.clamp(target.left, target.right).toDouble(),
    at.dy.clamp(target.top, target.bottom).toDouble(),
  );

  _Leader? _leader(String id, Rect slot, {Rect? anchor, bool round = false}) {
    final body = anchor ?? bodies[id]!;
    if (body.isEmpty || !space.free(slot)) return null;
    final deltaToSlot = slot.center - body.center;
    final start =
        round
            ? body.center +
                deltaToSlot * (body.width / (2 * deltaToSlot.distance))
            : _nearest(body, slot.center);
    if (!clip.inflate(1e-6).contains(start)) return null;
    final end = _nearest(slot, start);
    // Reserve the entire corridor so later labels cannot cut the leader.
    final corridor = drawing._stroke(start, end).intersect(clip);
    if (!space.free(corridor, owner: id, leader: true)) return null;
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

  bool _callout(String id, LabelLayout caption, {required bool entry}) {
    final kind = entry ? 'entry' : 'component';
    for (final slot in space.candidates(
      bodies[id]!,
      caption.size.width,
      caption.size.height,
      below: !entry,
    )) {
      if (!_connect(id, slot, '$kind-leader')) continue;
      space.reserve(slot);
      drawing._labels.add(
        caption.label(
          entry ? 'entry-label' : 'component-dimensions',
          id,
          slot.topLeft,
        ),
      );
      return true;
    }
    return false;
  }

  Iterable<Rect> _insets(
    String id,
    String kind,
    Size size, {
    bool? top,
    double inset = 2,
  }) sync* {
    final area = printable[id]!;
    final room = area.bounds.deflate(
      math.max(0, inset - drawing._border) + .05,
    );
    if (room.width < size.width || room.height < size.height) return;
    for (final y in [
      if (top != false) room.top,
      if (top != true) room.bottom - size.height,
      if (top == null) room.center.dy - size.height / 2,
    ]) {
      for (final x in [
        room.center.dx - size.width / 2,
        room.left,
        room.right - size.width,
      ]) {
        final slot = Offset(x, y) & size;
        // The opaque component covers rails and printed graphics beneath it.
        final crop = area.fit(slot.inflate(.04), overBackground: true);
        if (crop == null) continue;
        drawing._clips[(kind, id)] = crop;
        yield slot;
      }
    }
  }

  bool _entryMark(MountingPlacement p, CableEntry entry) {
    final id = p.id;
    final body = bodies[id]!;
    final kind = 'entry-${entry.name}';
    final stroke = drawing._markStroke;
    if (entry == CableEntry.unknown) {
      for (final side in [8.0, 6.0]) {
        final slot = _insets(id, kind, Size.square(side + stroke)).firstOrNull;
        if (slot == null) continue;
        final mark = slot.deflate(stroke / 2);
        final corners = [
          mark.centerLeft,
          mark.bottomCenter,
          mark.centerRight,
          mark.topCenter,
        ];
        for (var i = 0; i < 4; i++) {
          _line(kind, id, corners[i], corners[(i + 1) % 4]);
        }
        space.reserve(slot);
        return true;
      }
      return false;
    }
    final top = entry == CableEntry.top;
    final full = drawing._box(resolver.mountingBounds(p)!);
    if (top ? full.top < body.top - 1e-6 : full.bottom > body.bottom + 1e-6) {
      return false;
    }
    for (final length in [10.0, 7.0]) {
      final slot =
          _insets(
            id,
            kind,
            Size(length * .6 + stroke, length + stroke),
            top: top,
          ).firstOrNull;
      if (slot == null) continue;
      final mark = slot.deflate(stroke / 2);
      final start = top ? mark.topCenter : mark.bottomCenter;
      final end = top ? mark.bottomCenter : mark.topCenter;
      _line(kind, id, start, end);
      for (final side in [-1, 1]) {
        _line(
          kind,
          id,
          end,
          end + Offset(side * mark.width / 2, (start.dy - end.dy) / 3),
        );
      }
      space.reserve(slot);
      return true;
    }
    return false;
  }

  GuideLabel? _marker(MountingPlacement p, {required bool preview}) {
    final id = p.id;
    const kind = 'component-index';
    final text = drawing._indices[id]!;
    for (final size in [CabinetGuides.labelSize, 6.0]) {
      final caption = _measure(text, fontSize: size);
      final stroke = drawing._markStroke;
      final radius =
          caption.size.bottomRight(Offset.zero).distance / 2 + stroke / 2 + .5;
      final slot =
          _insets(
            id,
            kind,
            Size.square(radius * 2 + stroke),
            inset: 0,
          ).firstOrNull;
      if (slot == null) continue;
      final key = caption.label(
        kind,
        id,
        slot.center - caption.size.center(Offset.zero),
        ring: radius,
      );
      drawing._labels.add(key);
      space.reserve(slot);
      return key;
    }
    if (!preview) {
      drawing._omit(
        'mounting_marker_omitted',
        Msg.mountMissingIndex,
        componentId: p.componentId,
      );
    }
    final side = math.min(6.0, bodies[id]!.shortestSide - 2.4);
    final stroke = drawing._markStroke;
    if (side > stroke + 1) {
      final slot =
          _insets(
            id,
            'component-marker',
            Size.square(side),
            inset: 1.15,
          ).firstOrNull;
      if (slot != null) {
        final mark = slot.deflate(stroke / 2);
        _line('component-marker', id, mark.bottomLeft, mark.topRight);
        space.reserve(slot);
      }
    }
    return null;
  }

  Iterable<void> _legend(
    List<MountingPlacement> fresh, {
    required bool preview,
  }) sync* {
    final bg = drawing._background;
    final inner = clip.intersect(bg.frame);
    for (final p in fresh) {
      yield null;
      final parts = fallback[p.id];
      if (parts == null) continue;
      final key =
          entryNumbers.containsKey(p.id)
              ? entryNumbers[p.id]
              : _marker(p, preview: preview);
      if (preview) continue;
      final diameter = key?.ink(drawing._markStroke).width ?? 0;
      final gutter = key == null ? 0.0 : diameter + 3;
      bool place(Iterable<String> values) {
        final caption = _measure([_name(p), ...values].join(' · '));
        final size = Size(
          caption.size.width + gutter,
          math.max(diameter, caption.size.height),
        );
        final external = outside.legendSlot(size);
        final slot = external ?? space.legendSlot(size, limit: inner);
        if (slot == null) return false;
        (external != null ? outside : space).reserve(slot);
        if (key != null) {
          final number = _measure(key.text, fontSize: key.layout.fontSize);
          final centre = slot.centerLeft + Offset(diameter / 2, 0);
          drawing._labels.add(
            number.label(
              'component-legend-index',
              p.id,
              centre - number.size.center(Offset.zero),
              ring: key.ring,
              outside: external != null,
            ),
          );
        }
        drawing._labels.add(
          caption.label(
            'component-legend',
            p.id,
            slot.centerLeft + Offset(gutter, -caption.size.height / 2),
            outside: external != null,
          ),
        );
        return true;
      }

      if (place(parts.values)) continue;
      // A printed key identifies a single row even when only some fields fit.
      final retained = parts.entries.toList();
      while (retained.isNotEmpty) {
        retained.removeLast();
        if (retained.isNotEmpty && place(retained.map((e) => e.value))) break;
      }
      for (final field in parts.keys.skip(retained.length)) {
        if (retained.isNotEmpty && field == _Omission.designation) continue;
        drawing._omit(
          field.code,
          field.message,
          componentId: p.componentId,
          index: key?.text,
        );
      }
    }
  }
}

typedef _Obstacle = ({Rect bounds, String? owner, _Trace? trace});

class _CalloutSpace {
  _CalloutSpace(this.clip, {this.base});
  final _CalloutSpace? base;
  final shared = <(_CalloutSpace, Set<String>?)>[];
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

  void reserve(Rect bounds, {String? owner, _Trace? trace}) {
    final r = bounds.intersect(clip);
    if (r.isEmpty) return;
    final item = (bounds: r.inflate(2), owner: owner, trace: trace);
    if (r.width > 640 || r.height > 256) {
      _large.add(item);
      return;
    }
    for (final cell in _keys(item.bounds)) {
      (_cells[cell] ??= []).add(item);
    }
  }

  Iterable<String> objectsUnder(Rect area) sync* {
    bool blocks(_Obstacle o) =>
        o.owner != null &&
        o.bounds.overlaps(area) &&
        o.trace?.intersects(area) == true;
    for (final o in _large) {
      if (blocks(o)) yield o.owner!;
    }
    for (final cell in _keys(area)) {
      for (final o in _cells[cell] ?? const <_Obstacle>[]) {
        if (blocks(o)) yield o.owner!;
      }
    }
  }

  bool free(Rect r, {String? owner, bool leader = false}) =>
      r.left >= clip.left &&
      r.right <= clip.right &&
      r.top >= clip.top &&
      r.bottom <= clip.bottom &&
      _blocker(r, owner, leader: leader) == null;

  Rect? _blocker(
    Rect r,
    String? owner, {
    bool foregroundOnly = false,
    bool leader = false,
    Set<String>? except,
    _Trace? trace,
  }) {
    for (final (layer, replaced) in shared) {
      final hit = layer._blocker(
        r,
        owner,
        except: replaced,
        trace: trace,
        leader: leader,
        foregroundOnly: foregroundOnly,
      );
      if (hit != null) return hit;
    }
    // An inset mark can share the footprint of a rail hidden by the body.
    final fixed =
        foregroundOnly ? null : base?._blocker(r, owner, trace: trace);
    bool blocks(_Obstacle o) {
      if (owner != null && o.owner == owner ||
          except?.contains(o.owner) == true) {
        return false;
      }
      if (!r.overlaps(o.bounds)) return false;
      if (trace != null) {
        return o.trace == null
            ? trace.intersects(o.bounds.deflate(2))
            : trace.touches(o.trace!);
      }
      if (o.trace case final line?) {
        return line.intersects(foregroundOnly ? r : r.inflate(2));
      }
      if (foregroundOnly) return r.overlaps(o.bounds.deflate(2));
      // A leader needs the stroke clearance, without the extra text margin.
      if (leader && o.owner != null) {
        return r.overlaps(o.bounds.deflate(_PrintableBody.textMargin));
      }
      return true;
    }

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
    final sides = [body.right + 5, body.left - 5 - width];
    for (final left in sides) {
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
    for (final top in [body.top, body.bottom - height]) {
      if (top < clip.top + 2 || top + height > clip.bottom - 2) continue;
      for (final left in sides) {
        yield Rect.fromLTWH(left, top, width, height);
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
