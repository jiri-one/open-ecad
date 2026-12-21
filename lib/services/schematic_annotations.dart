// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/painting.dart';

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

  final _fonts = ExportFonts.loaded;
  final bodies = <String, List<Rect>>{};
  final routes = <Wire, List<Vec2>>{};
  final ports = <String, List<PortAnnotation>>{};
  final captions = <String, Rect>{};
  final exportCaptionOrigins = <String, Offset>{};
  final captionAreas = <String, Rect>{};
  final captionLines = <String, List<(Rect, double)>>{};
  final references = <String, List<DeviceCrossReference>>{};
  final contactImages = <String, ContactImageLayout>{};
  final markerLabels = <String, ContinuationCrossReference>{};
  final terminals = <String, List<TerminalLabel>>{};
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
    for (final l in terminals[id] ?? const <TerminalLabel>[]) {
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
    for (final label in terminals[id] ?? const <TerminalLabel>[]) {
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
    final measure = SchematicCaptions();
    void placeCaption(Device d) {
      final body = bodies[d.id]!.single;
      final labels = ports[d.id] ?? const <PortAnnotation>[];
      final component = resolver.components[d.componentId];
      final terminal = d.symbol is TerminalSymbolSpec;
      final refs = _references(resolver, d, labels);
      if (terminal && refs.isEmpty) return;
      final lines = measure.lines(
        body,
        d.kind,
        component?.description ?? '',
        component == null ? '' : resolver.fullDesignation(component),
        labels,
        language,
      );
      final caption = lines.reduce((a, b) => a.expandToInclude(b));
      final output =
          !terminal && component != null
              ? _exportCaptionBounds(resolver, d, body, labels).toList()
              : const <Rect>[];
      // Export wraps a different set of lines around the same manual center.
      final exportShift =
          d.labels.caption == null || output.isEmpty
              ? Offset.zero
              : caption.center -
                  output.reduce((a, b) => a.expandToInclude(b)).center;
      final ink = <(Rect, double)>[
        if (!terminal) ...[
          (lines.first, 11),
          (lines.last, 8.5),
          for (final (i, r) in output.indexed)
            (r.shift(exportShift), i == 0 ? 12.0 : 9.0),
        ],
        for (final r in refs) (r.bounds, 8.5),
      ];
      final area = ink.map((l) => l.$1).reduce((a, b) => a.expandToInclude(b));
      final left = labels.fold(
        body.left - 16,
        (x, l) => math.min(x, l.bounds.left - 12),
      );
      final anchor = d.labels.caption;
      final offset =
          anchor == null || terminal
              ? _placeText(
                occupied,
                paper,
                area,
                area.translate(left - area.right, 0),
                keepInside: refs.isNotEmpty,
              )
              : _center(d.transform, anchor) - caption.center;
      if (anchor != null && !terminal) {
        occupied.insert(area.shift(offset), area.shift(offset));
      }
      if (!terminal) {
        captions[d.id] = caption.shift(offset);
        exportCaptionOrigins[d.id] =
            Offset(caption.left, d.position.y) + offset + exportShift;
      }
      captionLines[d.id] = [
        for (final (line, size) in ink) (line.shift(offset), size),
      ];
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
            component.terminal!.number,
            manual: _center(d.transform, d.labels.number!),
          );
        }
      } else if (d.labels.caption != null) {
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
      if (!captions.containsKey(d.id)) placeCaption(d);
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

class SchematicCaptions {
  final _sizes = <(String, bool), Size>{};

  Size _measure(String text, bool bold) => _sizes.putIfAbsent((text, bold), () {
    final painter = reportTextPainter(text, bold ? 11 : 8.5, bold: bold);
    final size = painter.size;
    painter.dispose();
    return size;
  });

  static Offset origin(Rect body, [List<PortAnnotation> ports = const []]) =>
      Offset(captionX(body, ports), body.center.dy - 17);
  static const detailOffset = Offset(0, 18);

  static String subtitle(
    DeviceKind? kind,
    String description, [
    String? language,
  ]) {
    if (description.isNotEmpty) return description;
    final locale = language ?? Languages.current;
    return kind == null
        ? translations(locale).genericBlock
        : definitionFor(kind).labelFor(locale);
  }

  List<Rect> lines(
    Rect body,
    DeviceKind? kind,
    String description,
    String label, [
    List<PortAnnotation> ports = const [],
    String? language,
  ]) {
    final start = origin(body, ports);
    final name = _measure(label, true);
    final detail = _measure(subtitle(kind, description, language), false);
    return [start & name, (start + detailOffset) & detail];
  }

  Rect bounds(
    Rect body,
    DeviceKind? kind,
    String description,
    String label, [
    List<PortAnnotation> ports = const [],
    String? language,
  ]) => lines(
    body,
    kind,
    description,
    label,
    ports,
    language,
  ).reduce((a, b) => a.expandToInclude(b));

  Rect forDevice(
    Rect body,
    Device device,
    ProjectResolver? resolver,
    List<PortAnnotation> ports,
  ) {
    if (resolver != null) {
      final placed = _deviceLayout(resolver, device)?.captions[device.id];
      if (placed != null) return placed;
    }
    final component = resolver?.components[device.componentId];
    return bounds(
      body,
      device.kind,
      component?.description ?? '',
      component == null ? '' : resolver!.fullDesignation(component),
      ports,
      resolver?.project.documentLanguage,
    );
  }
}

typedef TerminalLabel =
    ({String text, Rect bounds, double baseline, double size, bool bold});

Map<String, List<TerminalLabel>> layoutTerminalLabels(
  ProjectResolver resolver,
  Sheet sheet,
) {
  return SchematicLayout(resolver, sheet).terminals;
}

Map<String, List<TerminalLabel>> _layoutTerminals(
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
  final result = <String, List<TerminalLabel>>{};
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
          terminal.number,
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

TerminalLabel _placeTerminalLabel(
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

List<String> exportCaptionLines(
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

Rect _textBounds(
  String text,
  double x,
  double y,
  double size, {
  bool bold = false,
  bool baseline = false,
}) {
  final painter = reportTextPainter(text, size, bold: bold);
  final top =
      baseline
          ? y - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic)
          : y;
  final bounds = Rect.fromLTWH(x, top, painter.width, painter.height);
  painter.dispose();
  return bounds;
}

Iterable<Rect> _exportCaptionBounds(
  ProjectResolver resolver,
  Device device,
  Rect body,
  List<PortAnnotation> ports,
) sync* {
  final component = resolver.components[device.componentId]!;
  final designation = resolver.fullDesignation(component);
  final x = captionX(body, ports);
  yield _textBounds(
    designation,
    x,
    device.position.y - 5,
    12,
    bold: true,
    baseline: true,
  );
  final lines = exportCaptionLines(
    device,
    component,
    resolver.articles[component.articleId],
    resolver.project.documentLanguage,
  );
  for (final (i, line) in lines.indexed) {
    yield _textBounds(
      line,
      x,
      device.position.y + 11 + i * 13,
      9,
      baseline: true,
    );
  }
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
  List<PortAnnotation> ports,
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
  final x =
      terminal?.designationOrigin.x ?? captionX(symbolBounds(device), ports);
  final component = resolver.components[device.componentId]!;
  var y =
      terminal == null
          ? device.position.y +
              2 +
              13 *
                  math.max(
                    1,
                    exportCaptionLines(
                      device,
                      component,
                      resolver.articles[component.articleId],
                      resolver.project.documentLanguage,
                    ).length,
                  )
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
  if (text.isEmpty) return const [];
  final lines = <String>[];
  var line = '';
  for (final word in text.split(RegExp(r'\s+'))) {
    if (line.length + word.length + 1 > width && line.isNotEmpty) {
      lines.add(line);
      line = '';
    }
    if (word.length > width) {
      if (line.isNotEmpty) {
        lines.add(line);
        line = '';
      }
      for (var start = 0; start < word.length; start += width) {
        final end = math.min(start + width, word.length);
        lines.add(word.substring(start, end));
      }
    } else {
      line = line.isEmpty ? word : '$line $word';
    }
  }
  if (line.isNotEmpty) lines.add(line);
  return lines;
}
