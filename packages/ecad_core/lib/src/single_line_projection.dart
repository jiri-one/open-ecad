// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'single_line.dart';

final class SingleLinePreview {
  SingleLinePreview._(
    this.source,
    this.sheet,
    this.commands,
    this.result,
    this.issues,
  );
  final EcadProject source, result;
  final Sheet sheet;
  final List<EcadCommand> commands;
  final List<LineViewIssue> issues;
  CoreText get label => Msg.lineCreated(
    '${sheet.number} · ${sheet.name}',
    sheet.devices.length,
    sheet.graphics.length,
  );

  void apply(ProjectEngine engine) {
    requireRevision(engine.project, source.revision);
    if (!identical(source, engine.project)) {
      throw const EcadException(Msg.lineStale, code: 'stale_projection');
    }
    engine.execute(
      commands,
      expectedRevision: source.revision,
      renderLabel: label.render,
    );
  }
}

BuiltinSymbolSpec? _powerSymbol(ProjectResolver resolver, Device device) {
  final model = resolver.components[device.componentId]!.electrical!;
  final function = model.functionById(device.functionId)!;
  final kind = _kind(resolver, device);
  if (kind == null || !_supported(kind)) return null;
  final definition = definitionFor(kind);
  final ports = definition.ports;
  if (function.terminalIds.length != ports.length) return null;
  final actual = resolver.ports(device);
  if (actual.length != ports.length ||
      actual.map((p) => p.node).toSet().length != ports.length) {
    return null;
  }
  if (device.symbol case final BuiltinSymbolSpec symbol) return symbol;
  final named = {for (final p in actual) p.ref.portId: p.node.terminalId!};
  if (!ports.every((p) => named.containsKey(p.id))) return null;
  return BuiltinSymbolSpec(kind: kind, bindings: named);
}

PortBlockSpec _overview(BuiltinSymbolSpec symbol) {
  final definition = symbol.snapshot?.definition ?? definitionFor(symbol.kind);
  final inputs = switch (symbol.kind) {
    DeviceKind.motor => 3,
    DeviceKind.transformer => 2,
    _ => definition.poles!,
  };
  return PortBlockSpec(
    width: 32,
    height: 28,
    ports: [
      for (final (i, port) in definition.ports.indexed)
        BlockPort(
          id: port.id,
          terminalId: symbol.bindings[port.id]!,
          side:
              i < inputs
                  ? PortSide.top
                  : symbol.kind == DeviceKind.motor
                  ? PortSide.right
                  : PortSide.bottom,
          fraction: .5,
        ),
    ],
  );
}

Iterable<SingleLinePreview?> _projectSheet(
  SingleLineIndex index,
  Sheet source,
) sync* {
  final project = index.project;
  final resolver = index._resolver;
  if (source.locked) {
    throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
  }
  if (!project.analyses(source)) {
    throw const EcadException(Msg.lineNotAnalysed, code: 'not_analysed');
  }
  final single = source.type == SheetType.multiLine;
  final type = single ? SheetType.singleLine : SheetType.multiLine;
  final existing = <_FunctionKey>{};
  for (final page in project.pages) {
    if (page.type != type || !project.analyses(page)) continue;
    for (final d in page.devices) {
      existing.add(_key(d));
      yield null;
    }
  }
  final groups = <_FunctionKey, List<Device>>{};
  for (final d in source.devices) {
    if (d.mode == OccurrenceMode.wiring &&
        !existing.contains(_key(d)) &&
        _candidate(resolver, source, d)) {
      (groups[_key(d)] ??= []).add(d);
    }
    yield null;
  }
  final circuit = single ? index._multi : index._single;
  final issues = <LineViewIssue>[...?circuit.issuesBySheet[source.id]];
  final devices = <Device>[];
  final origins = <String, Device>{};
  for (final group in groups.values) {
    yield null;
    final d = group.first;
    final symbol = _powerSymbol(resolver, d);
    if (symbol == null || group.length != 1) {
      final name = resolver.fullDesignation(
        resolver.components[d.componentId]!,
      );
      issues.add(
        LineViewIssue._(
          'ambiguous_mapping',
          Msg.lineAmbiguous(name),
          source.id,
          d.id,
        ),
      );
      continue;
    }
    final id = newId('device');
    origins[id] = d;
    devices.add(
      Device(
        id: id,
        componentId: d.componentId,
        functionId: d.functionId,
        mode: OccurrenceMode.reference,
        position: d.position,
        rotation: d.rotation,
        mirrored: d.mirrored,
        symbol: single ? _overview(symbol) : symbol,
      ),
    );
  }
  if (devices.isEmpty) {
    if (issues.isNotEmpty) {
      throw EcadException(issues.first.text, code: issues.first.code);
    }
    throw const EcadException(Msg.lineNothing, code: 'no_projection');
  }
  final page = Sheet(
    id: newId('sheet'),
    number: nextPageNumber(project, source),
    type: type,
    name: defaultSheetName(type, project.documentLanguage),
    nameSource: SheetNameSource.sheetType,
    sectionId: source.sectionId,
    structure: source.structure,
    documentCode: source.documentCode,
    paperSizeMm: source.paperSizeMm,
    width: source.width,
    height: source.height,
    frame: source.frame,
    devices: devices,
  );
  if (!project.analyses(page)) {
    throw const EcadException(Msg.lineNotAnalysed, code: 'not_analysed');
  }
  void warn(String id, CoreText text) {
    issues.add(
      LineViewIssue._('incomplete_bundle', text, source.id, origins[id]!.id),
    );
  }

  final graphics = <DrawingElement>[];
  for (final graphic in _connectors(page, resolver, circuit, warn)) {
    if (graphic != null) graphics.add(graphic);
    yield null;
  }
  final sheet = page.copyWith(graphics: graphics);
  final order = [for (final s in project.pages) s.id];
  final position = order.indexOf(source.id) + 1;
  final add = AddSheet(sheet);
  final reorder =
      position < order.length
          ? ReorderSheets(order..insert(position, sheet.id))
          : null;
  final commands = List<EcadCommand>.unmodifiable([
    add,
    if (reorder != null) reorder,
  ]);
  for (final _ in prepareSheetAddition(project, add, reorder)) {
    yield null;
  }
  final trial = ProjectEngine(project, prepareIndex: false)..execute(commands);
  yield SingleLinePreview._(
    project,
    sheet,
    commands,
    trial.project,
    List.unmodifiable(issues),
  );
}

Iterable<DrawingElement?> _connectors(
  Sheet page,
  ProjectResolver resolver,
  _Circuit circuit,
  void Function(String, CoreText) warn,
) sync* {
  // A common phase is insufficient. Every pole must have the same net in order.
  final numbers = <ElectricalNode, int>{};
  final bundles = <String, List<TerminalRef>>{};
  final firstBundle = <int, String>{};
  final incomplete = <String>{};
  final repeated = <String>{};
  final byId = <String, Device>{};
  final routingDevices = <Device>[];
  for (final d in page.devices) {
    byId[d.id] = d;
    final points = <String, List<int>>{};
    for (final p in resolver.ports(d)) {
      final net = circuit.nets.root(p.node);
      final n = numbers.putIfAbsent(net, () => numbers.length);
      (points[d.pinLabelId(p.ref.portId)] ??= []).add(n);
    }
    for (final entry in points.entries) {
      final key = entry.value.join('/');
      if (entry.value.toSet().length != entry.value.length) repeated.add(key);
      for (final n in entry.value) {
        final first = firstBundle.putIfAbsent(n, () => key);
        if (first != key) {
          incomplete.add(first);
          incomplete.add(key);
        }
      }
      (bundles[key] ??= []).add(TerminalRef(deviceId: d.id, portId: entry.key));
    }
    // Only the routing copy has connectable ports, one per drawn point.
    final symbol = d.symbol;
    routingDevices.add(
      d.copyWith(
        mode: OccurrenceMode.wiring,
        symbol:
            symbol is PortBlockSpec
                ? PortBlockSpec(
                  width: symbol.width,
                  height: symbol.height,
                  ports: [
                    for (final p in symbol.ports)
                      if (points.containsKey(p.id)) p,
                  ],
                )
                : symbol,
        manualPorts: ManualPorts(points.keys),
      ),
    );
    yield null;
  }
  final wires = <Wire>[];
  for (final entry in bundles.entries) {
    yield null;
    final first = entry.value.first;
    final short = repeated.contains(entry.key);
    if (incomplete.contains(entry.key) || short) {
      warn(
        first.deviceId,
        Msg.lineIncomplete(
          _name(resolver, resolver.port(byId[first.deviceId]!, first.portId)!),
        ),
      );
    }
    if (short) continue;
    for (final other in entry.value.skip(1)) {
      wires.add(Wire(id: newId('wire'), from: first, to: other));
      yield null;
    }
  }
  if (wires.isEmpty) return;
  final drawing = page.copyWith(devices: routingDevices, wires: wires);
  for (final _ in AutoConnect.prepare(drawing)) {
    yield null;
  }
  // The first route also builds the obstacle index.
  yield null;
  final routing = SheetRouting(drawing);
  for (final wire in wires) {
    final route = routing.route(wire);
    if (route.problem case final problem?) throw problem;
    if (route.points.length < 2 || route.selfOverlap != null) {
      throw const EcadException(Msg.lineRoute, code: 'no_route');
    }
    yield drawingFromPoints(
      newId('graphic'),
      DrawingGeometry(
        route.points.length == 2 ? DrawingShape.line : DrawingShape.polyline,
        route.points,
      ),
    );
  }
}
