// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

enum ReadabilityKind {
  omitted,
  overlap,
  near,
  line,
  frameLine,
  symbol,
  titleBlock,
  outside,
  small,
  belowFloor,
  wireNumber,
  wireNumberOutside,
  covered,
  clipped,
}

class ReadabilityIssue {
  const ReadabilityIssue(
    this.kind,
    this.item, {
    this.other,
    this.size,
    this.sheetNumber,
    this.omission,
    this.removed = false,
  });
  final ReadabilityKind kind;
  final String item;
  final String? other, sheetNumber;
  final double? size;
  final CoreText? omission;
  final bool removed;
  String get _sizeLabel => l10n.drawingUnitCount((size! * 10).round() / 10);
  DiagnosticSeverity get severity =>
      kind == ReadabilityKind.belowFloor
          ? DiagnosticSeverity.error
          : DiagnosticSeverity.warning;

  bool get isWireNumber =>
      kind == ReadabilityKind.wireNumber ||
      kind == ReadabilityKind.wireNumberOutside;
  String get message =>
      removed && !isWireNumber ? l10n.printOmission(_reason) : _reason;
  String get _reason => switch (kind) {
    ReadabilityKind.covered => l10n.printCovered(item, other!),
    ReadabilityKind.clipped => l10n.printClipped(item),
    ReadabilityKind.omitted => l10n.sheet(
      other!,
      '$item · ${omission!.render()}',
    ),
    ReadabilityKind.wireNumber => l10n.wireNumberNoSpace(
      sheetNumber!,
      item,
      other!,
    ),
    ReadabilityKind.wireNumberOutside => l10n.wireNumberOutside(
      sheetNumber!,
      item,
      other!,
    ),
    ReadabilityKind.overlap => l10n.labelOverlap(item, other!),
    ReadabilityKind.near => l10n.labelTooClose(item, other!),
    ReadabilityKind.frameLine => l10n.textOnFrameLine(item),
    ReadabilityKind.line =>
      removed
          ? l10n.printLineInGlyph(item, other!)
          : l10n.labelOnLine(item, other!),
    ReadabilityKind.symbol => l10n.labelOnSymbol(item, other!),
    ReadabilityKind.titleBlock => l10n.labelInTitleBlock(item),
    ReadabilityKind.outside => l10n.objectsOutsideTheUsableFrameAreaCheck(1),
    ReadabilityKind.small => l10n.labelTooSmall(item, _sizeLabel),
    ReadabilityKind.belowFloor => l10n.labelBelowFloor(item, _sizeLabel),
  };
}

class _Ink {
  const _Ink(
    this.id,
    this.bounds,
    this.kind, {
    this.group,
    this.test,
    this.printed = false,
  });
  final String id;
  final Rect bounds;
  final ReadabilityKind kind;
  final String? group;
  final bool printed;
  final bool Function(Rect)? test;
  bool touches(Rect area) =>
      bounds.overlaps(area) && (test?.call(area) ?? true);
}

List<ReadabilityIssue> checkReadability(
  ProjectResolver resolver,
  Sheet sheet,
  FrameGeometry frame, {
  DocumentPage? page,
  double clearance = 1,
  double minimum = 8,
  double floor = 5,
}) =>
    page?.readability ??
    List.unmodifiable([
      if (resolver.project.wireNumbers?.visible == true &&
          identical(resolver.sheets[sheet.id], sheet))
        ...layoutDocument(resolver.project)
            .firstPageFor(sheet.id)
            .readability
            .where((issue) => issue.isWireNumber),
      ..._readabilitySteps(
        resolver,
        sheet,
        frame,
        clearance: clearance,
        minimum: minimum,
        floor: floor,
      ).last!,
    ]);

Iterable<List<ReadabilityIssue>?> _readabilitySteps(
  ProjectResolver resolver,
  Sheet sheet,
  FrameGeometry frame, {
  double clearance = 1,
  double minimum = 8,
  double floor = 5,
}) sync* {
  final area = frameContentUnits(sheet, frame);
  const epsilon = 1e-7;
  final content = Rect.fromLTWH(
    area.x,
    area.y,
    area.width,
    area.height,
  ).inflate(epsilon);
  final transform = SheetTransform(sheet);
  const minStroke = 0.0;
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
    ink.insert(_Ink(id, rect, kind, test: path?.intersects), rect);
  }

  final layout = SchematicLayout(resolver, sheet, printing: true);
  final guides =
      sheet.mountingView == null
          ? null
          : CabinetGuides.forSheet(resolver, sheet);
  for (final entry in layout.bodies.entries) {
    yield null;
    for (final rect in entry.value) {
      check(entry.key, rect);
      if (!layout.terminals.containsKey(entry.key)) {
        final stroke = math.max(SymbolDefinition.strokeWidth, minStroke);
        obstacle(
          entry.key,
          sheet.devices.isNotEmpty && layout.ports.containsKey(entry.key)
              ? rect.inflate(stroke / 2)
              : rect,
          ReadabilityKind.symbol,
        );
      }
    }
  }
  for (final entry in layout.addressLines.entries) {
    yield null;
    for (final line in entry.value) {
      text(entry.key, 'address', line.bounds, line.size);
    }
  }
  for (final id in layout.captionLines.keys) {
    yield null;
    for (final line in layout.printableLines(id)) {
      text(id, 'caption', line.bounds, line.size);
    }
  }
  for (final entry in layout.references.entries) {
    yield null;
    for (final link in entry.value) {
      text(
        entry.key,
        link.contactImage ? 'contactImage' : 'caption',
        link.bounds,
        8.5,
      );
    }
  }
  for (final entry in layout.contactImages.entries) {
    yield null;
    for (final label in entry.value.labels) {
      text(entry.key, 'contactImage', label.bounds, 8.5);
    }
    for (final shape in entry.value.graphics.whereType<SymbolPath>()) {
      for (final rect in strokeAreas(
        shape.points,
        radius: math.max(SymbolDefinition.strokeWidth, minStroke) / 2,
      )) {
        obstacle(
          entry.key,
          rect.shift(entry.value.bounds.topLeft),
          ReadabilityKind.symbol,
        );
      }
    }
  }
  for (final d in sheet.devices) {
    yield null;
    for (final l in layout.ports[d.id]!) {
      for (final line in l.lines) {
        text(d.id, 'pin.${l.port.ref.portId}', line, 9);
      }
    }
    if (d.symbol is BuiltinSymbolSpec &&
        !layout.symbolGraphics.containsKey(d.id)) {
      for (final shape
          in orientSymbol(
            resolver.builtinGraphics(d),
            d.transform,
          ).whereType<SymbolText>()) {
        for (final row in symbolTextRows(d, shape)) {
          texts.add(
            _Ink(
              d.id,
              row.bounds,
              ReadabilityKind.overlap,
              group: 'address',
              printed: true,
            ),
          );
        }
      }
    }
    if (d.symbol is! TerminalSymbolSpec) {
      for (final p in resolver.ports(d)) {
        final v = p.geometry.point;
        obstacle(
          d.id,
          Rect.fromCircle(
            center: Offset(v.x, v.y),
            radius: 2.4 + math.max(1.0, minStroke) / 2,
          ),
          ReadabilityKind.symbol,
        );
      }
    }
    if (d.symbol is TerminalSymbolSpec) {
      final radius = math.max(SymbolDefinition.strokeWidth, minStroke) / 2;
      obstacle(
        d.id,
        Rect.fromCircle(
          center: Offset(d.position.x, d.position.y),
          radius: TerminalSymbolGeometry.defaultRadius + radius,
        ),
        ReadabilityKind.symbol,
      );
      for (final p in geometryFor(d).ports) {
        obstacle(
          d.id,
          strokeAreas([
            d.position,
            worldPortPosition(d, p.id),
          ], radius: radius).single,
          ReadabilityKind.symbol,
        );
      }
      for (final label in layout.terminals[d.id]!) {
        text(d.id, label.bold ? 'caption' : 'number', label.bounds, label.size);
      }
    }
  }
  for (final entry in layout.cableLabels.entries) {
    yield null;
    text(
      entry.key.$1,
      'cable.${entry.key.$2}',
      entry.value.bounds,
      entry.value.size,
    );
  }
  for (final marker in layout.markerLabels.values) {
    yield null;
    for (final run in marker.names) {
      text(marker.markerId, 'name', run.bounds, 10);
    }
    for (final run in marker.references) {
      text(marker.markerId, 'reference', run.bounds, 10);
    }
  }
  final jumps = WireJumps.forSheet(sheet);
  for (final route in layout.routes.entries) {
    yield null;
    for (final p in route.value) {
      check(route.key.id, Rect.fromLTWH(p.x, p.y, 0, 0));
    }
    for (final path in jumps[route.key.id] ?? [route.value]) {
      for (final segment in strokeAreas(
        path,
        radius: math.max(.9, minStroke / 2),
      )) {
        obstacle(route.key.id, segment, ReadabilityKind.line);
      }
    }
  }
  _checkMountingBounds(resolver, sheet, guides, check);
  final language = resolver.project.documentLanguage;
  for (final g in sheet.visibleGraphics(printing: true)) {
    yield null;
    if (g.opacity == 0) continue;
    if (g.kind != DrawingKind.text) {
      final visual = DrawingVisual(
        g,
        language: language,
        minimumStroke: minStroke,
        includeText: false,
      );
      check(g.id, visual.inkBounds);
      paths.add(visual);
      obstacle(g.id, visual.inkBounds, ReadabilityKind.line, visual);
    }
    final label = g.kind == DrawingKind.text ? g : g.dimensionLabel(language);
    if (label != null) {
      final height = label.height / label.text.split('\n').length;
      for (final row in GraphicTextLayout(label).rows) {
        text(g.id, 'text', row.bounds, height);
      }
    }
  }

  // A pair can meet on several lines, or both on screen and in the export.
  for (final t in texts) {
    yield null;
    final touching = t.bounds.inflate(epsilon);
    final range = clearance > epsilon ? t.bounds.inflate(clearance) : touching;
    for (final other in ink.query(range)) {
      yield null;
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
      final printOnly = t.printed || other.printed;
      if (other.touches(printOnly ? t.bounds.deflate(epsilon) : touching)) {
        pairs[key] = ReadabilityIssue(other.kind, t.id, other: other.id);
      } else if (!printOnly &&
          t.id != other.id &&
          clearance > 0 &&
          other.touches(range)) {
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
    yield null;
    visual.dispose();
  }
  yield List.unmodifiable([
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
