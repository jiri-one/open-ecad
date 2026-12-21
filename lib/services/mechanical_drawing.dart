// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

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
  final String kind, id, index, text;
  final String? details;
  final Rect anchor;
  final Offset? normal;
  final bool vertical;
  final DrillingPoint? hole;
  final labels = <GuideLabel>[];
  final marks = <GuideLine>[];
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

  void add(_MechanicalNote note, Rect area) {
    bounds = notes.isEmpty ? area : bounds.expandToInclude(area);
    notes.add((note, area));
    lines.addAll(note.marks);
    labels.addAll(note.labels);
  }
}

class _MechanicalLayer {
  _MechanicalLayer(Rect clip) : strokes = _CalloutSpace(clip);
  final _CalloutSpace strokes;
  final attached = <String, List<DrillingPoint>>{};
  final batches = <String?, _MechanicalInk>{};
  final notes = <_MechanicalNote>[];

  final tiles = <(int, int), _NoteTile>{};
  late final captions = _CalloutSpace(strokes.clip);

  void indexNotes(CabinetGuides drawing) {
    if (tiles.isNotEmpty) return;
    for (final note in notes) {
      var area = note.anchor.inflate(.5);
      void reserve(Rect r) {
        captions.reserve(r, owner: note.id);
        area = area.expandToInclude(r);
      }

      for (final label in note.labels) {
        if (!label.outside) reserve(label.bounds);
      }
      for (final line in note.marks) {
        reserve(drawing._stroke(line.a, line.b));
      }
      final point = note.anchor.center;
      final tile = ((point.dx / 128).floor(), (point.dy / 64).floor());
      (tiles[tile] ??= _NoteTile()).add(note, area);
    }
  }

  void group(Iterable<GuideLine> lines, List<GuideCircle> circles) {
    final owners = {
      for (final e in attached.entries)
        for (final h in e.value) h.id: e.key,
    };
    _MechanicalInk batch(String id) => batches[owners[id]] ??= _MechanicalInk();
    for (final l in lines) {
      batch(l.id).lines.add(l);
    }
    for (final c in circles) {
      batch(c.id).circles.add(c);
    }
  }
}

extension _MechanicalDrawing on _CabinetCallouts {
  List<_MechanicalNote> _prepareMechanics(
    CabinetGuides? original,
    List<RectUnits> changed,
  ) {
    final layer =
        drawing._mechanics = original?._mechanics ?? _MechanicalLayer(clip);
    if (original != null) {
      final notes = _movedMechanics(layer, changed);
      if (original._side case final l?) {
        drawing._labels.add(l);
        if (!l.outside) space.reserve(l.bounds);
      }
      return notes;
    }
    space.shared.add((layer.strokes, null));
    final view = drawing._view.view;
    final projection = view.projection;
    final scale = drawing._view.unitsPerMm;
    final layout = drawing.layout;
    final first = drawing._lines.length;
    bool visible(RectUnits b) => mountingOverlap(b, drawing._window);
    if (!projection.holesOnly) {
      for (final (i, b) in layout.busbars.indexed) {
        if (!visible(b.envelope)) continue;
        drawing._outline('busbar', b.id, b.bounds);
        if ((b.clearanceMm ?? 0) > 0) {
          drawing._outline('busbar-clearance', b.id, b.envelope, dashed: true);
        }
        final area = drawing._box(b.envelope);
        layer.strokes.reserve(area, owner: b.id);
        final depth = b.thicknessMm;
        final spec =
            '${b.conductor} · ${_mm(b.lengthMm)} × ${_mm(b.widthMm)} × ${depth == null ? '?' : _mm(depth)} mm';
        final visibleBar = area.intersect(clip);
        final point =
            b.vertical ? visibleBar.centerRight : visibleBar.topCenter;
        layer.notes.add(
          _MechanicalNote(
            'busbar',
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
    for (final (i, h) in MountingGeometry(layout).holes.indexed) {
      if (h.opening.ownerId case final owner?) {
        (layer.attached[owner] ??= []).add(h);
      }
      if (!visible(h.bounds)) continue;
      _hole(h, layer.strokes, centres: !projection.holesOnly);
      if (projection.holesOnly) {
        final size =
            h.round
                ? 'Ø${_mm(h.widthMm)}'
                : '${_mm(h.widthMm)} × ${_mm(h.heightMm)}';
        final point = 'X ${_mm(h.centerMm.x)}  Y ${_mm(h.fromBottomMm)}';
        layer.notes.add(
          _MechanicalNote(
            'opening',
            h.id,
            'H${i + 1}',
            drawing._box(h.bounds),
            '$size · $point',
            hole: h,
          ),
        );
      }
    }
    if (view.showMeasures) {
      String point(Vec2 p) =>
          '(${_mm(p.x)} / ${_mm(projection.holesOnly ? layout.heightMm - p.y : p.y)})';
      for (final (i, m) in layout.measures.indexed) {
        final a = m.lineStart, b = m.lineEnd;
        final v = m.span / m.lengthMm;
        final tick = Vec2(v.x + v.y, v.y - v.x) * (3 / scale);
        final start = drawing._lines.length;
        drawing._line('measure-extension', m.id, m.fromMm, a);
        drawing._line('measure-extension', m.id, m.toMm, b);
        drawing._line('measure-line', m.id, a, b);
        for (final end in [a, b]) {
          drawing._line('measure-tick', m.id, end - tick, end + tick);
        }
        Offset? middle;
        for (var j = start; j < drawing._lines.length; j++) {
          final l = drawing._lines[j];
          final span = drawing._visibleSpan(l);
          if (span == null) continue;
          final from = Offset.lerp(l.a, l.b, span.$1)!;
          final to = Offset.lerp(l.a, l.b, span.$2)!;
          if (l.kind == 'measure-line' || middle == null) {
            middle = (from + to) / 2;
          }
          final delta = to - from;
          // Split oblique strokes so their empty corners stay usable.
          final steps = (math.min(delta.dx.abs(), delta.dy.abs()) / 4)
              .ceil()
              .clamp(1, 64);
          for (var k = 0; k < steps; k++) {
            layer.strokes.reserve(
              drawing._stroke(
                from + delta * (k / steps),
                from + delta * ((k + 1) / steps),
              ),
              owner: m.id,
            );
          }
        }
        if (middle == null) continue;
        final normal = Offset(projection.mirrored ? -v.y : v.y, -v.x);
        layer.notes.add(
          _MechanicalNote(
            'measure',
            m.id,
            'M${i + 1}',
            Rect.fromPoints(middle, middle),
            '${_mm(m.lengthMm)} mm',
            vertical: v.x.abs() < v.y.abs(),
            normal: normal,
            details: '${point(m.fromMm)} – ${point(m.toMm)}',
          ),
        );
      }
    }
    layer.group(drawing._lines.skip(first), drawing._circles);
    if (projection.holesOnly ||
        projection.mirrored && !view.showSurfaceDimensions) {
      _title(mountingViewTitle(projection, language));
    }
    return layer.notes;
  }

  void _hole(DrillingPoint h, _CalloutSpace occupied, {bool centres = true}) {
    final rect = drawing._box(h.bounds);
    occupied.reserve(rect.inflate(2 + drawing.minimumStroke / 2), owner: h.id);
    if (h.round) {
      drawing._circles.add((
        id: h.id,
        center: rect.center,
        radius: rect.width / 2,
      ));
    } else {
      drawing._outline('opening-cutout', h.id, h.bounds);
    }
    if (centres) _centre(h);
  }

  void _centre(DrillingPoint h) {
    final extra = 2 / drawing._view.unitsPerMm;
    final dx = Vec2(h.widthMm / 2 + extra, 0),
        dy = Vec2(0, h.heightMm / 2 + extra);
    drawing._line('opening-center', h.id, h.centerMm - dx, h.centerMm + dx);
    drawing._line('opening-center', h.id, h.centerMm - dy, h.centerMm + dy);
  }

  List<_MechanicalNote> _movedMechanics(
    _MechanicalLayer layer,
    List<RectUnits> changed,
  ) {
    final shifted = <String>{};
    final geometry = MountingGeometry(drawing.layout);
    for (final owner in drawing._moved) {
      final holes = layer.attached[owner];
      if (holes == null) continue;
      for (final h in holes) {
        shifted.add(h.id);
        final next = geometry.resolve(h.opening)!;
        changed.addAll([h.bounds, next.bounds]);
        if (mountingOverlap(next.bounds, drawing._window)) _hole(next, space);
      }
    }
    space.shared.add((layer.strokes, shifted.isEmpty ? null : shifted));
    for (final batch in layer.batches.entries) {
      if (!drawing._moved.contains(batch.key)) drawing._fixed.add(batch.value);
    }
    if (layer.notes.isEmpty) return const [];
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
          drawing._lines.addAll(note.marks);
          drawing._labels.addAll(note.labels);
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

  void _placeMechanics(List<_MechanicalNote> notes, {required bool preview}) {
    final missing = <_MechanicalNote>[];
    for (final note in notes) {
      final first = drawing._lines.length;
      final direct = _label(note, _measure(note.text), 'label');
      if (direct != null) {
        if (note.hole case final hole?) _centre(hole);
        if (!preview) {
          note.labels.add(direct);
          note.marks.addAll(drawing._lines.skip(first));
        }
      } else {
        missing.add(note);
      }
    }
    for (final note in missing) {
      final first = drawing._lines.length;
      final start = drawing._labels.length;
      final compact = _label(note, _measure(note.index, fontSize: 7), 'index');
      if (note.hole case final h?) {
        if (compact != null) {
          _centre(h);
        } else if (!_holeNumber(note)) {
          final centre = note.anchor.intersect(clip).center;
          for (final delta in [const Offset(2, 2), const Offset(2, -2)]) {
            _line('opening-marker', note.id, centre - delta, centre + delta);
          }
        }
      } else if (compact == null && clip.contains(note.anchor.center)) {
        final n = note.normal! * 3;
        final a = note.anchor.center - n, b = note.anchor.center + n;
        _line('${note.kind}-marker', note.id, a, b);
        space.reserve(drawing._stroke(a, b));
      }
      if (preview) continue;
      final caption = _measure(
        [note.index, note.text, if (note.details case final d?) d].join(' · '),
      );
      final external = outside.legendSlot(caption.size);
      final slot =
          external ??
          space.legendSlot(
            caption.size,
            limit: clip.intersect(drawing._background.frame),
          );
      if (slot != null) {
        (external != null ? outside : space).reserve(slot);
        drawing._labels.add(
          caption.label(
            '${note.kind}-legend',
            note.id,
            slot.topLeft,
            outside: external != null,
          ),
        );
      }
      note.labels.addAll(drawing._labels.skip(start));
      note.marks.addAll(drawing._lines.skip(first));
      final message = switch (note.kind) {
        'opening' => Msg.mountHoleDetail(note.index),
        'busbar' => Msg.mountBarDetail(note.index),
        _ => Msg.mountMeasureDetail(note.index),
      };
      drawing._omit(
        'mounting_${note.kind}_label_omitted',
        message,
        mechanicalId: note.id,
      );
    }
  }

  bool _holeNumber(_MechanicalNote note) {
    final box = note.anchor;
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

  GuideLabel? _label(_MechanicalNote note, LabelLayout caption, String suffix) {
    final vertical = note.vertical;
    final size = vertical ? caption.size.flipped : caption.size;
    final anchor = note.anchor;
    final normal = note.normal;
    if (size.width > clip.width || size.height > clip.height) return null;
    GuideLabel place(Rect box) {
      final label = caption.label(
        '${note.kind}-$suffix',
        note.id,
        box.topLeft,
        vertical: vertical,
      );
      space.reserve(box);
      drawing._labels.add(label);
      return label;
    }

    if (normal != null) {
      if (!clip.contains(anchor.center)) return null;
      final distance =
          (normal.dx.abs() * size.width + normal.dy.abs() * size.height) / 2 +
          4 +
          drawing.minimumStroke / 2;
      for (final sign in [1, -1]) {
        final box = Rect.fromCenter(
          center: anchor.center + normal * (distance * sign),
          width: size.width,
          height: size.height,
        );
        if (space.free(box)) return place(box);
      }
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
        return place(box);
      }
    }
    return null;
  }
}
