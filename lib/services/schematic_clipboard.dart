// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';

import 'schematic_placement.dart';

class SchematicFragment extends SchematicSelection {
  SchematicFragment._(
    this.sessionId,
    this.generation,
    this.instanceId,
    this.sourceSheetId,
    this.cut,
    super.data,
    super.anchor, {
    required super.pairs,
  });

  static const begin = 'OPEN_ECAD_FRAGMENT/1\n';
  static const end = '\nEND_OPEN_ECAD_FRAGMENT';
  static const maxBytes = 2 * 1024 * 1024;
  static const maxObjects = 500;
  final String sessionId, instanceId, sourceSheetId;
  final int generation;
  final bool cut;

  static SchematicFragment capture({
    required EcadProject project,
    required Sheet sheet,
    required Set<String> selectedIds,
    required String sessionId,
    required String instanceId,
    required int generation,
    bool cut = false,
  }) {
    final selection = _capture(
      project,
      sheet,
      selectedIds,
      includeSuppliers: cut,
    );
    final data = selection.data;
    if (cut) {
      final crosses = selection.sheet.corners.where(
        (c) => c.kind == JunctionKind.cross,
      );
      late final ends = {
        for (final w in AutoConnect.wires(selection.sheet)) ...[w.from, w.to],
      };
      for (final cross in crosses) {
        if (cross.arms.any(
          (arm) => !ends.contains(CornerRef(cornerId: cross.id, portId: arm)),
        )) {
          throw LocalizedFormatException(() => l10n.cutCrossingEnds);
        }
      }
    }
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
      sheet.id,
      cut,
      data.copyWith(
        components: [for (final c in data.components) c.copyWith(note: '')],
      ),
      selection.anchor,
      pairs: selection.pairs,
    );
    fragment._validate();
    return decode(fragment.encode());
  }

  String encode() {
    final payload = {
      'instance': instanceId,
      if (!data.propertyBook.isEmpty)
        'propertyBook': data.propertyBook.toJson(),
      'fragment': sheet.id,
      'sourceSheet': sourceSheetId,
      if (sheet.lineSourceId != null) ...{
        'lineSourceId': sheet.lineSourceId,
        'sheetType': sheet.type.name,
      },
      if (cut) 'cut': true,
      'session': sessionId,
      'generation': generation,
      'anchor': anchor.toJson(),
      'devices': sheet.devices.map((v) => v.toJson()).toList(),
      'markers': sheet.continuations.map((v) => v.toJson()).toList(),
      if (pairs.isNotEmpty) 'pairs': pairs,
      'corners': sheet.corners.map((v) => v.toJson()).toList(),
      if (sheet.drawingLayers.isNotEmpty)
        'drawingLayers': sheet.drawingLayers.map((v) => v.toJson()).toList(),
      'graphics': sheet.graphics.map((v) => v.toJson()).toList(),
      'wires': sheet.wires.map((v) => v.toJson()).toList(),
      'components': data.components.map((v) => v.toJson()).toList(),
      'articles': data.articles.map((v) => v.toJson()).toList(),
      if (!data.electricalLinks.isEmpty)
        'electricalLinks': data.electricalLinks.toJson(),
      'strips': data.terminalStrips.map((v) => v.toJson()).toList(),
      if (sheet.continuations.isNotEmpty &&
          data.continuationFormat != defaultContinuationFormat)
        'continuationFormat': data.continuationFormat,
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
    text = text.replaceAll('\r\n', '\n').trimRight();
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
      decodeEcadJson(json),
      Msg.schemaClipboard,
      allowed: const {
        'instance',
        'propertyBook',
        'fragment',
        'sourceSheet',
        'lineSourceId',
        'sheetType',
        'cut',
        'session',
        'generation',
        'anchor',
        'devices',
        'markers',
        'pairs',
        'corners',
        'graphics',
        'drawingLayers',
        'wires',
        'components',
        'articles',
        'electricalLinks',
        'strips',
        'continuationFormat',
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
      propertyBook:
          map.containsKey('propertyBook')
              ? PropertyBook.fromJson(map['propertyBook'])
              : const PropertyBook.empty(),
      name: l10n.clipboard,
      articles:
          jsonList(
            map,
            'articles',
            max: ProjectLimits.maxArticles,
          ).map(Article.fromJson).toList(),
      components: read('components', Component.fromJson),
      electricalLinks:
          map.containsKey('electricalLinks')
              ? ElectricalLinks.fromJson(map['electricalLinks'])
              : const ElectricalLinks.empty(),
      terminalStrips: read('strips', TerminalStrip.fromJson),
      continuationFormat: jsonString(
        map,
        'continuationFormat',
        fallback: defaultContinuationFormat,
      ),
      continuationLinks: read('links', ContinuationLink.fromJson),
      pages: [
        Sheet(
          id: jsonString(map, 'fragment', max: 128),
          name: l10n.clipboard,
          number: '1',
          type:
              map.containsKey('sheetType')
                  ? jsonSheetType(map, 'sheetType')
                  : SheetType.multiLine,
          lineSourceId:
              map.containsKey('lineSourceId')
                  ? jsonString(map, 'lineSourceId', max: 128)
                  : null,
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
    final pairs =
        map.containsKey('pairs')
            ? jsonObject(map['pairs'], Msg.schemaClipboard)
            : const <String, Object?>{};
    if (pairs.length * 2 > data.pages.single.continuations.length) {
      throw const EcadException(
        Msg.invalidClipboardPair,
        code: 'invalid_schema',
      );
    }
    final fragment = SchematicFragment._(
      jsonString(map, 'session', max: 128),
      generation,
      jsonString(map, 'instance', max: 128),
      jsonString(map, 'sourceSheet', max: 128),
      jsonBool(map, 'cut', fallback: false),
      data,
      Vec2.fromJson(map['anchor']),
      pairs: {for (final id in pairs.keys) id: jsonString(pairs, id, max: 128)},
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
        !exact(sheet.drawingLayers.map((l) => l.id), {
          ...sheet.graphics.map((g) => g.layerId).where((id) => id.isNotEmpty),
          ...captionLayerIds(
            data.propertyBook,
            sheet.devices,
          ).where((id) => sheet.drawingLayer(id) != null),
        }) ||
        !exact(
          data.components.map((v) => v.id),
          SchematicSelection.selectedComponents(
            data,
            sheet.devices,
            includeSuppliers: cut,
          ).map((c) => c.id),
        ) ||
        !exact(
          data.articles.map((v) => v.id),
          ArticleRelations(data).usedBy(data.components),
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
        data.articles.any(
          (v) =>
              v.note.isNotEmpty ||
              v.unitPrice != null ||
              v.sourceUrl != null ||
              v.attachments.files.isNotEmpty,
        )) {
      throw LocalizedFormatException(
        () => l10n.clipboardContainsUnrelatedDependenciesOrPrivateNotes,
      );
    }
  }

  bool belongsTo(String session, String instance, int documentGeneration) =>
      session == sessionId &&
      instance == instanceId &&
      documentGeneration == generation;

  ClipboardPlacement independentBlock(
    EcadProject project,
    Sheet target, {
    required bool sameDocument,
    Map<String, String> propertyMapping = const {},
  }) {
    final copy = prepareBlock(
      project,
      target,
      sameDocument: sameDocument,
      propertyMapping: propertyMapping,
    );
    return ClipboardPlacement._(
      copy.preview,
      anchor,
      copy.dependencies,
      copy.selectedIds,
      copy.destination,
      target,
      block: BlockWiring(copy.preview.pages.single),
    );
  }

  ClipboardPlacement prepare({
    required EcadProject project,
    required Sheet target,
    required String sessionId,
    required String instanceId,
    required int generation,
    bool move = false,
    Map<String, String> propertyMapping = const {},
  }) {
    final local = belongsTo(sessionId, instanceId, generation);
    return _prepare(
      this,
      project,
      target,
      sameDocument: local && !cut,
      move: local && move,
      propertyMapping: propertyMapping,
    );
  }
}

({List<EcadCommand> commands, Set<String> selectedIds}) multipleSchematicCopies(
  EcadProject project,
  Sheet sheet,
  Set<String> selectedIds,
  int count,
  Vec2 step,
) {
  if (count < 1 || count > 20) {
    throw LocalizedFormatException(() => l10n.choose1To20Copies);
  }
  if (!step.x.isFinite || !step.y.isFinite || step == Vec2.zero) {
    throw LocalizedFormatException(() => l10n.invalidCopyStep);
  }
  final selection = _capture(project, sheet, selectedIds);
  if (selection.sheet.graphics.length * count +
          project.pages.fold<int>(0, (n, page) => n + page.graphics.length) >
      ProjectLimits.maxGraphics) {
    throw const EcadException(
      Msg.projectExceedsDomainCollectionLimits,
      code: 'limit_exceeded',
    );
  }
  final commands = <EcadCommand>[];
  final ids = <String>{};
  var allocation = project;
  for (var i = 1; i <= count; i++) {
    final copy = _prepare(
      selection,
      allocation,
      sheet,
      sameDocument: true,
      independentLinks: true,
    );
    final delta = step * i.toDouble();
    if (!copy.previewAt(copy.anchor + delta).fitsDrawingArea) {
      throw LocalizedFormatException(() => l10n.copyOutsideSheet);
    }
    commands.addAll(copy.commandsAt(copy.anchor + delta));
    if (commands.length > ProjectLimits.maxCommands) {
      throw LocalizedFormatException(
        () =>
            l10n.copyExceedsTheLimitOfChangesReduce(ProjectLimits.maxCommands),
      );
    }
    ids.addAll(copy.selectedIds);
    allocation = allocation.copyWith(
      electricalLinks: allocation.electricalLinks.plus(
        copy.preview.electricalLinks,
      ),
      components: [
        ...allocation.components,
        for (final c in copy.dependencies.whereType<AddComponent>())
          c.component,
      ],
      continuationLinks: [
        ...allocation.continuationLinks,
        ...copy.preview.continuationLinks,
      ],
      terminalStrips: [
        ...allocation.terminalStrips,
        for (final c in copy.dependencies.whereType<AddTerminalStrip>())
          c.strip,
      ],
    );
  }
  return (commands: commands, selectedIds: ids);
}

List<EcadCommand> duplicateSchematicSelection(
  EcadProject project,
  Sheet sheet,
  Set<String> selectedIds,
) {
  final selection = _capture(project, sheet, selectedIds);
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
  final copy = _prepare(selection, project, sheet, sameDocument: true);
  final xs = [
    for (final d in source.devices) d.position.x,
    for (final m in source.continuations) m.position.x,
    for (final c in source.corners) c.position.x,
  ];
  if (xs.isEmpty) return copy.commandsAt(copy.anchor + const Vec2(20, 20));
  final offset = SchematicOccupancy(
    sheet,
    ProjectResolver(project),
  ).freeOffsetToRight(
    copy.preview,
    xs.reduce(math.max) - xs.reduce(math.min) + 160,
  );
  return copy.commandsAt(copy.anchor + offset);
}

SchematicSelection _capture(
  EcadProject project,
  Sheet sheet,
  Set<String> ids, {
  bool includeSuppliers = false,
}) {
  try {
    return SchematicSelection.capture(
      project,
      sheet,
      ids,
      includeSuppliers: includeSuppliers,
    );
  } on EcadException catch (error) {
    throw LocalizedFormatException(() => error.message);
  }
}

ClipboardPlacement _prepare(
  SchematicSelection selection,
  EcadProject project,
  Sheet target, {
  required bool sameDocument,
  bool move = false,
  bool independentLinks = false,
  Map<String, String> propertyMapping = const {},
}) {
  final copy =
      move
          ? selection.prepareMove(
            project,
            target,
            propertyMapping: propertyMapping,
          )
          : selection.prepareCopy(
            project,
            target,
            sameDocument: sameDocument,
            independentLinks: independentLinks,
            propertyMapping: propertyMapping,
          );
  return ClipboardPlacement._(
    copy.preview,
    selection.anchor,
    copy.dependencies,
    copy.selectedIds,
    copy.destination,
    target,
  );
}

class ClipboardPlacement {
  ClipboardPlacement._(
    this.preview,
    this.anchor,
    List<EcadCommand> dependencies,
    Set<String> selectedIds,
    this._destination,
    this._target, {
    this.block,
  }) : dependencies = List.unmodifiable(dependencies),
       selectedIds = Set.unmodifiable(selectedIds);
  final EcadProject preview;
  final Vec2 anchor;
  final List<EcadCommand> dependencies;
  final Set<String> selectedIds;
  final BlockWiring? block;
  bool get isBlock => block != null;
  final EcadProject _destination;
  final Sheet _target;
  Vec2? _position;
  SchematicPastePreview? _placed;

  SchematicPastePreview previewAt(Vec2 position) {
    if (position == _position) return _placed!;
    final result = SchematicPastePreview(
      _destination,
      shiftSchematicObjects(preview.pages.single, position - anchor),
    );
    _position = position;
    return _placed = result;
  }

  late final _connections = SchematicConnections(
    _target,
    preview.pages.single,
    block: block,
  );
  bool get validOrientation => _connections.validOrientation;

  bool allowsPosition(Vec2 position) =>
      _connections.allowsOffset(position - anchor);

  ClipboardPlacement transformed(SymbolTransform change) {
    final transform = SymbolTransform(
      origin: anchor - change.vector(anchor),
      rotation: change.rotation,
      mirrored: change.mirrored,
    );
    final sheet = preview.pages.single;
    ContinuationMarker marker(ContinuationMarker m) {
      final next = m
          .facing(transform.side(m.direction))
          .copyWith(position: transform.toWorld(m.position));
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

    // Reflection reverses the rail while preserving the branch direction.
    String arm(String id) =>
        !transform.mirrored
            ? id
            : switch (id) {
              'a' => 'b',
              'b' => 'a',
              'inlet' => 'outlet',
              'outlet' => 'inlet',
              _ => id,
            };

    WireEndpoint endpoint(WireEndpoint ref) =>
        ref is CornerRef
            ? CornerRef(cornerId: ref.cornerId, portId: arm(ref.portId))
            : ref;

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
            manualPorts: ManualPorts(c.manualPorts.ids.map(arm)),
            position: transform.toWorld(c.position),
            orientation: CornerOrientation.values.singleWhere(
              (o) =>
                  c.kind == JunctionKind.corner
                      ? o.a ==
                          transform.vector(
                            transform.mirrored
                                ? c.orientation.b
                                : c.orientation.a,
                          )
                      : o.b == transform.vector(c.orientation.b),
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
      _destination,
      _target,
      block: transform.mirrored ? block?.remap(endpoint) : block,
    );
  }

  List<EcadCommand> commandsAt(Vec2 position) {
    if (!position.x.isFinite || !position.y.isFinite) {
      throw LocalizedFormatException(() => l10n.invalidPastePosition);
    }
    final sheet = preview.pages.single;
    final delta = position - anchor;
    if (!_connections.preservesBlock(delta)) {
      throw const EcadException(
        Msg.blockWiringChanged,
        code: 'block_wiring_changed',
      );
    }
    final commands = <EcadCommand>[
      ...dependencies,
      ...insertSchematicObjects(sheet, delta, copy: true),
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
