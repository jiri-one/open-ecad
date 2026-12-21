// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

enum _NoteKind { measure, opening, busbar }

class _MechanicalNote {
  _MechanicalNote(
    this.kind,
    this.id,
    this.index,
    this.anchor,
    this.text, {
    this.vertical = false,
    this.normal,
    this.details,
    this.hole,
  });
  final _NoteKind kind;
  String get legendKind => '${kind.name}-legend';
  String get warningCode => 'mounting_${kind.name}_label_omitted';
  final String id, index, text;
  final String? details;
  final Rect anchor;
  final Offset? normal;
  final bool vertical;
  final DrillingPoint? hole;
  final options = <String, List<GuideLabel>>{};
  LabelLayout? legendLayout;
  GuideLabel? legend;

  bool samePosition(_MechanicalNote other) =>
      kind == other.kind &&
      index == other.index &&
      text == other.text &&
      details == other.details &&
      anchor == other.anchor &&
      normal == other.normal &&
      vertical == other.vertical &&
      hole == null;
}

class _MechanicalInk {
  final lines = <GuideLine>[];
  final circles = <GuideCircle>[];
  final labels = <GuideLabel>[];
  final _passes = <(bool?, bool?), Picture>{};
  (Color, Color)? _palette;

  void paint(
    Canvas canvas,
    CabinetGuides guides,
    Color ink,
    Color muted,
    bool? entries, {
    bool? outside,
  }) {
    if (outside == null ? lines.isEmpty && circles.isEmpty : labels.isEmpty) {
      return;
    }
    if (_palette != (ink, muted)) {
      for (final picture in _passes.values) {
        picture.dispose();
      }
      _passes.clear();
      _palette = (ink, muted);
    }
    Picture record() {
      final recorder = PictureRecorder();
      final target = Canvas(recorder);
      if (outside == null) {
        guides._paintLines(target, ink, muted, entries, lines, circles);
      } else {
        guides._paintLabels(target, ink, muted, entries, outside, labels);
      }
      return recorder.endRecording();
    }

    canvas.drawPicture(_passes[(entries, outside)] ??= record());
  }
}

class _NoteTile extends _MechanicalInk {
  final notes = <(_MechanicalNote, Rect)>[];
  Rect bounds = Rect.zero;

  void add(_MechanicalNote note, Rect area, List<GuideLabel> captions) {
    bounds = notes.isEmpty ? area : bounds.expandToInclude(area);
    notes.add((note, area));
    labels.addAll(captions);
  }
}

class _FixedMechanics extends _MechanicalInk {
  _FixedMechanics(CabinetGuides drawing)
    : layout = drawing.layout,
      view = drawing._view.view,
      language = drawing._resolver.project.documentLanguage,
      stroke = drawing._lineWidth,
      fonts = drawing._fonts,
      strokes = _CalloutSpace(drawing._clip);

  static final cache = Expando<_FixedMechanics>();
  final MountingLayout layout;
  final MountingView view;
  final String language;
  final double stroke;
  final ExportFonts? fonts;
  final _CalloutSpace strokes;
  late final spans = _CalloutSpace(strokes.clip);
  final notes = <_MechanicalNote>[];
  final warnings = <Diagnostic>[];
  final owners = <String, MountingAnchor?>{};
  final omissions = <_MechanicalNote>[];
  final holes = <String, (DrillingPoint, String)>{};
  late final hardware = _CalloutSpace(strokes.clip);
  late final plan = _CalloutSpace(strokes.clip)
    ..shared.addAll([(strokes, null), (hardware, null)]);

  bool _sameAnchors(MountingLayout other) {
    if (owners.isEmpty) return true;
    final anchors = MountingGeometry(other).anchors;
    return owners.entries.every((e) => e.value == anchors[e.key]);
  }

  bool matches(CabinetGuides drawing) =>
      identical(view, drawing._view.view) &&
      identical(fonts, drawing._fonts) &&
      stroke == drawing._lineWidth &&
      language == drawing._resolver.project.documentLanguage &&
      layout.id == drawing.layout.id &&
      layout.name == drawing.layout.name &&
      layout.widthMm == drawing.layout.widthMm &&
      layout.heightMm == drawing.layout.heightMm &&
      listEquals(layout.rails, drawing.layout.rails) &&
      listEquals(layout.keepoutsMm, drawing.layout.keepoutsMm) &&
      layout.marginsMm == drawing.layout.marginsMm &&
      _sameAnchors(drawing.layout) &&
      listEquals(layout.openings, drawing.layout.openings) &&
      listEquals(layout.busbars, drawing.layout.busbars) &&
      listEquals(layout.measures, drawing.layout.measures);
}

class _MechanicalLayer {
  _MechanicalLayer(this.fixed);
  final _FixedMechanics fixed;
  late _MechanicalInk ink;
  final detached = <GuideLabel>[];
  final covered = <String>{};
  final omissions = <_MechanicalNote>[];
  final labels = <_MechanicalNote, List<GuideLabel>>{};
  final tiles = <(int, int), _NoteTile>{};
  late final captions = _CalloutSpace(fixed.strokes.clip);

  void indexNotes(CabinetGuides drawing) {
    if (tiles.isNotEmpty) return;
    for (final note in fixed.notes) {
      if (covered.contains(note.id)) continue;
      var area = note.anchor.inflate(.5);
      void reserve(Rect r) {
        captions.reserve(r, owner: note.id);
        area = area.expandToInclude(r);
      }

      final placed = labels[note] ?? const <GuideLabel>[];
      for (final label in placed) {
        if (!label.outside) reserve(label.ink(drawing._markStroke));
      }
      for (final choices in note.options.values) {
        for (final option in choices) {
          area = area.expandToInclude(option.ink(drawing._markStroke));
        }
      }
      final point = note.anchor.center;
      final tile = ((point.dx / 128).floor(), (point.dy / 64).floor());
      (tiles[tile] ??= _NoteTile()).add(note, area, placed);
    }
  }
}

extension _MechanicalDrawing on _CabinetCallouts {
  Iterable<List<_MechanicalNote>?> _prepareMechanics(
    CabinetGuides? original,
    List<RectUnits> changed,
  ) sync* {
    if (original != null) {
      final layer = drawing._mechanics = original._mechanics;
      final notes = _movedMechanics(layer, changed);
      if (original._side case final l?) {
        drawing._labels.add(l);
        if (!l.outside) space.reserve(l.bounds);
      }
      yield notes;
      return;
    }
    final view = drawing._view.view;
    final sheet = drawing._view.sheet;
    final projection = view.projection;
    final cached = _FixedMechanics.cache[sheet];
    final _FixedMechanics fixed;
    if (cached != null && cached.matches(drawing)) {
      fixed = cached;
      drawing.warnings.addAll(fixed.warnings);
    } else {
      fixed = _FixedMechanics(drawing);
      fixed.plan.shared.add((drawing._background.inside, null));
      final first = drawing._lines.length;
      final warnings = drawing.warnings.length;
      for (final _ in _drawFixed(fixed)) {
        yield null;
      }
      if (cached != null &&
          cached.fonts == fixed.fonts &&
          cached.stroke == fixed.stroke) {
        final previous = {for (final n in cached.notes) n.id: n};
        for (final (i, n) in fixed.notes.indexed) {
          final old = previous[n.id];
          if (old != null && n.samePosition(old)) fixed.notes[i] = old;
        }
      }
      fixed.lines.addAll(drawing._lines.skip(first));
      fixed.circles.addAll(drawing._circles);
      fixed.warnings.addAll(drawing.warnings.skip(warnings));
      drawing._lines.removeRange(first, drawing._lines.length);
      drawing._circles.clear();
      if (!projection.holesOnly) _FixedMechanics.cache[sheet] = fixed;
    }
    fixed.plan.shared.clear();
    final layer = drawing._mechanics = _MechanicalLayer(fixed);
    // Moved parts affect only the strokes under their new footprints.
    for (final body in bodies.entries) {
      yield null;
      final r = body.value.inflate(math.max(1.2, drawing.minimumStroke) / 2);
      for (final id in fixed.strokes.objectsUnder(r)) {
        if (fixed.holes[id]?.$1.opening.ownerId != body.key) {
          layer.covered.add(id);
        }
      }
    }
    space.shared.add((fixed.strokes, layer.covered));
    if (projection.holesOnly ||
        projection.mirrored && !view.showSurfaceDimensions) {
      _title(mountingViewTitle(projection, language));
    }
    if (layer.covered.isEmpty) {
      yield fixed.notes;
      return;
    }
    final visible = <_MechanicalNote>[];
    for (final note in fixed.notes) {
      yield null;
      if (!layer.covered.contains(note.id)) {
        visible.add(note);
        continue;
      }
      drawing._omit(
        'mounting_measure_overlap',
        Msg.mountMeasureOverlap,
        mechanicalId: note.id,
        index: note.index,
      );
      layer.omissions.add(
        _MechanicalNote(
          _NoteKind.measure,
          note.id,
          note.index,
          note.anchor,
          note.details!,
        ),
      );
    }
    for (final id in layer.covered) {
      if (fixed.holes[id] case (final hole, final index)) {
        drawing._omit(
          'mounting_opening_overlap',
          Msg.mountHoleOverlap,
          mechanicalId: id,
          index: index,
        );
        drawing._omit(
          'mounting_opening_center_overlap',
          Msg.mountHoleCentreOverlap,
          mechanicalId: id,
          index: index,
        );
        layer.omissions.add(_holeNote(hole, index));
      }
    }
    yield visible;
  }

  bool _barVisible(Busbar b, int i) {
    if (!mountingOverlap(b.envelope, drawing._window)) return false;
    final inView = drawing._box(b.envelope).intersect(drawing._viewport);
    final printed = inView.intersect(clip);
    if (printed != inView) {
      drawing._omit(
        'mounting_busbar_clipped',
        Msg.mountBarClipped,
        mechanicalId: b.id,
        index: 'B${i + 1}',
      );
    }
    return !printed.isEmpty;
  }

  Iterable<void> _drawFixed(_FixedMechanics layer) sync* {
    final view = drawing._view.view;
    final projection = view.projection;
    final layout = drawing.layout;
    if (!projection.holesOnly) {
      for (final (i, b) in layout.busbars.indexed) {
        yield null;
        if (!_barVisible(b, i)) continue;
        drawing._outline('busbar', b.id, b.bounds);
        if ((b.clearanceMm ?? 0) > 0) {
          drawing._outline('busbar-clearance', b.id, b.envelope, dashed: true);
        }
        final area = drawing._box(b.envelope);
        final depth = b.thicknessMm;
        final spec =
            '${b.conductor} · ${_mm(b.lengthMm)} × ${_mm(b.widthMm)} × ${depth == null ? '?' : _mm(depth)} mm';
        final visibleBar = area.intersect(clip);
        final point =
            b.vertical ? visibleBar.centerRight : visibleBar.topCenter;
        layer.notes.add(
          _MechanicalNote(
            _NoteKind.busbar,
            b.id,
            'B${i + 1}',
            Rect.fromPoints(point, point),
            spec,
            vertical: b.vertical,
            normal: b.vertical ? const Offset(1, 0) : const Offset(0, -1),
          ),
        );
      }
    }
    final surface = drawing._box(
      RectUnits(x: 0, y: 0, width: layout.widthMm, height: layout.heightMm),
    );
    for (final (a, b) in [
      (surface.topLeft, surface.topRight),
      (surface.topRight, surface.bottomRight),
      (surface.bottomRight, surface.bottomLeft),
      (surface.bottomLeft, surface.topLeft),
    ]) {
      final border = _Trace(a, b, math.max(1.2, drawing.minimumStroke) / 2);
      layer.hardware.reserve(border.bounds, trace: border);
    }
    for (final l in drawing._lines) {
      if (l.kind == 'clearance' || l.kind.startsWith('busbar')) continue;
      final ink = _Trace.line(l, layer.stroke);
      layer.hardware.reserve(ink.bounds, trace: ink, owner: l.id);
    }
    final geometry = MountingGeometry(layout);
    for (final (i, opening) in layout.openings.indexed) {
      yield null;
      if (opening.ownerId case final owner?) {
        layer.owners[owner] = geometry.anchors[owner];
      }
      final h = geometry.resolve(opening);
      if (h != null) _cutout(layer, h, i);
    }
    if (view.showMeasures) {
      for (final (i, m) in layout.measures.indexed) {
        yield null;
        _dimension(layer, m, i);
      }
    }
    if (!projection.holesOnly) {
      for (final b in layout.busbars) {
        layer.strokes.reserve(drawing._box(b.envelope), owner: b.id);
      }
    }
  }

  void _missingKey(_MechanicalNote note) => drawing._omit(
    note.warningCode,
    switch (note.kind) {
      _NoteKind.measure => Msg.mountMeasureAmbiguous,
      _NoteKind.opening => Msg.mountHoleKeyMissing,
      _NoteKind.busbar => Msg.mountBarKeyMissing,
    },
    mechanicalId: note.id,
    index: note.index,
  );

  List<_MechanicalNote> _movedMechanics(
    _MechanicalLayer layer,
    List<RectUnits> changed,
  ) {
    space.shared.add((layer.fixed.strokes, layer.covered));
    drawing._fixed.add(layer.ink);
    drawing._labels.addAll(layer.detached);
    if (layer.fixed.notes.isEmpty) return const [];
    final dirty = changed.map((b) => drawing._box(b).inflate(5)).toList();
    final fresh = <_MechanicalNote>[];
    layer.indexNotes(drawing);
    for (final tile in layer.tiles.values) {
      if (!dirty.any(tile.bounds.overlaps)) {
        drawing._fixed.add(tile);
        continue;
      }
      for (final (note, area) in tile.notes) {
        if (dirty.any(area.overlaps)) {
          fresh.add(note);
        } else {
          drawing._labels.addAll(layer.labels[note] ?? const []);
        }
      }
    }
    space.shared.add((layer.captions, {for (final note in fresh) note.id}));
    return fresh;
  }

  void _title(String text) {
    final frame = drawing._background.frame;
    final id = drawing.layout.id;
    for (final size in [CabinetGuides.labelSize, 7.0]) {
      final caption = _measure(text, fontSize: size);
      final external = outside.legendSlot(caption.size);
      final slot =
          external ??
          space.legendSlot(caption.size, limit: frame.intersect(clip));
      if (slot == null) continue;
      (external != null ? outside : space).reserve(slot);
      drawing._labels.add(
        caption.label(
          'opening-side',
          id,
          slot.topLeft,
          outside: external != null,
        ),
      );
      return;
    }
    final page = drawing._view.paper.paperBoundsUnits;
    final area =
        frame.isEmpty
            ? Rect.fromLTWH(page.x, page.y, page.width, page.height)
            : frame;
    final full = _measure(text);
    final size =
        CabinetGuides.labelSize *
        math.min(
          1.0,
          math.min(
            area.width / full.size.width,
            area.height / full.size.height,
          ),
        );
    final strip = _measure(
      text,
      fontSize: size,
    ).label('opening-side', id, area.topLeft, outside: true, backed: true);
    space.reserve(strip.bounds);
    outside.reserve(strip.bounds);
    drawing._labels.add(strip);
    drawing._omit('mounting_datum_overlay', Msg.mountTightTitle);
  }

  Iterable<void> _placeMechanics(
    List<_MechanicalNote> notes, {
    required bool preview,
  }) sync* {
    final missing = <_MechanicalNote>[];
    final layer = drawing._mechanics;
    final hidden = {...layer.covered};
    final replaceCross = <String, String>{};
    final marked = <String>{};
    for (final note in notes) {
      yield null;
      final direct = _label(note);
      if (direct != null) {
        if (!preview) {
          drawing._mechanics.labels[note] = [direct];
        }
      } else {
        missing.add(note);
      }
    }
    final map = <String, GuideLabel>{};
    yield* _openingMap(missing, map);
    for (final note in missing) {
      yield null;
      final start = drawing._labels.length;
      final mapped = map[note.id];
      final compact = mapped ?? _label(note, suffix: 'index');
      if (mapped != null) {
        drawing._labels.add(mapped);
      } else if (compact == null && (note.hole == null || !_holeNumber(note))) {
        if (!preview) {
          _missingKey(note);
          if (note.kind == _NoteKind.measure) hidden.add(note.id);
        }
        continue;
      }
      if (preview) continue;
      if (compact == null && note.hole != null) {
        replaceCross[note.id] = note.index;
      }
      final caption = _measure(
        [note.index, note.text, if (note.details case final d?) d].join(' · '),
      );
      final diameter = mapped?.ink(drawing._markStroke).width ?? 0;
      final gutter = mapped == null ? 0.0 : diameter + 3;
      final size = Size(
        caption.size.width + gutter,
        math.max(diameter, caption.size.height),
      );
      final external = outside.legendSlot(size);
      final slot =
          external ??
          space.legendSlot(
            size,
            limit: clip.intersect(drawing._background.frame),
          );
      if (slot != null) {
        (external != null ? outside : space).reserve(slot);
        if (mapped != null) {
          drawing._labels.add(
            mapped.layout.label(
              'opening-legend-index',
              note.id,
              slot.centerLeft +
                  Offset(diameter / 2, 0) -
                  mapped.layout.size.center(Offset.zero),
              ring: mapped.ring,
              outside: external != null,
            ),
          );
        }
        drawing._labels.add(
          caption.label(
            note.legendKind,
            note.id,
            slot.centerLeft + Offset(gutter, -caption.size.height / 2),
            outside: external != null,
          ),
        );
      }
      if (slot == null && note.kind == _NoteKind.measure) {
        hidden.add(note.id);
        drawing._labels.removeRange(start, drawing._labels.length);
        _missingKey(note);
        continue;
      }
      drawing._mechanics.labels[note] = drawing._labels.sublist(start);
      final message = switch (note.kind) {
        _NoteKind.opening => Msg.mountHoleDetail(note.index),
        _NoteKind.busbar => Msg.mountBarDetail(note.index),
        _NoteKind.measure => Msg.mountMeasureDetail(note.index),
      };
      drawing._omit(note.warningCode, message, mechanicalId: note.id);
    }
    if (preview) return;
    final fixed = layer.fixed;
    layer.ink = fixed;
    if (hidden.isNotEmpty || replaceCross.isNotEmpty) {
      final ink =
          layer.ink =
              _MechanicalInk()
                ..circles.addAll(
                  fixed.circles.where((c) => !hidden.contains(c.id)),
                );
      for (final l in fixed.lines) {
        if (hidden.contains(l.id)) continue;
        if (l.kind == 'opening-center' && replaceCross.containsKey(l.id)) {
          if (marked.add(l.id)) {
            drawing._omit(
              'mounting_opening_center_overlap',
              Msg.mountHoleCentreOverlap,
              mechanicalId: l.id,
              index: replaceCross[l.id],
            );
          }
          continue;
        }
        ink.lines.add(l);
      }
    }
    drawing._fixed.add(layer.ink);
    for (final n in fixed.omissions.followedBy(layer.omissions)) {
      yield null;
      final caption = n.legendLayout ??= _measure('${n.index} · ${n.text}');
      final rect = outside.legendSlot(caption.size);
      if (rect == null) continue;
      outside.reserve(rect);
      final old = n.legend;
      final label =
          old != null && old.origin == rect.topLeft
              ? old
              : caption.label(n.legendKind, n.id, rect.topLeft, outside: true);
      n.legend = label;
      drawing._labels.add(label);
      layer.detached.add(label);
    }
  }

  Iterable<void> _openingMap(
    List<_MechanicalNote> missing,
    Map<String, GuideLabel> map,
  ) sync* {
    final holes = [
      for (final note in missing)
        if (note.hole != null && clip.contains(note.anchor.center)) note,
    ];
    if (holes.length < 2 || holes.every((n) => n.anchor.shortestSide >= 4)) {
      return;
    }
    final stroke = drawing._markStroke;
    final numbers = [
      for (final h in holes) _measure(h.index.substring(1), fontSize: 7),
    ];
    final radius =
        numbers
            .map((n) => n.size.bottomRight(Offset.zero).distance / 2)
            .reduce(math.max) +
        stroke / 2 +
        1;
    final pitch = radius * 2 + stroke + 3;
    if (holes.length * pitch * pitch >
        outside.clip.width * outside.clip.height) {
      return;
    }
    final points = holes.map((h) => h.anchor.center).toList();
    var bounds = Rect.fromPoints(points.first, points.first);
    var spacing = double.infinity;
    for (final (i, p) in points.indexed) {
      yield null;
      bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
      for (var j = 0; j < i; j++) {
        spacing = math.min(spacing, (points[j] - p).distance);
      }
    }
    if (spacing <= 0) return;
    final scale = pitch / spacing;
    final title = _measure(Msg.mountHoleMap.render(language));
    final size = Size(
      math.max(title.size.width, bounds.width * scale + pitch),
      title.size.height + 3 + bounds.height * scale + pitch,
    );
    final slot = outside.legendSlot(size);
    if (slot == null) return;
    outside.reserve(slot);
    drawing._labels.add(
      title.label(
        'opening-map',
        drawing.layout.id,
        slot.topLeft,
        outside: true,
      ),
    );
    final origin =
        slot.topLeft + Offset(pitch / 2, title.size.height + 3 + pitch / 2);
    for (final (i, p) in points.indexed) {
      yield null;
      map[holes[i].id] = numbers[i].label(
        'opening-index',
        holes[i].id,
        origin +
            (p - bounds.topLeft) * scale -
            numbers[i].size.center(Offset.zero),
        ring: radius,
        outside: true,
      );
    }
  }

  bool _holeNumber(_MechanicalNote note) {
    final box = note.anchor;
    if (!clip.contains(box.center)) return false;
    final room = box.deflate(math.max(.9, drawing.minimumStroke) / 2);
    final number = note.index.substring(1);
    for (final size in [9.0, 6.0, 4.0, 3.0, 2.5, 1.9]) {
      final caption = _measure(number, fontSize: size);
      final rect = Rect.fromCenter(
        center: box.center,
        width: caption.size.width,
        height: caption.size.height,
      );
      if (rect.width > room.width ||
          rect.height > room.height ||
          note.hole!.round &&
              rect.size.bottomRight(Offset.zero).distance > room.width ||
          !space.free(rect, owner: note.id)) {
        continue;
      }
      drawing._labels.add(
        caption.label('opening-index', note.id, rect.topLeft),
      );
      space.reserve(rect);
      return true;
    }
    return false;
  }

  GuideLabel? _label(
    _MechanicalNote note, {
    String suffix = 'label',
    _FixedMechanics? planning,
    List<GuideLine> lines = const [],
  }) {
    final choices = note.options[suffix];
    if (choices != null) return _choose(note, choices);
    final caption =
        suffix == 'index'
            ? _measure(note.index, fontSize: 7)
            : _measure(note.text);
    final vertical = note.vertical;
    final ring =
        suffix == 'index' && note.hole == null
            ? caption.size.bottomRight(Offset.zero).distance / 2 +
                drawing._markStroke / 2 +
                .75
            : null;
    final textSize = vertical ? caption.size.flipped : caption.size;
    final size =
        ring == null ? textSize : Size.square(ring * 2 + drawing._markStroke);
    final anchor = note.anchor;
    final normal = note.normal;
    if (size.width > clip.width || size.height > clip.height) return null;
    GuideLabel labelAt(Rect box) => caption.label(
      '${note.kind.name}-$suffix',
      note.id,
      box.center - textSize.center(Offset.zero),
      vertical: vertical,
      ring: ring,
    );
    if (normal != null) {
      final candidates = note.options[suffix] = <GuideLabel>[];
      if (!clip.contains(anchor.center)) return null;
      final distance =
          (normal.dx.abs() * size.width + normal.dy.abs() * size.height) / 2 +
          (note.kind == _NoteKind.measure ? 6 : 4) +
          drawing.minimumStroke / 2;
      for (final sign in [1, -1]) {
        final box = Rect.fromCenter(
          center: anchor.center + normal * (distance * sign),
          width: size.width,
          height: size.height,
        );
        candidates.add(labelAt(box));
      }
      if (planning != null) {
        for (final option in candidates) {
          final r = option.bounds;
          if (!planning.plan.free(r) ||
              !planning.spans.free(r.inflate(4)) ||
              lines.any(
                (l) => _Trace.line(l, planning.stroke).intersects(r.inflate(2)),
              )) {
            continue;
          }
          return option;
        }
        return null;
      }
      return _choose(note, candidates);
    } else {
      for (final box in space.candidates(
        anchor.inflate(2),
        size.width,
        size.height,
      )) {
        final path = _leader(
          note.id,
          box,
          anchor: anchor,
          round: note.hole!.round,
        );
        if (path == null) continue;
        _line('opening-leader', note.id, path.start, path.end);
        final label = labelAt(box);
        space.reserve(box);
        drawing._labels.add(label);
        return label;
      }
    }
    return null;
  }

  GuideLabel? _choose(_MechanicalNote note, List<GuideLabel> candidates) {
    for (final label in candidates) {
      final box = label.ink(drawing._markStroke);
      if (!space.free(box)) continue;
      // A value must remain closer to its own line than to its neighbour.
      if (note.kind == _NoteKind.measure &&
          !drawing._mechanics.fixed.spans.free(
            box.inflate(4),
            owner: note.id,
          )) {
        continue;
      }
      space.reserve(box);
      drawing._labels.add(label);
      return label;
    }
    return null;
  }
}
