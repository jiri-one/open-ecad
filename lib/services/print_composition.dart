// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'document_layout.dart';

class _PrintComposer {
  _PrintComposer(this.page);
  final DocumentPage page;
  final drawing = PrintDrawing();
  ProjectResolver get resolver => page._resolver;
  Sheet get sheet => page.sheet;
  late final _transform = SheetTransform(sheet);
  late final _paper = _Placement(
    _at(_transform.fromPaperMm(Vec2.zero)),
    0,
    1 / _transform.mmPerUnit,
    1 / _transform.mmPerUnit,
  );
  late final resources = _Palette(page.mode);
  late final _ink = resources.ink('#1e293b');
  late final _symbol = resources.ink('#26374d');
  late final _muted = resources.ink('#526276');
  late final _minimum = page.minimumWidthMm / _transform.mmPerUnit;
  double _width(double requested) => math.max(requested, _minimum);
  Offset _at(Vec2 point) => Offset(point.x, point.y);
  int _nextId = 0;
  String _clipId(String type) => 'p${page.index}_${type}_${_nextId++}';
  String _clip(String id, Rect r) =>
      '<defs><clipPath id="$id"><rect x="${_n(r.left)}" y="${_n(r.top)}" width="${_n(r.width)}" height="${_n(r.height)}"/></clipPath></defs>';
  String _color(Color color) =>
      '#${color.toARGB32().toRadixString(16).substring(2)}';

  Iterable<void> compose() sync* {
    drawing._add(
      '<rect width="${_n(page.sizeMm.width)}" height="${_n(page.sizeMm.height)}" fill="#ffffff"/>',
    );
    final frame = page.frame;
    for (final l in frame.source.geometry.strokesMm) {
      yield null;
      final width = math.max(l.widthMm, page.minimumWidthMm);
      final a = _at(l.fromMm), b = _at(l.toMm);
      drawing._add(
        '<path d="M${_n(a.dx)} ${_n(a.dy)} L${_n(b.dx)} ${_n(b.dy)}" fill="none" stroke="$_ink" stroke-width="${_n(width)}"/>',
        ink: [
          _stroke(
            'frame',
            _paper.at(a),
            _paper.at(b),
            width / _transform.mmPerUnit,
            kind: ReadabilityKind.frameLine,
          ),
        ],
      );
    }
    if (frame.source.geometry.logo case final logo?) {
      final r = logo.rectMm;
      _image('logo', logo.imageData, Vec2(r.x, r.y), r.width, r.height);
    }
    drawing._add('<g data-frame="true" fill="$_ink" xml:space="preserve">');
    final slots = <int, String>{};
    for (final row in frame.lines) {
      yield null;
      final id = slots.putIfAbsent(row.slotIndex, () {
        final id = _clipId('frame');
        drawing._add(_clip(id, row.clip));
        return id;
      });
      _row(
        (frame.source.texts[row.slotIndex].id, 'field.${row.slotIndex}'),
        row.text,
        row.fontSize,
        row.offset.dx,
        row.baseline,
        place: _paper,
        bold: row.bold,
        clip: _paper.box(row.clip).bounds,
        fixed: true,
        prefix: '<g clip-path="url(#$id)">',
        suffix: '</g>',
        run: row.run,
      );
    }
    drawing._add('</g>');
    if (sheet.harnessId != null) {
      yield* HarnessIndex(resolver.project).prepare();
      yield* _nailboard(page.printed.nailboard!);
      return;
    }
    if (page.report case final report?) {
      yield* _report(report);
      return;
    }
    final offset = _transform.offsetMm, scale = _transform.mmPerUnit;
    final start =
        '<g transform="translate(${_n(offset.x)} ${_n(offset.y)}) scale(${_n(scale)})"><g font-family="Noto Sans" fill="$_ink">';
    drawing._add(start);
    for (final g in sheet.visibleGraphics(printing: true)) {
      yield null;
      if (g.kind == DrawingKind.image) {
        drawing._add('</g></g>');
        _image(
          g.id,
          g.imageData,
          _transform.toPaperMm(g.position),
          g.width * scale,
          g.height * scale,
          rotation: g.rotation,
          opacity: g.opacity,
          layer: start,
          source: g,
        );
        drawing._add(start);
      } else {
        _graphic(g, g.id);
      }
    }
    if (sheet.mountingView != null) yield* _mounting();
    final schematic = page.schematic;
    for (final entry in schematic.cableLabels.entries) {
      yield null;
      _label((entry.key.$1, 'cable.${entry.key.$2}'), entry.value);
    }
    for (final marker in sheet.continuations) {
      yield null;
      _continuation(marker, schematic.markerLabels[marker.id]!);
    }
    for (final device in sheet.devices) {
      yield null;
      _device(device, schematic);
    }
    for (final corner in sheet.corners) {
      yield null;
      for (final path in corner.paths) {
        _polyline(
          corner.id,
          path,
          _symbol,
          attribute: ' data-corner="${_xml(corner.id)}"',
        );
      }
      final r = corner.dotRadius(sheet.teeDot);
      if (r > 0) {
        final p = corner.position;
        drawing._add(
          '<circle data-junction="${_xml(corner.id)}" cx="${_n(p.x)}" cy="${_n(p.y)}" r="${_n(r)}" fill="$_symbol"/>',
          ink: _circle(corner.id, _at(p), r, 0, fill: true, darkFill: true),
        );
      }
    }
    final jumps = WireJumps.forSheet(sheet);
    for (final entry in schematic.routes.entries) {
      yield null;
      final id = entry.key.id;
      final route = SheetRouting(sheet).route(entry.key);
      final conflict = route.conflict;
      final stroke = resources.ink(
        route.unverified
            ? '#bf6500'
            : conflict == null
            ? '#26374d'
            : '#c62828',
      );
      for (final path in jumps[id] ?? [entry.value]) {
        _polyline(id, path, stroke, round: true);
      }
      if (conflict != null) {
        final c = _at(conflict);
        drawing._add(
          '<g data-${route.unverified ? 'route-unverified' : 'no-route'}="${_xml(id)}" transform="translate(${_n(conflict.x)} ${_n(conflict.y)})">'
          '<circle cx="0" cy="0" r="7" stroke="$stroke" stroke-width="${_n(_width(2))}" fill="#ffffff"/>'
          '<path d="M0 -4 L0 1 M0 3 L0 4" stroke="$stroke" stroke-width="${_n(_width(2))}"/></g>',
          ink: [
            ..._circle(id, c, 7, _width(2), fill: true),
            _stroke(
              id,
              c + const Offset(0, -4),
              c + const Offset(0, 1),
              _width(2),
            ),
            _stroke(
              id,
              c + const Offset(0, 3),
              c + const Offset(0, 4),
              _width(2),
            ),
          ],
        );
      }
    }
    for (final entry in schematic.wireNumbers.entries) {
      yield null;
      final line = entry.value;
      _row(
        (entry.key, 'wireNumber'),
        line.text,
        line.size,
        line.bounds.left,
        line.baseline,
        data: ' data-wire-number="${_xml(entry.key)}"',
        fixed: true,
        fill: _symbol,
      );
    }
    drawing._add('</g></g>');
    for (final p in _panels.query(
      _paper
          .box(Rect.fromLTWH(0, 0, page.sizeMm.width, page.sizeMm.height))
          .bounds,
    )) {
      p.visual.dispose();
    }
  }

  void _image(
    String id,
    String data,
    Vec2 origin,
    double width,
    double height, {
    double rotation = 0,
    double opacity = 1,
    DrawingElement? source,
    String layer = "",
  }) {
    final position = _at(origin);
    final box = _Placement(
      _paper.at(position),
      rotation,
      _paper.sx,
      _paper.sy,
    ).box(Rect.fromLTWH(0, 0, width, height));
    final p = source?.position ?? origin;
    final w = source == null ? width.toStringAsFixed(6) : _n(source.width);
    final h = source == null ? height.toStringAsFixed(6) : _n(source.height);
    drawing._add(
      '$layer<g transform="translate(${_n(p.x)} ${_n(p.y)}) rotate(${_n(rotation)})" opacity="${_n(opacity)}">'
      '<image x="0" y="0" width="$w" height="$h" preserveAspectRatio="none" href="data:image/png;base64,{image}"/></g>${source == null ? "" : "</g></g>"}',
      image: (
        data: data,
        origin: origin,
        width: width,
        height: height,
        rotation: rotation,
        opacity: opacity,
      ),
      ink: [
        if (opacity > 0)
          _Shape(
            id,
            ReadabilityKind.covered,
            box.bounds,
            box.meets,
            box.includes,
            bitmap: (data, box),
            opacity: opacity,
          ),
      ],
    );
  }

  void _polyline(
    String id,
    List<Vec2> p,
    String ink, {
    bool round = false,
    String attribute = '',
  }) {
    if (p.length < 2) return;
    final width = _width(1.8);
    drawing._add(
      '<polyline$attribute points="${p.map((v) => '${_n(v.x)},${_n(v.y)}').join(' ')}" fill="none" stroke="$ink" stroke-width="${_n(width)}" stroke-linejoin="round"${round ? ' stroke-linecap="round"' : ''}/>',
      ink: [
        for (var i = 1; i < p.length; i++)
          _stroke(id, _at(p[i - 1]), _at(p[i]), width, round: round),
        if (!round)
          for (var i = 1; i < p.length - 1; i++)
            ..._circle(id, _at(p[i]), 0, width),
      ],
    );
  }

  Iterable<void> _nailboard(Nailboard board) sync* {
    drawing._board = board;
    drawing._boardMinimum = page.minimumWidthMm;
    drawing._add(
      '<g data-nailboard="${_xml(sheet.harnessId!)}" fill="$_ink" xml:space="preserve">',
    );
    for (final line in board.lines) {
      final a = _at(line.start), b = _at(line.end);
      final width = math.max(line.width, page.minimumWidthMm);
      final kind = line == board.rule ? 'rule' : 'branch';
      drawing._add(
        '<path data-$kind="${_xml(line.id)}" d="M${_n(a.dx)} ${_n(a.dy)} L${_n(b.dx)} ${_n(b.dy)}" fill="none" stroke="$_ink" stroke-width="${_n(width)}"/>',
        ink: [
          _stroke(
            line.id,
            _paper.at(a),
            _paper.at(b),
            width / _transform.mmPerUnit,
          ),
        ],
      );
      yield null;
    }
    for (final p in board.pins) {
      drawing._add(
        '<circle cx="${_n(p.x)}" cy="${_n(p.y)}" r="${_n(Nailboard.pinRadius)}" fill="$_ink"/>',
        ink: _circle(
          sheet.id,
          _paper.at(_at(p)),
          Nailboard.pinRadius / _transform.mmPerUnit,
          0,
          fill: true,
          darkFill: true,
        ),
      );
      yield null;
    }
    for (final t in board.texts) {
      _row(
        (t.id, 'nailboard'),
        t.run.source,
        t.run.size,
        t.baseline.x,
        t.baseline.y,
        place: _paper,
        bold: t.run.bold,
        run: t.run,
        fixed: true,
      );
      yield null;
    }
    drawing._add('</g>');
  }

  Iterable<void> _report(ReportPage report) sync* {
    final width = math.max(.18, page.minimumWidthMm);
    for (final box in report.boxes) {
      yield null;
      final r = box.rect;
      final fill =
          box.fill == null
              ? 'none'
              : resources.fill(_color(box.fill!), background: true);
      drawing._add(
        '<rect x="${_n(r.left)}" y="${_n(r.top)}" width="${_n(r.width)}" height="${_n(r.height)}" fill="$fill" stroke="${resources.ink(_color(reportGrid))}" stroke-width="${_n(width)}"/>',
        ink: _outline(
          sheet.id,
          _paper.box(r),
          width / _transform.mmPerUnit,
          fill: box.fill != null,
        ),
      );
    }
    for (final t in report.texts) {
      yield null;
      _row(
        ('${sheet.id}.${t.object + 1}', 'report'),
        t.text,
        t.fontSize,
        t.x,
        t.baseline,
        place: _paper,
        bold: t.bold,
        fixed: true,
        run: t.run,
        searchText: t.source,
        fill: resources.ink(_color(t.color)),
      );
    }
  }

  void _device(Device d, SchematicLayout layout) {
    final id = d.id, p = d.position;
    final origin = _at(p);
    final width = _width(SymbolDefinition.strokeWidth);
    final opening = '<g data-device="${_xml(id)}"';
    switch (d.symbol) {
      case TerminalSymbolSpec(:final sides):
        final t = TerminalSymbolGeometry(
          sides: sides,
          center: p,
          quarterTurns: d.rotation ~/ 90,
          mirrored: d.mirrored,
        );
        drawing._add(
          '$opening stroke="$_symbol" stroke-width="${_n(width)}" fill="none">',
        );
        for (final arm in t.arms) {
          final a = arm.start, b = arm.end;
          drawing._add(
            '<line x1="${_n(a.x)}" y1="${_n(a.y)}" x2="${_n(b.x)}" y2="${_n(b.y)}"/>',
            ink: [
              _stroke(id, _at(a), _at(b), width, kind: ReadabilityKind.symbol),
            ],
          );
        }
        drawing._add(
          '<circle cx="${_n(p.x)}" cy="${_n(p.y)}" r="${_n(t.radius)}" fill="#ffffff"/></g>',
          ink: _circle(
            id,
            origin,
            t.radius,
            width,
            fill: true,
            kind: ReadabilityKind.symbol,
          ),
        );
        for (final l in layout.terminals[id]!) {
          _label((id, l.bold ? 'caption' : 'number'), l);
        }
      case BuiltinSymbolSpec() || PortBlockSpec():
        drawing._add(
          '$opening transform="translate(${_n(p.x)} ${_n(p.y)})" stroke="$_symbol" stroke-width="${_n(width)}" stroke-linecap="round" stroke-linejoin="round" fill="none">',
        );
        if (d.symbol case PortBlockSpec(width: final w, height: final h)) {
          drawing._add(
            '<rect transform="rotate(${_n(d.rotation)})" x="${_n(-w / 2)}" y="${_n(-h / 2)}" width="${_n(w)}" height="${_n(h)}" fill="#ffffff"/>',
            ink: _outline(
              id,
              _Placement(
                origin,
                d.rotation,
              ).box(Rect.fromLTWH(-w / 2, -h / 2, w, h)),
              width,
              fill: true,
              kind: ReadabilityKind.symbol,
            ),
          );
        } else {
          final symbol = page.printed.symbols[id]!;
          final field = symbol.address;
          if (field != null) {
            drawing._add('<g data-field="${field.kind.name}">');
          }
          _graphics(
            id,
            layout.symbolGraphics[id] ??
                orientSymbol(symbol.graphics, d.transform),
            _Placement(origin),
          );
          if (field != null) drawing._add('</g>');
        }
        drawing._add('</g>');
        for (final point
            in resolver.ports(d).map((port) => port.geometry.point).toSet()) {
          drawing._add(
            '<circle cx="${_n(point.x)}" cy="${_n(point.y)}" r="2.4" fill="#ffffff" stroke="$_symbol" stroke-width="${_n(_width(1))}"/>',
            ink: _circle(
              id,
              _at(point),
              2.4,
              _width(1),
              fill: true,
              kind: ReadabilityKind.symbol,
            ),
          );
        }
    }
    for (final label in layout.ports[id]!) {
      drawing._add('<g data-pin="${_xml(label.port.ref.portId)}">');
      for (final (i, line) in label.text.split('\n').indexed) {
        _row(
          (id, 'pin.${label.port.ref.portId}'),
          line,
          9,
          label.bounds.left,
          label.baselines[i],
          fill: _symbol,
        );
      }
      drawing._add('</g>');
    }
    for (final l in layout.printableLines(id)) {
      _label(
        (id, 'caption'),
        l,
        ink: l.bold || d.symbol is TerminalSymbolSpec ? null : _muted,
      );
    }

    if (layout.contactImages[id] case final image?) {
      final a = image.bounds.topLeft;
      drawing._add(
        '<g data-contact-image="${_xml(id)}" transform="translate(${_n(a.dx)} ${_n(a.dy)})" fill="none" stroke="$_symbol" stroke-linecap="round" stroke-linejoin="round" stroke-width="${_n(width)}">',
      );
      _graphics(id, image.graphics, _Placement(a));
      drawing._add('</g>');
      for (final l in image.labels) {
        _row(
          (id, 'contactImage'),
          l.text,
          8.5,
          l.bounds.left,
          l.baseline,
          fill: _symbol,
        );
      }
    }
    for (final ref in layout.references[id] ?? const <DeviceCrossReference>[]) {
      final target = ref.target.device.id;
      _row(
        (id, 'ref.$target'),
        ref.text,
        8.5,
        ref.bounds.left,
        ref.baseline,
        data: ' data-cross-reference="${_xml(target)}"',
        link: (
          target: target,
          bounds: null,
          reference: null,
          line: (
            text: ref.text,
            field: null,
            captionNumber: null,
            bounds: ref.bounds,
            baseline: ref.baseline,
            size: 8.5,
            bold: false,
          ),
        ),
      );
    }
  }

  void _continuation(
    ContinuationMarker marker,
    ContinuationCrossReference annotation,
  ) {
    final p = marker.symbolOrigin;
    drawing._add(
      '<g transform="translate(${_n(p.x)} ${_n(p.y)}) rotate(${_n(marker.rotation)})" fill="none" stroke="$_symbol" stroke-linecap="round" stroke-linejoin="round" stroke-width="${_n(_width(SymbolDefinition.strokeWidth))}">',
    );
    _graphics(
      marker.id,
      marker.definition.graphics,
      _Placement(_at(p), marker.rotation),
    );
    drawing._add('</g>');
    for (final run in annotation.names.followedBy(annotation.references)) {
      final target = run.target?.marker.id;
      _row(
        (marker.id, target ?? 'name'),
        run.text,
        10,
        run.origin.dx,
        run.origin.dy + run.baseline,
        place: _Placement(run.center, -run.angle.toDouble()),
        prefix:
            '<g transform="translate(${_n(run.center.dx)} ${_n(run.center.dy)}) rotate(${-run.angle})">',
        suffix: '</g>',
        data: target == null ? '' : ' data-continuation="${_xml(target)}"',
        link:
            target == null
                ? null
                : (target: target, bounds: null, reference: run, line: null),
      );
    }
  }

  void _graphics(String id, List<SymbolPrimitive> graphics, _Placement place) {
    final width = _width(SymbolDefinition.strokeWidth);
    for (final shape in graphics) {
      switch (shape) {
        case SymbolPath(:final points, :final closed, :final filled):
          final p = [for (final v in points) place.at(_at(v))];
          final svg = _symbolPath(shape, _symbol);
          drawing._add(
            svg,
            ink: [
              for (var i = 1; i < p.length; i++)
                _stroke(
                  id,
                  p[i - 1],
                  p[i],
                  width,
                  round: true,
                  kind: ReadabilityKind.symbol,
                ),
              if (closed)
                _stroke(
                  id,
                  p.last,
                  p.first,
                  width,
                  round: true,
                  kind: ReadabilityKind.symbol,
                ),
              if (filled) _polygon(id, p),
            ],
          );
        case SymbolCircle(:final center, :final radius, :final filled):
          drawing._add(
            _symbolCircle(shape, _symbol),
            ink: _circle(
              id,
              place.at(_at(center)),
              radius,
              width,
              fill: filled,
              darkFill: filled,
              kind: ReadabilityKind.symbol,
            ),
          );
        case SymbolText(
          :final position,
          :final text,
          :final size,
          :final centered,
        ):
          if (multilineSymbolRows(shape) case final rows?) {
            drawing._add('<g fill="$_symbol" stroke="none">');
            for (final l in rows) {
              _label((id, 'address'), l, place: place, fixed: true);
            }
            drawing._add('</g>');
          } else {
            _row(
              (id, 'address'),
              text,
              size,
              position.x,
              shape.baseline,
              centered: centered,
              place: place,
              fixed: true,
              symbol: true,
              fill: _symbol,
            );
          }
      }
    }
  }

  _Shape _polygon(String id, List<Offset> points) {
    final path = Path()..addPolygon(points, true);
    return _Shape(
      id,
      ReadabilityKind.covered,
      path.getBounds(),
      (q) {
        if (path.contains(q.center)) return true;
        for (var i = 0; i < points.length; i++) {
          if (segmentIntersects(
            q.local(points[i]),
            q.local(points[(i + 1) % points.length]),
            q.rect,
          )) {
            return true;
          }
        }
        return false;
      },
      path.contains,
      tone: PrintTone.dark,
    );
  }

  Iterable<void> _mounting() sync* {
    final view = sheet.mountingView!;
    final layout = resolver.layouts[view.layoutId]!;
    final transform = MountingTransform(sheet, view);
    final scale = transform.unitsPerMm;
    final origin = transform.surfaceOrigin(layout);
    final viewport = view.viewport;
    final guides = page.guides!;
    final window = guides.printWindow;
    final clipId = _clipId('viewport');
    final w = layout.widthMm * scale, h = layout.heightMm * scale;
    drawing._add(
      '${_clip(clipId, window)}<g clip-path="url(#$clipId)">'
      '<rect data-surface="${_xml(layout.id)}" x="${_n(origin.x)}" y="${_n(origin.y)}" width="${_n(w)}" height="${_n(h)}" fill="none" stroke="${resources.ink('#6b7c91')}" stroke-width="${_n(_width(1.2))}"/></g>',
      ink: _outline(
        layout.id,
        _Quad.axis(Rect.fromLTWH(origin.x, origin.y, w, h)),
        _width(1.2),
        clip: window,
      ),
    );
    final clips = <Rect, String>{};
    String markClip(Rect? r) {
      if (r == null) return '';
      final ref = clips.putIfAbsent(r, () {
        final id = _clipId('mark');
        drawing._add(_clip(id, r));
        return id;
      });
      return ' clip-path="url(#$ref)"';
    }

    Iterable<void> guidesLayer(bool entries, {bool outside = false}) sync* {
      if (!outside) {
        drawing._add('<g clip-path="url(#$clipId)">');
        if (entries) {
          for (final hole in guides.circles) {
            yield null;
            drawing._add(
              '<circle data-opening="${_xml(hole.id)}" cx="${_n(hole.center.dx)}" cy="${_n(hole.center.dy)}" r="${_n(hole.radius)}" fill="none" stroke="$_symbol" stroke-width="${_n(_width(.9))}"/>',
              ink: _circle(
                hole.id,
                hole.center,
                hole.radius,
                _width(.9),
                clip: window,
              ),
            );
          }
        }
        for (final l in guides.lines) {
          if (foregroundGuide(l.kind) != entries) continue;
          yield null;
          final extra = guides.markClip(l.kind, l.id);
          final clip = extra?.intersect(window) ?? window;
          final dash = l.dashed ? ' stroke-dasharray="4 3"' : '';
          final paths = l.dashed ? guides.dashes(l) : [(l.a, l.b)];
          drawing._add(
            '<path data-${l.kind}="${_xml(l.id)}"${markClip(extra)} d="M ${_n(l.a.dx)} ${_n(l.a.dy)} L ${_n(l.b.dx)} ${_n(l.b.dy)}" fill="none" stroke="${entries ? _symbol : _muted}" stroke-width="${_n(_width(.9))}"$dash/>',
            key:
                l.kind.startsWith('measure-') || l.kind == 'opening-leader'
                    ? (l.id, l.kind)
                    : null,
            ink: [
              for (final (a, b) in paths)
                _stroke(l.id, a, b, _width(.9), clip: clip),
            ],
          );
        }
        drawing._add('</g>');
      }
      for (final l in guides.labels) {
        if (outside != l.outside || foregroundGuide(l.kind) != entries) {
          continue;
        }
        yield null;
        final key = (l.id, l.kind);
        final ink = entries ? _symbol : _muted;
        if (l.backed) {
          final r = l.bounds;
          drawing._add(
            '<rect x="${_n(r.left)}" y="${_n(r.top)}" width="${_n(r.width)}" height="${_n(r.height)}" fill="#ffffff"/>',
            key: key,
            ink: [_box(l.id, _Quad.axis(r), fill: true)],
          );
        }
        if (l.ring case final r?) {
          final center = l.bounds.center, extra = guides.markClip(l.kind, l.id);
          drawing._add(
            '<circle data-${l.kind}-ring="${_xml(l.id)}"${markClip(extra)} cx="${_n(center.dx)}" cy="${_n(center.dy)}" r="${_n(r)}" fill="none" stroke="$ink" stroke-width="${_n(_width(.9))}"/>',
            key: key,
            ink: _circle(l.id, center, r, _width(.9), clip: extra),
          );
        }
        _mountedLabel(key, l.layout, l.origin, l.vertical, ink: ink);
      }
    }

    yield* guidesLayer(false);
    drawing._add('<g clip-path="url(#$clipId)">');
    final mounting = page.printed.mounting;
    for (final placement in guides.visible) {
      yield null;
      final size = resolver.dimensionsFor(
        resolver.components[placement.componentId]!,
      );
      if (size.width == null || size.height == null) {
        throw LocalizedFormatException(
          () => l10n.missingDimensionsForAPlacedComponent,
        );
      }
      final center = transform.toSheet(placement.centerMm);
      final width = size.width! * scale, height = size.height! * scale;
      final box = _Placement(
        _at(center),
        placement.rotation,
      ).box(Rect.fromLTWH(-width / 2, -height / 2, width, height));
      drawing._add(
        '<g data-placement="${_xml(placement.id)}" transform="translate(${_n(center.x)} ${_n(center.y)}) rotate(${_n(placement.rotation)})">'
        '<rect x="${_n(-width / 2)}" y="${_n(-height / 2)}" width="${_n(width)}" height="${_n(height)}" fill="${resources.fill('#edf1f5', background: true)}" stroke="$_symbol" stroke-width="${_n(_width(1.2))}"/></g>',
        ink: _outline(placement.id, box, _width(1.2), fill: true, clip: window),
      );
    }
    for (final label in guides.annotations) {
      if (label.leaderStart case final p?) {
        yield null;
        final q = label.leaderEnd!, id = label.placementId;
        drawing._add(
          '<path data-designation-leader="${_xml(id)}" d="M ${_n(p.dx)} ${_n(p.dy)} L ${_n(q.dx)} ${_n(q.dy)}" fill="none" stroke="$_muted" stroke-width="${_n(_width(.7))}"/>',
          key: (id, 'mounting-label'),
          ink: [_stroke(id, p, q, _width(.7), clip: window)],
        );
      }
    }
    drawing._add('</g>');
    for (final a in guides.annotations) {
      yield null;
      final id = a.placementId;
      final key = (id, 'mounting-label');
      final target = mounting.items[id]!.target;
      if (target != null) {
        drawing._add(
          '',
          key: key,
          link: (
            target: target.device.id,
            bounds: a.bounds.intersect(window),
            reference: null,
            line: null,
          ),
        );
      }
      if (a.leaderStart != null) {
        final b = a.bounds.inflate(1);
        drawing._add(
          '<rect x="${_n(b.left)}" y="${_n(b.top)}" width="${_n(b.width)}" height="${_n(b.height)}" fill="#ffffff"/>',
          key: key,
          ink: [_box(id, _Quad.axis(b), fill: true)],
        );
      }
      _mountedLabel(key, a.layout, a.textOrigin, a.rotated);
    }
    yield* guidesLayer(true);
    yield* guidesLayer(true, outside: true);
    if (view.showSurfaceDimensions) {
      final caption = mounting.caption!;
      final painter = reportTextPainter(caption, mountingCaptionSize);
      final baseline =
          viewport.y +
          viewport.height +
          mountingCaptionGap +
          painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      painter.dispose();
      _row(
        (layout.id, 'surface'),
        caption,
        mountingCaptionSize,
        viewport.x,
        baseline,
        fixed: true,
      );
    }
  }

  void _mountedLabel(
    _Key key,
    LabelLayout layout,
    Offset at,
    bool vertical, {
    String? ink,
  }) {
    drawing._add(
      '<g data-${key.$2}="${_xml(key.$1)}" transform="translate(${_n(at.dx)} ${_n(at.dy)}) rotate(${vertical ? -90 : 0})">',
      key: key,
    );
    final place = _Placement(at, vertical ? -90 : 0);
    for (final row in layout.lines) {
      _label(key, row, place: place, ink: ink, fixed: true);
    }
    drawing._add('</g>', key: key);
  }

  late final _hasLabels = sheet.graphics.any((g) => g.kind == DrawingKind.text);
  late final _panels =
      SpatialIndex<({int order, DrawingVisual visual, String fill})>();

  String _textInk(DrawingElement element) {
    if (!resources.monochrome) {
      return resources.ink(element.fill ?? element.stroke ?? '#000000');
    }
    final center = _at(
      element.position +
          Vec2(element.width / 2, element.height / 2).rotated(element.rotation),
    );
    var order = -1;
    var ink = '#000000';
    for (final panel in _panels.query(
      Rect.fromPoints(center, center),
      inclusive: true,
    )) {
      if (panel.order > order && panel.visual.hitTest(center, 0)) {
        order = panel.order;
        ink = panel.fill == '#000000' ? '#ffffff' : '#000000';
      }
    }
    return ink;
  }

  void _graphic(DrawingElement g, String id, {bool decoration = false}) {
    if (g.opacity == 0) return;
    final field = decoration ? null : page.printed.graphic(g);
    if (!decoration && g.kind == DrawingKind.text && field == null) return;
    final opacity = resources.monochrome ? 1.0 : g.opacity;
    final alphaValue =
        opacity > 0 && opacity < 1e-6 ? opacity.toString() : _n(opacity);
    final alpha =
        g.kind == DrawingKind.path
            ? 'fill-opacity="$alphaValue" stroke-opacity="$alphaValue"'
            : 'opacity="$alphaValue"';
    final appearance = g.presentation(resolver.project.documentLanguage);
    final key = (id, 'graphic');
    drawing._add(
      '<g transform="translate(${_n(g.position.x)} ${_n(g.position.y)}) rotate(${_n(g.rotation)})" $alpha'
      '${field == null ? '' : ' data-graphic="${_xml(field.memberId)}"'}>',
      key: key,
    );
    switch (g.kind) {
      case DrawingKind.path:
        final path = appearance.body.path
            .map((part) {
              final op = switch (part.verb) {
                PathVerb.moveTo => 'M',
                PathVerb.lineTo => 'L',
                PathVerb.cubicTo => 'C',
                PathVerb.close => 'Z',
              };
              return '$op${part.points.map((p) => '${_n(p.x)} ${_n(p.y)}').join(' ')}';
            })
            .join(' ');
        final fill = switch (g.fill) {
          null => 'none',
          final colour when decoration => resources.ink(colour),
          final colour => resources.fill(colour, outlined: g.stroke != null),
        };
        if (resources.monochrome &&
            !decoration &&
            fill != 'none' &&
            opacity > 0 &&
            _hasLabels) {
          final visual = DrawingVisual(g);
          _panels.insert((
            order: _panels.length,
            visual: visual,
            fill: fill,
          ), visual.searchBounds);
        }
        final width = _width(g.strokeWidth);
        final body = appearance.body.copyWith(
          path: appearance.body.path,
          strokeWidth: width,
        );
        final tag =
            '<path d="$path" fill="$fill" stroke="${g.stroke == null ? 'none' : resources.ink(g.stroke!)}" stroke-width="${_n(width)}" '
            'stroke-linecap="${['butt', 'round', 'square'][g.lineCap]}" stroke-linejoin="${['miter', 'round', 'bevel'][g.lineJoin]}" fill-rule="${g.evenOdd ? 'evenodd' : 'nonzero'}"'
            '${g.dash.isEmpty ? '' : ' stroke-dasharray="${g.dash.map(_n).join(' ')}"'}/>';
        drawing._add(
          width == 0
              ? tag.replaceFirst(
                'stroke-width="0"',
                'stroke-width="1" vector-effect="non-scaling-stroke"',
              )
              : tag,
          key: key,
          pdf: width == 0 ? tag : null,
          ink: [
            if (g.fill != null)
              _path(
                id,
                DrawingVisual(body.copyWith(stroke: null)),
                true,
                opacity,
                tone: _Palette._background(fill),
              ),
            if (g.stroke != null)
              if (DrawingVisual(body.copyWith(fill: null)).printedStroke()
                  case final visual?)
                _path(id, visual, false, opacity),
          ],
        );
      case DrawingKind.text:
        final layout = vectors.GraphicTextLayout(g);
        final place = _Placement(
          _at(g.position),
          g.rotation,
          layout.scale.dx,
          layout.scale.dy,
        );
        drawing._add(
          '<g transform="scale(${_n(place.sx)} ${_n(place.sy)})">',
          key: key,
        );
        final ink = _textInk(g);
        _row(
          key,
          field?.text ?? g.text,
          g.fontSize,
          0,
          layout.baseline,
          place: place,
          bold: g.bold,
          length: layout.width,
          graphic: layout,
          light: _Palette._tone(ink) >= 128,
          sizeHint: g.height / g.text.split('\n').length,
          fill: ink,
        );
        drawing._add('</g>', key: key);
      case DrawingKind.image:
        throw StateError(g.kind.name);
    }
    drawing._add('</g>', key: key);
    for (final part in appearance.decorations) {
      _graphic(part, id, decoration: true);
    }
  }

  _Shape _path(
    String id,
    DrawingVisual visual,
    bool fill,
    double opacity, {
    PrintTone tone = PrintTone.white,
  }) {
    final g = visual.element;
    final rotated = <double, DrawingVisual>{};
    bool hit(_Quad quad) {
      if (quad.x.dy.abs() < 1e-10) return visual.intersects(quad.bounds);
      final angle = quad.x.direction * 180 / math.pi;
      final local = rotated.putIfAbsent(
        angle,
        () => DrawingVisual(
          g.copyWith(
            position: g.position.rotated(-angle),
            rotation: g.rotation - angle,
          ),
        ),
      );
      final center = Vec2(quad.center.dx, quad.center.dy).rotated(-angle);
      return local.intersects(quad.rect.shift(_at(center)));
    }

    return _Shape(
      id,
      fill ? ReadabilityKind.covered : ReadabilityKind.line,
      visual.inkBounds,
      hit,
      (p) => visual.hitTest(p, 0),
      tone: tone,
      opacity: opacity,
    );
  }
}

String _symbolPath(SymbolPath shape, String ink) {
  final points = shape.points;
  final path = StringBuffer(
    '<path d="M${_n(points.first.x)} ${_n(points.first.y)}',
  );
  for (final p in points.skip(1)) {
    path.write(' L${_n(p.x)} ${_n(p.y)}');
  }
  if (shape.closed) path.write(' Z');
  return '$path"${shape.filled ? ' fill="$ink"' : ''}/>';
}

String _symbolCircle(SymbolCircle shape, String ink) =>
    '<circle cx="${_n(shape.center.x)}" cy="${_n(shape.center.y)}" r="${_n(shape.radius)}"${shape.filled ? ' fill="$ink"' : ''}/>';

String symbolPrint(
  List<SymbolPrimitive> graphics,
  String ink,
  String Function(PrintText) render,
) {
  final buffer = StringBuffer();
  for (final shape in graphics) {
    switch (shape) {
      case SymbolPath():
        buffer.write(_symbolPath(shape, ink));
      case SymbolCircle():
        buffer.write(_symbolCircle(shape, ink));
      case SymbolText(
        :final position,
        :final text,
        :final size,
        :final centered,
      ):
        if (multilineSymbolRows(shape) case final rows?) {
          buffer.write('<g fill="$ink" stroke="none">');
          for (final row in rows) {
            buffer.write(
              render(
                PrintText(
                  row.text,
                  row.size,
                  row.bounds.left,
                  row.baseline,
                  bold: row.bold,
                  width: row.bounds.width,
                ),
              ),
            );
          }
          buffer.write('</g>');
        } else {
          buffer.write(
            render(
              PrintText(
                text,
                size,
                position.x,
                shape.baseline,
                bold: false,
                centered: centered,
                symbol: true,
                fill: ink,
              ),
            ),
          );
        }
    }
  }
  return buffer.toString();
}

class _Palette {
  _Palette(this.mode);
  final PrintMode mode;
  final _greys = <String, String>{};

  bool get monochrome => mode == PrintMode.monochrome;

  static int _tone(String colour) {
    final rgb = int.parse(colour.substring(1), radix: 16);
    return printLuma(rgb >> 16, (rgb >> 8) & 255, rgb & 255);
  }

  static PrintTone _background(String colour) {
    final rgb = int.parse(colour.substring(1), radix: 16);
    return PrintTone.of(rgb >> 16, (rgb >> 8) & 255, rgb & 255);
  }

  String ink(String colour) => switch (mode) {
    PrintMode.colour => colour,
    PrintMode.monochrome => '#000000',
    PrintMode.grayscale => _greys.putIfAbsent(colour, () {
      final grey = _tone(colour);
      return '#${grey.toRadixString(16).padLeft(2, '0') * 3}';
    }),
  };

  String fill(String colour, {bool background = false, bool outlined = false}) {
    if (!monochrome) return ink(colour);
    // Keep dark labels legible against pale panels without losing solid marks.
    if (background ||
        colour.toLowerCase() == '#ffffff' ||
        outlined && _tone(colour) >= 224) {
      return '#ffffff';
    }
    return '#000000';
  }
}

String _n(num value) =>
    value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
String _xml(String value) => value
    .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
