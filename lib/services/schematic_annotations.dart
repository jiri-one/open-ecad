// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/print_layout.dart' as layout;
import 'package:flutter/painting.dart';

import '../editor/spatial_index.dart';

extension type PortAnnotation._(layout.PortAnnotation _value) {
  ResolvedPort get port => _value.port;
  String get text => _value.text;
  Rect get bounds => _value.bounds.toRect();
  List<double> get baselines => _value.baselines;
  List<Rect> get lines => _value.lines.map((l) => l.toRect()).toList();
  bool get manual => _value.manual;
}

extension type DeviceCrossReference._(layout.DeviceCrossReference _value) {
  bool get contactImage => _value.contactImage;
  String get sourceId => _value.sourceId;
  DeviceOccurrence get target => _value.target;
  String get text => _value.text;
  Rect get bounds => _value.bounds.toRect();
  double get baseline => _value.baseline;
}

typedef ContactImageText = ({String text, Rect bounds, double baseline});

class ContactImageLayout {
  ContactImageLayout._(layout.ContactImageLayout image)
    : bounds = image.bounds.toRect(),
      graphics = image.graphics,
      labels = [
        for (final l in image.labels)
          (text: l.text, bounds: l.bounds.toRect(), baseline: l.baseline),
      ],
      references = image.references.map(DeviceCrossReference._).toList();
  final Rect bounds;
  final List<SymbolPrimitive> graphics;
  final List<ContactImageText> labels;
  final List<DeviceCrossReference> references;
}

extension type ContinuationRun._(layout.ContinuationRun _value) {
  String get text => _value.text;
  ContinuationTarget? get target => _value.target;
  Size get size => Size(_value.size.width, _value.size.height);
  double get baseline => _value.baseline;
  Offset get center => Offset(_value.center.x, _value.center.y);
  int get angle => _value.angle;
  double get radians => _value.radians;
  Offset get origin => Offset(_value.origin.x, _value.origin.y);
  Rect get bounds => _value.bounds.toRect();
  bool contains(Offset point) => _value.contains(point.toVec2());
}

class ContinuationCrossReference {
  ContinuationCrossReference._(layout.ContinuationCrossReference reference)
    : markerId = reference.markerId,
      nameBounds = reference.nameBounds.toRect(),
      referenceBounds = reference.referenceBounds.toRect(),
      names = reference.names.map(ContinuationRun._).toList(),
      references = reference.references.map(ContinuationRun._).toList();
  final String markerId;
  final Rect nameBounds, referenceBounds;
  final List<ContinuationRun> names, references;
  Rect get bounds => referenceBounds;
}

class ContinuationPreview {
  ContinuationPreview(ProjectResolver resolver, Sheet sheet)
    : _preview = layout.ContinuationPreview(resolver, sheet);
  final layout.ContinuationPreview _preview;
  Map<String, ContinuationCrossReference> labels(
    Map<String, ContinuationMarker> moved,
  ) => _preview
      .labels(moved)
      .map((id, label) => MapEntry(id, ContinuationCrossReference._(label)));
}

enum LabelPart {
  caption,
  pin,
  number,
  name,
  reference,
  contactImage,
  wireNumber,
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

Rect continuationBounds(ContinuationMarker marker) =>
    layout.continuationBounds(marker).toRect();

Rect symbolBounds(Device device) => layout.symbolBounds(device).toRect();

Rect schematicContent(EcadProject project, Sheet sheet) {
  final area = PrintedDocument(project).sheet(sheet).content;
  return Rect.fromLTWH(area.x, area.y, area.width, area.height);
}

Iterable<Rect> strokeAreas(List<Vec2> path, {double radius = 1}) =>
    layout.strokeAreas(path, radius: radius).map((r) => r.toRect());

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
  static final _cache = Expando<SchematicLayout>();
  static final _printCache = Expando<SchematicLayout>();
  static bool _hasScreenLayers(PrintedSheet printed) => printed
      .sheet
      .drawingLayers
      .any((layer) => layer.visible && !layer.printable);
  static Expando<SchematicLayout> _forSheet(
    PrintedSheet printed,
    bool printing,
  ) => printing && _hasScreenLayers(printed) ? _printCache : _cache;

  factory SchematicLayout(
    ProjectResolver resolver,
    Sheet sheet, {
    bool printing = false,
  }) => SchematicLayout.printed(
    PrintedDocument(resolver.project).sheet(sheet),
    printing: printing,
  );

  static Iterable<SchematicLayout?> prepare(
    ProjectResolver resolver,
    Sheet sheet, {
    bool printing = false,
  }) sync* {
    final printed = PrintedDocument(resolver.project).sheet(sheet);
    if (_forSheet(printed, printing)[printed] case final cached?) {
      yield cached;
      return;
    }
    yield* resolver.prepareSheetIndex().map((_) => null);
    if (sheet.devices.isNotEmpty || sheet.continuations.isNotEmpty) {
      yield* SymbolCatalog.prepare().map((_) => null);
      yield* resolver.prepareDrawing().map((_) => null);
    }
    for (final marker in printed.markers.values) {
      yield* marker.prepareReferences().map((_) => null);
    }
    for (final symbol in printed.symbols.values) {
      symbol.pins;
      yield null;
    }
    yield SchematicLayout.printed(printed, printing: printing);
  }

  factory SchematicLayout.printed(
    PrintedSheet printed, {
    bool printing = false,
  }) =>
      _forSheet(printed, printing)[printed] ??= SchematicLayout._(
        printing || !_hasScreenLayers(printed)
            ? printed.annotations
            : layout.PrintedAnnotations(printed, printing: false),
      );

  static void reuseForProperties(
    EcadProject before,
    EcadProject after,
    List<EcadCommand> commands,
  ) {
    if (identical(before, after)) return;
    final changes = CaptionChanges(before, after, commands);
    final old = PrintedDocument(before), next = PrintedDocument(after);
    for (final (i, page) in before.pages.indexed) {
      if (!identical(page, after.pages[i])) continue;
      final source = old.sheet(page);
      final screen = _cache[source], print = _printCache[source];
      if ((screen != null || print != null) &&
          changes.onUnchangedSheet(page).isEmpty) {
        final target = next.sheet(page);
        if (screen != null) _cache[target] = screen;
        if (print != null) _printCache[target] = print;
      }
    }
  }

  SchematicLayout.symbols(ProjectResolver resolver, Sheet sheet)
    : this._(
        layout.PrintedAnnotations(
          PrintedDocument(resolver.project).sheet(sheet),
          symbolsOnly: true,
        ),
      );

  SchematicLayout._(layout.PrintedAnnotations placed)
    : bodies = placed.bodies.map(
        (id, areas) =>
            MapEntry(id, areas.map((area) => area.toRect()).toList()),
      ),
      routes = placed.routes,
      ports = placed.ports.map(
        (id, labels) => MapEntry(id, labels.map(PortAnnotation._).toList()),
      ),
      captions = placed.captions.map((id, r) => MapEntry(id, r.toRect())),
      captionAreas = placed.captionAreas.map(
        (id, r) => MapEntry(id, r.toRect()),
      ),
      captionLines = placed.captionLines.map(
        (id, lines) => MapEntry(id, _lines(lines)),
      ),
      captionWarnings = placed.captionWarnings,
      references = placed.references.map(
        (id, links) => MapEntry(id, links.map(DeviceCrossReference._).toList()),
      ),
      contactImages = placed.contactImages.map(
        (id, img) => MapEntry(id, ContactImageLayout._(img)),
      ),
      markerLabels = placed.markerLabels.map(
        (id, label) => MapEntry(id, ContinuationCrossReference._(label)),
      ),
      terminals = placed.terminals.map(
        (id, lines) => MapEntry(id, _lines(lines)),
      ) {
    unplacedWireNumbers.addAll(placed.unplacedWireNumbers);
    for (final entry in placed.wireNumbers.entries) {
      final id = entry.key;
      final line = _lines([entry.value]).single;
      final anchor = placed.wireAnchors[id]!;
      wireNumbers[id] = line;
      labels.insert(
        SchematicLabel(
          id,
          LabelPart.wireNumber,
          line.bounds,
          wireOrigin: anchor.point,
          manual: anchor.manual,
        ),
        line.bounds,
      );
    }
    for (final entry in placed.overlays.entries) {
      final lines = captionLines[entry.key]!;
      _printCounts[entry.key] = lines.length;
      captionLines[entry.key] = [...lines, ..._lines(entry.value)];
    }
    for (final id in [...ports.keys, ...markerLabels.keys]) {
      for (final label in editableLabels(id)) {
        labels.insert(label, label.bounds);
      }
    }
  }

  final Map<String, List<Rect>> bodies;
  final Map<Wire, List<Vec2>> routes;
  final Map<String, List<PortAnnotation>> ports;
  final Map<String, Rect> captions, captionAreas;
  final Map<String, List<SchematicTextLine>> captionLines, terminals;
  final List<CoreText> captionWarnings;
  final _printCounts = <String, int>{};
  Iterable<SchematicTextLine> printableLines(String id) {
    final lines = captionLines[id] ?? const <SchematicTextLine>[];
    return lines.take(_printCounts[id] ?? lines.length);
  }

  final Map<String, List<DeviceCrossReference>> references;
  final Map<String, ContactImageLayout> contactImages;
  final Map<String, ContinuationCrossReference> markerLabels;
  final wireNumbers = <String, SchematicTextLine>{};
  final unplacedWireNumbers = <String>{};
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
}

SchematicLayout? _deviceLayout(ProjectResolver resolver, Device device) {
  final sheet = resolver.sheetOf(device);
  return sheet == null ? null : SchematicLayout(resolver, sheet);
}

typedef SchematicTextLine =
    ({
      String text,
      PrintedFieldKind field,
      int? captionNumber,
      Rect bounds,
      double baseline,
      double size,
      bool bold,
    });

Map<String, List<SchematicTextLine>> layoutTerminalLabels(
  ProjectResolver resolver,
  Sheet sheet,
) {
  return SchematicLayout(resolver, sheet).terminals;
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

List<PortAnnotation> layoutPortAnnotations(
  ProjectResolver resolver,
  Device device,
) {
  return _deviceLayout(resolver, device)?.ports[device.id] ??
      layout.detachedPorts(resolver, device).map(PortAnnotation._).toList();
}

String schematicKindName(DeviceKind kind) => definitionFor(kind).label;
