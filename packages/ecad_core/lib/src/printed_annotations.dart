// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'catalog.dart';
import 'continuations.dart';
import 'drawing_ink.dart';
import 'model.dart';
import 'print_geometry.dart';
import 'print_metrics.dart';
import 'print_text.dart';
import 'printed_sheet.dart';
import 'resolver.dart';
import 'terminal_symbol_geometry.dart';

part 'contact_image_layout.dart';
part 'continuation_layout.dart';

class PortAnnotation {
  const PortAnnotation(
    this.port,
    this.text,
    this.bounds,
    this.baselines,
    this.lines, {
    this.manual = false,
  });
  final ResolvedPort port;
  final String text;
  final LayoutRect bounds;
  final List<double> baselines;
  final List<LayoutRect> lines;
  final bool manual;
}

LayoutRect continuationBounds(ContinuationMarker marker) {
  final definition = marker.definition;
  final r = rotatedBounds(
    marker.symbolOrigin,
    definition.width,
    definition.height,
    marker.rotation,
  );
  return LayoutRect.fromLTWH(r.x, r.y, r.width, r.height);
}

LayoutRect symbolBounds(Device device) {
  final geometry = geometryFor(device);
  final r = rotatedBounds(
    device.position,
    geometry.width,
    geometry.height,
    device.rotation,
  );
  return LayoutRect.fromLTWH(r.x, r.y, r.width, r.height);
}

Iterable<LayoutRect> strokeAreas(List<Vec2> path, {double radius = 1}) sync* {
  for (var i = 1; i < path.length; i++) {
    final a = path[i - 1], b = path[i];
    yield LayoutRect.fromPoints(a, b).inflate(radius);
  }
}

final class PrintedAnnotations {
  final bodies = <String, List<LayoutRect>>{};
  final routes = <Wire, List<Vec2>>{};
  final ports = <String, List<PortAnnotation>>{};
  final captions = <String, LayoutRect>{};
  final captionAreas = <String, LayoutRect>{};
  final captionLines = <String, List<SchematicTextLine>>{};
  final omittedCaptions = <String, Set<int>>{};
  final captionWarnings = <CoreText>[];
  final overlays = <String, List<SchematicTextLine>>{};
  final references = <String, List<DeviceCrossReference>>{};
  final contactImages = <String, ContactImageLayout>{};
  final markerLabels = <String, ContinuationCrossReference>{};
  final terminals = <String, List<SchematicTextLine>>{};
  final cableLabels = <(String, String), SchematicTextLine>{};
  final cableOrigins = <(String, String), Vec2>{};
  final omittedCableLabels = <(String, String)>[];

  final wireNumbers = <String, SchematicTextLine>{};

  Iterable<Vec2> get positions sync* {
    for (final label in wireNumbers.values) {
      yield label.bounds.topLeft;
    }
    for (final labels in ports.values) {
      for (final label in labels) {
        if (label.text.isNotEmpty) yield label.bounds.topLeft;
      }
    }
    for (final lines in [...captionLines.values, ...terminals.values]) {
      for (final line in lines) {
        if (line.text.isNotEmpty) yield line.bounds.topLeft;
      }
    }
    for (final links in references.values) {
      for (final reference in links) {
        yield reference.bounds.topLeft;
      }
    }
    for (final image in contactImages.values) {
      yield image.bounds.topLeft;
    }
    for (final marker in markerLabels.values) {
      for (final run in [...marker.names, ...marker.references]) {
        yield run.center;
      }
    }
  }

  PrintedAnnotations(
    PrintedSheet printed, {
    bool symbolsOnly = false,
    ContinuationPreview? preview,
    String? automaticCableLine,
  }) {
    final sheet = printed.sheet;
    final symbols = printed.symbols;
    final devices = {
      for (final symbol in symbols.values) symbol.device.id: symbol.device,
    };
    final markers = {
      for (final entry in printed.markers.values) entry.marker.id: entry.marker,
    };
    final corners = {for (final c in sheet.corners) c.id: c};
    final occupied = LayoutIndex<LayoutRect>(cellSize: 40);
    for (final d in devices.values) {
      bodies[d.id] = [symbolBounds(d)];
    }
    for (final marker in markers.values) {
      bodies[marker.id] = [
        continuationBounds(marker).expandToInclude(
          LayoutRect.fromCircle(center: marker.position, radius: 3),
        ),
      ];
    }
    for (final corner in corners.values) {
      bodies[corner.id] = corner.paths.expand(strokeAreas).toList();
    }
    for (final area in bodies.values.expand((areas) => areas)) {
      occupied.insert(area, area);
    }
    if (!symbolsOnly) {
      for (final MapEntry(key: wire, value: path) in printed.routes.entries) {
        routes[wire] = path;
        for (final area in strokeAreas(path)) {
          occupied.insert(area, area);
        }
      }
    }
    final area =
        preview == null
            ? (printed.canonical ? printed.content : null)
            : preview._printed.content;
    final paper =
        area == null
            ? LayoutRect.unbounded
            : LayoutRect.fromLTWH(area.x, area.y, area.width, area.height);
    final measure = _CaptionMetrics.forKey(printed.measurementKey);
    Iterable<SchematicTextLine> measureField(
      Device d,
      PrintedField field,
      double x,
      SchematicTextLine? previous,
    ) sync* {
      final row = field.caption!;
      final e = row.entry;
      final point = e.anchor == null ? null : d.transform.toWorld(e.anchor!);
      for (final (textIndex, text) in field.lines.indexed) {
        final y =
            previous == null
                ? d.position.y - 5
                : previous.baseline +
                    math.max(previous.bounds.height + 2, previous.size + 4);
        final line = measure.line(
          text,
          point?.x ?? x,
          textIndex == 0 ? point?.y ?? y : y,
          field.kind,
          captionNumber: row.number,
          bold: e.bold,
          scale: e.scale,
        );
        yield line;
        previous = line;
      }
    }

    late final edge = SheetTransform(sheet).paperBoundsUnits;
    bool outside(SchematicTextLine line, Vec2 offset) {
      final ink = PrintedRun(line.text, line.size, line.bold).ink;
      if (ink.isEmpty) return false;
      final r = ink.translate(
        line.bounds.left + offset.x,
        line.baseline + offset.y,
      );
      return r.left < edge.x ||
          r.top < edge.y ||
          r.right > edge.x + edge.width ||
          r.bottom > edge.y + edge.height;
    }

    void placeCaption(Device d, {bool pinned = false}) {
      final body = bodies[d.id]!.single;
      final labels = ports[d.id] ?? const <PortAnnotation>[];
      final symbol = symbols[d.id]!;
      final terminal = d.symbol is TerminalSymbolSpec;
      final x = captionX(body, labels);
      final lines = <SchematicTextLine>[];
      final custom = symbol.customCaption;
      final fields = <({int number, int start, int end})>[];
      var fixed = false;
      if (custom != null) {
        for (final field in custom) {
          final row = field.caption!;
          if (omittedCaptions[d.id]?.contains(row.number) == true) continue;
          if (row.entry.anchor != null) fixed = true;
          final start = lines.length;
          lines.addAll(measureField(d, field, x, lines.lastOrNull));
          fields.add((number: row.number, start: start, end: lines.length));
        }
        if (pinned && !fixed) return;
      } else if (!terminal) {
        lines.add(
          measure.line(
            symbol.designation,
            x,
            d.position.y - 5,
            PrintedFieldKind.designation,
            bold: true,
          ),
        );
        for (final field in symbol.fields) {
          for (final text in field.lines) {
            lines.add(
              measure.line(
                text,
                x,
                d.position.y + 11 + (lines.length - 1) * 13,
                field.kind,
              ),
            );
          }
        }
      }
      final refs = _references(
        measure,
        d,
        symbol.references,
        x,
        lines.lastOrNull?.bounds.bottom,
      );
      if (lines.isEmpty) {
        captionLines[d.id] = const [];
        if (refs.isEmpty) {
          references[d.id] = [];
          return;
        }
      }
      final caption =
          lines.isEmpty
              ? LayoutRect.zero
              : lines
                  .map((l) => l.bounds)
                  .reduce((a, b) => a.expandToInclude(b));
      final area = refs.fold<LayoutRect>(
        lines.isEmpty ? refs.first.bounds : caption,
        (rect, reference) => rect.expandToInclude(reference.bounds),
      );
      final left = labels.fold(
        body.left - 16,
        (x, l) => math.min(x, l.bounds.left - 12),
      );
      final anchor = terminal || custom != null ? null : d.labels.caption;
      final offset =
          fixed
              ? Vec2.zero
              : anchor == null
              ? _placeText(
                occupied,
                paper,
                area,
                area.translate(left - area.right, 0),
                keepInside: refs.isNotEmpty || custom != null,
                reserve: false,
              )
              : d.transform.toWorld(anchor) - caption.center;
      for (final (:number, :start, :end) in fields) {
        if (!lines.getRange(start, end).any((line) => outside(line, offset)))
          continue;
        (omittedCaptions[d.id] ??= {}).add(number);
        captionWarnings.add(
          Msg.captionOutsidePaper(d.id, fullPageDesignation(sheet), number),
        );
        // A dropped field must not push subsequent rows or references off the page.
        placeCaption(d, pinned: pinned);
        return;
      }
      occupied.insert(area.shift(offset), area.shift(offset));
      if (lines.isNotEmpty) {
        if (custom == null) captions[d.id] = caption.shift(offset);
        captionLines[d.id] = [
          for (final line in lines)
            (
              text: line.text,
              field: line.field,
              captionNumber: line.captionNumber,
              bounds: line.bounds.shift(offset),
              baseline: line.baseline + offset.y,
              size: line.size,
              bold: line.bold,
            ),
        ];
      }
      captionAreas[d.id] = area.shift(offset);
      references[d.id] = [
        for (final r in refs)
          DeviceCrossReference(
            d.id,
            r.target,
            r.text,
            r.bounds.shift(offset),
            r.baseline + offset.y,
          ),
      ];
    }

    void placeImage(Device d) {
      final image = _contactImage(
        measure,
        symbols[d.id]!,
        bodies[d.id]!.single,
        ports[d.id] ?? const [],
        captionAreas[d.id],
        paper,
        occupied,
      );
      if (image != null) contactImages[d.id] = image;
    }

    // A later device's fixed text must also constrain earlier automatic labels.
    final pinned = <TerminalRef, PortAnnotation>{};
    final automaticImages = <Device>[];
    for (final d in devices.values) {
      if (symbols[d.id]!.display.image case final settings?) {
        if (settings.anchor == null) {
          automaticImages.add(d);
        } else {
          placeImage(d);
        }
      }
      if (d.symbol is TerminalSymbolSpec) {
        final terminal = printed.terminals[d.id];
        if (terminal == null) continue;
        if (terminal.designation != null && d.labels.caption != null) {
          _placeTerminalLabel(
            occupied,
            d.position,
            terminal.designation!,
            designation: true,
            manual: d.transform.toWorld(d.labels.caption!),
          );
        }
        if (d.labels.number != null) {
          _placeTerminalLabel(
            occupied,
            d.position,
            terminal.number,
            manual: d.transform.toWorld(d.labels.number!),
          );
        }
      }
      final custom = symbols[d.id]!.customCaption;
      if (custom == null
          ? d.symbol is! TerminalSymbolSpec && d.labels.caption != null
          : custom.any((field) => field.caption!.entry.anchor != null)) {
        placeCaption(d, pinned: true);
      }
      if (d.labels.pins.values.any((p) => p.anchor != null)) {
        for (final pin in _placePorts(
          symbols[d.id]!.pins,
          d,
          occupied,
          paper,
          manualOnly: true,
        )) {
          pinned[pin.port.ref] = pin;
        }
      }
    }
    ContinuationTarget current(ContinuationTarget target) {
      if (preview == null || target.sheet.id != sheet.id) return target;
      final local = markers[target.marker.id]!;
      if (identical(target.marker, local)) return target;
      return ContinuationTarget(sheet: preview.sheet, marker: local);
    }

    final placements = <_MarkerPlacement>[];
    for (final marker in markers.values) {
      final entry = printed.markers[marker.id]!;
      _TextBlock references() => _TextBlock(
        preview == null
            ? entry.references
            : entry.preview(preview._links, current),
        marker.referenceAngle,
      );
      final name = entry.name;
      placements.add(
        _MarkerPlacement(
          marker,
          _TextBlock([(name, null)], marker.nameAngle),
          preview == null
              ? references()
              : _TextBlock.preview(
                preview._references.putIfAbsent(marker.id, references),
                marker.referenceAngle,
                current,
              ),
          bodies[marker.id]!.single,
          paper,
          occupied,
        ),
      );
    }
    for (final d in devices.values) {
      ports[d.id] = _placePorts(
        symbols[d.id]!.pins,
        d,
        occupied,
        paper,
        pinned: pinned,
      );
    }
    for (final placement in placements) {
      markerLabels[placement.marker.id] = placement.place(occupied, paper);
    }
    final cableMarks =
        !symbolsOnly &&
        sheet.graphics.any((g) => g.cableId != null && sheet.printsGraphic(g));
    final numbers = !symbolsOnly && printed.wireNumbers.isNotEmpty;
    if (numbers ||
        cableMarks ||
        automaticImages.isNotEmpty ||
        symbols.values.any((d) => d.references.isNotEmpty)) {
      for (final drawing in sheet.visibleGraphics(printing: true)) {
        final visual = DrawingInk(drawing, language: printed.language);
        for (final area in visual.inkAreas) {
          occupied.insert(area, area);
        }
      }
    }
    for (final d in devices.values) {
      if (!captionLines.containsKey(d.id)) placeCaption(d);
    }
    // The full symbol box also covers the space beside the terminal pins.
    for (final d in devices.values.where(
      (d) => d.symbol is TerminalSymbolSpec,
    )) {
      final body = bodies[d.id]!.single;
      occupied.remove(body);
      final circle = LayoutRect.fromCircle(
        center: body.center,
        radius: TerminalSymbolGeometry.defaultRadius,
      );
      occupied.insert(circle, circle);
      for (final port in geometryFor(d).ports) {
        final arm =
            strokeAreas([d.position, worldPortPosition(d, port.id)]).single;
        occupied.insert(arm, arm);
      }
    }
    terminals.addAll(_layoutTerminals(printed, occupied));
    automaticImages.forEach(placeImage);
    if (numbers || cableMarks) {
      final title = printed.geometry.titleBlockRectMm;
      if (title != null) {
        final transform = SheetTransform(sheet);
        final a = transform.fromPaperMm(title.topLeft),
            b = transform.fromPaperMm(title.bottomRight);
        final area = LayoutRect.fromLTRB(a.x, a.y, b.x, b.y);
        occupied.insert(area, area);
      }
      for (final item in printed.wireNumbers) {
        final (:line, :unplaced) = placeWireNumber(
          item,
          printed.measurementKey,
          paper,
          occupied.query,
        );
        if (!unplaced) occupied.insert(line.bounds, line.bounds);
        wireNumbers[item.id] = line;
      }
    }
    for (final entry in contactImages.entries) {
      references[entry.key]!.addAll(entry.value.references);
    }
    if (cableMarks) {
      for (final label in printed.cableTexts) {
        final key = (label.line.id, label.id);
        final origin = label.cable ? label.line.position : label.point;
        final size = label.cable ? 11.0 : 9.0;
        final m = _measure(label.name, size, bold: label.cable);
        LayoutRect? place() {
          final manual =
              label.line.id == automaticCableLine
                  ? null
                  : label.line.cableAnchors[label.id];
          bool fits(LayoutRect r) =>
              r.left >= paper.left &&
              r.right <= paper.right &&
              r.top >= paper.top &&
              r.bottom <= paper.bottom &&
              occupied.query(r.inflate(1)).isEmpty;
          if (manual != null) {
            final center = origin + manual.rotated(label.line.rotation);
            final rect = (center - m.size.center) & m.size;
            return fits(rect) ? rect : null;
          }
          for (final gap in [4.0, 9.0, 16.0]) {
            for (final dx in [gap, -gap - m.size.width]) {
              for (final dy in [-gap - m.size.height, gap]) {
                final rect = (label.point + Vec2(dx, dy)) & m.size;
                if (fits(rect)) return rect;
              }
            }
          }
          return null;
        }

        final bounds = place();
        if (bounds == null) {
          omittedCableLabels.add(key);
          continue;
        }
        occupied.insert(bounds, bounds);
        cableOrigins[key] = origin;
        cableLabels[key] = (
          text: label.name,
          field:
              label.cable
                  ? PrintedFieldKind.designation
                  : PrintedFieldKind.number,
          captionNumber: null,
          bounds: bounds,
          baseline: bounds.top + m.ascent,
          size: size,
          bold: label.cable,
        );
      }
    }
    // Screen layers cannot affect occupied space or the printed baselines.
    for (final symbol in symbols.values) {
      final d = symbol.device;
      for (final row in symbol.overlay) {
        final lines = captionLines[d.id]!;
        final x =
            lines.firstOrNull?.bounds.left ??
            captionX(bodies[d.id]!.single, ports[d.id] ?? const []);
        final extra = overlays[d.id] ??= [];
        extra.addAll(
          measureField(d, row, x, extra.lastOrNull ?? lines.lastOrNull),
        );
      }
    }
  }
}

({SchematicTextLine line, bool unplaced}) placeWireNumber(
  PrintedWireNumber item,
  Object measurementKey,
  LayoutRect paper,
  Iterable<LayoutRect> Function(LayoutRect) query,
) {
  final measure = _CaptionMetrics.forKey(measurementKey);
  final anchor = item.anchor;
  var unplaced = false;
  final line = measure.line(item.text, 0, 0, PrintedFieldKind.wireNumber);
  final center = anchor.point;
  final gap =
      anchor.horizontal
          ? Vec2(0, line.bounds.height / 2 + 4)
          : Vec2(line.bounds.width / 2 + 4, 0);
  final preferred = LayoutRect.fromCenter(
    center: center - gap,
    width: line.bounds.width,
    height: line.bounds.height,
  );
  final offset = item.offset;
  final LayoutRect bounds;
  if (offset == null) {
    final automatic = _wireText(
      query,
      paper,
      preferred,
      preferred.shift(gap * 2),
    );
    unplaced = automatic == null;
    bounds = automatic ?? _insidePaper(preferred, paper);
  } else {
    bounds = LayoutRect.fromCenter(
      center: center + offset,
      width: line.bounds.width,
      height: line.bounds.height,
    );
  }
  return (
    unplaced: unplaced,
    line: measure.line(
      line.text,
      bounds.left,
      bounds.top - line.bounds.top,
      line.field,
    ),
  );
}

LayoutRect _insidePaper(LayoutRect area, LayoutRect paper) => area.translate(
  math.max(paper.left - area.left, math.min(0, paper.right - area.right)),
  math.max(paper.top - area.top, math.min(0, paper.bottom - area.bottom)),
);

LayoutRect? _wireText(
  Iterable<LayoutRect> Function(LayoutRect) query,
  LayoutRect paper,
  LayoutRect first,
  LayoutRect other,
) {
  if (first.width > paper.width || first.height > paper.height) return null;
  final start = _insidePaper(first, paper);
  for (final candidate in [start, _insidePaper(other, paper)]) {
    if (query(candidate.inflate(1)).isEmpty) return candidate;
  }
  // An obstacle may span the full height of a sheet. Try its sides as well.
  final columns = [start.left];
  final tried = {start.left};
  LayoutRect? best;
  var distance = double.infinity;
  for (var i = 0; i < columns.length; i++) {
    final dx = columns[i] - start.left;
    if (dx * dx >= distance) continue;
    for (final up in [true, false]) {
      var cursor = start.translate(dx, 0);
      while (cursor.top >= paper.top && cursor.bottom <= paper.bottom) {
        final d = (cursor.topLeft - start.topLeft).lengthSquared;
        if (d >= distance) break;
        final hits = query(cursor.inflate(1));
        if (hits.isEmpty) {
          best = cursor;
          distance = d;
          break;
        }
        for (final hit in hits) {
          for (final x in [hit.left - start.width - 1, hit.right + 1]) {
            if (x >= paper.left &&
                x + start.width <= paper.right &&
                tried.add(x)) {
              columns.add(x);
            }
          }
        }
        final dy =
            up
                ? hits.map((r) => r.top).reduce(math.min) - cursor.bottom - 1
                : hits.map((r) => r.bottom).reduce(math.max) - cursor.top + 1;
        final next = cursor.translate(0, dy);
        if (next.top == cursor.top) break;
        cursor = next;
      }
    }
  }
  return best;
}

Vec2 _placeText(
  LayoutIndex<LayoutRect> occupied,
  LayoutRect paper,
  LayoutRect preferred,
  LayoutRect alternate, {
  bool keepInside = false,
  bool reserve = true,
}) {
  bool fits(LayoutRect r) =>
      r.left >= paper.left &&
      r.right <= paper.right &&
      r.top >= paper.top &&
      r.bottom <= paper.bottom;

  LayoutRect start(LayoutRect r) {
    if (!keepInside || fits(r)) return r;
    return r.translate(
      math.max(paper.left - r.left, math.min(0, paper.right - r.right)),
      math.max(paper.top - r.top, math.min(0, paper.bottom - r.bottom)),
    );
  }

  LayoutRect place(LayoutRect area, LayoutRect other) {
    final hits = occupied.query(area.inflate(1));
    if (hits.isEmpty) return area;
    if (fits(other) && occupied.query(other.inflate(1)).isEmpty) {
      return other;
    }
    LayoutRect clear(bool up) {
      var candidate = area;
      var conflicts = hits;
      while (conflicts.isNotEmpty) {
        final dy =
            up
                ? conflicts.map((r) => r.top).reduce(math.min) -
                    candidate.bottom -
                    2
                : conflicts.map((r) => r.bottom).reduce(math.max) -
                    candidate.top +
                    2;
        candidate = candidate.translate(0, dy);
        conflicts = occupied.query(candidate.inflate(1));
      }
      return candidate;
    }

    final above = clear(true), below = clear(false);
    if (above.top < paper.top && below.bottom <= paper.bottom) return below;
    if (below.bottom > paper.bottom && above.top >= paper.top) return above;
    return area.top - above.top <= below.top - area.top ? above : below;
  }

  final first = start(preferred), second = start(alternate);
  var result = place(first, second);
  if (keepInside && !fits(result)) {
    final other = place(second, first);
    if (fits(other)) result = other;
  }
  if (reserve) occupied.insert(result, result);
  return result.topLeft - preferred.topLeft;
}

({LayoutSize size, double ascent}) _measure(
  String text,
  double size, {
  bool bold = false,
}) {
  final width = frameTextWidth(text, size, bold);
  return (
    size: LayoutSize(width, (size * 1.25).roundToDouble()),
    ascent: frameTextAscent(size, height: 1.25),
  );
}

class _CaptionMetrics {
  static final _cache = Expando<_CaptionMetrics>();
  factory _CaptionMetrics.forKey(Object key) =>
      _cache[key] ??= _CaptionMetrics._();
  _CaptionMetrics._();

  final _sizes = <(String, double, bool), ({LayoutSize size, double ascent})>{};
  ({LayoutSize size, double ascent}) metrics(
    String text,
    double size, {
    bool bold = false,
  }) {
    if (_sizes.length >= 1024) _sizes.clear();
    return _sizes.putIfAbsent((
      text,
      size,
      bold,
    ), () => _measure(text, size, bold: bold));
  }

  SchematicTextLine line(
    String text,
    double x,
    double baseline,
    PrintedFieldKind field, {
    int? captionNumber,
    bool bold = false,
    double scale = 1,
  }) {
    final size = (bold ? 12.0 : 9.0) * scale;
    final values = metrics(text, size, bold: bold);
    return (
      text: text,
      field: field,
      captionNumber: captionNumber,
      bounds: Vec2(x, baseline - values.ascent) & values.size,
      baseline: baseline,
      size: size,
      bold: bold,
    );
  }
}

typedef SchematicTextLine =
    ({
      String text,
      PrintedFieldKind field,
      int? captionNumber,
      LayoutRect bounds,
      double baseline,
      double size,
      bool bold,
    });

Map<String, List<SchematicTextLine>> _layoutTerminals(
  PrintedSheet printed,
  LayoutIndex<LayoutRect> occupied,
) => {
  for (final (:device, :vertical, :designation, :number)
      in printed.terminals.values)
    device.id: [
      if (designation != null)
        _placeTerminalLabel(
          occupied,
          device.position,
          designation,
          designation: true,
          vertical: vertical,
          manual:
              device.labels.caption == null
                  ? null
                  : device.transform.toWorld(device.labels.caption!),
        ),
      _placeTerminalLabel(
        occupied,
        device.position,
        number,
        manual:
            device.labels.number == null
                ? null
                : device.transform.toWorld(device.labels.number!),
      ),
    ],
};

SchematicTextLine _placeTerminalLabel(
  LayoutIndex<LayoutRect> occupied,
  Vec2 center,
  String text, {
  bool designation = false,
  bool vertical = false,
  Vec2? manual,
}) {
  final size = designation ? 11.0 : 9.0;
  final metrics = _measure(text, size, bold: designation);
  final right = Vec2(center.x + 4, center.y - 2 - metrics.size.height);
  var bounds = right & metrics.size;
  if (designation) {
    final left =
        Vec2(center.x - 7 - metrics.size.width, right.y) & metrics.size;
    bounds =
        !vertical && occupied.query(left).isEmpty
            ? left
            : bounds.translate(0, vertical ? -13 : -14);
  }
  if (manual != null) bounds = bounds.shift(manual - bounds.center);
  var conflicts = manual == null ? occupied.query(bounds) : <LayoutRect>{};
  if (!designation && conflicts.isNotEmpty) {
    final below = Vec2(right.x, center.y + 2) & metrics.size;
    if (occupied.query(below).isEmpty) {
      bounds = below;
      conflicts = {};
    }
  }
  while (conflicts.isNotEmpty) {
    final top = conflicts.map((r) => r.top).reduce(math.min);
    bounds = bounds.translate(0, top - bounds.bottom - 2);
    conflicts = occupied.query(bounds);
  }
  occupied.insert(bounds, bounds);
  final baseline = bounds.top + metrics.ascent;
  return (
    text: text,
    bounds: bounds,
    baseline: baseline,
    size: size,
    captionNumber: null,
    field: designation ? PrintedFieldKind.designation : PrintedFieldKind.number,
    bold: designation,
  );
}

double captionX(LayoutRect body, List<PortAnnotation> ports) =>
    ports.fold<double>(
      body.right + 16,
      (x, p) => p.manual ? x : math.max(x, p.bounds.right + 12),
    );

class DeviceCrossReference {
  const DeviceCrossReference(
    this.sourceId,
    this.target,
    this.text,
    this.bounds,
    this.baseline, {
    this.contactImage = false,
  });
  final bool contactImage;
  final String sourceId;
  final DeviceOccurrence target;
  final String text;
  final LayoutRect bounds;
  final double baseline;
}

List<DeviceCrossReference> _references(
  _CaptionMetrics measure,
  Device device,
  List<PrintedReference> targets,
  double captionLeft,
  double? captionBottom,
) {
  if (targets.isEmpty) return const [];
  final terminal =
      device.symbol is TerminalSymbolSpec
          ? TerminalSymbolGeometry(
            sides: (device.symbol as TerminalSymbolSpec).sides,
            center: device.position,
            quarterTurns: device.rotation ~/ 90,
            mirrored: device.mirrored,
          ).labelLayout()
          : null;
  final x = terminal?.designationOrigin.x ?? captionLeft;
  var y =
      captionBottom != null
          ? captionBottom + 3
          : terminal == null
          ? device.position.y
          : terminal.numberOrigin.y + 14;
  final result = <DeviceCrossReference>[];
  for (final (:target, :line) in targets) {
    final metrics = measure.metrics(line, 8.5);
    final rect = Vec2(x, y) & metrics.size;
    final baseline = y + metrics.ascent;
    y = rect.bottom + 3;
    result.add(DeviceCrossReference(device.id, target, line, rect, baseline));
  }
  return List.unmodifiable(result);
}

List<PortAnnotation> detachedPorts(ProjectResolver resolver, Device device) =>
    _placePorts(
      resolver.pinLabels(device),
      device,
      LayoutIndex<LayoutRect>(),
      LayoutRect.unbounded,
    );

const _pinSize = 9.0, _maxPinWidth = 180.0;
Iterable<String> printedPinLines(String label) sync* {
  for (var line in printSource(label).split(drawingLineBreak)) {
    if (frameTextWidth(line, _pinSize, false) <= _maxPinWidth) {
      yield line.trim();
      continue;
    }
    while (true) {
      var end = 0, split = 0;
      var width = 0.0;
      for (final cluster in printClusters(line)) {
        final char = cluster.source;
        width += frameTextWidth(cluster.base, _pinSize, false);
        if (width > _maxPinWidth && end > 0) break;
        end += char.length;
        if (char.trim().isEmpty || char == '-') split = end;
      }
      if (end == line.length) break;
      final cut = split == 0 ? end : split;
      yield line.substring(0, cut).trim();
      line = line.substring(cut).trimLeft();
    }
    yield line.trim();
  }
}

List<PortAnnotation> _placePorts(
  List<PrintedPin> pins,
  Device device,
  LayoutIndex<LayoutRect> occupied,
  LayoutRect paper, {
  bool manualOnly = false,
  Map<TerminalRef, PortAnnotation> pinned = const {},
}) {
  final result = <PortAnnotation>[];
  for (final (:port, text: label, :options) in pins) {
    if (manualOnly && options.anchor == null) continue;
    if (pinned[port.ref] case final fixed?) {
      result.add(fixed);
      continue;
    }
    final lines = printedPinLines(label).toList();
    final wrapped = lines.join('\n');
    final width = math.min(
      _maxPinWidth,
      lines.map((s) => frameTextWidth(s, _pinSize, false)).reduce(math.max),
    );
    final lineHeight = (_pinSize * 1.25).roundToDouble();
    final height = lines.length * lineHeight + 2;
    final top = 1 + lineHeight - _pinSize * 1.25;
    final ascent = frameTextAscent(_pinSize, height: 1.25);
    final p = port.geometry.point;
    final n = port.geometry.direction;
    final rect = LayoutRect.fromLTWH(
      n.x < 0
          ? p.x - width - 6
          : n.x > 0
          ? p.x + 6
          : p.x + 4,
      n.y < 0
          ? p.y - height - 4
          : n.y > 0
          ? p.y + 4
          : p.y - height - 3,
      width,
      height,
    );
    final other =
        n.x == 0
            ? rect.translate(-width - 8, 0)
            : rect.translate(0, height + 6);
    final side = options.side;
    final anchor = options.anchor;
    late final LayoutRect bounds;
    if (anchor != null) {
      bounds = rect.shift(device.transform.toWorld(anchor) - rect.center);
      occupied.insert(bounds, bounds);
    } else {
      var first = rect;
      if (side != null) {
        final preferred = switch (device.transform.side(side)) {
          PortSide.left => rect.translate(p.x - 4 - rect.right, 0),
          PortSide.right => rect.translate(p.x + 4 - rect.left, 0),
          PortSide.top => rect.translate(0, p.y - 4 - rect.bottom),
          PortSide.bottom => rect.translate(0, p.y + 4 - rect.top),
        };
        if (preferred.left >= paper.left &&
            preferred.right <= paper.right &&
            preferred.top >= paper.top &&
            preferred.bottom <= paper.bottom &&
            occupied.query(preferred.inflate(1)).isEmpty) {
          first = preferred;
        }
      }
      bounds = first.shift(_placeText(occupied, paper, first, other));
    }
    result.add(
      PortAnnotation(
        port,
        wrapped,
        bounds,
        [
          for (var i = 0; i < lines.length; i++)
            bounds.top + top + i * lineHeight + ascent,
        ],
        [
          for (final (i, line) in lines.indexed)
            LayoutRect.fromLTWH(
              bounds.left,
              bounds.top + top + i * lineHeight,
              frameTextWidth(line, _pinSize, false),
              lineHeight,
            ),
        ],
        manual: anchor != null,
      ),
    );
  }
  return List.unmodifiable(result);
}
