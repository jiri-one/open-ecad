// SPDX-License-Identifier: GPL-3.0-or-later
part of 'document_layout.dart';

Iterable<_Ink> _printedInk(DocumentPage page) sync* {
  final sheet = page.sheet;
  final transform = SheetTransform(sheet);
  final minimum = page.minimumWidthMm / transform.mmPerUnit;
  Offset point(Vec2 mm) {
    final p = transform.fromPaperMm(mm);
    return Offset(p.x, p.y);
  }

  Rect fromMm(Rect r) => Rect.fromPoints(
    point(Vec2(r.left, r.top)),
    point(Vec2(r.right, r.bottom)),
  );
  _Ink row(String id, Rect box, String group) =>
      _Ink(id, box, ReadabilityKind.overlap, group: group, printed: true);
  _Ink line(
    String id,
    Offset a,
    Offset b,
    double width, {
    Rect? clip,
    bool frame = false,
  }) {
    final radius = math.max(minimum, width) / 2;
    final area = Rect.fromPoints(a, b);
    final bounds =
        a.dx == b.dx
            ? Rect.fromLTRB(a.dx - radius, area.top, a.dx + radius, area.bottom)
            : a.dy == b.dy
            ? Rect.fromLTRB(area.left, a.dy - radius, area.right, a.dy + radius)
            : area.inflate(radius);
    return _Ink(
      id,
      clip == null ? bounds : bounds.intersect(clip),
      frame ? ReadabilityKind.frameLine : ReadabilityKind.line,
      printed: true,
      test:
          area.isEmpty
              ? null
              : (box) => segmentIntersects(a, b, box.inflate(radius)),
    );
  }

  Iterable<_Ink> outline(
    String id,
    Rect box,
    double width, {
    Rect? clip,
  }) sync* {
    yield line(id, box.topLeft, box.topRight, width, clip: clip);
    yield line(id, box.topRight, box.bottomRight, width, clip: clip);
    yield line(id, box.bottomRight, box.bottomLeft, width, clip: clip);
    yield line(id, box.bottomLeft, box.topLeft, width, clip: clip);
  }

  final frame = page.frame;
  for (final stroke in frame.source.geometry.strokesMm) {
    yield line(
      'frame',
      point(stroke.fromMm),
      point(stroke.toMm),
      stroke.widthMm / transform.mmPerUnit,
      frame: true,
    );
  }
  for (final text in frame.lines) {
    if (text.text.trim().isEmpty) continue;
    final id = frame.source.texts[text.slotIndex].id;
    yield row(id, fromMm(text.boundsMm), 'field.${text.slotIndex}');
  }
  if (page.report case final report?) {
    for (final box in report.boxes) {
      yield* outline(sheet.id, fromMm(box.rect), .18 / transform.mmPerUnit);
    }
    for (final (index, text) in report.texts.indexed) {
      final box = Rect.fromLTWH(
        text.x,
        text.baseline - text.ascent,
        text.width,
        text.fontSize,
      );
      yield row('${sheet.id}.${index + 1}', fromMm(box), 'report');
    }
    return;
  }
  final view = sheet.mountingView;
  if (view == null) return;
  final guides = page.guides!;
  final projection = MountingTransform(sheet, view);
  final layout = guides.layout;
  final clip = guides.printWindow;
  Offset at(Vec2 p) {
    final v = projection.toSheet(p);
    return Offset(v.x, v.y);
  }

  yield* outline(
    layout.id,
    Rect.fromPoints(at(Vec2.zero), at(Vec2(layout.widthMm, layout.heightMm))),
    1.2,
    clip: clip,
  );
  for (final part in guides.visible) {
    final box = page._resolver.mountingBounds(part)!;
    yield* outline(
      part.id,
      Rect.fromPoints(
        at(box.topLeft),
        at(Vec2(box.x + box.width, box.y + box.height)),
      ),
      1.2,
      clip: clip,
    );
  }
  for (final hole in guides.circles) {
    yield _ring(
      hole.id,
      hole.center,
      hole.radius,
      math.max(minimum, .9),
      clip: clip,
    );
  }
  for (final segment in guides.lines) {
    final window =
        guides.markClip(segment.kind, segment.id)?.intersect(clip) ?? clip;
    if (segment.dashed) {
      for (final (a, b) in guides.dashes(segment)) {
        yield line(segment.id, a, b, .9, clip: window);
      }
    } else {
      yield line(segment.id, segment.a, segment.b, .9, clip: window);
    }
  }
  Iterable<_Ink> labels(
    String id,
    String kind,
    LabelLayout layout,
    Offset origin,
    bool vertical,
  ) sync* {
    for (final text in layout.lines) {
      final r = text.bounds;
      final box =
          vertical ? Rect.fromLTRB(r.top, -r.right, r.bottom, -r.left) : r;
      yield row(id, box.shift(origin), kind);
    }
  }

  for (final g in guides.labels) {
    yield* labels(g.id, g.kind, g.layout, g.origin, g.vertical);
    if (g.ring case final radius?) {
      yield _ring(
        g.id,
        g.bounds.center,
        radius,
        math.max(minimum, .9),
        clip: guides.markClip(g.kind, g.id),
      );
    }
  }
  for (final a in guides.annotations) {
    yield* labels(
      a.placementId,
      'designation',
      a.layout,
      a.textOrigin,
      a.rotated,
    );
    if (a.leaderStart case final p?) {
      yield line(a.placementId, p, a.leaderEnd!, .7, clip: clip);
    }
  }
  if (view.showSurfaceDimensions) {
    final caption = mountingSurfaceCaption(
      layout,
      page._resolver.project.documentLanguage,
      view.projection,
    );
    final area = view.viewport;
    yield* labels(
      layout.id,
      'surface',
      LabelLayout(caption, mountingCaptionSize),
      Offset(area.x, area.y + area.height + mountingCaptionGap),
      false,
    );
  }
}

_Ink _ring(
  String id,
  Offset center,
  double radius,
  double width, {
  Rect? clip,
}) {
  final outer = radius + width / 2;
  final inner = radius - width / 2;
  final bounds = Rect.fromCircle(center: center, radius: outer);
  return _Ink(
    id,
    clip == null ? bounds : bounds.intersect(clip),
    ReadabilityKind.line,
    printed: true,
    test: (box) {
      if (clip != null) box = box.intersect(clip);
      if (box.isEmpty) return false;
      final x = center.dx.clamp(box.left, box.right);
      final y = center.dy.clamp(box.top, box.bottom);
      if ((center - Offset(x, y)).distance >= outer) return false;
      final delta = box.center - center;
      return Offset(
            delta.dx.abs() + box.width / 2,
            delta.dy.abs() + box.height / 2,
          ).distance >
          inner;
    },
  );
}
