// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/print_layout.dart'
    as layout
    show SchematicTextLine, placeWireNumber;
import 'package:ecad_core/print_layout.dart' show printedPinLines;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/painting.dart';

import '../editor/spatial_index.dart';
import 'export_fonts.dart';
import 'print_obstacles.dart';
import 'report_layout.dart';
import 'wire_strokes.dart';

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

enum LabelPart {
  caption,
  pin,
  number,
  name,
  reference,
  contactImage,
  wireNumber,
  cable,
}

class SchematicLabel {
  const SchematicLabel(
    this.owner,
    this.part,
    this.bounds, {
    this.portId,
    this.wireOrigin,
    this.manual = false,
  });
  final Vec2? wireOrigin;
  final bool manual;
  final String owner;
  final LabelPart part;
  final Rect bounds;
  final String? portId;

  bool hasAnchor(Sheet sheet) {
    final device = sheet.deviceById(owner);
    return switch (part) {
      LabelPart.cable => sheet
          .graphicById(owner)!
          .cableAnchors
          .containsKey(portId),
      LabelPart.wireNumber => manual,
      LabelPart.caption => device!.labels.caption != null,
      LabelPart.number => device!.labels.number != null,
      LabelPart.contactImage => device!.labels.imageAnchor != null,
      LabelPart.pin => device!.labels.pins[portId]?.anchor != null,
      LabelPart.name => sheet.continuationById(owner)!.nameAnchor != null,
      LabelPart.reference =>
        sheet.continuationById(owner)!.referenceAnchor != null,
    };
  }

  EcadCommand move(Sheet sheet, Offset? center) {
    Vec2? local(SymbolTransform transform) =>
        center == null ? null : transform.toLocal(Vec2(center.dx, center.dy));
    if (part == LabelPart.cable) {
      final line = sheet.graphicById(owner)!;
      final anchors = {...line.cableAnchors}..remove(portId);
      if (center != null) {
        anchors[portId!] = (Vec2(center.dx, center.dy) - wireOrigin!).rotated(
          -line.rotation,
        );
      }
      return UpdateGraphic(sheet.id, line.copyWith(cableAnchors: anchors));
    }
    if (part == LabelPart.wireNumber) {
      return MoveWireNumber(
        owner,
        center == null ? null : Vec2(center.dx, center.dy) - wireOrigin!,
      );
    }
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
          labels: labels.positionImage(labels.contactImage, anchor),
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
  return _content(sheet, frame);
}

Rect _content(Sheet sheet, FrameGeometry frame) {
  final area = frameContentUnits(sheet, frame);
  return Rect.fromLTWH(area.x, area.y, area.width, area.height);
}

Iterable<Rect> strokeAreas(List<Vec2> path, {double radius = 1}) sync* {
  for (var i = 1; i < path.length; i++) {
    final a = path[i - 1], b = path[i];
    yield Rect.fromPoints(Offset(a.x, a.y), Offset(b.x, b.y)).inflate(radius);
  }
}

List<SchematicTextLine> _lines(List<layout.SchematicTextLine> lines) => [
  for (final line in lines)
    (
      text: line.text,
      field: line.field,
      captionNumber: line.captionNumber,
      bounds: line.bounds.toRect(),
      baseline: line.baseline,
      size: line.size,
      bold: line.bold,
    ),
];

class SchematicLayout {
  static final _cache = Expando<Map<(String, bool), SchematicLayout>>();

  static void reuseForProperties(
    EcadProject before,
    EcadProject after,
    List<EcadCommand> commands,
  ) {
    final old = _cache[before];
    if (identical(before, after) || old == null) return;
    final changes = CaptionChanges(before, after, commands);
    final next = _cache[after] ??= {};
    for (final (i, page) in before.pages.indexed) {
      if (!identical(page, after.pages[i])) continue;
      for (final screen in [false, true]) {
        final key = (page.id, screen);
        final prior = old[key];
        if (prior != null && changes.onUnchangedSheet(page).isEmpty) {
          next[key] = prior;
        }
      }
    }
  }

  factory SchematicLayout(
    ProjectResolver resolver,
    Sheet sheet, {
    double minimumWidthMm = 0,
    bool printing = false,
  }) {
    return prepare(
      resolver,
      sheet,
      minimumWidthMm: minimumWidthMm,
      printing: printing,
    ).last!;
  }

  static Iterable<SchematicLayout?> prepare(
    ProjectResolver resolver,
    Sheet sheet, {
    double minimumWidthMm = 0,
    bool printing = false,
  }) sync* {
    yield* resolver.prepareSheetIndex().map((_) => null);
    final screen =
        !printing &&
        resolver.project.wireNumbers?.visible == true &&
        sheet.drawingLayers.any((layer) => layer.visible && !layer.printable);
    final key = (sheet.id, screen);
    final layouts =
        minimumWidthMm == 0 && identical(resolver.sheets[sheet.id], sheet)
            ? (_cache[resolver.project] ??= {})
            : null;
    final cached = layouts?[key];
    if (cached != null && cached._fonts == ExportFonts.loaded) {
      yield cached;
      return;
    }
    final result = SchematicLayout._empty();
    for (final _ in result._build(
      resolver,
      sheet,
      minimumWidthMm: minimumWidthMm,
      screen: screen,
    )) {
      yield null;
      // The editor may have finished the same sheet between two slices.
      if (layouts?[key] != cached || result._fonts != ExportFonts.loaded) {
        yield* prepare(
          resolver,
          sheet,
          minimumWidthMm: minimumWidthMm,
          printing: printing,
        );
        return;
      }
    }
    layouts?[key] = result;
    yield result;
  }

  final _fonts = ExportFonts.loaded;
  final warnings = <Diagnostic>[];
  final symbolGraphics = <String, List<SymbolPrimitive>>{};
  final bodies = <String, List<Rect>>{};
  final routes = <Wire, List<Vec2>>{};
  final ports = <String, List<PortAnnotation>>{};
  final captions = <String, Rect>{};
  final captionAreas = <String, Rect>{};
  final addressLines = <String, List<SchematicTextLine>>{};
  final captionLines = <String, List<SchematicTextLine>>{};
  final captionWarnings = <CoreText>[];
  final _printCounts = <String, int>{};
  Iterable<SchematicTextLine> printableLines(String id) {
    final lines = captionLines[id] ?? const <SchematicTextLine>[];
    return lines.take(_printCounts[id] ?? lines.length);
  }

  final wireNumbers = <String, SchematicTextLine>{};
  final unplacedWireNumbers = <String>{};
  final references = <String, List<DeviceCrossReference>>{};
  final contactImages = <String, ContactImageLayout>{};
  final markerLabels = <String, ContinuationCrossReference>{};
  final terminals = <String, List<SchematicTextLine>>{};
  final labels = SpatialIndex<SchematicLabel>();
  final cableLabels = <(String, String), SchematicTextLine>{};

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
    if (terminals[id] case final lines?) {
      final areas = <LabelPart, Rect>{};
      for (final line in lines) {
        final part = line.bold ? LabelPart.caption : LabelPart.number;
        areas[part] = areas[part]?.expandToInclude(line.bounds) ?? line.bounds;
      }
      for (final entry in areas.entries) {
        yield SchematicLabel(id, entry.key, entry.value);
      }
    }
    if (markerLabels[id] case final label?) {
      if (!label.nameBounds.isEmpty) {
        yield SchematicLabel(id, LabelPart.name, label.nameBounds);
      }
      if (!label.referenceBounds.isEmpty) {
        yield SchematicLabel(id, LabelPart.reference, label.referenceBounds);
      }
    }
  }

  Iterable<Rect> texts(String id) sync* {
    if (markerLabels[id] case final label?) {
      if (!label.nameBounds.isEmpty) yield label.nameBounds;
      if (!label.referenceBounds.isEmpty) yield label.referenceBounds;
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
  SchematicLayout._empty();
  SchematicLayout._(
    ProjectResolver resolver,
    Sheet sheet, {
    bool symbolsOnly = false,
    double minimumWidthMm = 0,
    ContinuationPreview? preview,
  }) {
    for (final _ in _build(
      resolver,
      sheet,
      symbolsOnly: symbolsOnly,
      minimumWidthMm: minimumWidthMm,
      preview: preview,
    )) {}
  }

  Iterable<void> _build(
    ProjectResolver resolver,
    Sheet sheet, {
    bool screen = false,
    bool symbolsOnly = false,
    double minimumWidthMm = 0,
    ContinuationPreview? preview,
  }) sync* {
    final printed = PrintedDocument(resolver.project).sheet(sheet);
    final language = printed.language;
    if (!symbolsOnly &&
        preview == null &&
        (sheet.devices.isNotEmpty || sheet.continuations.isNotEmpty)) {
      yield* SymbolCatalog.prepare();
      yield* resolver.prepareDrawing();
      for (final marker in printed.markers.values) {
        yield* marker.prepareReferences();
      }
      for (final symbol in printed.symbols.values) {
        symbol.pins;
        yield null;
      }
    }
    final devices = {for (final d in sheet.devices) d.id: d};
    final markers = {for (final m in sheet.continuations) m.id: m};
    final corners = {for (final c in sheet.corners) c.id: c};
    final occupied = _LabelObstacles();
    final transform = SheetTransform(sheet);
    final minimumStroke = minimumWidthMm / transform.mmPerUnit;
    final radius = math.max(SymbolDefinition.strokeWidth, minimumStroke) / 2;
    final wireRadius = math.max(1.0, minimumStroke / 2);
    for (final d in devices.values) {
      yield null;
      final body = symbolBounds(d);
      bodies[d.id] = [body];
      occupied.reserve(body.inflate(radius), body: d.id);
      if (d.symbol is! TerminalSymbolSpec) {
        for (final port in geometryFor(d).ports) {
          final p = worldPortPosition(d, port.id);
          occupied.reserve(
            Rect.fromCircle(
              center: Offset(p.x, p.y),
              radius: 2.4 + math.max(1.0, minimumStroke) / 2,
            ),
          );
        }
      }
    }
    for (final marker in markers.values) {
      yield null;
      final body = continuationBounds(marker).expandToInclude(
        Rect.fromCircle(
          center: Offset(marker.position.x, marker.position.y),
          radius: 3,
        ),
      );
      bodies[marker.id] = [body];
      occupied.reserve(body.inflate(wireRadius));
    }
    for (final corner in corners.values) {
      yield null;
      final dot = corner.dotRadius(sheet.teeDot);
      bodies[corner.id] = [
        for (final path in corner.paths)
          ...strokeAreas(path, radius: wireRadius),
        if (dot > 0)
          Rect.fromCircle(
            center: Offset(corner.position.x, corner.position.y),
            radius: dot,
          ),
      ];
      for (final area in bodies[corner.id]!) {
        occupied.reserve(area);
      }
    }
    if (!symbolsOnly) {
      yield* AutoConnect.prepare(sheet);
      final routing = SheetRouting(sheet);
      final jumps = WireJumps.forSheet(sheet);
      for (final wire in resolver.wires(sheet)) {
        yield null;
        late WireRoute route;
        for (final step in routing.routeSteps(wire)) {
          if (step == null) {
            yield null;
          } else {
            route = step;
          }
        }
        routes[wire] = route.points;
        for (final path in jumps[wire.id] ?? [route.points]) {
          for (final area in strokeAreas(path, radius: wireRadius)) {
            occupied.reserve(area);
          }
        }
        if (route.conflict case final point?) {
          occupied.reserve(
            Rect.fromCircle(
              center: Offset(point.x, point.y),
              radius: 7 + wireRadius,
            ),
          );
        }
      }
    }
    final hasCable =
        !symbolsOnly &&
        sheet.graphics.any((g) => g.cableId != null && sheet.printsGraphic(g));
    final numbers = !symbolsOnly && printed.wireNumbers.isNotEmpty;
    if (devices.isEmpty && markers.isEmpty && !numbers && !hasCable) return;
    final page = preview?.sheet ?? sheet;
    final frame =
        preview != null || identical(resolver.sheets[sheet.id], sheet)
            ? layoutFrameGeometry(
              page.paperSizeMm,
              resolveSheetFrame(resolver.project, page),
            )
            : null;
    final paper = frame == null ? Rect.largest : _content(page, frame);
    for (final area in printObstacles(
      sheet,
      frame,
      language: language,
      minimumStroke: minimumStroke,
    )) {
      yield null;
      if (area.overlaps(paper)) occupied.reserve(area);
    }
    void omit(Device device, String code, CoreText text) {
      warnings.add(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          sheetId: sheet.id,
          componentId: device.componentId,
          deviceId: device.id,
          code: code,
          text: text,
        ),
      );
    }

    // Locks and block approvals use these exact rows, including omissions at the paper edge.
    if (devices.values.any(printed.fields.hasCustomCaption)) {
      final annotations = printed.annotations;
      captionWarnings.addAll(annotations.captionWarnings);
      for (final d in devices.values) {
        if (!printed.fields.hasCustomCaption(d)) continue;
        final id = d.id;
        yield null;
        final lines = _lines(annotations.captionLines[id] ?? const []);
        captionLines[id] = lines;
        for (final line in lines) {
          occupied.reserve(line.bounds);
        }
        if (annotations.overlays[id] case final extra?) {
          _printCounts[id] = lines.length;
          lines.addAll(_lines(extra));
        }
        if (annotations.captionAreas[id] case final area?) {
          captionAreas[id] = area.toRect();
        }
        final refs = references[id] = <DeviceCrossReference>[];
        for (final ref in annotations.references[id]!) {
          if (ref.contactImage) continue;
          final box = ref.bounds.toRect();
          refs.add(
            DeviceCrossReference(id, ref.target, ref.text, box, ref.baseline),
          );
          occupied.reserve(box);
        }
      }
    }

    final metrics = <(String, PrintedFieldKind), LabelLayout>{};
    Iterable<void> placeCaption(Device d) sync* {
      final body = bodies[d.id]!.single;
      final labels = ports[d.id] ?? const <PortAnnotation>[];
      final symbol = printed.symbols[d.id]!;
      final terminal = d.symbol is TerminalSymbolSpec;
      final x = captionX(body, labels);
      final lines = <SchematicTextLine>[];
      if (!terminal) {
        var baseline = d.position.y - 5;
        void add(String text, PrintedFieldKind field) {
          final bold = field == PrintedFieldKind.designation;
          final layout = metrics.putIfAbsent((
            text,
            field,
          ), () => LabelLayout(text, bold ? 12 : 9, bold: bold, field: field));
          lines.addAll(
            layout.at(Offset(x, baseline - layout.lines.first.baseline)),
          );
          baseline = lines.last.baseline + (bold ? 16 : 13);
        }

        add(symbol.designation, PrintedFieldKind.designation);
        for (final field in symbol.fields) {
          for (final text in field.lines) {
            add(text, field.kind);
          }
        }
      }
      final refs = _references(symbol, d, x, lines.lastOrNull?.bounds.bottom);
      if (terminal && refs.isEmpty) return;
      final caption =
          terminal
              ? Rect.zero
              : lines
                  .map((l) => l.bounds)
                  .reduce((a, b) => a.expandToInclude(b));
      final area = refs.fold<Rect>(
        terminal ? refs.first.bounds : caption,
        (rect, reference) => rect.expandToInclude(reference.bounds),
      );
      final left = labels.fold(
        body.left - 16,
        (x, l) => math.min(x, l.bounds.left - 12),
      );
      final anchor = d.labels.caption;
      Offset? offset;
      if (anchor != null && !terminal) {
        offset = _center(d.transform, anchor) - caption.center;
      } else {
        for (final step in _placeText(
          occupied,
          paper,
          area,
          area.translate(left - area.right, 0),
          rows: [...lines.map((l) => l.bounds), ...refs.map((r) => r.bounds)],
        )) {
          if (step == null) {
            yield null;
          } else {
            offset = step;
          }
        }
      }
      if (offset == null) {
        omit(d, 'schematic_caption_omitted', Msg.automaticCaptionOmitted);
        if (!terminal) captionLines[d.id] = const [];
        references[d.id] = [];
        return;
      }
      var refOffset = offset;
      var footprint = area.shift(offset);
      if (anchor != null && !terminal) {
        final fixed = caption.shift(offset);
        occupied.reserve(fixed);
        if (refs.isNotEmpty) {
          final rows = refs.map((r) => r.bounds.shift(offset!));
          final block = rows.reduce((a, b) => a.expandToInclude(b));
          if (rows.any(body.overlaps)) {
            // Pinning the caption must not pin its generated links across the symbol.
            for (final shift in _placeText(
              occupied,
              paper,
              block,
              block.translate(fixed.right - block.right, 0),
              rows: rows,
            )) {
              if (shift == null) {
                yield null;
              } else {
                refOffset += shift;
                footprint = fixed.expandToInclude(block.shift(shift));
              }
            }
          } else {
            occupied.reserve(block);
          }
        }
      }
      if (!terminal) {
        captions[d.id] = caption.shift(offset);
        captionLines[d.id] = [
          for (final line in lines)
            (
              text: line.text,
              field: line.field,
              captionNumber: line.captionNumber,
              bounds: line.bounds.shift(offset),
              baseline: line.baseline + offset.dy,
              size: line.size,
              bold: line.bold,
            ),
        ];
      }
      captionAreas[d.id] = footprint;
      references[d.id] = [
        for (final r in refs)
          DeviceCrossReference(
            d.id,
            r.target,
            r.text,
            r.bounds.shift(refOffset),
            r.baseline + refOffset.dy,
          ),
      ];
    }

    Iterable<void> placeImage(Device d) sync* {
      for (final image in _contactImage(
        printed.symbols[d.id]!,
        d,
        bodies[d.id]!.single,
        ports[d.id] ?? const [],
        captionAreas[d.id],
        paper,
        occupied,
        () => omit(
          d,
          'schematic_contact_image_omitted',
          Msg.automaticImageOmitted,
        ),
      )) {
        if (image == null) {
          yield null;
        } else {
          contactImages[d.id] = image;
        }
      }
    }

    // A later device's fixed text must also constrain earlier automatic labels.
    final pinned = <TerminalRef, PortAnnotation>{};
    final automaticImages = <Device>[];
    for (final d in devices.values) {
      yield null;
      if (printed.symbols[d.id]!.display.image case final settings?) {
        if (settings.anchor == null) {
          automaticImages.add(d);
        } else {
          yield* placeImage(d);
        }
      }
      if (d.symbol is TerminalSymbolSpec) {
        final terminal = printed.terminals[d.id];
        if (terminal == null) continue;
        if (terminal.designation != null && d.labels.caption != null) {
          yield* _placeTerminalLabel(
            occupied,
            d.position,
            terminal.designation!,
            designation: true,
            manual: _center(d.transform, d.labels.caption!),
          );
        }
        if (d.labels.number != null) {
          yield* _placeTerminalLabel(
            occupied,
            d.position,
            terminal.number,
            manual: _center(d.transform, d.labels.number!),
          );
        }
      } else if (d.labels.caption != null && !captionLines.containsKey(d.id)) {
        yield* placeCaption(d);
      }
      if (d.labels.pins.values.any((p) => p.anchor != null)) {
        for (final pin
            in _placePorts(
              printed.symbols[d.id]!.pins,
              d,
              occupied,
              paper,
              manualOnly: true,
            ).whereType<PortAnnotation>()) {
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
      yield null;
      _TextBlock references() {
        final entry = printed.markers[marker.id]!;
        return _TextBlock(
          preview == null
              ? entry.references
              : entry.preview(preview._links, current),
          marker.referenceAngle,
        );
      }

      final name = printed.markers[marker.id]!.name;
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
      yield null;
      final symbol = printed.symbols[d.id]!;
      final address = symbol.address?.text;
      if (address == null) continue;
      final shapes = orientSymbol(symbol.graphics, d.transform);
      final text = _fitPlcAddress(
        d,
        shapes,
        address,
        occupied,
        paper,
        math.max(radius, .50 / transform.mmPerUnit / 2),
      );
      if (text == null) {
        omit(
          d,
          'schematic_plc_address_omitted',
          Msg.automaticPlcAddressOmitted,
        );
      } else {
        addressLines[d.id] = symbolTextRows(d, text).toList();
      }
      symbolGraphics[d.id] = [
        for (final shape in shapes)
          if (shape is! SymbolText) shape else if (text != null) text,
      ];
    }
    for (final d in devices.values) {
      yield null;
      final placed = <PortAnnotation>[];
      for (final pin in _placePorts(
        printed.symbols[d.id]!.pins,
        d,
        occupied,
        paper,
        pinned: pinned,
        onOmitted:
            () =>
                omit(d, 'schematic_pin_label_omitted', Msg.automaticPinOmitted),
      )) {
        if (pin == null) {
          yield null;
        } else {
          placed.add(pin);
        }
      }
      ports[d.id] = List.unmodifiable(placed);
    }
    for (final placement in placements) {
      yield null;
      final id = placement.marker.id;
      for (final label in placement.place(occupied, paper, () {
        warnings.add(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            sheetId: sheet.id,
            markerId: id,
            code: 'schematic_continuation_label_omitted',
            text: Msg.automaticContinuationOmitted,
          ),
        );
      })) {
        if (label == null) {
          yield null;
        } else {
          markerLabels[id] = label;
        }
      }
    }
    for (final d in devices.values) {
      yield null;
      if (!captionLines.containsKey(d.id)) yield* placeCaption(d);
    }
    // Terminal numbers fit beside the actual pins inside the grid pitch.
    for (final d in devices.values.where(
      (d) => d.symbol is TerminalSymbolSpec,
    )) {
      yield null;
      final body = bodies[d.id]!.single;
      occupied.removeBody(body.inflate(radius), d.id);
      final circle = Rect.fromCircle(
        center: body.center,
        radius: TerminalSymbolGeometry.defaultRadius + radius,
      );
      occupied.reserve(circle);
      for (final port in geometryFor(d).ports) {
        final arm =
            strokeAreas([
              d.position,
              worldPortPosition(d, port.id),
            ], radius: wireRadius).single;
        occupied.reserve(arm);
      }
    }
    yield* _layoutTerminals(
      terminals,
      printed,
      occupied,
      paper,
      (d) => omit(
        d,
        'schematic_terminal_label_omitted',
        Msg.automaticTerminalOmitted,
      ),
    );
    for (final device in automaticImages) {
      yield null;
      yield* placeImage(device);
    }
    for (final entry in contactImages.entries) {
      yield null;
      references[entry.key]!.addAll(entry.value.references);
    }
    if (numbers) {
      if (screen) {
        for (final area in printObstacles(
          sheet,
          null,
          language: language,
          minimumStroke: minimumStroke,
          screenOnly: true,
        )) {
          yield null;
          if (area.overlaps(paper)) occupied.reserve(area);
        }
      }
      for (final item in printed.wireNumbers) {
        yield null;
        final placed = layout.placeWireNumber(
          item,
          printed.measurementKey,
          paper.toLayoutRect(),
          (area) => occupied.query(area.toRect()).map((r) => r.toLayoutRect()),
        );
        final line = _lines([placed.line]).single;
        if (placed.unplaced) {
          unplacedWireNumbers.add(item.id);
        } else {
          occupied.reserve(line.bounds);
        }
        wireNumbers[item.id] = line;
        labels.insert(
          SchematicLabel(
            item.id,
            LabelPart.wireNumber,
            line.bounds,
            wireOrigin: item.anchor.point,
            manual: item.offset != null,
          ),
          line.bounds,
        );
      }
    }
    if (hasCable) {
      yield* CableAssignments(resolver.project).prepare();
      yield* resolver.prepareAddresses();
      final annotations = printed.annotations;
      for (final entry in annotations.cableLabels.entries) {
        yield null;
        final (id, key) = entry.key;
        final line = _lines([entry.value]).single;
        cableLabels[entry.key] = line;
        if (!sheet.protectedGraphics.contains(id)) {
          final label = SchematicLabel(
            id,
            LabelPart.cable,
            line.bounds,
            portId: key,
            wireOrigin: annotations.cableOrigins[entry.key],
          );
          labels.insert(label, label.bounds);
        }
      }
      for (final (id, key) in annotations.omittedCableLabels) {
        warnings.add(
          Diagnostic(
            severity: DiagnosticSeverity.warning,
            code: 'cable_label_omitted',
            text: Msg.cableMarkLabelOmitted,
            sheetId: sheet.id,
            graphicId: id,
            sourceKey: key,
          ),
        );
      }
    }
    for (final id in [...devices.keys, ...markers.keys]) {
      yield null;
      for (final label in editableLabels(id)) {
        labels.insert(label, label.bounds);
      }
    }
  }
}

class _LabelObstacles {
  final _index = SpatialIndex<({Rect area, String? body})>(cellSize: 40);
  List<Rect>? _free;

  Set<Rect> query(Rect area, {String? insideBody}) => {
    for (final hit in _index.query(area))
      if (insideBody == null || hit.body != insideBody) hit.area,
  };

  void reserve(Rect area, {String? body}) {
    _index.insert((area: area, body: body), area);
    if (_free != null) subtract(_free!, area.inflate(2));
  }

  // Later blocks must clear every earlier reservation.
  bool reserveBlock(Rect area, Iterable<Rect> rows, {String? insideBody}) {
    final block = area.inflate(1e-6);
    for (final row in rows) {
      if (!encloses(block, row) ||
          _index
              .query(row)
              .any((hit) => insideBody == null || hit.body != insideBody)) {
        return false;
      }
    }
    reserve(area);
    return true;
  }

  void removeBody(Rect area, String id) {
    _index.remove((area: area, body: id));
    _free = null;
  }

  // Dense sheets would otherwise rescan every obstacle for every missing label.
  Iterable<void> prepareFree(Rect paper) sync* {
    if (_free != null) return;
    final free = [paper];
    var count = 0;
    final seen = <Rect>{};
    for (final hit in _index.scan(paper.inflate(2))) {
      if (seen.add(hit.area)) subtract(free, hit.area.inflate(2));
      if (++count % 16 == 0) yield null;
    }
    _free = free;
  }

  Rect? closest(Rect preferred) {
    Rect? best;
    var distance = double.infinity;
    for (final slot in _free!) {
      final right = slot.right - preferred.width;
      final bottom = slot.bottom - preferred.height;
      if (right < slot.left || bottom < slot.top) continue;
      final origin = Offset(
        preferred.left.clamp(slot.left, right),
        preferred.top.clamp(slot.top, bottom),
      );
      final d = (origin - preferred.topLeft).distanceSquared;
      if (d >= distance) continue;
      best = origin & preferred.size;
      distance = d;
    }
    return best;
  }

  static void subtract(List<Rect> free, Rect cut) {
    final pieces = <Rect>{};
    free.removeWhere((r) {
      if (!r.overlaps(cut)) return false;
      if (r.left < cut.left) {
        pieces.add(Rect.fromLTRB(r.left, r.top, cut.left, r.bottom));
      }
      if (r.right > cut.right) {
        pieces.add(Rect.fromLTRB(cut.right, r.top, r.right, r.bottom));
      }
      if (r.top < cut.top) {
        pieces.add(Rect.fromLTRB(r.left, r.top, r.right, cut.top));
      }
      if (r.bottom > cut.bottom) {
        pieces.add(Rect.fromLTRB(r.left, cut.bottom, r.right, r.bottom));
      }
      return true;
    });
    for (final piece in pieces) {
      if (free.any((other) => encloses(other, piece))) continue;
      if (pieces.any((other) => other != piece && encloses(other, piece))) {
        continue;
      }
      free.add(piece);
    }
  }
}

Iterable<Offset?> _placeText(
  _LabelObstacles occupied,
  Rect paper,
  Rect preferred,
  Rect alternate, {
  Iterable<Rect>? rows,
}) sync* {
  paper = paper.deflate(1);
  if (preferred.width > paper.width || preferred.height > paper.height) {
    return;
  }
  bool fits(Rect r) => encloses(paper, r);

  Rect start(Rect r) {
    if (fits(r)) return r;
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
        if (!fits(candidate)) break;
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
  if (!fits(result) && first != second) result = place(second, first);
  if (!fits(result)) {
    for (final _ in occupied.prepareFree(paper)) {
      yield null;
    }
    final available = occupied.closest(first);
    if (available == null) return;
    result = available;
  }
  final offset = result.topLeft - preferred.topLeft;
  if (!occupied.reserveBlock(
    result,
    rows?.map((row) => row.shift(offset)) ?? [result],
  )) {
    return;
  }
  yield offset;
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

typedef SchematicTextLine = LabelLine;

Iterable<LabelLine> symbolTextRows(Device device, SymbolText text) {
  final layout = LabelLayout(text.text, text.size);
  final x = text.position.x - (text.centered ? layout.size.width / 2 : 0);
  final y =
      LabelLayout.multiline(text.text)
          ? text.position.y - layout.size.height / 2
          : text.baseline - layout.lines.first.baseline;
  return layout.at(Offset(device.position.x + x, device.position.y + y));
}

SymbolText? _fitPlcAddress(
  Device device,
  List<SymbolPrimitive> shapes,
  String address,
  _LabelObstacles occupied,
  Rect paper,
  double radius,
) {
  final origin = Offset(device.position.x, device.position.y);
  Rect extent(SymbolPath path) => strokeAreas(
    path.points,
    radius: 0,
  ).reduce((a, b) => a.expandToInclude(b)).shift(origin);
  final paths = shapes.whereType<SymbolPath>();
  final inset = radius + .5;
  final inside = extent(
    paths.singleWhere((p) => p.closed),
  ).deflate(inset).intersect(paper.deflate(1));
  if (inside.isEmpty) return null;
  final slots = [inside];
  for (final path in paths.where((p) => !p.closed)) {
    _LabelObstacles.subtract(slots, extent(path).inflate(inset));
  }
  for (final hit in occupied.query(inside.inflate(.5), insideBody: device.id)) {
    _LabelObstacles.subtract(slots, hit.inflate(.5));
  }
  final original = shapes.whereType<SymbolText>().single;
  final multiline = LabelLayout.multiline(address);
  if (!multiline) {
    final row = symbolTextRows(device, original).single.bounds;
    if (slots.any((area) => encloses(area, row)) &&
        occupied.reserveBlock(row, [row], insideBody: device.id)) {
      return original;
    }
  }
  final maxSize =
      definitionFor(device.kind!).graphics.whereType<SymbolText>().single.size;
  for (var size = maxSize; size >= 3.5; size -= .25) {
    final layout = LabelLayout(address, size);
    for (final slot in slots) {
      if (layout.size.width > slot.width || layout.size.height > slot.height) {
        continue;
      }
      final center = slot.center - origin;
      final y =
          multiline
              ? center.dy
              : center.dy -
                  layout.size.height / 2 +
                  layout.lines.first.baseline -
                  size * .35;
      final text = SymbolText(Vec2(center.dx, y), address, size, true);
      final rows = symbolTextRows(device, text).map((line) => line.bounds);
      if (occupied.reserveBlock(
        slot.center - layout.size.center(Offset.zero) & layout.size,
        rows,
        insideBody: device.id,
      )) {
        return text;
      }
    }
  }
  return null;
}

Iterable<SchematicTextLine>? multilineSymbolRows(SymbolText shape) {
  if (!LabelLayout.multiline(shape.text)) return null;
  final layout = LabelLayout(shape.text, shape.size);
  return layout.at(
    Offset(
      shape.position.x - (shape.centered ? layout.size.width / 2 : 0),
      shape.position.y - layout.size.height / 2,
    ),
  );
}

Map<String, List<SchematicTextLine>> layoutTerminalLabels(
  ProjectResolver resolver,
  Sheet sheet,
) {
  return SchematicLayout(resolver, sheet).terminals;
}

Iterable<void> _layoutTerminals(
  Map<String, List<SchematicTextLine>> result,
  PrintedSheet printed,
  _LabelObstacles occupied,
  Rect paper,
  void Function(Device) onOmitted,
) sync* {
  for (final terminal in printed.terminals.values) {
    yield null;
    final device = terminal.device;
    Iterable<SchematicTextLine?> place() sync* {
      if (terminal.designation case final designation?) {
        yield* _placeTerminalLabel(
          occupied,
          device.position,
          designation,
          designation: true,
          vertical: terminal.vertical,
          paper: paper,
          onOmitted: () => onOmitted(device),
          manual:
              device.labels.caption == null
                  ? null
                  : _center(device.transform, device.labels.caption!),
        );
      }
      yield* _placeTerminalLabel(
        occupied,
        device.position,
        terminal.number,
        paper: paper,
        onOmitted: () => onOmitted(device),
        manual:
            device.labels.number == null
                ? null
                : _center(device.transform, device.labels.number!),
      );
    }

    final labels = result[device.id] = <SchematicTextLine>[];
    for (final line in place()) {
      if (line == null) {
        yield null;
      } else {
        labels.add(line);
      }
    }
  }
}

Iterable<SchematicTextLine?> _placeTerminalLabel(
  _LabelObstacles occupied,
  Vec2 center,
  String text, {
  bool designation = false,
  bool vertical = false,
  Offset? manual,
  Rect paper = Rect.largest,
  VoidCallback? onOmitted,
}) sync* {
  final size = designation ? 11.0 : 9.0;
  final layout = LabelLayout(
    text,
    size,
    bold: designation,
    field: designation ? PrintedFieldKind.designation : PrintedFieldKind.number,
  );
  final right = Offset(center.x + 4, center.y - 2 - layout.size.height);
  var bounds = right & layout.size;
  if (designation) {
    final left =
        Offset(center.x - 7 - layout.size.width, right.dy) & layout.size;
    bounds =
        !vertical && occupied.query(left).isEmpty
            ? left
            : bounds.translate(0, vertical ? -13 : -14);
  }
  if (manual != null) bounds = bounds.shift(manual - bounds.center);
  var conflicts = manual == null ? occupied.query(bounds) : <Rect>{};
  if (!designation && conflicts.isNotEmpty) {
    final below = Offset(right.dx, center.y + 2) & layout.size;
    if (occupied.query(below).isEmpty) {
      bounds = below;
      conflicts = {};
    }
  }
  while (conflicts.isNotEmpty) {
    yield null;
    final top = conflicts.map((r) => r.top).reduce(math.min);
    bounds = bounds.translate(0, top - bounds.bottom - 2);
    conflicts = occupied.query(bounds);
  }
  if (manual == null && !encloses(paper.deflate(1), bounds)) {
    Offset? offset;
    for (final step in _placeText(
      occupied,
      paper,
      right & layout.size,
      bounds,
      rows: layout.at(right).map((l) => l.bounds),
    )) {
      if (step == null) {
        yield null;
      } else {
        offset = step;
      }
    }
    if (offset == null) {
      onOmitted?.call();
      return;
    }
    yield* layout.at(right + offset);
    return;
  }
  final rows = layout.at(bounds.topLeft);
  if (manual != null) {
    occupied.reserve(bounds);
  } else if (!occupied.reserveBlock(bounds, rows.map((l) => l.bounds))) {
    onOmitted?.call();
    return;
  }
  yield* rows;
}

double captionX(Rect body, List<PortAnnotation> ports) => ports.fold<double>(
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
  PrintedSymbol symbol,
  Device device,
  double captionLeft,
  double? captionBottom,
) {
  final targets = symbol.references;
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
  var y = terminal == null ? captionBottom! + 3 : terminal.numberOrigin.y + 14;
  final result = <DeviceCrossReference>[];
  for (final (:target, :line) in targets) {
    final painter = reportTextPainter(line, 8.5);
    final rect = Rect.fromLTWH(x, y, painter.width, painter.height);
    final baseline = y + painter.computeLineMetrics().first.baseline;
    painter.dispose();
    y = rect.bottom + 3;
    result.add(DeviceCrossReference(device.id, target, line, rect, baseline));
  }
  return List.unmodifiable(result);
}

List<PortAnnotation> layoutPortAnnotations(
  ProjectResolver resolver,
  Device device,
) {
  return _deviceLayout(resolver, device)?.ports[device.id] ??
      _placePorts(
        resolver.pinLabels(device),
        device,
        _LabelObstacles(),
        Rect.largest,
      ).whereType<PortAnnotation>().toList(growable: false);
}

Iterable<PortAnnotation?> _placePorts(
  Iterable<PrintedPin> pins,
  Device device,
  _LabelObstacles occupied,
  Rect paper, {
  bool manualOnly = false,
  VoidCallback? onOmitted,
  Map<TerminalRef, PortAnnotation> pinned = const {},
}) sync* {
  for (final (:port, text: label, :options) in pins) {
    if (manualOnly && options.anchor == null) continue;
    if (pinned[port.ref] case final fixed?) {
      yield fixed;
      continue;
    }
    final wrapped = printedPinLines(label).join('\n');
    final layout = LabelLayout(wrapped, 9);
    final width = layout.size.width;
    final height = layout.size.height + 2;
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
    List<Rect> lineBounds(Rect box) => [
      for (final line in layout.lines)
        line.bounds.shift(box.topLeft + const Offset(0, 1)),
    ];
    final side = options.side;
    final anchor = options.anchor;
    late final Rect bounds;
    if (anchor != null) {
      bounds = rect.shift(_center(device.transform, anchor) - rect.center);
      occupied.reserve(bounds);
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
      Offset? offset;
      for (final step in _placeText(
        occupied,
        paper,
        first,
        other,
        rows: lineBounds(first),
      )) {
        if (step == null) {
          yield null;
        } else {
          offset = step;
        }
      }
      if (offset == null) {
        onOmitted?.call();
        continue;
      }
      bounds = first.shift(offset);
    }
    yield PortAnnotation(
      port,
      wrapped,
      bounds,
      [for (final line in layout.lines) bounds.top + 1 + line.baseline],
      lineBounds(bounds),
      manual: anchor != null,
    );
  }
}

String schematicKindName(DeviceKind kind) => definitionFor(kind).label;
