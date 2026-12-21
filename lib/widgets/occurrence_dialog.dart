import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import 'inventory.dart';

bool electricalSheet(Sheet s) =>
    s.type == SheetType.multiLine || s.type == SheetType.singleLine;
Future<void> showOccurrenceDialog(
  BuildContext context,
  EditorController app, {
  Component? component,
  Device? replace,
  String? sheetId,
  String? functionId,
}) {
  final initial = app.resolver;
  final targetSheetId =
      replace == null
          ? (sheetId ?? app.sheet.id)
          : app.project.pages
              .firstWhere((s) => s.deviceById(replace.id) != null)
              .id;
  return showDocumentEditorDialog(
    context,
    app,
    (generation) => _OccurrenceDialog(
      app,
      initial,
      component,
      replace,
      targetSheetId,
      generation,
      functionId,
    ),
  );
}

class _OccurrenceDialog extends StatefulWidget {
  const _OccurrenceDialog(
    this.app,
    this.resolver,
    this.component,
    this.replace,
    this.sheetId,
    this.generation,
    this.functionId,
  );
  final EditorController app;
  final ProjectResolver resolver;
  final Component? component;
  final Device? replace;
  final String sheetId;
  final String? functionId;
  final int generation;
  @override
  State<_OccurrenceDialog> createState() => _OccurrenceDialogState();
}

class _OccurrenceDialogState extends State<_OccurrenceDialog> {
  late String? componentId =
      widget.component?.id ?? widget.replace?.componentId;
  late String? functionId = widget.replace?.functionId ?? widget.functionId;
  DeviceKind? kind;
  late OccurrenceMode mode = widget.replace?.mode ?? OccurrenceMode.wiring;
  String? error;
  final bindings = <String, String>{};
  Set<String>? blockTerminals;
  ProjectResolver get resolver => widget.resolver;
  EcadProject get initialProject => resolver.project;
  @override
  void initState() {
    super.initState();
    if (widget.replace == null) {
      final selected = widget.component?.electrical?.functionById(
        functionId ?? '',
      );
      if (selected == null) {
        _selectTerminal();
      } else {
        kind = widget.component!.terminal == null ? selected.symbolKind : null;
      }
    }
  }

  void _selectTerminal() {
    final component = initialProject.componentById(componentId ?? '');
    if (component?.terminal == null) return;
    final use = resolver.functionsOf(component!.id).first;
    functionId = use.function.id;
    kind = null;
    mode = _defaultMode(use);
  }

  OccurrenceMode _defaultMode(FunctionUse? use) =>
      use != null &&
              resolver
                  .occurrencesOf(use.componentId)
                  .any(
                    (o) =>
                        o.device.functionId == use.function.id &&
                        o.device.mode == OccurrenceMode.wiring &&
                        initialProject.analyses(o.sheet),
                  )
          ? OccurrenceMode.reference
          : OccurrenceMode.wiring;

  Widget _functionLabel(FunctionUse use, ElectricalModel model) {
    final f = use.function;
    final counts =
        use.wiringOccurrences + use.referenceOccurrences == 0
            ? l10n.noOccurrences
            : l10n.functionOccurrences(
              use.wiringOccurrences,
              use.referenceOccurrences,
            );
    final details = [
      if (initialProject.componentById(componentId ?? '')?.terminal != null)
        l10n.terminalLevelName(f.level),
      counts,
      if (f.terminalIds.isNotEmpty)
        f.terminalIds
            .map((id) => model.terminalById(id)!.designation)
            .join(', '),
    ].join(' · ');
    return Tooltip(
      message: '${f.name} · ${f.id}\n$details',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.terminals(f.name, f.terminalIds.length),
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            details,
            style: Theme.of(context).textTheme.bodySmall,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final component = resolver.components[componentId];
    final uses =
        component == null
            ? const <FunctionUse>[]
            : resolver.functionsOf(component.id);
    final function = component?.electrical?.functionById(functionId ?? '');
    return editorDialog(
      context,
      title:
          widget.replace == null
              ? l10n.anotherOccurrenceOfAnExistingComponent
              : l10n.assignOccurrenceToComponent,
      error: error,
      saveLabel: l10n.apply,
      save: () {
        if (!app.isDocumentCurrent(widget.generation)) {
          setState(() => error = l10n.originalProjectIsNoLongerOpen);
          return;
        }
        final sheet = app.project.sheetById(widget.sheetId);
        if (sheet == null || !electricalSheet(sheet)) {
          setState(() => error = l10n.openAnElectricalSheetFirst);
          return;
        }
        if (component == null) {
          setState(() => error = l10n.chooseAComponent);
          return;
        }
        if (!identical(initialProject, app.project)) {
          setState(
            () => error = l10n.functionsOrOccurrencesChangedReopenTheEditor,
          );
          return;
        }
        bool success;
        if (widget.replace case final device?) {
          if (sheet.deviceById(device.id) != device) {
            setState(
              () => error = l10n.originalOccurrenceChangedReopenTheEditor,
            );
            return;
          }
          if (function == null ||
              geometryFor(
                device,
              ).ports.any((p) => !bindings.containsKey(p.id))) {
            setState(() => error = l10n.selectAnExistingFunctionAndTheExact);
            return;
          }
          final symbol = switch (device.symbol) {
            TerminalSymbolSpec s => s.copyWith(
              terminalId:
                  bindings.values.toSet().length == 1
                      ? bindings.values.first
                      : '',
            ),
            BuiltinSymbolSpec s => s.copyWith(bindings: bindings),
            PortBlockSpec s => s.copyWith(
              ports: [
                for (final p in s.ports) p.copyWith(terminalId: bindings[p.id]),
              ],
            ),
          };
          final next = device.copyWith(
            componentId: component.id,
            functionId: function.id,
            symbol: symbol,
            mode: mode,
            preferred:
                component.id == device.componentId &&
                function.id == device.functionId &&
                device.preferred,
            isMainFunction:
                component.id == device.componentId && device.isMainFunction,
          );
          success = app.executeEdit(
            [UpdateDevice(widget.sheetId, next)],
            () => l10n.devicePropertiesUpdated,
            expectedRevision: initialProject.revision,
          );
        } else {
          success = app.addOccurrence(
            component,
            functionId: functionId,
            kind: kind,
            blockTerminals: blockTerminals,
            bindings:
                function != null &&
                        kind != null &&
                        needsExplicitBinding(function, kind!)
                    ? bindings
                    : null,
            mode: mode,
            sheetId: widget.sheetId,
          );
        }
        if (success) {
          Navigator.pop(context);
        } else {
          setState(() => error = app.status);
        }
      },
      children: [
        DropdownButtonFormField<String>(
          itemHeight: null,
          initialValue: componentId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: l10n.existingPhysicalComponent,
          ),
          items: [
            for (final c in initialProject.components.where(
              (c) =>
                  c.kind == ComponentKind.physical &&
                  c.usage == ComponentUsage.installed,
            ))
              DropdownMenuItem(
                value: c.id,
                child: Text(
                  '${resolver.fullDesignation(c)} · ${c.description}',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged:
              (v) => setState(() {
                componentId = v;
                functionId = null;
                kind = null;
                blockTerminals = null;
                bindings.clear();
                if (widget.replace == null) {
                  mode = OccurrenceMode.wiring;
                  _selectTerminal();
                }
              }),
        ),
        DropdownButtonFormField<String>(
          itemHeight: null,
          isDense: false,
          key: ValueKey('$componentId-$functionId'),
          initialValue: functionId ?? '',
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.electricalFunction),
          items: [
            if (component?.terminal == null || widget.replace != null)
              DropdownMenuItem(
                value: '',
                child: Text(
                  widget.replace == null
                      ? l10n.newFunctionForThisComponent
                      : l10n.selectFunction,
                ),
              ),
            for (final use in uses)
              DropdownMenuItem(
                value: use.function.id,
                child: _functionLabel(use, component!.electrical!),
              ),
          ],
          onChanged:
              (v) => setState(() {
                functionId = optionalText(v!);
                bindings.clear();
                blockTerminals = null;
                if (widget.replace == null) {
                  final f = component?.electrical?.functionById(
                    functionId ?? '',
                  );
                  kind = component?.terminal == null ? f?.symbolKind : null;
                  mode = _defaultMode(
                    uses.where((u) => u.function.id == functionId).firstOrNull,
                  );
                }
              }),
        ),
        if (widget.replace == null && component?.terminal != null)
          Text(l10n.feedThroughTerminalOneConductiveFunction),
        if (widget.replace == null && component?.terminal == null)
          DropdownButtonFormField<String>(
            itemHeight: null,
            key: ValueKey('symbol-$componentId-$functionId'),
            initialValue: kind?.name ?? '',
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.occurrence),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(l10n.genericBlockWithPorts),
              ),
              for (final d in SymbolCatalog.definitions)
                if (!d.isLogical && !d.isTerminal)
                  DropdownMenuItem(value: d.kind.name, child: Text(d.label)),
            ],
            onChanged:
                (v) => setState(() {
                  kind = v!.isEmpty ? null : DeviceKind.values.byName(v);
                  bindings.clear();
                  blockTerminals = null;
                }),
          ),
        if (widget.replace == null &&
            component?.terminal == null &&
            function != null) ...[
          if (kind == null && function.terminalIds.isNotEmpty) ...[
            Text(l10n.blockTerminalSelection),
            for (final id in function.terminalIds)
              CheckboxListTile(
                key: ValueKey('include-$id'),
                dense: true,
                title: Text(
                  component!.electrical!.terminalById(id)!.designation,
                ),
                value: blockTerminals?.contains(id) ?? true,
                onChanged:
                    (value) => setState(() {
                      final ids =
                          blockTerminals ??= function.terminalIds.toSet();
                      if (value == true) {
                        ids.add(id);
                      } else {
                        ids.remove(id);
                      }
                    }),
              ),
          ],
          if (kind != null && needsExplicitBinding(function, kind!)) ...[
            Text(Msg.explicitPortMapping.render()),
            for (final port in definitionFor(kind!).ports)
              DropdownButtonFormField<String>(
                key: ValueKey((function.id, kind, port.id)),
                decoration: InputDecoration(
                  labelText: l10n.portTerminal(port.id),
                ),
                items: [
                  for (final id in function.terminalIds)
                    DropdownMenuItem(
                      value: id,
                      child: Text(
                        component!.electrical!.terminalById(id)!.designation,
                      ),
                    ),
                ],
                onChanged: (value) => bindings[port.id] = value!,
              ),
          ],
        ],
        if (widget.replace case final device?) ...[
          Text(l10n.assignmentChangesTheElectricalIdentityOfConnected),
          for (final p in geometryFor(device).ports)
            DropdownButtonFormField<String>(
              itemHeight: null,
              key: ValueKey('$componentId-$functionId-${p.id}'),
              decoration: InputDecoration(labelText: l10n.portTerminal(p.id)),
              items: [
                for (final id in function?.terminalIds ?? <String>[])
                  DropdownMenuItem(
                    value: id,
                    child: Text(
                      component!.electrical!.terminalById(id)!.designation,
                    ),
                  ),
              ],
              onChanged: (v) => bindings[p.id] = v!,
            ),
        ],
        DropdownButtonFormField<OccurrenceMode>(
          itemHeight: null,
          key: ValueKey(mode),
          initialValue: mode,
          decoration: InputDecoration(labelText: l10n.mode),
          items: [
            DropdownMenuItem(
              value: OccurrenceMode.wiring,
              child: Text(l10n.wiringOccurrence),
            ),
            DropdownMenuItem(
              value: OccurrenceMode.reference,
              child: Text(l10n.referenceOccurrenceNoWires),
            ),
          ],
          onChanged: (v) => mode = v!,
        ),
        Text(l10n.anotherOccurrenceDoesNotIncreaseQuantitiesIn),
      ],
    );
  }
}

Future<void> editPorts(
  BuildContext context,
  EditorController app,
  Device device,
) {
  final sheetId =
      app.project.pages.firstWhere((s) => s.deviceById(device.id) != null).id;
  return showDocumentEditorDialog(
    context,
    app,
    (generation) => _PortsDialog(app, device, sheetId, generation),
  );
}

class _TerminalDraft {
  _TerminalDraft(String name, String signal)
    : name = TextEditingController(text: name),
      signal = TextEditingController(text: signal);
  final TextEditingController name, signal;
  void dispose() {
    name.dispose();
    signal.dispose();
  }
}

class _PortDraft {
  _PortDraft(
    this.portId,
    this.terminalId,
    this.terminal,
    this.side,
    double fraction, {
    this.labelSide,
    String? pointName,
  }) : pointName =
           pointName == null ? null : TextEditingController(text: pointName),
       fraction = TextEditingController(text: decimal(fraction));
  final String portId;
  final PortSide? labelSide;
  String terminalId;
  _TerminalDraft terminal;
  final TextEditingController? pointName;
  final TextEditingController fraction;
  double? get parsedFraction =>
      double.tryParse(fraction.text.replaceAll(',', '.'));
  TextEditingController get name => pointName ?? terminal.name;
  TextEditingController get signal => terminal.signal;
  PortSide side;
  void dispose() {
    pointName?.dispose();
    fraction.dispose();
  }
}

class _PortsDialog extends StatefulWidget {
  const _PortsDialog(this.app, this.device, this.sheetId, this.generation);
  final EditorController app;
  final Device device;
  final String sheetId;
  final int generation;
  @override
  State<_PortsDialog> createState() => _PortsDialogState();
}

class _PortsDialogState extends State<_PortsDialog> {
  late final component = widget.app.componentFor(widget.device);
  late final electrical = component.electrical!;
  late final function = electrical.functionById(widget.device.functionId)!;
  late final cutout = isBlockCutout(widget.device, function);
  late final functionName = TextEditingController(text: function.name);
  late final nodeSignal = TextEditingController(
    text:
        electrical
            .terminalById(function.terminalIds.firstOrNull ?? '')
            ?.signal ??
        '',
  );
  late final width = TextEditingController(
    text: decimal(geometryFor(widget.device).width),
  );
  late final height = TextEditingController(
    text: decimal(geometryFor(widget.device).height),
  );
  late final rows = [
    for (final p in geometryFor(widget.device).ports) _draft(p.id),
  ];
  final removed = <_PortDraft>[];
  final terminalDrafts = <String, _TerminalDraft>{};
  String? error;
  _TerminalDraft _terminalDraft(String id) =>
      terminalDrafts.putIfAbsent(id, () {
        final terminal = electrical.terminalById(id);
        return _TerminalDraft(
          terminal?.designation ?? '',
          terminal?.signal ?? '',
        );
      });
  _PortDraft _draft(String portId) {
    final id = terminalIdFor(widget.device, portId)!;
    final blockPort =
        widget.device.symbol is PortBlockSpec
            ? (widget.device.symbol as PortBlockSpec).ports.firstWhere(
              (p) => p.id == portId,
            )
            : null;
    return _PortDraft(
      portId,
      id,
      _terminalDraft(id),
      blockPort?.side ?? PortSide.left,
      blockPort?.fraction ?? .5,
      labelSide: blockPort?.labelSide,
      pointName: component.terminal?.connectionPoints[portId],
    );
  }

  String _newTerminal() {
    final id = newId('terminal');
    _terminalDraft(id).name.text = ElectricalModel.nextTerminalDesignation([
      for (final t in electrical.terminals) t.designation,
      for (final row in rows) row.name.text,
    ]);
    return id;
  }

  void _addPort() {
    final id = _newTerminal();
    final fraction = PortBlockSpec.freeFraction([
      for (final row in rows)
        if (row.side == PortSide.left) row.parsedFraction ?? double.nan,
    ]);
    rows.add(
      _PortDraft(
        newId('port'),
        id,
        _terminalDraft(id),
        PortSide.left,
        fraction,
      ),
    );
  }

  @override
  void dispose() {
    for (final row in [...rows, ...removed]) {
      row.dispose();
    }
    for (final draft in terminalDrafts.values) {
      draft.dispose();
    }
    functionName.dispose();
    nodeSignal.dispose();
    width.dispose();
    height.dispose();
    super.dispose();
  }

  void save() {
    try {
      if (!widget.app.isDocumentCurrent(widget.generation)) {
        throw FormatException(l10n.originalProjectIsNoLongerOpen);
      }
      final current = widget.app.project.componentById(component.id);
      final currentDevice = widget.app.project
          .sheetById(widget.sheetId)
          ?.deviceById(widget.device.id);
      if (current == null ||
          currentDevice == null ||
          current.electrical != electrical ||
          currentDevice != widget.device) {
        throw FormatException(
          l10n.functionsOrOccurrencesChangedReopenTheEditor,
        );
      }
      final terminals = {for (final t in electrical.terminals) t.id: t};
      if (component.terminal != null) {
        final terminalId = function.terminalIds.single;
        terminals[terminalId] = terminals[terminalId]!.copyWith(
          signal: nodeSignal.text.trim(),
        );
      } else {
        for (final id in rows.map((r) => r.terminalId).toSet()) {
          final draft = _terminalDraft(id);
          terminals[id] = ComponentTerminal(
            id: id,
            designation: draft.name.text.trim(),
            signal: draft.signal.text.trim(),
          );
        }
      }
      final pointNames = {...?current.terminal?.connectionPoints};
      final ports = <BlockPort>[];
      for (final row in rows) {
        if (component.terminal != null) {
          pointNames[row.portId] = row.name.text.trim();
        }
        final fraction = row.parsedFraction;
        if (fraction == null || !fraction.isFinite) {
          throw EcadException(
            Msg.invalidBlockPortPosition(row.portId),
            code: 'invalid_port_geometry',
          );
        }
        ports.add(
          BlockPort(
            id: row.portId,
            terminalId: row.terminalId,
            side: row.side,
            fraction: fraction,
            labelSide: row.labelSide,
          ),
        );
      }
      final nextFunction = function.copyWith(
        name:
            functionName.text.trim() == function.name
                ? null
                : functionName.text.trim(),
        terminalIds:
            {
              ...function.terminalIds,
              ...rows.map((r) => r.terminalId),
            }.toList(),
      );
      final updated = current.copyWith(
        terminal: current.terminal?.copyWith(connectionPoints: pointNames),
        electrical: ElectricalModel(
          terminals: terminals.values.toList(),
          functions: [
            for (final f in electrical.functions)
              f.id == function.id ? nextFunction : f,
          ],
        ),
      );
      var device = widget.device;
      if (device.symbol case final PortBlockSpec block) {
        final deleted = removed.map((r) => r.portId).toSet();
        device = device.copyWith(
          symbol: PortBlockSpec(
            width: parseDecimal(width.text),
            height: parseDecimal(height.text),
            ports: ports,
          ),
          labels: block.labelsAfterEdit(device.labels, ports),
          manualPorts: ManualPorts(device.manualPorts.ids.difference(deleted)),
        );
      }
      final ok = widget.app.confirmBlockEdit([
        UpdateComponent(updated),
        UpdateDevice(widget.sheetId, device),
      ], () => l10n.terminalsAndFunctionsUpdated);
      if (ok) {
        Navigator.pop(context);
      } else {
        setState(() => error = widget.app.status);
      }
    } catch (e) {
      setState(() => error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) => editorDialog(
    context,
    title: l10n.functionsAndPhysicalTerminals,
    error: error,
    save: save,
    children: [
      formField(l10n.functionName, functionName),
      if (component.terminal != null) formField(l10n.nodeSignal, nodeSignal),
      if (widget.device.symbol is PortBlockSpec)
        Row(
          children: [
            Expanded(child: formField(l10n.blockWidth, width)),
            const SizedBox(width: 12),
            Expanded(child: formField(l10n.blockHeight, height)),
          ],
        ),
      Text(l10n.renamingPreservesTerminalIdentityAndTheConnected),
      if (cutout) Text(l10n.blockCutoutHint),
      for (final (index, row) in rows.indexed)
        Card(
          key: ValueKey(row.portId),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                if (widget.device.symbol is PortBlockSpec)
                  DropdownButtonFormField<String>(
                    itemHeight: null,
                    key: ValueKey('${row.portId}-${row.terminalId}'),
                    initialValue:
                        electrical.terminalById(row.terminalId) == null
                            ? ''
                            : row.terminalId,
                    decoration: InputDecoration(
                      labelText: l10n.terminalIdentity,
                    ),
                    items: [
                      if (!cutout)
                        DropdownMenuItem(
                          value: '',
                          child: Text(l10n.newTerminal),
                        ),
                      for (final t in electrical.terminals)
                        if (!cutout || function.terminalIds.contains(t.id))
                          DropdownMenuItem(
                            value: t.id,
                            child: Text(t.designation),
                          ),
                    ],
                    onChanged:
                        (id) => setState(() {
                          row.terminalId = id!.isEmpty ? _newTerminal() : id;
                          row.terminal = _terminalDraft(row.terminalId);
                        }),
                  ),
                if (widget.device.symbol is PortBlockSpec && rows.length > 1)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: l10n.movePortEarlier,
                        icon: const Icon(Icons.arrow_upward),
                        onPressed:
                            index == 0
                                ? null
                                : () => setState(
                                  () => rows.insert(
                                    index - 1,
                                    rows.removeAt(index),
                                  ),
                                ),
                      ),
                      IconButton(
                        tooltip: l10n.movePortLater,
                        icon: const Icon(Icons.arrow_downward),
                        onPressed:
                            index + 1 == rows.length
                                ? null
                                : () => setState(
                                  () => rows.insert(
                                    index + 1,
                                    rows.removeAt(index),
                                  ),
                                ),
                      ),
                    ],
                  ),
                Row(
                  children: [
                    Expanded(child: formField(l10n.terminalLabel, row.name)),
                    if (component.terminal == null) ...[
                      const SizedBox(width: 12),
                      Expanded(child: formField(l10n.signalLabel, row.signal)),
                    ],
                  ],
                ),
                if (widget.device.symbol is PortBlockSpec)
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<PortSide>(
                          itemHeight: null,
                          initialValue: row.side,
                          decoration: InputDecoration(labelText: l10n.side),
                          items: [
                            for (final side in PortSide.values)
                              DropdownMenuItem(
                                value: side,
                                child: Text(sideLabel(side)),
                              ),
                          ],
                          onChanged: (v) => row.side = v!,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: formField(l10n.edgeFraction01, row.fraction),
                      ),
                      IconButton(
                        tooltip: l10n.removePort,
                        onPressed:
                            () => setState(() {
                              rows.remove(row);
                              removed.add(row);
                            }),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      if (widget.device.symbol is PortBlockSpec && !cutout)
        OutlinedButton.icon(
          onPressed: () => setState(_addPort),
          icon: const Icon(Icons.add),
          label: Text(l10n.addTerminalPort),
        ),
    ],
  );
}

String sideLabel(PortSide side) => switch (side) {
  PortSide.left => l10n.leftLabel,
  PortSide.right => l10n.rightLabel,
  PortSide.top => l10n.topLabel,
  PortSide.bottom => l10n.bottomLabel,
};

Future<void> showMountPlacementDialog(
  BuildContext context,
  EditorController app, {
  Component? component,
}) async {
  final generation = app.documentGeneration;
  final sheetId = app.activeSheetId;
  final layoutId = app.activeLayout?.id;
  final initialProject = app.project;
  final resolver = app.resolver;
  String? id = component?.id;
  final x = TextEditingController(text: '50'),
      y = TextEditingController(text: '50');
  String? error;
  await showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: l10n.placeExistingComponent,
                error: error,
                children: [
                  Text(l10n.centreCoordinatesInMmRequiresKnownWidth),
                  DropdownButtonFormField<String>(
                    itemHeight: null,
                    initialValue: id,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.component),
                    items: [
                      for (final c in initialProject.components.where(
                        (c) =>
                            c.kind == ComponentKind.physical &&
                            c.usage == ComponentUsage.installed,
                      ))
                        DropdownMenuItem(
                          value: c.id,
                          child: Text(
                            '${resolver.fullDesignation(c)} · ${c.description}',
                          ),
                        ),
                    ],
                    onChanged: (v) => id = v,
                  ),
                  formField(l10n.centreXMm, x),
                  formField(l10n.centreYMm, y),
                ],
                saveLabel: l10n.place,
                save: () {
                  try {
                    if (!app.isDocumentCurrent(generation) ||
                        app.activeSheetId != sheetId ||
                        app.activeLayout?.id != layoutId ||
                        !identical(app.project, initialProject)) {
                      throw FormatException(
                        l10n.originalMountingViewIsNoLongerOpen,
                      );
                    }
                    if (app.activeLayout == null) {
                      throw FormatException(
                        l10n.configureAMountingViewOnACabinet,
                      );
                    }
                    if (id == null) {
                      throw FormatException(l10n.chooseAComponent);
                    }
                    final px = parseDecimal(x.text), py = parseDecimal(y.text);
                    if (app.placeComponent(id!, Vec2(px, py))) {
                      Navigator.pop(ctx);
                    } else {
                      refresh(() => error = app.status);
                    }
                  } catch (e) {
                    refresh(() => error = errorText(e));
                  }
                },
              ),
        ),
  );
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    x.dispose();
    y.dispose();
  });
}
