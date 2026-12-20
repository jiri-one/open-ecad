// SPDX-License-Identifier: GPL-3.0-or-later
import '../input_fields.dart';
import '../model.dart';

typedef Json = Map<String, Object?>;

const maxLimit = 50;
const _string = {'type': 'string'};
const _id = {'type': 'string', 'maxLength': 128};
final _lookupId = InputField.text(128, pattern: ProjectLimits.identifier);
final _revision = InputField.integer(0, ProjectLimits.maxRevision);
final _offset = InputField.integer(0, ProjectLimits.maxRevision, fallback: 0);
final _limit = InputField.integer(1, maxLimit, fallback: 20);
const _number = {'type': 'number'};
const _integer = {
  'type': 'integer',
  'minimum': 0,
  'maximum': ProjectLimits.maxRevision,
};
const _bool = {'type': 'boolean'};

Json _object(Json required, [Json optional = const {}]) => {
  'type': 'object',
  'properties': {...required, ...optional},
  'required': required.keys.toList(),
  'additionalProperties': false,
};

final _point = _object({'x': _number, 'y': _number});
final _points = {'type': 'array', 'items': _point};
final _endpoint = {
  'oneOf': [
    _object({
      'kind': {'const': 'symbol'},
      'deviceId': _lookupId.schema,
      'portId': _lookupId.schema,
    }),
    _object({
      'kind': {'const': 'corner'},
      'cornerId': _lookupId.schema,
      'portId': _lookupId.schema,
    }),
    _object({
      'kind': {'const': 'continuation'},
      'markerId': _lookupId.schema,
    }),
  ],
};

final _endpointInput = InputField(_endpoint, (key, value) {
  final endpoint = WireEndpoint.fromJson(value);
  for (final entry in endpoint.toJson().entries) {
    if (entry.key != 'kind') _lookupId.decode(entry.key, entry.value);
  }
  return endpoint;
});

final _sheetItem = {
  'oneOf': [
    _object({
      'type': {'const': 'device'},
      'id': _id,
      'componentId': _id,
      'functionId': _id,
      'designation': _string,
      'kind': _string,
      'mode': _string,
      'position': _point,
      'rotation': _number,
      'mirrored': {'type': 'boolean'},
    }),
    _object({
      'type': {'const': 'continuation'},
      'id': _id,
      'linkId': _id,
      'label': _string,
      'direction': _string,
      'glyph': _string,
      'position': _point,
    }),
    _object({
      'type': {'const': 'corner'},
      'id': _id,
      'orientation': _string,
      'position': _point,
    }),
    _object(
      {
        'type': {'const': 'wire'},
        'id': _string,
        'from': _endpoint,
        'to': _endpoint,
        'automatic': _bool,
        'waypoints': _points,
        'route': _points,
      },
      {'conflict': _point},
    ),
  ],
};

final _port = _object(
  {
    'sheetId': _id,
    'endpoint': _endpoint,
    'position': _point,
    'direction': _point,
    'connectable': _bool,
  },
  {
    'designation': _string,
    'label': _string,
    'signal': _string,
    'componentId': _id,
    'terminalId': _id,
    'linkId': _id,
  },
);

final _diagnostic = _object(
  {
    'severity': {
      'enum': ['info', 'warning', 'error'],
    },
    'code': _string,
    'message': _string,
  },
  {
    'sheetId': _string,
    'deviceId': _string,
    'portLabel': _string,
    'wireId': _string,
    'position': _point,
    'graphicId': _string,
    'componentId': _string,
    'articleId': _string,
    'markerId': _string,
    'layoutId': _string,
  },
);

const _identity = {
  'documentId': _id,
  'sessionId': _string,
  'revision': _integer,
};
const _counts = {
  'devices': _integer,
  'continuations': _integer,
  'corners': _integer,
  'manualWires': _integer,
};

class Tool {
  Tool(
    this.name,
    this.description, {
    Map<String, InputField> required = const {},
    Map<String, InputField> optional = const {},
    this.result = const {},
    this.item,
    List<String> alternatives = const [],
  }) : input = InputObject(
         required: required,
         optional: {
           ...optional,
           'baseRevision': _revision,
           if (item != null) ...{'offset': _offset, 'limit': _limit},
         },
         alternatives: alternatives,
       );

  final String name;
  final String description;
  final InputObject input;
  final Json result;
  final Json? item;

  Json toJson() => {
    'name': name,
    'description': description,
    'annotations': {'readOnlyHint': true, 'openWorldHint': false},
    'inputSchema': input.schema,
    'outputSchema': {
      'type': 'object',
      'oneOf': [
        _object(
          {
            ..._identity,
            ...result,
            if (item != null) ...{
              'items': {'type': 'array', 'items': item, 'maxItems': maxLimit},
              'offset': _integer,
              'limit': _integer,
            },
          },
          {if (item != null) 'nextOffset': _integer},
        ),
        _object({..._identity, 'code': _string, 'message': _string}),
      ],
    },
  };
}

final tools = {
  for (final tool in [
    Tool(
      'project_info',
      'Identify the read-only snapshot and count stored objects.',
      result: {
        'name': _string,
        'counts': _object({
          'sheets': _integer,
          'components': _integer,
          ..._counts,
        }),
      },
    ),
    Tool(
      'list_sheets',
      'List sheets in drawing order with dimensions in sheet units.',
      item: _object({
        'id': _id,
        'name': _string,
        'number': _string,
        'designation': _string,
        'type': _string,
        'width': _number,
        'height': _number,
        ..._counts,
      }),
    ),
    Tool(
      'get_sheet',
      'Read devices, continuation markers, corners and wires in that order. Routes include automatic connections. Coordinates are in sheet units.',
      required: {'sheetId': _lookupId},
      result: {'sheetId': _id},
      item: _sheetItem,
    ),
    Tool(
      'list_ports',
      'List device, continuation and corner ports, optionally on one sheet. Use a connectable endpoint or designation with get_net.',
      optional: {'sheetId': _lookupId},
      item: _port,
    ),
    Tool(
      'get_net',
      'List all ports on the same electrical net across sheets. Select by endpoint or designation (e.g. -Q1:2 or a continuation label). sheetId scopes only the lookup.',
      optional: {
        'sheetId': _lookupId,
        'endpoint': _endpointInput,
        'designation': InputField.text(4096, forbidden: RegExp(r'\u0000')),
      },
      alternatives: ['endpoint', 'designation'],
      item: _port,
    ),
    Tool(
      'validate',
      'Check document integrity and connectivity. Electrical safety, compliance and print layout are outside this check.',
      result: {'valid': _bool},
      item: _diagnostic,
    ),
    Tool(
      'describe_actions',
      'Read the editor assistant’s action schemas. Standalone actions must be supplied alone. This server cannot run actions.',
      result: {'maxActions': _integer, 'maxCommands': _integer},
      item: _object({
        'op': _string,
        'standalone': _bool,
        'schema': {'type': 'object'},
      }),
    ),
  ])
    tool.name: tool,
};
