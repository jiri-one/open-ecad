// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:collection';
import 'dart:math' as math;

import 'package:characters/characters.dart';

import 'batched_sort.dart';
import 'bom.dart' show naturalCompare;
import 'catalog.dart';
import 'graphics.dart';
import 'terminal_symbol_geometry.dart';
import 'continuations.dart';
import 'autoconnect.dart';
import 'line_wiring.dart';
import 'model.dart';
import 'printed_text.dart';
import 'print_text.dart';
import 'property_table.dart';
import 'printed_sheet.dart';
import 'routing.dart';
import 'sheet_routing.dart';
import 'wire_numbering.dart';
import 'wire_properties.dart';

part 'contact_image.dart';
part 'connection_addresses.dart';

typedef UnplacedAddress =
    ({String designation, String? stripId, String? componentId});

final class AmbiguousPort extends EcadException {
  AmbiguousPort(
    String text,
    Iterable<WireEndpoint> matches, {
    List<WireNumberHit> wires = const [],
    List<UnplacedAddress> unplaced = const [],
  }) : candidates = List.unmodifiable(matches),
       wireCandidates = List.unmodifiable(wires),
       unplaced = List.unmodifiable(unplaced),
       super(
         wires.isEmpty ? Msg.ambiguousPort(text) : Msg.ambiguousWireLookup,
         code: 'ambiguous_port',
       );

  AmbiguousPort._fromHits(
    String text,
    List<_AddressHit> hits, {
    List<WireNumberHit> wires = const [],
  }) : this(
         text,
         hits.map((h) => h.site?.$2).nonNulls,
         wires: wires,
         unplaced: [
           for (final hit in hits)
             if (hit.site == null)
               (
                 designation: hit.owner.text,
                 stripId: hit.owner.stripId,
                 componentId: hit.owner.componentId,
               ),
         ],
       );

  final List<UnplacedAddress> unplaced;
  final List<WireEndpoint> candidates;
  final List<WireNumberHit> wireCandidates;
}

class ElectricalNode {
  const ElectricalNode.terminal(String componentId, String terminalId)
    : componentId = componentId,
      terminalId = terminalId,
      linkId = null,
      cornerId = null;
  const ElectricalNode.link(String linkId)
    : linkId = linkId,
      componentId = null,
      terminalId = null,
      cornerId = null;
  const ElectricalNode.corner(String cornerId)
    : cornerId = cornerId,
      componentId = null,
      terminalId = null,
      linkId = null;
  final String? cornerId;
  final String? componentId;
  final String? terminalId;
  final String? linkId;
  String get id => terminalId ?? linkId ?? cornerId!;
  @override
  bool operator ==(Object other) =>
      other is ElectricalNode &&
      componentId == other.componentId &&
      terminalId == other.terminalId &&
      linkId == other.linkId &&
      cornerId == other.cornerId;
  @override
  int get hashCode => Object.hash(componentId, terminalId, linkId, cornerId);
}

Iterable<String> boundTerminals(Device device) => switch (device.symbol) {
  BuiltinSymbolSpec(:final bindings) => bindings.values,
  TerminalSymbolSpec(:final terminalId) => [terminalId],
  PortBlockSpec(:final ports) => ports.map((p) => p.terminalId),
};

// Lookup flattens line breaks and may add a disambiguating suffix.
String _drawingRows(String assigned, String source) {
  if (!drawingLineBreak.hasMatch(source)) return assigned;
  final rows =
      source
          .split(drawingLineBreak)
          .map(printedText)
          .where((s) => s.isNotEmpty)
          .toList();
  final name = rows.join(' ');
  if (name.isEmpty || !assigned.startsWith(name)) return assigned;
  return rows.join('\n') + assigned.substring(name.length);
}

class ResolvedPort {
  ResolvedPort._(
    this._resolver, {
    required this.ref,
    required this.node,
    required this.rawLabel,
    required this.signal,
    required this.geometry,
    required this.connectable,
  });
  final TerminalRef ref;
  final ElectricalNode node;
  final ProjectResolver _resolver;
  final String rawLabel;
  String get label => _resolver.addresses.point(ref)?.label ?? rawLabel;
  String get _drawingLabel => _drawingRows(label, rawLabel);
  String get address => _resolver.addresses.endpoint(ref) ?? rawLabel;
  final String signal;
  final WireTerminal geometry;
  final bool connectable;
}

typedef DeviceOccurrence = ({Sheet sheet, Device device});

Iterable<String> lockedComponentIds(EcadProject project) =>
    lockedComponents(project).map((item) => item.componentId);

Iterable<({String componentId, Sheet sheet})> lockedComponents(
  EcadProject project,
) sync* {
  final layouts = <String, Sheet>{};
  for (final sheet in project.pages) {
    if (!sheet.locked) continue;
    for (final device in sheet.devices) {
      yield (componentId: device.componentId, sheet: sheet);
    }
    if (sheet.mountingView case final view?) layouts[view.layoutId] = sheet;
  }
  for (final layout in project.mountingLayouts) {
    final sheet = layouts[layout.id];
    if (sheet == null) continue;
    for (final id in layout.supportIds) {
      yield (componentId: id, sheet: sheet);
    }
    for (final placement in layout.placements) {
      yield (componentId: placement.componentId, sheet: sheet);
    }
  }
}

typedef FunctionUse =
    ({
      String componentId,
      ComponentFunction function,
      int wiringOccurrences,
      int referenceOccurrences,
    });

List<String> wrapSchematicText(String text, int width) {
  if (width < 1) throw RangeError.range(width, 1, null, 'width');
  if (text.isEmpty) return const [];
  final lines = <String>[];
  for (final paragraph in printSource(text).split(drawingLineBreak)) {
    var line = '';
    var used = 0;
    for (final word in paragraph.split(RegExp(r' +'))) {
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
    if (line.isNotEmpty || paragraph.isEmpty) lines.add(line);
  }
  return lines;
}

Iterable<String> _wrapProperty(String text, int width) sync* {
  for (final line in text.split(drawingLineBreak)) {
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

enum PrintedFieldKind {
  graphic,
  designation,
  subtitle,
  description,
  caption,
  pin,
  number,
  wireNumber,
  address,
}

typedef PrintedMountingId = ({String sheetId, String placementId});
typedef PrintedFieldId =
    ({
      PrintedFieldKind kind,
      String? deviceId,
      String? portId,
      PrintedMountingId? mounting,
      int? captionNumber,
    });
typedef PrintedPin = ({ResolvedPort port, String text, PinLabel options});

final class PrintedField {
  const PrintedField(
    this.kind,
    this.memberId,
    this.text, {
    this.deviceId,
    this.mounting,
    this.pin,
    this.caption,
    this.lines = const [],
  });
  final List<String> lines;
  final PrintedFieldKind kind;
  final String memberId, text;
  final String? deviceId;
  final PrintedPin? pin;
  final PrintedMountingId? mounting;
  final CaptionRow? caption;

  PrintedFieldId get id => (
    kind: kind,
    deviceId: deviceId,
    portId: pin?.port.ref.portId,
    mounting: mounting,
    captionNumber: caption?.number,
  );
}

final class SchematicPrint {
  SchematicPrint(this.resolver, this.sheet);
  final ProjectResolver resolver;
  final Sheet sheet;
  final _devices = <Device, List<PrintedField>>{};
  late final _properties = PropertyTable(resolver);
  late final _omitted =
      PrintedDocument(
        resolver.project,
      ).sheet(sheet).annotations.omittedCaptions;

  bool hasCustomCaption(Device d) =>
      resolver.project.propertyBook.layoutFor(d) != null;

  static bool sameDeviceInputs(EcadProject before, EcadProject after) {
    if (identical(before.drawingKey, after.drawingKey)) return true;
    if (!identical(before.components, after.components) ||
        !identical(before.articles, after.articles) ||
        !identical(before.terminalStrips, after.terminalStrips) ||
        !identical(before.continuationLinks, after.continuationLinks) ||
        before.documentLanguage != after.documentLanguage ||
        before.pages.length != after.pages.length) {
      return false;
    }
    // A new contact or corner can disambiguate a label on another sheet.
    for (final (i, page) in after.pages.indexed) {
      final old = before.pages[i];
      if (identical(page, old)) continue;
      if (old.id != page.id ||
          page.corners.isNotEmpty ||
          old.corners.isNotEmpty ||
          old.devices.length != page.devices.length) {
        return false;
      }
      for (final (j, d) in page.devices.indexed) {
        final prior = old.devices[j];
        if (identical(d, prior)) continue;
        // Moving a terminal can change which symbol prints the strip name.
        if (d.symbol is TerminalSymbolSpec ||
            !identical(d.symbol, prior.symbol) ||
            !identical(d.labels, prior.labels) ||
            d.id != prior.id ||
            d.componentId != prior.componentId ||
            d.functionId != prior.functionId ||
            d.mode != prior.mode) {
          return false;
        }
      }
    }
    return true;
  }

  String? _graphicText(DrawingElement g) =>
      g.kind == DrawingKind.text && sheet.printsGraphic(g) ? g.text : null;

  bool sameGraphicInputs(DrawingElement g, SchematicPrint other) =>
      _graphicText(g) == other._graphicText(g);

  PrintedField? graphic(DrawingElement g) {
    final text = _graphicText(g);
    return text == null
        ? null
        : PrintedField(PrintedFieldKind.graphic, g.id, text);
  }

  PrintedField? mounting(MountingPlacement p, {RectUnits? bounds}) {
    final view = sheet.mountingView;
    if (view == null || view.projection.holesOnly) return null;
    final box = bounds ?? resolver.mountingBounds(p);
    if (box == null || !visibleInMountingView(box, sheet)) return null;
    return PrintedField(
      PrintedFieldKind.designation,
      p.componentId,
      _designation(resolver.components[p.componentId]!),
      mounting: (sheetId: sheet.id, placementId: p.id),
    );
  }

  String _designation(Component c, {String? functionId}) => _drawingRows(
    resolver.fullDesignation(c, functionId: functionId),
    resolver.sourceDesignation(c, functionId: functionId),
  );

  PrintedField? address(Device d) =>
      layoutFields(
        d,
      ).where((field) => field.kind == PrintedFieldKind.address).firstOrNull;

  // Placement itself needs the unfiltered rows to determine which ones fit.
  List<PrintedField> layoutFields(Device d) =>
      _devices[d] ??= List.unmodifiable(_fields(d));

  List<PrintedField> device(Device d) {
    final fields = layoutFields(d);
    if (!fields.any((field) => field.caption != null)) return fields;
    final omitted = _omitted[d.id];
    if (omitted == null) return fields;
    return List.unmodifiable(
      fields.where((field) => !omitted.contains(field.caption?.number)),
    );
  }

  Iterable<PrintedPin> pins(Device d) =>
      layoutFields(d).map((field) => field.pin).nonNulls;

  Iterable<PrintedField> _captions(Device d, {required bool printing}) sync* {
    for (final row in _properties.captions(sheet, d, printing: printing)) {
      if (!printing &&
          sheet.drawingLayer(row.entry.layerId)?.printable != false)
        continue;
      final lines = List<String>.unmodifiable(
        _wrapProperty(row.text, row.entry.wrap),
      );
      yield PrintedField(
        PrintedFieldKind.caption,
        d.componentId,
        lines.join(' '),
        deviceId: d.id,
        caption: row,
        lines: lines,
      );
    }
  }

  Iterable<PrintedField> overlay(Device d) => _captions(d, printing: false);

  Iterable<PrintedField> _fields(Device d) sync* {
    final c = resolver.components[d.componentId];
    final language = resolver.project.documentLanguage;
    final article = resolver.articles[c?.valueArticleId];
    final custom = hasCustomCaption(d);
    if (custom) yield* _captions(d, printing: true);
    PrintedField caption(PrintedFieldKind kind, String text) =>
        PrintedField(kind, d.componentId, text, deviceId: d.id);
    if (d.symbol case TerminalSymbolSpec(:final hideStripLabel)) {
      if (c == null) return;
      if (!hideStripLabel &&
          (terminals[d]?.first == true || d.labels.caption != null)) {
        yield caption(
          PrintedFieldKind.designation,
          _drawingRows(
            resolver.terminalStripLabel(c),
            resolver._strips[c.terminal?.stripId]?.reference.full ?? '',
          ),
        );
      }
      yield caption(
        PrintedFieldKind.number,
        _drawingRows(
          resolver.printedTerminalKey(c, d.functionId),
          resolver.terminalKey(c, d.functionId),
        ),
      );
      yield* _pinFields(d);
      return;
    }
    if (!custom) {
      yield caption(
        PrintedFieldKind.designation,
        c == null ? '' : _designation(c, functionId: d.functionId),
      );
      final subtitle =
          c == null
              ? d.kind == null
                  ? Msg.genericBlock.render(language)
                  : definitionFor(d.kind!).labelFor(language)
              : [
                if (d.mode == OccurrenceMode.reference)
                  Msg.referenceCaption.render(language),
                if (deviceSubtitle(d, c, article, language) case final text?)
                  text,
              ].join(' · ');
      for (final (kind, text) in [
        (PrintedFieldKind.subtitle, subtitle),
        if (c != null) (PrintedFieldKind.description, c.description),
      ]) {
        final lines = wrapSchematicText(text, 42);
        if (lines.isNotEmpty)
          yield PrintedField(
            kind,
            d.componentId,
            lines.join(' '),
            deviceId: d.id,
            lines: List.unmodifiable(lines),
          );
      }
    }
    yield* _pinFields(d);
    if (resolver.embeddedAddress(d) case final address?) {
      yield caption(PrintedFieldKind.address, address);
    }
  }

  Iterable<PrintedField> _pinFields(Device d) sync* {
    for (final pin in resolver.pinLabels(d)) {
      yield PrintedField(
        PrintedFieldKind.pin,
        pin.port.node.terminalId!,
        pin.text,
        deviceId: d.id,
        pin: pin,
      );
    }
  }

  late final terminals = _terminalRows();

  Map<Device, ({bool first, bool vertical})> _terminalRows() {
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
    final result = <Device, ({bool first, bool vertical})>{};
    for (final entry in rows.entries) {
      final vertical = entry.key.$1;
      double along(Device d) => vertical ? d.position.y : d.position.x;
      final row = entry.value..sort((a, b) => along(a).compareTo(along(b)));
      String? lastStrip;
      var lastPosition = double.negativeInfinity;
      for (final device in row) {
        final terminal = resolver.components[device.componentId]?.terminal;
        if (terminal == null) continue;
        final first =
            terminal.stripId != lastStrip ||
            along(device) - lastPosition >
                4 * TerminalSymbolGeometry.defaultPortDistance;
        lastPosition = along(device);
        lastStrip = terminal.stripId;
        result[device] = (first: first, vertical: vertical);
      }
    }
    return result;
  }
}

class ProjectResolver {
  ProjectResolver(this.project);
  final EcadProject project;
  static final _components = Expando<Map<String, Component>>();
  static final _articles = Expando<Map<String, Article>>();
  static final _pages = Expando<Map<String, Sheet>>();
  Iterable<void> prepareSheetIndex() =>
      _prepareIndex(project.pages, _pages, (s) => s.id);

  static Iterable<void> _prepareIndex<T>(
    List<T> items,
    Expando<Map<String, T>> cache,
    String Function(T) key,
  ) sync* {
    if (cache[items] != null) return;
    final values = <String, T>{};
    for (final item in items) {
      values[key(item)] = item;
      if (values.length % 32 == 0) yield null;
    }
    cache[items] ??= UnmodifiableMapView(values);
  }

  late final Map<String, Article> articles =
      _articles[project.articles] ??= Map.unmodifiable({
        for (final a in project.articles) a.id: a,
      });
  late final Map<String, Component> components =
      _components[project.components] ??= Map.unmodifiable({
        for (final c in project.components) c.id: c,
      });
  late final Map<String, MountingLayout> layouts = Map.unmodifiable({
    for (final l in project.mountingLayouts) l.id: l,
  });
  late final Map<String, Sheet> sheets =
      _pages[project.pages] ??= Map.unmodifiable({
        for (final s in project.pages) s.id: s,
      });
  late final _strips = {for (final s in project.terminalStrips) s.id: s};

  StructureContext contextFor(Component component) =>
      component.terminal == null
          ? component.reference?.context ?? const StructureContext.empty()
          : _strips[component.terminal!.stripId]?.reference.context ??
              const StructureContext.empty();

  String terminalKey(Component component, String? functionId) {
    final level =
        functionId == null
            ? 1
            : component.electrical?.functionById(functionId)?.level ?? 1;
    return component.terminal!.key(level);
  }

  String sourceDesignation(Component component, {String? functionId}) {
    final terminal = component.terminal;
    if (terminal == null) return component.designation ?? '';
    final strip = _strips[terminal.stripId];
    return '${strip?.reference.full ?? '?'}:${terminalKey(component, functionId)}';
  }

  String relativeDesignation(
    Component component,
    StructureContext context, {
    String? functionId,
  }) {
    final full = fullDesignation(component, functionId: functionId);
    final owner = contextFor(component);
    final prefix = printedText(owner.prefix);
    return owner == context && full.startsWith(prefix)
        ? full.substring(prefix.length)
        : full;
  }

  String componentDesignationKey(Component component) =>
      component.terminal == null
          ? component.reference?.key ??
              designationKey(component.designation ?? '')
          : '${_strips[component.terminal!.stripId]?.reference.key}:${referenceKey(component.terminal!.number)}';

  String printedTerminalKey(Component component, String functionId) {
    final t =
        component.electrical
            ?.functionById(functionId)
            ?.terminalIds
            .singleOrNull;
    final strip = _strips[component.terminal?.stripId];
    if (t == null || strip == null) return terminalKey(component, functionId);
    return _printedNames.terminalNumber(t);
  }

  String fullDesignation(Component component, {String? functionId}) {
    if (component.terminal == null) {
      if (!identical(components[component.id], component))
        return sourceDesignation(component);
      return _printedNames.componentName(component.id);
    }
    final model = component.electrical;
    final function =
        functionId == null
            ? model?.functions.where((f) => f.level == 1).firstOrNull
            : model?.functionById(functionId);
    final id = function?.terminalIds.singleOrNull;
    if (id == null || !identical(components[component.id], component)) {
      return sourceDesignation(component, functionId: functionId);
    }
    return _printedNames.terminal(id);
  }

  String terminalStripLabel(Component component) {
    final strip = _strips[component.terminal?.stripId];
    return strip == null
        ? printedText(fullDesignation(component))
        : _printedNames.stripLabel(strip);
  }

  DimensionsMm dimensionsFor(Component component) {
    final own = component.mountingSizeOverrideMm;
    final article = articles[component.articleId]?.dimensionsMm;
    return DimensionsMm(
      width: own?.width ?? article?.width,
      height: own?.height ?? article?.height,
      depth: own?.depth ?? article?.depth,
    );
  }

  String? embeddedAddress(Device device) {
    if (device.kind == null) return null;
    final definition = device.symbolDrawing;
    if (definition.category != SymbolCategory.plc ||
        definition.ports.length != 1 ||
        !definition.graphics.any((shape) => shape is SymbolText)) {
      return null;
    }
    final pin = definition.ports.single;
    return port(device, pin.id)?._drawingLabel ?? pin.label;
  }

  List<SymbolPrimitive> builtinGraphics(
    Device device, {
    SchematicPrint? printed,
  }) {
    final definition = device.symbolDrawing;
    final address =
        printed == null
            ? embeddedAddress(device)
            : printed.address(device)?.text;
    if (address == null || address == definition.ports.single.label)
      return definition.graphics;
    return [
      for (final shape in definition.graphics)
        if (shape is SymbolText)
          SymbolText(
            shape.position,
            address,
            math.min(shape.size, 20 / math.max(address.length, 1)),
            shape.centered,
          )
        else
          shape,
    ];
  }

  ResolvedPort? port(Device device, String portId) {
    final terminalId = terminalIdFor(device, portId);
    final component = components[device.componentId];
    final terminal =
        terminalId == null
            ? null
            : component?.electrical?.terminalById(terminalId);
    final geometry = WireRouter.terminal(device, portId);
    if (terminal == null || geometry == null) return null;
    return ResolvedPort._(
      this,
      ref: TerminalRef(deviceId: device.id, portId: portId),
      node: ElectricalNode.terminal(device.componentId, terminal.id),
      rawLabel:
          component!.terminal?.connectionPoints[portId] ?? terminal.designation,
      signal: terminal.signal,
      geometry: geometry,
      connectable: device.mode == OccurrenceMode.wiring,
    );
  }

  Iterable<ResolvedPort> _resolvedPorts(Device device) sync* {
    for (final p in geometryFor(device).ports) {
      if (port(device, p.id) case final resolved?) yield resolved;
    }
  }

  List<ResolvedPort> ports(Device device) =>
      List.unmodifiable(_resolvedPorts(device));

  List<PrintedPin> pinLabels(Device device) {
    final groups = <Vec2, List<ResolvedPort>>{};
    for (final port in ports(device)) {
      (groups[port.geometry.point] ??= []).add(port);
    }
    final defaults = {
      if (device.symbol case PortBlockSpec(:final ports))
        for (final p in ports) p.id: p.labelSide,
    };
    final result = <({ResolvedPort port, String text, PinLabel options})>[];
    for (final group in groups.values) {
      final port = group.first;
      final options = device.labels.pins[port.ref.portId] ?? const PinLabel();
      if (options.hidden) continue;
      final text = group
          .map(
            (p) => [
              p._drawingLabel,
              p.signal,
            ].where((s) => s.isNotEmpty).join(' · '),
          )
          .join('/');
      final side =
          options.side ??
          group.map((p) => defaults[p.ref.portId]).nonNulls.firstOrNull;
      result.add((
        port: port,
        text: text,
        options: options.copyWith(side: side),
      ));
    }
    return result;
  }

  Sheet requireSheet(String id) => sheets[id] ?? (throw missingSheet(id));

  static final _links = Expando<Map<String, ContinuationLink>>();
  late final Map<String, ContinuationLink> links =
      _links[project.continuationLinks] ??= Map.unmodifiable({
        for (final link in project.continuationLinks) link.id: link,
      });

  static final _addresses = Expando<ConnectionAddresses>();
  static final _addressJobs = Expando<Iterator<void>>();
  static final _pendingNames = Expando<ConnectionAddresses>();

  // Findings must identify a component even when its symbol cannot be loaded.
  ConnectionAddresses get _printedNames {
    final ready = _addresses[project] ?? _pendingNames[project];
    if (ready != null) return ready;
    for (final _ in prepareAddresses()) {
      if (_pendingNames[project] case final names?) return names;
    }
    return _addresses[project]!;
  }

  bool get addressesReady => _addresses[project] != null;
  void reuseWiringSites(EcadProject before) {
    if (_addresses[before] case final known?) {
      _addresses[project] ??= ConnectionAddresses._(this, known._data);
    }
    ContinuationIndex.reuseMarkers(before, project, sheets);
  }

  ConnectionAddresses get addresses {
    if (_addresses[project] == null) {
      for (final _ in prepareAddresses()) {}
    }
    return _addresses[project]!;
  }

  Iterable<void> prepareAddresses() sync* {
    if (addressesReady) return;
    final job = _addressJobs[project] ??= _buildAddresses().iterator;
    while (!addressesReady && job.moveNext()) {
      yield null;
    }
  }

  Iterable<void> _buildAddresses() sync* {
    try {
      yield* _prepareIndex(project.components, _components, (c) => c.id);
      yield* prepareSheetIndex();
      yield* _prepareIndex(project.continuationLinks, _links, (l) => l.id);
      final value = ConnectionAddresses._(this);
      yield null;
      yield* value._allocateNames();
      _pendingNames[project] = value;
      yield null;
      yield* value._build();
      _addresses[project] = value;
    } finally {
      _pendingNames[project] = null;
      _addressJobs[project] = null;
    }
  }

  ({WireEndpoint endpoint, WireNumberHit? wire}) lookupNet(
    String text, {
    String? sheetId,
    String? stripId,
    String? series,
    bool numberOnly = false,
  }) {
    if (sheetId != null) requireSheet(sheetId);
    final wires =
        stripId != null
            ? const <WireNumberHit>[]
            : WireNumbering(
              project,
            ).occurrences(text, sheetId: sheetId, series: series).toList();
    if (wires.isEmpty) {
      if (numberOnly) {
        throw const EcadException(Msg.wireNumberNotFound, code: 'missing_wire');
      }
      return (
        endpoint: endpointByDesignation(
          sheetId,
          text,
          forNet: true,
          stripId: stripId,
        ),
        wire: null,
      );
    }
    final hits =
        numberOnly
            ? const <_AddressHit>[]
            : addresses._lookup(text, sheetId, forNet: true);
    if (wires.length != 1 || hits.isNotEmpty) {
      throw AmbiguousPort._fromHits(text, hits, wires: wires);
    }
    return (endpoint: wires.single.path.steps.first.from, wire: wires.single);
  }

  WireEndpoint endpointByDesignation(
    String? sheetId,
    String text, {
    bool forNet = false,
    bool localOnly = false,
    String? stripId,
  }) {
    if (sheetId != null) requireSheet(sheetId);
    final matches = addresses._matching(
      text,
      sheetId,
      stripId,
      forNet,
      localOnly,
    );
    if (matches.isEmpty) {
      throw EcadException(Msg.portNotOnSheet(text), code: 'invalid_port');
    }
    if (matches.length == 1) return matches.single;
    // Repeated continuations can identify one net but no unique drawing endpoint.
    if (forNet) {
      final index = ConnectivityIndex.build(project);
      final first = index.portNodes[matches.first]!;
      if (matches.every(
        (ref) => index.connected(first, index.portNodes[ref]!),
      )) {
        return matches.first;
      }
    }
    throw AmbiguousPort(text, matches);
  }

  ElectricalNode? nodeFor(Sheet sheet, WireEndpoint endpoint) {
    switch (endpoint) {
      case CornerRef(:final cornerId, :final portId):
        final corner = sheet.cornerById(cornerId);
        return corner?.direction(portId) == null
            ? null
            : ElectricalNode.corner(cornerId);
      case TerminalRef(:final deviceId, :final portId):
        final device = sheet.deviceById(deviceId);
        if (device == null || device.mode == OccurrenceMode.reference)
          return null;
        return port(device, portId)?.node;
      case ContinuationRef(:final markerId):
        final marker = sheet.continuationById(markerId);
        return marker == null ? null : ElectricalNode.link(marker.linkId);
    }
  }

  late final continuations = ContinuationIndex(project);

  List<ContinuationTarget> continuationTargets(ContinuationMarker marker) =>
      continuations.counterparts(marker);

  List<Wire> wires(Sheet sheet) => AutoConnect.wires(sheet);

  static final _bySheet = Expando<List<DeviceOccurrence>>();
  static int _drawingOrder(Device a, Device b) {
    final row = a.position.y.compareTo(b.position.y);
    if (row != 0) return row;
    final column = a.position.x.compareTo(b.position.x);
    return column != 0 ? column : a.id.compareTo(b.id);
  }

  static List<DeviceOccurrence> _sortedOccurrences(Sheet sheet) {
    final devices = [...sheet.devices]..sort(_drawingOrder);
    return [for (final device in devices) (sheet: sheet, device: device)];
  }

  static final _views = Expando<Map<String, List<DeviceOccurrence>>>();
  late final Map<String, List<DeviceOccurrence>> _occurrences = () {
    for (final _ in _prepareOccurrences()) {}
    return _views[project.pages]!;
  }();

  Iterable<void> prepareDrawing() sync* {
    if (!addressesReady) {
      yield* prepareAddresses();
      yield null;
    }
    if (_views[project.pages] == null) {
      yield* _prepareOccurrences();
      yield null;
    }
    for (final step in ContinuationIndex.prepare(project)) {
      if (step == null) yield null;
    }
  }

  Iterable<void> _prepareOccurrences() sync* {
    if (_views[project.pages] != null) return;
    final result = <String, List<DeviceOccurrence>>{};
    for (final sheet in project.pages) {
      final items = _bySheet[sheet] ??= _sortedOccurrences(sheet);
      for (final item in items) {
        result.putIfAbsent(item.device.componentId, () => []).add(item);
      }
      yield null;
    }
    _views[project.pages] ??= result;
  }

  final _mainOccurrences = <String, DeviceOccurrence>{};

  DeviceOccurrence? mainOccurrence(String id) {
    final occurrences = _occurrences[id];
    if (occurrences == null) return null;
    if (occurrences.length == 1) return occurrences.single;
    return _mainOccurrences[id] ??= chooseMainOccurrence(
      components[id],
      occurrences,
    );
  }

  int _wiringRank(DeviceOccurrence view) {
    if (view.device.mode == OccurrenceMode.reference) return 2;
    return project.analyses(view.sheet) ? 0 : 1;
  }

  DeviceOccurrence chooseMainOccurrence(
    Component? component,
    List<DeviceOccurrence> occurrences,
  ) {
    if (occurrences.length == 1) return occurrences.single;
    final functions = component?.electrical?.functions ?? const [];
    final order = {for (final (i, f) in functions.indexed) f.id: i};
    int rank(DeviceOccurrence view) =>
        view.device.isMainFunction ? -1 : _wiringRank(view);

    int compare(DeviceOccurrence a, DeviceOccurrence b) {
      final priority = rank(a).compareTo(rank(b));
      if (priority != 0) return priority;
      return (order[a.device.functionId] ?? functions.length).compareTo(
        order[b.device.functionId] ?? functions.length,
      );
    }

    final primary = occurrences.reduce((a, b) => compare(a, b) <= 0 ? a : b);
    if (primary.device.isMainFunction) return primary;
    return occurrences
        .where((o) => o.device.functionId == primary.device.functionId)
        .reduce(_prefer);
  }

  bool _included(DeviceOccurrence view) =>
      view.sheet.type.electrical &&
      (project.referenceSettings.includeDrafts || project.analyses(view.sheet));

  DeviceOccurrence _prefer(DeviceOccurrence a, DeviceOccurrence b) {
    final x = a.device, y = b.device;
    if (x.isMainFunction != y.isMainFunction) return x.isMainFunction ? a : b;
    if (x.preferred != y.preferred) return x.preferred ? a : b;
    if (x.mode != y.mode) return x.mode == OccurrenceMode.wiring ? a : b;
    // Sheet order is shared, but device storage order can differ from drawing order.
    return a.sheet.id != b.sheet.id || _drawingOrder(x, y) <= 0 ? a : b;
  }

  Map<K, DeviceOccurrence> _targetsBy<K>(
    Iterable<DeviceOccurrence> views,
    K Function(DeviceOccurrence) key,
  ) {
    final targets = <K, DeviceOccurrence>{};
    for (final o in views) {
      final k = key(o);
      final previous = targets[k];
      targets[k] = previous == null ? o : _prefer(previous, o);
    }
    return targets;
  }

  final _preferences = <String, Map<String, DeviceOccurrence>>{};

  Map<String, DeviceOccurrence> _targets(String id) =>
      _preferences[id] ??= _targetsBy(
        (_occurrences[id] ?? const <DeviceOccurrence>[]).where(_included),
        (o) => o.device.functionId,
      );

  DeviceOccurrence? preferredOccurrence(
    String componentId,
    String functionId,
  ) => _targets(componentId)[functionId];

  DeviceOccurrence? mainTarget(String id) =>
      _targets(id)[mainOccurrence(id)?.device.functionId];

  List<DeviceOccurrence> navigationTargets(String id, {String? terminalId}) {
    final main = mainOccurrence(id);
    if (main == null || !components.containsKey(id)) return const [];
    final targets =
        terminalId == null
            ? _targets(id)
            : _targetsBy(
              _occurrences[id]!.where(
                (o) =>
                    _included(o) &&
                    boundTerminals(o.device).contains(terminalId),
              ),
              (o) => o.device.functionId,
            );
    if (main.device.isMainFunction) {
      final target = targets[main.device.functionId];
      if (target != null) return [target];
    }
    // A report identifies the component, so different wiring functions need a choice.
    return [
      for (final o in targets.values)
        if (o.device.mode == OccurrenceMode.wiring || o.device.preferred) o,
    ];
  }

  DeviceOccurrence? navigationTarget(String id, {String? terminalId}) =>
      navigationTargets(id, terminalId: terminalId).singleOrNull;

  bool canNavigateToComponent(String id) => navigationTargets(id).isNotEmpty;

  List<FunctionUse> functionsOf(String componentId) {
    final model = components[componentId]?.electrical;
    if (model == null) return const [];
    final wiring = <String, int>{}, references = <String, int>{};
    for (final item
        in _occurrences[componentId] ?? const <DeviceOccurrence>[]) {
      final d = item.device;
      final counts = d.mode == OccurrenceMode.wiring ? wiring : references;
      counts.update(d.functionId, (n) => n + 1, ifAbsent: () => 1);
    }
    return [
      for (final f in model.functions)
        (
          componentId: componentId,
          function: f,
          wiringOccurrences: wiring[f.id] ?? 0,
          referenceOccurrences: references[f.id] ?? 0,
        ),
    ];
  }

  List<DeviceOccurrence> occurrencesOf(String componentId) => List.unmodifiable(
    _occurrences[componentId] ?? const <DeviceOccurrence>[],
  );

  bool componentInUse(String componentId) =>
      sheets.values.any(
        (sheet) =>
            sheet.devices.any((d) => d.componentId == componentId) ||
            sheet.graphics.any((g) => g.cableId == componentId),
      ) ||
      layouts.values.any(
        (layout) =>
            layout.supportIds.contains(componentId) ||
            layout.placements.any((p) => p.componentId == componentId),
      ) ||
      hasDependentComponents(componentId) ||
      hasElectricalLinks(componentId);

  bool hasElectricalLinks(String id) =>
      project.electricalLinks.bridges.any((b) => b.touches(id)) ||
      project.electricalLinks.pairs.any((p) => p.other(id) != null);

  bool hasDependentComponents(String componentId) => components.values.any(
    (c) =>
        c.procurement.includedInComponentId == componentId ||
        (c.cable?.from.references(componentId) ?? false) ||
        (c.cable?.to.references(componentId) ?? false),
  );

  bool isMainFunction(Device device) =>
      mainOccurrence(device.componentId)?.device.id == device.id;

  final _ordered = <String, List<DeviceOccurrence>>{};

  List<DeviceOccurrence> _referenceOrder(String id) {
    final all = _occurrences[id] ?? const <DeviceOccurrence>[];
    if (all.length < 2) return all;
    final main = mainOccurrence(id);
    final order = project.referenceSettings.order;
    final others = all.where((o) => o != main);
    if (order == ReferenceOrder.drawing)
      return [if (main != null) main, ...others];
    final model = components[id]?.electrical;
    final functions = model?.functions ?? const <ComponentFunction>[];
    final indices = {for (final (i, f) in functions.indexed) f.id: i};
    final names = <String, String>{};
    if (order == ReferenceOrder.number) {
      final pins = {
        for (final pin in model?.terminals ?? const <ComponentTerminal>[])
          pin.id: pin.designation,
      };
      for (final f in functions) {
        names[f.id] =
            pins[f.terminalIds.firstOrNull] ??
            f.nameFor(project.documentLanguage);
      }
    }
    final rows =
        others.indexed.toList()..sort((a, b) {
          final x = a.$2.device.functionId, y = b.$2.device.functionId;
          final c =
              order == ReferenceOrder.definition
                  ? (indices[x] ?? functions.length).compareTo(
                    indices[y] ?? functions.length,
                  )
                  : naturalCompare(names[x] ?? '', names[y] ?? '');
          return c != 0 ? c : a.$1.compareTo(b.$1);
        });
    return [if (main != null) main, for (final row in rows) row.$2];
  }

  List<DeviceOccurrence> otherOccurrences(Device device) {
    final id = device.componentId;
    final ordered = _ordered[id] ??= _referenceOrder(id);
    return List.unmodifiable(ordered.where((o) => o.device.id != device.id));
  }

  late final _localPageNumbers = _shortenPageNumbers();
  final _structures = <StructureContext, String>{};
  String _structureKey(Sheet page) =>
      _structures[page.structure] ??= page.structure.key;

  Map<Sheet, String> _shortenPageNumbers() {
    final tree = SectionTree(project.sections, project.pageSeparator);
    final numbers = <Sheet, String>{};
    final used = <(String, String, String, String)>{};
    // A locked page can keep an old number that another page would shorten to.
    final pages =
        project.pages.where((s) => s.sectionId.isNotEmpty).toList()
          ..sort((a, b) => a.number.length.compareTo(b.number.length));
    for (final page in pages) {
      final structure = _structureKey(page);
      final code = referenceKey(page.documentCode);
      bool reserve(String n) =>
          used.add((page.sectionId, structure, code, referenceKey(n)));
      final local = tree.localNumber(page);
      if (local.trim().isNotEmpty && reserve(local)) {
        numbers[page] = local;
      } else {
        reserve(page.number);
      }
    }
    return numbers;
  }

  String _referencePage(Sheet target, Sheet? from) {
    if (from == null ||
        from.sectionId != target.sectionId ||
        _structureKey(from) != _structureKey(target)) {
      return fullPageDesignation(target);
    }
    final number =
        target.sectionId.isEmpty
            ? target.number
            : _localPageNumbers[target] ?? target.number;
    if (referenceKey(from.documentCode) == referenceKey(target.documentCode))
      return number;
    return target.documentCode.isEmpty
        ? '/$number'
        : '&${target.documentCode}/$number';
  }

  Sheet? sheetOf(Device source) =>
      _occurrences[source.componentId]
          ?.where((o) => o.device.id == source.id)
          .firstOrNull
          ?.sheet;

  FrameAddress? occurrenceZone(DeviceOccurrence target) =>
      frameAddress(project, target.sheet, target.device.position, clamp: false);

  final _locations = <DeviceOccurrence, String>{};

  String referenceText(DeviceOccurrence target, {Sheet? from}) {
    final location = _locations[target] ??= _location(target);
    return '${_referencePage(target.sheet, from)}$location';
  }

  String _location(DeviceOccurrence target) {
    final language = project.documentLanguage;
    final suffix =
        isMainFunction(target.device)
            ? Msg.mainFunctionSuffix.render(language)
            : '';
    final zone = occurrenceZone(target);
    if (zone != null) return '$suffix · ${zone.label}';
    if (resolveSheetFrame(project, target.sheet)?.zones == true) return suffix;
    final p = target.device.position;
    String coordinate(double value) =>
        Languages.decimal(value.toStringAsFixed(1), language);
    return '$suffix · ${coordinate(p.x)}/${coordinate(p.y)}';
  }

  List<Vec2> wirePath(Sheet sheet, Wire wire) =>
      SheetRouting(sheet).route(wire).points;

  late final _externalTerminals = <String>{
    for (final c in project.components)
      if (c.usage == ComponentUsage.installed && c.cable != null)
        for (final (end, other) in [
          (c.cable!.from, c.cable!.to),
          (c.cable!.to, c.cable!.from),
        ])
          if (other.externalTarget != null &&
              components[end.componentId]?.terminal != null)
            end.componentId!,
  };

  bool requiresCableEntry(String? componentId) =>
      _externalTerminals.contains(componentId);

  CableEntry? mountingEntry(MountingPlacement placement) =>
      placement.requirements.entry ??
      (requiresCableEntry(placement.componentId) ? CableEntry.unknown : null);

  RectUnits? mountingBounds(MountingPlacement placement) {
    final component = components[placement.componentId];
    if (component == null) return null;
    final size = dimensionsFor(component);
    if (size.width == null || size.height == null) return null;
    return rotatedBounds(
      placement.centerMm,
      size.width!,
      size.height!,
      placement.rotation,
    );
  }
}

RectUnits rotatedBounds(
  Vec2 center,
  double width,
  double height,
  double rotation,
) {
  if (rotation % 90 == 0) {
    final swap = rotation % 180 != 0;
    final w = swap ? height : width, h = swap ? width : height;
    return RectUnits(
      x: center.x - w / 2,
      y: center.y - h / 2,
      width: w,
      height: h,
    );
  }
  final corners = [
    for (final x in [-width / 2, width / 2])
      for (final y in [-height / 2, height / 2])
        center + Vec2(x, y).rotated(rotation),
  ];
  final left = corners.map((p) => p.x).reduce(math.min);
  final top = corners.map((p) => p.y).reduce(math.min);
  return RectUnits(
    x: left,
    y: top,
    width: corners.map((p) => p.x).reduce(math.max) - left,
    height: corners.map((p) => p.y).reduce(math.max) - top,
  );
}

class SheetTransform {
  SheetTransform(Sheet sheet)
    : mmPerUnit = math.min(
        sheet.paperSizeMm.width / sheet.width,
        sheet.paperSizeMm.height / sheet.height,
      ),
      sheetSize = Vec2(sheet.width, sheet.height),
      paperSize = Vec2(sheet.paperSizeMm.width, sheet.paperSizeMm.height);
  final double mmPerUnit;
  final Vec2 sheetSize;
  final Vec2 paperSize;
  Vec2 get offsetMm => (paperSize - sheetSize * mmPerUnit) / 2;
  Vec2 toPaperMm(Vec2 point) => offsetMm + point * mmPerUnit;
  Vec2 fromPaperMm(Vec2 point) => (point - offsetMm) / mmPerUnit;
  Vec2 toPdfPoints(Vec2 point) => toPaperMm(point) * (72 / 25.4);
  RectUnits get paperBoundsUnits {
    final origin = fromPaperMm(Vec2.zero);
    return RectUnits(
      x: origin.x,
      y: origin.y,
      width: paperSize.x / mmPerUnit,
      height: paperSize.y / mmPerUnit,
    );
  }
}

bool visibleInMountingView(RectUnits boundsMm, Sheet sheet) {
  final view = sheet.mountingView!;
  final transform = MountingTransform(sheet, view);
  final topLeft = view.originMm;
  final bottomRight =
      topLeft +
      Vec2(view.viewport.width, view.viewport.height) / transform.unitsPerMm;
  const toleranceMm = 1e-8;
  return boundsMm.x < bottomRight.x - toleranceMm &&
      boundsMm.x + boundsMm.width > topLeft.x + toleranceMm &&
      boundsMm.y < bottomRight.y - toleranceMm &&
      boundsMm.y + boundsMm.height > topLeft.y + toleranceMm;
}

class MountingTransform {
  MountingTransform(this.sheet, this.view) : paper = SheetTransform(sheet);
  final Sheet sheet;
  final SheetTransform paper;
  final MountingView view;
  double get unitsPerMm => 1 / (paper.mmPerUnit * view.scaleDenominator);
  Vec2 _project(Vec2 local) =>
      view.projection.mirrored
          ? Vec2(view.viewport.width - local.x, local.y)
          : local;
  Vec2 toSheet(Vec2 pointMm) =>
      view.viewport.topLeft + _project((pointMm - view.originMm) * unitsPerMm);
  Vec2 toMountingMm(Vec2 point) =>
      view.originMm + _project(point - view.viewport.topLeft) / unitsPerMm;
  Vec2 boxOrigin(RectUnits box) => toSheet(
    view.projection.mirrored ? Vec2(box.x + box.width, box.y) : box.topLeft,
  );
  Vec2 surfaceOrigin(MountingLayout layout) =>
      toSheet(view.projection.mirrored ? Vec2(layout.widthMm, 0) : Vec2.zero);
}

class ConnectivityIndex {
  ConnectivityIndex._(
    this.resolver,
    this.portNodes,
    this.wires,
    this._roots,
    this.wiredNodes,
  );
  final ProjectResolver resolver;
  final Map<WireEndpoint, ElectricalNode> portNodes;
  final List<Wire> wires;
  final Map<ElectricalNode, ElectricalNode> _roots;
  final Set<ElectricalNode> wiredNodes;

  // Union roots depend on wire order. Public net IDs must survive reordering.
  Map<ElectricalNode, String>? _netIds;
  Iterable<void> _prepareNetIds() sync* {
    if (_netIds != null) return;
    final ids = <ElectricalNode, String>{};
    var work = 0;
    for (final node in wiredNodes) {
      final root = _roots[node]!;
      final candidate = node.id;
      final previous = ids[root];
      if (previous == null || candidate.compareTo(previous) < 0) {
        ids[root] = candidate;
      }
      if (++work % 128 == 0) yield null;
    }
    _netIds ??= ids;
  }

  String? netId(ElectricalNode? node) {
    if (_netIds == null) {
      for (final _ in _prepareNetIds()) {}
    }
    return _netIds![_roots[node]];
  }

  double? crossSectionMm2(Wire wire) =>
      WirePropertyIndex(
        resolver.project,
      ).ofWire(wire.id).crossSectionMm2?.value;

  bool connected(ElectricalNode a, ElectricalNode b) =>
      _roots.containsKey(a) && _roots[a] == _roots[b];
  Set<ElectricalNode> net(ElectricalNode node) =>
      Set.unmodifiable(_roots.keys.where((other) => connected(node, other)));

  static final _cache = Expando<ConnectivityIndex>();

  factory ConnectivityIndex.build(EcadProject project) {
    if (_cache[project] == null) {
      for (final _ in prepare(project)) {}
    }
    return _cache[project]!;
  }

  static final _drawings = Expando<ConnectivityIndex>();

  static bool _separateDrawings(EcadProject project) =>
      project.sheetProfiles.isNotEmpty ||
      project.pages.any(
        (s) => s.type == SheetType.singleLine && s.wires.isNotEmpty,
      );

  // Switching a sheet to draft must not bypass connection checks during edits.
  factory ConnectivityIndex.forEditing(EcadProject project) {
    if (!_separateDrawings(project)) return ConnectivityIndex.build(project);
    if (_drawings[project] == null) {
      for (final _ in prepare(project, includeDrafts: true)) {}
    }
    return _drawings[project]!;
  }

  static Iterable<void> prepare(
    EcadProject project, {
    bool includeDrafts = false,
  }) sync* {
    includeDrafts = includeDrafts && _separateDrawings(project);
    final cache = includeDrafts ? _drawings : _cache;
    if (cache[project] case final known?) {
      yield* known._prepareNetIds();
      return;
    }
    final resolver = ProjectResolver(project);
    if (!includeDrafts) yield* LineWiring.prepare(project);
    final lines = includeDrafts ? null : LineWiring(project);
    final nodes = <WireEndpoint, ElectricalNode>{};
    final wires = <Wire>[];
    for (final sheet in project.pages) {
      if (!includeDrafts && !project.analyses(sheet)) continue;
      yield* AutoConnect.prepare(sheet);
      yield* _collect(resolver, sheet, nodes, wires, lines);
      yield null;
    }
    for (final index in _join(resolver, nodes, wires)) {
      if (cache[project] != null) break;
      if (index != null) cache[project] = index;
      yield null;
    }
    yield* cache[project]!._prepareNetIds();
  }

  static void collectSheet(
    ProjectResolver resolver,
    Sheet sheet,
    Map<WireEndpoint, ElectricalNode> nodes,
    List<Wire> wires, {
    LineWiring? lines,
  }) {
    for (final _ in _collect(resolver, sheet, nodes, wires, lines)) {}
  }

  static Iterable<void> _collect(
    ProjectResolver resolver,
    Sheet sheet,
    Map<WireEndpoint, ElectricalNode> nodes,
    List<Wire> wires,
    LineWiring? lines,
  ) sync* {
    var work = 0;
    for (final device in sheet.devices) {
      if (++work % 32 == 0) yield null;
      if (device.mode != OccurrenceMode.wiring) continue;
      for (final port in resolver.ports(device)) {
        nodes[port.ref] = port.node;
      }
    }
    for (final marker in sheet.continuations) {
      nodes[ContinuationRef(markerId: marker.id)] = ElectricalNode.link(
        marker.linkId,
      );
    }
    for (final corner in sheet.corners) {
      for (final id in corner.arms) {
        nodes[CornerRef(
          cornerId: corner.id,
          portId: id,
        )] = ElectricalNode.corner(corner.id);
      }
    }
    wires.addAll(lines?.wires(sheet) ?? resolver.wires(sheet));
  }

  factory ConnectivityIndex.fromWiring(
    ProjectResolver resolver,
    Map<WireEndpoint, ElectricalNode> nodes,
    List<Wire> wires,
  ) {
    return _join(resolver, Map.of(nodes), List.of(wires)).last!;
  }

  static Iterable<ConnectivityIndex?> _join(
    ProjectResolver resolver,
    Map<WireEndpoint, ElectricalNode> nodes,
    List<Wire> wires,
  ) sync* {
    var work = 0;
    final parent = <ElectricalNode, ElectricalNode>{};
    for (final node in nodes.values) {
      parent[node] = node;
      if (++work % 128 == 0) yield null;
    }
    ElectricalNode root(ElectricalNode node) {
      var current = node;
      while (parent[current] != current) {
        parent[current] = parent[parent[current]]!;
        current = parent[current]!;
      }
      return current;
    }

    final wired = <ElectricalNode>{};
    for (final wire in wires) {
      if (++work % 128 == 0) yield null;
      final a = nodes[wire.from], b = nodes[wire.to];
      if (a == null || b == null) continue;
      parent[root(a)] = root(b);
      wired.addAll([a, b]);
    }
    for (final node in parent.keys) {
      parent[node] = root(node);
      if (++work % 128 == 0) yield null;
    }
    yield ConnectivityIndex._(
      resolver,
      UnmodifiableMapView(nodes),
      UnmodifiableListView(wires),
      parent,
      UnmodifiableSetView(wired),
    );
  }

  Iterable<(WireEndpoint, WireEndpoint)> disconnectedBy(
    ConnectivityIndex other,
    Iterable<WireEndpoint> ports,
  ) =>
      disconnectionSteps(
        other,
        ports,
      ).whereType<(WireEndpoint, WireEndpoint)>();

  // One representative per net avoids comparing all pairs in a large net.
  Iterable<(WireEndpoint, WireEndpoint)?> disconnectionSteps(
    ConnectivityIndex other,
    Iterable<WireEndpoint> ports,
  ) sync* {
    final representatives = <ElectricalNode, WireEndpoint>{};
    var work = 0;
    for (final port in ports) {
      if (++work % 64 == 0) yield null;
      final net = _roots[portNodes[port]];
      final next = other.portNodes[port];
      if (net == null || next == null) continue;
      final first = representatives.putIfAbsent(net, () => port);
      if (!other.connected(other.portNodes[first]!, next)) {
        yield (first, port);
      }
    }
  }
}
