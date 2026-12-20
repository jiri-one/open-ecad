// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

abstract final class AssistantActions {
  static const maxActions = 20;
  static const maxCommands = 100;
  static const _coordinate = {
    'type': 'number',
    'minimum': -10000,
    'maximum': 10000,
  };
  static const _designation = {
    'type': 'string',
    'minLength': 1,
    'maxLength': 32,
  };
  static const _rating = {'type': 'string', 'maxLength': 80};
  static const _endpoint = {
    'type': 'string',
    'minLength': 1,
    'maxLength': 512,
    'description':
        'Port designation on the active sheet, e.g. -Q1:2, or a continuation label.',
  };

  static Map<String, Object> _operation(
    String name,
    Map<String, Object> properties, [
    List<String> required = const [],
  ]) => {
    'type': 'object',
    'additionalProperties': false,
    'properties': {
      'op': {'const': name},
      ...properties,
    },
    'required': ['op', ...required],
  };

  static final schemas = {
    for (final name in ['insert_device', 'insert_into_wire'])
      name: {
        ..._operation(
          name,
          {
            'kind': {
              'enum': DeviceKind.values.map((kind) => kind.name).toList(),
            },
            'designation': _designation,
            'x': _coordinate,
            'y': _coordinate,
            'rating': _rating,
            'description': {'type': 'string', 'maxLength': 500},
            if (name == 'insert_into_wire') ...{
              'from': _endpoint,
              'to': _endpoint,
            },
          },
          [
            'kind',
            if (name == 'insert_into_wire') ...['from', 'to'],
          ],
        ),
        'dependentRequired': {
          'x': ['y'],
          'y': ['x'],
        },
      },
    'connect': _operation(
      'connect',
      {
        'from': _endpoint,
        'to': _endpoint,
        'via': {
          'type': 'array',
          'maxItems': ProjectLimits.maxWaypoints,
          'items': {
            'type': 'object',
            'properties': {'x': _coordinate, 'y': _coordinate},
            'required': ['x', 'y'],
            'additionalProperties': false,
          },
        },
      },
      ['from', 'to'],
    ),
    'motor_branch': _operation('motor_branch', {'rating': _rating}),
    'rename_selected': _operation(
      'rename_selected',
      {'designation': _designation},
      ['designation'],
    ),
    'duplicate_selected': _operation('duplicate_selected', {
      'count': {'type': 'integer', 'minimum': 1, 'maximum': 20, 'default': 1},
    }),
    for (final name in ['delete_selected', ...standalone])
      name: _operation(name, {}),
  };

  static const standalone = {'undo', 'redo', 'validate'};
}
