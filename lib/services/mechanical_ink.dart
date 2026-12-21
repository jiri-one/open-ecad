// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

class _Trace {
  _Trace(this.a, this.b, this.radius);
  _Trace.line(GuideLine line, double width) : this(line.a, line.b, width / 2);
  final Offset a, b;
  final double radius;
  late final bounds = Rect.fromPoints(a, b).inflate(radius);

  bool intersects(Rect box) => segmentIntersects(a, b, box.inflate(radius));

  bool touches(_Trace other) {
    final c = other.a, d = other.b;
    double side(Offset p, Offset q, Offset at) =>
        (q.dx - p.dx) * (at.dy - p.dy) - (q.dy - p.dy) * (at.dx - p.dx);
    if (side(a, b, c) * side(a, b, d) < 0 &&
        side(c, d, a) * side(c, d, b) < 0) {
      return true;
    }
    final limit = radius + other.radius;
    return distanceToSegment(a, c, d) <= limit ||
        distanceToSegment(b, c, d) <= limit ||
        distanceToSegment(c, a, b) <= limit ||
        distanceToSegment(d, a, b) <= limit;
  }
}

enum _Conflict { viewport, paper, overlap, scale }

extension _MechanicalPrint on _CabinetCallouts {
  _Conflict? _checkInk(_CalloutSpace map, _Trace mark, {String? owner}) {
    if (!encloses(drawing._viewport, mark.bounds)) return _Conflict.viewport;
    if (!encloses(clip, mark.bounds)) return _Conflict.paper;
    if (map._blocker(mark.bounds, owner, trace: mark) != null) {
      return _Conflict.overlap;
    }
    return null;
  }

  _Conflict? _checkLines(
    _FixedMechanics layer,
    List<GuideLine> lines, {
    String? owner,
  }) {
    for (final l in lines) {
      final result = _checkInk(
        layer.plan,
        _Trace.line(l, layer.stroke),
        owner: owner,
      );
      if (result != null) return result;
    }
    return null;
  }

  void _publish(_FixedMechanics layer, List<GuideLine> lines) {
    for (final l in lines) {
      final ink = _Trace.line(l, layer.stroke);
      layer.strokes.reserve(ink.bounds, trace: ink, owner: l.id);
      if (l.kind == 'measure-line') {
        layer.spans.reserve(ink.bounds, owner: l.id, trace: ink);
      }
    }
    drawing._lines.addAll(lines);
  }

  GuideLine _segment(String kind, String id, Offset a, Offset b) => (
    kind: kind,
    id: id,
    a: a,
    b: b,
    dashed: false,
  );

  void _cutout(_FixedMechanics layer, DrillingPoint h, int i) {
    final box = drawing._box(h.bounds);
    final ink = box.inflate(layer.stroke / 2);
    if (!ink.overlaps(drawing._viewport)) return;
    final id = h.id, index = 'H${i + 1}';
    final center = box.center;
    final half = box.shortestSide * .32;
    final arms = [
      for (final axis in [Offset(half, 0), Offset(0, half)])
        _segment('opening-center', id, center - axis, center + axis),
    ];
    final edges = [
      _segment('opening-cutout', id, box.topLeft, box.topRight),
      _segment('opening-cutout', id, box.topRight, box.bottomRight),
      _segment('opening-cutout', id, box.bottomRight, box.bottomLeft),
      _segment('opening-cutout', id, box.bottomLeft, box.topLeft),
    ];
    final disk = _Trace(center, center, ink.width / 2);
    final owner = h.opening.ownerId;
    var outline =
        h.round
            ? _checkInk(layer.plan, disk, owner: owner)
            : _checkLines(layer, edges, owner: owner);
    if (box.shortestSide <= layer.stroke) outline ??= _Conflict.scale;
    var cross = _checkLines(layer, arms, owner: owner);
    if (half <= layer.stroke ||
        box.shortestSide / 2 - half <= layer.stroke / 2) {
      cross ??= _Conflict.scale;
    }
    cross ??= outline;
    if (cross != null) {
      final (code, why) = switch (cross) {
        _Conflict.viewport => ('omitted', Msg.mountHoleCentreMissing),
        _Conflict.paper => ('clipped', Msg.mountHoleCentrePaper),
        _Conflict.overlap => ('overlap', Msg.mountHoleCentreOverlap),
        _Conflict.scale => ('scale', Msg.mountHoleCentreScale),
      };
      drawing._omit(
        'mounting_opening_center_$code',
        why,
        mechanicalId: id,
        index: index,
      );
    }
    if (outline != null) {
      final (code, why) = switch (outline) {
        _Conflict.viewport => ('view_clipped', Msg.mountHoleViewport),
        _Conflict.paper => ('clipped', Msg.mountHoleClipped),
        _Conflict.overlap => ('overlap', Msg.mountHoleOverlap),
        _Conflict.scale => ('scale', Msg.mountHoleScale),
      };
      drawing._omit(
        'mounting_opening_$code',
        why,
        mechanicalId: id,
        index: index,
      );
    } else {
      if (h.round) {
        drawing._circles.add((id: id, center: center, radius: box.width / 2));
        layer.strokes.reserve(ink, owner: id, trace: disk);
      } else {
        _publish(layer, edges);
      }
      if (cross == null) _publish(layer, arms);
      layer.strokes.reserve(ink, owner: id);
    }
    if (outline == null) {
      layer.holes[h.id] = (h, index);
      if (!drawing._view.view.projection.holesOnly) return;
    }
    (outline == null ? layer.notes : layer.omissions).add(_holeNote(h, index));
  }

  _MechanicalNote _holeNote(DrillingPoint h, String index) {
    final size =
        h.round
            ? 'Ø${_mm(h.widthMm)}'
            : '${_mm(h.widthMm)} × ${_mm(h.heightMm)}';
    final point = 'X ${_mm(h.centerMm.x)}  Y ${_mm(h.fromBottomMm)}';
    return _MechanicalNote(
      _NoteKind.opening,
      h.id,
      index,
      drawing._box(h.bounds),
      '$size · $point',
      hole: h,
    );
  }

  void _dimension(_FixedMechanics layer, MountingMeasure m, int i) {
    final projection = drawing._view.view.projection;
    final index = 'M${i + 1}';
    final v = m.span / m.lengthMm;
    final axis = Vec2(-v.y, v.x);
    final scale = drawing._view.unitsPerMm;
    final tick = Vec2(v.x + v.y, v.y - v.x) * (3 / scale);
    final from = drawing._at(m.fromMm), to = drawing._at(m.toMm);
    List<GuideLine> at(int lane) {
      final shift = axis * (lane * 24 / scale);
      final a = m.lineStart + shift, b = m.lineEnd + shift;
      final start = drawing._at(a), end = drawing._at(b);
      return [
        _segment('measure-line', m.id, start, end),
        if (from != start) _segment('measure-extension', m.id, from, start),
        if (to != end) _segment('measure-extension', m.id, to, end),
        for (final p in [a, b])
          _segment(
            'measure-tick',
            m.id,
            drawing._at(p - tick),
            drawing._at(p + tick),
          ),
      ];
    }

    final original = at(0);
    final window = drawing._viewport.inflate(layer.stroke / 2);
    if (!original.any((l) => drawing._visibleSpan(l, window: window) != null)) {
      return;
    }
    String point(Vec2 p) =>
        '(${_mm(p.x)} / ${_mm(projection.holesOnly ? drawing.layout.heightMm - p.y : p.y)})';
    final details = '${point(m.fromMm)} – ${point(m.toMm)}';
    _Conflict? reason;
    List<GuideLine>? alternate;
    _MechanicalNote? fallback;
    for (final lane in const [0, 1, -1, 2, -2, 3, -3]) {
      final lines = lane == 0 ? original : at(lane);
      final issue = _checkLines(layer, lines);
      if (issue != null) {
        reason ??= issue;
        continue;
      }
      if (_Trace.line(
        lines.last,
        layer.stroke,
      ).touches(_Trace.line(lines[lines.length - 2], layer.stroke))) {
        reason = _Conflict.scale;
        break;
      }
      final middle = (lines.first.a + lines.first.b) / 2;
      final note = _MechanicalNote(
        _NoteKind.measure,
        m.id,
        index,
        Rect.fromPoints(middle, middle),
        '${_mm(m.lengthMm)} mm',
        vertical: v.x.abs() < v.y.abs(),
        normal: Offset(projection.mirrored ? -v.y : v.y, -v.x),
        details: details,
      );
      final label = _label(note, planning: layer, lines: lines);
      if (label == null) {
        fallback ??= note;
        alternate ??= lines;
        continue;
      }
      // A later span must not become the nearest line to this value.
      layer.plan.reserve(label.bounds.inflate(6), owner: m.id);
      _publish(layer, lines);
      layer.notes.add(note);
      return;
    }
    if (fallback != null) {
      _publish(layer, alternate!);
      layer.notes.add(fallback);
      return;
    }
    final (code, why) = switch (reason!) {
      _Conflict.viewport => ('view_clipped', Msg.mountMeasureViewport),
      _Conflict.paper => ('clipped', Msg.mountMeasureClipped),
      _Conflict.overlap => ('overlap', Msg.mountMeasureOverlap),
      _Conflict.scale => ('scale', Msg.mountMeasureScale),
    };
    drawing._omit(
      'mounting_measure_$code',
      why,
      mechanicalId: m.id,
      index: index,
    );
    if (reason == _Conflict.overlap) {
      layer.omissions.add(
        _MechanicalNote(
          _NoteKind.measure,
          m.id,
          index,
          Rect.fromPoints(from, to),
          details,
        ),
      );
    }
  }
}
