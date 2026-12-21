// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../assistant_actions.dart';
import '../cabinet_analysis.dart';
import '../cabinet_totals.dart';
import '../input_fields.dart';
import '../model.dart';
import '../physical_connections.dart';
import '../single_line.dart';
import '../validation.dart';
import '../wire_numbering.dart';
import '../wire_properties.dart';

typedef Json = Map<String, Object?>;

const maxLimit = 50;
const _string = {'type': 'string'};
const _id = {'type': 'string', 'maxLength': 128};
final _lookupId = InputField.text(128, pattern: ProjectLimits.identifier);
// Derived wire IDs encode two typed owner and port pairs.
final _wireId = InputField.text(
  533,
  pattern: RegExp(
    r'^(?:[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}|@auto:[a-zA-Z0-9_.:-]{1,263}>[a-zA-Z0-9_.:-]{1,263})$',
  ),
);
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
final _flag = InputField(_bool, (key, value) {
  if (value is bool) return value;
  throw EcadException(Msg.booleanExpected(key), code: 'invalid_schema');
});
final _designation = InputField.text(
  4096,
  // String.trim also treats NEXT LINE as whitespace.
  pattern: RegExp(r'[^\s\u0085]'),
  forbidden: RegExp(r'\u0000'),
);

Json _enum(List<Enum> values) => {
  'enum': [for (final v in values) v.name],
};

final _severity = InputField(_enum(DiagnosticSeverity.values), (key, value) {
  for (final severity in DiagnosticSeverity.values) {
    if (severity.name == value) return severity;
  }
  throw EcadException(Msg.invalidValueFor(key), code: 'invalid_schema');
});

Json _object(Json required, [Json optional = const {}]) => {
  'type': 'object',
  'properties': {...required, ...optional},
  'required': required.keys.toList(),
  'additionalProperties': false,
};

InputField _distinctIds(int max, CoreText error) => InputField(
  {
    'type': 'array',
    'items': _lookupId.schema,
    'minItems': 1,
    'maxItems': max,
    'uniqueItems': true,
  },
  (key, value) {
    if (value is List && value.isNotEmpty && value.length <= max) {
      final ids = value.map((v) => _lookupId.decode(key, v) as String).toSet();
      if (ids.length == value.length) return ids;
    }
    throw EcadException(error, code: 'invalid_schema');
  },
);

final _numberingValue = InputField.integer(1, 1000000, fallback: 1);
final _wireNumber = InputField.text(
  WireNumbering.maxNumber,
  forbidden: WireNumbering.forbidden,
  pattern: RegExp(r'.'),
);
final _rangeNumber = InputField.integer(1, WireNumberRange.maximum);
final _counterRange = InputObject(
  required: {'first': _rangeNumber, 'last': _rangeNumber},
);
const _storedNumber = {
  'conductorId': _integer,
  'storedNumber': _string,
  'storedFixed': _bool,
};
final _wireMatch = _object({
  ..._storedNumber,
  'wireId': _wireId.schema,
  'wireIds': {'type': 'array', 'items': _wireId.schema},
  'sheetId': _id,
  'series': _string,
});
InputField _choice<T extends Enum>(List<T> values) =>
    InputField(_enum(values), (key, value) {
      for (final option in values) {
        if (option.name == value) return option;
      }
      throw EcadException(Msg.invalidValueFor(key), code: 'invalid_schema');
    });

final _fixedWireNumber = InputObject(
  required: {'wireId': _wireId, 'number': _wireNumber},
);

InputField _numberInputs<T>(Json item, T Function(Object?) decode) =>
    InputField(
      {'type': 'array', 'items': item, 'maxItems': WireNumbering.maxInputs},
      (key, value) {
        if (value is! List || value.length > WireNumbering.maxInputs) {
          throw EcadException(Msg.invalidValueFor(key), code: 'invalid_schema');
        }
        return value.map<T>(decode).toList();
      },
    );

final _symbol = _object(
  {
    'key': _string,
    'kind': _string,
    'label': _string,
    'category': _string,
    'function': _string,
    'ports': _integer,
    'occurrences': _integer,
  },
  {
    'revision': _integer,
    'scale': _integer,
    'library': _string,
    'poles': _integer,
    'overcurrentPoles': _integer,
    'switchedNeutral': _bool,
  },
);

final _bridgeEnd = _object({
  'componentId': _id,
  'terminalId': _id,
  'designation': _string,
});

final _margins = _object({
  'left': _number,
  'top': _number,
  'right': _number,
  'bottom': _number,
});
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

final _source = _object({
  'netId': _id,
  'sheetId': _id,
  'markerId': _id,
  'linkId': _id,
  'name': _string,
  'scope': _string,
  'protective': _bool,
});
final _potential = _object(
  {'source': _source, 'distance': _integer},
  {'name': _string, 'conflict': _source},
);

Json _wireSource(Json type) {
  final entry = _object({'sheetId': _id, 'wireId': _id, 'value': type});
  return _object(
    {'origin': _enum(WireOrigin.values), 'source': entry},
    {'conflict': entry},
  );
}

const _colorCode = {'type': 'string', 'maxLength': ProjectLimits.maxWireColor};
const _wireClass = {'type': 'string', 'maxLength': ProjectLimits.maxWireClass};
final _wireProperties = {
  'effectiveCrossSectionMm2': _number,
  'effectiveColorCode': _colorCode,
  'effectiveWireClass': _wireClass,
  'propertySources': _object({}, {
    'crossSectionMm2': _wireSource(_number),
    'colorCode': _wireSource(_colorCode),
    'wireClass': _wireSource(_wireClass),
  }),
};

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
    _object(
      {
        'type': {'const': 'continuation'},
        'id': _id,
        'linkId': _id,
        'label': _string,
        'direction': _string,
        'glyph': _string,
        'position': _point,
      },
      {
        'pairGroup': _id,
        'manualOnly': _bool,
        'flow': _enum(ContinuationFlow.values),
        'scope': _string,
        'mode': _enum(ContinuationMode.values),
        'textSide': _enum(ContinuationSide.values),
        'nameAnchor': _point,
        'referenceAnchor': _point,
        'nameAngle': _integer,
        'referenceAngle': _integer,
        'verticalNameAngle': _integer,
        'verticalReferenceAngle': _integer,
        'referenceFormat': _string,
      },
    ),
    _object(
      {
        'type': {'const': 'corner'},
        'id': _id,
        'kind': _enum(JunctionKind.values),
        'orientation': _string,
        'position': _point,
      },
      {
        'manualPorts': {'type': 'array', 'items': _id},
      },
    ),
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
      {
        'crossSectionMm2': _number,
        'colorCode': _colorCode,
        'wireClass': _wireClass,
        ..._wireProperties,
        'potential': _potential,
        'conflict': _point,
        'unverified': _bool,
        'fromLeadLimit': _integer,
        'toLeadLimit': _integer,
        'cableId': _id,
        'coreId': _id,
        'coreName': _string,
      },
    ),
    _object(
      {
        'type': {'const': 'line'},
        'id': _id,
        'from': _point,
        'to': _point,
      },
      {'cableId': _id},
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
    'potential': _potential,
  },
);

final _diagnostic = _object(
  {
    'severity': _severity.schema,
    'code': _string,
    'messageKey': _string,
    'parameters': {'type': 'object'},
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
    'functionId': _string,
    'articleId': _string,
    'markerId': _string,
    'potential': _potential,
    'layoutId': _string,
    'railId': _string,
    'mechanicalId': _string,
  },
);

final _node = {
  'oneOf': [
    _object({'componentId': _id, 'terminalId': _id}),
    _object({'linkId': _id}),
    _object({'cornerId': _id}),
  ],
};
final _location = {
  'sheetId': _id,
  'position': _point,
  'componentId': _id,
  'deviceId': _id,
  'wireId': _string,
};
final _findingKey = _object(
  {'code': _string},
  {
    ..._location,
    'terminalId': _id,
    'ends': {
      'type': 'array',
      'minItems': 2,
      'maxItems': 2,
      'items': _object({'ref': _endpoint}, {'node': _node}),
    },
    'markerId': _id,
    'linkId': _id,
    'articleId': _id,
    'graphicId': _id,
    'layoutId': _id,
    'relatedId': _id,
  },
);
final _finding = _object(
  {
    'key': _findingKey,
    'code': _string,
    'severity': _severity.schema,
    'message': _string,
  },
  {..._location, 'potential': _potential},
);
final _actions = InputField({
  'type': 'array',
  'minItems': 1,
  'maxItems': AssistantActions.maxActions,
  'items': {'oneOf': AssistantActions.schemas.values.toList()},
  'if': {'minItems': 2},
  'then': {
    'not': {
      'contains': {
        'properties': {
          'op': {'enum': AssistantActions.standalone.toList()},
        },
      },
    },
  },
}, (_, value) => AssistantActions.decodeBatch(value));
final _selected = InputField(
  {
    'type': 'array',
    'items': _lookupId.schema,
    'maxItems': ProjectLimits.maxDevices,
    'uniqueItems': true,
  },
  (key, value) {
    if (value is List && value.length <= ProjectLimits.maxDevices) {
      final ids = {for (final id in value) _lookupId.decode(key, id) as String};
      if (ids.length == value.length) return ids;
    }
    throw const EcadException(
      Msg.invalidDeviceSelection,
      code: 'invalid_schema',
    );
  },
);
final _affected = _object(
  {
    'type': _string,
    'id': _string,
    'change': {
      'enum': ['created', 'updated', 'deleted'],
    },
  },
  {'sheetId': _id},
);

final _occurrence = _object({
  'sheetId': _id,
  'componentId': _id,
  'deviceId': _id,
  'functionId': _id,
  'position': _point,
  'mode': _enum(OccurrenceMode.values),
  'isMain': _bool,
  'isPreferred': _bool,
});
final _terminal = _object(
  {'componentId': _id, 'terminalId': _id, 'designation': _string},
  {'netId': _id},
);
final _cableEnd = _object(const {}, {
  'componentId': _id,
  'externalTarget': _string,
  'glandComponentId': _id,
  'glandHole': _integer,
});
final _component = _object(
  {
    'componentId': _id,
    'designation': _string,
    'kind': _enum(ComponentKind.values),
    'usage': _enum(ComponentUsage.values),
    'quantity': _object({
      'unit': _enum(QuantityUnit.values),
      'amount': {
        'type': ['string', 'null'],
      },
    }),
    'procurement': _object(
      {'source': _enum(ProcurementSource.values)},
      {'includedInComponentId': _id},
    ),
    'occurrences': _integer,
    'mountingViews': _integer,
  },
  {
    'articleId': _id,
    'glandHoles': _integer,
    'cable': _object(
      {
        'type': _string,
        'coreCount': {..._integer, 'minimum': 1},
        'from': _cableEnd,
        'to': _cableEnd,
      },
      {
        'cores': {
          'type': 'array',
          'items': _object(
            {'id': _id, 'name': _string},
            {
              'connection': _object({
                'wireId': _string,
                'from': _endpoint,
                'to': _endpoint,
              }),
            },
          ),
        },
        'shield': _object({
          'id': _id,
          'termination': _enum(ShieldTermination.values),
        }),
      },
    ),
    'rowKey': _string,
    'auxiliaryOnly': _bool,
    'stripId': _id,
    'terminalNumber': _string,
    'installedReserve': _bool,
    'order': _integer,
    'placementId': _id,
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
    this._description, {
    Map<String, InputField> required = const {},
    Map<String, InputField> optional = const {},
    this.live = false,
    this.result = const {},
    this.optionalResult = const {},
    this.error = const {},
    this.optionalError = const {},
    this.item,
    List<String> alternatives = const [],
  }) : input = InputObject(
         required: required,
         optional: {
           ...optional,
           if (!live && !required.containsKey('baseRevision'))
             'baseRevision': _revision,
           if (item != null) ...{'offset': _offset, 'limit': _limit},
         },
         alternatives: alternatives,
       );

  final String name;
  final Object _description;
  String get description => switch (_description) {
    CoreText text => text.render(),
    final value => value as String,
  };
  final InputObject input;
  final bool live;
  final Json result;
  final Json optionalResult;
  final Json error;
  final Json optionalError;
  final Json? item;

  Json toJson({bool editor = false}) => {
    'name': name,
    'description': description,
    'annotations': {
      'readOnlyHint': name != 'propose_actions',
      'openWorldHint': false,
    },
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
          {...optionalResult, if (item != null) 'nextOffset': _integer},
        ),
        _object(
          {..._identity, ...error, 'code': _string, 'message': _string},
          {
            ...optionalError,
            if (name == 'get_net') ...{
              'candidates': {
                'type': 'array',
                'items': {
                  'oneOf': [
                    _endpoint,
                    _object(
                      {'designation': _string},
                      {'stripId': _id, 'componentId': _id},
                    ),
                  ],
                },
              },
              'wireCandidates': {'type': 'array', 'items': _wireMatch},
            },
          },
        ),
        if (editor || live)
          _object(
            {'code': _string, 'message': _string},
            {
              'status': {'const': 'awaiting_confirmation'},
            },
          ),
        if (name == 'editor_status')
          _object({
            'status': {'const': 'awaiting_confirmation'},
          }),
      ],
    },
  };
}

final _lineEnds = _object({'from': _endpoint, 'to': _endpoint});
final _lineIssue = _object(
  {'code': _string, 'message': _string, 'sheetId': _id, 'deviceId': _id},
  {
    'componentId': _id,
    'functionId': _id,
    'graphicId': _id,
    'before': _lineEnds,
    'after': _lineEnds,
  },
);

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
      'List sheets in drawing order with dimensions in sheet units, lineSourceId for linked overviews and projection settings for mounting views.',
      item: _object(
        {
          'id': _id,
          'name': _string,
          'number': _string,
          'designation': _string,
          'type': _string,
          'width': _number,
          'height': _number,
          ..._counts,
        },
        {
          'lineSourceId': _id,
          'layoutId': _id,
          'projection': _enum(MountingProjection.values),
          'originMm': _point,
          'scaleDenominator': _number,
          'showMeasures': _bool,
        },
      ),
    ),
    Tool(
      'get_sheet',
      'Read devices, continuation markers, corners, wires and straight lines in that order. Lines on analysed sheets appear in drawing order. Use the line id as graphicId in mark_cable. Devices sort by full designation and markers by label, with ID as the tie-breaker. Corners and wires sort by ID. Routes include automatic connections. Wire fields give local values, effective values and their sources. Coordinates are in sheet units.',
      required: {'sheetId': _lookupId},
      result: {'sheetId': _id},
      item: _sheetItem,
    ),
    Tool(
      'list_ports',
      'List device, continuation and corner ports, optionally on one sheet. Ports sort by full designation and then endpoint ID, with unnamed corners last. Use a connectable endpoint or designation with get_net.',
      optional: {'sheetId': _lookupId},
      item: _port,
    ),
    Tool(
      'get_net',
      'List all ports on the same electrical net across sheets. Select by endpoint, designation or wireNumber. A designation can match a port, continuation or printed wire number. Use wireNumber for numbers only, optionally with sheetId or series (project ID, sheet ID, structure prefix or potential group). The wireMatch result includes local wireIds. A full port designation takes precedence over a sheet-relative name even if its owner is unplaced. Use sheetId to scope a local port or stripId for a tier number. Ambiguous designations return endpoints in candidates and wire matches in wireCandidates. Sort by full designation, then endpoint ID, with unnamed corners last.',
      optional: {
        'sheetId': _lookupId,
        'stripId': _lookupId,
        'endpoint': _endpointInput,
        'designation': _designation,
        'wireNumber': _designation,
        'series': _designation,
      },
      alternatives: ['endpoint', 'designation', 'wireNumber'],
      optionalResult: {'wireMatch': _wireMatch},
      item: _port,
    ),
    Tool(
      'list_findings',
      'List current findings on a structurally valid project. Project-wide findings come first, then sheets in drawing order. Each group sorts by code, stable key IDs and current IDs. When wires compete for the only available route, the later wire in document order gets no_route. Filters combine before paging. Compare the structured key across revisions, preserving duplicates. Location fields may change independently. Use validate for structural errors.',
      optional: {
        'sheetId': _lookupId,
        'code': _lookupId,
        'severity': _severity,
      },
      item: _finding,
    ),
    Tool(
      'list_terminal_bridges',
      'List actual bridge edges in chain order with their two isolated levels. Protective contacts require a manual check.',
      optional: {'stripId': _lookupId},
      item: _object(
        {
          'stripId': _id,
          'chain': _integer,
          'position': _integer,
          'kind': _string,
          'a': _bridgeEnd,
          'b': _bridgeEnd,
          'protective': _bool,
        },
        {'potential': _string},
      ),
    ),
    Tool(
      'list_connector_pins',
      'List connector contacts in physical order, including unplaced contacts. A counterpart without a matching pin has no counterpartTerminalId.',
      optional: {'componentId': _lookupId},
      item: _object(
        {
          'componentId': _id,
          'designation': _string,
          'kind': _string,
          'functionId': _id,
          'terminalId': _id,
          'pin': _string,
          'address': _string,
          'position': _integer,
          'wiringOccurrences': _integer,
          'referenceOccurrences': _integer,
          'wireEnds': _integer,
          'protective': _bool,
        },
        {
          'counterpartId': _id,
          'counterpartTerminalId': _id,
          'potential': _string,
        },
      ),
    ),
    Tool(
      'list_terminal_strips',
      'List physical terminal strips including empty strips. Width sums known body widths only. Contact counts use wiring symbols on analysed sheets.',
      item: _object({
        'stripId': _id,
        'designation': _string,
        'bodies': _integer,
        'levels': _integer,
        'installedReserves': _integer,
        'knownWidthMm': _number,
        'unknownWidths': _integer,
        'contacts': _integer,
        'occupied': _integer,
        'wireEnds': _integer,
      }),
    ),
    Tool(
      'list_terminal_levels',
      'List isolated levels in strip order. Each componentId represents one physical body, even if its width or article appears on several levels. Contacts count physical wire ends.',
      optional: {'stripId': _lookupId},
      item: _object(
        {
          'stripId': _id,
          'componentId': _id,
          'number': _string,
          'position': _integer,
          'installedReserve': _bool,
          'level': _integer,
          'key': _string,
          'functionId': _id,
          'terminalId': _id,
          'signal': _string,
          'occurrences': _integer,
          'occupied': _integer,
          'wireEnds': _integer,
          'contacts': {
            'type': 'array',
            'items': _object({
              'portId': _id,
              'label': _string,
              'wireEnds': _integer,
            }),
          },
        },
        {'order': _integer, 'widthMm': _number, 'articleId': _id},
      ),
    ),
    Tool(
      'list_report_rows',
      'Read a wiring, terminal, connection point, potential, label, mounting material, cable or cable core report without adding a sheet. Cells follow the columns in the document language. Labels provide text for printing. Only use recorded quantities for ordering. Material entries and assembly parts can overlap. If an item has nextPartOffset, repeat its offset with partOffset set to that cursor. Append componentIds and concatenate each cell by column until the cursor disappears, then follow nextOffset.',
      optional: {'partOffset': _offset},
      required: {
        'kind': InputField(
          _enum(BomReportKind.wiringReports),
          (_, value) => BomReportKind.parseWiringReport(value),
        ),
      },
      result: {
        'kind': _enum(BomReportKind.wiringReports),
        'language': _string,
        'columns': {'type': 'array', 'items': _string},
      },
      item: _object(
        {
          'sourceKey': _string,
          'componentIds': {'type': 'array', 'items': _id},
          'cells': {'type': 'array', 'items': _string},
        },
        {'partOffset': _integer, 'nextPartOffset': _integer},
      ),
    ),
    Tool(
      'list_properties',
      Msg.listPropertiesHelp,
      required: {'componentId': _lookupId},
      optional: {'sheetId': _lookupId, 'deviceId': _lookupId},
      item: _object(
        {
          'propertyId': _id,
          'key': _string,
          'name': _string,
          'scope': _string,
          'type': _string,
          'proposable': _bool,
        },
        {
          'source': _string,
          'sourceId': _id,
          'group': _string,
          'precision': _integer,
          'unit': _string,
          'value': {
            'oneOf': [
              _string,
              _bool,
              {'type': 'integer'},
            ],
          },
        },
      ),
    ),
    Tool(
      'list_components',
      'Find components by full designation, strip and terminal number, article or BOM row. Set cable to true for type, count, ends, core assignments and shield. Without cores, all positions are free and numbered from 1. Gland holes default to 1. Resolve each end or gland by componentId. A cable and a device may share a designation. represented selects components with or without a drawing or mounting view. Auxiliary copies without a main function have auxiliaryOnly true and no BOM rowKey. Use componentId for further lookups.',
      optional: {
        'componentId': _lookupId,
        'designation': _designation,
        'cable': _flag,
        'stripId': _lookupId,
        'terminalNumber': InputField.text(64, forbidden: RegExp(r'\u0000')),
        'articleId': _lookupId,
        'rowKey': InputField.text(160, forbidden: RegExp(r'\u0000')),
        'represented': _flag,
      },
      item: _component,
    ),
    Tool(
      'list_bom_items',
      'List bill of materials rows in pieces or millimetres. Purchase quantities exclude stock and included items. Order and surplus include whole packs and are omitted for unknown demand. Filter on whether any component is represented. Pass rowKey to list_components.',
      optional: {'represented': _flag},
      item: _object(
        {
          'rowKey': _string,
          'unit': _enum(QuantityUnit.values),
          'knownBaseUnits': _integer,
          'unknownQuantities': _integer,
          'purchaseKnownBaseUnits': _integer,
          'purchaseUnknownQuantities': _integer,
          'components': _integer,
          'represented': _integer,
        },
        {
          'articleId': _id,
          'packsToPurchase': _integer,
          'orderBaseUnits': _integer,
          'surplusBaseUnits': _integer,
        },
      ),
    ),
    Tool(
      'list_bom_parts',
      'List project-wide assembly members and required accessories, separate from procurement. knownPieces is an exact decimal integer string. An incomplete row has additional unknown demand.',
      item: _object({
        'articleId': _id,
        'role': _enum(ArticlePartRole.values),
        'knownPieces': _string,
        'incomplete': _bool,
      }),
    ),
    Tool(
      'list_articles',
      'List catalogue articles by part number. Combine query words or whole-field masks (* and ?) with exact case-insensitive manufacturer and partNumber filters. Set assigned to false for unused articles. packBaseUnits counts pieces or millimetres. massKg is the declared mass of a complete piece or one metre. attachments is a count.',
      optional: {
        'assigned': _flag,
        'query': InputField.text(256, forbidden: RegExp(r'\u0000')),
        'manufacturer': InputField.text(200, forbidden: RegExp(r'\u0000')),
        'partNumber': InputField.text(200, forbidden: RegExp(r'\u0000')),
        'unit': InputField(
          _enum(QuantityUnit.values),
          (key, value) => jsonEnum({key: value}, key, QuantityUnit.values),
        ),
        'incomplete': _flag,
        'duplicate': _flag,
      },
      item: _object(
        {
          'articleId': _id,
          'components': _integer,
          'unit': _enum(QuantityUnit.values),
          'incomplete': _bool,
          'duplicate': _bool,
          'attachments': _integer,
        },
        {
          'rowKey': _string,
          'massKg': _number,
          'ductAreaMm2': _number,
          'widthMm': _number,
          'depthMm': _number,
          'cableDiameterMm': _number,
          'packBaseUnits': _integer,
          'packsToPurchase': _integer,
        },
      ),
    ),
    Tool(
      'list_article_parts',
      'Expand one piece of the article into required accessories and assembly members. Counts include nested requirements, grouped by article ID and role. These are separate from procurement totals.',
      required: {'articleId': _lookupId},
      item: _object({
        'articleId': _id,
        'role': _enum(ArticlePartRole.values),
        'count': _integer,
      }),
    ),
    Tool(
      'list_functions',
      'List the electrical functions of a component in definition order with their terminal IDs and counts of wiring and reference occurrences across all sheets, including drafts. Set represented to false to find functions with no occurrence. To continue a long terminal list, keep offset and pass nextTerminalOffset as terminalOffset for that function.',
      required: {'componentId': _lookupId},
      optional: {
        'represented': _flag,
        'terminalOffset': InputField.integer(0, 256),
      },
      item: _object(
        {
          'componentId': _id,
          'functionId': _id,
          'name': _string,
          'terminalIds': {'type': 'array', 'items': _id, 'maxItems': 256},
          'wiringOccurrences': _integer,
          'referenceOccurrences': _integer,
        },
        {
          'terminalLevel': _integer,
          'terminalOffset': _integer,
          'nextTerminalOffset': _integer,
        },
      ),
    ),
    Tool(
      'list_occurrences',
      'List schematic occurrences of a component, including reference symbols. Optionally omit one device.',
      required: {'componentId': _lookupId},
      optional: {'exceptDeviceId': _lookupId},
      item: _occurrence,
    ),
    Tool(
      'list_cross_references',
      'List every other occurrence of this component, including drafts and hidden references. Main first, then the project order. isPreferred identifies the preferred occurrence of its function. For visible text and contact images use list_reference_rows.',
      required: {'deviceId': _lookupId},
      item: _occurrence,
    ),
    Tool(
      'list_reference_rows',
      'Read the visible references at a device in document language. Text targets precede contact image rows. Mirror rows include terminal labels. Unused contacts have no deviceId, sheetId or reference. A changeover in a cross has one row shared by both columns.',
      required: {'deviceId': _lookupId},
      item: _object(
        {
          'kind': {
            'enum': [
              'text',
              ...ContactImageForm.values.map((form) => form.name),
            ],
          },
          'functionId': _id,
        },
        {
          'sheetId': _id,
          'deviceId': _id,
          'reference': _string,
          'symbol': _string,
          'left': _string,
          'right': _string,
        },
      ),
    ),
    Tool(
      'list_mounting_layouts',
      'List physical mounting surfaces once, with enclosure and plate IDs, margins and usable depth in millimetres.',
      item: _object(
        {
          'layoutId': _id,
          'name': _string,
          'widthMm': _number,
          'heightMm': _number,
          'marginsMm': _margins,
          'rails': _integer,
          'placements': _integer,
          'zones': _integer,
          'openings': _integer,
          'busbars': _integer,
          'ducts': _integer,
          'wiring': _object({
            'hinge': _enum(DoorHinge.values),
            'reserveMm': _number,
            'loopMm': _number,
          }),
          'measures': _integer,
          'cabinetTotals': _object(
            {
              'knownMassKg': _number,
              'knownLossWatts': _number,
              'unknownMassCount': _integer,
              'unknownLossCount': _integer,
            },
            {'massKg': _number, 'lossWatts': _number},
          ),
        },
        {
          'surfaceComponentId': _id,
          'enclosureComponentId': _id,
          'usableDepthMm': _number,
          'floorOffsetMm': _number,
        },
      ),
    ),
    Tool(
      'list_mounting_zones',
      'List the restricted rectangles on a mounting surface in mm, from the top left.',
      required: {'layoutId': _lookupId},
      item: _object({
        'x': _number,
        'y': _number,
        'width': _number,
        'height': _number,
      }),
    ),
    Tool(
      'list_drilling',
      'List physical openings once, by centre in mm from the lower left of the front face. A round opening has its diameter in widthMm.',
      required: {'layoutId': _lookupId},
      item: _object(
        {
          'id': _id,
          'xMm': _number,
          'fromBottomMm': _number,
          'widthMm': _number,
          'heightMm': _number,
          'round': _bool,
        },
        {'ownerId': _id, 'clearanceMm': _number},
      ),
    ),
    Tool(
      'list_ducts',
      'List duct cuts and fill on a mounting surface. Dimensions are in mm from the front upper left. Fill counts each cable with a known outside diameter once, otherwise individual conductor areas. Unknown areas are excluded and counted in unknown.',
      required: {'layoutId': _lookupId},
      item: _object({
        'layoutId': _id,
        'id': _id,
        'name': _string,
        'articleId': _id,
        'materialComponentId': _id,
        'startMm': _point,
        'lengthMm': _number,
        'axis': _enum(RailAxis.values),
        'widthMm': _number,
        'depthMm': _number,
        'areaMm2': _number,
        'usedMm2': _number,
        'count': _integer,
        'unknown': _integer,
        'percent': _number,
        'limitPercent': _number,
        'full': _bool,
      }),
    ),
    Tool(
      'list_cabinet_routes',
      'List physical wire and core routes touching this mounting surface. Each leg uses local mm from the top left. Total length includes the reserve and any door loop once.',
      required: {'layoutId': _lookupId},
      item: _object(
        {
          'wireId': _string,
          'sheetId': _id,
          'from': _string,
          'to': _string,
          'lengthMm': _number,
          'reserveMm': _number,
          'loopMm': _number,
          'legs': {
            'type': 'array',
            'items': _object({
              'layoutId': _id,
              'lengthMm': _number,
              'pointsMm': _points,
              'ductIds': {'type': 'array', 'items': _id},
            }),
          },
        },
        {'cableId': _id, 'coreId': _id},
      ),
    ),
    Tool(
      'list_cabinet_issues',
      'List wiring and duct fill warnings for a mounting surface. Routing failures identify the connection point on the source schematic.',
      required: {'layoutId': _lookupId},
      item: _diagnostic,
    ),
    Tool(
      'list_busbars',
      'List busbar cuts in mm from the top left. Stock totals include all cuts of the same inventory item across all surfaces. Mechanical placement does not imply electrical connectivity.',
      required: {'layoutId': _lookupId},
      item: _object(
        {
          'id': _id,
          'conductor': _string,
          'axis': _enum(RailAxis.values),
          'startMm': _point,
          'lengthMm': _number,
          'widthMm': _number,
          'stockStatus': _enum(RailStockStatus.values),
        },
        {
          'requiredStockMm': _number,
          'stockMm': _integer,
          'thicknessMm': _number,
          'clearanceMm': _number,
          'lossWatts': _number,
          'materialComponentId': _id,
        },
      ),
    ),
    Tool(
      'list_mounting_dimensions',
      'List measured lengths and dimension endpoints in physical mm from the top left of the surface.',
      required: {'layoutId': _lookupId},
      item: _object({
        'id': _id,
        'fromMm': _point,
        'toMm': _point,
        'axis': _enum(MeasureAxis.values),
        'offsetMm': _number,
        'lengthMm': _number,
      }),
    ),
    Tool(
      'list_cabinet_items',
      'List components and cuts contributing to the enclosure totals of this layout, across all shared surfaces. Missing mass or internal device and bar losses are unknown.',
      required: {'layoutId': _lookupId},
      item: _object(
        {'id': _id, 'kind': _enum(CabinetItemKind.values), 'layoutId': _id},
        {
          'componentId': _id,
          'massKg': _number,
          'massIncludedInId': _id,
          'lossWatts': _number,
          'lengthMm': _number,
        },
      ),
    ),
    Tool(
      'list_din_rails',
      'List DIN rail cuts in mm. Free length excludes end reserves and occupied profile spans. longestStartMm is an offset along the rail. Stock totals refer to all cuts of the same inventory item.',
      optional: {'layoutId': _lookupId},
      item: _object(
        {
          'layoutId': _id,
          'railId': _id,
          'name': _string,
          'axis': _enum(RailAxis.values),
          'startMm': _point,
          'lengthMm': _number,
          'widthMm': _number,
          'reserveStartMm': _number,
          'reserveEndMm': _number,
          'stockStatus': _enum(RailStockStatus.values),
          'freeMm': _number,
          'longestMm': _number,
        },
        {
          'depthMm': _number,
          'profileType': _string,
          'materialComponentId': _id,
          'requiredStockMm': _number,
          'stockMm': _integer,
          'longestStartMm': _number,
        },
      ),
    ),
    Tool(
      'list_mounting',
      'List placements even outside visible views. Centers and unrotated dimensions use millimetres, rotation uses degrees. Entry includes unresolved external cables.',
      required: {'componentId': _lookupId},
      item: _object(
        {'componentId': _id, 'layoutId': _id, 'designation': _string},
        {
          'dimensionsMm': _object(
            {'width': _number, 'height': _number},
            {'depth': _number},
          ),
          'entry': _enum(CableEntry.values),
          'placementId': _id,
          'railId': _id,
          'requirements': _object({}, {
            'clearanceMm': _margins,
            'frontMm': _number,
            'minHeightMm': _number,
            'maxHeightMm': _number,
            'railType': _string,
            'lossWatts': _number,
            'heatSensitive': _bool,
            'entry': _enum(CableEntry.values),
          }),
          'centerMm': _point,
          'rotation': _number,
          'sheetId': _id,
        },
      ),
    ),
    Tool(
      'list_terminals',
      'List physical terminals of a component. Wired terminals have a netId for list_net_terminals and list_net_wires in this snapshot.',
      required: {'componentId': _lookupId},
      item: _terminal,
    ),
    Tool(
      'list_wiring_ports',
      'List connectable symbol ports for a component or one of its terminals. wired describes the individual port. Pass endpoint to get_net.',
      required: {'componentId': _lookupId},
      optional: {'terminalId': _lookupId},
      item: _object({
        'componentId': _id,
        'terminalId': _id,
        'sheetId': _id,
        'endpoint': _endpoint,
        'label': _string,
        'wired': _bool,
      }),
    ),
    Tool(
      'list_net_terminals',
      'List physical terminals on a net across sheets. Use exceptTerminalId to omit the starting terminal.',
      required: {'netId': _lookupId},
      optional: {'exceptTerminalId': _lookupId},
      item: _terminal,
    ),
    Tool(
      'list_net_wires',
      'List manual and automatic wires on a net with endpoints, nodes and property sources. Local values override connected values per field. Unresolved conflicts omit the effective value. Potential distance counts pole pairs from the source. Conflicts report two sources and omit the resolved name. terminalId restricts the result to wires directly touching that terminal.',
      required: {'netId': _lookupId},
      optional: {'terminalId': _lookupId},
      item: _object(
        {
          'netId': _id,
          'sheetId': _id,
          'wireId': _string,
          'from': _endpoint,
          'to': _endpoint,
          'fromNode': _node,
          'toNode': _node,
          'automatic': _bool,
        },
        {..._wireProperties, ..._storedNumber, 'potential': _potential},
      ),
    ),
    Tool(
      'list_physical_connections',
      'List physical connections on analysed sheets, one row per wire. A wireId selects its whole path. A terminalId selects paths ending at that contact, without crossing a bridge or connector pair. Group by firstWireId and order by zero-based stepIndex. A closed ring has no outer endpoints. Each row includes available wire properties and their source IDs.',
      optional: {
        'sheetId': _lookupId,
        'netId': _lookupId,
        'wireId': _wireId,
        'terminalId': _lookupId,
      },
      item: _object(
        {
          'netId': _id,
          'sheetId': _id,
          'firstWireId': _string,
          'wireId': _string,
          'automatic': _bool,
          'reversed': _bool,
          'stepIndex': _integer,
          'stepCount': _integer,
          'stepFrom': _endpoint,
          'stepTo': _endpoint,
          'closed': _bool,
        },
        {
          ..._wireProperties,
          ..._storedNumber,
          'potential': _potential,
          'from': _endpoint,
          'to': _endpoint,
          'fromNode': _node,
          'toNode': _node,
        },
      ),
    ),
    Tool(
      'list_connection_targets',
      'Follow both sides of a wire through local branches to each first device pin or continuation marker. Side refers to the stored wire direction. Use a wireId from list_net_wires or list_physical_connections.',
      required: {'wireId': _wireId},
      item: _object({
        'netId': _id,
        'sheetId': _id,
        'side': _enum(WireSide.values),
        'endpoint': _endpoint,
        'node': _node,
        'reachingWireId': _string,
      }),
    ),
    Tool(
      'list_continuations',
      'List continuation markers, optionally for one link. fromMarkerId finds the configured counterparts in the same scope. wired is local to the marker. Only connected potential or earth markers on analysed sheets supply a source.',
      optional: {'linkId': _lookupId, 'fromMarkerId': _lookupId},
      item: _object(
        {
          'linkId': _id,
          'sheetId': _id,
          'markerId': _id,
          'position': _point,
          'glyph': _enum(ContinuationGlyph.values),
          'flow': _enum(ContinuationFlow.values),
          'scope': _string,
          'mode': _enum(ContinuationMode.values),
          'wired': _bool,
        },
        {'netId': _id, 'source': _source},
      ),
    ),
    Tool(
      'preview_wire_numbering',
      'Preview physical wire numbers without saving. Omitted options retain the project settings and fixed numbers. A fixed list replaces all fixed assignments. Fields must include one counter, sheet for sheet scope, and group only and always for structure or potentialKind. Changing scope resets omitted fields. Numbers are unique project-wide except explicit fixed sharing in one net. Ranges reserve inclusive counter values. Case and leading zeroes do not distinguish numbers. A sheetId filters results only. Only explicit pairs without branches join sheets. firstWireId belongs to sheetId. A locked wire without a number returns an empty number.',
      optional: {
        'sheetId': _lookupId,
        'start': InputField.integer(1, 1000000),
        'step': InputField.integer(1, 1000000),
        'digits': InputField.integer(1, WireNumbering.maxDigits),
        'scope': _choice(WireNumberScope.values),
        'separator': InputField.text(8, forbidden: WireNumbering.forbidden),
        'fields': _numberInputs<WireNumberField>(
          _enum(WireNumberField.values),
          (value) =>
              _choice(WireNumberField.values).decode('fields', value)
                  as WireNumberField,
        ),
        'ranges': _numberInputs<WireNumberRange>(_counterRange.schema, (value) {
          final range = _counterRange.decode(value, Msg.schemaWireRange);
          return WireNumberRange(range['first'] as int, range['last'] as int);
        }),
        'prefix': InputField.text(
          WireNumbering.maxPrefix,
          forbidden: WireNumbering.forbidden,
        ),
        'fixed': _numberInputs<FixedWireNumber>(_fixedWireNumber.schema, (
          value,
        ) {
          final row = _fixedWireNumber.decode(value, Msg.schemaFixedWireNumber);
          return (
            wireId: row['wireId'] as String,
            number: row['number'] as String,
          );
        }),
        'reserved': _numberInputs<String>(
          _wireNumber.schema,
          (value) => _wireNumber.decode('reserved', value) as String,
        ),
      },
      item: _object(
        {
          'sheetId': _id,
          'firstWireId': _wireId.schema,
          'stepCount': _integer,
          'closed': _bool,
          'number': _string,
          'fixed': _bool,
          'locked': _bool,
          'position': _point,
        },
        {
          ..._storedNumber,
          'address': _string,
          'from': _endpoint,
          'to': _endpoint,
          'fromSheetId': _id,
          'toSheetId': _id,
          'sheetIds': {'type': 'array', 'items': _id},
        },
      ),
    ),
    Tool(
      'list_single_line',
      'Compare feeder functions on analysed single-line and multi-line sheets. Paired means both views exist. Reference symbols contribute no wires.',
      item: _object(
        {
          'componentId': _id,
          'functionId': _id,
          'designation': _string,
          'status': _enum(LineViewStatus.values),
        },
        {
          'singleSheetId': _id,
          'singleDeviceId': _id,
          'multiSheetId': _id,
          'multiDeviceId': _id,
        },
      ),
    ),
    Tool(
      'list_line_differences',
      'Compare electrical connections across diagrams. With a linked overview sheetId, list function and line changes against its source and mapping warnings. Before endpoints refer to the overview, after endpoints to the source. Preview refresh_line_view alone in preview_actions to update derived lines.',
      optional: {'sheetId': _lookupId},
      result: {'canRefresh': _bool, 'refreshCount': _integer},
      item: _lineIssue,
    ),
    Tool(
      'preview_line_view',
      'Preview the opposite diagram for a sheet. Count reference symbols and non-electrical drawing lines and list skipped or incomplete connections. No changes are saved.',
      required: {'sheetId': _lookupId},
      result: {
        'sheetType': _enum(SheetType.values),
        'symbols': _integer,
        'lines': _integer,
      },
      item: _lineIssue,
    ),
    Tool(
      'preview_device_numbering',
      'Preview changed designations in drawing order by structure and letters. Select componentIds explicitly for reference-only mains. Protected and locked components are excluded. convertProfile applies saved class overrides. aboveMaximum defaults to the project preference.',
      optional: {
        'sheetId': _lookupId,
        'componentIds': _distinctIds(
          ProjectLimits.maxComponents,
          Msg.invalidNumberingSelection,
        ),
        'convertProfile': _flag,
        'aboveMaximum': _flag,
        'start': _numberingValue,
        'step': _numberingValue,
      },
      item: _object(
        {
          'componentId': _id,
          'deviceId': _id,
          'sheetId': _id,
          'before': _string,
          'after': _string,
        },
        {'address': _string},
      ),
    ),
    Tool(
      'list_blocks',
      'List current block variants, revision IDs and typed parameters. Use the revision ID with insert_block in preview_actions.',
      item: _object({
        'familyId': _id,
        'variantId': _id,
        'revisionId': _id,
        'name': _string,
        'variant': _string,
        'parameters': {
          'type': 'array',
          'items': _object(
            {'key': _id, 'type': _string, 'required': _bool},
            {
              'target': _id,
              'initial': {
                'type': ['string', 'boolean'],
              },
            },
          ),
        },
        'pins': {'type': 'array', 'items': _id},
      }),
    ),
    Tool(
      'list_block_instances',
      'List linked instances and their interface pins. Pass instanceId and sheetId to a single update_block, save_block or detach_block preview.',
      optional: {'sheetId': _lookupId},
      item: _object({
        'instanceId': _id,
        'revisionId': _id,
        'variantId': _id,
        'sheetId': _id,
        'outdated': _bool,
        'pins': {
          'type': 'array',
          'items': _object({'key': _id, 'deviceId': _id, 'portId': _id}),
        },
      }),
    ),
    Tool(
      'list_symbols',
      'List IEC symbols in library order with usage counts. Filter by library key or set usedOnly for placed symbols. kind is the command value.',
      optional: {'key': _lookupId, 'usedOnly': _flag},
      item: _symbol,
    ),
    Tool(
      'list_symbol_replacements',
      'List compatible symbols for all selected devices on a sheet. Placement and routing checks run when the edit is applied.',
      required: {
        'sheetId': _lookupId,
        'deviceIds': _distinctIds(
          ProjectLimits.maxDevices,
          Msg.updateRequiresDistinctDeviceIds,
        ),
      },
      item: _symbol,
    ),
    Tool(
      'validate',
      'Check document integrity and connectivity. Electrical safety, compliance and print layout are outside this check.',
      result: {'valid': _bool},
      item: _diagnostic,
    ),
    Tool(
      'describe_actions',
      'Read the editor assistant’s action schemas. Supply standalone actions alone. On a mounting sheet use set_duct with stock in metres and the axis start in mm. Omit ductId to insert, pass it to replace. Use delete_duct to remove a cut and set_cabinet_wiring to set a door hinge, loop and reserve. In set_cable_cores, positions start at 1. An empty wireId releases the core. Omitted values stay unchanged. Use preview_actions to simulate a batch without saving.',
      result: {'maxActions': _integer, 'maxCommands': _integer},
      item: _object({
        'op': _string,
        'standalone': _bool,
        'schema': {'type': 'object'},
      }),
    ),
    Tool(
      'preview_actions',
      'Simulate one atomic batch from describe_actions on the read-only snapshot. Supply its baseRevision. A block_text_conflict requires a separate decision in the editor. sheetId defaults to the first sheet. For selection operations pass selectedDeviceIds on that sheet. validate runs alone without advancing the revision. Undo and redo require editor history. When requiresConfirmation is true, wireNumberReview lists bindings, possible targets and choices for the editor. IDs are provisional. The UTF-8 encoded structuredContent is limited to 256 KiB. The entire JSON-RPC response, including the text copy, is limited to 1 MiB. No changes are saved.',
      required: {'baseRevision': _revision, 'actions': _actions},
      optional: {'sheetId': _lookupId, 'selectedDeviceIds': _selected},
      result: {
        'valid': {'const': true},
        'sheetId': _id,
        'newRevision': _integer,
        'requiresConfirmation': {'type': 'boolean'},
        'wireNumberReview': {
          'type': 'array',
          'items': {'type': 'object'},
        },
        'createdIds': {'type': 'array', 'items': _string},
        'affected': {'type': 'array', 'items': _affected},
        'bomChanges': {
          'type': 'array',
          'items': _object(
            {
              'rowKey': _string,
              'unit': _string,
              'before': _string,
              'after': _string,
            },
            {'articleId': _id, 'name': _string},
          ),
        },
        'introduced': {'type': 'array', 'items': _finding},
        'resolved': {'type': 'array', 'items': _finding},
        'persisting': _integer,
      },
      error: {
        'valid': {'const': false},
      },
      optionalError: {
        'confirmation': _object(
          {
            'kind': {'const': 'block_text'},
            'instanceId': _id,
            'memberId': _id,
          },
          {
            'template': _string,
            'rendered': _string,
            'edited': _string,
            'default': {'const': 'preserve'},
            'choices': {
              'const': ['preserve', 'literal'],
            },
          },
        ),
      },
    ),
  ])
    tool.name: tool,
};

final _requestFields = {
  'documentId': _lookupId,
  'sessionId': _lookupId,
  'requestId': _lookupId,
};

const _proposalStatus = {
  'requestId': _id,
  'status': {
    'enum': [
      'pending',
      'failed',
      'applied',
      'expired',
      'rejected',
      'stale_revision',
    ],
  },
};
const _proposalDetails = {
  'appliedRevision': _integer,
  'code': _string,
  'message': _string,
};

final liveTools = {
  for (final tool in [
    Tool(
      'editor_status',
      'Request pairing and check editor confirmation. Once connected, read documentId, sessionId, revision and now (Unix milliseconds).',
      live: true,
      result: {
        'status': {'const': 'connected'},
        'now': _integer,
      },
    ),
    Tool(
      'propose_actions',
      'Submit one batch for user review in the editor. Submit refresh_line_view, mark_cable and set_cable_cores individually. Only the user can apply it. Use a unique requestId, issuedAt from editor_status.now (valid for two minutes), the current revision, sheet and an explicit selection. Retry unchanged with the same ID or use proposal_status.',
      live: true,
      result: _proposalStatus,
      optionalResult: _proposalDetails,
      required: {
        ..._requestFields,
        'issuedAt': _revision,
        'baseRevision': _revision,
        'sheetId': _lookupId,
        'selectedDeviceIds': _selected,
        'actions': InputField({
          ..._actions.schema,
          'items': {
            'oneOf': [
              for (final entry in AssistantActions.schemas.entries)
                if (!AssistantActions.editorOnly.contains(entry.key))
                  entry.value,
            ],
          },
        }, _actions.decode),
      },
    ),
    Tool(
      'proposal_status',
      'Check the outcome of an earlier proposal in this document and session.',
      live: true,
      result: _proposalStatus,
      optionalResult: _proposalDetails,
      required: _requestFields,
    ),
  ])
    tool.name: tool,
};
