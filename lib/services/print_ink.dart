// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

typedef _ScheduleImage = void Function(Future<void> task);

Iterable<List<ReadabilityIssue>?> _auditPrint(
  DocumentPage page,
  PrintDrawing drawing,
  _ScheduleImage? schedule,
) sync* {
  final sheet = page.sheet;
  final transform = SheetTransform(sheet);
  final frame = page.frame.source.geometry;
  final area = frameContentUnits(sheet, frame);
  final usable = Rect.fromLTWH(
    area.x,
    area.y,
    area.width,
    area.height,
  ).inflate(1e-7);
  final b = transform.paperBoundsUnits;
  final paper = Rect.fromLTWH(b.x, b.y, b.width, b.height).inflate(1e-7);
  Rect? title;
  if (frame.titleBlockRectMm case final r?) {
    final a = transform.fromPaperMm(r.topLeft),
        c = transform.fromPaperMm(r.bottomRight);
    title = Rect.fromLTRB(a.x, a.y, c.x, c.y);
  }
  final outside = <String>{}, inTitle = <String>{};
  final sizes = <String, double>{};
  final audit = _VisibleInk(paper, transform.mmPerUnit, schedule);
  final issues = <ReadabilityIssue>[];
  final measures = <String, List<_Shape>>{};
  var paint = 0;
  void check(String id, Rect rect) {
    if (!encloses(usable, rect)) outside.add(id);
  }

  for (final cmd in drawing._commands) {
    yield null;
    for (final mark in cmd.ink) {
      if (cmd.key case (final id, 'measure')) {
        (measures[id] ??= []).add(mark);
      }
      if (mark.bounds.isEmpty) continue;
      if (cmd.key case final key?) audit.keyedMarks.add(key);
      audit.ink.insert((order: paint++, mark: mark, key: cmd.key), mark.bounds);
    }
    final row = cmd.text;
    if (row == null || row.glyphs.isEmpty) continue;
    (audit.groups[cmd.key!] ??= []).add((paint++, row));
    if (row.size case final size?) {
      if (title?.overlaps(row.bounds) == true) inTitle.add(row.id);
      if (size < (sizes[row.id] ?? double.infinity)) sizes[row.id] = size;
      check(row.id, row.bounds);
    }
  }
  for (final body in page.schematic.bodies.entries) {
    yield null;
    for (final r in body.value) {
      check(body.key, r);
    }
  }
  for (final route in page.schematic.routes.entries) {
    yield null;
    for (final p in route.value) {
      check(route.key.id, Rect.fromLTWH(p.x, p.y, 0, 0));
    }
  }
  _checkMountingBounds(page._resolver, sheet, page.guides, check);

  final layout = page.guides?.layout;
  final indices = <String, String>{};
  if (layout != null) {
    yield* _auditMeasures(
      sheet,
      layout,
      drawing,
      paper,
      audit.ink,
      measures,
      indices,
      issues,
    );
  }
  yield* audit.resolve(drawing._omitted);
  for (final MapEntry(key: key, value: issue) in audit.removed.entries) {
    final index = indices[key.$1];
    if (key.$2 == 'wireNumber') {
      issues.add(
        ReadabilityIssue(
          issue.kind == ReadabilityKind.clipped
              ? ReadabilityKind.wireNumberOutside
              : ReadabilityKind.wireNumber,
          key.$1,
          sheetNumber: fullPageDesignation(sheet),
          other: page.schematic.wireNumbers[key.$1]!.text,
          removed: true,
        ),
      );
    } else if (index == null) {
      issues.add(issue);
    } else {
      final value = switch ((key.$2, issue.kind)) {
        ('measure', ReadabilityKind.clipped) => Msg.mountMeasureClipped,
        ('measure', _) => Msg.mountMeasureOverlap,
        _ => Msg.mountHoleKeyMissing,
      };
      issues.add(
        ReadabilityIssue(
          ReadabilityKind.omitted,
          key.$1,
          other: fullPageDesignation(sheet),
          omission: Msg.mountNumberedOmission(index, value),
          removed: true,
        ),
      );
    }
  }
  yield List.unmodifiable([
    for (final d in page.warnings)
      ReadabilityIssue(
        ReadabilityKind.omitted,
        d.deviceId ??
            d.graphicId ??
            d.markerId ??
            d.componentId ??
            d.railId ??
            d.mechanicalId ??
            d.layoutId!,
        other: fullPageDesignation(sheet),
        omission: d.text,
      ),
    for (final id in outside.difference(inTitle))
      ReadabilityIssue(ReadabilityKind.outside, id),
    for (final id in inTitle) ReadabilityIssue(ReadabilityKind.titleBlock, id),
    ...issues,
    for (final e in sizes.entries)
      if (e.value < 8)
        ReadabilityIssue(
          e.value < 5 ? ReadabilityKind.belowFloor : ReadabilityKind.small,
          e.key,
          size: e.value,
        ),
  ]);
}

typedef _PaintedMark = ({int order, _Shape mark, _Key? key});
typedef _Rows = List<(int, _Lettering)>;

class _VisibleInk {
  _VisibleInk(this.paper, double mmPerUnit, this.schedule)
    : pixel = .02 / mmPerUnit;

  final _ScheduleImage? schedule;
  final Rect paper;
  final double pixel;
  final ink = SpatialIndex<_PaintedMark>(cellSize: 32);
  final groups = <_Key, _Rows>{};
  final keyedMarks = <_Key>{};
  final removed = <_Key, ReadabilityIssue>{};
  final _images = <String, PrintBitmap>{};

  Iterable<Null> resolve(Set<_Key> hidden) sync* {
    final movable = keyedMarks.intersection(groups.keys.toSet())
      ..removeAll(hidden);
    final fixed = Set.of(hidden);
    final seen = <Set<_Key>>[];
    while (true) {
      final before = movable.intersection(hidden);
      seen.add(before);
      removed.clear();
      yield* _pass(
        groups.keys.where((k) => !fixed.contains(k)),
        hidden,
        removed,
      );
      final after = movable.intersection(hidden);
      bool same(Set<_Key> a) =>
          a.length == after.length && after.containsAll(a);
      if (same(before)) return;
      if (seen.any(same)) break;
    }

    // In a cycle, admit groups in drawing order only if the earlier ones stay legible.
    hidden
      ..clear()
      ..addAll(fixed)
      ..addAll(movable);
    removed.clear();
    final accepted = <_Key>[];
    for (final key in groups.keys) {
      if (fixed.contains(key)) continue;
      hidden.remove(key);
      final trial = <_Key, ReadabilityIssue>{};
      yield* _pass([...accepted, key], Set.of(hidden), trial);
      if (trial.isEmpty) {
        accepted.add(key);
      } else {
        hidden.add(key);
        removed[key] =
            trial[key] ??
            ReadabilityIssue(
              ReadabilityKind.overlap,
              key.$1,
              other: trial.keys.first.$1,
              removed: true,
            );
      }
    }
  }

  Iterable<Null> _pass(
    Iterable<_Key> keys,
    Set<_Key> hidden,
    Map<_Key, ReadabilityIssue> issues,
  ) sync* {
    final labels = SpatialIndex<(int, _Lettering)>(cellSize: 32);
    for (final key in keys) {
      yield null;
      final rows = groups[key]!;
      for (final (order, row) in rows) {
        yield null;
        final clip = row.clip?.intersect(paper) ?? paper;
        if (!encloses(clip, row.bounds)) {
          issues[key] = ReadabilityIssue(
            ReadabilityKind.clipped,
            row.id,
            removed: true,
          );
          break;
        }
        final area = row.bounds.inflate(pixel);
        final candidates = <_PaintedMark>[];
        for (final hit in ink.scan(area)) {
          if (hit.key == key || hidden.contains(hit.key)) continue;
          candidates.add(hit);
        }
        for (final (i, previous) in labels.scan(area)) {
          if (previous.id == row.id) continue;
          for (final other in previous.glyphs) {
            if (!area.overlaps(other.box.bounds)) continue;
            candidates.add((
              order: i,
              key: null,
              mark: _Shape(
                previous.id,
                ReadabilityKind.overlap,
                other.box.bounds,
                other.box.meets,
                other.inkAt,
              ),
            ));
          }
        }
        if (candidates.isEmpty) continue;
        candidates.sort((a, b) => b.order.compareTo(a.order));
        for (final glyph in row.glyphs) {
          for (final hit in _sample(
            glyph,
            row.light,
            order,
            candidates,
            key.$2 == 'wireNumber',
          )) {
            if (hit == null) {
              yield null;
            } else {
              issues[key] = ReadabilityIssue(
                hit.kind,
                row.id,
                other: hit.id,
                removed: true,
              );
              break;
            }
          }
          if (issues.containsKey(key)) break;
        }
        if (issues.containsKey(key)) break;
      }
      if (issues.containsKey(key)) {
        hidden.add(key);
      } else {
        hidden.remove(key);
        for (final line in rows) {
          labels.insert(line, line.$2.bounds);
        }
      }
    }
  }

  Iterable<_Shape?> _sample(
    _Glyph glyph,
    bool light,
    int order,
    List<_PaintedMark> candidates,
    bool wireNumber,
  ) sync* {
    bool background(PrintTone tone) =>
        wireNumber
            ? tone == PrintTone.white
            : (tone == PrintTone.dark) == light;

    final box = glyph.box.inflate(pixel / 2);
    final layers = <(_PaintedMark, PrintBitmap?)>[];
    Rect? window;
    for (final hit in candidates) {
      final mark = hit.mark;
      if (!mark.bounds.overlaps(box.bounds) || !mark.touches(box)) continue;
      PrintBitmap? bitmap;
      if (mark.bitmap case (final data, final image)) {
        if (schedule != null && !_images.containsKey(data)) {
          schedule!(
            loadPrintBitmap(data).then((value) {
              _images[data] = value;
            }),
          );
          yield null;
        }
        bitmap = _images.putIfAbsent(data, () => PrintBitmap(data));
        final uv = image.local(box.center);
        if (bitmap.transparent(
          .5 + uv.dx / (2 * image.w),
          .5 + uv.dy / (2 * image.h),
          box._extent(image.x) / (2 * image.w),
          box._extent(image.y) / (2 * image.h),
        )) {
          continue;
        }
      }
      if (mark.kind == ReadabilityKind.covered &&
          bitmap == null &&
          background(mark.tone) &&
          hit.order < order) {
        if (mark.covers(box)) break;
      } else {
        final overlap = box.bounds.intersect(mark.bounds);
        window = window?.expandToInclude(overlap) ?? overlap;
      }
      layers.add((hit, bitmap));
    }
    if (window == null) return;

    final cols = (window.width / pixel).ceil();
    final rows = (window.height / pixel).ceil();
    final dx = window.width / cols, dy = window.height / rows;
    var budget = 256;
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        if (--budget == 0) {
          yield null;
          budget = 256;
        }
        final p = Offset(
          window.left + (x + .5) * dx,
          window.top + (y + .5) * dy,
        );
        if (!box.includes(p)) continue;
        // Front to back, only the part transmitted by higher layers is visible.
        var transmission = 1.0;
        for (final (hit, bitmap) in layers) {
          final mark = hit.mark;
          if (!mark.bounds.contains(p) || !mark.includes(p)) continue;
          var alpha = mark.opacity;
          var tone = mark.tone;
          if (bitmap != null) {
            final image = mark.bitmap!.$2;
            final uv = image.local(p);
            final color = bitmap.sample(
              .5 + uv.dx / (2 * image.w),
              .5 + uv.dy / (2 * image.h),
            );
            alpha *= color.alpha;
            tone = color.tone;
          }
          if (alpha * transmission < .5 / 255) continue;
          if (mark.kind != ReadabilityKind.covered ||
              !background(tone) ||
              (hit.order > order && glyph.inkAt(p))) {
            yield mark;
            return;
          }
          transmission *= 1 - alpha;
          if (transmission < .5 / 255) break;
        }
      }
    }
  }
}

Iterable<List<ReadabilityIssue>?> _auditMeasures(
  Sheet sheet,
  MountingLayout layout,
  PrintDrawing drawing,
  Rect paper,
  SpatialIndex<_PaintedMark> ink,
  Map<String, List<_Shape>> measures,
  Map<String, String> indices,
  List<ReadabilityIssue> issues,
) sync* {
  final anchors = <String, Set<String>>{};
  final bars = <(Vec2, Vec2), Set<String>>{};
  for (final b in layout.busbars) {
    yield null;
    (bars[(b.startMm, b.endMm)] ??= {}).add(b.id);
    (bars[(b.endMm, b.startMm)] ??= {}).add(b.id);
  }
  for (final (i, h) in layout.openings.indexed) {
    indices[h.id] = 'H${i + 1}';
  }
  for (final (i, m) in layout.measures.indexed) {
    indices[m.id] = 'M${i + 1}';
    // Extensions may start on the ends of the bar whose length they show.
    if (bars[(m.fromMm, m.toMm)] case final owners?) {
      anchors[m.id] = owners;
    }
  }
  for (final entry in measures.entries) {
    final id = entry.key;
    final key = (id, 'measure');
    if (drawing._omitted.contains(key)) continue;
    CoreText? problem;
    for (final mark in entry.value) {
      yield null;
      if (!encloses(paper, mark.raw) || !encloses(mark.bounds, mark.raw)) {
        problem = Msg.mountMeasureClipped;
        break;
      }
      for (final hit in ink.scan(mark.bounds)) {
        if (hit.mark.id == id ||
            drawing._omitted.contains(hit.key) ||
            anchors[id]?.contains(hit.mark.id) == true) {
          continue;
        }
        if (!mark.contacts(hit.mark)) continue;
        problem = Msg.mountMeasureOverlap;
        break;
      }
      if (problem != null) break;
    }
    if (problem == null) continue;
    drawing._omitted.add(key);
    issues.add(
      ReadabilityIssue(
        ReadabilityKind.omitted,
        id,
        other: fullPageDesignation(sheet),
        omission: Msg.mountNumberedOmission(indices[id]!, problem),
        removed: true,
      ),
    );
  }
}
