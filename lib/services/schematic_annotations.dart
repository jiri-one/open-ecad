// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import '../editor/spatial_index.dart';
import 'export_fonts.dart';
import 'report_layout.dart';

class PortAnnotation {
  const PortAnnotation(this.port, this.text, this.bounds, this.baselines);
  final ResolvedPort port;
  final String text;
  final Rect bounds;
  final List<double> baselines;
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

Iterable<Rect> strokeAreas(List<Vec2> path) sync* {
  for (var i = 1; i < path.length; i++) {
    final a = path[i - 1], b = path[i];
    yield Rect.fromPoints(Offset(a.x, a.y), Offset(b.x, b.y)).inflate(1);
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
  final captionAreas = <String, Rect>{};
  final references = <String, List<DeviceCrossReference>>{};
  final markerLabels = <String, ContinuationCrossReference>{};
  final markerOffsets = <String, Offset>{};
  final terminals = <String, List<TerminalLabel>>{};

  Iterable<Rect> texts(String id) sync* {
    for (final port in ports[id] ?? const <PortAnnotation>[]) {
      yield port.bounds;
    }
    if (captionAreas[id] case final area?) yield area;
    for (final label in terminals[id] ?? const <TerminalLabel>[]) {
      yield label.bounds;
    }
  }

  SchematicLayout._(ProjectResolver resolver, Sheet sheet) {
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
      bodies[corner.id] = strokeAreas(corner.path).toList();
    }
    for (final area in bodies.values.expand((areas) => areas)) {
      occupied.insert(area, area);
    }
    for (final wire in resolver.wires(sheet)) {
      final path = resolver.wirePath(sheet, wire);
      routes[wire] = path;
      for (final area in strokeAreas(path)) {
        occupied.insert(area, area);
      }
    }
    final paper =
        identical(resolver.sheets[sheet.id], sheet)
            ? schematicContent(resolver.project, sheet)
            : Rect.largest;
    for (final device in devices.values) {
      ports[device.id] = _placePorts(resolver, device, occupied, paper);
    }
    final index = ContinuationIndex(resolver.project);
    for (final marker in markers.values) {
      final pages =
          index
              .occurrences(marker.linkId)
              .where((t) => t.marker.id != marker.id)
              .map((t) => fullPageDesignation(t.sheet))
              .toSet()
              .toList()
            ..sort(naturalCompare);
      final name =
          resolver.project.continuationLinkById(marker.linkId)?.label ?? '';
      final text =
          '$name → ${pages.isEmpty ? translations(language).noTargetLabel : pages.join(', ')}';
      final bounds = _textBounds(
        text,
        marker.position.x + 14,
        marker.position.y - 10,
        10,
      );
      final area = _markerArea(marker, name, pages, bounds, language);
      final body = bodies[marker.id]!.single;
      final start = Offset(math.max(0, body.right + 2 - area.left), 0);
      final offset =
          start +
          _placeText(
            occupied,
            paper,
            area.shift(start),
            area.translate(body.left - 8 - area.right, 0),
          );
      markerOffsets[marker.id] = offset;
      markerLabels[marker.id] = ContinuationCrossReference(
        marker.id,
        text,
        bounds.shift(offset),
      );
      captionAreas[marker.id] = area.shift(offset);
    }
    final measure = SchematicCaptions();
    for (final d in devices.values) {
      final body = bodies[d.id]!.single;
      final labels = ports[d.id]!;
      final component = resolver.components[d.componentId];
      final terminal = d.symbol is TerminalSymbolSpec;
      final refs = _references(resolver, d, labels);
      if (terminal && refs.isEmpty) continue;
      final caption = measure.bounds(
        body,
        d.kind,
        component?.description ?? '',
        component == null ? '' : resolver.fullDesignation(component),
        labels,
        language,
      );
      final area = [
        if (!terminal) ...[
          caption,
          if (component != null)
            ..._exportCaptionBounds(resolver, d, body, labels),
        ],
        for (final r in refs) r.bounds,
      ].reduce((a, b) => a.expandToInclude(b));
      final left = labels.fold(
        body.left - 16,
        (x, l) => math.min(x, l.bounds.left - 12),
      );
      final offset = _placeText(
        occupied,
        paper,
        area,
        area.translate(left - area.right, 0),
      );
      if (!terminal) captions[d.id] = caption.shift(offset);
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
  }
}

Offset _placeText(
  SpatialIndex<Rect> occupied,
  Rect paper,
  Rect area,
  Rect other,
) {
  Rect place() {
    bool fits(Rect r) =>
        r.left >= paper.left &&
        r.right <= paper.right &&
        r.top >= paper.top &&
        r.bottom <= paper.bottom;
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

  final result = place();
  occupied.insert(result, result);
  return result.topLeft - area.topLeft;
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

  Rect bounds(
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
    return (start & name).expandToInclude((start + detailOffset) & detail);
  }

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
        final world = TerminalSymbolGeometry.rotateSide(
          side,
          device.rotation ~/ 90,
        );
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
        if (first && !spec.hideStripLabel)
          _placeTerminalLabel(
            occupied,
            device.position,
            resolver.terminalStripLabel(component),
            designation: true,
            vertical: vertical,
          ),
        _placeTerminalLabel(occupied, device.position, terminal.number),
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
  var conflicts = occupied.query(bounds);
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
  (x, p) => math.max(x, p.bounds.right + 12),
);

List<String> exportCaptionLines(
  Device device,
  Component component,
  Article? article,
  String language,
) {
  final function = component.electrical?.functionById(device.functionId);
  final subtitle = [
    if (device.mode == OccurrenceMode.reference)
      translations(language).reference,
    if (article?.specification.isNotEmpty ?? false)
      article!.specification
    else if (function != null)
      function.nameFor(language)
    else if (device.kind != null)
      definitionFor(device.kind!).labelFor(language),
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

Rect _markerArea(
  ContinuationMarker marker,
  String label,
  List<String> pages,
  Rect bounds,
  String language,
) {
  var area = bounds.inflate(2);
  final lines = wrapSchematicText(
    '$label -> ${pages.isEmpty ? translations(language).noCounterpart : pages.join(', ')}'
        .replaceAll(RegExp(r'\s+'), ' '),
    48,
  );
  for (final (i, line) in lines.indexed) {
    area = area.expandToInclude(
      _textBounds(
        line,
        marker.position.x + 8,
        marker.position.y - 12 + (i + 1 - lines.length) * 13,
        9,
        baseline: true,
      ),
    );
  }
  return area;
}

class DeviceCrossReference {
  const DeviceCrossReference(
    this.sourceId,
    this.target,
    this.text,
    this.bounds,
    this.baseline,
  );
  final String sourceId;
  final DeviceOccurrence target;
  final String text;
  final Rect bounds;
  final double baseline;
}

class ContinuationCrossReference {
  const ContinuationCrossReference(this.markerId, this.text, this.bounds);
  final String markerId, text;
  final Rect bounds;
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
    final point = target.device.position;
    final text =
        '${fullPageDesignation(target.sheet)}${resolver.isMainFunction(target.device) ? translations(language).mainFunctionSuffix : ''} · ${localDecimal(point.x.toStringAsFixed(1), language)}/${localDecimal(point.y.toStringAsFixed(1), language)}';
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
  Rect paper,
) {
  if (device.symbol is TerminalSymbolSpec) return const [];
  final result = <PortAnnotation>[];
  for (final port in resolver.ports(device)) {
    final label = [
      port.label,
      port.signal,
    ].where((s) => s.isNotEmpty).join(' · ');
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
    final offset = _placeText(occupied, paper, rect, other);
    final bounds = rect.shift(offset);
    result.add(
      PortAnnotation(port, wrapped, bounds, [
        for (final line in metrics) bounds.top + 1 + line.baseline,
      ]),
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
