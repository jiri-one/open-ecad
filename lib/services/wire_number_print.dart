// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'document_layout.dart';

Future<List<ReadabilityIssue>> prepareWireNumberIssues(
  EcadProject project,
  ExportOptions options,
  bool Function() cancelled,
) async {
  await Future<void>.delayed(Duration.zero);
  if (cancelled()) return const [];
  final slice = Stopwatch()..start();
  final ids = options.sheetIds;
  final issues = <ReadabilityIssue>[];
  Iterable<void> steps() sync* {
    for (final document in prepareExportLayout(
      project,
      sheetIds: ids,
      options: options,
    )) {
      yield null;
      if (document == null) continue;
      for (final page in document.pages) {
        if (!page.sheet.type.electrical ||
            ids != null && !ids.contains(page.sheet.id)) {
          continue;
        }
        yield* SchematicLayout.prepare(
          page._resolver,
          page.sheet,
          printing: true,
        );
        issues.addAll(page.wireNumberIssues);
        yield null;
      }
    }
  }

  for (final _ in steps()) {
    if (slice.elapsedMilliseconds < 8) continue;
    await Future<void>.delayed(Duration.zero);
    if (cancelled()) return const [];
    slice.reset();
  }
  return issues;
}

typedef _NumberPrint =
    ({
      List<MapEntry<String, SchematicTextLine>> lines,
      List<ReadabilityIssue> issues,
    });

_NumberPrint _printWireNumbers(
  SchematicPrint drawing,
  PreparedFrameLayout frame,
  ExportOptions options,
) {
  const empty = (
    lines: <MapEntry<String, SchematicTextLine>>[],
    issues: <ReadabilityIssue>[],
  );
  final sheet = drawing._sheet;
  if (drawing._resolver.project.wireNumbers?.visible != true ||
      !sheet.type.electrical) {
    return empty;
  }
  final layout = drawing.layout;
  if (layout.wireNumbers.isEmpty) return empty;
  final transform = SheetTransform(sheet);
  final b = transform.paperBoundsUnits;
  final paper = Rect.fromLTWH(b.x, b.y, b.width, b.height).inflate(1e-7);
  final ink = _NumberInk(transform, options);
  final candidates = <String, List<_NumberGlyph>>{};
  for (final entry in layout.wireNumbers.entries) {
    final line = entry.value;
    final start = Offset(line.bounds.left, line.baseline);
    final run = ink.run(line.text, line.bold, line.size);
    candidates[entry.key] = [
      for (final box in run.boxes) ink.watch(box.shift(start)),
    ];
  }
  ink.draw(drawing, frame);
  final lines = <MapEntry<String, SchematicTextLine>>[];
  final issues = <ReadabilityIssue>[];
  for (final entry in layout.wireNumbers.entries) {
    final glyphs = candidates[entry.key]!;
    glyphs.forEach(ink._glyphs.remove);
    final outside = glyphs.any((g) => !encloses(paper, g.bounds));
    if (outside || glyphs.any((g) => g.visibleInk != null)) {
      issues.add(
        ReadabilityIssue(
          outside
              ? ReadabilityKind.wireNumberOutside
              : ReadabilityKind.wireNumber,
          entry.key,
          sheetNumber: fullPageDesignation(sheet),
          other: entry.value.text,
        ),
      );
    } else {
      lines.add(entry);
      // A discarded number cannot hide a later one.
      for (final g in glyphs) {
        ink.paint(Path()..addRect(g.bounds));
      }
    }
  }
  return (lines: List.unmodifiable(lines), issues: List.unmodifiable(issues));
}

class _NumberGlyph {
  _NumberGlyph(this.bounds);
  final Rect bounds;
  late final Rect area = bounds.inflate(.1);
  Path? visibleInk;

  void paint(Path shape, bool erase) {
    final previous = visibleInk;
    if (erase && previous == null) return;
    if (!area.overlaps(shape.getBounds())) return;
    final hit = Path.combine(
      PathOperation.intersect,
      Path()..addRect(area),
      shape,
    );
    if (hit.getBounds().isEmpty) return;
    if (previous == null) {
      visibleInk = hit;
      return;
    }
    final result = Path.combine(
      erase ? PathOperation.difference : PathOperation.union,
      previous,
      hit,
    );
    visibleInk = result.getBounds().isEmpty ? null : result;
  }
}

// Numbers are painted last. Only ink under their glyphs needs compositing.
class _NumberInk {
  _NumberInk(this.transform, this.options);
  final SheetTransform transform;
  final ExportOptions options;
  final _glyphs = SpatialIndex<_NumberGlyph>(cellSize: 32);
  final _runs = <(String, bool, double), PrintRun>{};
  double width(double value) =>
      math.max(value, options.minimumWidthMm / transform.mmPerUnit);
  static Offset _at(Vec2 point) => Offset(point.x, point.y);

  _NumberGlyph watch(Rect box) {
    final glyph = _NumberGlyph(box);
    _glyphs.insert(glyph, glyph.area);
    return glyph;
  }

  PrintRun run(String text, bool bold, double size) =>
      _runs.putIfAbsent((text, bold, size), () {
        if (ExportFonts.loaded != null) return PrintRun(text, bold, size);
        final metrics = measureGraphicText(text, bold, size);
        return PrintRun.fallback(
          metrics.width,
          Rect.fromLTWH(0, -metrics.ascent, metrics.width, metrics.lineHeight),
        );
      });

  void paint(Path path, {bool erase = false}) {
    for (final g in _glyphs.query(path.getBounds())) {
      g.paint(path, erase);
    }
  }

  void _line(Offset a, Offset b, double thickness, {bool round = false}) {
    final d = b - a;
    if (d == Offset.zero) return;
    final n = Offset(-d.dy, d.dx) * (thickness / (2 * d.distance));
    paint(Path()..addPolygon([a - n, b - n, b + n, a + n], true));
    if (round) {
      _circle(a, thickness / 2);
      _circle(b, thickness / 2);
    }
  }

  void _circle(
    Offset center,
    double radius, {
    double stroke = 0,
    bool solid = true,
    bool white = false,
  }) {
    final p =
        Path()..addOval(
          Rect.fromCircle(center: center, radius: radius + stroke / 2),
        );
    if (!solid && radius > stroke / 2) {
      final inside = Rect.fromCircle(
        center: center,
        radius: radius - stroke / 2,
      );
      p
        ..fillType = PathFillType.evenOdd
        ..addOval(inside);
      if (white) paint(Path()..addOval(inside), erase: true);
    }
    paint(p);
  }

  Matrix4 _place(
    Offset origin,
    double degrees, [
    double sx = 1,
    double sy = 1,
  ]) =>
      Matrix4.identity()
        ..translateByDouble(origin.dx, origin.dy, 0, 1)
        ..rotateZ(degrees * math.pi / 180)
        ..scaleByDouble(sx, sy, 1, 1);

  void _text(
    String text,
    double x,
    double baseline,
    double size, {
    Matrix4? place,
    bool bold = false,
    bool centered = false,
    double? length,
    Rect? clip,
  }) {
    final metrics = run(text, bold, size);
    final ratio =
        length == null || metrics.width == 0 ? 1.0 : length / metrics.width;
    final start = centered ? x - metrics.width / 2 : x;
    for (final box in metrics.boxes) {
      final r = Rect.fromLTRB(
        start + box.left * ratio,
        baseline + box.top,
        start + box.right * ratio,
        baseline + box.bottom,
      );
      final visible = clip == null ? r : r.intersect(clip);
      if (visible.isEmpty) continue;
      final p = Path()..addRect(visible);
      paint(place == null ? p : p.transform(place.storage));
    }
  }

  void draw(SchematicPrint drawing, PreparedFrameLayout frame) {
    Offset units(Vec2 p) => _at(transform.fromPaperMm(p));
    final scale = 1 / transform.mmPerUnit;
    final paper = _place(units(Vec2.zero), 0, scale, scale);
    for (final stroke in frame.source.geometry.strokesMm) {
      _line(
        units(stroke.fromMm),
        units(stroke.toMm),
        width(stroke.widthMm * scale),
      );
    }
    if (frame.source.geometry.logo case final logo?) {
      final r = logo.rectMm;
      _image(
        logo.imageData,
        units(r.topLeft),
        r.width * scale,
        r.height * scale,
        0,
        1,
      );
    }
    for (final label in frame.lines) {
      _text(
        label.text,
        label.offset.dx,
        label.baseline,
        label.fontSize,
        bold: label.bold,
        place: paper,
        clip: label.clip,
      );
    }
    drawing.replay(
      graphic: _graphic,
      marker: (marker, labels) {
        _symbol(
          marker.definition.graphics,
          _at(marker.symbolOrigin),
          marker.rotation,
        );
        for (final label in labels.names.followedBy(labels.references)) {
          _text(
            label.text,
            label.origin.dx,
            label.origin.dy + label.baseline,
            10,
            place: _place(label.center, -label.angle.toDouble()),
          );
        }
      },
      device: (item) => _device(item, drawing.layout),
      corner: (corner, r) {
        for (final path in corner.paths) {
          _polyline(path, round: false);
        }
        if (r > 0) _circle(_at(corner.position), r);
      },
      wire: (id, route, paths) {
        for (final path in paths) {
          _polyline(path, round: true);
        }
        if (route.conflict case final conflict?) {
          final c = _at(conflict);
          _circle(c, 7, stroke: width(2), solid: false, white: true);
          _line(c + const Offset(0, -4), c + const Offset(0, 1), width(2));
          _line(c + const Offset(0, 3), c + const Offset(0, 4), width(2));
        }
      },
    );
  }

  void _polyline(List<Vec2> points, {required bool round}) {
    for (var i = 1; i < points.length; ++i) {
      _line(_at(points[i - 1]), _at(points[i]), width(1.8), round: round);
      if (!round && i > 1) _circle(_at(points[i - 1]), width(1.8) / 2);
    }
  }

  void _symbol(
    List<SymbolPrimitive> graphics,
    Offset origin, [
    double degrees = 0,
  ]) {
    final t = _place(origin, degrees);
    final thickness = width(SymbolDefinition.strokeWidth);
    Offset point(Vec2 p) => MatrixUtils.transformPoint(t, _at(p));
    for (final s in graphics) {
      switch (s) {
        case SymbolPath(:final points, :final closed, :final filled):
          final path = points.map(point).toList();
          if (filled) paint(Path()..addPolygon(path, true));
          if (closed) path.add(path.first);
          for (var i = 1; i < path.length; ++i) {
            _line(path[i - 1], path[i], thickness, round: true);
          }
        case SymbolCircle(:final center, :final radius, :final filled):
          _circle(point(center), radius, solid: filled, stroke: thickness);
        case SymbolText():
          _text(
            s.text,
            s.position.x,
            s.baseline,
            s.size,
            centered: s.centered,
            place: t,
          );
      }
    }
  }

  void _device(PrintedDevice item, SchematicLayout layout) {
    final device = item.device;
    final id = device.id;
    final center = _at(device.position);
    final thickness = width(SymbolDefinition.strokeWidth);
    void line(SchematicTextLine l) =>
        _text(l.text, l.bounds.left, l.baseline, l.size, bold: l.bold);
    switch (device.symbol) {
      case TerminalSymbolSpec():
        final t = item.terminal;
        for (final arm in t.arms) {
          _line(_at(arm.start), _at(arm.end), thickness);
        }
        _circle(center, t.radius, stroke: thickness, solid: false, white: true);
        layout.terminals[id]!.forEach(line);
      case BuiltinSymbolSpec() || PortBlockSpec():
        if (device.symbol case PortBlockSpec(width: final w, height: final h)) {
          final t = _place(center, device.rotation);
          final box = Rect.fromLTWH(-w / 2, -h / 2, w, h);
          final outer = Path()..addRect(box.inflate(thickness / 2));
          final inner = box.deflate(thickness / 2);
          if (!inner.isEmpty) {
            outer
              ..fillType = PathFillType.evenOdd
              ..addRect(inner);
            paint((Path()..addRect(inner)).transform(t.storage), erase: true);
          }
          paint(outer.transform(t.storage));
        } else {
          _symbol(item.symbol, center);
        }
        for (final p in item.ports) {
          _circle(_at(p), 2.4, stroke: width(1), solid: false, white: true);
        }
        layout.captionLines[id]!.forEach(line);
    }
    for (final p in layout.ports[id]!) {
      for (final (i, text) in p.text.split('\n').indexed) {
        _text(text, p.bounds.left, p.baselines[i], 9);
      }
    }
    if (layout.contactImages[id] case final image?) {
      _symbol(image.graphics, image.bounds.topLeft);
      for (final l in image.labels) {
        _text(l.text, l.bounds.left, l.baseline, 8.5);
      }
    }
    for (final l in layout.references[id] ?? const <DeviceCrossReference>[]) {
      _text(l.text, l.bounds.left, l.baseline, 8.5);
    }
  }

  void _graphic(PrintedGraphic item) {
    final g = item.element;
    if (g.opacity == 0) return;
    final mono = options.mode == PrintMode.monochrome;
    switch (g.kind) {
      case DrawingKind.path:
        final body = item.body.copyWith(
          path: item.body.path,
          strokeWidth: math.max(.01, width(g.strokeWidth)),
        );
        if (g.fill case final fill?) {
          final white =
              mono
                  ? !item.decoration &&
                      monochromeBackground(fill, outlined: g.stroke != null)
                  : fill.toLowerCase() == '#ffffff';
          if (!white || g.opacity == 1 || mono) {
            final shape = DrawingVisual(body);
            paint(
              shape.path!.transform(
                _place(_at(g.position), g.rotation).storage,
              ),
              erase: white,
            );
            shape.dispose();
          }
        }
        if (g.stroke case final color?) {
          final white = !mono && color.toLowerCase() == '#ffffff';
          if (!white || g.opacity == 1) {
            final visual = DrawingVisual(body.copyWith(fill: null));
            final stroke = visual.printedStroke();
            if (stroke != null &&
                _glyphs.query(stroke.searchBounds).isNotEmpty) {
              for (final piece in stroke.strokeOutlines()) {
                paint(piece, erase: white);
              }
            }
            if (!identical(visual, stroke)) stroke?.dispose();
            visual.dispose();
          }
        }
      case DrawingKind.text:
        final layout = item.text;
        for (final row in layout.rows) {
          _text(
            row.text,
            row.left,
            row.baseline,
            g.fontSize,
            bold: g.bold,
            length: row.width,
            place: _place(
              _at(g.position),
              g.rotation,
              layout.scaleX,
              layout.scaleY,
            ),
          );
        }
      case DrawingKind.image:
        _image(
          g.imageData,
          _at(g.position),
          g.width,
          g.height,
          g.rotation,
          g.opacity,
        );
    }
  }

  void _image(
    String data,
    Offset origin,
    double w,
    double h,
    double degrees,
    double opacity,
  ) {
    final t = _place(origin, degrees);
    final hits = _glyphs.query(
      MatrixUtils.transformRect(t, Rect.fromLTWH(0, 0, w, h)),
    );
    if (hits.isEmpty) return;
    final image = printPixels(data);
    t.scaleByDouble(w / image.width, h / image.height, 1, 1);
    final inverse = Matrix4.inverted(t);
    final bounds = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    for (final glyph in hits) {
      final area = MatrixUtils.transformRect(
        inverse,
        glyph.area,
      ).intersect(bounds);
      if (area.isEmpty) continue;
      for (var y = area.top.floor(); y < area.bottom; y++) {
        int start = 0;
        bool? erase;
        for (var x = area.left.floor(); x <= area.right.ceil(); x++) {
          bool? next;
          if (x < area.right) {
            final p = image.getPixel(x, y);
            if (p.a > 0) {
              final white =
                  options.mode == PrintMode.monochrome
                      ? printLuma(p.r.toInt(), p.g.toInt(), p.b.toInt()) >= 128
                      : p.r == 255 && p.g == 255 && p.b == 255;
              if (!white || opacity == 1 && p.a == 255) next = white;
            }
          }
          if (erase == next) continue;
          if (erase != null) {
            final line = Rect.fromLTRB(
              start.toDouble(),
              y.toDouble(),
              x.toDouble(),
              y + 1.0,
            );
            glyph.paint((Path()..addRect(line)).transform(t.storage), erase);
          }
          start = x;
          erase = next;
        }
      }
    }
  }
}
