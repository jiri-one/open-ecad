// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

class InputField {
  InputField(Map<String, Object?> schema, this.decode)
    : schema = Map.unmodifiable(schema);

  final Map<String, Object?> schema;
  final Object Function(String key, Object? value) decode;

  factory InputField.integer(int min, int max, {int? fallback}) => InputField(
    {
      'type': 'integer',
      'minimum': min,
      'maximum': max,
      if (fallback != null) 'default': fallback,
    },
    (key, value) {
      // JSON Schema defines an integer by its value, including 1.0 and 1e0.
      if (value is num &&
          value.isFinite &&
          value >= min &&
          value <= max &&
          value == value.truncate()) {
        return value.toInt();
      }
      throw EcadException(
        '$key must be an integer between $min and $max.',
        code: 'invalid_schema',
      );
    },
  );

  factory InputField.text(
    int max, {
    RegExp? pattern,
    RegExp? forbidden,
    String? description,
    bool trim = false,
  }) => InputField(
    {
      'type': 'string',
      'maxLength': max,
      if (pattern != null) 'pattern': pattern.pattern,
      if (forbidden != null) 'not': {'pattern': forbidden.pattern},
      if (description != null) 'description': description,
    },
    (key, value) {
      if (value is! String ||
          value.runes.length > max ||
          (pattern != null && !pattern.hasMatch(value)) ||
          (forbidden != null && forbidden.hasMatch(value))) {
        throw EcadException('Invalid text for $key.', code: 'invalid_schema');
      }
      return trim ? value.trim() : value;
    },
  );
}

class InputObject {
  InputObject({
    Map<String, InputField> required = const {},
    Map<String, InputField> optional = const {},
    this.alternatives = const [],
    this.dependencies = const {},
  }) : fields = {...required, ...optional},
       required = List.unmodifiable(required.keys);

  final Map<String, InputField> fields;
  final List<String> required;
  final List<String> alternatives;
  final Map<String, List<String>> dependencies;

  Map<String, Object> get schema => {
    'type': 'object',
    'properties': fields.map((key, field) => MapEntry(key, field.schema)),
    'required': required,
    'additionalProperties': false,
    if (alternatives.isNotEmpty)
      'oneOf': [
        for (final key in alternatives)
          {
            'required': [key],
          },
      ],
    if (dependencies.isNotEmpty) 'dependentRequired': dependencies,
  };

  Map<String, Object> decode(Object? value, String context) {
    final raw = jsonObject(value, context, allowed: fields.keys.toSet());
    if (alternatives.isNotEmpty &&
        alternatives.where(raw.containsKey).length != 1) {
      throw EcadException(
        'Supply exactly one of ${alternatives.join(', ')}.',
        code: 'invalid_schema',
      );
    }
    for (final key in [
      ...required,
      for (final name in raw.keys) ...?dependencies[name],
    ]) {
      if (!raw.containsKey(key)) {
        throw EcadException(
          'Missing $context field: $key.',
          code: 'invalid_schema',
        );
      }
    }
    return {
      for (final MapEntry(key: key, value: field) in fields.entries)
        if (raw.containsKey(key))
          key: field.decode(key, raw[key])
        else if (field.schema['default'] case final fallback?)
          key: fallback,
    };
  }
}
