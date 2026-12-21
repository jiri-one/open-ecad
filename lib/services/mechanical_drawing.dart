// SPDX-License-Identifier: GPL-3.0-or-later
part of 'cabinet_guides.dart';

extension _MechanicalDrawing on CabinetGuides {
  void _drawMechanics(_CalloutSpace occupied) {
    final projection = _view.view.projection;
    final scale = _view.unitsPerMm;
    final language = _resolver.project.documentLanguage;
    final holes = MountingGeometry(layout).holes;
    Rect boxFor(RectUnits b) => Rect.fromPoints(
      _at(b.topLeft),
      _at(b.topLeft + Vec2(b.width, b.height)),
    );
    for (final h in holes) {
      if (mountingOverlap(h.bounds, _window)) {
        occupied.reserve(boxFor(h.bounds));
      }
    }
    String mm(double n) => Languages.decimal(
      n.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), ''),
      language,
    );

    void label(
      String kind,
      String id,
      String text,
      Rect box, {
      bool vertical = false,
      bool inside = false,
      Offset? normal,
    }) {
      final label = LabelLayout(text, CabinetGuides.labelSize);
      final w = vertical ? label.size.height : label.size.width;
      final h = vertical ? label.size.width : label.size.height;
      if (w > _clip.width || h > _clip.height) return;
      Rect? slot;
      if (normal != null) {
        final distance = (normal.dx.abs() * w + normal.dy.abs() * h) / 2 + 3;
        for (final side in [1, -1]) {
          final bounds = Rect.fromCenter(
            center: box.center + normal * (distance * side),
            width: w,
            height: h,
          );
          if (occupied.free(bounds)) {
            slot = bounds;
            break;
          }
        }
      } else if (inside) {
        final bounds = Rect.fromCenter(center: box.center, width: w, height: h);
        if (occupied.free(bounds)) slot = bounds;
      } else {
        slot = occupied.candidates(box, w, h).where(occupied.free).firstOrNull;
        if (slot != null) {
          final target = Offset(
            box.center.dx.clamp(slot.left, slot.right).toDouble(),
            box.center.dy.clamp(slot.top, slot.bottom).toDouble(),
          );
          final start = Offset(
            target.dx.clamp(box.left, box.right).toDouble(),
            target.dy.clamp(box.top, box.bottom).toDouble(),
          );
          if ((target - start).distance > 6) {
            lines.add((
              kind: 'opening-leader',
              id: id,
              a: start,
              b: target,
              dashed: false,
            ));
          }
        }
      }
      if (slot == null) return;
      occupied.reserve(slot);
      labels.add(
        GuideLabel(
          kind,
          id,
          label,
          vertical ? slot.bottomLeft : slot.topLeft,
          vertical: vertical,
          bounds: slot,
        ),
      );
    }

    if (projection != MountingProjection.front &&
        !_view.view.showSurfaceDimensions) {
      label(
        'opening-side',
        layout.id,
        mountingViewTitle(projection, language),
        Rect.fromLTWH(_clip.left, _clip.top, _clip.width, 18),
        inside: true,
      );
    }
    if (!projection.holesOnly) {
      for (final b in layout.busbars) {
        if (!mountingOverlap(b.envelope, _window)) continue;
        _outline('busbar', b.id, b.bounds);
        if ((b.clearanceMm ?? 0) > 0) {
          _outline('busbar-clearance', b.id, b.envelope, dashed: true);
        }
        final rect = boxFor(b.envelope);
        occupied.reserve(rect);
        final depth = b.thicknessMm;
        final spec =
            '${b.conductor} · ${mm(b.lengthMm)} × ${mm(b.widthMm)} × ${depth == null ? '?' : mm(depth)} mm';
        final at =
            b.vertical
                ? rect.centerRight + const Offset(10, 0)
                : rect.topCenter - const Offset(0, 10);
        label(
          'busbar-label',
          b.id,
          spec,
          Rect.fromCenter(center: at, width: 0, height: 0),
          inside: true,
          vertical: b.vertical,
        );
      }
    }
    for (final h in holes) {
      if (!mountingOverlap(h.bounds, _window)) continue;
      final center = h.centerMm;
      final dx = Vec2(h.widthMm / 2 + 2 / scale, 0),
          dy = Vec2(0, h.heightMm / 2 + 2 / scale);
      if (h.round) {
        circles.add((
          id: h.id,
          center: _at(center),
          radius: h.widthMm * scale / 2,
        ));
      } else {
        _outline('opening-cutout', h.id, h.bounds);
      }
      _line('opening-center', h.id, center - dx, center + dx);
      _line('opening-center', h.id, center - dy, center + dy);
      if (projection.holesOnly) {
        final shape =
            h.round
                ? 'Ø${mm(h.widthMm)}'
                : '${mm(h.widthMm)} × ${mm(h.heightMm)}';
        final coords = 'X ${mm(center.x)}  Y ${mm(h.fromBottomMm)}';
        label('opening-label', h.id, '$shape · $coords', boxFor(h.bounds));
      }
    }
    if (!_view.view.showMeasures) return;
    for (final m in layout.measures) {
      final a = m.lineStart, b = m.lineEnd;
      _line('measure-extension', m.id, m.fromMm, a);
      _line('measure-extension', m.id, m.toMm, b);
      _line('measure-line', m.id, a, b);
      final v = m.span / m.lengthMm;
      final tick = Vec2(v.x + v.y, v.y - v.x) * (3 / scale);
      for (final corner in [a, b]) {
        _line('measure-tick', m.id, corner - tick, corner + tick);
      }
      final vertical = v.x.abs() < v.y.abs();
      final middle = _at((a + b) / 2);
      final normal = Offset(projection.mirrored ? -v.y : v.y, -v.x);
      if (!_clip.contains(middle)) continue;
      label(
        'measure-label',
        m.id,
        '${mm(m.lengthMm)} mm',
        Rect.fromCenter(center: middle, width: 0, height: 0),
        normal: normal,
        vertical: vertical,
      );
    }
  }
}
