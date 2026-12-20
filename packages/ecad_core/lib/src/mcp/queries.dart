// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import '../assistant_actions.dart';
import '../engine.dart';
import '../model.dart';
import '../resolver.dart';
import '../routing.dart';
import '../sheet_routing.dart';
import '../validation.dart';
import 'schemas.dart';

class ProjectQueries {
  ProjectQueries(this.project);

  final EcadProject project;
  late final identity = {
    'documentId': project.id,
    'sessionId': newId('session'),
    'revision': project.revision,
  };

  // A structurally invalid file must still be inspectable with validate.
  late final resolver = ProjectResolver(ProjectEngine(project).project);
  late final diagnostics = validateProject(project);

  Json call(Tool tool, Object? arguments) {
    final args = tool.arguments(arguments);
    if (args.containsKey('baseRevision')) {
      requireRevision(project, jsonInteger(args, 'baseRevision'));
    }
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

    final offset = jsonInteger(args, 'offset', fallback: 0);
    final limit = jsonInteger(
      args,
      'limit',
      fallback: defaultLimit,
      max: maxLimit,
    );
    if (limit == 0) {
      throw const EcadException(
        'limit must be positive.',
        code: 'invalid_schema',
      );
    }
    final result = <String, Object?>{
      ...identity,
      'offset': offset,
      'limit': limit,
    };
    final sheet =
        args.containsKey('sheetId') || tool.name == 'get_sheet'
            ? resolver.requireSheet(jsonString(args, 'sheetId', max: 128))
            : null;
    final Iterable<Json> rows;
    switch (tool.name) {
      case 'list_sheets':
        rows = project.pages.map(
          (s) => {
            'id': s.id,
            'name': s.name,
            'number': s.number,
            'designation': fullPageDesignation(s),
            'type': s.type.name,
            'width': s.width,
            'height': s.height,
            'devices': s.devices.length,
            'continuations': s.continuations.length,
            'corners': s.corners.length,
            'manualWires': s.wires.length,
          },
        );
      case 'get_sheet':
        result['sheetId'] = sheet!.id;
        rows = _items(sheet);
      case 'list_ports':
        rows = _ports(sheet == null ? project.pages : [sheet]);
      case 'get_net':
        final endpoint =
            args.containsKey('endpoint')
                ? WireEndpoint.fromJson(args['endpoint'])
                : resolver.endpointByDesignation(
                  sheet?.id,
                  jsonString(args, 'designation', max: 4096),
                  forNet: true,
                );
        final index = ConnectivityIndex.build(resolver.project);
        final node = index.portNodes[endpoint];
        if (node == null ||
            (sheet != null &&
                !SheetRouting(sheet).ports.containsKey(endpoint))) {
          throw const EcadException(
            'Unknown or non-wiring endpoint.',
            code: 'invalid_port',
          );
        }
        rows = _ports(project.pages, net: index.net(node));
      case 'validate':
        result['valid'] =
            !diagnostics.any((d) => d.severity == DiagnosticSeverity.error);
        rows = diagnostics.map((d) => d.toJson());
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
        throw StateError('Unknown tool.');
    }
    final items = <Json>[];
    // MCP also sends an escaped text copy of the structured result.
    var remaining = 256 * 1024;
    for (final row in rows.skip(offset)) {
      if (items.length == limit ||
          (remaining -= utf8.encode(jsonEncode(row)).length) < 0) {
        if (items.isEmpty) {
          throw const EcadException(
            'Result item exceeds the size limit.',
            code: 'limit_exceeded',
          );
        }
        result['nextOffset'] = offset + items.length;
        break;
      }
      items.add(row);
    }
    return result..['items'] = items;
  }

  Iterable<Json> _items(Sheet sheet) sync* {
    for (final d in sheet.devices) {
      yield {
        'type': 'device',
        'id': d.id,
        'componentId': d.componentId,
        'functionId': d.functionId,
        'designation': resolver.fullDesignation(
          resolver.components[d.componentId]!,
        ),
        'kind': d.kind?.name ?? 'portBlock',
        'mode': d.mode.name,
        'position': d.position.toJson(),
        'rotation': d.rotation,
      };
    }
    for (final m in sheet.continuations) {
      yield {
        'type': 'continuation',
        ...m.toJson(),
        'label': resolver.links[m.linkId]!.label,
      };
    }
    for (final c in sheet.corners) {
      yield {'type': 'corner', ...c.toJson()};
    }
    final routing = SheetRouting(sheet);
    for (final w in resolver.wires(sheet)) {
      final route = routing.route(w);
      yield {
        'type': 'wire',
        ...w.toJson(),
        'automatic': w.isAutomatic,
        'route': [for (final p in route.points) p.toJson()],
        if (route.conflict case final conflict?) 'conflict': conflict.toJson(),
      };
    }
  }

  Iterable<Json> _ports(
    Iterable<Sheet> sheets, {
    Set<ElectricalNode>? net,
  }) sync* {
    for (final sheet in sheets) {
      Json port(
        WireEndpoint ref,
        WireTerminal geometry, {
        bool connectable = true,
      }) => {
        'sheetId': sheet.id,
        'endpoint': ref.toJson(),
        'position': geometry.point.toJson(),
        'direction': geometry.direction.toJson(),
        'connectable': connectable,
      };
      for (final device in sheet.devices) {
        final designation = resolver.fullDesignation(
          resolver.components[device.componentId]!,
        );
        for (final p in resolver.ports(device)) {
          if (net != null && (!p.connectable || !net.contains(p.node)))
            continue;
          yield {
            ...port(p.ref, p.geometry, connectable: p.connectable),
            'componentId': device.componentId,
            'terminalId': p.node.terminalId,
            'label': p.label,
            'designation': '$designation:${p.label}',
            'signal': p.signal,
          };
        }
      }
      final routing = SheetRouting(sheet);
      for (final marker in sheet.continuations) {
        if (net != null && !net.contains(ElectricalNode.link(marker.linkId)))
          continue;
        final ref = ContinuationRef(markerId: marker.id);
        yield {
          ...port(ref, routing.ports[ref]!),
          'linkId': marker.linkId,
          'designation': resolver.links[marker.linkId]!.label,
        };
      }
      for (final corner in sheet.corners) {
        if (net != null && !net.contains(ElectricalNode.corner(corner.id)))
          continue;
        for (final id in ConnectionCorner.portIds) {
          final ref = CornerRef(cornerId: corner.id, portId: id);
          yield port(ref, routing.ports[ref]!);
        }
      }
    }
  }
}
