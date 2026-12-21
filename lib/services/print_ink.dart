// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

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
  final ink = SpatialIndex<({int order, _Shape mark, _Key? key})>(cellSize: 32);
  final groups = <_Key, List<(int, _Lettering)>>{};
  void check(String id, Rect rect) {
    if (!encloses(usable, rect)) outside.add(id);
  }

  for (final cmd in drawing._commands) {
    yield null;
    for (final mark in cmd.ink) {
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

  final labels = SpatialIndex<_Lettering>(cellSize: 32);
  for (final entry in groups.entries) {
    yield null;
    final key = entry.key;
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
      issues.add(issue);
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
