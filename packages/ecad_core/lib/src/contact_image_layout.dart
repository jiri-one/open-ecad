// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'printed_annotations.dart';

typedef ContactImageText = ({String text, LayoutRect bounds, double baseline});

class ContactImageLayout {
  ContactImageLayout(this.bounds, this.graphics, this.labels, this.references);
  final LayoutRect bounds;
  final List<SymbolPrimitive> graphics;
  final List<ContactImageText> labels;
  final List<DeviceCrossReference> references;
}

class _ContactText {
  _ContactText(_CaptionMetrics measure, String text, {this.target}) {
    for (final line in wrapSchematicText(text, 32)) {
      final metrics = measure.metrics(line, 8.5);
      final box = Vec2(0, height) & metrics.size;
      lines.add((text: line, bounds: box, baseline: height + metrics.ascent));
      width = math.max(width, box.width);
      height = box.bottom + 2;
    }
  }

  final DeviceOccurrence? target;
  final lines = <ContactImageText>[];
  double width = 0, height = 0;
}

class _ContactBlock {
  _ContactBlock(this.measure, this.symbolData);
  final _CaptionMetrics measure;
  final PrintedSymbol symbolData;
  final graphics = <SymbolPrimitive>[];
  final cells = <(_ContactText, Vec2, double)>[];
  double width = 0, height = 0;

  _ContactText reference(ContactRow row) =>
      _ContactText(measure, symbolData.contacts[row]!, target: row.target);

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
          _ContactText(measure, row.left),
          _ContactText(measure, row.right),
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
      cells.add((left, Vec2(x - 15, y), 1));
      cells.add((right, Vec2(x + 15, y), 0));
      cells.add((link, Vec2(links, y), 0));
      height += pitch;
    }
  }

  void cross(List<ContactColumn> columns) {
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
        cells.add((link, Vec2(x, y + link.height / 2), .5));
        y += link.height + 3;
      }
      height = math.max(height, y);
    }
    graphics.add(SymbolPath([const Vec2(1, 20), Vec2(width - 1, 20)]));
    for (var i = 1; i < columns.length; i++) {
      graphics.add(SymbolPath([Vec2(span * i, 1), Vec2(span * i, height - 1)]));
    }
  }

  ContactImageLayout place(String id, LayoutRect area) {
    final labels = <ContactImageText>[];
    final links = <DeviceCrossReference>[];
    for (final (cell, center, align) in cells) {
      for (final line in cell.lines) {
        final shift =
            area.topLeft +
            center -
            Vec2(align * line.bounds.width, cell.height / 2);
        final rect = line.bounds.shift(shift);
        final baseline = line.baseline + shift.y;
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

ContactImageLayout? _contactImage(
  _CaptionMetrics measure,
  PrintedSymbol symbol,
  LayoutRect body,
  List<PortAnnotation> ports,
  LayoutRect? caption,
  LayoutRect paper,
  LayoutIndex<LayoutRect> occupied,
) {
  final device = symbol.device;
  final display = symbol.display;
  final settings = display.image!;
  final rows = display.contacts;
  final block = _ContactBlock(measure, symbol);
  switch (settings.form) {
    case ContactImageForm.mirror:
      block.mirror(rows);
    case ContactImageForm.cross:
      block.cross(symbol.columns);
  }
  if (block.width == 0) return null;
  final size = LayoutSize(block.width, block.height);
  if (settings.anchor case final anchor?) {
    final center = device.position + anchor;
    final area = LayoutRect.fromCenter(
      center: center,
      width: size.width,
      height: size.height,
    );
    occupied.insert(area, area);
    return block.place(device.id, area);
  }
  final bottom =
      settings.place == ContactImagePlace.bottom &&
      paper != LayoutRect.unbounded;
  final y = bottom ? paper.bottom - size.height - 2 : body.bottom + 10;
  final x = bottom ? body.center.x - size.width / 2 : captionX(body, ports);
  var right = Vec2(x, y) & size;
  final left = Vec2(body.left - 8 - size.width, y) & size;
  if (!bottom &&
      caption != null &&
      right.top < caption.bottom &&
      right.bottom > caption.top &&
      (device.labels.caption == null || right.overlaps(caption)) &&
      caption.bottom + 6 + size.height <= paper.bottom) {
    right = right.translate(0, caption.bottom + 6 - right.top);
  }
  final available = _freeSlot(right, paper, occupied);
  if (available != null) {
    occupied.insert(available, available);
    return block.place(device.id, available);
  }
  final offset = _placeText(occupied, paper, right, left, keepInside: true);
  return block.place(device.id, right.shift(offset));
}

LayoutRect? _freeSlot(
  LayoutRect area,
  LayoutRect paper,
  LayoutIndex<LayoutRect> occupied,
) {
  if (area.height > paper.height || area.width > paper.width) return null;
  final top = area.top.clamp(paper.top, paper.bottom - area.height);
  area = area.translate(0, top - area.top);
  if (area.left >= paper.left &&
      area.right <= paper.right &&
      occupied.query(area.inflate(2)).isEmpty) {
    return area;
  }
  final strip = LayoutRect.fromLTRB(
    paper.left,
    area.top,
    paper.right,
    area.bottom,
  );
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
