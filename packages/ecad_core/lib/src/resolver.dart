// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:collection';
import 'dart:math' as math;

import 'batched_sort.dart';
import 'bom.dart' show naturalCompare;
import 'catalog.dart';
import 'continuations.dart';
import 'autoconnect.dart';
import 'model.dart';
import 'printed_text.dart';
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
  String get address => _resolver.addresses.endpoint(ref) ?? rawLabel;
  final String signal;
  final WireTerminal geometry;
  final bool connectable;
}

typedef DeviceOccurrence = ({Sheet sheet, Device device});

Iterable<String> lockedComponentIds(EcadProject project) sync* {
  final layouts = <String>{};
  for (final sheet in project.pages) {
    if (!sheet.locked) continue;
    for (final device in sheet.devices) {
      yield device.componentId;
    }
    if (sheet.mountingView case final view?) layouts.add(view.layoutId);
  }
  for (final layout in project.mountingLayouts) {
    if (!layouts.contains(layout.id)) continue;
    if (layout.surfaceComponentId case final id?) yield id;
    for (final placement in layout.placements) {
      yield placement.componentId;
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
    final definition = definitionFor(device.kind!);
    if (definition.category != SymbolCategory.plc ||
        definition.ports.length != 1) {
      return null;
    }
    final pin = definition.ports.single;
    return port(device, pin.id)?.label ?? pin.label;
  }

  List<SymbolPrimitive> builtinGraphics(Device device) {
    final definition = definitionFor(device.kind!);
    final address = embeddedAddress(device);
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

  List<({ResolvedPort port, String text, PinLabel options})> pinLabels(
    Device device,
  ) {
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
            (p) => [p.label, p.signal].where((s) => s.isNotEmpty).join(' · '),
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
        (sheet) => sheet.devices.any((d) => d.componentId == componentId),
      ) ||
      layouts.values.any(
        (layout) =>
            layout.surfaceComponentId == componentId ||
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
  final topLeft = transform.toMountingMm(view.viewport.topLeft);
  final bottomRight = transform.toMountingMm(
    Vec2(
      view.viewport.x + view.viewport.width,
      view.viewport.y + view.viewport.height,
    ),
  );
  const toleranceMm = 1e-8;
  return boundsMm.x < bottomRight.x - toleranceMm &&
      boundsMm.x + boundsMm.width > topLeft.x + toleranceMm &&
      boundsMm.y < bottomRight.y - toleranceMm &&
      boundsMm.y + boundsMm.height > topLeft.y + toleranceMm;
}

class MountingTransform {
  MountingTransform(Sheet sheet, this.view) : paper = SheetTransform(sheet);
  final SheetTransform paper;
  final MountingView view;
  double get unitsPerMm => 1 / (paper.mmPerUnit * view.scaleDenominator);
  Vec2 toSheet(Vec2 pointMm) =>
      view.viewport.topLeft + (pointMm - view.originMm) * unitsPerMm;
  Vec2 toMountingMm(Vec2 point) =>
      view.originMm + (point - view.viewport.topLeft) / unitsPerMm;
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

  factory ConnectivityIndex.build(EcadProject project) =>
      _cache[project] ??= ConnectivityIndex._build(project);

  static final _drawings = Expando<ConnectivityIndex>();

  // Switching a sheet to draft must not bypass connection checks during edits.
  factory ConnectivityIndex.forEditing(EcadProject project) =>
      project.sheetProfiles.isEmpty
          ? ConnectivityIndex.build(project)
          : _drawings[project] ??= ConnectivityIndex._build(
            project,
            includeDrafts: true,
          );

  static Iterable<void> prepare(EcadProject project) sync* {
    if (_cache[project] == null) {
      for (final graph in _collect(project)) {
        if (_cache[project] != null) break;
        if (graph != null) {
          _cache[project] = graph;
          break;
        }
        yield null;
      }
    }
    yield* _cache[project]!._prepareNetIds();
  }

  factory ConnectivityIndex._build(
    EcadProject project, {
    bool includeDrafts = false,
  }) => _collect(project, includeDrafts: includeDrafts).last!;

  static Iterable<ConnectivityIndex?> _collect(
    EcadProject project, {
    bool includeDrafts = false,
  }) sync* {
    final resolver = ProjectResolver(project);
    final nodes = <WireEndpoint, ElectricalNode>{};
    final wires = <Wire>[];
    for (final sheet in project.pages) {
      if (!includeDrafts && !project.analyses(sheet)) continue;
      for (final _ in AutoConnect.prepare(sheet)) {
        yield null;
      }
      collectSheet(resolver, sheet, nodes, wires);
      yield null;
    }
    yield* _join(resolver, nodes, wires);
  }

  static void collectSheet(
    ProjectResolver resolver,
    Sheet sheet,
    Map<WireEndpoint, ElectricalNode> nodes,
    List<Wire> wires,
  ) {
    for (final device in sheet.devices) {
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
    wires.addAll(resolver.wires(sheet));
  }

  factory ConnectivityIndex.fromWiring(
    ProjectResolver resolver,
    Map<WireEndpoint, ElectricalNode> nodes,
    List<Wire> wires,
  ) => _join(resolver, Map.of(nodes), wires).last!;

  static Iterable<ConnectivityIndex?> _join(
    ProjectResolver resolver,
    Map<WireEndpoint, ElectricalNode> nodes,
    List<Wire> wires,
  ) sync* {
    final parent = <ElectricalNode, ElectricalNode>{};
    var work = 0;
    for (final node in nodes.values) {
      parent[node] = node;
      if (++work % 256 == 0) yield null;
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
      if (++work % 256 == 0) yield null;
      final a = nodes[wire.from], b = nodes[wire.to];
      if (a == null || b == null) continue;
      parent[root(a)] = root(b);
      wired.addAll([a, b]);
    }
    final roots = <ElectricalNode, ElectricalNode>{};
    for (final node in parent.keys) {
      roots[node] = root(node);
      if (++work % 256 == 0) yield null;
    }
    yield ConnectivityIndex._(
      resolver,
      UnmodifiableMapView(nodes),
      List.unmodifiable(wires),
      roots,
      UnmodifiableSetView(wired),
    );
  }

  // One representative per net avoids comparing all pairs in a large net.
  Iterable<(WireEndpoint, WireEndpoint)> disconnectedBy(
    ConnectivityIndex other,
    Iterable<WireEndpoint> ports,
  ) sync* {
    final representatives = <ElectricalNode, WireEndpoint>{};
    for (final port in ports) {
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
