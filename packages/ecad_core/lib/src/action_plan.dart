// SPDX-License-Identifier: GPL-3.0-or-later
import 'action_placement.dart';
import 'assistant_actions.dart';
import 'catalog.dart';
import 'cable_assignments.dart';
import 'harness.dart';
import 'sheet_routing.dart';
import 'commands.dart';
import 'linked_blocks.dart';
import 'model.dart';
import 'resolver.dart';
import 'property_table.dart';
import 'single_line.dart';
import 'wire_numbering.dart';

class ActionPlan {
  ActionPlan._(this.operations, this.commands, this.netChanges);

  final List<String> operations;
  final List<EcadCommand> commands;
  final List<String Function()> netChanges;
  String? get standalone =>
      AssistantActions.editorOnly.contains(operations.first)
          ? operations.first
          : null;

  factory ActionPlan.build(
    List<Map<String, Object>> actions, {
    required EcadProject project,
    required String sheetId,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
    ActionPlacement placement = const ActionPlacement(),
  }) =>
      steps(
        actions,
        project: project,
        sheetId: sheetId,
        selectedDeviceIds: selectedDeviceIds,
        insertionPoint: insertionPoint,
        placement: placement,
      ).last!;

  static Iterable<ActionPlan?> steps(
    List<Map<String, Object>> actions, {
    required EcadProject project,
    required String sheetId,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
    ActionPlacement placement = const ActionPlacement(),
  }) sync* {
    final sheet = project.sheetById(sheetId) ?? (throw missingSheet(sheetId));
    if (actions.singleOrNull case final action?
        when AssistantActions.harnessEdits.contains(action['op'])) {
      final op = action['op'] as String;
      final index = HarnessIndex(project);
      final id = action['harnessId'] as String?;
      final h = id == null ? null : project.harnessById(id);
      if (id != null && h == null)
        throw const EcadException(Msg.harnessMissing, code: 'missing_harness');
      final EcadCommand command;
      if (op == 'set_harness') {
        for (final _ in index.prepare()) {
          yield null;
        }
        final rows = action['wires'] as List<Map<String, Object>>;
        final selected = index.select(
          action['name'] as String,
          rows.map((r) => r['wireId'] as String),
          previous: h,
        );
        final minima = <WireNumberTarget, int?>{};
        for (final row in rows) {
          for (final target in index.targetsFor(row['wireId'] as String)) {
            if (minima.containsKey(target)) throw harnessWireTaken;
            minima[target] = row['minimumMm'] as int?;
          }
        }
        final result = selected.copyWith(
          wires: [
            for (final w in selected.wires)
              HarnessWire(
                w.connection,
                minimumMm: minima[index.resolve(w)] ?? w.minimumMm,
              ),
          ],
        );
        command = h == null ? AddHarness(result) : UpdateHarness(result);
      } else if (op == 'set_harness_branch') {
        final b =
            h!.branches.where((b) => b.id == action['branchId']).singleOrNull;
        if (b == null)
          throw const EcadException(
            Msg.invalidHarnessBranch,
            code: 'invalid_harness_branch',
          );
        final changed = b.copyWith(
          name: action['name'] as String?,
          lengthMm: action['lengthMm'] as int?,
          useRoute:
              action['useRoute'] as bool? ??
              (action.containsKey('lengthMm') ? false : null),
          parts: (action['parts'] as List<Map<String, Object>>?)?.map(
            HarnessPart.fromJson,
          ),
        );
        command = UpdateHarness(
          h.copyWith(
            branches: [
              for (final entry in h.branches) entry == b ? changed : entry,
            ],
          ),
        );
      } else if (op == 'add_nailboard') {
        command = index.nailboard(h!, sheet);
      } else {
        command = DeleteHarness(h!.id);
      }
      yield ActionPlan._([op], [command], const []);
      return;
    }
    if (actions.singleOrNull case final action?
        when AssistantActions.ductEdits.contains(action['op'])) {
      final op = action['op'] as String;
      final layout = project.mountingLayoutById(
        sheet.mountingView?.layoutId ?? '',
      );
      if (layout == null)
        throw const EcadException(Msg.ductViewRequired, code: 'missing_layout');
      final id = action['ductId'] as String?;
      final old = layout.ducts.where((d) => d.id == id).firstOrNull;
      if (id != null && old == null)
        throw EcadException(Msg.missingId(id), code: 'missing_duct');
      final MountingLayout next;
      if (op == 'set_cabinet_wiring') {
        next = layout.copyWith(
          wiring: CabinetWiring(
            hinge: DoorHinge.values.byName(action['hinge'] as String),
            reserveMm: action['reserveMm'] as double,
            loopMm: action['loopMm'] as double,
          ),
        );
      } else {
        final duct =
            op == 'delete_duct'
                ? null
                : CableDuct(
                  id: id ?? newId('duct'),
                  name: action['name'] as String,
                  materialComponentId: action['materialComponentId'] as String,
                  startMm: Vec2(
                    action['xMm'] as double,
                    action['yMm'] as double,
                  ),
                  axis: RailAxis.values.byName(action['axis'] as String),
                  lengthMm: action['lengthMm'] as double,
                  limitPercent:
                      action['limitPercent'] as double? ??
                      old?.limitPercent ??
                      50,
                );
        next = layout.copyWith(
          ducts: [
            for (final d in layout.ducts)
              if (d != old) d else if (duct != null) duct,
            if (old == null && duct != null) duct,
          ],
        );
      }
      yield ActionPlan._([op], [UpdateMountingLayout(next)], const []);
      return;
    }
    if (actions.singleOrNull case final action?
        when AssistantActions.cableEdits.contains(action['op'])) {
      final op = action['op'] as String;
      final id = action['cableId'] as String;
      final assignments = CableAssignments(project);
      for (final _ in assignments.wires.prepare()) {
        yield null;
      }
      for (final _ in assignments.prepare()) {
        yield null;
      }
      final CableEdit edit;
      if (op == 'mark_cable') {
        for (final _ in SheetRouting(sheet).prepareRoutes()) {
          yield null;
        }
        edit = assignments.across(id, sheetId, action['graphicId'] as String);
      } else {
        final c = project.componentById(id)?.cable;
        if (c == null)
          throw const EcadException(Msg.cableUnknown, code: 'unknown_cable');
        final rows = c.editableRows();
        final seen = <int>{};
        for (final change in action['cores'] as List<Map<String, Object>>) {
          final i = (change['position'] as int) - 1;
          if (i < 0 || i >= rows.length || !seen.add(i))
            throw const EcadException(
              Msg.cableCapacity,
              code: 'cable_capacity',
            );
          if (change['wireId'] case final String wire) {
            rows[i] = rows[i].assign(
              wire.isEmpty ? null : assignments.connection(wire),
            );
          }
          if (change['name'] case final String name)
            rows[i] = rows[i].rename(name);
          yield null;
        }
        final shield = switch (action['shield']) {
          null => c.shield?.termination,
          'none' => null,
          final String name => ShieldTermination.values.byName(name),
          _ =>
            throw const EcadException(Msg.cableShield, code: 'invalid_schema'),
        };
        edit = assignments.preview(id, rows, shield: shield);
      }
      yield ActionPlan._(
        [op],
        List.unmodifiable(edit.commandsFor(project)),
        const [],
      );
      return;
    }
    if (actions.singleOrNull?['op'] == 'set_report_template') {
      final spec = sheet.report;
      if (spec == null) {
        throw const EcadException(
          Msg.reportSheetMustBelongToThisProject,
          code: 'invalid_report',
        );
      }
      final template = actions.single['template']! as ReportTemplate;
      if (template.error(spec) case final error?) {
        throw EcadException(error, code: 'invalid_report');
      }
      final next = spec.copyWith(
        template: template.toJson().isEmpty ? null : template,
      );
      yield ActionPlan._(
        const ['set_report_template'],
        [UpdateSheet(sheet.copyWith(report: next))],
        const [],
      );
      return;
    }
    if (actions.singleOrNull?['op'] == 'refresh_line_view') {
      for (final comparison in LineComparison.prepare(project, sheet.id)) {
        if (comparison == null) {
          yield null;
          continue;
        }
        for (final view in comparison.previewSteps()) {
          yield view == null
              ? null
              : ActionPlan._(
                const ['refresh_line_view'],
                view.commands,
                const [],
              );
        }
      }
      return;
    }
    final builder = _CommandBuilder(
      project,
      sheet,
      selectedDeviceIds,
      insertionPoint,
      placement,
    );
    const propertyOps = {'set_property', 'reset_property'};
    final writes = <(String, String)>{};
    late final table = PropertyTable(ProjectResolver(project));
    if (actions.any((a) => propertyOps.contains(a['op'])) &&
        actions.any((a) => !propertyOps.contains(a['op'])))
      throw restrictedProperty;
    for (final fields in actions) {
      final op = fields['op'] as String;
      if (AssistantActions.editorOnly.contains(op)) continue;
      switch (op) {
        case 'set_wiring_priority':
          builder.commands.add(
            SetWiringPriority(fields['priority'] as WiringPriority),
          );
        case 'set_property':
        case 'reset_property':
          final id = fields['propertyId'] as String;
          final target = PropertyTarget(
            PropertyScope.component,
            fields['componentId'] as String,
          );
          if (!writes.add((id, target.objectId))) throw invalidProperty;
          builder.commands.add(
            table.write(id, target, fields['value'], external: true),
          );
        case 'connect':
          builder.connect(
            fields['from'] as String,
            fields['to'] as String,
            fields['via'] as List<Vec2>? ?? const [],
          );
        case 'insert_device':
        case 'insert_into_wire':
          final intoWire = op == 'insert_into_wire';
          Vec2? position;
          if (fields['x'] case final double x) {
            position = Vec2(x, fields['y'] as double);
            if (!intoWire) position = position.snapped(10);
          }
          builder.insert(
            fields['kind'] as DeviceKind,
            target:
                intoWire
                    ? (fields['from'] as String, fields['to'] as String)
                    : null,
            designation: fields['designation'] as String?,
            rating: fields['rating'] as String? ?? '',
            description: fields['description'] as String? ?? '',
            position: position,
          );
        case 'insert_block':
        case 'update_block':
        case 'detach_block':
        case 'save_block':
          if (actions.length != 1) throw invalidBlock;
          final id = fields['instanceId'] as String?;
          final values =
              fields['values'] as Map<String, Object>? ??
              const <String, Object>{};
          if (id != null && !sheet.blocks.any((b) => b.id == id))
            throw invalidBlock;
          if (op == 'detach_block') {
            builder.commands.add(DetachBlock(sheetId, id!));
          } else {
            final action = switch (op) {
              'insert_block' => InsertBlock(
                sheetId,
                fields['revisionId'] as String,
                SymbolTransform(
                  origin: Vec2(
                    fields['x'] as double,
                    fields['y'] as double,
                  ).snapped(10),
                ),
                values: values,
              ),
              'update_block' => UpdateBlock([id!], values: values),
              _ => SaveBlock(sheetId, id!),
            };
            builder.commands.addAll(expandBlock(project, action));
          }
        case 'insert_project_symbol':
        case 'replace_selected_symbol':
          final key = fields['key'] as String;
          final snapshot = project.customSymbol(key);
          final kind = snapshot?.kind ?? SymbolCatalog.byKey(key)?.kind;
          if (kind == null)
            throw EcadException(
              Msg.missingCatalogSymbol(key),
              code: 'missing_symbol',
            );
          if (op == 'insert_project_symbol') {
            builder.insert(
              kind,
              snapshot: snapshot,
              position: Vec2(
                fields['x'] as double,
                fields['y'] as double,
              ).snapped(10),
            );
          } else {
            builder.commands.add(
              ReplaceSymbols(
                sheetId,
                selectedDeviceIds,
                kind,
                snapshot: snapshot,
              ),
            );
          }
        case 'motor_branch':
          builder.motorBranch(fields['rating'] as String? ?? '');
        case 'rename_selected':
          builder.rename(fields['designation'] as String);
        case 'duplicate_selected':
          builder.duplicate(fields['count'] as int);
        case 'delete_selected':
          builder.delete();
        default:
          throw const EcadException(
            Msg.unsupportedAction,
            code: 'invalid_schema',
          );
      }
      if (builder.commands.length > AssistantActions.maxCommands) {
        throw EcadException(
          Msg.proposalExceedsTheLimitOfChanges(AssistantActions.maxCommands),
          code: 'limit_exceeded',
        );
      }
      yield null;
    }

    yield ActionPlan._(
      List.unmodifiable(actions.map((fields) => fields['op'] as String)),
      List.unmodifiable(builder.commands),
      List.unmodifiable(builder.netChanges),
    );
  }
}

class _CommandBuilder {
  _CommandBuilder(
    EcadProject project,
    this.sheet,
    this.selectedIds,
    this.insertionPoint,
    this.placement,
  ) : _project = project,
      _strips = [...project.terminalStrips],
      devices = [...sheet.devices],
      wires = [...sheet.wires],
      _components = [...project.components],
      _reservedDesignations = {
        ...project.components.map(
          (component) => _designationKey(component.designation ?? ''),
        ),
        ...project.continuationLinks.map((link) => _designationKey(link.label)),
      };

  final Sheet sheet;
  final EcadProject _project;
  final List<TerminalStrip> _strips;
  EcadProject get _snapshot => _project.copyWith(
    components: _components,
    terminalStrips: _strips,
    continuationLinks: _links.values.toList(),
    pages: [
      for (final page in _project.pages)
        if (page.id == sheet.id)
          sheet.copyWith(
            devices: devices,
            wires: wires,
            continuations: [
              ...sheet.continuations,
              ...commands.whereType<AddContinuationMarker>().map(
                (c) => c.marker,
              ),
            ],
          )
        else
          page,
    ],
  );

  TerminalStrip _stripForInsertion({String? localDesignation}) {
    final existing =
        _strips
            .where(
              (s) =>
                  s.reference.context.key == sheet.structure.key &&
                  (localDesignation == null ||
                      designationKey(s.reference.localDesignation) ==
                          designationKey(localDesignation)),
            )
            .firstOrNull;
    if (existing != null) return existing;
    final strip = TerminalStrip(
      id: newId('strip'),
      reference: ComponentReference(
        context: sheet.structure,
        manual: const [],
        localDesignation:
            localDesignation ??
            nextLocalDesignation(_snapshot, sheet.structure, 'X'),
      ),
    );
    _strips.add(strip);
    commands.add(AddTerminalStrip(strip));
    return strip;
  }

  String _terminalNumber(TerminalStrip strip) =>
      nextTerminalNumber(_snapshot, strip);

  final Set<String> selectedIds;
  final Vec2? insertionPoint;
  final ActionPlacement placement;
  final List<Device> devices;
  final List<Wire> wires;
  final List<Component> _components;
  final Set<String> _reservedDesignations;
  late final _links = {
    for (final link in _project.continuationLinks) link.key: link,
  };
  final List<EcadCommand> commands = [];
  final netChanges = <String Function()>[];

  static String _designationKey(String label) =>
      label.trim().toUpperCase().replaceFirst(RegExp(r'^-+'), '');

  // Reservations only grow within a proposal.
  final Map<String, int> _nextNumbers = {};

  String _designation(String prefix) {
    final key = _designationKey(prefix);
    for (var number = _nextNumbers[key] ?? 1; number < 100000; number++) {
      final candidate = '$prefix$number';
      if (!_reservedDesignations.contains(_designationKey(candidate))) {
        _nextNumbers[key] = number + 1;
        return candidate;
      }
    }
    throw const EcadException(
      Msg.couldNotGenerateAUniqueDesignation,
      code: 'designation_exhausted',
    );
  }

  void _place({
    List<Device> symbols = const [],
    List<ContinuationMarker> markers = const [],
    List<Wire> connections = const [],
    Vec2? position,
  }) {
    final source = Sheet(
      id: sheet.id,
      number: sheet.number,
      name: sheet.name,
      devices: symbols,
      continuations: markers,
      wires: connections,
    );
    final current = _snapshot;
    final added = placement.place(
      current,
      current.sheetById(sheet.id)!,
      source,
      position,
      insertionPoint,
    );
    commands.addAll(added);
    devices.addAll(added.whereType<AddDevice>().map((c) => c.device));
    wires.addAll(added.whereType<AddWire>().map((c) => c.wire));
  }

  ContinuationMarker _marker(
    SymbolDefinition definition,
    Vec2 position, {
    String? designation,
    bool reuseLink = false,
  }) {
    var label = designation ?? definition.defaultLabel;
    if (!reuseLink &&
        designation == null &&
        _reservedDesignations.contains(_designationKey(label))) {
      label = _designation('$label.');
    }
    final key = ('', label.trim().toLowerCase());
    var link = _links[key];
    if (link != null && !reuseLink) {
      throw EcadException(
        Msg.continuationLabelIsRepeated(label),
        code: 'duplicate_link_label',
      );
    }
    if (link == null) {
      link = ContinuationLink(id: newId('link'), label: label);
      _links[key] = link;
      commands.add(AddContinuationLink(link));
      _reservedDesignations.add(_designationKey(label));
    }
    return ContinuationMarker(
      id: newId('marker'),
      linkId: link.id,
      position: position,
      glyph: definition.glyph,
      direction:
          definition.ports.single.direction!.y > 0
              ? PortSide.bottom
              : PortSide.top,
    );
  }

  void insert(
    DeviceKind kind, {
    CustomSymbol? snapshot,
    String? designation,
    String rating = '',
    String description = '',
    Vec2? position,
    (String, String)? target,
  }) {
    final definition = definitionFor(kind);
    if (definition.isLogical) {
      if (target != null) {
        throw const EcadException(
          Msg.oppositePorts,
          code: 'invalid_wire_insertion',
        );
      }
      _place(
        markers: [_marker(definition, Vec2.zero, designation: designation)],
        position: position,
      );
      return;
    }
    final device = _device(
      kind,
      Vec2.zero,
      snapshot: snapshot,
      designation: designation,
      rating: rating,
      description: description,
    );
    if (target == null) {
      _place(symbols: [device], position: position);
      return;
    }
    final resolver = ProjectResolver(_snapshot);
    final current = resolver.sheets[sheet.id]!;
    final from = resolver.endpointByDesignation(
          sheet.id,
          target.$1,
          localOnly: true,
        ),
        to = resolver.endpointByDesignation(
          sheet.id,
          target.$2,
          localOnly: true,
        );
    final cut = placement.insertIntoWire(
      resolver,
      current,
      device,
      from,
      to,
      position,
    );
    commands.add(cut.command);
    devices.add(cut.command.device);
    wires
      ..clear()
      ..addAll(cut.sheet.wires);
    final point = cut.command.device.position;
    final name = resolver.fullDesignation(
      resolver.components[device.componentId]!,
    );
    netChanges.add(
      () =>
          Msg.insertIntoWireAt(
            target.$1,
            target.$2,
            name,
            point.x,
            point.y,
          ).render(),
    );
  }

  Device _device(
    DeviceKind kind,
    Vec2 position, {
    CustomSymbol? snapshot,
    String? designation,
    String rating = '',
    String description = '',
  }) {
    final definition = definitionFor(kind);
    TerminalStrip? strip;
    String? terminalNumber;
    if (definition.isTerminal) {
      if (designation != null) {
        final match = RegExp(r'^-?([^:]+):([^:]+)$').firstMatch(designation);
        if (match == null ||
            !validReferenceSegment(match.group(1)!) ||
            !validReferenceSegment(match.group(2)!)) {
          throw const EcadException(
            Msg.enterTheTerminalDesignationAsX97,
            code: 'invalid_action_value',
          );
        }
        strip = _stripForInsertion(localDesignation: match.group(1)!);
        terminalNumber = match.group(2)!;
      } else {
        strip = _stripForInsertion();
      }
    }
    final seed =
        strip == null
            ? createBuiltinComponent(
              componentId: newId('component'),
              deviceId: newId('device'),
              kind: kind,
              snapshot: snapshot,
              designation:
                  designation ??
                  nextLocalDesignation(
                    _snapshot,
                    sheet.structure,
                    _project.designationProfile.prefix(
                      kind.function,
                      SymbolCatalog.definitionFor(kind).prefix,
                    ),
                  ),
              position: position,
              description: [
                description,
                rating,
              ].where((s) => s.isNotEmpty).join(' · '),
            )
            : createTerminalComponent(
              kind: kind,
              snapshot: snapshot,
              componentId: newId('component'),
              deviceId: newId('device'),
              stripId: strip.id,
              number: terminalNumber ?? _terminalNumber(strip),
              position: position,
              description: description,
            );
    final component =
        strip != null
            ? seed.component
            : seed.component.copyWith(
              designation: null,
              reference: ComponentReference(
                context: sheet.structure,
                manual: const [],
                localDesignation: seed.component.designation!,
              ),
            );
    _components.add(component);
    commands.add(AddComponent(component));
    _reservedDesignations.add(_designationKey(component.designation ?? ''));
    return seed.device;
  }

  static String Function() _describeNet(
    ConnectivityIndex index,
    ProjectResolver resolver,
    ElectricalNode node,
  ) {
    final names = <({String value, bool corner})>{};
    for (final member in index.net(node)) {
      if (member.linkId case final id?) {
        names.add((value: resolver.addresses.continuation(id)!, corner: false));
      } else if (member.terminalId case final id?) {
        names.add((value: resolver.addresses.terminal(id), corner: false));
      } else {
        names.add((value: member.cornerId!, corner: true));
      }
      if (names.length == 6) break;
    }
    return () => [
      for (final name in names.take(5))
        name.corner ? Msg.corner(name.value).render() : name.value,
      if (names.length > 5) '…',
    ].join(', ');
  }

  void connect(String from, String to, List<Vec2> via) {
    final current = _snapshot;
    final resolver = ProjectResolver(current);
    final a = resolver.endpointByDesignation(sheet.id, from, localOnly: true);
    final b = resolver.endpointByDesignation(sheet.id, to, localOnly: true);
    final index = ConnectivityIndex.forEditing(current);
    final first = index.portNodes[a]!, second = index.portNodes[b]!;
    final left = _describeNet(index, resolver, first);
    if (index.connected(first, second)) {
      netChanges.add(
        () => Msg.bothTerminalsAlreadyBelongToNet(left()).render(),
      );
    } else {
      final right = _describeNet(index, resolver, second);
      netChanges.add(() => Msg.netsAndWillBeJoined(left(), right()).render());
    }
    final command = Connect(sheet.id, from: a, to: b, via: via);
    commands.add(command);
    wires.add(command.wire);
  }

  void motorBranch(String rating) {
    final breaker = _device(DeviceKind.threePoleBreaker, const Vec2(0, 120));
    final contactor = _device(DeviceKind.main3, const Vec2(0, 250));
    final motor = _device(
      DeviceKind.motor,
      const Vec2(10, 390),
      rating: rating,
    );
    final markers = <ContinuationMarker>[];
    final connections = <Wire>[];
    void connect(
      WireEndpoint from,
      WireEndpoint to, {
      List<Vec2> waypoints = const [],
    }) {
      connections.add(
        Wire(id: newId('wire'), from: from, to: to, waypoints: waypoints),
      );
    }

    TerminalRef pin(Device device, String port) =>
        TerminalRef(deviceId: device.id, portId: port);

    // At equal heights the phase labels would cross adjacent wires.
    for (final (kind, y, input, output, phase) in const [
      (DeviceKind.potL1, -30, '1', '2', 'u1'),
      (DeviceKind.potL2, 10, '3', '4', 'v1'),
      (DeviceKind.potL3, 50, '5', '6', 'w1'),
    ]) {
      final supply = _marker(
        definitionFor(kind),
        Vec2(worldPortPosition(breaker, input).x, y.toDouble()),
        reuseLink: true,
      );
      markers.add(supply);
      connect(ContinuationRef(markerId: supply.id), pin(breaker, input));
      connect(pin(breaker, output), pin(contactor, input));
      connect(pin(contactor, output), pin(motor, phase));
    }
    final earth = _marker(
      definitionFor(DeviceKind.earth),
      const Vec2(60, 340),
      reuseLink: true,
    );
    final motorPe = worldPortPosition(motor, 'pe');
    connect(
      pin(motor, 'pe'),
      ContinuationRef(markerId: earth.id),
      waypoints: [Vec2(motorPe.x, 320), Vec2(earth.position.x, 320)],
    );
    _place(
      symbols: [breaker, contactor, motor],
      markers: [...markers, earth],
      connections: connections,
    );
  }

  List<Device> get _selection {
    final selection =
        devices.where((device) => selectedIds.contains(device.id)).toList();
    if (selection.isEmpty) {
      throw const EcadException(
        Msg.selectADeviceInTheDrawingFirst,
        code: 'selection_required',
      );
    }
    if (selection.length != selectedIds.length) {
      throw const EcadException(
        Msg.theSelectionIsOutOfDateSelect,
        code: 'stale_selection',
      );
    }
    return selection;
  }

  void rename(String designation) {
    final selected = _selection;
    if (selected.length != 1) {
      throw const EcadException(
        Msg.selectExactlyOneDeviceToRename,
        code: 'invalid_selection',
      );
    }
    final old = _components.firstWhere(
      (c) => c.id == selected.single.componentId,
    );
    final updated = old.copyWith(
      designation:
          old.reference == null && old.terminal == null
              ? designation
              : old.legacyDesignation,
      reference:
          old.reference == null
              ? null
              : old.reference!.copyWith(localDesignation: designation),
      terminal: old.terminal?.copyWith(number: designation),
    );
    commands.add(UpdateComponent(updated));
    _components[_components.indexOf(old)] = updated;
    _reservedDesignations.add(_designationKey(designation));
  }

  void delete() {
    final ids = _selection.map((device) => device.id).toSet();
    commands.add(DeleteDevices(sheet.id, ids));
    devices.removeWhere((device) => ids.contains(device.id));
    wires.removeWhere(
      (wire) =>
          ids.contains(wire.from.ownerId) || ids.contains(wire.to.ownerId),
    );
  }

  void duplicate(int count) {
    final ids = _selection.map((d) => d.id).toSet();
    for (var i = 0; i < count; i++) {
      final current = _snapshot;
      final copy = placement.duplicate(
        current,
        current.sheetById(sheet.id)!,
        ids,
      );
      if (commands.length + copy.length > AssistantActions.maxCommands) {
        throw EcadException(
          Msg.copiesExceedTheLimitOfChangesReduce(AssistantActions.maxCommands),
          code: 'limit_exceeded',
        );
      }
      commands.addAll(copy);
      for (final command in copy) {
        switch (command) {
          case AddDevice():
            devices.add(command.device);
          case AddComponent():
            _components.add(command.component);
            _reservedDesignations.add(
              _designationKey(command.component.designation ?? ''),
            );
          case AddTerminalStrip():
            _strips.add(command.strip);
          case AddWire():
            wires.add(command.wire);
          default:
            break;
        }
      }
    }
  }
}
