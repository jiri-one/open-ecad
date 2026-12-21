// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'schematic_annotations.dart';

typedef ContactImageText = ({String text, Rect bounds, double baseline});

class ContactImageLayout {
  ContactImageLayout(this.bounds, this.graphics, this.labels, this.references);
  final Rect bounds;
  final List<SymbolPrimitive> graphics;
  final List<ContactImageText> labels;
  final List<DeviceCrossReference> references;
}

class _ContactText {
  _ContactText(String text, {this.target}) {
    for (final line in wrapSchematicText(text, 32)) {
      final painter = reportTextPainter(line, 8.5);
      final box = Offset(0, height) & painter.size;
      lines.add((
        text: line,
        bounds: box,
        baseline:
            height +
            painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
      ));
      width = math.max(width, box.width);
      height = box.bottom + 2;
      painter.dispose();
    }
  }

  final DeviceOccurrence? target;
  final lines = <ContactImageText>[];
  double width = 0, height = 0;
}

class _ContactBlock {
  _ContactBlock(this.resolver);

  final ProjectResolver resolver;
  final graphics = <SymbolPrimitive>[];
  final cells = <(_ContactText, Offset, double)>[];
  double width = 0, height = 0;

  _ContactText reference(ContactRow row) {
    final target = row.target;
    return target == null
        ? _ContactText(translations(resolver.project.documentLanguage).spare)
        : _ContactText(resolver.referenceText(target), target: target);
  }

  void symbol(DeviceKind kind, double x, double y) {
    final def = definitionFor(kind);
    final scale = math.min(22 / def.height, 16 / def.width);
    final turn = kind.function == SymbolFunction.changeover ? 90.0 : -90.0;
    Vec2 at(Vec2 p) => Vec2(x, y) + p.rotated(turn) * scale;
    for (final shape in def.graphics) {
      switch (shape) {
        case SymbolPath(:final points, :final closed, :final filled):
          graphics.add(
            SymbolPath(points.map(at), closed: closed, filled: filled),
          );
        case SymbolCircle(:final center, :final radius, :final filled):
          graphics.add(SymbolCircle(at(center), radius * scale, filled));
        case SymbolText():
          break;
      }
    }
  }

  void mirror(List<ContactRow> rows) {
    final lines = [
      for (final row in rows)
        (
          row.symbol,
          _ContactText(row.left),
          _ContactText(row.right),
          reference(row),
        ),
    ];
    final x = lines.map((r) => r.$2.width).reduce(math.max) + 17;
    final links = x + 24 + lines.map((r) => r.$3.width).reduce(math.max);
    width = links + lines.map((r) => r.$4.width).reduce(math.max) + 2;
    for (final (kind, left, right, link) in lines) {
      final pitch =
          math.max(
            18.0,
            math.max(left.height, math.max(right.height, link.height)),
          ) +
          4;
      final y = height + pitch / 2;
      symbol(kind, x, y);
      cells.add((left, Offset(x - 15, y), 1));
      cells.add((right, Offset(x + 15, y), 0));
      cells.add((link, Offset(links, y), 0));
      height += pitch;
    }
  }

  void cross(List<ContactRow> rows) {
    final columns = contactColumns(rows);
    if (columns.isEmpty) return;
    final lines = [for (final c in columns) c.rows.map(reference).toList()];
    final span = math.max(
      36.0,
      lines.expand((c) => c).map((text) => text.width).reduce(math.max) + 12,
    );
    width = columns.length * span;
    height = 23;
    for (final (i, column) in columns.indexed) {
      final x = (i + .5) * span;
      symbol(column.symbol, x, 10);
      var y = 23.0;
      for (final link in lines[i]) {
        cells.add((link, Offset(x, y + link.height / 2), .5));
        y += link.height + 3;
      }
      height = math.max(height, y);
    }
    graphics.add(SymbolPath([const Vec2(1, 20), Vec2(width - 1, 20)]));
    for (var i = 1; i < columns.length; i++) {
      graphics.add(SymbolPath([Vec2(span * i, 1), Vec2(span * i, height - 1)]));
    }
  }

  ContactImageLayout place(String id, Rect area) {
    final labels = <ContactImageText>[];
    final links = <DeviceCrossReference>[];
    for (final (cell, center, align) in cells) {
      for (final line in cell.lines) {
        final shift =
            area.topLeft +
            center -
            Offset(align * line.bounds.width, cell.height / 2);
        final rect = line.bounds.shift(shift);
        final baseline = line.baseline + shift.dy;
        if (cell.target case final target?) {
          links.add(
            DeviceCrossReference(
              id,
              target,
              line.text,
              rect,
              baseline,
              contactImage: true,
            ),
          );
        } else {
          labels.add((text: line.text, bounds: rect, baseline: baseline));
        }
      }
    }
    return ContactImageLayout(area, graphics, labels, links);
  }
}

Iterable<ContactImageLayout?> _contactImage(
  ProjectResolver resolver,
  Device device,
  Rect body,
  List<PortAnnotation> ports,
  Rect? caption,
  Rect paper,
  _LabelObstacles occupied,
  VoidCallback onOmitted,
) sync* {
  final settings = device.labels.contactImage!;
  final rows = resolver.contactRows(device);
  if (rows.isEmpty) return;
  final block = _ContactBlock(resolver);
  switch (settings.form) {
    case ContactImageForm.mirror:
      block.mirror(rows);
    case ContactImageForm.cross:
      block.cross(rows);
  }
  if (block.width == 0) return;
  final size = Size(block.width, block.height);
  if (settings.anchor case final anchor?) {
    final center = device.position + anchor;
    final area = Rect.fromCenter(
      center: Offset(center.x, center.y),
      width: size.width,
      height: size.height,
    );
    occupied.reserve(area);
    yield block.place(device.id, area);
    return;
  }
  final bottom =
      settings.place == ContactImagePlace.bottom && paper != Rect.largest;
  final y = bottom ? paper.bottom - size.height - 2 : body.bottom + 10;
  final x = bottom ? body.center.dx - size.width / 2 : captionX(body, ports);
  var right = Offset(x, y) & size;
  final left = Offset(body.left - 8 - size.width, y) & size;
  if (!bottom &&
      caption != null &&
      right.overlaps(caption) &&
      caption.bottom + 10 + size.height <= paper.bottom) {
    right = right.translate(0, caption.bottom + 10 - right.top);
  }
  final available = _freeSlot(right, paper.deflate(1), occupied);
  Iterable<Rect> rowBounds(ContactImageLayout image) sync* {
    for (final line in image.labels) {
      yield line.bounds;
    }
    for (final link in image.references) {
      yield link.bounds;
    }
  }

  if (available != null) {
    final image = block.place(device.id, available);
    if (occupied.reserveBlock(available, rowBounds(image))) {
      yield image;
      return;
    }
  }
  for (final offset in _placeText(
    occupied,
    paper,
    right,
    left,
    rows: rowBounds(block.place(device.id, right)),
  )) {
    if (offset == null) {
      yield null;
    } else {
      yield block.place(device.id, right.shift(offset));
      return;
    }
  }
  onOmitted();
}

Rect? _freeSlot(Rect area, Rect paper, _LabelObstacles occupied) {
  if (area.height > paper.height || area.width > paper.width) return null;
  final top = area.top.clamp(paper.top, paper.bottom - area.height);
  area = area.translate(0, top - area.top);
  if (area.left >= paper.left &&
      area.right <= paper.right &&
      occupied.query(area.inflate(2)).isEmpty) {
    return area;
  }
  final strip = Rect.fromLTRB(paper.left, area.top, paper.right, area.bottom);
  final hits =
      occupied.query(strip.inflate(2)).toList()
        ..sort((a, b) => a.left.compareTo(b.left));
  var start = paper.left;
  double? shift;
  void consider(double end) {
    if (end - area.width < start) return;
    final dx = area.left.clamp(start, end - area.width) - area.left;
    if (shift == null || dx.abs() < shift!.abs()) shift = dx;
  }

  for (final hit in hits) {
    consider(hit.left - 2);
    start = math.max(start, hit.right + 2);
  }
  consider(paper.right);
  return shift == null ? null : area.translate(shift!, 0);
}
