// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'model.dart';
import 'graphics.dart';

Set<String> captionLayerIds(PropertyBook book, Iterable<Device> devices) => {
  for (final d in devices)
    for (final e in book.layoutFor(d)?.entries ?? const <CaptionEntry>[])
      if (e.layerId.isNotEmpty) e.layerId,
};

bool needsPropertyArticle(PropertyBook book, Device d, Article article) {
  if (article.properties.values.isNotEmpty ||
      book.specs.values.any((s) => s.scope == PropertyScope.article))
    return true;
  final layout = book.layoutFor(d);
  if (layout == null)
    return d.symbol is! TerminalSymbolSpec && article.specification.isNotEmpty;
  return layout.entries.any(
    (e) => const {
      '@articleName',
      '@manufacturer',
      '@partNumber',
      '@specification',
      '@subtitle',
    }.contains(e.field),
  );
}

final class CaptionLayers {
  CaptionLayers(this.ids, this.additions);
  final Map<String, String> ids;
  final List<DrawingLayer> additions;

  Sheet apply(Sheet sheet) =>
      additions.isEmpty
          ? sheet
          : sheet.copyWith(
            drawingLayers: [...sheet.drawingLayers, ...additions],
          );
}

PropertyBook selectedProperties(
  EcadProject project,
  Iterable<Component> components,
  Set<String> articles,
  Iterable<Device> devices,
) {
  final book = project.propertyBook;
  if (book.isEmpty) return book;
  final kinds = devices.map((d) => d.captionKind).toSet();
  final ids = {
    for (final c in components) ...c.properties.values.keys,
    for (final a in project.articles)
      if (articles.contains(a.id)) ...a.properties.values.keys,
    for (final d in devices) ...[
      ...d.properties.values.keys,
      for (final e in book.layoutFor(d)?.entries ?? const <CaptionEntry>[])
        e.field,
    ],
  };
  final schemes =
      book.schemes.values.where((s) => kinds.contains(s.kind)).toList();
  for (final s in schemes) {
    ids.addAll(s.layout.entries.map((e) => e.field));
  }
  return PropertyBook(
    specs: book.specs.values.where(
      (s) =>
          ids.contains(s.id) || s.defaultValue != null && components.isNotEmpty,
    ),
    schemes: schemes,
  );
}

final class PropertyTransfer {
  PropertyTransfer(
    this.source,
    this.target, {
    this.sameDocument = false,
    this.sourceSheet,
    this.targetSheet,
  });
  static PropertySpec _import(PropertySpec spec, {String? id, String? key}) =>
      PropertySpec.fromJson({
        ...spec.toJson(),
        'id': id ?? spec.id,
        'key': key ?? spec.key,
        'access': PropertyAccess.private.name,
      });

  static PropertyBook privateSnapshot(PropertyBook book) =>
      book.specs.values.every((s) => s.access == PropertyAccess.private)
          ? book
          : PropertyBook(
            specs: book.specs.values.map(_import),
            schemes: book.schemes.values,
          );

  final Sheet? sourceSheet, targetSheet;
  late final _layerIds = captionLayerIds(
    source,
    sourceSheet?.devices ?? const <Device>[],
  );
  late final _targetLayers =
      targetSheet?.drawingLayers ?? const <DrawingLayer>[];
  late final _names = {
    for (final l in _targetLayers) l.name.trim().toLowerCase(): l,
  };
  late final _used = captionLayerIds(
    target,
    targetSheet?.devices ?? const <Device>[],
  );

  bool _like(DrawingLayer a, DrawingLayer b) =>
      a.visible == b.visible &&
      a.printable == b.printable &&
      a.locked == b.locked;
  DrawingLayer? destinationLayer(DrawingLayer layer) =>
      targetSheet?.drawingLayer(layer.id) ??
      _names[layer.name.trim().toLowerCase()];
  Iterable<DrawingLayer> get _sources =>
      (sourceSheet?.drawingLayers ?? const <DrawingLayer>[]).where(
        (l) => _layerIds.contains(l.id),
      );
  late final layerConflicts = List<DrawingLayer>.unmodifiable(
    _sources.where((layer) {
      final other = destinationLayer(layer);
      return other == null ? _used.contains(layer.id) : !_like(layer, other);
    }),
  );
  bool get requiresMapping => conflicts.isNotEmpty || layerConflicts.isNotEmpty;
  String layerKey(DrawingLayer layer) => '@layer:${layer.id}';
  Iterable<DrawingLayer> layerChoices(DrawingLayer layer) =>
      _targetLayers.where((l) => _like(l, layer));

  CaptionLayers _layers(Map<String, String> mapping) {
    final ids = <String, String>{
      for (final id in _layerIds)
        if (sourceSheet?.drawingLayer(id) == null &&
            targetSheet?.drawingLayer(id) != null)
          id: '',
    };
    final additions = <DrawingLayer>[];
    final names = {..._names.keys};
    for (final layer in _sources) {
      final match = destinationLayer(layer);
      if (match != null && _like(layer, match)) {
        ids[layer.id] = match.id;
        continue;
      }
      var name = layer.name, id = layer.id;
      if (layerConflicts.contains(layer)) {
        final choice = mapping[layerKey(layer)];
        if (choice == null)
          throw EcadException(
            Msg.propertyMapping(name),
            code: 'property_mapping',
          );
        if (choice.isNotEmpty) {
          if (!layerChoices(layer).any((l) => l.id == choice))
            throw invalidCaption;
          ids[layer.id] = choice;
          continue;
        }
        id = newId('layer');
      }
      for (var n = 2; !names.add(name.trim().toLowerCase()); n++) {
        final suffix = ' ($n)';
        final prefix =
            layer.name.length + suffix.length > 100
                ? layer.name.substring(0, 100 - suffix.length)
                : layer.name;
        name = '$prefix$suffix';
      }
      ids[layer.id] = id;
      additions.add(
        DrawingLayer.fromJson({...layer.toJson(), 'id': id, 'name': name}),
      );
    }
    if (additions.length + _targetLayers.length > DrawingLayer.maxLayers)
      throw invalidCaption;
    return CaptionLayers(ids, additions);
  }

  final PropertyBook source, target;
  final bool sameDocument;

  bool _preserves(PropertySpec source, PropertySpec target) =>
      source.compatible(target) &&
      (!source.local || target.local) &&
      source.unit == target.unit &&
      source.precision == target.precision &&
      source.defaultValue == target.defaultValue;

  bool _same(PropertySpec s) {
    final existing = target.specs[s.id];
    return existing != null &&
        (sameDocument && _preserves(s, existing) ||
            jsonEncode({...existing.toJson(), 'access': s.access.name}) ==
                jsonEncode(s));
  }

  late final _keys =
      target.specs.values.map((s) => s.key.toLowerCase()).toSet();
  late final conflicts = List<PropertySpec>.unmodifiable(
    source.specs.values.where(
      (s) =>
          !_same(s) &&
          (target.specs.containsKey(s.id) ||
              _keys.contains(s.key.toLowerCase()) ||
              target.schemes.values.any((e) => e.id == s.id)),
    ),
  );
  Iterable<PropertySpec> alternatives(PropertySpec spec) =>
      target.specs.values.where((s) => _preserves(spec, s));
  ({PropertyBook book, Map<String, String> ids, CaptionLayers layers}) resolve(
    Map<String, String> mapping,
  ) {
    final ids = <String, String>{};
    final keys = {
      ..._keys,
      ...source.specs.values.map((s) => s.key.toLowerCase()),
    };
    final additions = <PropertySpec>[];
    for (final spec in source.specs.values) {
      if (_same(spec)) {
        ids[spec.id] = spec.id;
        continue;
      }
      var id = spec.id, key = spec.key;
      if (conflicts.contains(spec)) {
        final choice = mapping[id];
        if (choice == null)
          throw EcadException(
            Msg.propertyMapping(key),
            code: 'property_mapping',
          );
        if (choice.isNotEmpty) {
          if (!alternatives(spec).any((a) => a.id == choice))
            throw invalidProperty;
          ids[spec.id] = choice;
          continue;
        }
        id = newId('property');
        final prefix = key.length > 59 ? key.substring(0, 59) : key;
        for (var i = 2; !keys.add(key.toLowerCase()); i++) {
          key = '${prefix}_$i';
        }
      }
      ids[spec.id] = id;
      additions.add(_import(spec, id: id, key: key));
    }
    if (ids.values.toSet().length != ids.length) throw propertyConflict;
    return (
      book:
          additions.isEmpty
              ? target
              : PropertyBook(
                specs: [...target.specs.values, ...additions],
                schemes: target.schemes.values,
              ),
      ids: ids,
      layers: _layers(mapping),
    );
  }

  CaptionLayout? copiedLayout(
    Device device,
    Map<String, String> ids,
    Map<String, String> layers,
  ) {
    if (device.captionOverride != null)
      return device.captionOverride!.remap(ids, layers);
    final layout = source.layoutFor(device);
    if (layout == null) {
      return target.layoutFor(device) == null
          ? null
          : const CaptionLayout.standard();
    }
    final copy = layout.remap(ids, layers);
    return jsonEncode(copy) == jsonEncode(target.layoutFor(device))
        ? null
        : copy;
  }
}
