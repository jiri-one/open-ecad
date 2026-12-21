// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:math';

import 'action_preview.dart';
import 'action_worker.dart';
import 'article_catalog.dart';
import 'assistant_actions.dart';
import 'autoconnect.dart';
import 'bom.dart';
import 'catalog.dart';
import 'cable_assignments.dart';
import 'harness.dart';
import 'cabinet_routing.dart';
import 'graphics.dart';
import 'device_numbering.dart';
import 'engine.dart';
import 'findings.dart';
import 'mcp/schemas.dart';
import 'model.dart';
import 'link_report.dart';
import 'potentials.dart';
import 'project_queries.dart';
import 'property_table.dart';
import 'resolver.dart';
import 'routing.dart';
import 'sheet_routing.dart';
import 'single_line.dart';
import 'symbol_replacement.dart';
import 'terminal_strips.dart';
import 'validation.dart';
import 'wire_numbering.dart';
import 'wire_properties.dart';

class ProjectReadTools {
  ProjectReadTools(this.project, {this.maxPageBytes, String? sessionId})
    : _sessionId = sessionId ?? newId('session');

  final String _sessionId;

  static const maxRequestBytes = 64 * 1024;
  static const _maxResultBytes = 256 * 1024;
  final int? maxPageBytes;
  final EcadProject project;
  late final Json identity = Map.unmodifiable({
    'documentId': project.id,
    'sessionId': _sessionId,
    'revision': project.revision,
  });

  // A structurally invalid file must still be inspectable with validate.
  late final _resolver = ProjectResolver(
    ProjectEngine(project, prepareIndex: false).project,
  );
  late final _queries = ProjectQueries(project);
  late final _linkReport = LinkReport(_resolver.project);
  late final _strips = TerminalStripIndex(_resolver.project);
  late final _assignments = CableAssignments(_resolver.project);
  late final _routing = CabinetRouting(project);
  late final _wireNumbering = _assignments.wires;
  SingleLineIndex? _lineViews;
  LineComparison? _comparison;
  late final _diagnostics = validateProject(project);
  late final _terminals = {
    for (final c in project.components)
      for (final t in c.electrical?.terminals ?? const <ComponentTerminal>[])
        t.id,
  };
  late final _corners = {
    for (final sheet in project.pages)
      for (final corner in sheet.corners) corner.id: corner,
  };

  void _checkIds(Map<String, Object> args) {
    void require(String id, bool exists, String code) {
      if (!exists) throw EcadException(Msg.missingId(id), code: code);
    }

    for (final MapEntry(key: field, value: id) in args.entries) {
      if (id is! String) continue;
      switch (field) {
        case 'componentId':
          require(
            id,
            _resolver.components.containsKey(id),
            'missing_component',
          );
        case 'articleId':
          require(id, _resolver.articles.containsKey(id), 'missing_article');
        case 'layoutId':
          require(id, _resolver.layouts.containsKey(id), 'missing_layout');
        case 'stripId':
          require(id, project.terminalStripById(id) != null, 'missing_strip');
        case 'rowKey':
          require(id, _queries.hasBomRow(id), 'missing_bom_row');
        case 'deviceId':
        case 'exceptDeviceId':
          require(id, _queries.deviceById(id) != null, 'missing_device');
        case 'terminalId':
        case 'exceptTerminalId':
          require(id, _terminals.contains(id), 'missing_terminal');
        case 'wireId':
          require(id, _queries.hasWire(id), 'missing_wire');
        case 'netId':
          require(id, _queries.hasNet(id), 'missing_net');
        case 'linkId':
          require(id, _resolver.links.containsKey(id), 'missing_link');
        case 'fromMarkerId':
          require(id, _queries.hasMarker(id), 'missing_marker');
      }
    }
    switch (args['endpoint']) {
      case TerminalRef(:final deviceId, :final portId):
        final device = _queries.deviceById(deviceId);
        require(deviceId, device != null, 'missing_device');
        require(
          portId,
          _resolver.port(device!, portId) != null,
          'missing_port',
        );
      case CornerRef(:final cornerId, :final portId):
        require(cornerId, _corners.containsKey(cornerId), 'missing_corner');
        require(
          portId,
          _corners[cornerId]!.direction(portId) != null,
          'missing_port',
        );
      case ContinuationRef(:final markerId):
        require(markerId, _queries.hasMarker(markerId), 'missing_marker');
    }
  }

  Json failure(String name, EcadException error) {
    final data = {
      ...identity,
      if (name == 'preview_actions') 'valid': false,
      'code': error.code,
      'message': error.message,
      if (name == 'get_net' && error is AmbiguousPort) ...{
        'candidates': [
          for (final ref in error.candidates) ref.toJson(),
          for (final owner in error.unplaced)
            {
              'designation': owner.designation,
              if (owner.stripId != null) 'stripId': owner.stripId,
              if (owner.componentId != null) 'componentId': owner.componentId,
            },
        ],
        if (error.wireCandidates.isNotEmpty)
          'wireCandidates': [
            for (final wire in error.wireCandidates) wire.toJson(),
          ],
      },
      if (name == 'preview_actions' && error is BlockTextConflict)
        'confirmation': {
          'kind': 'block_text',
          'instanceId': error.instanceId,
          'memberId': error.id,
          'template': error.template,
          'rendered': error.rendered,
          'edited': error.edited,
          'default': 'preserve',
          'choices': ['preserve', 'literal'],
        },
    };
    final limit = maxPageBytes ?? _maxResultBytes;
    bool oversized() => utf8.encode(jsonEncode(data)).length > limit;
    if (oversized()) {
      data.remove('candidates');
      data.remove('wireCandidates');
      if (name == 'preview_actions' && error is BlockTextConflict) {
        data['confirmation'] = {
          'kind': 'block_text',
          'instanceId': error.instanceId,
          'memberId': error.id,
        };
        if (oversized()) data.remove('confirmation');
      }
      if (oversized()) data['message'] = Msg.resultSizeLimit.render();
    }
    return data;
  }

  Json call(String name, [Object? arguments = const <String, Object>{}]) =>
      callSteps(name, arguments).last!;

  Iterable<Json?> callSteps(
    String name, [
    Object? arguments = const <String, Object>{},
  ]) sync* {
    final tool = tools[name];
    if (tool == null) {
      throw EcadException(Msg.unknownTool(name), code: 'unknown_tool');
    }
    if (name == 'preview_actions') {
      yield* previewSteps(arguments);
      return;
    }
    final args = _arguments(tool, arguments);
    final lines =
        name == 'list_line_differences' ||
        name == 'list_single_line' ||
        name == 'preview_line_view';
    final numberWires = name == 'preview_wire_numbering';
    final readProperties =
        name == 'get_sheet' ||
        name == 'list_net_wires' ||
        name == 'list_physical_connections';
    if (numberWires || readProperties || lines) {
      yield null;
      for (final _ in validateProjectStructure(project)) {
        yield null;
      }
    }
    final sheetId = args['sheetId'] as String?;
    final sheet = sheetId == null ? null : _resolver.requireSheet(sheetId);
    var needProperties = readProperties;
    if (name == 'get_sheet' ||
        name == 'list_terminal_strips' ||
        name == 'list_terminal_levels') {
      yield* _resolver.prepareAddresses().map((_) => null);
    }
    if (name == 'get_sheet') {
      final offset = args['offset'] as int;
      final end = offset + (args['limit'] as int);
      final firstWire =
          sheet!.devices.length +
          sheet.continuations.length +
          sheet.corners.length;
      if (end >= firstWire) {
        for (final _ in AutoConnect.prepare(sheet)) {
          yield null;
        }
      }
      if (end > firstWire) yield* _assignments.prepare().map((_) => null);
      needProperties =
          end > firstWire &&
          max(0, offset - firstWire) <
              sheet.wires.length + AutoConnect.automaticWires(sheet).length;
    }
    if (needProperties) {
      for (final _ in WirePropertyIndex(project).prepare(sheetId: sheetId)) {
        yield null;
      }
    }
    _checkIds(args);
    if (name == 'list_harnesses' || name == 'list_harness_topology') {
      if (args['harnessId'] case final String id
          when project.harnessById(id) == null)
        throw const EcadException(Msg.harnessMissing, code: 'missing_harness');
      if (project.harnesses.isNotEmpty) {
        for (final _ in HarnessIndex(project).prepare()) {
          yield null;
        }
      }
    }
    if (name == 'list_ducts' ||
        name == 'list_cabinet_routes' ||
        name == 'list_cabinet_issues') {
      for (final _ in _routing.prepare()) {
        yield null;
      }
    }
    if (name == 'list_report_rows') {
      final steps =
          sheet == null
              ? prepareWiringTable(project, args['kind']! as BomReportKind)
              : prepareReport(project, sheet);
      for (final _ in steps) {
        yield null;
      }
    }
    if (lines) {
      if (name == 'list_line_differences' && sheet != null) {
        if (_comparison?.sheet.id != sheet.id) {
          for (final comparison in LineComparison.prepare(project, sheet.id)) {
            if (comparison != null) _comparison = comparison;
            yield null;
          }
        }
        yield _result(tool, args, sheet);
        return;
      }
      if (_lineViews == null) {
        for (final step in SingleLineIndex.prepare(_resolver.project)) {
          if (step != null) _lineViews = step;
          yield null;
        }
      }
      if (name == 'preview_line_view') {
        for (final view in _lineViews!.previewSteps(sheet!.id)) {
          yield view == null
              ? null
              : _result(tool, args, sheet, lineView: view);
        }
        return;
      }
    }
    if (numberWires) {
      for (final plan in _wireNumbering.previewSteps(
        start: args['start'] as int?,
        step: args['step'] as int?,
        digits: args['digits'] as int?,
        prefix: args['prefix'] as String?,
        fixed: args['fixed'] as List<FixedWireNumber>?,
        reserved: args['reserved'] as List<String>?,
        scope: args['scope'] as WireNumberScope?,
        fields: args['fields'] as List<WireNumberField>?,
        separator: args['separator'] as String?,
        ranges: args['ranges'] as List<WireNumberRange>?,
      )) {
        yield plan == null
            ? null
            : _result(tool, args, sheet, wireNumbers: plan);
      }
      return;
    }
    yield _result(tool, args, sheet);
  }

  Json _storedNumber(String wireId) {
    if (project.wireNumbers == null) return const {};
    final record = _wireNumbering.bindingFor(wireId);
    if (record == null) return const {};
    return {
      'conductorId': record.id,
      'storedNumber': record.number,
      'storedFixed': record.fixed,
    };
  }

  Never _invalidPart() =>
      throw const EcadException(Msg.reportPartInvalid, code: 'invalid_schema');

  // An ID must survive a page boundary intact. Only cells can split.
  Json _reportPart(ReportRow row, int start, [int? budget]) {
    final ids = row.componentIds;
    final total = ids.length + row.cells.fold<int>(0, (n, c) => n + c.length);
    if (start >= total) _invalidPart();
    final selected = <String>[];
    final cells = List<String>.filled(row.cells.length, '');
    final result = <String, Object>{
      'sourceKey': row.sourceKey,
      if (row.kind != ReportRowKind.item) 'rowKind': row.kind.name,
      'componentIds': selected,
      'cells': cells,
      'partOffset': start,
      'nextPartOffset': total,
    };
    int size(Object value) => utf8.encode(jsonEncode(value)).length;
    var left = (budget ?? _maxResultBytes) - size(result);
    var cursor = start;
    while (cursor < ids.length) {
      final id = ids[cursor];
      left -= size(id) + (selected.isEmpty ? 0 : 1);
      if (left < 0) break;
      selected.add(id);
      cursor++;
    }
    var skip = max(0, start - ids.length);
    for (final (i, text) in row.cells.indexed) {
      if (left <= 0) break;
      if (skip >= text.length) {
        skip -= text.length;
        continue;
      }
      bool split(int index) =>
          index > 0 &&
          index < text.length &&
          (text.codeUnitAt(index) & 0xfc00) == 0xdc00;
      if (split(skip)) _invalidPart();
      final stop = min(text.length, skip + left);
      var lo = skip, hi = stop;
      while (lo < hi) {
        final mid = (lo + hi + 1) ~/ 2;
        final end = split(mid) ? mid + 1 : mid;
        if (size(text.substring(skip, end)) - 2 <= left) {
          lo = end;
        } else {
          hi = mid - 1;
        }
      }
      cells[i] = text.substring(skip, lo);
      cursor += lo - skip;
      if (lo < text.length) break;
      left -= size(cells[i]) - 2;
      skip = 0;
    }
    if (cursor == start) {
      throw const EcadException(Msg.resultSizeLimit, code: 'limit_exceeded');
    }
    if (cursor < total) {
      result['nextPartOffset'] = cursor;
    } else {
      result.remove('nextPartOffset');
    }
    return result;
  }

  Json _result(
    Tool tool,
    Map<String, Object> args,
    Sheet? sheet, {
    WireNumberPlan? wireNumbers,
    SingleLinePreview? lineView,
  }) {
    int sum(int Function(Sheet) count) =>
        project.pages.fold(0, (total, sheet) => total + count(sheet));
    if (tool.name == 'project_info') {
      return {
        ...identity,
        'name': project.name,
        'counts': {
          'sheets': project.pages.length,
          'components': project.components.length,
          'devices': sum((s) => s.devices.length),
          'continuations': sum((s) => s.continuations.length),
          'corners': sum((s) => s.corners.length),
          'manualWires': sum((s) => s.wires.length),
        },
      };
    }

    final offset = args['offset'] as int;
    final limit = args['limit'] as int;
    final result = <String, Object?>{
      ...identity,
      'offset': offset,
      'limit': limit,
    };
    final sheetId = sheet?.id;
    final window = QueryWindow(offset: offset, limit: limit);
    Json page<T>(
      QueryPage<T> source,
      Json Function(T) encode, {
      Json Function(Json row, int bytes)? fitFirst,
    }) {
      final items = <Json>[];
      // MCP also sends an escaped text copy of the structured result.
      var remaining = _maxResultBytes;
      final pageBytes =
          maxPageBytes ??
          (tool.name == 'list_report_rows' ? _maxResultBytes : null);
      if (pageBytes case final bytes?) {
        final envelope = jsonEncode({
          ...result,
          'items': const <Json>[],
          'nextOffset': offset + source.items.length,
        });
        remaining = min(remaining, bytes - utf8.encode(envelope).length);
      }
      var next = source.nextOffset;
      for (final item in source.items) {
        var row = encode(item);
        if (items.isNotEmpty && pageBytes != null) remaining--;
        var size = utf8.encode(jsonEncode(row)).length;
        if (items.isEmpty && size > remaining && fitFirst != null) {
          row = fitFirst(row, remaining);
          size = utf8.encode(jsonEncode(row)).length;
          if (source.items.length > 1) next = offset + 1;
          if (size <= remaining) {
            items.add(row);
            break;
          }
        }
        if ((remaining -= size) < 0) {
          if (items.isEmpty) {
            throw const EcadException(
              Msg.resultSizeLimit,
              code: 'limit_exceeded',
            );
          }
          next = offset + items.length;
          break;
        }
        items.add(row);
      }
      return {...result, 'items': items, if (next != null) 'nextOffset': next};
    }

    Json portPage(Iterable<_Port> source) {
      final ports = source.toList()..sort(_comparePorts);
      final potentials = PotentialIndex(project);
      return page(
        QueryPage.fromRows(project, window, ports),
        (p) => {
          ..._portJson(p),
          if (potentials.at(p.ref) case final value?)
            'potential': value.toJson(_resolver.addresses),
        },
      );
    }

    final componentId = args['componentId'] as String?;
    final terminalId = args['terminalId'] as String?;
    final netId = args['netId'] as String?;
    final represented = args['represented'] as bool?;
    final Iterable<Json> rows;
    switch (tool.name) {
      case 'list_sheets':
        rows = project.pages.map(
          (s) => {
            'id': s.id,
            'name': s.name,
            'number': s.number,
            if (s.harnessId != null) 'harnessId': s.harnessId,
            if (s.lineSourceId != null) 'lineSourceId': s.lineSourceId,
            'designation': fullPageDesignation(s),
            'type': s.type.name,
            'width': s.width,
            'height': s.height,
            'devices': s.devices.length,
            'continuations': s.continuations.length,
            'corners': s.corners.length,
            'manualWires': s.wires.length,
            if (s.mountingView case final v?) ...{
              'layoutId': v.layoutId,
              'projection': v.projection.name,
              'originMm': v.originMm.toJson(),
              'scaleDenominator': v.scaleDenominator,
              'showMeasures': v.showMeasures,
            },
          },
        );
      case 'get_sheet':
        result['sheetId'] = sheet!.id;
        return page(
          QueryPage.fromRows(project, window, _items(sheet)),
          (encode) => encode(),
        );
      case 'list_ports':
        return portPage(_ports(sheet == null ? project.pages : [sheet]));
      case 'get_net':
        final stripId = args['stripId'] as String?;
        final number = args['wireNumber'] as String?;
        final series = args['series'] as String?;
        if (series != null && number == null ||
            number != null && stripId != null) {
          throw const EcadException(
            Msg.invalidWireLookup,
            code: 'invalid_schema',
          );
        }
        final WireEndpoint endpoint;
        if (args['endpoint'] case final WireEndpoint ref) {
          endpoint = ref;
        } else {
          final match = _resolver.lookupNet(
            number ?? args['designation'] as String,
            sheetId: sheet?.id,
            stripId: stripId,
            series: series,
            numberOnly: number != null,
          );
          endpoint = match.endpoint;
          if (match.wire case final wire?) result['wireMatch'] = wire.toJson();
        }
        final index = ConnectivityIndex.build(_resolver.project);
        final node = index.portNodes[endpoint];
        if (node == null ||
            (stripId != null &&
                _resolver.components[node.componentId]?.terminal?.stripId !=
                    stripId) ||
            (sheet != null &&
                args['endpoint'] != null &&
                !SheetRouting(sheet).ports.containsKey(endpoint))) {
          rows = const [];
        } else {
          return portPage(_ports(project.pages, net: index.net(node)));
        }
      case 'list_findings':
        return page(
          _queries.findings(
            sheetId: sheetId,
            code: args['code'] as String?,
            severity: args['severity'] as DiagnosticSeverity?,
            window: window,
          ),
          (f) => _finding(f, _resolver),
        );
      case 'list_terminal_bridges':
        rows = _linkReport.bridges(stripId: args['stripId'] as String?);
      case 'list_connector_pins':
        rows = _linkReport.pins(componentId: componentId);
      case 'list_harnesses':
      case 'list_harness_topology':
        rows = HarnessIndex(project).read(
          topologyRows: tool.name == 'list_harness_topology',
          harnessId: args['harnessId'] as String?,
        );
      case 'list_terminal_strips':
        rows = _strips.layouts.map((s) => s.summary);
      case 'list_terminal_levels':
        final stripId = args['stripId'] as String?;
        rows =
            stripId == null
                ? _strips.layouts.expand((s) => s.rows)
                : _strips.layout(stripId).rows;
      case 'list_report_rows':
        final ReportTable table =
            sheet == null
                ? buildWiringTable(project, args['kind']! as BomReportKind)
                : buildReport(project, sheet);
        result.addAll(table.header);
        final start = args['partOffset'] as int;
        final source = QueryPage.fromRows(
          project,
          start == 0 ? window : QueryWindow(offset: offset, limit: 1),
          table.rows,
        );
        if (start > 0 && source.items.isEmpty) _invalidPart();
        return page(
          source,
          (row) => start == 0 ? row.toJson() : _reportPart(row, start),
          fitFirst: (_, bytes) => _reportPart(source.items.first, start, bytes),
        );
      case 'list_properties':
        rows = PropertyTable(_resolver)
            .shared(
              componentId!,
              deviceId: args['deviceId'] as String?,
              sheetId: sheetId,
            )
            .map((r) => r.sharedRow());
      case 'list_components':
        return page(
          _queries.components(
            componentId: componentId,
            designation: args['designation'] as String?,
            cable: args['cable'] as bool?,
            stripId: args['stripId'] as String?,
            terminalNumber: args['terminalNumber'] as String?,
            articleId: args['articleId'] as String?,
            rowKey: args['rowKey'] as String?,
            represented: represented,
            window: window,
          ),
          (r) => {
            'componentId': r.componentId,
            'designation': r.designation,
            if (r.stripId != null) 'stripId': r.stripId,
            if (_resolver.components[r.componentId]?.terminal
                case final t?) ...{
              'installedReserve': t.installedReserve,
              if (t.order case final order?) 'order': order,
            },
            if (r.terminalNumber != null) 'terminalNumber': r.terminalNumber,
            if (r.articleId != null) 'articleId': r.articleId,
            if (r.rowKey != null) 'rowKey': r.rowKey,
            if (r.auxiliaryOnly) 'auxiliaryOnly': true,
            'kind': r.kind.name,
            'usage': r.usage.name,
            'quantity': r.quantity.toJson(),
            'procurement': r.procurement.toJson(),
            if (r.glandHoles != 1) 'glandHoles': r.glandHoles,
            if (r.cable != null) 'cable': r.cable!.toJson(),
            'occurrences': r.occurrences,
            'mountingViews': r.mountingViews,
            if (r.placementId != null) 'placementId': r.placementId,
          },
        );
      case 'list_bom_items':
        return page(
          _queries.bomItems(represented: represented, window: window),
          (r) => {
            'rowKey': r.rowKey,
            if (r.articleId != null) 'articleId': r.articleId,
            'unit': r.unit.name,
            'knownBaseUnits': r.knownBaseUnits,
            'unknownQuantities': r.unknownQuantities,
            'purchaseKnownBaseUnits': r.purchaseKnownBaseUnits,
            'purchaseUnknownQuantities': r.purchaseUnknownQuantities,
            if (r.packsToPurchase != null) 'packsToPurchase': r.packsToPurchase,
            if (r.orderBaseUnits != null) 'orderBaseUnits': r.orderBaseUnits,
            if (r.surplusBaseUnits != null)
              'surplusBaseUnits': r.surplusBaseUnits,
            'components': r.components,
            'represented': r.represented,
          },
        );
      case 'list_articles':
        return page(
          _queries.articles(
            assigned: args['assigned'] as bool?,
            filter: ArticleFilter(
              text: args['query'] as String? ?? '',
              manufacturer: args['manufacturer'] as String?,
              partNumber: args['partNumber'] as String?,
              unit: args['unit'] as QuantityUnit?,
              incomplete: args['incomplete'] as bool?,
              duplicate: args['duplicate'] as bool?,
            ),
            window: window,
          ),
          (r) => {
            'articleId': r.articleId,
            if (r.rowKey != null) 'rowKey': r.rowKey,
            'components': r.components,
            'unit': r.unit.name,
            'incomplete': r.incomplete,
            'duplicate': r.duplicate,
            'attachments': r.attachments,
            if (r.massKg != null) 'massKg': r.massKg,
            if (_resolver.articles[r.articleId]?.ductAreaMm2
                case final area?) ...{
              'ductAreaMm2': area,
              'widthMm': _resolver.articles[r.articleId]!.dimensionsMm!.width,
              'depthMm': _resolver.articles[r.articleId]!.dimensionsMm!.depth,
            },
            if (_resolver.articles[r.articleId]?.cableDiameterMm
                case final diameter?)
              'cableDiameterMm': diameter,
            if (r.packBaseUnits != null) 'packBaseUnits': r.packBaseUnits,
            if (r.packsToPurchase != null) 'packsToPurchase': r.packsToPurchase,
          },
        );
      case 'list_bom_parts':
        return page(
          _queries.bomParts(window: window),
          (r) => {
            'articleId': r.article.id,
            'role': r.role.name,
            'knownPieces': r.knownPieces.toString(),
            'incomplete': r.incomplete,
          },
        );
      case 'list_article_parts':
        return page(
          _queries.articleParts(args['articleId'] as String, window: window),
          (r) => {
            'articleId': r.articleId,
            'role': r.role.name,
            'count': r.count,
          },
        );
      case 'list_functions':
        final start = args['terminalOffset'] as int? ?? 0;
        return page(
          _queries.functions(
            componentId!,
            represented: represented,
            window: start == 0 ? window : QueryWindow(offset: offset, limit: 1),
          ),
          (r) => {
            'componentId': r.componentId,
            'functionId': r.function.id,
            if (_resolver.components[r.componentId]?.terminal != null)
              'terminalLevel': r.function.level,
            'name': r.function.name,
            'terminalIds':
                start == 0
                    ? r.function.terminalIds
                    : r.function.terminalIds.skip(start).toList(),
            if (start != 0) 'terminalOffset': start,
            'wiringOccurrences': r.wiringOccurrences,
            'referenceOccurrences': r.referenceOccurrences,
          },
          fitFirst: (row, bytes) {
            final ids = row['terminalIds'] as List<String>;
            final part = <String>[];
            final slice = {
              ...row,
              'terminalIds': part,
              'terminalOffset': start,
              'nextTerminalOffset': start + ids.length,
            };
            var left = bytes - utf8.encode(jsonEncode(slice)).length;
            for (final id in ids) {
              left -=
                  utf8.encode(jsonEncode(id)).length + (part.isEmpty ? 0 : 1);
              if (left < 0) break;
              part.add(id);
            }
            if (part.isEmpty) return row;
            slice['nextTerminalOffset'] = start + part.length;
            return slice;
          },
        );
      case 'list_occurrences':
        return page(
          _queries.occurrences(
            componentId!,
            exceptDeviceId: args['exceptDeviceId'] as String?,
            window: window,
          ),
          _occurrence,
        );
      case 'list_cross_references':
        return page(
          _queries.crossReferences(args['deviceId'] as String, window: window),
          _occurrence,
        );
      case 'list_mounting_layouts':
        return page(
          _queries.mountingLayouts(window: window),
          (l) => {
            'layoutId': l.id,
            'name': l.name,
            'widthMm': l.widthMm,
            'heightMm': l.heightMm,
            'marginsMm': l.marginsMm.toJson(),
            'rails': l.rails.length,
            'placements': l.placements.length,
            'zones': l.keepoutsMm.length,
            'busbars': l.busbars.length,
            'ducts': l.ducts.length,
            'wiring': l.wiring.toJson(),
            'measures': l.measures.length,
            'openings': l.openings.length,
            'cabinetTotals': _queries.cabinetTotals(l.id).toJson(),
            if (l.floorOffsetMm != null) 'floorOffsetMm': l.floorOffsetMm,
            if (l.surfaceComponentId != null)
              'surfaceComponentId': l.surfaceComponentId,
            if (l.enclosureComponentId != null)
              'enclosureComponentId': l.enclosureComponentId,
            if (l.usableDepthMm != null) 'usableDepthMm': l.usableDepthMm,
          },
        );
      case 'list_drilling':
        return page(
          _queries.drilling(args['layoutId'] as String, window: window),
          (h) => {
            'id': h.id,
            'xMm': h.centerMm.x,
            'fromBottomMm': h.fromBottomMm,
            'widthMm': h.widthMm,
            'heightMm': h.heightMm,
            'round': h.round,
            if (h.opening.ownerId != null) 'ownerId': h.opening.ownerId,
            if (h.opening.clearanceMm != null)
              'clearanceMm': h.opening.clearanceMm,
          },
        );
      case 'list_ducts':
        final id = args['layoutId'] as String;
        return page(
          QueryPage.fromRows(
            project,
            window,
            _resolver.layouts[id]!.ducts.map((d) => _routing.fills[d.id]!),
          ),
          (fill) => fill.toJson(),
        );
      case 'list_cabinet_routes':
        final id = args['layoutId'] as String;
        return page(
          QueryPage.fromRows(project, window, _routing.forLayout(id)),
          (route) => route.toJson(),
        );
      case 'list_cabinet_issues':
        final id = args['layoutId'] as String;
        return page(
          QueryPage.fromRows(
            project,
            window,
            _routing.diagnostics.where((d) => d.layoutId == id),
          ),
          (d) => d.toJson(),
        );
      case 'list_busbars':
        return page(
          _queries.busbars(args['layoutId'] as String, window: window),
          (r) => {
            ...r.bar.toJson(),
            'stockStatus': r.stockStatus.name,
            if (r.requiredStockMm != null) 'requiredStockMm': r.requiredStockMm,
            if (r.stockMm != null) 'stockMm': r.stockMm,
          },
        );
      case 'list_mounting_dimensions':
        return page(
          _queries.measures(args['layoutId'] as String, window: window),
          (m) => {...m.toJson(), 'lengthMm': m.lengthMm},
        );
      case 'list_cabinet_items':
        return page(
          _queries.cabinetItems(args['layoutId'] as String, window: window),
          (item) => item.toJson(),
        );
      case 'list_mounting_zones':
        return page(
          _queries.mountingZones(args['layoutId'] as String, window: window),
          (r) => r.toJson(),
        );
      case 'list_din_rails':
        return page(
          _queries.dinRails(
            layoutId: args['layoutId'] as String?,
            window: window,
          ),
          (r) => {
            'layoutId': r.layoutId,
            'railId': r.rail.id,
            ...(r.rail.toJson()..remove('id')),
            'stockStatus': r.stockStatus.name,
            'freeMm': r.space.freeMm,
            'longestMm': r.space.longestMm,
            if (r.space.longest case final span?) 'longestStartMm': span.start,
            if (r.requiredStockMm != null) 'requiredStockMm': r.requiredStockMm,
            if (r.stockMm != null) 'stockMm': r.stockMm,
          },
        );
      case 'list_reference_rows':
        rows = _queries.referenceRows(args['deviceId'] as String);
      case 'list_mounting':
        return page(
          _queries.mounting(componentId!, window: window),
          (r) => {
            'componentId': r.componentId,
            'layoutId': r.layoutId,
            'designation': r.designation,
            if (r.dimensionsMm case final size?) 'dimensionsMm': size.toJson(),
            if (r.entry case final entry?) 'entry': entry.name,
            if (r.placementId != null) 'placementId': r.placementId,
            if (r.railId != null) 'railId': r.railId,
            if (r.requirements != null && !r.requirements!.isEmpty)
              'requirements': r.requirements!.toJson(),
            if (r.centerMm != null) 'centerMm': r.centerMm!.toJson(),
            if (r.rotation != null) 'rotation': r.rotation,
            if (r.sheetId != null) 'sheetId': r.sheetId,
          },
        );
      case 'list_terminals':
        return page(
          _queries.terminals(componentId!, window: window),
          _terminal,
        );
      case 'list_wiring_ports':
        return page(
          _queries.ports(componentId!, terminalId: terminalId, window: window),
          (r) => {
            'componentId': r.componentId,
            'terminalId': r.terminalId,
            'sheetId': r.sheetId,
            'endpoint': r.ref.toJson(),
            'label': r.label,
            'wired': r.wired,
          },
        );
      case 'list_net_terminals':
        return page(
          _queries.netTerminals(
            netId!,
            exceptTerminalId: args['exceptTerminalId'] as String?,
            window: window,
          ),
          _terminal,
        );
      case 'list_net_wires':
        return page(
          _queries.netWires(netId!, terminalId: terminalId, window: window),
          (r) => {
            'netId': r.netId,
            'sheetId': r.sheetId,
            'wireId': r.wireId,
            ..._storedNumber(r.wireId),
            if (r.potential case final p?)
              'potential': p.toJson(_resolver.addresses),
            ...r.properties.toJson(),
            'from': r.from.toJson(),
            'to': r.to.toJson(),
            'fromNode': _node(r.fromNode),
            'toNode': _node(r.toNode),
            'automatic': r.automatic,
          },
        );
      case 'list_physical_connections':
        return page(
          _queries.physicalConnections(
            terminalId: args['terminalId'] as String?,
            sheetId: sheetId,
            netId: netId,
            wireId: args['wireId'] as String?,
            window: window,
          ),
          (r) => {
            'netId': r.netId,
            'sheetId': r.sheetId,
            'firstWireId': r.firstWireId,
            'wireId': r.step.wire.id,
            ..._storedNumber(r.step.wire.id),
            ...r.properties.toJson(),
            if (r.potential case final p?)
              'potential': p.toJson(_resolver.addresses),
            'automatic': r.step.wire.isAutomatic,
            'reversed': r.step.reversed,
            'stepIndex': r.stepIndex,
            'stepCount': r.stepCount,
            'stepFrom': r.step.from.toJson(),
            'stepTo': r.step.to.toJson(),
            'closed': r.closed,
            if (!r.closed) ...{
              'from': r.from!.toJson(),
              'to': r.to!.toJson(),
              'fromNode': _node(r.fromNode!),
              'toNode': _node(r.toNode!),
            },
          },
        );
      case 'list_connection_targets':
        return page(
          _queries.connectionTargets(args['wireId'] as String, window: window),
          (r) => {
            'netId': r.netId,
            'sheetId': r.sheetId,
            'side': r.side.name,
            'endpoint': r.endpoint.toJson(),
            'node': _node(r.node),
            'reachingWireId': r.reachingWireId,
          },
        );
      case 'list_continuations':
        return page(
          _queries.continuations(
            linkId: args['linkId'] as String?,
            fromMarkerId: args['fromMarkerId'] as String?,
            window: window,
          ),
          (r) => {
            'linkId': r.linkId,
            'sheetId': r.sheetId,
            'markerId': r.markerId,
            'position': r.position.toJson(),
            'glyph': r.glyph.name,
            if (r.source case final s?) 'source': s.toJson(_resolver.addresses),
            'scope': r.scope,
            'mode': r.mode.name,
            'flow': r.flow.name,
            'wired': r.wired,
            if (r.netId != null) 'netId': r.netId,
          },
        );
      case 'preview_wire_numbering':
        final assignments = wireNumbers!.rowsFor(project);
        return page(
          QueryPage.fromRows(
            project,
            window,
            sheetId == null
                ? assignments
                : assignments.where(
                  (row) => row.target.sheets.any((s) => s.id == sheetId),
                ),
          ),
          (row) => {
            'sheetId': row.target.sheet.id,
            if (row.target.parts.length > 1) ...{
              'sheetIds': [for (final s in row.target.sheets) s.id],
              if (!row.target.path.closed) ...{
                'fromSheetId': row.target.parts.first.sheet.id,
                'toSheetId': row.target.parts.last.sheet.id,
              },
            },
            'firstWireId': row.target.firstWireId,
            'locked': row.target.locked,
            ..._storedNumber(row.target.firstWireId),
            'stepCount': row.target.path.steps.length,
            'closed': row.target.path.closed,
            'number': row.number,
            'fixed': row.fixed,
            'position': row.target.position.toJson(),
            if (row.target.address case final address?)
              'address': address.label,
            if (row.target.path.from case final from?) 'from': from.toJson(),
            if (row.target.path.to case final to?) 'to': to.toJson(),
          },
        );
      case 'list_single_line':
        result['wiringPriority'] = project.wiringPriority.name;
        result['hasWiringOverlap'] = _lineViews!.hasWiringOverlap;
        return page(
          QueryPage.fromRows(project, window, _lineViews!.rows),
          (r) => r.toJson(),
        );
      case 'list_line_differences':
        final comparison = sheet == null ? null : _comparison!;
        result['canRefresh'] = comparison?.canRefresh ?? false;
        result['refreshCount'] = comparison?.count ?? 0;
        final differences =
            comparison == null
                ? _lineViews!.differences
                : comparison.differences.followedBy(comparison.issues);
        return page(
          QueryPage.fromRows(project, window, differences),
          (r) => r.toJson(),
        );
      case 'preview_line_view':
        final view = lineView!;
        result['sheetType'] = view.sheet.type.name;
        result['symbols'] = view.sheet.devices.length;
        result['lines'] = view.sheet.graphics.length;
        return page(
          QueryPage.fromRows(project, window, view.issues),
          (r) => r.toJson(),
        );
      case 'preview_device_numbering':
        final numbering = DeviceNumbering(_resolver.project);
        final preview = numbering.preview(
          sheetId: sheetId,
          componentIds: args['componentIds'] as Set<String>?,
          convertProfile: args['convertProfile'] == true,
          aboveMaximum: args['aboveMaximum'] as bool?,
          start: args['start'] as int,
          step: args['step'] as int,
        );
        rows = numbering.selectable
            .where((row) => preview.changes.containsKey(row.device.componentId))
            .map(
              (row) => {
                'componentId': row.device.componentId,
                'deviceId': row.device.id,
                'sheetId': row.sheet.id,
                if (row.address case final address?) 'address': address.label,
                'before': row.reference.full,
                'after': preview.changes[row.device.componentId]!.full,
              },
            );
      case 'list_blocks':
        rows = project.latestBlocks.values.map(
          (d) => {
            'familyId': d.familyId,
            'variantId': d.variantId,
            'revisionId': d.revisionId,
            'name': d.name,
            'variant': d.variant,
            'parameters': d.parameters.map((p) => p.toJson()).toList(),
            'pins': d.pins.keys.toList(),
          },
        );
      case 'list_block_instances':
        final latest = project.latestBlocks;
        rows = (sheet == null ? project.pages : [sheet]).expand(
          (page) => page.blocks.map((b) {
            final d = project.blockRevision(b.revisionId);
            return {
              'instanceId': b.id,
              'revisionId': b.revisionId,
              'variantId': d.variantId,
              'sheetId': page.id,
              'outdated': latest[d.variantId] != d,
              'pins': [
                for (final e in b.interface(d).entries)
                  {
                    'key': e.key,
                    'deviceId': e.value.deviceId,
                    'portId': e.value.portId,
                  },
              ],
            };
          }),
        );
      case 'list_symbols':
      case 'list_symbol_replacements':
        final project = _resolver.project;
        final usage = SymbolCatalog.usage(project);
        final custom = <String, int>{};
        for (final page in project.pages) {
          for (final device in page.devices) {
            if (device.snapshot case final s?)
              custom.update(s.key, (v) => v + 1, ifAbsent: () => 1);
          }
        }
        int count(SymbolDefinition d) =>
            (d.snapshot == null ? usage[d.kind] : custom[d.key]) ?? 0;
        final ids = args['deviceIds'] as Set<String>?;
        final key = args['key'] as String?;
        final Iterable<SymbolDefinition> symbols;
        if (ids != null) {
          final missing = ids.difference(
            sheet!.devices.map((d) => d.id).toSet(),
          );
          if (missing.isNotEmpty) {
            throw EcadException(
              Msg.missingId(missing.first),
              code: 'missing_device',
            );
          }
          symbols = symbolReplacements(sheet, ids, project: project);
        } else if (key != null) {
          symbols = project.symbols.where((d) => d.key == key);
        } else {
          symbols = project.symbols;
        }
        rows = symbols
            .where((d) => args['usedOnly'] != true || count(d) > 0)
            .map(
              (d) => {
                'key': d.key,
                if (d.snapshot case final s?) ...{
                  'revision': s.revision,
                  'scale': s.scale,
                  if (s.library.isNotEmpty) 'library': s.library,
                },
                'kind': d.kind.name,
                'label': d.label,
                'category': d.category.name,
                'function': d.function.name,
                'ports': d.ports.length,
                'occurrences': count(d),
                if (d.poles case final n?) ...{
                  'poles': n,
                  'overcurrentPoles': d.overcurrentPoles,
                  'switchedNeutral': d.switchedNeutral,
                },
              },
            );
      case 'validate':
        result['valid'] =
            !_diagnostics.any((d) => d.severity == DiagnosticSeverity.error);
        rows = _diagnostics.map(
          (d) => d.toJson(
            result['valid'] == true && d.potential != null
                ? _resolver.addresses
                : null,
          ),
        );
      case 'describe_actions':
        result['maxActions'] = AssistantActions.maxActions;
        result['maxCommands'] = AssistantActions.maxCommands;
        rows = AssistantActions.schemas.entries.map(
          (entry) => {
            'op': entry.key,
            'standalone': AssistantActions.standalone.contains(entry.key),
            'schema': entry.value,
          },
        );
      default:
        throw EcadException(Msg.unknownTool(tool.name), code: 'unknown_tool');
    }
    return page(QueryPage.fromRows(project, window, rows), (row) => row);
  }

  Map<String, Object> _arguments(Tool tool, Object? arguments) {
    final args = tool.input.decode(arguments, Msg.schemaToolInput(tool.name));
    requireRevision(project, args['baseRevision'] as int?);
    return args;
  }

  Future<Json> previewInWorker(
    Object? arguments, {
    bool includeGraphics = true,
  }) => runActionWorker(
    project,
    (arguments, _sessionId, maxPageBytes),
    _preview,
    includeGraphics: includeGraphics,
  );

  static Json _preview(EcadProject project, (Object?, String, int?) input) =>
      ProjectReadTools(
        project,
        sessionId: input.$2,
        maxPageBytes: input.$3,
      ).previewSteps(input.$1).last!;

  Iterable<Json?> previewSteps(Object? arguments) sync* {
    final args = _arguments(tools['preview_actions']!, arguments);
    for (final step in ActionPreview.steps(
      project,
      args['actions'] as List<Map<String, Object>>,
      baseRevision: args['baseRevision'] as int,
      sheetId: args['sheetId'] as String?,
      selected: args['selectedDeviceIds'] as Set<String>? ?? const {},
    )) {
      yield step == null ? null : _previewResult(step);
    }
  }

  Json _previewResult(ActionPreview preview) {
    final created = <String>[];
    final affected = <Json>[], materials = <Json>[];
    final introduced = <Json>[], resolved = <Json>[];
    final result = {
      ...identity,
      'valid': true,
      'newRevision': preview.revision,
      'requiresConfirmation': preview.review != null,
      'wireNumberReview': [
        if (preview.review case final review?)
          for (final change in review.changes) change.toJson(),
      ],
      'sheetId': preview.sheetId,
      'createdIds': created,
      'affected': affected,
      'bomChanges': materials,
      'introduced': introduced,
      'resolved': resolved,
      'persisting': preview.delta.persisting.length,
    };
    // A second simulation allocates different IDs, so a partial page cannot be resumed.
    var remaining = min(_maxResultBytes, maxPageBytes ?? _maxResultBytes);
    void reserve(Object? value) {
      remaining -= utf8.encode(jsonEncode(value)).length;
      if (remaining < 0) {
        throw const EcadException(Msg.previewTooLarge, code: 'limit_exceeded');
      }
    }

    reserve(result);
    void append<T>(List<T> rows, T row) {
      if (rows.isNotEmpty) remaining--;
      reserve(row);
      rows.add(row);
    }

    for (final item in preview.affected) {
      if (item.change == 'created') append(created, item.id);
      append(affected, {
        'id': item.id,
        'type': item.type,
        'change': item.change,
        if (item.sheetId != null) 'sheetId': item.sheetId,
      });
    }
    late final after = ProjectResolver(preview.result);
    for (final change in preview.materials) {
      final row = change.row;
      append(materials, {
        'rowKey': row.rowKey,
        if (row.article case final article?) ...{
          'articleId': article.id,
          'name': article.name,
        },
        'unit': row.unit.name,
        'before': change.before,
        'after': change.after,
      });
    }
    for (final item in preview.delta.introduced) {
      append(introduced, _finding(item, after));
    }
    for (final item in preview.delta.resolved) {
      append(resolved, _finding(item, _resolver));
    }
    return result;
  }

  String _designation(Device device) => _resolver.fullDesignation(
    _resolver.components[device.componentId]!,
    functionId: device.functionId,
  );

  Iterable<Json Function()> _items(Sheet sheet) sync* {
    final devices = [for (final d in sheet.devices) (d, _designation(d))]
      ..sort((a, b) {
        final name = a.$2.compareTo(b.$2);
        return name != 0 ? name : a.$1.id.compareTo(b.$1.id);
      });
    for (final (d, designation) in devices) {
      yield () => {
        'type': 'device',
        'id': d.id,
        'componentId': d.componentId,
        'functionId': d.functionId,
        'designation': designation,
        'kind': d.kind?.name ?? 'portBlock',
        'mode': d.mode.name,
        'position': d.position.toJson(),
        'rotation': d.rotation,
        'mirrored': d.mirrored,
      };
    }
    String markerLabel(ContinuationMarker marker) =>
        _resolver.addresses.continuation(marker.linkId) ?? '';
    final markers = [...sheet.continuations]..sort((a, b) {
      final label = markerLabel(a).compareTo(markerLabel(b));
      return label != 0 ? label : a.id.compareTo(b.id);
    });
    for (final m in markers) {
      yield () => {
        'type': 'continuation',
        ...m.toJson(),
        'label': markerLabel(m),
        'scope': _resolver.links[m.linkId]!.scope,
        'mode': _resolver.links[m.linkId]!.mode.name,
      };
    }
    final corners = [...sheet.corners]..sort((a, b) => a.id.compareTo(b.id));
    for (final c in corners) {
      yield () => {'type': 'corner', ...c.toJson()};
    }
    final routing = SheetRouting(sheet);
    final potentials = project.analyses(sheet) ? PotentialIndex(project) : null;
    // Routing priority still comes from the original sheet.
    final wires =
        _resolver.wires(sheet).toList()..sort((a, b) => a.id.compareTo(b.id));
    for (final w in wires) {
      yield () {
        final route = routing.route(w);
        return {
          'type': 'wire',
          ...w.toJson(),
          if (_assignments.owner(w.id) case final owner?) ...{
            'cableId': owner.cable.id,
            'coreId': owner.core.id,
            'coreName': owner.core.name,
          },
          if (potentials?.ofWire(w) case final p?)
            'potential': p.toJson(_resolver.addresses),
          ...WirePropertyIndex(
            project,
          ).ofWire(w.id, sheetId: sheet.id).toJson(),
          'automatic': w.isAutomatic,
          'route': [for (final p in route.points) p.toJson()],
          if (route.conflict case final conflict?)
            'conflict': conflict.toJson(),
          if (route.unverified) 'unverified': true,
        };
      };
    }
    if (!project.analyses(sheet)) return;
    for (final g in sheet.graphics) {
      if (g.geometry?.shape != DrawingShape.line || g.lineEnds != null)
        continue;
      yield () => {
        'type': 'line',
        'id': g.id,
        'from': g.toSheet(g.geometry!.points.first).toJson(),
        'to': g.toSheet(g.geometry!.points.last).toJson(),
        if (g.cableId != null) 'cableId': g.cableId!,
      };
    }
  }

  Iterable<_Port> _ports(
    Iterable<Sheet> sheets, {
    Set<ElectricalNode>? net,
  }) sync* {
    for (final sheet in sheets) {
      if (net != null && !project.analyses(sheet)) continue;
      for (final device in sheet.devices) {
        for (final p in _resolver.ports(device)) {
          if (net != null && (!p.connectable || !net.contains(p.node)))
            continue;
          yield (
            sheetId: sheet.id,
            ref: p.ref,
            geometry: p.geometry,
            symbol: p,
            linkId: null,
            designation: p.address,
          );
        }
      }
      final routing = SheetRouting(sheet);
      for (final marker in sheet.continuations) {
        if (net != null && !net.contains(ElectricalNode.link(marker.linkId)))
          continue;
        final ref = ContinuationRef(markerId: marker.id);
        yield (
          sheetId: sheet.id,
          ref: ref,
          geometry: routing.ports[ref]!,
          symbol: null,
          linkId: marker.linkId,
          designation: _resolver.addresses.endpoint(ref),
        );
      }
      for (final corner in sheet.corners) {
        if (net != null && !net.contains(ElectricalNode.corner(corner.id)))
          continue;
        for (final id in corner.arms) {
          final ref = CornerRef(cornerId: corner.id, portId: id);
          yield (
            sheetId: sheet.id,
            ref: ref,
            geometry: routing.ports[ref]!,
            symbol: null,
            linkId: null,
            designation: _resolver.addresses.endpoint(ref),
          );
        }
      }
    }
  }
}

typedef _Port =
    ({
      String sheetId,
      WireEndpoint ref,
      WireTerminal geometry,
      ResolvedPort? symbol,
      String? linkId,
      String? designation,
    });

int _comparePorts(_Port a, _Port b) {
  if (a.ref is CornerRef && b.ref is! CornerRef) return 1;
  if (b.ref is CornerRef && a.ref is! CornerRef) return -1;
  final order = (a.designation ?? '').compareTo(b.designation ?? '');
  return order != 0 ? order : a.ref.orderKey.compareTo(b.ref.orderKey);
}

Json _portJson(_Port p) => {
  'sheetId': p.sheetId,
  'endpoint': p.ref.toJson(),
  'position': p.geometry.point.toJson(),
  'direction': p.geometry.direction.toJson(),
  'connectable': p.symbol?.connectable ?? true,
  if (p.designation != null) 'designation': p.designation,
  if (p.linkId != null) 'linkId': p.linkId,
  if (p.symbol case final symbol?) ...{
    'componentId': symbol.node.componentId,
    'terminalId': symbol.node.terminalId,
    'label': symbol.label,
    'signal': symbol.signal,
  },
};

Json _occurrence(SchematicOccurrence r) => {
  'sheetId': r.sheetId,
  'componentId': r.componentId,
  'deviceId': r.deviceId,
  'functionId': r.functionId,
  'position': r.position.toJson(),
  'mode': r.mode.name,
  'isMain': r.isMain,
  'isPreferred': r.isPreferred,
};

Json _terminal(TerminalConnection r) => {
  'componentId': r.componentId,
  'terminalId': r.terminalId,
  'designation': r.designation,
  if (r.netId != null) 'netId': r.netId,
};

Json _node(ElectricalNode n) => {
  if (n.componentId != null) 'componentId': n.componentId,
  if (n.terminalId != null) 'terminalId': n.terminalId,
  if (n.linkId != null) 'linkId': n.linkId,
  if (n.cornerId != null) 'cornerId': n.cornerId,
};

Json _end(FindingEndpoint e) => {
  'ref': e.ref.toJson(),
  if (e.node != null) 'node': _node(e.node!),
};

Json _finding(ProjectFinding f, ProjectResolver resolver) {
  final k = f.key;
  return {
    'key': {
      'code': k.code,
      if (k.sheetId != null) 'sheetId': k.sheetId,
      if (k.position != null) 'position': k.position!.toJson(),
      if (k.componentId != null) 'componentId': k.componentId,
      if (k.terminalId != null) 'terminalId': k.terminalId,
      if (k.deviceId != null) 'deviceId': k.deviceId,
      if (k.wireId != null) 'wireId': k.wireId,
      if (k.ends case final ends?) 'ends': [_end(ends.$1), _end(ends.$2)],
      if (k.markerId != null) 'markerId': k.markerId,
      if (k.linkId != null) 'linkId': k.linkId,
      if (k.articleId != null) 'articleId': k.articleId,
      if (k.graphicId != null) 'graphicId': k.graphicId,
      if (k.layoutId != null) 'layoutId': k.layoutId,
      if (k.relatedId != null) 'relatedId': k.relatedId,
    },
    'code': k.code,
    'severity': f.severity.name,
    'message': f.text.render(),
    if (f.potential case final p?) 'potential': p.toJson(resolver.addresses),
    if (f.sheetId != null) 'sheetId': f.sheetId,
    if (f.position != null) 'position': f.position!.toJson(),
    if (f.componentId != null) 'componentId': f.componentId,
    if (f.deviceId != null) 'deviceId': f.deviceId,
    if (f.wireId != null) 'wireId': f.wireId,
  };
}
