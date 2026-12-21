// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

typedef _PaintedMark = ({int order, _Shape mark, _Key? key});

Iterable<List<ReadabilityIssue>?> _auditPrint(
  DocumentPage page,
  PrintDrawing drawing,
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
  final issues = <ReadabilityIssue>[];
  var paint = 0;
  final ink = SpatialIndex<_PaintedMark>(cellSize: 32);
  final groups = <_Key, List<(int, _Lettering)>>{};
  final mechanical = <_Key, List<_Shape>>{};
  void check(String id, Rect rect) {
    if (!encloses(usable, rect)) outside.add(id);
  }

  for (final cmd in drawing._commands) {
    yield null;
    for (final mark in cmd.ink) {
      if (cmd.key case (final id, final kind)
          when kind == 'measure' ||
              kind == 'opening-cutout' ||
              kind == 'opening-center') {
        (mechanical[(id, kind)] ??= []).add(mark);
      }
      if (mark.bounds.isEmpty) continue;
      ink.insert((order: paint++, mark: mark, key: cmd.key), mark.bounds);
    }
    final row = cmd.text;
    if (row == null || row.glyphs.isEmpty) continue;
    (groups[cmd.key!] ??= []).add((paint++, row));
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
    yield* _auditMechanics(
      sheet,
      layout,
      drawing,
      paper,
      ink,
      mechanical,
      indices,
      issues,
    );
  }
  final labels = SpatialIndex<_Lettering>(cellSize: 32);
  for (final entry in groups.entries) {
    yield null;
    final key = entry.key;
    if (drawing._omitted.contains(key)) continue;
    ReadabilityIssue? issue;
    for (final (order, row) in entry.value) {
      yield null;
      final clip = row.clip?.intersect(paper) ?? paper;
      if (!encloses(clip, row.bounds)) {
        issue = ReadabilityIssue(
          ReadabilityKind.clipped,
          row.id,
          removed: true,
        );
        break;
      }
      final candidates =
          ink.query(row.bounds).toList()
            ..sort((a, b) => b.order.compareTo(a.order));
      for (final glyph in row.glyphs) {
        for (final hit in candidates) {
          final mark = hit.mark;
          if (!mark.bounds.overlaps(glyph.bounds) ||
              drawing._omitted.contains(hit.key)) {
            continue;
          }
          if (mark.kind == ReadabilityKind.covered && hit.order < order) {
            if (mark.covers(glyph)) break;
            continue;
          }
          if (!mark.touches(glyph)) continue;
          issue = ReadabilityIssue(
            mark.kind,
            row.id,
            other: mark.id,
            removed: true,
          );
          break;
        }
        if (issue != null) break;
      }
      if (issue != null) break;
      for (final previous in labels.query(row.bounds)) {
        yield null;
        if (!row.glyphs.any((q) => previous.glyphs.any(q.meets))) continue;
        issue = ReadabilityIssue(
          ReadabilityKind.overlap,
          row.id,
          other: previous.id,
          removed: true,
        );
        break;
      }
      if (issue != null) break;
      labels.insert(row, row.bounds);
    }
    if (issue != null) {
      final index = indices[key.$1];
      if (index == null) {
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
      drawing._omitted.add(key);
      for (final (_, row) in entry.value) {
        labels.remove(row);
      }
    }
  }
  yield List.unmodifiable([
    for (final d in page.warnings)
      ReadabilityIssue(
        ReadabilityKind.omitted,
        d.deviceId ??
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

Iterable<List<ReadabilityIssue>?> _auditMechanics(
  Sheet sheet,
  MountingLayout layout,
  PrintDrawing drawing,
  Rect paper,
  SpatialIndex<_PaintedMark> ink,
  Map<_Key, List<_Shape>> mechanical,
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
    if (h.ownerId case final id?) anchors[h.id] = {id};
  }
  for (final (i, m) in layout.measures.indexed) {
    indices[m.id] = 'M${i + 1}';
    // Extensions may start on the ends of the bar whose length they show.
    if (bars[(m.fromMm, m.toMm)] case final owners?) {
      anchors[m.id] = owners;
    }
  }
  for (final entry in mechanical.entries) {
    final key = entry.key;
    final (id, kind) = key;
    if (drawing._omitted.contains(key)) continue;
    CoreText? problem;
    for (final mark in entry.value) {
      yield null;
      if (!encloses(paper, mark.raw) || !encloses(mark.bounds, mark.raw)) {
        problem = switch (kind) {
          'measure' => Msg.mountMeasureClipped,
          'opening-center' => Msg.mountHoleCentrePaper,
          _ => Msg.mountHoleClipped,
        };
        break;
      }
      for (final hit in ink.scan(mark.bounds)) {
        if (hit.mark.id == id ||
            drawing._omitted.contains(hit.key) ||
            anchors[id]?.contains(hit.mark.id) == true) {
          continue;
        }
        if (!mark.contacts(hit.mark)) continue;
        problem = switch (kind) {
          'measure' => Msg.mountMeasureOverlap,
          'opening-center' => Msg.mountHoleCentreOverlap,
          _ => Msg.mountHoleOverlap,
        };
        break;
      }
      if (problem != null) break;
    }
    if (problem == null) continue;
    drawing._omitted.add(key);
    if (kind == 'opening-cutout') {
      drawing._omitted.add((id, 'opening-center'));
    }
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
