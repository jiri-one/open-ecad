// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';

import 'schematic_placement.dart';

class SchematicFragment extends _Selection {
  SchematicFragment._(
    this.sessionId,
    this.generation,
    this.instanceId,
    super.data,
    super.anchor,
  );

  static const begin = 'OPEN_ECAD_FRAGMENT/1\n';
  static const end = '\nEND_OPEN_ECAD_FRAGMENT';
  static const maxBytes = 2 * 1024 * 1024;
  static const maxObjects = 500;
  final String sessionId, instanceId;
  final int generation;

  static SchematicFragment capture({
    required EcadProject project,
    required Sheet sheet,
    required Set<String> selectedIds,
    required String sessionId,
    required String instanceId,
    required int generation,
  }) {
    final selection = _Selection.capture(project, sheet, selectedIds);
    final data = selection.data;
    final ids = data.components.map((c) => c.id).toSet();
    for (final component in data.components) {
      final parent = component.procurement.includedInComponentId;
      if (parent != null && !ids.contains(parent)) {
        throw LocalizedFormatException(
          () => l10n.alsoSelectTheParentComponentThatIncludes,
        );
      }
    }
    final fragment = SchematicFragment._(
      sessionId,
      generation,
      instanceId,
      data.copyWith(
        components: [for (final c in data.components) c.copyWith(note: '')],
      ),
      selection.anchor,
    );
    fragment._validate();
    return decode(fragment.encode());
  }

  String encode() {
    final payload = {
      'instance': instanceId,
      'session': sessionId,
      'generation': generation,
      'anchor': anchor.toJson(),
      'devices': sheet.devices.map((v) => v.toJson()).toList(),
      'markers': sheet.continuations.map((v) => v.toJson()).toList(),
      'corners': sheet.corners.map((v) => v.toJson()).toList(),
      if (sheet.drawingLayers.isNotEmpty)
        'drawingLayers': sheet.drawingLayers.map((v) => v.toJson()).toList(),
      'graphics': sheet.graphics.map((v) => v.toJson()).toList(),
      'wires': sheet.wires.map((v) => v.toJson()).toList(),
      'components': data.components.map((v) => v.toJson()).toList(),
      'articles': data.articles.map((v) => v.toJson()).toList(),
      'strips': data.terminalStrips.map((v) => v.toJson()).toList(),
      'links': data.continuationLinks.map((v) => v.toJson()).toList(),
    };
    return '$begin${jsonEncode(payload)}$end';
  }

  static SchematicFragment decode(String text) {
    if (text.length > maxBytes || utf8.encode(text).length > maxBytes) {
      throw LocalizedFormatException(
        () => l10n.selectionExceedsThe2MibClipboardLimit,
      );
    }
    if (!text.startsWith(begin) || !text.endsWith(end)) {
      throw LocalizedFormatException(
        () => l10n.clipboardDoesNotContainASupportedOpen,
      );
    }
    final json = text.substring(begin.length, text.length - end.length);
    var depth = 0, nodes = 0;
    var quoted = false, escaped = false;
    for (final char in json.codeUnits) {
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (char == 92) {
          escaped = true;
        } else if (char == 34) {
          quoted = false;
        }
      } else if (char == 34) {
        quoted = true;
      } else if (char == 123 || char == 91) {
        if (++depth > 32 || ++nodes > 50000) {
          throw LocalizedFormatException(() => l10n.clipboardDataIsTooComplex);
        }
      } else if (char == 125 || char == 93) {
        depth--;
      }
    }
    final map = jsonObject(
      jsonDecode(json),
      Msg.schemaClipboard,
      allowed: const {
        'instance',
        'session',
        'generation',
        'anchor',
        'devices',
        'markers',
        'corners',
        'graphics',
        'drawingLayers',
        'wires',
        'components',
        'articles',
        'strips',
        'links',
      },
    );
    List<T> read<T>(String key, T Function(Object?) parse) =>
        jsonList(map, key, max: maxObjects).map(parse).toList();
    final generation = map['generation'];
    if (generation is! int ||
        generation < 0 ||
        generation > ProjectLimits.maxRevision) {
      throw LocalizedFormatException(
        () => l10n.invalidDocumentGenerationOnClipboard,
      );
    }
    final data = EcadProject(
      id: newId('clipboard'),
      name: l10n.clipboard,
      articles: read('articles', Article.fromJson),
      components: read('components', Component.fromJson),
      terminalStrips: read('strips', TerminalStrip.fromJson),
      continuationLinks: read('links', ContinuationLink.fromJson),
      pages: [
        Sheet(
          id: newId('clipboard-sheet'),
          name: l10n.clipboard,
          number: '1',
          devices: read('devices', Device.fromJson),
          continuations: read('markers', ContinuationMarker.fromJson),
          corners: read('corners', ConnectionCorner.fromJson),
          drawingLayers:
              map.containsKey('drawingLayers')
                  ? read('drawingLayers', DrawingLayer.fromJson)
                  : const [],
          graphics: read('graphics', DrawingElement.fromJson),
          wires: read('wires', Wire.fromJson),
        ),
      ],
    );
    final fragment = SchematicFragment._(
      jsonString(map, 'session', max: 128),
      generation,
      jsonString(map, 'instance', max: 128),
      data,
      Vec2.fromJson(map['anchor']),
    );
    fragment._validate();
    return fragment;
  }

  void _validate() {
    final total =
        sheet.devices.length +
        sheet.continuations.length +
        sheet.corners.length +
        sheet.graphics.length +
        sheet.wires.length;
    if (total == 0 || total > maxObjects) {
      throw LocalizedFormatException(
        () => l10n.clipboardSupports1To500ObjectsIncluding,
      );
    }
    if (!anchor.x.isFinite ||
        !anchor.y.isFinite ||
        anchor.x.abs() > ProjectLimits.maxCoordinate ||
        anchor.y.abs() > ProjectLimits.maxCoordinate) {
      throw LocalizedFormatException(() => l10n.invalidClipboardPosition);
    }
    final payloadChars = sheet.graphics.fold<int>(
      0,
      (sum, g) => sum + g.imageData.length + g.text.length,
    );
    final pathSegments = sheet.graphics.fold<int>(
      0,
      (sum, g) => sum + g.path.length,
    );
    if (payloadChars > maxBytes || pathSegments > 10000) {
      throw LocalizedFormatException(
        () => l10n.graphicsExceedTheClipboardLimit2Mib,
      );
    }
    requireValidProject(data);
    var imagePixels = 0;
    for (final graphic in sheet.graphics.where(
      (g) => g.kind == DrawingKind.image,
    )) {
      final header = ByteData.sublistView(base64Decode(graphic.imageData));
      imagePixels += header.getUint32(16) * header.getUint32(20);
      if (imagePixels > 16 * 1024 * 1024) {
        throw LocalizedFormatException(
          () => l10n.selectedImagesExceedTheTotalLimitOf,
        );
      }
    }
    bool exact(Iterable<String> ids, Iterable<String?> used) {
      final available = ids.toSet();
      final referenced = used.whereType<String>().toSet();
      return available.length == referenced.length &&
          available.containsAll(referenced);
    }

    if (sheet.protectedGraphics.isNotEmpty ||
        !exact(
          sheet.drawingLayers.map((l) => l.id),
          sheet.graphics.map((g) => g.layerId).where((id) => id.isNotEmpty),
        ) ||
        !exact(
          data.components.map((v) => v.id),
          sheet.devices.map((v) => v.componentId),
        ) ||
        !exact(
          data.articles.map((v) => v.id),
          data.components.map((v) => v.articleId),
        ) ||
        !exact(
          data.terminalStrips.map((v) => v.id),
          data.components.map((v) => v.terminal?.stripId),
        ) ||
        !exact(
          data.continuationLinks.map((v) => v.id),
          sheet.continuations.map((v) => v.linkId),
        ) ||
        data.components.any((v) => v.note.isNotEmpty) ||
        data.articles.any((v) => v.note.isNotEmpty || v.sourceUrl != null)) {
      throw LocalizedFormatException(
        () => l10n.clipboardContainsUnrelatedDependenciesOrPrivateNotes,
      );
    }
  }

  ClipboardPlacement prepare({
    required EcadProject project,
    required Sheet target,
    required String sessionId,
    required String instanceId,
    required int generation,
  }) {
    return _prepare(
      project,
      target,
      sameDocument:
          sessionId == this.sessionId &&
          generation == this.generation &&
          instanceId == this.instanceId,
    );
  }
}

List<EcadCommand> duplicateSchematicSelection(
  EcadProject project,
  Sheet sheet,
  Set<String> selectedIds,
) {
  final selection = _Selection.capture(project, sheet, selectedIds);
  final source = selection.sheet;
  if (source.devices.length +
          selection.data.components.length +
          source.continuations.length +
          source.corners.length +
          source.wires.length +
          (source.graphics.isEmpty ? 0 : 1) >
      ProjectLimits.maxCommands) {
    throw LocalizedFormatException(
      () => l10n.copyExceedsTheLimitOfChangesReduce(ProjectLimits.maxCommands),
    );
  }
  final copy = selection._prepare(project, sheet, sameDocument: true);
  final xs = [
    for (final d in source.devices) d.position.x,
    for (final m in source.continuations) m.position.x,
    for (final c in source.corners) c.position.x,
  ];
  if (xs.isEmpty) return copy.commandsAt(copy.anchor + const Vec2(20, 20));
  List<EcadCommand> commands(Vec2 delta) =>
      copy.commandsAt(copy.anchor + delta);
  final offset = SchematicOccupancy(
    sheet,
    ProjectResolver(project),
  ).freeOffsetToRight(
    copy.preview,
    xs.reduce(math.max) - xs.reduce(math.min) + 160,
    commands,
  );
  return commands(offset);
}

class _Selection {
  _Selection(this.data, this.anchor);

  final EcadProject data;
  final Vec2 anchor;
  Sheet get sheet => data.pages.single;

  factory _Selection.capture(
    EcadProject project,
    Sheet sheet,
    Set<String> selectedIds,
  ) {
    if (sheet.type == SheetType.cabinetLayout ||
        sheet.type == SheetType.billOfMaterials) {
      throw LocalizedFormatException(
        () => l10n.clipboardSupportsSchematicsAndGraphicFormsMounting,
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
      throw LocalizedFormatException(
        () => l10n.theClipboardDoesNotSupportOneOf,
      );
    }
    if (ids.isEmpty) {
      throw LocalizedFormatException(
        () =>
            selectedIds.isEmpty
                ? l10n.selectObjectsInTheDrawingFirst
                : l10n.selectWireEnds,
      );
    }
    final componentIds = devices.map((d) => d.componentId).toSet();
    final components =
        project.components.where((c) => componentIds.contains(c.id)).toList();
    final articleIds = components.map((c) => c.articleId).toSet();
    final stripIds = components.map((c) => c.terminal?.stripId).toSet();
    final linkIds = markers.map((m) => m.linkId).toSet();
    final positions = [
      for (final d in devices) d.position,
      for (final m in markers) m.position,
      for (final c in corners) c.position,
      for (final g in graphics) g.position,
    ];
    return _Selection(
      EcadProject(
        id: newId('clipboard'),
        name: l10n.clipboard,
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
        continuationLinks:
            project.continuationLinks
                .where((l) => linkIds.contains(l.id))
                .toList(),
        pages: [
          Sheet(
            id: newId('clipboard-sheet'),
            name: l10n.clipboard,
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
                          ids.contains(w.from.ownerId) &&
                          ids.contains(w.to.ownerId),
                    )
                    .toList(),
          ),
        ],
      ),
      Vec2(
        positions.map((p) => p.x).reduce(math.min),
        positions.map((p) => p.y).reduce(math.min),
      ),
    );
  }

  ClipboardPlacement _prepare(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
  }) {
    if (target.type == SheetType.cabinetLayout ||
        target.type == SheetType.billOfMaterials ||
        (target.type == SheetType.form &&
            (sheet.devices.isNotEmpty ||
                sheet.continuations.isNotEmpty ||
                sheet.corners.isNotEmpty))) {
      throw LocalizedFormatException(
        () => l10n.thisSheetTypeCannotAcceptTheSelected,
      );
    }
    final commands = <EcadCommand>[];
    final articles = <Article>[];
    final articleIds = <String, String>{};
    for (final a in data.articles) {
      final existing = project.articleById(a.id);
      if (sameDocument &&
          existing != null &&
          jsonEncode(_cleanArticle(existing).toJson()) ==
              jsonEncode(a.toJson())) {
        articleIds[a.id] = a.id;
      } else {
        final copy = a.copyWith(id: newId('article'));
        articles.add(copy);
        commands.add(AddArticle(copy));
        articleIds[a.id] = copy.id;
      }
    }
    final components = <Component>[];
    final strips = <TerminalStrip>[];
    EcadProject allocation() => project.copyWith(
      components: [...project.components, ...components],
      terminalStrips: [...project.terminalStrips, ...strips],
    );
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
    final targetStrips = <String, TerminalStrip>{};
    if (data.terminalStrips.isNotEmpty) {
      final sourceIds = data.terminalStrips.map((s) => s.id).toSet();
      final byName = <String, TerminalStrip>{};
      // A renamed strip still belongs to its original ID, even if a name was reused.
      for (final strip in project.terminalStrips) {
        if (strip.reference.context != target.structure) continue;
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
              localDesignation: nextLocalDesignation(
                allocation(),
                target.structure,
                'X',
              ),
            ),
          );
          strips.add(strip);
          commands.add(AddTerminalStrip(strip));
        }
        targetStrips[source.id] = strip;
      }
    }
    for (final c in data.components) {
      TerminalAssignment? terminal;
      if (c.terminal case final source?) {
        final strip = targetStrips[source.stripId]!;
        terminal = source.copyWith(
          stripId: strip.id,
          number: nextTerminalNumber(allocation(), strip),
        );
      }
      final device = sheet.devices.firstWhere((d) => d.componentId == c.id);
      final prefix =
          device.kind == null
              ? 'A'
              : SymbolCatalog.definitionFor(device.kind!).prefix;
      final copy = c.copyWith(
        id: componentIds[c.id],
        designation: null,
        reference:
            terminal == null
                ? ComponentReference(
                  context: target.structure,
                  localDesignation: nextLocalDesignation(
                    allocation(),
                    target.structure,
                    prefix,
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
    final links = <ContinuationLink>[];
    final linkIds = <String, String>{};
    final labels =
        project.continuationLinks
            .map((l) => l.label.trim().toLowerCase())
            .toSet();
    for (final link in data.continuationLinks) {
      if (sameDocument && project.continuationLinkById(link.id) != null) {
        linkIds[link.id] = link.id;
      } else {
        var label = link.label;
        for (var n = 2; labels.contains(label.trim().toLowerCase()); n++) {
          label =
              '${link.label.substring(0, math.min(link.label.length, 180))} ($n)';
        }
        labels.add(label.trim().toLowerCase());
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
      corners: [
        for (final c in sheet.corners)
          ConnectionCorner(
            id: ids[c.id]!,
            position: c.position,
            orientation: c.orientation,
          ),
      ],
      drawingLayers: target.drawingLayers,
      graphics: [
        for (final g in sheet.graphics)
          if (target.canEditLayer(g.layerId))
            g.copyWith(id: ids[g.id])
          else
            (sheet.drawingLayer(g.layerId)?.resolve(g) ?? g).copyWith(
              id: ids[g.id],
              layerId: target.activeLayerId,
            ),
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
      name: l10n.clipboard,
      components: components,
      articles: [
        for (final id in articleIds.values.toSet())
          project.articleById(id) ?? articles.firstWhere((a) => a.id == id),
      ],
      terminalStrips: targetStrips.values.toList(),
      continuationLinks: [
        for (final id in linkIds.values.toSet())
          project.continuationLinkById(id) ??
              links.firstWhere((l) => l.id == id),
      ],
      pages: [cloned],
    );
    // The source anchor can still be occupied until the user picks a destination.
    requireValidProject(
      allocation().copyWith(
        articles: [...project.articles, ...articles],
        continuationLinks: [...project.continuationLinks, ...links],
        pages: [
          for (final page in project.pages)
            if (page.id == target.id)
              page.copyWith(
                devices: [...page.devices, ...cloned.devices],
                continuations: [...page.continuations, ...cloned.continuations],
                corners: [...page.corners, ...cloned.corners],
                graphics: [...page.graphics, ...cloned.graphics],
                wires: [...page.wires, ...cloned.wires],
              )
            else
              page,
        ],
      ),
    );
    return ClipboardPlacement._(preview, anchor, commands, ids.values.toSet());
  }
}

Article _cleanArticle(Article a) => a.copyWith(note: '', sourceUrl: null);

class ClipboardPlacement {
  ClipboardPlacement._(
    this.preview,
    this.anchor,
    List<EcadCommand> dependencies,
    Set<String> selectedIds,
  ) : dependencies = List.unmodifiable(dependencies),
      selectedIds = Set.unmodifiable(selectedIds);
  final EcadProject preview;
  final Vec2 anchor;
  final List<EcadCommand> dependencies;
  final Set<String> selectedIds;

  ClipboardPlacement transformed(SymbolTransform change) {
    final transform = SymbolTransform(
      origin: anchor - change.vector(anchor),
      rotation: change.rotation,
      mirrored: change.mirrored,
    );
    final sheet = preview.pages.single;
    ContinuationMarker marker(ContinuationMarker m) {
      final next = m.copyWith(
        position: transform.toWorld(m.position),
        direction: transform.side(m.direction),
      );
      Vec2? anchor(Vec2? point) =>
          point == null
              ? null
              : next.labelTransform.inverseVector(
                transform.vector(m.labelTransform.vector(point)),
              );
      return next.copyWith(
        nameAnchor: anchor(m.nameAnchor),
        referenceAnchor: anchor(m.referenceAnchor),
      );
    }

    WireEndpoint endpoint(WireEndpoint ref) {
      // Reflection reverses the clockwise numbering of the two arms.
      if (ref is CornerRef && transform.mirrored) {
        return CornerRef(
          cornerId: ref.cornerId,
          portId: ref.portId == 'a' ? 'b' : 'a',
        );
      }
      return ref;
    }

    DrawingElement graphic(DrawingElement g) {
      if (g.kind != DrawingKind.path) {
        final center = Vec2(g.width, g.height).rotated(g.rotation) * .5;
        return g.copyWith(
          position: transform.toWorld(g.position + center) - center,
        );
      }
      final geometry = g.geometry;
      if (geometry != null) {
        final placed = g.copyWith(
          position: transform.toWorld(g.position),
          rotation: transform.angle(g.rotation),
        );
        if (!transform.mirrored) return placed;
        final mirrored = geometry.map(
          const SymbolTransform(mirrored: true).vector,
        );
        return placed.reshaped(
          geometry.shape.isArc
              ? mirrored.copyWith(clockwise: !geometry.clockwise)
              : mirrored,
        );
      }
      return g.copyWith(
        position: transform.toWorld(g.position),
        rotation: transform.angle(g.rotation),
        path:
            transform.mirrored
                ? [
                  for (final segment in g.path)
                    PathSegment(
                      verb: segment.verb,
                      points:
                          segment.points
                              .map(const SymbolTransform(mirrored: true).vector)
                              .toList(),
                    ),
                ]
                : g.path,
      );
    }

    final changed = sheet.copyWith(
      devices: sheet.devices.map(transform.transformDevice).toList(),
      continuations: sheet.continuations.map(marker).toList(),
      corners: [
        for (final c in sheet.corners)
          c.copyWith(
            position: transform.toWorld(c.position),
            orientation: CornerOrientation.values.singleWhere(
              (o) =>
                  o.a ==
                  transform.vector(
                    transform.mirrored ? c.orientation.b : c.orientation.a,
                  ),
            ),
          ),
      ],
      wires: [
        for (final w in sheet.wires)
          w.copyWith(
            from: endpoint(w.from),
            to: endpoint(w.to),
            waypoints: w.waypoints.map(transform.toWorld).toList(),
            fromLeadLimit: w.fromLeadLimit,
            toLeadLimit: w.toLeadLimit,
          ),
      ],
      graphics: sheet.graphics.map(graphic).toList(),
    );
    return ClipboardPlacement._(
      preview.copyWith(pages: [changed]),
      anchor,
      dependencies,
      selectedIds,
    );
  }

  List<EcadCommand> commandsAt(Vec2 position) {
    if (!position.x.isFinite || !position.y.isFinite) {
      throw LocalizedFormatException(() => l10n.invalidPastePosition);
    }
    final sheet = preview.pages.single;
    final delta = position - anchor;
    final commands = <EcadCommand>[
      ...dependencies,
      ...insertSchematicObjects(sheet, delta),
    ];
    if (commands.length > ProjectLimits.maxCommands) {
      throw LocalizedFormatException(
        () =>
            l10n.pasteExceedsTheLimitOfChangesReduce(ProjectLimits.maxCommands),
      );
    }
    return commands;
  }
}
