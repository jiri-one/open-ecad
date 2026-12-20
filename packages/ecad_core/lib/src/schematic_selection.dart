// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import 'autoconnect.dart';
import 'catalog.dart';
import 'commands.dart';
import 'graphics.dart';
import 'model.dart';
import 'resolver.dart';
import 'validation.dart';

typedef SchematicCopy =
    ({
      EcadProject preview,
      List<EcadCommand> dependencies,
      Set<String> selectedIds,
    });

class SchematicSelection {
  SchematicSelection(this.data, this.anchor);

  final EcadProject data;
  final Vec2 anchor;
  Sheet get sheet => data.pages.single;

  static List<Component> selectedComponents(
    EcadProject project,
    List<Device> devices,
  ) {
    if (devices.isEmpty) return const [];
    final resolver = ProjectResolver(project);
    final ids = devices.map((d) => d.componentId).toSet();
    final selected = devices.map((d) => d.id).toSet();
    return [
      for (final c in project.components)
        if (ids.contains(c.id))
          if (selected.contains(resolver.mainOccurrence(c.id)?.device.id))
            c
          else
            c.copyWith(
              articleId: null,
              auxiliaryOnly: true,
              procurement: const Procurement(),
              mountingSizeOverrideMm: null,
              note: '',
            ),
    ];
  }

  factory SchematicSelection.capture(
    EcadProject project,
    Sheet sheet,
    Set<String> selectedIds, {
    bool includeSuppliers = false,
  }) {
    if (sheet.type == SheetType.cabinetLayout ||
        sheet.type == SheetType.billOfMaterials) {
      throw const EcadException(
        Msg.clipboardSupportsSchematicsAndGraphicFormsMounting,
        code: 'invalid_sheet_type',
      );
    }
    final devices =
        sheet.devices.where((d) => selectedIds.contains(d.id)).toList();
    final markers =
        sheet.continuations.where((m) => selectedIds.contains(m.id)).toList();
    final corners =
        sheet.corners.where((c) => selectedIds.contains(c.id)).toList();
    final graphics =
        sheet.graphics
            .where(
              (g) =>
                  selectedIds.contains(g.id) && sheet.canEditLayer(g.layerId),
            )
            .toList();
    final ids = {
      for (final d in devices) d.id,
      for (final m in markers) m.id,
      for (final c in corners) c.id,
      for (final g in graphics) g.id,
    };
    final otherIds = selectedIds.difference(ids);
    if (otherIds.isNotEmpty) {
      otherIds.removeAll(AutoConnect.wires(sheet).map((w) => w.id));
    }
    if (otherIds.isNotEmpty) {
      throw const EcadException(
        Msg.theClipboardDoesNotSupportOneOf,
        code: 'stale_selection',
      );
    }
    if (ids.isEmpty) {
      throw EcadException(
        selectedIds.isEmpty
            ? Msg.selectObjectsInTheDrawingFirst
            : Msg.selectWireEnds,
        code: 'selection_required',
      );
    }
    final components = selectedComponents(project, devices);
    if (includeSuppliers &&
        components.any(
          (c) => c.procurement.source == ProcurementSource.included,
        )) {
      final all = {for (final c in project.components) c.id: c};
      final included = components.map((c) => c.id).toSet();
      for (var i = 0; i < components.length; i++) {
        final parent = components[i].procurement.includedInComponentId;
        if (parent != null && included.add(parent))
          components.add(all[parent]!);
      }
    }
    final articleIds = components.map((c) => c.articleId).toSet();
    final stripIds = components.map((c) => c.terminal?.stripId).toSet();
    final linkIds = markers.map((m) => m.linkId).toSet();
    final positions = [
      for (final d in devices) d.position,
      for (final m in markers) m.position,
      for (final c in corners) c.position,
      for (final g in graphics) g.position,
    ];
    final fragment = Sheet(
      id: newId('clipboard-sheet'),
      name: Msg.clipboard.render(),
      number: '1',
      devices: devices,
      continuations: markers,
      corners: corners,
      graphics: graphics,
      drawingLayers: [
        for (final layer in sheet.drawingLayers)
          if (graphics.any((g) => g.layerId == layer.id)) layer,
      ],
      wires:
          sheet.wires
              .where(
                (w) =>
                    ids.contains(w.from.ownerId) && ids.contains(w.to.ownerId),
              )
              .toList(),
    );
    return SchematicSelection(
      EcadProject(
        id: newId('clipboard'),
        name: Msg.clipboard.render(),
        components: components,
        articles:
            project.articles
                .where((a) => articleIds.contains(a.id))
                .map(_cleanArticle)
                .toList(),
        terminalStrips:
            project.terminalStrips
                .where((s) => stripIds.contains(s.id))
                .toList(),
        continuationFormat: project.continuationFormat,
        continuationLinks:
            project.continuationLinks
                .where((l) => linkIds.contains(l.id))
                .toList(),
        pages: [_isolateOpenEnds(sheet, fragment, ids)],
      ),
      Vec2(
        positions.map((p) => p.x).reduce(math.min),
        positions.map((p) => p.y).reduce(math.min),
      ),
    );
  }

  static Sheet _isolateOpenEnds(Sheet source, Sheet fragment, Set<String> ids) {
    if (fragment.devices.isEmpty &&
        fragment.continuations.isEmpty &&
        fragment.corners.isEmpty) {
      return fragment;
    }
    final ends = <WireEndpoint>{};
    final original = <String>{};
    for (final wire in AutoConnect.wires(source)) {
      final from = ids.contains(wire.from.ownerId);
      final to = ids.contains(wire.to.ownerId);
      if (from != to) ends.add(from ? wire.from : wire.to);
      if (wire.isAutomatic && from && to) original.add(wire.id);
    }
    // An omitted body can also expose a ray between two previously free pins.
    for (final wire in AutoConnect.automaticWires(fragment, reserved: ends)) {
      if (!original.contains(wire.id)) ends.addAll([wire.from, wire.to]);
    }
    if (ends.isEmpty) return fragment;
    final open = <String, Set<String>>{};
    for (final ref in ends) {
      final ids = open[ref.ownerId] ??= {};
      if (ref is TerminalRef) ids.add(ref.portId);
      if (ref is CornerRef) ids.add(ref.portId);
    }
    ManualPorts ports(String id, ManualPorts previous) =>
        ManualPorts({...previous.ids, ...open[id]!});
    return fragment.copyWith(
      devices: [
        for (final d in fragment.devices)
          if (open.containsKey(d.id))
            d.copyWith(manualPorts: ports(d.id, d.manualPorts))
          else
            d,
      ],
      corners: [
        for (final c in fragment.corners)
          if (open.containsKey(c.id))
            c.copyWith(manualPorts: ports(c.id, c.manualPorts))
          else
            c,
      ],
      continuations: [
        for (final m in fragment.continuations)
          if (open.containsKey(m.id)) m.copyWith(manualOnly: true) else m,
      ],
    );
  }

  Set<String> get objectIds => {
    for (final d in sheet.devices) d.id,
    for (final m in sheet.continuations) m.id,
    for (final c in sheet.corners) c.id,
    for (final g in sheet.graphics) g.id,
    for (final w in sheet.wires) w.id,
  };

  void _requireTarget(Sheet target, {MountingView? view}) {
    if ((target.type == SheetType.cabinetLayout && view == null) ||
        target.type == SheetType.billOfMaterials ||
        (target.type == SheetType.form &&
            (sheet.devices.isNotEmpty ||
                sheet.continuations.isNotEmpty ||
                sheet.corners.isNotEmpty))) {
      throw const EcadException(
        Msg.thisSheetTypeCannotAcceptTheSelected,
        code: 'invalid_sheet_type',
      );
    }
  }

  DrawingElement _graphicOn(DrawingElement g, Sheet target) =>
      target.canEditLayer(g.layerId)
          ? g
          : (sheet.drawingLayer(g.layerId)?.resolve(g) ?? g).copyWith(
            layerId: target.activeLayerId,
          );

  static void _checkDependencies(EcadProject project, Sheet incoming) {
    // The source anchor can still be occupied until the user picks a destination.
    requireValidProject(
      project.copyWith(
        pages: [
          for (final page in project.pages)
            if (page.id == incoming.id)
              page.copyWith(
                devices: [...page.devices, ...incoming.devices],
                continuations: [
                  ...page.continuations,
                  ...incoming.continuations,
                ],
                corners: [...page.corners, ...incoming.corners],
                graphics: [...page.graphics, ...incoming.graphics],
                wires: [...page.wires, ...incoming.wires],
              )
            else
              page,
        ],
      ),
    );
  }

  SchematicCopy prepareMove(EcadProject project, Sheet target) {
    _requireTarget(target);
    final moved = target.copyWith(
      devices: sheet.devices,
      continuations: sheet.continuations,
      corners: sheet.corners,
      graphics: [for (final g in sheet.graphics) _graphicOn(g, target)],
      wires: sheet.wires,
    );
    _checkDependencies(project, moved);
    return (
      preview: project.copyWith(pages: [moved]),
      dependencies: const <EcadCommand>[],
      selectedIds: objectIds,
    );
  }

  SchematicCopy prepareCopy(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
    bool wholeSheet = false,
  }) {
    final view = wholeSheet ? sheet.mountingView : null;
    _requireTarget(target, view: view);
    final commands = <EcadCommand>[];
    final articles = <Article>[];
    final articleIds = <String, String>{};
    String articleKey(Article a) =>
        jsonEncode(_cleanArticle(a).copyWith(id: '').toJson());
    final catalogue = <String, String>{};
    if (!sameDocument && data.articles.isNotEmpty) {
      for (final item in project.articles) {
        catalogue.putIfAbsent(articleKey(item), () => item.id);
      }
    }
    for (final a in data.articles) {
      final existing = project.articleById(a.id);
      final match =
          sameDocument
              ? (existing != null && articleKey(existing) == articleKey(a)
                  ? existing.id
                  : null)
              : catalogue[articleKey(a)];
      if (match != null) {
        articleIds[a.id] = match;
      } else {
        final copy = a.copyWith(id: newId('article'));
        articles.add(copy);
        commands.add(AddArticle(copy));
        articleIds[a.id] = copy.id;
      }
    }
    final components = <Component>[];
    final strips = <TerminalStrip>[];
    final componentIds = {
      for (final c in data.components) c.id: newId('component'),
    };
    final terminals = {
      for (final c in data.components)
        for (final t in c.electrical?.terminals ?? <ComponentTerminal>[])
          t.id: newId('terminal'),
    };
    final functions = {
      for (final c in data.components)
        for (final f in c.electrical?.functions ?? <ComponentFunction>[])
          f.id: newId('function'),
    };
    final preferred = <String, String>{};
    final reservedNumbers = <String, Set<String>>{};
    for (final c in data.components) {
      if (c.terminal case final t?) {
        (reservedNumbers[t.stripId] ??= {}).add(referenceKey(t.number));
      } else {
        final local =
            c.reference?.localDesignation ??
            c.designation?.split('-').last.trim();
        if (local != null && validReferenceSegment(local))
          preferred[c.id] = local;
      }
    }
    final names = DesignationAllocator(
      project,
      target.structure,
      incoming: [
        ...preferred.values,
        for (final strip in data.terminalStrips)
          strip.reference.localDesignation,
      ],
    );
    String prefix(String? local, String fallback) {
      final letters = local?.replaceFirst(RegExp(r'[0-9]+$'), '');
      return letters != null && letters.isNotEmpty && letters.length <= 58
          ? letters
          : fallback;
    }

    final targetStrips = <String, TerminalStrip>{};
    if (data.terminalStrips.isNotEmpty) {
      final sourceIds = data.terminalStrips.map((s) => s.id).toSet();
      final byName = <String, TerminalStrip>{};
      final scope = target.structure.key;
      // A renamed strip still belongs to its original ID, even if a name was reused.
      for (final strip in project.terminalStrips) {
        if (strip.reference.context.key != scope) continue;
        if (sameDocument && sourceIds.contains(strip.id)) {
          targetStrips[strip.id] = strip;
        } else {
          byName[referenceKey(strip.reference.localDesignation)] = strip;
        }
      }
      for (final source in data.terminalStrips) {
        if (targetStrips.containsKey(source.id)) continue;
        final name = referenceKey(source.reference.localDesignation);
        var strip = byName.remove(name);
        if (strip == null) {
          strip = TerminalStrip(
            id: newId('strip'),
            reference: ComponentReference(
              context: target.structure,
              localDesignation: names.take(
                prefix(source.reference.localDesignation, 'X'),
                preferred: source.reference.localDesignation,
              ),
            ),
          );
          strips.add(strip);
          commands.add(AddTerminalStrip(strip));
        }
        targetStrips[source.id] = strip;
      }
    }
    final firstDevices = <String, Device>{};
    for (final d in sheet.devices) {
      firstDevices.putIfAbsent(d.componentId, () => d);
    }
    for (final c in data.components) {
      TerminalAssignment? terminal;
      if (c.terminal case final source?) {
        final strip = targetStrips[source.stripId]!;
        terminal = source.copyWith(
          stripId: strip.id,
          number: names.takeTerminal(
            strip,
            preferred: source.number,
            reserved: reservedNumbers[source.stripId]!,
          ),
        );
      }
      final kind = firstDevices[c.id]?.kind;
      final fallback =
          kind == null ? 'A' : SymbolCatalog.definitionFor(kind).prefix;
      final copy = c.copyWith(
        id: componentIds[c.id],
        designation: null,
        reference:
            terminal == null &&
                    (c.kind == ComponentKind.physical || c.designation != null)
                ? ComponentReference(
                  context: target.structure,
                  localDesignation: names.take(
                    prefix(preferred[c.id], fallback),
                    preferred: preferred[c.id],
                  ),
                )
                : null,
        terminal: terminal,
        articleId: articleIds[c.articleId],
        procurement: Procurement(
          source: c.procurement.source,
          includedInComponentId:
              componentIds[c.procurement.includedInComponentId] ??
              c.procurement.includedInComponentId,
        ),
        electrical:
            c.electrical == null
                ? null
                : ElectricalModel(
                  terminals: [
                    for (final t in c.electrical!.terminals)
                      t.copyWith(id: terminals[t.id]),
                  ],
                  functions: [
                    for (final f in c.electrical!.functions)
                      f.copyWith(
                        id: functions[f.id],
                        terminalIds:
                            f.terminalIds.map((id) => terminals[id]!).toList(),
                      ),
                  ],
                ),
      );
      components.add(copy);
      commands.add(AddComponent(copy));
    }
    MountingLayout? layout;
    if (view != null) {
      final original = data.mountingLayoutById(view.layoutId)!;
      layout = original.copyWith(
        id: newId('layout'),
        surfaceComponentId: componentIds[original.surfaceComponentId],
        placements: [
          for (final placement in original.placements)
            placement.copyWith(
              id: newId('placement'),
              componentId: componentIds[placement.componentId]!,
            ),
        ],
      );
      commands.add(AddMountingLayout(layout));
    }
    final links = <ContinuationLink>[];
    final linkIds = <String, String>{};
    final labels = project.continuationLinks.map((l) => l.key).toSet();
    for (final link in data.continuationLinks) {
      // Reusing the link would wire the new sheet to the original circuit.
      if (!wholeSheet &&
          sameDocument &&
          project.continuationLinkById(link.id) != null) {
        linkIds[link.id] = link.id;
      } else {
        var label = link.label;
        for (var n = 2; labels.contains(link.copyWith(label: label).key); n++) {
          label =
              '${link.label.substring(0, math.min(link.label.length, 180))} ($n)';
        }
        labels.add(link.copyWith(label: label).key);
        final copy = link.copyWith(id: newId('link'), label: label);
        links.add(copy);
        commands.add(AddContinuationLink(copy));
        linkIds[link.id] = copy.id;
      }
    }
    final ids = {
      for (final d in sheet.devices) d.id: newId('device'),
      for (final m in sheet.continuations) m.id: newId('marker'),
      for (final c in sheet.corners) c.id: newId('corner'),
      for (final g in sheet.graphics) g.id: newId('graphic'),
      for (final w in sheet.wires) w.id: newId('wire'),
    };
    WireEndpoint endpoint(WireEndpoint e) => switch (e) {
      TerminalRef e => TerminalRef(
        deviceId: ids[e.deviceId]!,
        portId: e.portId,
      ),
      ContinuationRef e => ContinuationRef(markerId: ids[e.markerId]!),
      CornerRef e => CornerRef(cornerId: ids[e.cornerId]!, portId: e.portId),
    };
    final cloned = Sheet(
      id: target.id,
      name: target.name,
      number: target.number,
      type: target.type,
      mountingView: view?.copyWith(layoutId: layout!.id),
      devices: [
        for (final d in sheet.devices)
          d.copyWith(
            id: ids[d.id],
            componentId: componentIds[d.componentId],
            functionId: functions[d.functionId],
            symbol: switch (d.symbol) {
              BuiltinSymbolSpec s => BuiltinSymbolSpec(
                kind: s.kind,
                bindings: s.bindings.map((k, v) => MapEntry(k, terminals[v]!)),
              ),
              TerminalSymbolSpec s => s.copyWith(
                terminalId: terminals[s.terminalId]!,
              ),
              PortBlockSpec s => s.copyWith(
                ports: [
                  for (final p in s.ports)
                    p.copyWith(terminalId: terminals[p.terminalId]),
                ],
              ),
            },
          ),
      ],
      continuations: [
        for (final m in sheet.continuations)
          m.copyWith(id: ids[m.id], linkId: linkIds[m.linkId]),
      ],
      corners: [for (final c in sheet.corners) c.copyWith(id: ids[c.id]!)],
      drawingLayers: target.drawingLayers,
      graphics: [
        for (final g in sheet.graphics)
          (wholeSheet ? g : _graphicOn(g, target)).copyWith(id: ids[g.id]),
      ],
      wires: [
        for (final w in sheet.wires)
          w.copyWith(
            id: ids[w.id]!,
            from: endpoint(w.from),
            to: endpoint(w.to),
          ),
      ],
    );
    final preview = EcadProject(
      id: 'clipboard-preview',
      name: Msg.clipboard.render(),
      components: components,
      articles: [
        for (final id in articleIds.values.toSet())
          project.articleById(id) ?? articles.firstWhere((a) => a.id == id),
      ],
      terminalStrips: targetStrips.values.toList(),
      continuationFormat: project.continuationFormat,
      continuationLinks: [
        for (final id in linkIds.values.toSet())
          project.continuationLinkById(id) ??
              links.firstWhere((l) => l.id == id),
      ],
      mountingLayouts: [if (layout != null) layout],
      pages: [cloned],
    );
    _checkDependencies(
      project.copyWith(
        components: [...project.components, ...components],
        terminalStrips: [...project.terminalStrips, ...strips],
        articles: [...project.articles, ...articles],
        continuationLinks: [...project.continuationLinks, ...links],
      ),
      cloned,
    );
    return (
      preview: preview,
      dependencies: commands,
      selectedIds: ids.values.toSet(),
    );
  }
}

Article _cleanArticle(Article a) => a.copyWith(note: '', sourceUrl: null);

List<EcadCommand> insertSchematicObjects(Sheet source, Vec2 delta) => [
  for (final d in source.devices)
    AddDevice(source.id, d.copyWith(position: d.position + delta)),
  for (final m in source.continuations)
    AddContinuationMarker(source.id, m.copyWith(position: m.position + delta)),
  for (final c in source.corners)
    AddConnectionCorner(source.id, c.copyWith(position: c.position + delta)),
  if (source.graphics.isNotEmpty)
    AddGraphics(source.id, [
      for (final g in source.graphics) g.copyWith(position: g.position + delta),
    ]),
  for (final w in source.wires)
    AddWire(
      source.id,
      w.copyWith(
        waypoints: w.waypoints.map((p) => p + delta).toList(),
        fromLeadLimit: w.fromLeadLimit,
        toLeadLimit: w.toLeadLimit,
      ),
    ),
];

class SchematicConnections {
  SchematicConnections(this.target, Sheet incoming)
    : _expected = {
        ...AutoConnect.wires(target).map(_connection),
        ...AutoConnect.wires(incoming).map(_connection),
      };

  final Sheet target;
  final Set<(String, WireEndpoint, WireEndpoint)> _expected;

  static (String, WireEndpoint, WireEndpoint) _connection(Wire wire) => (
    wire.id,
    wire.from,
    wire.to,
  );

  bool _matches(Sheet candidate) {
    final wires = AutoConnect.wires(candidate);
    return wires.length == _expected.length &&
        wires.every((wire) => _expected.contains(_connection(wire)));
  }

  bool allows(Iterable<EcadCommand> added) => _matches(
    target.copyWith(
      devices: [
        ...target.devices,
        ...added.whereType<AddDevice>().map((c) => c.device),
      ],
      continuations: [
        ...target.continuations,
        ...added.whereType<AddContinuationMarker>().map((c) => c.marker),
      ],
      corners: [
        ...target.corners,
        ...added.whereType<AddConnectionCorner>().map((c) => c.corner),
      ],
      wires: [
        ...target.wires,
        ...added.whereType<AddWire>().map((c) => c.wire),
      ],
    ),
  );

  void validate(EcadProject candidate) {
    // The engine can split an existing wire when it inserts a corner.
    final sheet = candidate.sheetById(target.id);
    if (sheet == null || !_matches(sheet)) {
      throw const EcadException(
        Msg.pasteWiringConflict,
        code: 'paste_wiring_conflict',
      );
    }
  }
}
