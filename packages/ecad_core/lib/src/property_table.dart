// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'commands.dart';
import 'model.dart';
import 'resolver.dart';
import 'catalog.dart';

final class PropertyReading {
  const PropertyReading(this.spec, this.value, this.source);
  final PropertySpec spec;
  final Object? value;
  final PropertyTarget? source;
  String? display(String language) =>
      value == null ? null : spec.display(value!, language);
  Map<String, Object?> sharedRow() => {
    'propertyId': spec.id,
    'key': spec.key,
    'name': spec.name,
    'scope': spec.scope.name,
    'type': spec.type.name,
    'proposable': spec.access == PropertyAccess.propose,
    if (spec.unit != null) ...{
      'unit': spec.unit!.name,
      'group': spec.unit!.group.name,
      'precision': spec.precision,
    },
    if (value != null) ...{
      'source': source?.scope.name ?? 'default',
      if (source != null) 'sourceId': source!.objectId,
      'value': value is PropertyAmount ? display('en') : value,
    },
  };
}

final class PropertyTable {
  PropertyTable(this.resolver);
  final ProjectResolver resolver;
  PropertyBook get book => resolver.project.propertyBook;
  PropertyReading read(String propertyId, PropertyTarget target) {
    final spec = book.specs[propertyId] ?? (throw restrictedProperty);
    Article? article;
    Component? component;
    Device? device;
    if (target.scope == PropertyScope.occurrence) {
      device =
          resolver.sheets[target.sheetId]?.deviceById(target.objectId) ??
          (throw restrictedProperty);
    } else if (target.sheetId != null) {
      throw restrictedProperty;
    }
    if (target.scope != PropertyScope.article) {
      component =
          resolver.components[device?.componentId ?? target.objectId] ??
          (throw restrictedProperty);
      article = resolver.articles[component.valueArticleId];
    } else {
      article =
          resolver.articles[target.objectId] ?? (throw restrictedProperty);
    }
    return _resolve(spec, target, article, component, device);
  }

  PropertyReading _resolve(
    PropertySpec spec,
    PropertyTarget target,
    Article? article,
    Component? component,
    Device? device,
  ) {
    final propertyId = spec.id;
    if (spec.scope == PropertyScope.occurrence && device == null ||
        spec.scope == PropertyScope.article && article == null)
      throw restrictedProperty;
    if (device?.properties.values[propertyId] case final value?)
      return PropertyReading(spec, value, target);
    if (component?.properties.values[propertyId] case final value?)
      return PropertyReading(
        spec,
        value,
        PropertyTarget(PropertyScope.component, component!.id),
      );
    if (article?.properties.values[propertyId] case final value?)
      return PropertyReading(
        spec,
        value,
        PropertyTarget(PropertyScope.article, article!.id),
      );
    return PropertyReading(spec, spec.defaultValue, null);
  }

  Iterable<PropertyReading> shared(
    String componentId, {
    String? deviceId,
    String? sheetId,
  }) sync* {
    final c = resolver.components[componentId] ?? (throw restrictedProperty);
    if (deviceId != null &&
            resolver.sheets[sheetId]?.deviceById(deviceId)?.componentId !=
                componentId ||
        deviceId == null && sheetId != null)
      throw restrictedProperty;
    final target =
        deviceId == null
            ? PropertyTarget(PropertyScope.component, componentId)
            : PropertyTarget(
              PropertyScope.occurrence,
              deviceId,
              sheetId: sheetId,
            );
    for (final s in book.specs.values) {
      if (s.access == PropertyAccess.private ||
          s.scope == PropertyScope.occurrence && deviceId == null ||
          s.scope == PropertyScope.article && c.valueArticleId == null)
        continue;
      yield read(s.id, target);
    }
  }

  WriteProperty write(
    String id,
    PropertyTarget target,
    Object? input, {
    bool external = false,
  }) {
    final spec = book.specs[id];
    if (spec == null ||
        !spec.allows(target.scope) ||
        external &&
            (spec.access != PropertyAccess.propose ||
                target.scope != PropertyScope.component))
      throw restrictedProperty;
    read(id, target);
    return WriteProperty(
      id,
      target,
      input == null ? null : spec.fromInput(input),
    );
  }

  List<WriteProperty> importJson(String source) =>
      importRows(decodeEcadJson(source));

  List<WriteProperty> importRows(Object? rows) {
    if (rows is! List ||
        rows.isEmpty ||
        rows.length > ProjectLimits.maxCommands)
      throw invalidProperty;
    final result = <WriteProperty>[];
    final seen = <(String, PropertyTargetKey)>{};
    for (final item in rows) {
      final row = jsonObject(
        item,
        Msg.propertyInvalid,
        allowed: const {'scope', 'objectId', 'sheetId', 'propertyId', 'value'},
      );
      final target = PropertyTarget.fromJson(row);
      final id = jsonString(row, 'propertyId', max: 128);
      if (!row.containsKey('value') || !seen.add((id, target.key)))
        throw invalidProperty;
      result.add(write(id, target, row['value']));
    }
    return result;
  }

  String? captionValue(Sheet sheet, Device d, String field) {
    final component = resolver.components[d.componentId];
    if (component == null) return null;
    final article = resolver.articles[component.valueArticleId];
    final language = resolver.project.documentLanguage;
    if (!field.startsWith('@')) {
      final spec = book.specs[field];
      if (spec == null ||
          spec.scope == PropertyScope.article && article == null)
        return null;
      return _resolve(
        spec,
        PropertyTarget(PropertyScope.occurrence, d.id, sheetId: sheet.id),
        article,
        component,
        d,
      ).display(language);
    }
    return switch (CaptionField.values.byName(field.substring(1))) {
      CaptionField.designation => resolver.fullDesignation(
        component,
        functionId: d.functionId,
      ),
      CaptionField.description => component.description,
      CaptionField.location => component.location,
      CaptionField.articleName => article?.name,
      CaptionField.manufacturer => article?.manufacturer,
      CaptionField.partNumber => article?.partNumber,
      CaptionField.specification => article?.specification,
      CaptionField.subtitle => deviceSubtitle(d, component, article, language),
    };
  }

  Iterable<({CaptionEntry entry, String text})> captions(
    Sheet sheet,
    Device device, {
    bool printing = false,
  }) sync* {
    final layout = book.layoutFor(device);
    if (layout == null) return;
    for (final e in layout.entries) {
      if (!e.visible) continue;
      final layer = sheet.drawingLayer(e.layerId);
      if (layer != null && (!layer.visible || printing && !layer.printable))
        continue;
      final value = captionValue(sheet, device, e.field);
      if (value == null) continue;
      final text = '${e.prefix}$value${e.suffix}';
      if (!validDocumentText(text))
        throw EcadException(
          Msg.captionCharacters(sheet.number, device.id),
          code: 'invalid_property',
        );
      if (text.isNotEmpty) yield (entry: e, text: text);
    }
  }

  String printed(Sheet sheet, Device device) => jsonEncode([
    if (book.layoutFor(device) != null)
      for (final line in captions(sheet, device, printing: true))
        [line.entry.toJson(), line.text]
    else
      null,
  ]);
}

final class _CaptionIndex {
  _CaptionIndex(Sheet sheet) {
    for (final d in sheet.devices) {
      (byComponent[d.componentId] ??= []).add(d);
      if (d.captionOverride == null) {
        (byKind[d.captionKind] ??= []).add(d);
      }
    }
  }
  final byComponent = <String, List<Device>>{};
  final byKind = <CaptionKind, List<Device>>{};
}

final class CaptionChanges {
  CaptionChanges(this.before, this.after, Iterable<EcadCommand> commands) {
    for (final write in commands.whereType<WriteProperty>()) {
      if (write.target.scope == PropertyScope.component) {
        (_fields[write.target.objectId] ??= {}).add(write.propertyId);
      }
      if (write.target.scope == PropertyScope.article) {
        (_articles[write.target.objectId] ??= {}).add(write.propertyId);
      }
    }
    if (_articles.isNotEmpty) {
      for (final c in after.components) {
        final ids = _articles[c.valueArticleId];
        if (ids == null) continue;
        for (final key in ids) {
          if (!c.properties.values.containsKey(key))
            (_fields[c.id] ??= {}).add(key);
        }
      }
    }
    final old = before.propertyBook, next = after.propertyBook;
    if (identical(old, next)) return;
    for (final kind in {...old.schemes.keys, ...next.schemes.keys}) {
      final a = old.schemes[kind]?.layout, b = next.schemes[kind]?.layout;
      if (!identical(a, b) && jsonEncode(a) != jsonEncode(b)) _kinds.add(kind);
    }
    for (final e in old.specs.entries) {
      if (!identical(next.specs[e.key], e.value)) _definitions.add(e.key);
    }
  }

  final EcadProject before, after;
  static final _indices = Expando<_CaptionIndex>();
  static void prepare(Sheet sheet) {
    _indices[sheet] ??= _CaptionIndex(sheet);
  }

  final _kinds = <CaptionKind>{};
  final _definitions = <String>{};
  final _fields = <String, Set<String>>{};
  final _articles = <String, Set<String>>{};

  Iterable<Device> onUnchangedSheet(Sheet page) sync* {
    if (_kinds.isEmpty && _definitions.isEmpty && _fields.isEmpty) return;
    final index = _indices[page] ??= _CaptionIndex(page);
    for (final kind in _kinds) {
      yield* index.byKind[kind] ?? const <Device>[];
    }
    if (_definitions.isEmpty && _fields.isEmpty) return;
    final groups =
        _definitions.isEmpty && _fields.length < index.byComponent.length
            ? _fields.keys
            : index.byComponent.keys;
    for (final id in groups) {
      final fields = _fields[id];
      if (fields == null && _definitions.isEmpty) continue;
      for (final d in index.byComponent[id] ?? const <Device>[]) {
        if (d.captionOverride == null && _kinds.contains(d.captionKind))
          continue;
        final layout = after.propertyBook.layoutFor(d);
        if (layout != null &&
            layout.entries.any(
              (e) =>
                  e.visible &&
                  (_definitions.contains(e.field) ||
                      fields?.contains(e.field) == true &&
                          !d.properties.values.containsKey(e.field)),
            ))
          yield d;
      }
    }
  }

  void checkLocked() {
    late final old = PropertyTable(ProjectResolver(before));
    late final next = PropertyTable(ProjectResolver(after));
    for (final (i, page) in before.pages.indexed) {
      if (!page.locked) continue;
      if (!identical(page, after.pages[i]) ||
          onUnchangedSheet(
            page,
          ).any((d) => old.printed(page, d) != next.printed(page, d))) {
        throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
      }
    }
  }
}

Iterable<DeviceOccurrence> affectedCaptions(
  EcadProject project,
  PropertyBook proposed,
) => captionPreviewSteps(project, proposed).whereType<DeviceOccurrence>();

Iterable<DeviceOccurrence?> captionPreviewSteps(
  EcadProject project,
  PropertyBook proposed,
) sync* {
  final old = project.propertyBook;
  if (identical(old, proposed)) return;
  final changed = {
    for (final kind in {...old.schemes.keys, ...proposed.schemes.keys})
      if (jsonEncode(old.schemes[kind]?.layout) !=
          jsonEncode(proposed.schemes[kind]?.layout))
        kind,
  };
  if (changed.isEmpty) return;
  var count = 0;
  for (final sheet in project.pages) {
    for (final d in sheet.devices) {
      if (d.captionOverride == null && changed.contains(d.captionKind))
        yield (sheet: sheet, device: d);
      if (++count % 64 == 0) yield null;
    }
  }
}
