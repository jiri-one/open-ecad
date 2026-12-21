// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'model.dart';

enum PropertyScope { article, component, occurrence }

enum CustomType { text, boolean, integer, quantity }

enum PropertyAccess { private, read, propose }

enum UnitGroup { length, voltage, current, power }

enum DisplayUnit {
  mm(UnitGroup.length, -3),
  m(UnitGroup.length, 0),
  mV(UnitGroup.voltage, -3),
  V(UnitGroup.voltage, 0),
  kV(UnitGroup.voltage, 3),
  mA(UnitGroup.current, -3),
  A(UnitGroup.current, 0),
  kA(UnitGroup.current, 3),
  W(UnitGroup.power, 0),
  kW(UnitGroup.power, 3);

  const DisplayUnit(this.group, this.exponent);
  final UnitGroup group;
  final int exponent;
}

const invalidProperty = EcadException(
  Msg.propertyInvalid,
  code: 'invalid_property',
);
const usedProperty = EcadException(
  Msg.propertyReferenced,
  code: 'property_in_use',
);
const restrictedProperty = EcadException(
  Msg.propertyRestricted,
  code: 'property_restricted',
);
const invalidCaption = EcadException(
  Msg.invalidCaptionScheme,
  code: 'invalid_caption',
);
const propertyConflict = EcadException(
  Msg.propertyConflict,
  code: 'property_conflict',
);
bool _validText(String value, int limit) =>
    value.length <= limit && validDocumentText(value);

// Integer millionths of the base unit keep the smallest supported step exact on web.
final class PropertyAmount {
  PropertyAmount(this.micro) {
    if (micro.abs().toString().length > 30) throw invalidProperty;
  }
  final BigInt micro;
  Map<String, Object?> toJson() => {'micro': micro.toString()};
  @override
  bool operator ==(Object other) =>
      other is PropertyAmount && micro == other.micro;
  @override
  int get hashCode => micro.hashCode;
}

Object decodePropertyValue(Object? value) {
  if (value is String && _validText(value, 4096) ||
      value is bool ||
      value is int && value >= -9007199254740991 && value <= 9007199254740991)
    return value!;
  final m = jsonObject(value, Msg.propertyInvalid, allowed: const {'micro'});
  final s = jsonString(m, 'micro', max: 31);
  if (!RegExp(r'^-?\d+$').hasMatch(s)) throw invalidProperty;
  return PropertyAmount(BigInt.parse(s));
}

Object encodePropertyValue(Object value) =>
    value is PropertyAmount ? value.toJson() : value;

final class PropertySpec {
  PropertySpec({
    required this.id,
    required this.key,
    required this.name,
    required this.scope,
    required this.type,
    this.unit,
    this.precision = 0,
    this.defaultValue,
    this.local = false,
    this.access = PropertyAccess.private,
  }) {
    if (!ProjectLimits.identifier.hasMatch(id) ||
        !_key.hasMatch(key) ||
        name.trim().isEmpty ||
        !_validText(name, 128) ||
        precision < 0 ||
        precision > 3 ||
        (type == CustomType.quantity) != (unit != null) ||
        unit == null && precision != 0 ||
        scope != PropertyScope.component &&
            (local || access == PropertyAccess.propose) ||
        defaultValue != null && !accepts(defaultValue!))
      throw invalidProperty;
  }
  static final _key = RegExp(r'^[A-Za-z][A-Za-z0-9._]{0,63}$');
  final String id, key, name;
  final PropertyScope scope;
  final CustomType type;
  final DisplayUnit? unit;
  final int precision;
  final Object? defaultValue;
  final bool local;
  final PropertyAccess access;
  BigInt get _step => BigInt.from(10).pow(6 + unit!.exponent - precision);
  bool allows(PropertyScope owner) =>
      scope == owner ||
      scope == PropertyScope.component &&
          (owner == PropertyScope.article || local);
  bool compatible(PropertySpec other) =>
      scope == other.scope &&
      type == other.type &&
      unit?.group == other.unit?.group;
  bool accepts(Object value) => switch (type) {
    CustomType.boolean => value is bool,
    CustomType.integer =>
      value is int && value >= -9007199254740991 && value <= 9007199254740991,
    CustomType.text => value is String && _validText(value, 4096),
    CustomType.quantity =>
      value is PropertyAmount && value.micro % _step == BigInt.zero,
  };
  static final _decimal = RegExp(
    r'^([+-]?)(\d+)(?:[.,](\d+))?\s*([a-zA-Z]+)?$',
  );
  Object parse(String text) {
    final s = text.trim();
    Object? value;
    switch (type) {
      case CustomType.text:
        value = text;
      case CustomType.boolean:
        value = switch (s.toLowerCase()) {
          'true' || 'yes' || 'ano' => true,
          'false' || 'no' || 'ne' => false,
          _ => null,
        };
      case CustomType.integer:
        value = exactPropertyInteger(s);
      case CustomType.quantity:
        if (s.length > 64) throw invalidProperty;
        final match = _decimal.firstMatch(s);
        if (match == null) throw invalidProperty;
        final source =
            match[4] == null
                ? unit
                : DisplayUnit.values
                    .where((u) => u.name == match[4])
                    .firstOrNull;
        if (source == null || source.group != unit!.group)
          throw invalidProperty;
        final fraction = match[3] ?? '';
        final n =
            BigInt.parse('${match[1]}${match[2]}$fraction') *
            BigInt.from(10).pow(6 + source.exponent);
        final divisor = BigInt.from(10).pow(fraction.length);
        if (n % divisor != BigInt.zero) throw invalidProperty;
        value = PropertyAmount(n ~/ divisor);
    }
    if (value == null || !accepts(value)) throw invalidProperty;
    return value;
  }

  Object fromInput(Object input) {
    if (type == CustomType.quantity && input is String) return parse(input);
    if (!accepts(input)) throw invalidProperty;
    return input;
  }

  String display(Object value, String language) {
    if (!accepts(value)) throw invalidProperty;
    if (value is bool)
      return (value ? Msg.propertyTrue : Msg.propertyFalse).render(language);
    if (value is! PropertyAmount) return value.toString();
    final n = value.micro ~/ _step;
    final digits = n.abs().toString().padLeft(precision + 1, '0');
    final i = digits.length - precision;
    final number =
        precision == 0
            ? digits
            : '${digits.substring(0, i)}.${digits.substring(i)}';
    return '${n.isNegative ? '-' : ''}${Languages.decimal(number, language)} ${unit!.name}';
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'key': key,
    'name': name,
    'scope': scope.name,
    'type': type.name,
    if (unit != null) 'unit': unit!.name,
    'precision': precision,
    'local': local,
    'access': access.name,
    if (defaultValue != null) 'default': encodePropertyValue(defaultValue!),
  };
  factory PropertySpec.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.propertyInvalid,
      allowed: const {
        'id',
        'key',
        'name',
        'scope',
        'type',
        'unit',
        'precision',
        'default',
        'local',
        'access',
      },
    );
    return PropertySpec(
      id: jsonString(m, 'id', max: 128),
      key: jsonString(m, 'key', max: 64),
      name: jsonString(m, 'name', max: 128),
      scope: jsonEnum(m, 'scope', PropertyScope.values),
      type: jsonEnum(m, 'type', CustomType.values),
      unit:
          m.containsKey('unit')
              ? jsonEnum(m, 'unit', DisplayUnit.values)
              : null,
      precision: jsonInteger(m, 'precision', max: 3),
      defaultValue:
          m.containsKey('default') ? decodePropertyValue(m['default']) : null,
      local: jsonBool(m, 'local'),
      access: jsonEnum(m, 'access', PropertyAccess.values),
    );
  }
}

final class PropertyBag {
  const PropertyBag.empty() : values = const {};
  PropertyBag(Map<String, Object> input) : values = Map.unmodifiable(input) {
    if (values.length > PropertyBook.limit ||
        values.entries.any(
          (e) =>
              !ProjectLimits.identifier.hasMatch(e.key) ||
              !(e.value is PropertyAmount ||
                  e.value is int ||
                  e.value is String && _validText(e.value as String, 4096) ||
                  e.value is bool),
        ))
      throw invalidProperty;
  }
  final Map<String, Object> values;
  PropertyBag set(String id, Object? value) {
    final result = {...values};
    if (value == null) {
      result.remove(id);
    } else {
      result[id] = value;
    }
    return PropertyBag(result);
  }

  PropertyBag remap(Map<String, String> ids) => PropertyBag({
    for (final e in values.entries) ids[e.key] ?? e.key: e.value,
  });
  Map<String, Object?> toJson() =>
      values.map((k, v) => MapEntry(k, encodePropertyValue(v)));
  factory PropertyBag.fromJson(Object? value) =>
      value == null
          ? const PropertyBag.empty()
          : PropertyBag(
            jsonObject(
              value,
              Msg.propertyInvalid,
            ).map((k, v) => MapEntry(k, decodePropertyValue(v))),
          );
}

enum CaptionField {
  designation,
  description,
  location,
  articleName,
  manufacturer,
  partNumber,
  specification,
  subtitle,
}

final class CaptionEntry {
  CaptionEntry(
    this.field, {
    this.visible = true,
    this.bold = false,
    this.prefix = '',
    this.suffix = '',
    this.wrap = 42,
    this.scale = 1,
    this.layerId = '',
    this.anchor,
  }) {
    if (!builtins.contains(field) &&
            !ProjectLimits.identifier.hasMatch(field) ||
        !_validText(prefix, 80) ||
        !_validText(suffix, 80) ||
        wrap < 0 ||
        wrap > 256 ||
        !scale.isFinite ||
        scale < 0.5 ||
        scale > 3 ||
        layerId.isNotEmpty && !ProjectLimits.identifier.hasMatch(layerId) ||
        anchor != null &&
            ![anchor!.x, anchor!.y].every(
              (v) => v.isFinite && v.abs() <= ProjectLimits.maxCoordinate,
            ))
      throw invalidCaption;
  }
  static final builtins = Set<String>.unmodifiable(
    CaptionField.values.map((f) => '@${f.name}'),
  );
  final String field, prefix, suffix, layerId;
  final bool visible, bold;
  final int wrap;
  final double scale;
  final Vec2? anchor;
  Map<String, Object?> toJson() => {
    'field': field,
    'visible': visible,
    'bold': bold,
    'prefix': prefix,
    'suffix': suffix,
    'wrap': wrap,
    'scale': scale,
    'layerId': layerId,
    if (anchor != null) 'anchor': anchor!.toJson(),
  };
  factory CaptionEntry.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidCaptionScheme,
      allowed: const {
        'field',
        'visible',
        'bold',
        'prefix',
        'suffix',
        'wrap',
        'scale',
        'layerId',
        'anchor',
      },
    );
    return CaptionEntry(
      jsonString(m, 'field', max: 128),
      visible: jsonBool(m, 'visible'),
      bold: jsonBool(m, 'bold'),
      prefix: jsonString(m, 'prefix', max: 80),
      suffix: jsonString(m, 'suffix', max: 80),
      wrap: jsonInteger(m, 'wrap', max: 256),
      scale: jsonNumber(m, 'scale'),
      layerId: jsonString(m, 'layerId', max: 128),
      anchor: m.containsKey('anchor') ? Vec2.fromJson(m['anchor']) : null,
    );
  }
}

final class CaptionLayout {
  const CaptionLayout.standard() : standard = true, entries = const [];
  CaptionLayout(Iterable<CaptionEntry> entries)
    : standard = false,
      entries = List.unmodifiable(entries) {
    if (this.entries.length > 32) throw invalidCaption;
  }
  final bool standard;
  final List<CaptionEntry> entries;
  Map<String, Object?> toJson() => {
    if (standard)
      'standard': true
    else
      'entries': [for (final e in entries) e.toJson()],
  };
  factory CaptionLayout.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.invalidCaptionScheme,
      allowed: const {'entries', 'standard'},
    );
    if (map.containsKey('standard')) {
      if (map.length != 1 || map['standard'] != true) throw invalidCaption;
      return const CaptionLayout.standard();
    }
    return CaptionLayout(
      jsonList(map, 'entries', max: 32).map(CaptionEntry.fromJson),
    );
  }
  CaptionLayout remap(
    Map<String, String> ids, [
    Map<String, String> layers = const {},
  ]) =>
      standard
          ? this
          : CaptionLayout(
            entries.map(
              (e) => CaptionEntry.fromJson({
                ...e.toJson(),
                'field': ids[e.field] ?? e.field,
                'layerId': layers[e.layerId] ?? e.layerId,
              }),
            ),
          );
}

final class CaptionScheme {
  CaptionScheme({
    required this.id,
    required this.name,
    required this.kind,
    required this.layout,
  }) {
    if (layout.standard ||
        !ProjectLimits.identifier.hasMatch(id) ||
        name.trim().isEmpty ||
        !_validText(name, 128))
      throw invalidCaption;
  }
  final String id, name;
  final CaptionKind kind;
  final CaptionLayout layout;
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'layout': layout.toJson(),
  };
  factory CaptionScheme.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidCaptionScheme,
      allowed: const {'id', 'name', 'kind', 'layout'},
    );
    return CaptionScheme(
      id: jsonString(m, 'id', max: 128),
      name: jsonString(m, 'name', max: 128),
      kind: jsonEnum(m, 'kind', CaptionKind.values),
      layout: CaptionLayout.fromJson(m['layout']),
    );
  }
}

final class PropertyBook {
  const PropertyBook.empty() : specs = const {}, schemes = const {};
  factory PropertyBook({
    Iterable<PropertySpec> specs = const [],
    Iterable<CaptionScheme> schemes = const [],
  }) {
    final ids = <String>{}, keys = <String>{}, types = <CaptionKind>{};
    final fields = <String, PropertySpec>{};
    final layouts = <CaptionKind, CaptionScheme>{};
    for (final s in specs) {
      if (!ids.add(s.id) ||
          !keys.add(s.key.toLowerCase()) ||
          fields.length >= limit)
        throw propertyConflict;
      fields[s.id] = s;
    }
    for (final s in schemes) {
      if (!ids.add(s.id) || !types.add(s.kind) || layouts.length >= limit)
        throw propertyConflict;
      layouts[s.kind] = s;
    }
    final result = PropertyBook._(
      Map.unmodifiable(fields),
      Map.unmodifiable(layouts),
    );
    for (final s in layouts.values) {
      if (!result.validLayout(s.layout)) throw usedProperty;
    }
    return result;
  }
  const PropertyBook._(this.specs, this.schemes);
  static const limit = 256;
  final Map<String, PropertySpec> specs;
  final Map<CaptionKind, CaptionScheme> schemes;
  bool get isEmpty => specs.isEmpty && schemes.isEmpty;
  bool validLayout(CaptionLayout? layout) =>
      layout == null ||
      layout.entries.every(
        (e) =>
            CaptionEntry.builtins.contains(e.field) ||
            specs.containsKey(e.field),
      );
  bool validBag(PropertyBag bag, PropertyScope scope) {
    for (final e in bag.values.entries) {
      final spec = specs[e.key];
      if (spec == null || !spec.allows(scope) || !spec.accepts(e.value))
        return false;
    }
    return true;
  }

  CaptionLayout? layoutFor(Device device) {
    final local = device.captionOverride;
    return local == null
        ? schemes[device.captionKind]?.layout
        : local.standard
        ? null
        : local;
  }

  PropertyBook withSpec(PropertySpec spec) => PropertyBook(
    specs: {...specs, spec.id: spec}.values,
    schemes: schemes.values,
  );
  PropertyBook withoutSpec(String id) => PropertyBook(
    specs: specs.values.where((s) => s.id != id),
    schemes: schemes.values,
  );
  PropertyBook withScheme(String id, CaptionScheme? scheme) => PropertyBook(
    specs: specs.values,
    schemes: [
      ...schemes.values.where((s) => s.id != id),
      if (scheme != null) scheme,
    ],
  );
  Map<String, Object?> toJson() => {
    'specs': [for (final s in specs.values) s.toJson()],
    'schemes': [for (final s in schemes.values) s.toJson()],
  };
  factory PropertyBook.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.propertyInvalid,
      allowed: const {'specs', 'schemes'},
    );
    return PropertyBook(
      specs: jsonList(m, 'specs', max: limit).map(PropertySpec.fromJson),
      schemes: jsonList(m, 'schemes', max: limit).map(CaptionScheme.fromJson),
    );
  }
  bool sameAs(PropertyBook other) =>
      identical(this, other) || jsonEncode(this) == jsonEncode(other);
}
