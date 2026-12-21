// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

enum ReadabilityKind {
  omitted,
  overlap,
  near,
  line,
  symbol,
  titleBlock,
  outside,
  small,
  belowFloor,
}

class ReadabilityIssue {
  const ReadabilityIssue(
    this.kind,
    this.item, {
    this.other,
    this.size,
    this.omission,
  });
  final ReadabilityKind kind;
  final String item;
  final String? other;
  final double? size;
  final CoreText? omission;
  String get _sizeLabel => l10n.drawingUnitCount((size! * 10).round() / 10);
  DiagnosticSeverity get severity =>
      kind == ReadabilityKind.belowFloor
          ? DiagnosticSeverity.error
          : DiagnosticSeverity.warning;

  String get message => switch (kind) {
    ReadabilityKind.omitted => l10n.sheet(
      other!,
      '$item · ${omission!.render()}',
    ),
    ReadabilityKind.overlap => l10n.labelOverlap(item, other!),
    ReadabilityKind.near => l10n.labelTooClose(item, other!),
    ReadabilityKind.line => l10n.labelOnLine(item, other!),
    ReadabilityKind.symbol => l10n.labelOnSymbol(item, other!),
    ReadabilityKind.titleBlock => l10n.labelInTitleBlock(item),
    ReadabilityKind.outside => l10n.objectsOutsideTheUsableFrameAreaCheck(1),
    ReadabilityKind.small => l10n.labelTooSmall(item, _sizeLabel),
    ReadabilityKind.belowFloor => l10n.labelBelowFloor(item, _sizeLabel),
  };
}

class _Ink {
  const _Ink(this.id, this.bounds, this.kind, {this.group, this.path});
  final String id;
  final Rect bounds;
  final ReadabilityKind kind;
  final String? group;
  final DrawingVisual? path;
  bool touches(Rect area) => path?.intersects(area) ?? bounds.overlaps(area);
}

List<ReadabilityIssue> checkReadability(
  ProjectResolver resolver,
  Sheet sheet,
  FrameGeometry frame, {
  DocumentPage? page,
  double clearance = 1,
  double minimum = 8,
  double floor = 5,
}) {
  final area = frameContentUnits(sheet, frame);
  const epsilon = 1e-7;
  final content = Rect.fromLTWH(
    area.x,
    area.y,
    area.width,
    area.height,
  ).inflate(epsilon);
  final transform = SheetTransform(sheet);
  final title = frame.titleBlockRectMm;
  Rect? titleArea;
  if (title != null) {
    final a = transform.fromPaperMm(title.topLeft);
    final b = transform.fromPaperMm(title.bottomRight);
    titleArea = Rect.fromLTRB(a.x, a.y, b.x, b.y);
  }
  final outside = <String>{};
  final inTitle = <String>{};
  final smallest = <String, double>{};
  final pairs = <(String, String), ReadabilityIssue>{};
  final ink = SpatialIndex<_Ink>();
  final paths = <DrawingVisual>[];
  final texts = <_Ink>[];

  void check(String id, Rect rect) {
    if (rect.left < content.left ||
        rect.top < content.top ||
        rect.right > content.right ||
        rect.bottom > content.bottom) {
      outside.add(id);
    }
  }

  void text(String id, String group, Rect rect, double size) {
    if (rect.isEmpty) return;
    if (titleArea?.overlaps(rect) == true) inTitle.add(id);
    check(id, rect);
    if (size < (smallest[id] ?? double.infinity)) smallest[id] = size;
    texts.add(_Ink(id, rect, ReadabilityKind.overlap, group: group));
  }

  void obstacle(
    String id,
    Rect rect,
    ReadabilityKind kind, [
    DrawingVisual? path,
  ]) {
    ink.insert(_Ink(id, rect, kind, path: path), rect);
  }

  final layout = page?.schematic ?? SchematicLayout(resolver, sheet);
  final guides =
      sheet.mountingView == null
          ? null
          : page?.guides ?? CabinetGuides.forSheet(resolver, sheet);
  for (final entry in layout.bodies.entries) {
    for (final rect in entry.value) {
      check(entry.key, rect);
      if (!layout.terminals.containsKey(entry.key)) {
        obstacle(entry.key, rect, ReadabilityKind.symbol);
      }
    }
  }
  for (final entry in layout.addressLines.entries) {
    for (final line in entry.value) {
      text(entry.key, 'address', line.bounds, line.size);
    }
  }
  for (final entry in layout.captionLines.entries) {
    for (final line in entry.value) {
      text(entry.key, 'caption', line.bounds, line.size);
    }
  }
  for (final entry in layout.references.entries) {
    for (final link in entry.value) {
      if (!link.contactImage) text(entry.key, 'caption', link.bounds, 8.5);
    }
  }
  for (final entry in layout.contactImages.entries) {
    text(entry.key, 'contactImage', entry.value.bounds, 8.5);
  }
  for (final d in sheet.devices) {
    for (final l in layout.ports[d.id]!) {
      for (final line in l.lines) {
        text(d.id, 'pin.${l.port.ref.portId}', line, 9);
      }
    }
    if (d.symbol is TerminalSymbolSpec) {
      obstacle(
        d.id,
        Rect.fromCircle(
          center: Offset(d.position.x, d.position.y),
          radius: TerminalSymbolGeometry.defaultRadius,
        ),
        ReadabilityKind.symbol,
      );
      for (final p in geometryFor(d).ports) {
        obstacle(
          d.id,
          strokeAreas([d.position, worldPortPosition(d, p.id)]).single,
          ReadabilityKind.symbol,
        );
      }
      for (final label in layout.terminals[d.id]!) {
        text(d.id, label.bold ? 'caption' : 'number', label.bounds, label.size);
      }
    }
  }
  for (final marker in layout.markerLabels.values) {
    for (final run in marker.names) {
      text(marker.markerId, 'name', run.bounds, 10);
    }
    for (final run in marker.references) {
      text(marker.markerId, 'reference', run.bounds, 10);
    }
  }
  for (final route in layout.routes.entries) {
    for (final p in route.value) {
      check(route.key.id, Rect.fromLTWH(p.x, p.y, 0, 0));
    }
    for (final segment in strokeAreas(route.value, radius: .9)) {
      obstacle(route.key.id, segment, ReadabilityKind.line);
    }
  }
  _checkMountingBounds(resolver, sheet, guides, check);
  for (final g in sheet.visibleGraphics(printing: true)) {
    if (g.opacity == 0) continue;
    final visual = DrawingVisual(
      g,
      language: resolver.project.documentLanguage,
      minimumStroke: (page?.minimumWidthMm ?? 0) / transform.mmPerUnit,
    );
    if (g.kind == DrawingKind.text) {
      if (g.text.trim().isNotEmpty) {
        text(
          g.id,
          'text',
          visual.inkBounds,
          g.height / g.text.split('\n').length,
        );
      }
      visual.dispose();
    } else {
      check(g.id, visual.inkBounds);
      paths.add(visual);
      obstacle(g.id, visual.inkBounds, ReadabilityKind.line, visual);
    }
  }

  // A pair can meet on several lines, or both on screen and in the export.
  for (final t in texts) {
    final touching = t.bounds.inflate(epsilon);
    final range = clearance > epsilon ? t.bounds.inflate(clearance) : touching;
    for (final other in ink.query(range)) {
      if (t.id == other.id &&
          (t.group == other.group ||
              t.group == 'address' && other.kind == ReadabilityKind.symbol)) {
        continue;
      }
      final key =
          t.id.compareTo(other.id) < 0 ? (t.id, other.id) : (other.id, t.id);
      if (pairs.containsKey(key) && pairs[key]!.kind != ReadabilityKind.near) {
        continue;
      }
      if (other.touches(touching)) {
        pairs[key] = ReadabilityIssue(other.kind, t.id, other: other.id);
      } else if (clearance > 0 && other.touches(range)) {
        pairs[key] = ReadabilityIssue(
          ReadabilityKind.near,
          t.id,
          other: other.id,
        );
      }
    }
    ink.insert(t, t.bounds);
  }
  for (final visual in paths) {
    visual.dispose();
  }
  return List.unmodifiable([
    for (final d in [...layout.warnings, ...?guides?.warnings])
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
    ...pairs.values,
    for (final entry in smallest.entries)
      if (entry.value < floor)
        ReadabilityIssue(
          ReadabilityKind.belowFloor,
          entry.key,
          size: entry.value,
        )
      else if (entry.value < minimum)
        ReadabilityIssue(ReadabilityKind.small, entry.key, size: entry.value),
  ]);
}
