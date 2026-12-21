// SPDX-License-Identifier: GPL-3.0-or-later
import 'input_fields.dart';
import 'model.dart';

abstract final class AssistantActions {
  static const maxActions = 20;
  static const maxCommands = 100;
  static const editorOnly = {'undo', 'redo', 'validate'};
  static const harnessEdits = {
    'set_harness',
    'set_harness_branch',
    'add_nailboard',
    'delete_harness',
  };
  static const cableEdits = {'set_cable_cores', 'mark_cable'};
  static const ductEdits = {'set_duct', 'delete_duct', 'set_cabinet_wiring'};
  static const standalone = {
    ...editorOnly,
    'refresh_line_view',
    ...cableEdits,
    ...harnessEdits,
    ...ductEdits,
    'set_report_template',
  };

  static InputField _withMessage(
    InputField field,
    CoreText Function(String) message,
  ) => InputField(field.schema, (key, value) {
    try {
      return field.decode(key, value);
    } on EcadException {
      throw EcadException(message(key), code: 'invalid_action_value');
    }
  });

  static InputField _text(
    int max, {
    bool allowEmpty = false,
    String? description,
  }) => _withMessage(
    InputField.text(
      max,
      trim: true,
      description: description,
      pattern:
          allowEmpty
              ? RegExp(r'^$|[^\s\u0085\ufeff]')
              : RegExp(r'[^\s\u0085\ufeff]'),
      forbidden: RegExp(r'[\u0000-\u001f]'),
    ),
    Msg.invalidValueFor,
  );

  static final _count = _withMessage(
    InputField.integer(1, 20, fallback: 1),
    (_) => Msg.copyCountRange,
  );
  static final _designation = _text(32);
  static final _rating = _text(80, allowEmpty: true);
  static final _endpoint = _text(
    512,
    description:
        'Port designation on the active sheet, e.g. -Q1:2, or a continuation label.',
  );
  static final _kinds = {for (final kind in DeviceKind.values) kind.name: kind};
  static final _kind = InputField(
    {'enum': _kinds.keys.toList()},
    (_, value) =>
        _kinds[value] ??
        (throw const EcadException(
          Msg.unknownDeviceType,
          code: 'invalid_action_value',
        )),
  );

  static const _extent = 10000;
  static final _coordinate = InputField(
    {'type': 'number', 'minimum': -_extent, 'maximum': _extent},
    (_, value) {
      if (value is! num ||
          !value.isFinite ||
          value < -_extent ||
          value > _extent) {
        throw const EcadException(
          Msg.coordinatesMustBeFiniteNumbersWithin10,
          code: 'invalid_action_value',
        );
      }
      return value.toDouble();
    },
  );
  static final _point = InputObject(
    required: {'x': _coordinate, 'y': _coordinate},
  );
  static final _via = InputField(
    {
      'type': 'array',
      'maxItems': ProjectLimits.maxWaypoints,
      'items': _point.schema,
    },
    (_, value) {
      if (value is! List || value.length > ProjectLimits.maxWaypoints) {
        throw const EcadException(
          Msg.enterWaypointsAsAListOfX,
          code: 'invalid_action_value',
        );
      }
      return value.map((point) {
        final xy = _point.decode(point, Msg.schemaWaypoint);
        return Vec2(xy['x'] as double, xy['y'] as double);
      }).toList();
    },
  );

  static MapEntry<String, InputObject> _operation(
    String name, {
    Map<String, InputField> required = const {},
    Map<String, InputField> optional = const {},
    Map<String, List<String>> dependencies = const {},
  }) => MapEntry(
    name,
    InputObject(
      required: {
        'op': InputField({'const': name}, (_, _) => name),
        ...required,
      },
      optional: optional,
      dependencies: dependencies,
    ),
  );

  static final _blockValues = InputField({
    'type': 'object',
    'maxProperties': 128,
    'additionalProperties': {
      'type': ['string', 'boolean'],
      'examples': ['12.5', true],
    },
  }, (_, v) => blockValues(v));

  static InputField _harnessRows(InputObject item, int maximum) => InputField(
    {'type': 'array', 'items': item.schema, 'maxItems': maximum},
    (key, value) {
      if (value is! List || value.length > maximum)
        throw const EcadException(Msg.invalidHarness, code: 'invalid_schema');
      return [for (final row in value) item.decode(row, Msg.harness)];
    },
  );
  static final _harnessWire = InputObject(
    required: {'wireId': _text(1024)},
    optional: {'minimumMm': InputField.integer(0, WireHarness.maxLengthMm)},
  );
  static final _harnessPart = InputObject(
    required: {
      'kind': InputField(
        {
          'enum': [for (final k in HarnessPartKind.values) k.name],
        },
        (key, value) {
          if (value is! String ||
              !HarnessPartKind.values.any((k) => k.name == value))
            throw const EcadException(
              Msg.invalidHarnessPart,
              code: 'invalid_schema',
            );
          return value;
        },
      ),
      'articleId': _text(128),
    },
    optional: {'wireId': _text(1024), 'count': InputField.integer(1, 10000)},
  );

  static final _coreEdit = InputObject(
    required: {'position': InputField.integer(1, CableSpec.maxCores)},
    optional: {'wireId': _text(1024, allowEmpty: true), 'name': _text(64)},
  );
  static final _coreEdits = InputField(
    {
      'type': 'array',
      'items': _coreEdit.schema,
      'maxItems': CableSpec.maxCores,
    },
    (key, value) {
      if (value is! List || value.length > CableSpec.maxCores)
        throw const EcadException(Msg.cableCapacity, code: 'invalid_schema');
      return [for (final row in value) _coreEdit.decode(row, Msg.cableCore)];
    },
  );
  static final _shields = [
    'none',
    for (final side in ShieldTermination.values) side.name,
  ];
  static InputField _choice(List<Enum> options) => InputField(
    {
      'enum': [for (final value in options) value.name],
    },
    (key, value) {
      if (value is String && options.any((item) => item.name == value))
        return value;
      throw EcadException(Msg.invalidValueFor(key), code: 'invalid_schema');
    },
  );

  static final _fieldSchema = {
    'enum': [for (final field in ReportField.values) field.name],
  };
  static final reportTemplateSchema = {
    'type': 'object',
    'additionalProperties': false,
    'properties': {
      'columns': {
        'type': 'array',
        'minItems': 1,
        'maxItems': 12,
        'items': {
          'type': 'object',
          'required': ['field'],
          'additionalProperties': false,
          'properties': {
            'field': _fieldSchema,
            'header': {'type': 'string', 'maxLength': 120},
            'width': {'type': 'integer', 'minimum': 0, 'maximum': 100},
            'alignment': {
              'enum': [for (final a in ReportAlignment.values) a.name],
            },
          },
        },
      },
      'filter': {'type': 'string', 'maxLength': 200},
      for (final key in ['filterBy', 'sortBy', 'groupBy']) key: _fieldSchema,
      for (final key in ['descending', 'pagePerGroup', 'totals'])
        key: {'type': 'boolean'},
    },
  };

  static final _operations = Map.fromEntries([
    _operation(
      'set_harness',
      required: {
        'name': _text(64),
        'wires': _harnessRows(_harnessWire, WireHarness.maxWires),
      },
      optional: {'harnessId': _text(128)},
    ),
    _operation(
      'set_harness_branch',
      required: {'harnessId': _text(128), 'branchId': _text(128)},
      optional: {
        'name': _text(64),
        'lengthMm': InputField.integer(1, WireHarness.maxLengthMm),
        'useRoute': InputField({
          'type': 'boolean',
        }, (key, value) => jsonBool({key: value}, key)),
        'parts': _harnessRows(_harnessPart, WireHarness.maxWires + 3),
      },
    ),
    for (final op in ['add_nailboard', 'delete_harness'])
      _operation(op, required: {'harnessId': _text(128)}),
    _operation(
      'set_duct',
      required: {
        'name': _text(200),
        'materialComponentId': _text(128),
        'xMm': _coordinate,
        'yMm': _coordinate,
        'lengthMm': _coordinate,
        'axis': _choice(RailAxis.values),
      },
      optional: {'ductId': _text(128), 'limitPercent': _coordinate},
    ),
    _operation('delete_duct', required: {'ductId': _text(128)}),
    _operation(
      'set_cabinet_wiring',
      required: {
        'reserveMm': _coordinate,
        'hinge': _choice(DoorHinge.values),
        'loopMm': _coordinate,
      },
    ),
    _operation(
      'set_cable_cores',
      required: {'cableId': _text(128), 'cores': _coreEdits},
      optional: {
        'shield': InputField({'type': 'string', 'enum': _shields}, (k, v) {
          if (v is! String || !_shields.contains(v))
            throw EcadException(Msg.invalidValueFor(k), code: 'invalid_schema');
          return v;
        }),
      },
    ),
    _operation(
      'mark_cable',
      required: {'cableId': _text(128), 'graphicId': _text(128)},
    ),
    _operation(
      'set_report_template',
      required: {
        'template': InputField(
          reportTemplateSchema,
          (_, value) => ReportTemplate.fromJson(value),
        ),
      },
    ),
    for (final name in ['insert_device', 'insert_into_wire'])
      _operation(
        name,
        required: {
          'kind': _kind,
          if (name == 'insert_into_wire') ...{
            'from': _endpoint,
            'to': _endpoint,
          },
        },
        optional: {
          'designation': _designation,
          'x': _coordinate,
          'y': _coordinate,
          'rating': _rating,
          'description': _text(500, allowEmpty: true),
        },
        dependencies: const {
          'x': ['y'],
          'y': ['x'],
        },
      ),
    _operation(
      'connect',
      required: {'from': _endpoint, 'to': _endpoint},
      optional: {'via': _via},
    ),
    _operation(
      'insert_project_symbol',
      required: {'key': _text(128), 'x': _coordinate, 'y': _coordinate},
    ),
    _operation('replace_selected_symbol', required: {'key': _text(128)}),
    _operation(
      'insert_block',
      required: {'revisionId': _text(128), 'x': _coordinate, 'y': _coordinate},
      optional: {'values': _blockValues},
    ),
    _operation(
      'update_block',
      required: {'instanceId': _text(128)},
      optional: {'values': _blockValues},
    ),
    _operation('detach_block', required: {'instanceId': _text(128)}),
    _operation('save_block', required: {'instanceId': _text(128)}),
    _operation('motor_branch', optional: {'rating': _rating}),
    _operation(
      'set_wiring_priority',
      required: {
        'priority': InputField(
          {
            'enum': [for (final p in WiringPriority.values) p.name],
          },
          (key, value) {
            for (final p in WiringPriority.values) {
              if (p.name == value) return p;
            }
            throw EcadException(
              Msg.invalidValueFor(key),
              code: 'invalid_schema',
            );
          },
        ),
      },
    ),
    for (final op in ['set_property', 'reset_property'])
      _operation(
        op,
        required: {
          'componentId': InputField.text(
            128,
            pattern: ProjectLimits.identifier,
          ),
          'propertyId': InputField.text(128, pattern: ProjectLimits.identifier),
          if (op == 'set_property')
            'value': InputField(
              {
                'oneOf': [
                  {'type': 'string', 'maxLength': 4096},
                  {'type': 'boolean'},
                  {
                    'type': 'integer',
                    'minimum': -9007199254740991,
                    'maximum': 9007199254740991,
                  },
                ],
              },
              (key, v) {
                if (v is String || v is bool || v is int)
                  return decodePropertyValue(v);
                throw invalidProperty;
              },
            ),
        },
      ),
    _operation('rename_selected', required: {'designation': _designation}),
    _operation('duplicate_selected', optional: {'count': _count}),
    for (final name in ['delete_selected', ...editorOnly, 'refresh_line_view'])
      _operation(name),
  ]);

  static final schemas = _operations.map(
    (name, input) => MapEntry(name, input.schema),
  );

  static List<Map<String, Object>> decodeBatch(Object? raw) {
    if (raw is! List || raw.isEmpty || raw.length > maxActions) {
      throw const EcadException(
        Msg.aProposalMustInclude1To20,
        code: 'invalid_schema',
      );
    }
    final actions = raw.map(decode).toList();
    if (actions.length > 1 && actions.any((a) => ductEdits.contains(a['op']))) {
      throw const EcadException(Msg.ductEditAlone, code: 'invalid_schema');
    }
    if (actions.length > 1 &&
        actions.any((a) => harnessEdits.contains(a['op']))) {
      throw const EcadException(Msg.harnessEditAlone, code: 'invalid_schema');
    }
    if (actions.length > 1 &&
        actions.any((fields) => cableEdits.contains(fields['op']))) {
      throw const EcadException(Msg.cableEditAlone, code: 'invalid_schema');
    }
    if (actions.length > 1 &&
        actions.any((a) => a['op'] == 'set_report_template')) {
      throw const EcadException(
        Msg.reportTemplateAlone,
        code: 'invalid_schema',
      );
    }
    if (actions.length > 1 &&
        actions.any((fields) => fields['op'] == 'refresh_line_view')) {
      throw const EcadException(Msg.lineRefreshAlone, code: 'invalid_schema');
    }
    if (actions.length > 1 &&
        actions.any((fields) => standalone.contains(fields['op']))) {
      throw const EcadException(
        Msg.enterUndoRedoAndValidationSeparately,
        code: 'invalid_schema',
      );
    }
    return actions;
  }

  static Map<String, Object> decode(Object? raw) {
    if (raw is! Map<String, Object?>) {
      throw const EcadException(
        Msg.anOperationMustBeAJsonObject,
        code: 'invalid_schema',
      );
    }
    final name = raw['op'];
    if (name is! String || !_operations.containsKey(name)) {
      throw const EcadException(Msg.unsupportedAction, code: 'invalid_schema');
    }
    try {
      return _operations[name]!.decode(raw, Msg.schemaAction);
    } on EcadException catch (error) {
      if (error.code != 'invalid_schema') rethrow;
      throw const EcadException(
        Msg.invalidActionFields,
        code: 'invalid_schema',
      );
    }
  }
}
