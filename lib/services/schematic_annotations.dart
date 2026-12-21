// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../l10n/language.dart';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:unorm_dart/unorm_dart.dart' show nfc;

import '../editor/drawing_graphics.dart';
import '../editor/spatial_index.dart';
import 'export_fonts.dart';
import 'report_layout.dart';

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
  final Rect bounds;
  final List<double> baselines;
  final List<Rect> lines;
  final bool manual;
}

enum LabelPart { caption, pin, number, name, reference, contactImage }

class SchematicLabel {
  const SchematicLabel(this.owner, this.part, this.bounds, {this.portId});
  final String owner;
  final LabelPart part;
  final Rect bounds;
  final String? portId;

  bool hasAnchor(Sheet sheet) {
    final device = sheet.deviceById(owner);
    return switch (part) {
      LabelPart.caption => device!.labels.caption != null,
      LabelPart.number => device!.labels.number != null,
      LabelPart.contactImage => device!.labels.contactImage?.anchor != null,
      LabelPart.pin => device!.labels.pins[portId]?.anchor != null,
      LabelPart.name => sheet.continuationById(owner)!.nameAnchor != null,
      LabelPart.reference =>
        sheet.continuationById(owner)!.referenceAnchor != null,
    };
  }

  EcadCommand move(Sheet sheet, Offset? center) {
    Vec2? local(SymbolTransform transform) =>
        center == null ? null : transform.toLocal(Vec2(center.dx, center.dy));
    if (part == LabelPart.name || part == LabelPart.reference) {
      final m = sheet.continuations.firstWhere((m) => m.id == owner);
      final anchor = local(m.labelTransform);
      final next =
          part == LabelPart.name
              ? m.copyWith(nameAnchor: anchor)
              : m.copyWith(referenceAnchor: anchor);
      return UpdateContinuationMarker(
        sheet.id,
        next.validTextAngles
            ? next
            : part == LabelPart.name
            ? next.copyWith(nameAngle: 0)
            : next.copyWith(referenceAngle: 0),
      );
    }
    final device = sheet.deviceById(owner)!;
    final labels = device.labels;
    if (part == LabelPart.contactImage) {
      // The image stays upright even when its device turns.
      final anchor =
          center == null ? null : Vec2(center.dx, center.dy) - device.position;
      return UpdateDevice(
        sheet.id,
        device.copyWith(
          labels: labels.copyWith(
            contactImage: labels.contactImage!.copyWith(anchor: anchor),
          ),
        ),
      );
    }
    final anchor = local(device.transform);
    if (part == LabelPart.pin) {
      return editPin(sheet, (p) => p.copyWith(anchor: anchor));
    }
    return UpdateDevice(
      sheet.id,
      device.copyWith(
        labels:
            part == LabelPart.caption
                ? labels.copyWith(caption: anchor)
                : labels.copyWith(number: anchor),
      ),
    );
  }

  UpdateDevice editPin(Sheet sheet, PinLabel Function(PinLabel) change) {
    final d = sheet.deviceById(owner)!;
    return UpdateDevice(sheet.id, d.editPinLabel(portId!, change));
  }
}

Offset _center(SymbolTransform transform, Vec2 anchor) {
  final p = transform.toWorld(anchor);
  return Offset(p.x, p.y);
}

Rect continuationBounds(ContinuationMarker marker) {
  final definition = marker.definition;
  final r = rotatedBounds(
    marker.symbolOrigin,
    definition.width,
    definition.height,
    marker.rotation,
  );
  return Rect.fromLTWH(r.x, r.y, r.width, r.height);
}

Rect symbolBounds(Device device) {
  final geometry = geometryFor(device);
  final r = rotatedBounds(
    device.position,
    geometry.width,
    geometry.height,
    device.rotation,
  );
  return Rect.fromLTWH(r.x, r.y, r.width, r.height);
}

Rect schematicContent(EcadProject project, Sheet sheet) {
  final frame = layoutFrameGeometry(
    sheet.paperSizeMm,
    resolveSheetFrame(project, sheet),
  );
  final area = frameContentUnits(sheet, frame);
  return Rect.fromLTWH(area.x, area.y, area.width, area.height);
}

Iterable<Rect> strokeAreas(List<Vec2> path, {double radius = 1}) sync* {
  for (var i = 1; i < path.length; i++) {
    final a = path[i - 1], b = path[i];
    yield Rect.fromPoints(Offset(a.x, a.y), Offset(b.x, b.y)).inflate(radius);
  }
}

class SchematicLayout {
  static final _cache = Expando<Map<String, SchematicLayout>>();

  factory SchematicLayout(ProjectResolver resolver, Sheet sheet) {
    if (!identical(resolver.sheets[sheet.id], sheet)) {
      return SchematicLayout._(resolver, sheet);
    }
    final layouts = _cache[resolver.project] ??= {};
    final cached = layouts[sheet.id];
    if (cached != null && cached._fonts == ExportFonts.loaded) return cached;
    return layouts[sheet.id] = SchematicLayout._(resolver, sheet);
  }

  static void reuseForProperties(
    EcadProject before,
    EcadProject after,
    List<EcadCommand> commands,
  ) {
    final cached = _cache[before];
    if (cached == null || identical(before, after)) return;
    final changes = CaptionChanges(before, after, commands);
    final layouts = _cache[after] ??= {};
    for (final (i, page) in before.pages.indexed) {
      final prior = cached[page.id];
      if (prior != null &&
          identical(page, after.pages[i]) &&
          changes.onUnchangedSheet(page).isEmpty) {
        layouts[page.id] = prior;
      }
    }
  }

  final _fonts = ExportFonts.loaded;
  final bodies = <String, List<Rect>>{};
  final routes = <Wire, List<Vec2>>{};
  final ports = <String, List<PortAnnotation>>{};
  final captions = <String, Rect>{};
  final captionAreas = <String, Rect>{};
  final captionLines = <String, List<SchematicTextLine>>{};
  final _printCounts = <String, int>{};
  Iterable<SchematicTextLine> printableLines(String id) {
    final lines = captionLines[id] ?? const <SchematicTextLine>[];
    return _printCounts.containsKey(id) ? lines.take(_printCounts[id]!) : lines;
  }

  final references = <String, List<DeviceCrossReference>>{};
  final contactImages = <String, ContactImageLayout>{};
  final markerLabels = <String, ContinuationCrossReference>{};
  final terminals = <String, List<SchematicTextLine>>{};
  final labels = SpatialIndex<SchematicLabel>();

  Iterable<SchematicLabel> editableLabels(String id) sync* {
    if (contactImages[id] case final image?) {
      yield SchematicLabel(id, LabelPart.contactImage, image.bounds);
    }
    if (captions[id] case final bounds?) {
      yield SchematicLabel(id, LabelPart.caption, bounds);
    }
    for (final l in ports[id] ?? const <PortAnnotation>[]) {
      yield SchematicLabel(
        id,
        LabelPart.pin,
        l.bounds,
        portId: l.port.ref.portId,
      );
    }
    for (final l in terminals[id] ?? const <SchematicTextLine>[]) {
      yield SchematicLabel(
        id,
        l.bold ? LabelPart.caption : LabelPart.number,
        l.bounds,
      );
    }
    if (markerLabels[id] case final label?) {
      yield SchematicLabel(id, LabelPart.name, label.nameBounds);
      yield SchematicLabel(id, LabelPart.reference, label.referenceBounds);
    }
  }

  Iterable<Rect> texts(String id) sync* {
    if (markerLabels[id] case final label?) {
      yield label.nameBounds;
      yield label.referenceBounds;
      return;
    }
    for (final port in ports[id] ?? const <PortAnnotation>[]) {
      yield port.bounds;
    }
    if (captionAreas[id] case final area?) yield area;
    if (contactImages[id] case final image?) yield image.bounds;
    for (final label in terminals[id] ?? const <SchematicTextLine>[]) {
      yield label.bounds;
    }
  }

  SchematicLayout.symbols(ProjectResolver resolver, Sheet sheet)
    : this._(resolver, sheet, symbolsOnly: true);
  SchematicLayout._(
    ProjectResolver resolver,
    Sheet sheet, {
    bool symbolsOnly = false,
    ContinuationPreview? preview,
  }) {
    final language = resolver.project.documentLanguage;
    final devices = {for (final d in sheet.devices) d.id: d};

    final markers = {for (final m in sheet.continuations) m.id: m};
    final corners = {for (final c in sheet.corners) c.id: c};
    final occupied = SpatialIndex<Rect>(cellSize: 40);
    for (final d in devices.values) {
      bodies[d.id] = [symbolBounds(d)];
    }
    for (final marker in markers.values) {
      bodies[marker.id] = [
        continuationBounds(marker).expandToInclude(
          Rect.fromCircle(
            center: Offset(marker.position.x, marker.position.y),
            radius: 3,
          ),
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
      for (final wire in resolver.wires(sheet)) {
        final path = resolver.wirePath(sheet, wire);
        routes[wire] = path;
        for (final area in strokeAreas(path)) {
          occupied.insert(area, area);
        }
      }
    }
    final paper =
        preview != null || identical(resolver.sheets[sheet.id], sheet)
            ? schematicContent(resolver.project, preview?.sheet ?? sheet)
            : Rect.largest;
    final measure = _CaptionMetrics();
    final properties = PropertyTable(resolver);
    Iterable<SchematicTextLine> measureField(
      Device d,
      ({CaptionEntry entry, String text}) row,
      double x,
      SchematicTextLine? previous,
    ) sync* {
      final e = row.entry;
      final point = e.anchor == null ? null : d.transform.toWorld(e.anchor!);
      for (final (textIndex, text) in _wrapProperty(row.text, e.wrap).indexed) {
        final y =
            previous == null
                ? d.position.y - 5
                : previous.baseline +
                    math.max(previous.bounds.height + 2, previous.size + 4);
        final line = measure.line(
          text,
          point?.x ?? x,
          textIndex == 0 ? point?.y ?? y : y,
          bold: e.bold,
          scale: e.scale,
        );
        yield line;
        previous = line;
      }
    }

    void overlay(Device d) {
      final rows = properties
          .captions(sheet, d)
          .where(
            (r) => sheet.drawingLayer(r.entry.layerId)?.printable == false,
          );
      final overlay = <SchematicTextLine>[];
      final lines = captionLines[d.id]!;
      for (final row in rows) {
        final x =
            lines.firstOrNull?.bounds.left ??
            captionX(bodies[d.id]!.single, ports[d.id] ?? const []);
        overlay.addAll(
          measureField(d, row, x, overlay.lastOrNull ?? lines.lastOrNull),
        );
      }
      if (overlay.isNotEmpty) {
        _printCounts[d.id] = lines.length;
        captionLines[d.id] = [...lines, ...overlay];
      }
    }

    void placeCaption(Device d) {
      final body = bodies[d.id]!.single;
      final labels = ports[d.id] ?? const <PortAnnotation>[];
      final component = resolver.components[d.componentId];
      final terminal = d.symbol is TerminalSymbolSpec;
      final x = captionX(body, labels);
      final lines = <SchematicTextLine>[];
      final layout = properties.book.layoutFor(d);
      var fixed = false;
      if (layout != null) {
        for (final row in properties.captions(sheet, d, printing: true)) {
          if (row.entry.anchor != null) fixed = true;
          lines.addAll(measureField(d, row, x, lines.lastOrNull));
        }
      } else if (!terminal) {
        final details =
            component == null
                ? [
                  d.kind == null
                      ? translations(language).genericBlock
                      : definitionFor(d.kind!).labelFor(language),
                ]
                : deviceCaptionDetails(
                  d,
                  component,
                  resolver.articles[component.valueArticleId],
                  language,
                );
        lines.add(
          measure.line(
            component == null
                ? ''
                : resolver.fullDesignation(component, functionId: d.functionId),
            x,
            d.position.y - 5,
            bold: true,
          ),
        );
        for (final (i, text) in details.indexed) {
          lines.add(measure.line(text, x, d.position.y + 11 + i * 13));
        }
      }
      final refs = _references(resolver, d, x, lines.lastOrNull?.bounds.bottom);
      if (lines.isEmpty) {
        captionLines[d.id] = const [];
        if (refs.isEmpty) {
          references[d.id] = [];
          return;
        }
      }
      final caption =
          lines.isEmpty
              ? Rect.zero
              : lines
                  .map((l) => l.bounds)
                  .reduce((a, b) => a.expandToInclude(b));
      final area = refs.fold<Rect>(
        lines.isEmpty ? refs.first.bounds : caption,
        (rect, reference) => rect.expandToInclude(reference.bounds),
      );
      final left = labels.fold(
        body.left - 16,
        (x, l) => math.min(x, l.bounds.left - 12),
      );
      final anchor = terminal || layout != null ? null : d.labels.caption;
      final offset =
          fixed && anchor == null
              ? Offset.zero
              : anchor == null || lines.isEmpty
              ? _placeText(
                occupied,
                paper,
                area,
                area.translate(left - area.right, 0),
                keepInside: refs.isNotEmpty || layout != null,
              )
              : _center(d.transform, anchor) - caption.center;
      if (fixed || anchor != null && lines.isNotEmpty) {
        occupied.insert(area.shift(offset), area.shift(offset));
      }
      if (lines.isNotEmpty) {
        if (!terminal && layout == null) {
          captions[d.id] = caption.shift(offset);
        }
        captionLines[d.id] = [
          for (final line in lines)
            (
              text: line.text,
              bounds: line.bounds.shift(offset),
              baseline: line.baseline + offset.dy,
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
            r.baseline + offset.dy,
          ),
      ];
    }

    void placeImage(Device d) {
      final image = _contactImage(
        resolver,
        d,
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
      if (d.labels.contactImage case final settings?) {
        if (settings.anchor == null) {
          automaticImages.add(d);
        } else {
          placeImage(d);
        }
      }
      if (d.symbol case TerminalSymbolSpec(:final hideStripLabel)) {
        final component = resolver.components[d.componentId];
        if (component == null) continue;
        if (!hideStripLabel && d.labels.caption != null) {
          _placeTerminalLabel(
            occupied,
            d.position,
            resolver.terminalStripLabel(component),
            designation: true,
            manual: _center(d.transform, d.labels.caption!),
          );
        }
        if (d.labels.number != null) {
          _placeTerminalLabel(
            occupied,
            d.position,
            resolver.terminalKey(component, d.functionId),
            manual: _center(d.transform, d.labels.number!),
          );
        }
      } else if (properties.book.layoutFor(d) == null
          ? d.labels.caption != null
          : properties
              .captions(sheet, d, printing: true)
              .any((row) => row.entry.anchor != null)) {
        placeCaption(d);
      }
      if (d.labels.pins.values.any((p) => p.anchor != null)) {
        for (final pin in _placePorts(
          resolver,
          d,
          occupied,
          paper,
          manualOnly: true,
        )) {
          pinned[pin.port.ref] = pin;
        }
      }
    }
    final formatter = ContinuationText(resolver);
    ContinuationTarget current(ContinuationTarget target) {
      if (preview == null || target.sheet.id != sheet.id) return target;
      final local = markers[target.marker.id]!;
      if (identical(target.marker, local)) return target;
      return ContinuationTarget(sheet: preview.sheet, marker: local);
    }

    final placements = <_MarkerPlacement>[];
    for (final marker in markers.values) {
      _TextBlock references() {
        final links = preview?._links ?? resolver.continuations;
        final targets = links.drawingTargets(marker);
        return _TextBlock([
          if (targets.isEmpty) (translations(language).noTargetLabel, null),
          for (final target in targets)
            (formatter.reference(sheet, marker, current(target)), target),
        ], marker.referenceAngle);
      }

      final name = resolver.links[marker.linkId]?.label ?? '';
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
      ports[d.id] = _placePorts(resolver, d, occupied, paper, pinned: pinned);
    }
    for (final placement in placements) {
      markerLabels[placement.marker.id] = placement.place(occupied, paper);
    }
    for (final d in devices.values) {
      if (!captionLines.containsKey(d.id)) placeCaption(d);
    }
    // Terminal numbers fit beside the actual pins inside the grid pitch.
    for (final d in devices.values.where(
      (d) => d.symbol is TerminalSymbolSpec,
    )) {
      final body = bodies[d.id]!.single;
      occupied.remove(body);
      final circle = Rect.fromCircle(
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
    terminals.addAll(_layoutTerminals(resolver, sheet, occupied));
    if (automaticImages.isNotEmpty) {
      for (final drawing in sheet.visibleGraphics()) {
        final visual = DrawingVisual(drawing);
        for (final area in visual.inkAreas) {
          occupied.insert(area, area);
        }
        visual.dispose();
      }
      automaticImages.forEach(placeImage);
    }
    for (final d in devices.values) {
      final layout = properties.book.layoutFor(d);
      if (layout != null &&
          layout.entries.any(
            (e) =>
                e.visible && sheet.drawingLayer(e.layerId)?.printable == false,
          )) {
        overlay(d);
      }
    }
    for (final entry in contactImages.entries) {
      references[entry.key]!.addAll(entry.value.references);
    }
    for (final id in [...devices.keys, ...markers.keys]) {
      for (final label in editableLabels(id)) {
        labels.insert(label, label.bounds);
      }
    }
  }
}

Offset _placeText(
  SpatialIndex<Rect> occupied,
  Rect paper,
  Rect preferred,
  Rect alternate, {
  bool keepInside = false,
}) {
  bool fits(Rect r) =>
      r.left >= paper.left &&
      r.right <= paper.right &&
      r.top >= paper.top &&
      r.bottom <= paper.bottom;

  Rect start(Rect r) {
    if (!keepInside || fits(r)) return r;
    return r.translate(
      math.max(paper.left - r.left, math.min(0, paper.right - r.right)),
      math.max(paper.top - r.top, math.min(0, paper.bottom - r.bottom)),
    );
  }

  Rect place(Rect area, Rect other) {
    final hits = occupied.query(area.inflate(1));
    if (hits.isEmpty) return area;
    if (fits(other) && occupied.query(other.inflate(1)).isEmpty) {
      return other;
    }
    Rect clear(bool up) {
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
  occupied.insert(result, result);
  return result.topLeft - preferred.topLeft;
}

SchematicLayout? _deviceLayout(ProjectResolver resolver, Device device) {
  final main = resolver.mainOccurrence(device.componentId);
  if (main == null) return null;
  final sheet =
      identical(main.device, device)
          ? main.sheet
          : resolver
              .otherOccurrences(main.device)
              .where((o) => identical(o.device, device))
              .firstOrNull
              ?.sheet;
  return sheet == null ? null : SchematicLayout(resolver, sheet);
}

Iterable<String> _wrapProperty(String text, int width) sync* {
  for (final line in text.split(RegExp(r'\r\n?|\n'))) {
    if (width == 0 || line.length <= width) {
      yield line;
    } else {
      final chars = line.characters.toList();
      for (var i = 0; i < chars.length; i += width) {
        yield chars.getRange(i, math.min(i + width, chars.length)).join();
      }
    }
  }
}

class _CaptionMetrics {
  final _sizes = <(String, bool, double), ({Size size, double ascent})>{};

  SchematicTextLine line(
    String text,
    double x,
    double baseline, {
    bool bold = false,
    double scale = 1,
  }) {
    final size = (bold ? 12.0 : 9.0) * scale;
    final metrics = _sizes.putIfAbsent((text, bold, size), () {
      final painter = reportTextPainter(text, size, bold: bold);
      final result = (
        size: painter.size,
        ascent: painter.computeDistanceToActualBaseline(
          TextBaseline.alphabetic,
        ),
      );
      painter.dispose();
      return result;
    });
    return (
      text: text,
      bounds: Offset(x, baseline - metrics.ascent) & metrics.size,
      baseline: baseline,
      size: size,
      bold: bold,
    );
  }
}

typedef SchematicTextLine =
    ({String text, Rect bounds, double baseline, double size, bool bold});

Map<String, List<SchematicTextLine>> layoutTerminalLabels(
  ProjectResolver resolver,
  Sheet sheet,
) {
  return SchematicLayout(resolver, sheet).terminals;
}

Map<String, List<SchematicTextLine>> _layoutTerminals(
  ProjectResolver resolver,
  Sheet sheet,
  SpatialIndex<Rect> occupied,
) {
  final rows = <(bool, double), List<Device>>{};
  for (final device in sheet.devices) {
    if (device.symbol case TerminalSymbolSpec(:final sides)) {
      final vertical = sides.every((side) {
        final world = device.transform.side(side);
        return world == PortSide.left || world == PortSide.right;
      });
      final line = vertical ? device.position.x : device.position.y;
      (rows[(vertical, line)] ??= []).add(device);
    }
  }
  if (rows.isEmpty) return const {};
  final result = <String, List<SchematicTextLine>>{};
  for (final entry in rows.entries) {
    final vertical = entry.key.$1;
    double along(Device d) => vertical ? d.position.y : d.position.x;
    final row = entry.value..sort((a, b) => along(a).compareTo(along(b)));
    String? lastStrip;
    var lastPosition = double.negativeInfinity;
    for (final device in row) {
      final component = resolver.components[device.componentId];
      if (component == null) continue;
      final terminal = component.terminal!;
      final spec = device.symbol as TerminalSymbolSpec;
      // Separate runs need their own designation, even on the same sheet.
      final first =
          terminal.stripId != lastStrip ||
          along(device) - lastPosition >
              4 * TerminalSymbolGeometry.defaultPortDistance;
      lastPosition = along(device);
      lastStrip = terminal.stripId;
      result[device.id] = [
        if ((first || device.labels.caption != null) && !spec.hideStripLabel)
          _placeTerminalLabel(
            occupied,
            device.position,
            resolver.terminalStripLabel(component),
            designation: true,
            vertical: vertical,
            manual:
                device.labels.caption == null
                    ? null
                    : _center(device.transform, device.labels.caption!),
          ),
        _placeTerminalLabel(
          occupied,
          device.position,
          resolver.terminalKey(component, device.functionId),
          manual:
              device.labels.number == null
                  ? null
                  : _center(device.transform, device.labels.number!),
        ),
      ];
    }
  }
  return result;
}

SchematicTextLine _placeTerminalLabel(
  SpatialIndex<Rect> occupied,
  Vec2 center,
  String text, {
  bool designation = false,
  bool vertical = false,
  Offset? manual,
}) {
  final size = designation ? 11.0 : 9.0;
  final painter = reportTextPainter(text, size, bold: designation);
  final right = Offset(center.x + 4, center.y - 2 - painter.height);
  var bounds = right & painter.size;
  if (designation) {
    final left = Offset(center.x - 7 - painter.width, right.dy) & painter.size;
    bounds =
        !vertical && occupied.query(left).isEmpty
            ? left
            : bounds.translate(0, vertical ? -13 : -14);
  }
  if (manual != null) bounds = bounds.shift(manual - bounds.center);
  var conflicts = manual == null ? occupied.query(bounds) : <Rect>{};
  if (!designation && conflicts.isNotEmpty) {
    final below = Offset(right.dx, center.y + 2) & painter.size;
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
  final baseline =
      bounds.top +
      painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  painter.dispose();
  return (
    text: text,
    bounds: bounds,
    baseline: baseline,
    size: size,
    bold: designation,
  );
}

double captionX(Rect body, List<PortAnnotation> ports) => ports.fold<double>(
  body.right + 16,
  (x, p) => p.manual ? x : math.max(x, p.bounds.right + 12),
);

List<String> deviceCaptionDetails(
  Device device,
  Component component,
  Article? article,
  String language,
) {
  final subtitle = [
    if (device.mode == OccurrenceMode.reference)
      translations(language).reference,
    if (deviceSubtitle(device, component, article, language) case final text?)
      text,
  ].join(' · ');
  return [
    ...wrapSchematicText(subtitle, 42),
    ...wrapSchematicText(component.description, 42),
  ];
}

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
  final Rect bounds;
  final double baseline;
}

ContinuationCrossReference? layoutContinuationCrossReference(
  EcadProject project,
  Sheet sheet,
  ContinuationMarker marker, {
  ContinuationIndex? index,
}) {
  if ((index ?? ContinuationIndex(project))
      .targets(sheetId: sheet.id, markerId: marker.id)
      .isEmpty) {
    return null;
  }
  return SchematicLayout(ProjectResolver(project), sheet).markerLabels[marker
      .id];
}

List<DeviceCrossReference> layoutDeviceCrossReferences(
  ProjectResolver resolver,
  Device device,
) {
  return _deviceLayout(resolver, device)?.references[device.id] ?? const [];
}

List<DeviceCrossReference> _references(
  ProjectResolver resolver,
  Device device,
  double captionLeft,
  double? captionBottom,
) {
  final targets = resolver.otherOccurrences(device);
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
      terminal == null
          ? (captionBottom ?? device.position.y) + 3
          : terminal.numberOrigin.y + 14;
  final language = resolver.project.documentLanguage;
  final result = <DeviceCrossReference>[];
  for (final target in targets) {
    final text = resolver.referenceText(target);
    final prefix =
        terminal == null && result.isEmpty
            ? translations(language).seePrefix
            : '';
    for (final line in wrapSchematicText('$prefix$text', 42)) {
      final painter = reportTextPainter(line, 8.5);
      final rect = Rect.fromLTWH(x, y, painter.width, painter.height);
      final baseline = y + painter.computeLineMetrics().first.baseline;
      painter.dispose();
      y = rect.bottom + 3;
      result.add(DeviceCrossReference(device.id, target, line, rect, baseline));
    }
  }
  return List.unmodifiable(result);
}

List<PortAnnotation> layoutPortAnnotations(
  ProjectResolver resolver,
  Device device,
) {
  return _deviceLayout(resolver, device)?.ports[device.id] ??
      _placePorts(resolver, device, SpatialIndex<Rect>(), Rect.largest);
}

List<PortAnnotation> _placePorts(
  ProjectResolver resolver,
  Device device,
  SpatialIndex<Rect> occupied,
  Rect paper, {
  bool manualOnly = false,
  Map<TerminalRef, PortAnnotation> pinned = const {},
}) {
  final result = <PortAnnotation>[];
  for (final (:port, text: label, :options) in resolver.pinLabels(device)) {
    if (manualOnly && options.anchor == null) continue;
    if (pinned[port.ref] case final fixed?) {
      result.add(fixed);
      continue;
    }
    final painter = reportTextPainter(label, 9)..layout(maxWidth: 180);
    final metrics = painter.computeLineMetrics();
    final lines = [
      for (final line in metrics)
        painter.getLineBoundary(
          painter.getPositionForOffset(
            Offset(0, line.baseline - line.ascent / 2),
          ),
        ),
    ];
    final wrapped = lines
        .map((line) => label.substring(line.start, line.end).trim())
        .join('\n');
    final width = painter.width;
    final height = painter.height + 2;
    painter.dispose();
    final p = port.geometry.point;
    final n = port.geometry.direction;
    final rect = Rect.fromLTWH(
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
    late final Rect bounds;
    if (anchor != null) {
      bounds = rect.shift(_center(device.transform, anchor) - rect.center);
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
        [for (final line in metrics) bounds.top + 1 + line.baseline],
        [
          for (final line in metrics)
            Rect.fromLTWH(
              bounds.left + line.left,
              bounds.top + 1 + line.baseline - line.ascent,
              line.width,
              line.height,
            ),
        ],
        manual: anchor != null,
      ),
    );
  }
  return List.unmodifiable(result);
}

String schematicKindName(DeviceKind kind) => definitionFor(kind).label;

List<String> wrapSchematicText(String text, int width) {
  if (width < 1) throw RangeError.range(width, 1, null, 'width');
  if (text.isEmpty) return const [];
  final lines = <String>[];
  var line = '';
  var used = 0;
  for (final word in nfc(text).split(RegExp(r'\s+'))) {
    if (word.isEmpty) continue;
    final length = word.characters.length;
    if (used > 0 && used + length + 1 > width) {
      lines.add(line);
      line = '';
      used = 0;
    }
    if (length > width) {
      final chars = word.characters.toList();
      var start = 0;
      while (length - start > width) {
        lines.add(chars.getRange(start, start + width).join());
        start += width;
      }
      line = chars.skip(start).join();
      used = length - start;
    } else {
      used += length + (used == 0 ? 0 : 1);
      line = line.isEmpty ? word : '$line $word';
    }
  }
  if (line.isNotEmpty) lines.add(line);
  return lines;
}
