// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

class _DimensionLanes {
  _DimensionLanes(this.width);
  final double width;
  final _runs = <(int, int, int), List<(double, double, double)>>{};

  bool overlaps(Vec2 a, Vec2 b, {bool reserve = false}) {
    final delta = b - a;
    if (delta.length < 1e-8) return false;
    final v =
        delta /
        (delta.x < 0 || delta.x == 0 && delta.y < 0
            ? -delta.length
            : delta.length);
    final x = (v.x * 1e6).round(), y = (v.y * 1e6).round();
    final offset = a.x * v.y - a.y * v.x;
    final bucket = (offset / width).floor();
    final left = a.x * v.x + a.y * v.y;
    final right = b.x * v.x + b.y * v.y;
    final start = math.min(left, right), end = math.max(left, right);
    if (reserve) {
      (_runs[(x, y, bucket)] ??= []).add((offset, start, end));
      return false;
    }
    for (var k = bucket - 1; k <= bucket + 1; k++) {
      final runs = _runs[(x, y, k)];
      if (runs == null) continue;
      for (final (d, low, high) in runs) {
        if ((offset - d).abs() < width && start < high && end > low) {
          return true;
        }
      }
    }
    return false;
  }
}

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
  final options = <String, List<GuideLabel>>{};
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
      stroke = drawing.minimumStroke,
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
  final attached = <(int, MountingOpening)>[];

  bool matches(CabinetGuides drawing) =>
      identical(view, drawing._view.view) &&
      identical(fonts, drawing._fonts) &&
      stroke == drawing.minimumStroke &&
      language == drawing._resolver.project.documentLanguage &&
      layout.id == drawing.layout.id &&
      layout.name == drawing.layout.name &&
      listEquals(layout.openings, drawing.layout.openings) &&
      listEquals(layout.busbars, drawing.layout.busbars) &&
      listEquals(layout.measures, drawing.layout.measures);
}

class _MechanicalLayer {
  _MechanicalLayer(this.fixed);
  final _FixedMechanics fixed;
  late final strokes = _CalloutSpace(fixed.strokes.clip);
  final attached = <String, List<DrillingPoint>>{};
  final batches = <String?, _MechanicalInk>{};
  final labels = <_MechanicalNote, List<GuideLabel>>{};
  final tiles = <(int, int), _NoteTile>{};
  late final captions = _CalloutSpace(strokes.clip);

  void indexNotes(CabinetGuides drawing) {
    if (tiles.isNotEmpty) return;
    for (final note in fixed.notes) {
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
      final first = drawing._lines.length;
      final warnings = drawing.warnings.length;
      for (final _ in _drawFixed(fixed)) {
        yield null;
      }
      fixed.lines.addAll(drawing._lines.skip(first));
      fixed.circles.addAll(drawing._circles);
      fixed.warnings.addAll(drawing.warnings.skip(warnings));
      drawing._lines.removeRange(first, drawing._lines.length);
      drawing._circles.clear();
      if (!projection.holesOnly) _FixedMechanics.cache[sheet] = fixed;
    }
    drawing._fixed.add(fixed);
    space.shared.add((fixed.strokes, null));
    final layer = drawing._mechanics = _MechanicalLayer(fixed);
    if (fixed.attached.isNotEmpty) {
      final geometry = MountingGeometry(drawing.layout);
      final first = drawing._lines.length;
      for (final (i, opening) in fixed.attached) {
        yield null;
        final h = geometry.resolve(opening);
        if (h == null) continue;
        (layer.attached[opening.ownerId!] ??= []).add(h);
        _drawHole(h, i, layer.strokes);
      }
      layer.group(drawing._lines.skip(first), drawing._circles);
      space.shared.add((layer.strokes, null));
    }
    if (projection.holesOnly ||
        projection.mirrored && !view.showSurfaceDimensions) {
      _title(mountingViewTitle(projection, language));
    }
    yield fixed.notes;
  }

  bool _onPaper(RectUnits b, String kind, String id, String index) {
    if (!mountingOverlap(b, drawing._window)) return false;
    final inView = drawing._box(b).intersect(drawing._viewport);
    final printed = inView.intersect(clip);
    if (printed != inView) _paperCut(kind, id, index);
    return !printed.isEmpty;
  }

  bool _drawHole(DrillingPoint h, int i, _CalloutSpace occupied) {
    if (!_onPaper(h.bounds, 'opening', h.id, 'H${i + 1}')) return false;
    if (!clip.contains(drawing._at(h.centerMm))) {
      drawing._omit(
        'mounting_opening_center_omitted',
        Msg.mountHoleCentreMissing,
        mechanicalId: h.id,
        index: 'H${i + 1}',
      );
    }
    _hole(h, occupied, centres: !drawing._view.view.projection.holesOnly);
    return true;
  }

  Iterable<void> _drawFixed(_FixedMechanics layer) sync* {
    final view = drawing._view.view;
    final projection = view.projection;
    final scale = drawing._view.unitsPerMm;
    final layout = drawing.layout;
    if (!projection.holesOnly) {
      for (final (i, b) in layout.busbars.indexed) {
        yield null;
        if (!_onPaper(b.envelope, 'busbar', b.id, 'B${i + 1}')) continue;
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
    final geometry = MountingGeometry(layout);
    for (final (i, opening) in layout.openings.indexed) {
      yield null;
      if (!projection.holesOnly && opening.ownerId != null) {
        layer.attached.add((i, opening));
        continue;
      }
      final h = geometry.resolve(opening);
      if (h == null || !_drawHole(h, i, layer.strokes)) continue;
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
      final lanes = _DimensionLanes(drawing._markStroke / scale);
      for (final (i, m) in layout.measures.indexed) {
        yield null;
        final index = 'M${i + 1}';
        final v = m.span / m.lengthMm;
        final tick = Vec2(v.x + v.y, v.y - v.x) * (3 / scale);
        final segments = [
          (m.lineStart, m.lineEnd),
          (m.fromMm, m.lineStart),
          (m.toMm, m.lineEnd),
          for (final end in [m.lineStart, m.lineEnd]) (end - tick, end + tick),
        ];
        var clipped = false, inView = false, printed = false;
        for (final (a, b) in segments) {
          final line = (
            kind: 'measure',
            id: m.id,
            a: drawing._at(a),
            b: drawing._at(b),
            dashed: false,
          );
          final span = drawing._visibleSpan(line, window: drawing._viewport);
          if (span == null) continue;
          inView = true;
          final onPaper = drawing._visibleSpan(line);
          clipped |= span != onPaper;
          printed |= onPaper != null;
        }
        if (!inView) continue;
        if (clipped) _paperCut('measure', m.id, index);
        if (!printed) continue;
        final axis = Vec2(-v.y, v.x);
        (Vec2, Vec2)? chosen;
        for (final lane in [0, 1, -1, 2, -2, 3, -3]) {
          final shift = axis * (lane * 24 / scale);
          final a = m.lineStart + shift, b = m.lineEnd + shift;
          if (lanes.overlaps(a, b) ||
              lanes.overlaps(m.fromMm, a) ||
              lanes.overlaps(m.toMm, b)) {
            continue;
          }
          if (lane != 0 &&
              !(clip.contains(drawing._at(a)) &&
                  clip.contains(drawing._at(b)))) {
            continue;
          }
          chosen = (a, b);
          break;
        }
        if (chosen == null) {
          _missingKey('measure', m.id, index);
          continue;
        }
        final (a, b) = chosen;
        lanes.overlaps(a, b, reserve: true);
        lanes.overlaps(m.fromMm, a, reserve: true);
        lanes.overlaps(m.toMm, b, reserve: true);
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
          if (l.kind == 'measure-line') {
            middle = (from + to) / 2;
          }
          final delta = to - from;
          // Split oblique strokes so their empty corners stay usable.
          final steps = (math.min(delta.dx.abs(), delta.dy.abs()) / 4)
              .ceil()
              .clamp(1, 64);
          for (var k = 0; k < steps; k++) {
            final ink = drawing._stroke(
              from + delta * (k / steps),
              from + delta * ((k + 1) / steps),
            );
            layer.strokes.reserve(ink, owner: m.id);
            if (l.kind == 'measure-line') layer.spans.reserve(ink, owner: m.id);
          }
        }
        if (middle == null) {
          _missingKey('measure', m.id, index);
          continue;
        }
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
  }

  void _paperCut(String kind, String id, String index) => drawing._omit(
    'mounting_${kind}_clipped',
    switch (kind) {
      'measure' => Msg.mountMeasureClipped,
      'opening' => Msg.mountHoleClipped,
      _ => Msg.mountBarClipped,
    },
    mechanicalId: id,
    index: index,
  );

  void _missingKey(String kind, String id, String index) => drawing._omit(
    'mounting_${kind}_label_omitted',
    switch (kind) {
      'measure' => Msg.mountMeasureAmbiguous,
      'opening' => Msg.mountHoleKeyMissing,
      _ => Msg.mountBarKeyMissing,
    },
    mechanicalId: id,
    index: index,
  );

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
    final center = drawing._at(h.centerMm);
    if (!clip.contains(center)) return;
    final scale = drawing._view.unitsPerMm;
    final half = math.min(h.widthMm, h.heightMm) * .32;
    if (half * scale <= drawing._markStroke) return;
    final dx = Vec2(half, 0), dy = Vec2(0, half);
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
    space.shared.add((layer.fixed.strokes, null));
    drawing._fixed.add(layer.fixed);
    if (layer.attached.isNotEmpty) {
      space.shared.add((layer.strokes, shifted.isEmpty ? null : shifted));
    }
    for (final batch in layer.batches.entries) {
      if (!drawing._moved.contains(batch.key)) drawing._fixed.add(batch.value);
    }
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
    for (final note in notes) {
      yield null;
      final direct = _label(note, 'label');
      if (direct != null) {
        if (note.hole case final hole?) _centre(hole);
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
      final compact = mapped ?? _label(note, 'index');
      if (mapped != null) {
        drawing._labels.add(mapped);
      } else if (compact != null) {
        if (note.hole case final h?) _centre(h);
      } else if (note.hole == null || !_holeNumber(note)) {
        if (!preview) _missingKey(note.kind, note.id, note.index);
        continue;
      }
      if (preview) continue;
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
            '${note.kind}-legend',
            note.id,
            slot.centerLeft + Offset(gutter, -caption.size.height / 2),
            outside: external != null,
          ),
        );
      }
      drawing._mechanics.labels[note] = drawing._labels.sublist(start);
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

  GuideLabel? _label(_MechanicalNote note, String suffix) {
    final choices = note.options[suffix];
    if (choices != null) return _choose(choices);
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
      '${note.kind}-$suffix',
      note.id,
      box.center - textSize.center(Offset.zero),
      vertical: vertical,
      ring: ring,
    );
    if (normal != null) {
      final fixed = drawing._mechanics.fixed;
      final candidates = note.options[suffix] = <GuideLabel>[];
      if (!clip.contains(anchor.center)) return null;
      final distance =
          (normal.dx.abs() * size.width + normal.dy.abs() * size.height) / 2 +
          (note.kind == 'measure' ? 6 : 4) +
          drawing.minimumStroke / 2;
      for (final sign in [1, -1]) {
        final box = Rect.fromCenter(
          center: anchor.center + normal * (distance * sign),
          width: size.width,
          height: size.height,
        );
        if (!fixed.strokes.free(box)) continue;
        // A dimension value must be closer to its own line than to another one.
        if (note.kind == 'measure' &&
            !fixed.spans.free(box.inflate(4), owner: note.id)) {
          continue;
        }
        candidates.add(labelAt(box));
      }
      return _choose(candidates);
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

  GuideLabel? _choose(List<GuideLabel> candidates) {
    for (final label in candidates) {
      final box = label.ink(drawing._markStroke);
      if (!space.free(box)) continue;
      space.reserve(box);
      drawing._labels.add(label);
      return label;
    }
    return null;
  }
}
