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
  final CoreText _description;
  String get description => _description.render();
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
      Msg.projectInfoHelp,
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
      Msg.listSheetsHelp,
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
          'harnessId': _id,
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
      Msg.getSheetHelp,
      required: {'sheetId': _lookupId},
      result: {'sheetId': _id},
      item: _sheetItem,
    ),
    Tool(
      'list_ports',
      Msg.listPortsHelp,
      optional: {'sheetId': _lookupId},
      item: _port,
    ),
    Tool(
      'get_net',
      Msg.getNetHelp,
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
      Msg.listFindingsHelp,
      optional: {
        'sheetId': _lookupId,
        'code': _lookupId,
        'severity': _severity,
      },
      item: _finding,
    ),
    Tool(
      'list_terminal_bridges',
      Msg.listTerminalBridgesHelp,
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
      Msg.listConnectorPinsHelp,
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
      'list_harnesses',
      Msg.listHarnessesHelp,
      item: _object(
        {
          'harnessId': _id,
          'name': _string,
          'branches': _integer,
          'assigned': _integer,
          'stale': _integer,
          'branchLengthMm': _integer,
          'wireLengthMm': _integer,
          'coreLengthMm': _integer,
        },
        {'cableLengthMm': _integer},
      ),
    ),
    Tool(
      'list_harness_topology',
      Msg.listHarnessTopologyHelp,
      optional: {'harnessId': _lookupId},
      item: _object(
        {
          'harnessId': _id,
          'type': {
            'enum': ['branch', 'wire', 'part'],
          },
        },
        {
          'branchId': _id,
          'ownerId': _id,
          'name': _string,
          'lengthMm': _integer,
          'useRoute': _bool,
          'manualLengthMm': _integer,
          'routeLengthMm': _number,
          'routeId': _string,
          'requiredMm': _integer,
          'pins': _integer,
          'wireId': _string,
          'stale': _bool,
          'minimumMm': _integer,
          'fromBranchId': _id,
          'toBranchId': _id,
          'from': _string,
          'to': _string,
          'cableId': _id,
          'coreId': _id,
          'core': _string,
          'kind': _enum(HarnessPartKind.values),
          'articleId': _id,
          'count': _integer,
        },
      ),
    ),
    Tool(
      'list_terminal_strips',
      Msg.listTerminalStripsHelp,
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
      Msg.listTerminalLevelsHelp,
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
      Msg.listReportRowsHelp,
      alternatives: ['kind', 'sheetId'],
      optional: {
        'partOffset': _offset,
        'sheetId': _lookupId,
        'kind': InputField(
          _enum(BomReportKind.wiringReports),
          (_, value) => BomReportKind.parseWiringReport(value),
        ),
      },
      result: {
        'kind': _enum(BomReportKind.values),
        'language': _string,
        'columns': {'type': 'array', 'items': _string},
      },
      optionalResult: {
        'diagramNote': _string,
        'totalDiagramLengthMm': _number,
        'sheetId': _id,
        'fields': {'type': 'array', 'items': _string},
        'availableFields': {'type': 'array', 'items': _string},
        'template': AssistantActions.reportTemplateSchema,
      },
      item: _object(
        {
          'sourceKey': _string,
          'componentIds': {'type': 'array', 'items': _id},
          'cells': {'type': 'array', 'items': _string},
        },
        {
          'rowKind': {
            'enum': ['group', 'subtotal', 'total'],
          },
          'partOffset': _integer,
          'nextPartOffset': _integer,
        },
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
      Msg.listComponentsHelp,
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
      Msg.listBomItemsHelp,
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
      Msg.listBomPartsHelp,
      item: _object({
        'articleId': _id,
        'role': _enum(ArticlePartRole.values),
        'knownPieces': _string,
        'incomplete': _bool,
      }),
    ),
    Tool(
      'list_articles',
      Msg.listArticlesHelp,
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
      Msg.listArticlePartsHelp,
      required: {'articleId': _lookupId},
      item: _object({
        'articleId': _id,
        'role': _enum(ArticlePartRole.values),
        'count': _integer,
      }),
    ),
    Tool(
      'list_functions',
      Msg.listFunctionsHelp,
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
      Msg.listOccurrencesHelp,
      required: {'componentId': _lookupId},
      optional: {'exceptDeviceId': _lookupId},
      item: _occurrence,
    ),
    Tool(
      'list_cross_references',
      Msg.listCrossReferencesHelp,
      required: {'deviceId': _lookupId},
      item: _occurrence,
    ),
    Tool(
      'list_reference_rows',
      Msg.listReferenceRowsHelp,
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
      Msg.listMountingLayoutsHelp,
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
      Msg.listMountingZonesHelp,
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
      Msg.listDrillingHelp,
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
      Msg.listDuctsHelp,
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
        'unknownCount': _integer,
        'percent': _number,
        'limitPercent': _number,
        'full': _bool,
      }),
    ),
    Tool(
      'list_cabinet_routes',
      Msg.listCabinetRoutesHelp,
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
      Msg.listCabinetIssuesHelp,
      required: {'layoutId': _lookupId},
      item: _diagnostic,
    ),
    Tool(
      'list_busbars',
      Msg.listBusbarsHelp,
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
      Msg.listMountingDimensionsHelp,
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
      Msg.listCabinetItemsHelp,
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
      Msg.listDinRailsHelp,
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
      Msg.listMountingHelp,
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
      Msg.listTerminalsHelp,
      required: {'componentId': _lookupId},
      item: _terminal,
    ),
    Tool(
      'list_wiring_ports',
      Msg.listWiringPortsHelp,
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
      Msg.listNetTerminalsHelp,
      required: {'netId': _lookupId},
      optional: {'exceptTerminalId': _lookupId},
      item: _terminal,
    ),
    Tool(
      'list_net_wires',
      Msg.listNetWiresHelp,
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
      Msg.listPhysicalConnectionsHelp,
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
      Msg.listConnectionTargetsHelp,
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
      Msg.listContinuationsHelp,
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
      Msg.previewWireNumberingHelp,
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
      Msg.listSingleLineHelp,
      result: {
        'wiringPriority': _enum(WiringPriority.values),
        'hasWiringOverlap': _bool,
      },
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
      Msg.listLineDifferencesHelp,
      optional: {'sheetId': _lookupId},
      result: {'canRefresh': _bool, 'refreshCount': _integer},
      item: _lineIssue,
    ),
    Tool(
      'preview_line_view',
      Msg.previewLineViewHelp,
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
      Msg.previewDeviceNumberingHelp,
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
      Msg.listBlocksHelp,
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
      Msg.listBlockInstancesHelp,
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
      Msg.listSymbolsHelp,
      optional: {'key': _lookupId, 'usedOnly': _flag},
      item: _symbol,
    ),
    Tool(
      'list_symbol_replacements',
      Msg.listSymbolReplacementsHelp,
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
      Msg.validateHelp,
      result: {'valid': _bool},
      item: _diagnostic,
    ),
    Tool(
      'describe_actions',
      Msg.describeActionsHelp,
      result: {'maxActions': _integer, 'maxCommands': _integer},
      item: _object({
        'op': _string,
        'standalone': _bool,
        'schema': {'type': 'object'},
      }),
    ),
    Tool(
      'preview_actions',
      Msg.previewActionsHelp,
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
      Msg.editorStatusHelp,
      live: true,
      result: {
        'status': {'const': 'connected'},
        'now': _integer,
      },
    ),
    Tool(
      'propose_actions',
      Msg.proposeActionsHelp,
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
      Msg.proposalStatusHelp,
      live: true,
      result: _proposalStatus,
      optionalResult: _proposalDetails,
      required: _requestFields,
    ),
  ])
    tool.name: tool,
};
