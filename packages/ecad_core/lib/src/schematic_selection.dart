// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import 'autoconnect.dart';
import 'article_relations.dart';
import 'catalog.dart';
import 'cable_assignments.dart';
import 'physical_connections.dart';
import 'commands.dart';
import 'continuations.dart';
import 'graphics.dart';
import 'model.dart';
import 'property_transfer.dart';
import 'resolver.dart';
import 'routing.dart';
import 'sheet_routing.dart';
import 'validation.dart';
import 'wire_numbering.dart';

typedef SchematicCopy =
    ({
      EcadProject preview,
      EcadProject destination,
      List<EcadCommand> dependencies,
      Set<String> selectedIds,
    });

final class _BlockTransfer {
  final commands = <DefineBlock>[];
  final definitions = <BlockDefinition>[];
  final _ids = <String, String>{};
  String revision(String id) => _ids[id] ?? id;

  _BlockTransfer(EcadProject project, EcadProject source, Sheet sheet) {
    final incoming = source.blockDefinitions;
    if (incoming.isEmpty) return;
    final pinned = {for (final b in sheet.blocks) b.revisionId};
    final active = project.latestBlocks;
    final index = BlockTransferIndex(project);
    final additions = <BlockDefinition>[];
    final targets = index.targetsFor(incoming, pinned: pinned);
    final missing = {
      for (final d in incoming)
        if (pinned.contains(d.revisionId) && !index.contains(d)) d.variantId,
    };
    for (final d in incoming) {
      if (!pinned.contains(d.revisionId) &&
          (!missing.contains(d.variantId) || targets.containsKey(d.variantId)))
        continue;
      final imported = index.resolve(d, adopt: targets[d.variantId]);
      final current = active[imported.variantId];
      if (current != null && current.familyId != imported.familyId)
        throw EcadException(
          Msg.blockNameConflict(d.name),
          code: 'block_name_conflict',
        );
      if (current != null && !pinned.contains(d.revisionId)) continue;
      _ids[d.revisionId] = imported.revisionId;
      definitions.add(imported);
      if (!index.contains(imported)) additions.add(imported);
    }
    // A pinned revision can have the name of a different active variant.
    final latest = {for (final d in source.latestBlocks.values) d.revisionKey};
    for (final d in additions) {
      if (active.containsKey(d.variantId) || !latest.contains(d.revisionKey))
        continue;
      if (project.blockConflictFor(d) != null)
        throw EcadException(
          Msg.blockNameConflict(d.name),
          code: 'block_name_conflict',
        );
      commands.add(DefineBlock(d));
      active[d.variantId] = d;
    }
    for (final d in additions) {
      final current = active[d.variantId] ?? (throw invalidBlock);
      if (current != d)
        commands.add(
          DefineBlock(d, basedOn: current.revisionId, historical: true),
        );
    }
  }
}

final class CableSelection {
  CableSelection(EcadProject project, Sheet sheet, [Set<String>? ids]) {
    for (final g in sheet.graphics) {
      if (g.cableId != null && (ids == null || ids.contains(g.id)))
        cables.add(g.cableId!);
    }
    late final paths = PhysicalConnections(sheet);
    for (final component in project.components) {
      final spec = component.cable;
      if (spec == null) continue;
      for (final row in spec.rows) {
        final link = row.connection;
        if (link == null) continue;
        final path = paths.ofWire(link.wireId);
        if (path == null || !link.joins(path.from, path.to)) continue;
        if (ids != null &&
            path.steps.any(
              (step) =>
                  !ids.contains(step.from.ownerId) ||
                  !ids.contains(step.to.ownerId),
            ))
          continue;
        cables.add(component.id);
        _complete.add(row.id);
      }
    }
  }

  final cables = <String>{};
  final _complete = <String>{};

  Component restrict(Component c) {
    final spec = c.cable;
    if (spec == null || spec.cores == null) return c;
    return c.copyWith(
      cable: spec.copyWith(
        cores: CableCores([
          for (final row in spec.rows)
            if (_complete.contains(row.id)) row else row.assign(null),
        ]),
      ),
    );
  }
}

class SchematicSelection {
  SchematicSelection(
    this.data,
    this.anchor, {
    Map<String, String> pairs = const {},
  }) : pairs = Map.unmodifiable(pairs) {
    if (pairs.isEmpty) return;
    final links = _pairedLinks(data);
    final markers = {
      for (final m in sheet.continuations)
        if (links.contains(m.linkId)) m.id: m.linkId,
    };
    final used = <String>{};
    for (final MapEntry(key: a, value: b) in pairs.entries) {
      if (!markers.containsKey(a) ||
          markers[a] != markers[b] ||
          !used.add(a) ||
          !used.add(b)) {
        throw const EcadException(
          Msg.invalidClipboardPair,
          code: 'invalid_schema',
        );
      }
    }
  }

  static Set<String> _pairedLinks(EcadProject project) => {
    for (final link in project.continuationLinks)
      if (link.mode == ContinuationMode.pairs) link.id,
  };

  final Map<String, String> pairs;
  final EcadProject data;
  final Vec2 anchor;
  Sheet get sheet => data.pages.single;

  static List<CustomSymbol> selectedSymbols(
    EcadProject project,
    List<Device> devices,
  ) {
    final keys = {for (final d in devices) d.snapshot?.key};
    return [
      for (final s in project.customSymbols)
        if (keys.contains(s.key)) s,
    ];
  }

  static Set<String> selectedRevisions(
    EcadProject project,
    List<BlockInstance> blocks,
  ) {
    if (blocks.isEmpty) return const {};
    final revisions = blocks.map((b) => b.revisionId).toSet();
    final active = project.latestBlocks;
    for (final d in project.blockDefinitions) {
      if (revisions.contains(d.revisionId)) {
        revisions.add(active[d.variantId]!.revisionId);
      }
    }
    return revisions;
  }

  static List<BlockDefinition> selectedBlocks(
    EcadProject project,
    List<BlockInstance> blocks,
  ) {
    final revisions = selectedRevisions(project, blocks);
    return [
      for (final d in project.blockDefinitions)
        if (revisions.contains(d.revisionId)) d.portable,
    ];
  }

  static Iterable<String> blockArticles(
    List<BlockDefinition> definitions,
    List<BlockInstance> blocks,
  ) sync* {
    final parameters = {
      for (final d in definitions) d.revisionId: d.parameters,
    };
    for (final b in blocks) {
      for (final p in parameters[b.revisionId] ?? const <BlockParameter>[]) {
        if (p.type != BlockValue.article) continue;
        if (b.values[p.key] case final String id when id.isNotEmpty) yield id;
      }
    }
  }

  static Set<String> blockComponents(
    EcadProject project,
    List<BlockInstance> blocks,
  ) {
    if (blocks.isEmpty) return const {};
    final owned = {for (final b in blocks) ...b.ids.values};
    return {
      for (final c in project.components)
        if (owned.contains(c.id)) c.id,
    };
  }

  static List<Component> selectedComponents(
    EcadProject project,
    List<Device> devices, {
    bool includeSuppliers = false,
    Set<String> requiredComponents = const {},
    Set<String> existingComponents = const {},
  }) {
    if (devices.isEmpty && requiredComponents.isEmpty) return const [];
    final resolver = ProjectResolver(project);
    final ids = devices.map((d) => d.componentId).toSet();
    final selected = devices.map((d) => d.id).toSet();
    final occurrences = <String, List<DeviceOccurrence>>{};
    if (ids.isNotEmpty) {
      for (final page in project.pages) {
        for (final device in page.devices) {
          if (!ids.contains(device.componentId)) continue;
          (occurrences[device.componentId] ??= []).add((
            sheet: page,
            device: device,
          ));
        }
      }
    }
    final full = {
      ...requiredComponents,
      // Every wired level belongs to the physical terminal even when the main symbol is elsewhere.
      for (final d in devices)
        if (d.mode == OccurrenceMode.wiring &&
            resolver.components[d.componentId]?.terminal != null)
          d.componentId,
      for (final MapEntry(key: id, value: views) in occurrences.entries)
        if (selected.contains(
          resolver
              .chooseMainOccurrence(resolver.components[id], views)
              .device
              .id,
        ))
          id,
    };
    final pending = full.toList();
    // A previously visited symbol may need its whole supply chain as a cable end.
    final cableItems = <String>{};
    void includeCableItem(String? id) {
      if (id != null && !existingComponents.contains(id) && cableItems.add(id))
        pending.add(id);
    }

    for (var i = 0; i < pending.length; i++) {
      final id = pending[i];
      final c = resolver.components[id];
      if (c == null) continue;
      if (c.procurement.includedInComponentId case final owner?
          when !existingComponents.contains(owner)) {
        if (cableItems.contains(id) ||
            c.cable != null ||
            resolver.components[owner]?.cable != null) {
          includeCableItem(owner);
        } else if ((includeSuppliers || ids.contains(owner)) &&
            full.add(owner)) {
          pending.add(owner);
        }
      }
      if (c.cable case final cable?) {
        for (final end in [cable.from, cable.to]) {
          includeCableItem(end.componentId);
          includeCableItem(end.glandComponentId);
        }
      }
    }
    full.addAll(cableItems);
    final propertySources = {
      for (final d in devices)
        if (!full.contains(d.componentId))
          if (resolver.articles[resolver
                  .components[d.componentId]
                  ?.valueArticleId]
              case final article?)
            if (needsPropertyArticle(project.propertyBook, d, article))
              d.componentId,
    };
    return [
      for (final c in project.components)
        if (full.contains(c.id))
          c
        else if (ids.contains(c.id))
          c.copyWith(
            articleId: null,
            propertyArticleId:
                propertySources.contains(c.id) ? c.valueArticleId : null,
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
    bool preserveBlocks = true,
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
    final blocks =
        preserveBlocks
            ? sheet.selectedBlocks(ids).toList()
            : const <BlockInstance>[];
    final definitions = selectedBlocks(project, blocks);
    final selectedCables = CableSelection(project, sheet, ids);
    final components =
        selectedComponents(
          project,
          devices,
          includeSuppliers: includeSuppliers,
          requiredComponents: {
            ...blockComponents(project, blocks),
            ...selectedCables.cables,
          },
        ).map(selectedCables.restrict).toList();
    final articleIds = ArticleRelations(
      project,
    ).usedBy(components, extra: blockArticles(definitions, blocks));
    final stripIds = components.map((c) => c.terminal?.stripId).toSet();
    final linkIds = markers.map((m) => m.linkId).toSet();
    final pairs = <String, String>{};
    if (markers.isNotEmpty) {
      final paired = _pairedLinks(project);
      late final index = ContinuationIndex(project);
      for (final marker in markers) {
        if (!paired.contains(marker.linkId)) continue;
        final partner = index.counterparts(marker).singleOrNull?.marker.id;
        if (partner != null &&
            ids.contains(partner) &&
            marker.id.compareTo(partner) < 0) {
          pairs[marker.id] = partner;
        }
      }
    }
    final positions = [
      for (final d in devices) d.position,
      for (final m in markers) m.position,
      for (final c in corners) c.position,
      for (final g in graphics) g.position,
    ];
    final layers = {
      ...captionLayerIds(project.propertyBook, devices),
      for (final g in graphics) g.layerId,
    };
    final fragment = Sheet(
      id: newId('clipboard-sheet'),
      name: Msg.clipboard.render(),
      number: '1',
      blocks: blocks,
      type: sheet.lineSourceId == null ? SheetType.multiLine : sheet.type,
      lineSourceId: devices.isEmpty ? null : sheet.lineSourceId,
      devices: devices,
      continuations: markers,
      corners: corners,
      graphics: [
        for (final g in graphics)
          if (g.lineEnds case final ends?
              when !ids.contains(ends.from.deviceId) ||
                  !ids.contains(ends.to.deviceId))
            g.copyWith(lineEnds: null)
          else
            g,
      ],
      drawingLayers: [
        for (final layer in sheet.drawingLayers)
          if (layers.contains(layer.id)) layer,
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
        documentLanguage: project.documentLanguage,
        propertyBook: selectedProperties(
          project,
          components,
          articleIds,
          devices,
        ),
        name: Msg.clipboard.render(),
        wireNumbers:
            project.wireNumbers != null &&
                    AutoConnect.wires(sheet).any(
                      (w) =>
                          ids.contains(w.from.ownerId) &&
                          ids.contains(w.to.ownerId) &&
                          WireNumbering(project).bindingFor(w.id) != null,
                    )
                ? WireNumberBook.empty()
                : null,
        blockDefinitions: definitions,
        customSymbols: selectedSymbols(project, devices),
        components: components,
        articles:
            project.articles
                .where((a) => articleIds.contains(a.id))
                .map(_cleanArticle)
                .toList(),
        electricalLinks: project.electricalLinks.selected(
          components,
          terminals: {
            for (final device in devices)
              if (device.mode == OccurrenceMode.wiring)
                ...boundTerminals(device),
          },
        ),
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
      pairs: pairs,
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
    return _manualEnds(fragment, ends);
  }

  static Sheet _manualEnds(Sheet fragment, Set<WireEndpoint> ends) {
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

  SchematicSelection forBlock(
    EcadProject project,
    List<BlockParameter> parameters, {
    SchematicSelection? previous,
  }) {
    final catalogue = <String, Article>{
      for (final a in project.articles) a.id: a,
      for (final a in data.articles) a.id: a,
      if (previous != null)
        for (final a in previous.data.articles) a.id: a,
    };
    final stored = ArticleRelations(
      data.copyWith(articles: catalogue.values.toList()),
    ).usedBy(
      data.components,
      extra:
          parameters
              .where((p) => p.type == BlockValue.article)
              .map((p) => p.initial)
              .whereType<String>(),
    );
    return SchematicSelection(
      data.copyWith(
        blockDefinitions: const [],
        pages: [sheet.copyWith(blocks: const [])],
        components: [for (final c in data.components) c.copyWith(note: '')],
        articles: [
          for (final a in catalogue.values)
            if (stored.contains(a.id)) _cleanArticle(a),
        ],
      ),
      anchor,
      pairs: pairs,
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

  static EcadProject withIncoming(EcadProject project, Sheet incoming) =>
      EcadProject.sheetRevision(
        project,
        project.revision,
        wireNumbers: null,
        pages: [
          for (final page in project.pages)
            if (page.id == incoming.id)
              page.copyWith(
                drawingLayers: incoming.drawingLayers,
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
      );

  SchematicCopy prepareBlock(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
    Map<String, String> propertyMapping = const {},
    Map<String, String>? memberIds,
    Map<String, String>? mappedArticles,
  }) =>
      prepareBlockSteps(
        project,
        target,
        sameDocument: sameDocument,
        propertyMapping: propertyMapping,
        memberIds: memberIds,
        mappedArticles: mappedArticles,
      ).last!;

  Iterable<SchematicCopy?> prepareBlockSteps(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
    Map<String, String> propertyMapping = const {},
    Map<String, String>? memberIds,
    Map<String, String>? mappedArticles,
  }) sync* {
    for (final _ in validateProjectStructure(data)) {
      yield null;
    }
    yield* SheetRouting(sheet).prepareGeometry();
    for (final _ in AutoConnect.prepare(sheet)) {
      yield null;
    }
    final free = SheetRouting(sheet).ports.keys.toSet();
    for (final wire in AutoConnect.wires(sheet)) {
      free.remove(wire.from);
      free.remove(wire.to);
    }
    final paired = _pairedLinks(data);
    var fragment = _manualEnds(sheet, free);
    if (paired.isNotEmpty) {
      fragment = fragment.copyWith(
        continuations: [
          for (final m in fragment.continuations)
            if (paired.contains(m.linkId))
              m.copyWith(pairGroup: pairs[m.id] ?? m.id)
            else
              m,
        ],
      );
    }
    final isolated = data.copyWith(
      blockDefinitions: const [],
      pages: [fragment.copyWith(blocks: const [])],
    );
    // Sharing a continuation with the source would join two copies electrically.
    yield* SchematicSelection(isolated, anchor)._copySteps(
      project,
      target,
      sameDocument: sameDocument,
      independentLinks: true,
      propertyMapping: propertyMapping,
      memberIds: memberIds,
      mappedArticles: mappedArticles,
    );
  }

  PropertyTransfer transferTo(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
  }) => PropertyTransfer(
    data.propertyBook,
    project.propertyBook,
    sameDocument: sameDocument,
    sourceSheet: sheet,
    targetSheet: target,
  );

  Iterable<UpdateComponent> cutConnections(
    EcadProject project, {
    bool restore = false,
  }) sync* {
    for (final source in data.components) {
      final links = {
        for (final row in source.cable?.rows ?? const <CableCore>[])
          if (row.connection != null) row.id: row.connection!,
      };
      if (links.isEmpty) continue;
      final c = project.componentById(source.id);
      final spec = c?.cable;
      if (c == null ||
          spec == null ||
          !spec.rows.map((r) => r.id).toSet().containsAll(links.keys))
        throw const EcadException(
          Msg.cableStaleWire,
          code: 'stale_core_connection',
        );
      final rows = <CableCore>[];
      for (final row in spec.rows) {
        if (!links.containsKey(row.id)) {
          rows.add(row);
          continue;
        }
        if (restore && row.connection != null)
          throw const EcadException(
            Msg.cableWireTaken,
            code: 'wire_already_assigned',
          );
        rows.add(row.assign(restore ? links[row.id] : null));
      }
      yield UpdateComponent(
        c.copyWith(cable: spec.copyWith(cores: CableCores(rows))),
      );
    }
  }

  SchematicCopy prepareMove(
    EcadProject project,
    Sheet target, {
    Map<String, String> propertyMapping = const {},
  }) {
    _requireTarget(target);
    final transfer = transferTo(project, target, sameDocument: true);
    final properties = transfer.resolve(propertyMapping);
    final link = _lineSource(target);
    final blockTransfer = _BlockTransfer(project, data, sheet);
    final destination = _destination(target, properties.layers, link);
    final moved = destination.copyWith(
      lineSourceId: link,
      blocks: [
        for (final b in sheet.blocks)
          b.copyWith(revisionId: blockTransfer.revision(b.revisionId)),
      ],
      devices: [
        for (final d in sheet.devices)
          d.copyWith(
            properties: d.properties.remap(properties.ids),
            captionOverride: transfer.copiedLayout(
              d,
              properties.ids,
              properties.layers.ids,
            ),
          ),
      ],
      continuations: sheet.continuations,
      corners: sheet.corners,
      graphics: [
        for (final g in sheet.graphics)
          _graphicOn(link == null ? g.copyWith(lineEnds: null) : g, target),
      ],
      wires: sheet.wires,
    );
    final restore = cutConnections(project, restore: true).toList();
    final restored = {
      for (final edit in restore) edit.component.id: edit.component,
    };
    final next = project.copyWith(
      propertyBook: properties.book,
      components:
          restore.isEmpty
              ? null
              : [for (final c in project.components) restored[c.id] ?? c],
    );
    requireValidProject(withIncoming(next, moved));
    return (
      preview: next.copyWith(
        pages: [moved],
        wireNumbers: null,
        blockDefinitions: blockTransfer.definitions,
      ),
      destination: next,
      dependencies: <EcadCommand>[
        ...blockTransfer.commands,
        ...restore,
        if (!identical(properties.book, project.propertyBook))
          SetPropertyBook(properties.book),
        if (!identical(target, destination)) UpdateSheet(destination),
      ],
      selectedIds: objectIds,
    );
  }

  SchematicCopy prepareMountingCopy(
    EcadProject project,
    Sheet target,
    MountingLayout destination, {
    required bool sameDocument,
    required Set<String> cableEnclosures,
    required Set<String> cableSurfaces,
    Map<String, String> propertyMapping = const {},
  }) {
    final source = data.mountingLayouts.single;
    final supports = <String, String?>{};
    void bind(String? id, String? targetId) {
      if (id == null) return;
      supports[id] =
          supports.containsKey(id) && supports[id] != targetId
              ? null
              : targetId;
    }

    bind(source.enclosureComponentId, destination.enclosureComponentId);
    bind(source.surfaceComponentId, destination.surfaceComponentId);
    if (sameDocument) {
      for (final face in project.mountingLayouts) {
        for (final id in [face.enclosureComponentId, face.surfaceComponentId]) {
          if (id != null) supports.putIfAbsent(id, () => id);
        }
      }
      // A face deleted after copying must not turn a cable target into a new part.
      for (final id in cableEnclosures.followedBy(cableSurfaces)) {
        supports.putIfAbsent(id, () => null);
      }
    } else {
      for (final id in cableEnclosures) {
        bind(id, destination.enclosureComponentId);
      }
      for (final id in cableSurfaces) {
        bind(id, destination.surfaceComponentId);
      }
    }

    final items = SchematicSelection.selectedComponents(
      data,
      const [],
      includeSuppliers: true,
      requiredComponents: {
        ...source.stockIds,
        for (final p in source.placements) p.componentId,
      },
      existingComponents: supports.keys.toSet(),
    );
    const conflict = EcadException(
      Msg.mountingSupplyConflict,
      code: 'mounting_supply_conflict',
    );
    final references = <String, EcadException>{};
    for (final item in items) {
      if (item.procurement.includedInComponentId case final id?) {
        references.putIfAbsent(id, () => conflict);
      }
      if (item.cable case final cable?) {
        final name = item.designation ?? item.id;
        for (final (end, message) in [
          (cable.from, Msg.mountingCableStartConflict(name)),
          (cable.to, Msg.mountingCableEndConflict(name)),
        ]) {
          for (final id in [end.componentId, end.glandComponentId]) {
            if (id == null) continue;
            references[id] = EcadException(
              message,
              code: 'mounting_cable_conflict',
            );
          }
        }
      }
    }
    final copies = {for (final item in items) item.id};
    final existing = ProjectResolver(project).components;
    final remap = <String, String>{};
    final claimed = <String, EcadException>{};
    for (final MapEntry(key: id, value: error) in references.entries) {
      if (copies.contains(id)) {
        if (supports.containsKey(id)) throw error;
        continue;
      }
      final targetId = supports[id];
      if (targetId == null || existing[targetId]?.canBeCabinetPart != true) {
        throw error;
      }
      if (claimed[targetId] case final previous?) {
        throw error == conflict ? previous : error;
      }
      claimed[targetId] = error;
      remap[id] = targetId;
    }
    final used = ArticleRelations(data).usedBy(items);
    final stripped = data.copyWith(
      components: items,
      articles: [
        for (final a in data.articles)
          if (used.contains(a.id)) a,
      ],
    );
    final copy = SchematicSelection(stripped, anchor).prepareCopy(
      project,
      target,
      wholeSheet: true,
      sameDocument: sameDocument,
      propertyMapping: propertyMapping,
      existingComponents: remap,
    );
    if (remap.isEmpty) return copy;
    final merged = project.copyWith(
      components: [...project.components, ...copy.preview.components],
      articles: [
        ...project.articles,
        for (final command in copy.dependencies.whereType<AddArticles>())
          ...command.articles,
      ],
    );
    final included = ArticleRelations(merged).includedPieces(merged.components);
    for (final item in copy.preview.components) {
      final owner = item.procurement.includedInComponentId;
      if (owner == null || !remap.containsValue(owner)) continue;
      final same = sameDocument && remap[owner] == owner;
      final parent = existing[owner];
      final parts =
          parent?.articleId == null
              ? null
              : project.articleById(parent!.articleId!)?.composition.parts;
      final declared =
          parts?.any(
            (p) =>
                p.articleId == item.articleId &&
                p.role == ArticlePartRole.assemblyMember,
          ) ??
          false;
      if ((!same || declared) &&
          (included[item.id] == null ||
              included[item.id] != item.quantity.baseUnits))
        throw conflict;
    }
    return copy;
  }

  Sheet _destination(Sheet target, CaptionLayers layers, String? link) {
    final sheet = layers.apply(target);
    return link != null && target.lineSourceId == null
        ? sheet.copyWith(lineSourceId: link)
        : sheet;
  }

  String? _lineSource(Sheet target) {
    final id = sheet.lineSourceId;
    if (id == null || target.type != sheet.type || id == target.id) return null;
    if (target.lineSourceId != null)
      return target.lineSourceId == id ? id : null;
    return target.devices.isEmpty &&
            target.wires.isEmpty &&
            target.corners.isEmpty &&
            target.continuations.isEmpty
        ? id
        : null;
  }

  SchematicCopy prepareCopy(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
    Map<String, String> propertyMapping = const {},
    bool wholeSheet = false,
    bool independentLinks = false,
    Map<String, String> existingComponents = const {},
    Map<String, String> cableTargets = const {},
    Map<String, String>? memberIds,
    Map<String, String>? mappedArticles,
  }) =>
      _copySteps(
        project,
        target,
        sameDocument: sameDocument,
        propertyMapping: propertyMapping,
        wholeSheet: wholeSheet,
        independentLinks: independentLinks,
        existingComponents: existingComponents,
        cableTargets: cableTargets,
        memberIds: memberIds,
        mappedArticles: mappedArticles,
      ).last!;

  Iterable<SchematicCopy?> _copySteps(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
    Map<String, String> propertyMapping = const {},
    bool wholeSheet = false,
    bool independentLinks = false,
    Map<String, String> existingComponents = const {},
    Map<String, String> cableTargets = const {},
    Map<String, String>? memberIds,
    Map<String, String>? mappedArticles,
  }) sync* {
    var work = 0;
    final updating = memberIds != null && memberIds.isNotEmpty;
    if (cableTargets.isNotEmpty) {
      if (cableTargets.values.toSet().length != cableTargets.length ||
          cableTargets.entries.any(
            (e) =>
                data.componentById(e.key)?.cable == null ||
                project.componentById(e.value)?.cable == null,
          )) {
        throw const EcadException(Msg.cableUnknown, code: 'unknown_cable');
      }
    }
    final incomingComponents =
        cableTargets.isEmpty
            ? data.components
            : selectedComponents(
              data,
              sheet.devices,
              includeSuppliers: true,
              existingComponents: cableTargets.keys.toSet(),
              requiredComponents: {
                ...blockComponents(data, sheet.blocks),
                for (final c in data.components)
                  if (c.cable != null) c.id,
              }..removeAll(cableTargets.keys),
            ).where((c) => !cableTargets.containsKey(c.id)).toList();
    final needed =
        cableTargets.isEmpty
            ? null
            : ArticleRelations(data).usedBy(
              incomingComponents,
              extra: blockArticles(data.blockDefinitions, sheet.blocks),
            );

    String allocate(String key, String prefix) =>
        memberIds?.putIfAbsent(key, () => newId(prefix)) ?? newId(prefix);

    final view = wholeSheet ? sheet.mountingView : null;
    _requireTarget(target, view: view);
    final fields = transferTo(project, target, sameDocument: sameDocument);
    final properties = fields.resolve(propertyMapping);
    final imported = <String>{};
    final commands = <EcadCommand>[
      if (data.wireNumbers != null && project.wireNumbers == null)
        const NumberPastedWires(),
      for (final s in data.customSymbols)
        if (imported.add(s.key) && project.symbolConflict(s) == null)
          InstallSymbol(s, conflict: LibraryConflict.keep),
      for (final d in sheet.devices)
        if (d.snapshot case final s?
            when imported.add(s.key) && project.symbolConflict(s) == null)
          InstallSymbol(s, conflict: LibraryConflict.keep),
    ];
    final transfer = _BlockTransfer(project, data, sheet);
    commands.addAll(transfer.commands);
    final lineSource =
        !sameDocument
            ? null
            : wholeSheet
            ? sheet.lineSourceId
            : _lineSource(target);
    final targetSheet = _destination(target, properties.layers, lineSource);
    commands.addAll([
      if (!wholeSheet && !identical(targetSheet, target))
        UpdateSheet(targetSheet),
      if (!identical(properties.book, project.propertyBook))
        SetPropertyBook(properties.book),
    ]);
    // A linked reference must still point at the original physical part.
    final shared = <String, Component>{};
    if (sameDocument && sheet.lineSourceId != null) {
      final existing = ProjectResolver(project).components;
      for (final d in sheet.devices) {
        if (existing[d.componentId] case final c?) shared[c.id] = c;
      }
      for (final d in sheet.devices) {
        if (d.mode != OccurrenceMode.reference) shared.remove(d.componentId);
      }
    }
    final articles = <Article>[];
    final articleIds = mappedArticles ?? <String, String>{};
    String articleKey(Article a) =>
        jsonEncode(_cleanArticle(a).copyWith(id: '').toJson());
    final catalogue = <String, List<String>>{};
    final resolver = ProjectResolver(project);
    final available = resolver.articles;
    final selected = <String, Article>{};
    if (!sameDocument && data.articles.isNotEmpty) {
      // Pop equal parts in insertion order so a second paste finds the same parent.
      for (final item in project.articles.reversed) {
        (catalogue[articleKey(item)] ??= []).add(item.id);
      }
    }
    for (final source in ArticleRelations(data).dependenciesFirst) {
      if (needed != null && !needed.contains(source.id)) continue;
      final a = source.copyWith(
        properties: source.properties.remap(properties.ids),
        unitPrice: null,
        composition: source.composition.remap(articleIds),
      );
      final existing = available[a.id];
      final candidates = sameDocument ? null : catalogue[articleKey(a)];
      final match =
          sameDocument
              ? (existing != null && articleKey(existing) == articleKey(a)
                  ? existing.id
                  : null)
              : candidates == null || candidates.isEmpty
              ? null
              : candidates.removeLast();
      if (match != null) {
        articleIds[a.id] = match;
        selected[match] = available[match]!;
      } else {
        final copy = a.copyWith(id: newId('article'));
        selected[copy.id] = copy;
        articles.add(copy);
        articleIds[a.id] = copy.id;
      }
    }
    if (articles.isNotEmpty) commands.add(AddArticles(articles));
    final ids = <String, String>{};
    for (final g in sheet.graphics) {
      ids[g.id] = allocate(g.id, 'graphic');
      if (++work % 64 == 0) yield null;
    }
    ids.addAll({
      for (final d in sheet.devices) d.id: allocate(d.id, 'device'),
      for (final m in sheet.continuations) m.id: allocate(m.id, 'marker'),
      for (final c in sheet.corners) c.id: allocate(c.id, 'corner'),
      for (final w in sheet.wires) w.id: allocate(w.id, 'wire'),
    });
    WireEndpoint endpoint(WireEndpoint e) => switch (e) {
      TerminalRef e => TerminalRef(
        deviceId: ids[e.deviceId]!,
        portId: e.portId,
      ),
      ContinuationRef e => ContinuationRef(markerId: ids[e.markerId]!),
      CornerRef e => CornerRef(cornerId: ids[e.cornerId]!, portId: e.portId),
    };
    late final automatic = {
      for (final wire in AutoConnect.automaticWires(sheet)) wire.id: wire,
    };
    CoreConnection? remapLink(CoreConnection? link) {
      if (link == null ||
          !ids.containsKey(link.from.ownerId) ||
          !ids.containsKey(link.to.ownerId))
        return null;
      var wireId = ids[link.wireId];
      if (wireId == null) {
        final wire = automatic[link.wireId];
        if (wire != null)
          wireId = AutoConnect.wireId(endpoint(wire.from), endpoint(wire.to));
      }
      return wireId == null
          ? null
          : CoreConnection(wireId, endpoint(link.from), endpoint(link.to));
    }

    final cableIds = <String, String>{};
    final replacements = <String, Component>{};
    CableSpec copiedCable(CableSpec spec, Map<String, String> components) {
      for (final row in spec.rows) {
        cableIds[row.id] = allocate(row.id, 'core');
      }
      return spec
          .remap(components)
          .copyWith(
            cores:
                spec.cores == null
                    ? null
                    : CableCores([
                      for (final row in spec.rows)
                        CableCore(
                          cableIds[row.id]!,
                          row.name,
                          remapLink(row.connection),
                        ),
                    ]),
            shield:
                spec.shield == null
                    ? null
                    : CableShield(
                      allocate(spec.shield!.id, 'shield'),
                      spec.shield!.termination,
                    ),
          );
    }

    final components = <Component>[];
    final strips = <TerminalStrip>[];
    final componentIds = {
      ...existingComponents,
      ...cableTargets,
      for (final c in incomingComponents) c.id: allocate(c.id, 'component'),
    };
    final terminals = {
      for (final c in incomingComponents)
        for (final t in c.electrical?.terminals ?? <ComponentTerminal>[])
          t.id: allocate(t.id, 'terminal'),
    };
    final functions = {
      for (final c in incomingComponents)
        for (final f in c.electrical?.functions ?? <ComponentFunction>[])
          f.id: allocate(f.id, 'function'),
    };
    yield null;
    final names = LocalDesignationSequence(project);
    late final cableNames = LocalDesignationSequence(project, cables: true);
    LocalDesignationSequence namesFor(Component c) =>
        c.cable == null ? names : cableNames;
    final preferred = <String, String>{};
    ComponentReference incoming(String local) =>
        ComponentReference(context: target.structure, localDesignation: local);
    for (final c in incomingComponents) {
      if (++work % 32 == 0) yield null;
      if (shared.containsKey(c.id)) continue;
      if (c.terminal != null) continue;
      final local =
          c.reference?.localDesignation ??
          c.designation?.split('-').last.trim();
      if (local == null || !validReferenceSegment(local)) continue;
      preferred[c.id] = local;
      namesFor(c).reserveIncoming(incoming(local));
    }
    for (final strip in data.terminalStrips) {
      names.reserveIncoming(incoming(strip.reference.localDesignation));
    }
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
          byName[designationKey(strip.reference.localDesignation)] = strip;
        }
      }
      for (final source in data.terminalStrips) {
        if (targetStrips.containsKey(source.id)) continue;
        final name = designationKey(source.reference.localDesignation);
        var strip = byName.remove(name);
        if (strip == null) {
          strip = TerminalStrip(
            id: newId('strip'),
            reference: names.take(
              target.structure,
              prefix: prefix(source.reference.localDesignation, 'X'),
              preferred: source.reference.localDesignation,
            ),
          );
          strips.add(strip);
          commands.add(AddTerminalStrip(strip));
        }
        targetStrips[source.id] = strip;
      }
      for (final c in incomingComponents) {
        if (c.terminal case final t?) {
          final reference = targetStrips[t.stripId]!.reference;
          names.reserveIncoming(reference, terminalNumber: t.number);
          for (final f in c.electrical!.functions) {
            if (f.level > 1)
              names.reserveIncoming(reference, terminalNumber: t.key(f.level));
          }
        }
      }
    }
    final occupiedPositions = <(String, int)>{
      if (data.terminalStrips.isNotEmpty)
        for (final c in project.components)
          if (c.terminal case TerminalAssignment(
            :final stripId,
            order: final order?,
          ))
            (stripId, order),
    };
    final firstDevices = <String, Device>{};
    for (final d in sheet.devices) {
      firstDevices.putIfAbsent(d.componentId, () => d);
    }
    for (final c in incomingComponents) {
      if (shared.containsKey(c.id)) continue;
      final existing =
          updating ? resolver.components[componentIds[c.id]] : null;
      TerminalAssignment? terminal;
      if (c.terminal case final source?) {
        final strip = targetStrips[source.stripId]!;
        terminal = source.copyWith(
          stripId: strip.id,
          order:
              source.order != null &&
                      occupiedPositions.add((strip.id, source.order!))
                  ? source.order
                  : null,
          number:
              existing?.terminal?.number ??
              names.takeTerminal(
                strip,
                preferred: source.number,
                levels: c.electrical!.functions.map((f) => f.level),
              ),
        );
      }
      final kind = firstDevices[c.id]?.kind;
      final fallback =
          kind == null ? 'A' : SymbolCatalog.definitionFor(kind).prefix;
      final copy = c.copyWith(
        properties: c.properties.remap(properties.ids),
        id: componentIds[c.id],
        designationProtected: existing?.designationProtected ?? false,
        designation: existing?.legacyDesignation,
        reference:
            existing != null
                ? existing.reference
                : terminal == null &&
                    (c.kind == ComponentKind.physical || c.designation != null)
                ? namesFor(c).take(
                  target.structure,
                  prefix: prefix(preferred[c.id], fallback),
                  preferred: preferred[c.id],
                )
                : null,
        terminal: terminal,
        cable: c.cable == null ? null : copiedCable(c.cable!, componentIds),
        articleId: articleIds[c.articleId],
        propertyArticleId: articleIds[c.propertyArticleId],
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
      if (++work % 16 == 0) yield null;
    }
    for (final entry in cableTargets.entries) {
      final destination = resolver.components[entry.value]!;
      final spec = destination.cable!;
      final links = <CoreConnection>[];
      final sourceRows = <String>[];
      for (final row in data.componentById(entry.key)!.cable!.rows) {
        if (remapLink(row.connection) case final link?) {
          links.add(link);
          sourceRows.add(row.id);
        }
      }
      final rows = CableAssignments.fillFree(spec.editableRows(), links);
      var next = 0;
      for (final row in rows) {
        if (row.connection != null &&
            next < links.length &&
            row.connection == links[next]) {
          cableIds[sourceRows[next++]] = row.id;
        }
      }
      final updated =
          links.isEmpty
              ? destination
              : destination.copyWith(
                cable: spec.copyWith(cores: CableCores(rows)),
              );
      replacements[destination.id] = updated;
      if (links.isNotEmpty) commands.add(UpdateComponent(updated));
    }
    final electricalLinks = data.electricalLinks.remap(componentIds, terminals);
    commands.addAll(electricalLinks.bridges.map(AddTerminalBridge.new));
    commands.addAll(electricalLinks.pairs.map(PairConnectors.new));
    MountingLayout? layout;
    if (view != null) {
      final original = data.mountingLayoutById(view.layoutId)!;
      final railIds = {
        for (final rail in original.rails) rail.id: newId('rail'),
      };
      final placementIds = {
        for (final p in original.placements) p.id: newId('placement'),
      };
      final barIds = {for (final b in original.busbars) b.id: newId('bar')};
      final anchors = {...railIds, ...placementIds, ...barIds};
      layout = original.copyWith(
        id: newId('layout'),
        ducts: [
          for (final d in original.ducts)
            d.remap(newId('duct'), componentIds[d.materialComponentId]!),
        ],
        busbars: [
          for (final b in original.busbars)
            b.copyWith(
              id: barIds[b.id]!,
              materialComponentId: componentIds[b.materialComponentId],
            ),
        ],
        openings: [
          for (final h in original.openings)
            h.remap(newId('opening'), anchors[h.ownerId]),
        ],
        measures: [
          for (final m in original.measures) m.remap(newId('measure')),
        ],
        surfaceComponentId: componentIds[original.surfaceComponentId],
        enclosureComponentId: componentIds[original.enclosureComponentId],
        rails: [
          for (final rail in original.rails)
            rail.remap(railIds[rail.id]!, componentIds),
        ],
        placements: [
          for (final placement in original.placements)
            placement.copyWith(
              id: placementIds[placement.id]!,
              railId: railIds[placement.railId],
              componentId: componentIds[placement.componentId]!,
            ),
        ],
      );
      commands.add(AddMountingLayout(layout));
    }
    final links = <ContinuationLink>[];
    final linkIds = <String, String>{};
    final linked = {for (final b in sheet.blocks) ...b.ids.values};
    final labels = project.continuationLinks.map((l) => l.key).toSet();
    for (final link in data.continuationLinks) {
      // Reusing the link would wire independent copies to the original circuit.
      if (!wholeSheet &&
          !independentLinks &&
          !linked.contains(link.id) &&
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
        final copy = link.copyWith(id: allocate(link.id, 'link'), label: label);
        links.add(copy);
        commands.add(AddContinuationLink(copy));
        linkIds[link.id] = copy.id;
      }
    }
    final pairGroups = <String, String>{};
    Device remap(Device d) => d.copyWith(
      id: ids[d.id],
      properties: d.properties.remap(properties.ids),
      captionOverride: fields.copiedLayout(
        d,
        properties.ids,
        properties.layers.ids,
      ),
    );
    late final mapped = {
      ...componentIds,
      ...cableIds,
      ...terminals,
      ...functions,
      ...linkIds,
      ...ids,
    };
    BlockInstance cloneBlock(BlockInstance b) {
      final articles = {
        for (final p in data.blockRevision(b.revisionId).parameters)
          if (p.type == BlockValue.article) p.key,
      };
      return BlockInstance(
        id: newId('instance'),
        revisionId: transfer.revision(b.revisionId),
        transform: b.transform,
        language: b.language,
        textStates: b.textStates,
        renderLanguages: b.renderLanguages,
        ids: b.ids.map((k, id) => MapEntry(k, mapped[id] ?? newId('deleted'))),
        values: b.values.map(
          (key, value) => MapEntry(
            key,
            articles.contains(key) && value != ''
                ? articleIds[value] ?? (throw invalidBlock)
                : value,
          ),
        ),
      );
    }

    final devices = <Device>[];
    for (final d in sheet.devices) {
      final copied = remap(d);
      devices.add(
        shared.containsKey(d.componentId)
            ? copied
            : copied.copyWith(
              componentId: componentIds[d.componentId],
              functionId: functions[d.functionId],
              symbol: switch (d.symbol) {
                BuiltinSymbolSpec s => s.copyWith(
                  bindings: s.bindings.map(
                    (k, v) => MapEntry(k, terminals[v]!),
                  ),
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
      );
      if (++work % 32 == 0) yield null;
    }
    final graphics = <DrawingElement>[];
    for (final g in sheet.graphics) {
      graphics.add(
        (wholeSheet ? g : _graphicOn(g, target)).copyWith(
          id: ids[g.id],
          cableId: g.cableId == null ? null : componentIds[g.cableId]!,
          cableAnchors: {
            for (final e in g.cableAnchors.entries)
              if ((cableIds[e.key] ?? componentIds[e.key]) case final id?)
                id: e.value,
          },
          lineEnds: lineSource == null ? null : g.lineEnds?.remap(ids),
        ),
      );
      if (++work % 32 == 0) yield null;
    }
    final wires = <Wire>[];
    for (final w in sheet.wires) {
      wires.add(
        w.copyWith(id: ids[w.id]!, from: endpoint(w.from), to: endpoint(w.to)),
      );
      if (++work % 32 == 0) yield null;
    }
    final cloned = targetSheet.copyWith(
      blocks: sheet.blocks.map(cloneBlock).toList(),
      lineSourceId: lineSource,
      mountingView: view?.copyWith(layoutId: layout!.id),
      devices: devices,
      continuations: [
        for (final m in sheet.continuations)
          m.copyWith(
            id: ids[m.id],
            linkId: linkIds[m.linkId],
            pairGroup:
                m.pairGroup == null
                    ? null
                    : pairGroups.putIfAbsent(m.pairGroup!, () => newId('pair')),
          ),
      ],
      corners: [for (final c in sheet.corners) c.copyWith(id: ids[c.id]!)],
      graphics: graphics,
      wires: wires,
    );
    final preview = project.copyWith(
      propertyBook: properties.book,
      blockDefinitions: transfer.definitions,
      customSymbols: data.customSymbols,
      components: [
        ...components,
        ...shared.values,
        for (final existing in replacements.values)
          existing.copyWith(
            articleId: null,
            procurement: const Procurement(),
            cable: existing.cable!.copyWith(
              from: const CableEnd(),
              to: const CableEnd(),
              cores:
                  existing.cable!.cores == null
                      ? null
                      : CableCores([
                        for (final row in existing.cable!.rows)
                          if (cableIds.containsValue(row.id))
                            row
                          else
                            row.assign(null),
                      ]),
            ),
          ),
      ],
      articles: selected.values.toList(),
      electricalLinks: electricalLinks,
      terminalStrips: targetStrips.values.toList(),
      continuationLinks: [
        for (final id in linkIds.values.toSet())
          project.continuationLinkById(id) ??
              links.firstWhere((l) => l.id == id),
      ],
      mountingLayouts: [if (layout != null) layout],
      pages: [cloned],
    );
    final destination =
        updating
            ? project
            : project.copyWith(
              propertyBook: properties.book,
              components: [
                for (final c in project.components) replacements[c.id] ?? c,
                ...components,
              ],
              electricalLinks: project.electricalLinks.plus(electricalLinks),
              terminalStrips: [...project.terminalStrips, ...strips],
              articles: [...project.articles, ...articles],
              continuationLinks: [...project.continuationLinks, ...links],
            );
    // AddSheet installs the new profile and conductors in the same transaction.
    final installsConnections =
        wholeSheet &&
        destination.sheetById(cloned.id) == null &&
        preview.components.any(
          (c) => c.cable?.rows.any((r) => r.connection != null) == true,
        );
    if (!updating && !installsConnections)
      requireValidProject(withIncoming(destination, cloned));
    yield (
      preview: preview,
      destination: destination,
      dependencies: commands,
      selectedIds: ids.values.toSet(),
    );
  }
}

Article _cleanArticle(Article a) => a.copyWith(
  unitPrice: null,
  note: '',
  sourceUrl: null,
  attachments: const ArticleAttachments.empty(),
);

Sheet shiftSchematicObjects(Sheet source, Vec2 delta) =>
    delta == Vec2.zero
        ? source
        : source.copyWith(
          blocks: [
            for (final block in source.blocks)
              block.transformed(SymbolTransform(origin: delta)),
          ],
          devices: [
            for (final d in source.devices)
              d.copyWith(position: d.position + delta),
          ],
          continuations: [
            for (final m in source.continuations)
              m.copyWith(position: m.position + delta),
          ],
          corners: [
            for (final c in source.corners)
              c.copyWith(position: c.position + delta),
          ],
          graphics: [
            for (final g in source.graphics)
              g.copyWith(position: g.position + delta),
          ],
          wires: [
            for (final w in source.wires)
              w.copyWith(
                waypoints: w.waypoints.map((p) => p + delta).toList(),
                fromLeadLimit: w.fromLeadLimit,
                toLeadLimit: w.toLeadLimit,
              ),
          ],
        );

List<EcadCommand> insertSchematicObjects(
  Sheet source,
  Vec2 delta, {
  bool copy = false,
}) {
  final group = copy ? newId('copy') : null;
  final moved = shiftSchematicObjects(source, delta);
  return [
    for (final d in moved.devices) AddDevice(source.id, d, copyGroup: group),
    for (final m in moved.continuations)
      AddContinuationMarker(source.id, m, copyGroup: group),
    for (final c in moved.corners)
      AddConnectionCorner(source.id, c, copyGroup: group),
    if (moved.graphics.isNotEmpty) AddGraphics(source.id, moved.graphics),
    for (final w in moved.wires) AddWire(source.id, w),
    for (final block in moved.blocks) LinkBlock(source.id, block),
  ];
}

final class BlockWiring {
  BlockWiring(Sheet source)
    : _ends = {
        for (final w in AutoConnect.wires(source))
          (w.isAutomatic ? null : w.id, w.from, w.to),
      };
  BlockWiring._(this._ends);

  // The derived ID includes endpoint order, which a half turn can reverse.
  final Set<(String?, WireEndpoint, WireEndpoint)> _ends;

  BlockWiring remap(WireEndpoint Function(WireEndpoint) endpoint) =>
      BlockWiring._({
        for (final (id, from, to) in _ends) (id, endpoint(from), endpoint(to)),
      });

  bool matches(Sheet result) {
    final actual = AutoConnect.wires(result);
    if (actual.length != _ends.length) return false;
    for (final wire in actual) {
      final id = wire.isAutomatic ? null : wire.id;
      if (!_ends.contains((id, wire.from, wire.to)) &&
          !_ends.contains((id, wire.to, wire.from)))
        return false;
    }
    return true;
  }
}

class SchematicConnections {
  SchematicConnections(this.target, this.incoming, {this.block});

  final Sheet target, incoming;
  final BlockWiring? block;
  late final bool validOrientation = block?.matches(incoming) ?? true;
  late final _index = PasteWiringIndex(target);
  late final _routing = SheetRouting(target);
  late final _internal = {
    for (final wire in AutoConnect.automaticWires(incoming)) wire.id,
  };
  late final _fixed = _WiringBounds(target);
  late final _moving = _WiringBounds(incoming);
  final _positions = <Vec2, bool>{};

  static const _conflict = EcadException(
    Msg.pasteWiringConflict,
    code: 'paste_wiring_conflict',
  );

  static void validateCopies(
    EcadProject candidate,
    Iterable<EcadCommand> commands,
  ) {
    final sheets = <String, _CopiedSheet>{};
    _CopiedSheet page(String id) => sheets[id] ??= _CopiedSheet();

    // A later move must not redefine the wiring that the copy should preserve.
    for (final command in commands) {
      switch (command) {
        case AddDevice(:final copyGroup?):
          page(command.sheetId).part(copyGroup).devices.add(command.device);
        case AddContinuationMarker(:final copyGroup?):
          page(command.sheetId).part(copyGroup).markers.add(command.marker);
        case AddConnectionCorner(:final copyGroup?):
          page(command.sheetId).part(copyGroup).corners.add(command.corner);
        case AddSheet(copied: true, :final sheet):
          page(sheet.id).part(command)
            ..devices.addAll(sheet.devices)
            ..markers.addAll(sheet.continuations)
            ..corners.addAll(sheet.corners)
            ..wires.addAll(sheet.wires);
        default:
          break;
      }
    }
    if (sheets.isEmpty) return;
    for (final command in commands.whereType<AddWire>()) {
      sheets[command.sheetId]?.addWire(command.wire);
    }
    for (final MapEntry(key: id, value: copies) in sheets.entries) {
      final sheet = candidate.sheetById(id) ?? (throw _conflict);
      if (!copies.matches(sheet)) throw _conflict;
    }
  }

  Sheet _shifted(Vec2 delta) =>
      delta == Vec2.zero
          ? incoming
          : incoming.copyWith(
            devices: [
              for (final d in incoming.devices)
                d.copyWith(position: d.position + delta),
            ],
            continuations: [
              for (final m in incoming.continuations)
                m.copyWith(position: m.position + delta),
            ],
            corners: [
              for (final c in incoming.corners)
                c.copyWith(position: c.position + delta),
            ],
          );

  bool preservesBlock(Vec2 delta) =>
      validOrientation && (block?.matches(_shifted(delta)) ?? true);

  bool allowsOffset(Vec2 delta) {
    final cached = _positions[delta];
    if (cached != null) return cached;
    if (_positions.length >= 64) _positions.remove(_positions.keys.first);
    for (final wire in incoming.wires) {
      for (final waypoint in wire.waypoints) {
        final point = waypoint + delta;
        if (_routing.obstruction(point, point) != null) {
          return _positions[delta] = false;
        }
      }
    }
    late final shifted = _shifted(delta);
    return _positions[delta] =
        validOrientation &&
        (block?.matches(shifted) ?? true) &&
        (_moving.separateFrom(_fixed, delta) ||
            _index.allows(shifted, _internal));
  }
}

class _CopiedSheet {
  final _parts = <Object, _CopyPart>{};
  _CopyPart part(Object group) => _parts[group] ??= _CopyPart();

  late final _owners = {
    for (final part in _parts.values)
      for (final id in part.ids) id: part,
  };
  final _explicit = <Wire>[];

  void addWire(Wire wire) {
    final from = _owners[wire.from.ownerId];
    final to = _owners[wire.to.ownerId];
    if (from != to) {
      _explicit.add(wire);
    } else {
      from?.wires.add(wire);
    }
  }

  bool matches(Sheet result) {
    // Untagged edits belong to the target, including other changes in this proposal.
    final target = result.copyWith(
      devices: result.devices.where((d) => !_owners.containsKey(d.id)).toList(),
      continuations:
          result.continuations
              .where((m) => !_owners.containsKey(m.id))
              .toList(),
      corners: result.corners.where((c) => !_owners.containsKey(c.id)).toList(),
      wires:
          result.wires
              .where(
                (w) =>
                    !_owners.containsKey(w.from.ownerId) &&
                    !_owners.containsKey(w.to.ownerId),
              )
              .toList(),
    );
    (String, WireEndpoint, WireEndpoint) connection(Wire w) => (
      w.id,
      w.from,
      w.to,
    );
    final expected = {
      ...AutoConnect.wires(target).map(connection),
      for (final part in _parts.values)
        ...AutoConnect.wires(part.on(result)).map(connection),
      ..._explicit.map(connection),
    };
    final wires = AutoConnect.wires(result);
    return wires.length == expected.length &&
        wires.every((w) => expected.contains(connection(w)));
  }
}

class _CopyPart {
  final devices = <Device>[];
  final markers = <ContinuationMarker>[];
  final corners = <ConnectionCorner>[];
  final wires = <Wire>[];

  Iterable<String> get ids => devices
      .map((d) => d.id)
      .followedBy(markers.map((m) => m.id))
      .followedBy(corners.map((c) => c.id));

  Sheet on(Sheet sheet) => Sheet(
    id: sheet.id,
    name: sheet.name,
    number: sheet.number,
    type: sheet.type,
    devices: devices,
    continuations: markers,
    corners: corners,
    wires: wires,
  );
}

class _WiringBounds {
  _WiringBounds(Sheet sheet) {
    final routing = SheetRouting(sheet);
    void include(double x, double y) {
      left = math.min(left, x);
      right = math.max(right, x);
      top = math.min(top, y);
      bottom = math.max(bottom, y);
    }

    for (final body in routing.bodies.values) {
      include(body.left, body.top);
      include(body.right, body.bottom);
    }
    for (final pin in routing.ports.values) {
      include(pin.point.x, pin.point.y);
      horizontal |= pin.direction.x != 0;
      vertical |= pin.direction.y != 0;
    }
    for (final corner in sheet.corners) {
      include(corner.position.x, corner.position.y);
    }
  }
  double left = double.infinity, right = double.negativeInfinity;
  double top = double.infinity, bottom = double.negativeInfinity;
  bool horizontal = false, vertical = false;

  bool separateFrom(_WiringBounds fixed, Vec2 delta) {
    // Beyond both lead lengths only an automatic wire along the gap can cross it.
    const gap = 2 * WireRouter.clearance + AutoConnect.tolerance;
    final apartX =
        left + delta.x > fixed.right + gap ||
        right + delta.x < fixed.left - gap;
    final apartY =
        top + delta.y > fixed.bottom + gap ||
        bottom + delta.y < fixed.top - gap;
    return apartX && apartY ||
        apartX && !horizontal && !fixed.horizontal ||
        apartY && !vertical && !fixed.vertical;
  }
}
