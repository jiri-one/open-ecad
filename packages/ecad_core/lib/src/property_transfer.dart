// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'model.dart';

PropertyBook selectedProperties(
  EcadProject project,
  Iterable<Component> components,
  Set<String> articles,
  Iterable<Device> devices,
) {
  final book = project.propertyBook;
  if (book.isEmpty) return book;
  final kinds = devices.map((d) => d.kind).toSet();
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
  PropertyTransfer(this.source, this.target, {this.sameDocument = false});
  final PropertyBook source, target;
  final bool sameDocument;

  bool _same(PropertySpec s) {
    final existing = target.specs[s.id];
    return existing != null &&
        (sameDocument && existing.compatible(s) ||
            jsonEncode(existing) == jsonEncode(s));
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
  Iterable<PropertySpec> alternatives(PropertySpec spec) => target.specs.values
      .where((s) => spec.compatible(s) && (!spec.local || s.local));
  ({PropertyBook book, Map<String, String> ids}) resolve(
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
      // Pasting an external definition cannot grant a connected client access.
      additions.add(
        PropertySpec.fromJson({
          ...spec.toJson(),
          'id': id,
          'key': key,
          if (!sameDocument) 'access': PropertyAccess.private.name,
        }),
      );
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
    );
  }

  CaptionLayout? copiedLayout(Device device, Map<String, String> ids) {
    if (device.captionOverride != null)
      return device.captionOverride!.remap(ids);
    final layout = source.layoutFor(device);
    if (layout == null || sameDocument && target.layoutFor(device) != null)
      return null;
    final copy = layout.remap(ids);
    return jsonEncode(copy) == jsonEncode(target.layoutFor(device))
        ? null
        : copy;
  }
}
