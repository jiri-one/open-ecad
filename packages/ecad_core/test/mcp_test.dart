// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'address_scene.dart';
import 'cabinet_fixture.dart';
import 'mechanics_fixture.dart';
import 'cable_fixture.dart';
import 'block_command_fixture.dart';
import 'cli_support.dart';
import 'mcp_outputs.dart';
import 'numbered_scene.dart';
import 'contact_image_fixture.dart' as contacts;
import 'obstacle_routing_test.dart' show barrier, horizontal, row;
import 'potential_scene.dart';
import 'single_line_fixture.dart';
import 'support.dart';
import 'wire_property_scene.dart';

typedef Json = Map<String, dynamic>;

const _client = {'name': 'test', 'version': '1'};
const _meta = {
  'io.modelcontextprotocol/protocolVersion': '2026-07-28',
  'io.modelcontextprotocol/clientCapabilities': <String, Object>{},
  'io.modelcontextprotocol/clientInfo': _client,
};

const _component = {'componentId': 'component_relay'};
const _net = {'netId': 'link_signal'};
const _reads = <String, Json>{
  'list_findings': {},
  'list_terminal_bridges': {},
  'list_connector_pins': {},
  'list_harnesses': {},
  'list_harness_topology': {},
  'list_terminal_strips': {},
  'list_terminal_levels': {},
  'list_report_rows': {'kind': 'wiring'},
  'list_properties': _component,
  'list_components': {},
  'list_bom_items': {},
  'list_bom_parts': {},
  'list_articles': {},
  'list_article_parts': {'articleId': 'article_relay'},
  'list_functions': _component,
  'list_occurrences': _component,
  'list_cross_references': {'deviceId': 'dev_coil'},
  'list_reference_rows': {'deviceId': 'dev_coil'},
  'list_mounting_layouts': {},
  'list_mounting_zones': {'layoutId': 'layout_demo'},
  'list_drilling': {'layoutId': 'layout_demo'},
  'list_ducts': {'layoutId': 'layout_demo'},
  'list_cabinet_routes': {'layoutId': 'layout_demo'},
  'list_cabinet_issues': {'layoutId': 'layout_demo'},
  'list_busbars': {'layoutId': 'layout_demo'},
  'list_mounting_dimensions': {'layoutId': 'layout_demo'},
  'list_cabinet_items': {'layoutId': 'layout_demo'},
  'list_din_rails': {},
  'list_mounting': _component,
  'list_terminals': _component,
  'list_wiring_ports': _component,
  'list_net_terminals': _net,
  'list_net_wires': _net,
  'list_physical_connections': {},
  'list_connection_targets': {'wireId': 'wire_coil'},
  'list_continuations': {},
  'preview_wire_numbering': {},
};

class _Client {
  _Client(this.process, this.revision)
    : lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
      errors = process.stderr.transform(utf8.decoder).join();

  final Process process;
  final int revision;
  final StreamIterator<String> lines;
  final Future<String> errors;
  int sequence = 0;
  bool modern = true;
  String? session;
  McpOutputs? outputs;

  Future<Json> receive() async {
    expect(await lines.moveNext().timeout(const Duration(seconds: 15)), isTrue);
    expect(utf8.encode(lines.current).length, lessThan(1024 * 1024));
    final response = jsonDecode(lines.current) as Json;
    expect(response['jsonrpc'], '2.0');
    return response;
  }

  Future<Json> send(String method, [Json params = const {}, int? error]) async {
    final id = 'request-${++sequence}';
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        if (modern || params.isNotEmpty)
          'params': {if (modern) '_meta': _meta, ...params},
      }),
    );
    final response = await receive();
    expect(response['id'], id);
    if (error != null) {
      expect(response['error']['code'], error);
      return response['error'] as Json;
    }
    expect(response, isNot(contains('error')), reason: response.toString());
    final result = response['result'] as Json;
    if (modern) {
      expect(result['resultType'], 'complete');
      expect(
        result['_meta']['io.modelcontextprotocol/serverInfo']['name'],
        'open-ecad',
      );
    }
    return result;
  }

  Future<Json> call(String name, [Json args = const {}, String? error]) async {
    final result = await send('tools/call', {'name': name, 'arguments': args});
    expect(result['isError'], error != null, reason: result.toString());
    final data = result['structuredContent'] as Json;
    outputs ??= McpOutputs((await send('tools/list'))['tools'] as List);
    outputs!.check(name, data);
    expect(jsonDecode(result['content'][0]['text'] as String), data);
    expect(data['code'], error);
    expect(data['revision'], revision);
    expect(data['documentId'], 'project_demo');
    session ??= data['sessionId'] as String;
    expect(data['sessionId'], session);
    return data;
  }

  Future<List<Json>> pages(String name, [Json args = const {}]) async {
    final rows = <Json>[];
    while (true) {
      final result = await call(name, {
        ...args,
        'offset': rows.length,
        'limit': 2,
      });
      expect(result['offset'], rows.length);
      expect(result['limit'], 2);
      final page = (result['items'] as List<Object?>).cast<Json>();
      expect(page.length, lessThanOrEqualTo(2));
      rows.addAll(page);
      if (!result.containsKey('nextOffset')) return rows;
      expect(page, isNotEmpty);
      expect(result['nextOffset'], rows.length);
    }
  }

  Future<void> close() async {
    await process.stdin.close();
    expect(await lines.moveNext(), isFalse);
    expect(await process.exitCode, 0);
    expect(await errors, isEmpty);
  }
}

void main() {
  final cli = CompiledCli();
  setUpAll(cli.compile);
  tearDownAll(cli.dispose);

  late Directory directory;
  late EcadProject project;
  late File file;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('ecad_mcp_');
    final demo = DemoProject.create();
    project = demo.copyWith(
      revision: 7,
      pages: [
        demo.pages.first.copyWith(
          corners: const [
            ConnectionCorner(id: 'bend', position: Vec2(700, 300)),
          ],
        ),
        ...demo.pages.skip(1),
      ],
    );
    file = await File(
      '${directory.path}/input.oecad',
    ).writeAsString(jsonEncode(project));
  });
  tearDown(() => directory.delete(recursive: true));

  Future<_Client> start({
    String? language = 'en',
    int revision = 7,
    File? input,
  }) async {
    final process = await cli.start(
      [
        'mcp',
        (input ?? file).path,
        if (language != null) ...['--lang', language],
      ],
      environment: {'LC_ALL': 'cs_CZ.UTF-8'},
    );
    addTearDown(() async {
      if (process.kill()) await process.exitCode;
    });
    return _Client(process, revision);
  }

  test('MCP cannot approve the printed part and signal', () async {
    final source = placedCommandBlocks(printed: true).copyWith(revision: 7);
    final page = source.pages.last;
    final before = jsonEncode(source);
    await file.writeAsString(before);
    final client = await start();
    for (final values in [
      {'PART': 'partB'},
      {'SIGNAL': 'AfterSignal'},
    ]) {
      final result = await client.call('preview_actions', {
        'sheetId': page.id,
        'baseRevision': source.revision,
        'actions': [
          {
            'op': 'update_block',
            'instanceId': page.blocks.first.id,
            'values': values,
          },
        ],
      }, 'block_editor_required');
      expect(result['valid'], isFalse);
      expect(await file.readAsString(), before);
    }
    await client.close();
  });

  test(
    'each advertised tool returns data matching its output schema',
    () async {
      final client = await start();
      final listed = await client.send('tools/list');
      final schemas = client.outputs = McpOutputs(listed['tools'] as List);
      const sheet = {'sheetId': 'sheet_control'};
      const examples = <String, Json>{
        ..._reads,
        'list_blocks': {},
        'list_block_instances': {},
        'project_info': {},
        'list_sheets': {},
        'get_sheet': sheet,
        'list_ports': {},
        'get_net': {'designation': 'K1:a1'},
        'list_single_line': {},
        'list_line_differences': {},
        'preview_line_view': sheet,
        'preview_device_numbering': {},
        'list_symbols': {},
        'list_symbol_replacements': {
          ...sheet,
          'deviceIds': ['dev_coil'],
        },
        'validate': {},
        'describe_actions': {},
        'preview_actions': {
          'baseRevision': 7,
          'actions': [
            {'op': 'insert_device', 'kind': 'fuse'},
          ],
        },
      };
      expect(schemas.names, unorderedEquals(examples.keys));
      for (final entry in examples.entries) {
        await client.call(
          entry.key,
          entry.value,
          entry.key == 'preview_line_view' ? 'no_projection' : null,
        );
        await client.call(entry.key, {
          ...entry.value,
          'badField': 0,
        }, 'invalid_schema');
      }
      await client.close();
    },
  );

  test(
    'a potential wider than an MCP page preserves all contacts and component IDs',
    () async {
      String owner(int i, int j) => 'part_${'x' * 70}_${i}_$j';
      final source = syntheticProject(
        id: 'project_demo',
        name: 'Network',
        pages: [
          for (var i = 0; i < 300; i++)
            Sheet(
              id: 'diagram$i',
              number: '$i',
              name: 'Diagram',
              devices: [
                for (var j = 0; j < 12; j++)
                  block(owner(i, j), Vec2(100 + j * 70.0, 300), PortSide.top),
              ],
              continuations: [
                ContinuationMarker(
                  id: 'm$i',
                  linkId: 'common',
                  glyph: ContinuationGlyph.potential,
                  position: const Vec2(100, 100),
                ),
              ],
              wires: [
                for (var j = 0; j < 12; j++)
                  Wire(
                    id: 'w${i}_$j',
                    from: ContinuationRef(markerId: 'm$i'),
                    to: TerminalRef(deviceId: owner(i, j), portId: 'port'),
                  ),
              ],
            ),
        ],
      );
      final p = source.copyWith(
        revision: 7,
        continuationLinks: const [
          ContinuationLink(id: 'common', label: '24 V'),
        ],
        components: [
          for (final c in source.components)
            c.copyWith(
              designation: '-${'Ž' * 38}${c.id.substring(c.id.length - 8)}',
            ),
        ],
      );
      final row = buildWiringTable(p, BomReportKind.potentials).rows.single;
      expect(
        utf8.encode(jsonEncode(row.toJson())).length,
        greaterThan(256 * 1024),
      );
      await file.writeAsString(jsonEncode(p));
      final client = await start();
      final ids = <String>[];
      final cells = List<String>.filled(row.cells.length, '');
      int? cursor = 0;
      var parts = 0;
      do {
        final data = await client.call('list_report_rows', {
          'kind': 'potentials',
          'limit': 1,
          'partOffset': cursor,
        });
        expect(
          utf8.encode(jsonEncode(data)).length,
          lessThanOrEqualTo(256 * 1024),
        );
        final part = (data['items'] as List).single as Json;
        expect(part['sourceKey'], row.sourceKey);
        expect(part['partOffset'], cursor);
        ids.addAll((part['componentIds'] as List).cast<String>());
        for (var i = 0; i < cells.length; i++) {
          cells[i] += part['cells'][i] as String;
        }
        cursor = part['nextPartOffset'] as int?;
        parts++;
      } while (cursor != null);
      expect(parts, greaterThanOrEqualTo(3));
      await client.call('list_report_rows', {
        'kind': 'potentials',
        'partOffset': 10000000,
      }, 'invalid_schema');
      expect(ids, row.componentIds);
      expect(cells, row.cells);
      await client.close();
    },
  );

  test('net choices include the strip of an unplaced tier', () async {
    final p = unplacedTier('en').copyWith(id: project.id, revision: 7);
    await file.writeAsString(jsonEncode(p));
    final client = await start();
    final result = await client.call('get_net', {
      'designation': '1',
    }, 'ambiguous_port');
    final resolver = ProjectResolver(p);
    expect(
      result['candidates'],
      unorderedEquals([
        for (final port in resolver.ports(p.pages.single.devices.single))
          port.ref.toJson(),
        {
          'componentId': p.components.last.id,
          'stripId': p.terminalStrips.last.id,
          'designation': resolver.fullDesignation(p.components.last),
        },
      ]),
    );
    await client.close();
  });

  test('CSV cells and relative labels select their owners over stdio', () async {
    final base = printedForms('en');
    final p = base.copyWith(
      id: project.id,
      revision: 7,
      components: [
        ...base.components.take(2),
        base.components[2].copyWith(designation: '-X\u00a01'),
        ...base.components.skip(3),
      ],
    );
    await file.writeAsString(jsonEncode(p));
    final client = await start();
    final resolver = ProjectResolver(p);
    final registry = resolver.addresses;
    final owner = <String, WireEndpoint>{};
    final stripByTier = <String, String>{};
    final candidates = <WireEndpoint>{};
    for (final sheet in p.pages) {
      final wire = sheet.wires.single;
      final device = sheet.devices.single;
      final component = resolver.components[device.componentId]!;
      final name = registry.endpoint(wire.from)!;
      owner[name] = wire.from;
      if (name == '1') candidates.add(wire.from);
      for (final port in resolver.ports(device)) {
        owner[port.address] = port.ref;
        if (component.terminal != null) candidates.add(port.ref);
      }
      if (component.terminal == null) {
        owner[resolver.fullDesignation(component)] = wire.to;
      }
      if (component.terminal case final assignment?) {
        final strip = p.terminalStripById(assignment.stripId)!;
        final tier = component.electrical!.terminals.single;
        owner[registry.stripLabel(strip)] = wire.to;
        owner[registry.terminal(tier.id)] = wire.to;
        stripByTier[tier.id] = strip.id;
      }
    }
    final ambiguous = await client.call('get_net', {
      'designation': '1',
    }, 'ambiguous_port');
    expect(
      (ambiguous['candidates'] as List).map(WireEndpoint.fromJson),
      unorderedEquals(candidates),
    );
    final checked = <String>{};
    for (final kind in [
      BomReportKind.labels,
      BomReportKind.potentials,
      BomReportKind.terminals,
      BomReportKind.wiring,
      BomReportKind.connectionPoints,
    ]) {
      final result = await cli.run(['report', file.path, kind.name, '--csv']);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final parsed = await Process.run(
        Platform.isWindows ? 'python' : 'python3',
        [
          '-I',
          '-c',
          'import csv, io, json, sys\nprint(json.dumps(list(csv.reader(io.StringIO(sys.argv[1])))))',
          result.stdout as String,
        ],
      );
      expect(parsed.exitCode, 0, reason: parsed.stderr.toString());
      final csv =
          (jsonDecode(parsed.stdout as String) as List).skip(1).toList();
      final rows = buildWiringTable(p, kind).rows;
      expect(csv, hasLength(rows.length));
      for (final (i, row) in rows.indexed) {
        expect(csv[i], row.cells.map(csvCellText).toList());
        if (row.sourceKey.startsWith('label:terminal:')) {
          final tier = row.sourceKey.split(':').last;
          expect(csv[i][1], '1');
          final found = await client.pages('get_net', {
            'designation': csv[i][1],
            'stripId': stripByTier[tier],
          });
          expect(
            found,
            await client.pages('get_net', {
              'endpoint': owner[row.cells[2]]!.toJson(),
            }),
          );
        }
        final columns = switch (kind) {
          BomReportKind.labels
              when row.sourceKey.startsWith('label:terminal:') =>
            [2],
          BomReportKind.labels
              when row.sourceKey.startsWith('label:strip:') ||
                  row.sourceKey.startsWith('label:device:') =>
            [1],
          BomReportKind.labels
              when row.sourceKey.startsWith('label:wireEnd:') =>
            [1, 2],
          BomReportKind.potentials => [0],
          BomReportKind.wiring => [0, 1],
          BomReportKind.terminals => [0, 5],
          BomReportKind.connectionPoints => [0, 3],
          _ => const <int>[],
        };
        for (final j in columns) {
          final label = row.cells[j];
          if (label.isEmpty || !checked.add(label)) continue;
          final ref = owner[label]!;
          final value = csv[i][j] as String;
          final named = await client.pages('get_net', {
            'designation': value,
            if (value == '1') 'sheetId': 'page3',
          });
          expect(
            named,
            await client.pages('get_net', {'endpoint': ref.toJson()}),
            reason: value,
          );
        }
      }
    }
    expect(checked, unorderedEquals(owner.keys));
    await client.close();
  });

  test(
    'a short name on another sheet permits local lookup by port ID',
    () async {
      final p = shortShadow('en').copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(p));
      final client = await start();
      final found = await client.pages('get_net', {
        'designation': '-XA:1',
        'sheetId': 'second',
      });
      expect(found, await client.pages('get_net', {'designation': '=B-XA:2'}));
      await client.close();
    },
  );

  test('preview actions use the resulting source names over stdio', () async {
    final p = previewConflict(
      'en',
      '24  V',
    ).copyWith(id: project.id, revision: 7);
    await file.writeAsString(jsonEncode(p));
    final client = await start();
    const actions = [
      {
        'op': 'insert_device',
        'kind': 'pot',
        'designation': '24 V',
        'x': 680,
        'y': 220,
      },
      {'op': 'connect', 'from': '-XA:1', 'to': '-XB:1'},
    ];
    final preview = await client.call('preview_actions', {
      'baseRevision': 7,
      'sheetId': 'first',
      'actions': actions,
    });
    final plan = ActionPlan.build(
      AssistantActions.decodeBatch(actions),
      project: p,
      sheetId: 'first',
    );
    final engine = ProjectEngine(p)..execute(plan.commands);
    await client.close();
    final after = engine.project;
    expect(preview['newRevision'], after.revision);
    await file.writeAsString(jsonEncode(after));
    final result = await start(revision: after.revision);
    final ids = <String>{};
    for (final item in preview['introduced'] as List) {
      final potential = item['potential'];
      if (potential == null || potential['conflict'] == null) continue;
      for (final key in ['source', 'conflict']) {
        final source = potential[key];
        final marker = source['markerId'] as String;
        final name = source['name'] as String;
        ids.add(marker);
        expect(item['message'], contains(name));
        expect(
          ProjectResolver(after).addresses.occurrences(name).single.ref.ownerId,
          marker,
        );
        final named = await result.pages('get_net', {'designation': name});
        expect(
          named,
          await result.pages('get_net', {
            'endpoint': ContinuationRef(markerId: marker).toJson(),
          }),
        );
      }
    }
    expect(ids, {'marker_first', 'marker_second'});
    await result.close();
  });

  test(
    'printed names from the CLI resolve to the same endpoints over stdio',
    () async {
      for (final language in ['cs', 'en']) {
        for (final scene in [
          ...visibleSources(language).values,
          blockReference(language),
          addressScene(AddressCase.suffix, language),
        ]) {
          final p = scene.copyWith(id: project.id, revision: 7);
          await file.writeAsString(jsonEncode(p));
          final client = await start(language: language);
          final resolver = ProjectResolver(p);
          for (final kind in [
            BomReportKind.potentials,
            BomReportKind.terminals,
            BomReportKind.wiring,
          ]) {
            final result = await cli.run(['report', file.path, kind.name]);
            expect(result.exitCode, 0, reason: result.stderr.toString());
            final rows =
                (jsonDecode(result.stdout as String) as Json)['rows'] as List;
            final table = buildWiringTable(p, kind);
            expect(rows, [for (final row in table.rows) row.toJson()]);
            final csv = await cli.run([
              'report',
              file.path,
              kind.name,
              '--csv',
            ]);
            expect(csv.stdout, reportCsv(table.columns, table.rows));
            for (final row in rows) {
              final cells = row['cells'] as List;
              for (final text
                  in cells
                      .take(kind == BomReportKind.wiring ? 2 : 1)
                      .cast<String>()) {
                final named = await client.pages('get_net', {
                  'designation': text,
                });
                expect(named, isNotEmpty);
                for (final hit in resolver.addresses.occurrences(text)) {
                  final byId = await client.pages('get_net', {
                    'endpoint': hit.ref.toJson(),
                  });
                  expect(named, byId, reason: text);
                }
              }
            }
          }
          await client.close();
        }
      }
    },
  );

  test(
    'the printed connector side selects the same net in the schematic and the report',
    () async {
      final p = addressScene(
        AddressCase.block,
        'en',
      ).copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(p));
      final client = await start();
      final rows = await client.pages('list_report_rows', {
        'kind': 'connectionPoints',
      });
      final cells = rows
          .map((r) => r['cells'] as List)
          .singleWhere((r) => r[2] == '24 V');
      expect(cells.first, '-XP:1.1');
      const ref = TerminalRef(deviceId: 'first', portId: 'in');
      final byName = await client.pages('get_net', {
        'designation': cells.first,
      });
      expect(byName, await client.pages('get_net', {'endpoint': ref.toJson()}));
      expect(
        byName.map((p) => p['designation']),
        containsAll(['-XP:1.1', '24 V']),
      );
      expect(byName.map((p) => p['designation']), isNot(contains('5 V')));
      await client.close();
    },
  );

  test(
    'saved report rows, CLI and template previews share a sheet snapshot',
    () async {
      const id = 'sheet_components';
      final template = ReportTemplate(
        columns: const [
          ReportColumn(ReportField.quantity, header: 'Q'),
          ReportColumn(ReportField.device),
        ],
        groupBy: ReportField.unit,
        totals: true,
      );
      final snapshot = project.copyWith(
        pages: [
          for (final s in project.pages)
            s.id == id
                ? s.copyWith(report: s.report!.copyWith(template: template))
                : s,
        ],
      );
      final before = jsonEncode(snapshot);
      await file.writeAsString(before);
      final client = await start();
      final list = await client.send('tools/list');
      client.outputs = McpOutputs(list['tools'] as List);
      final data = buildReport(snapshot, snapshot.sheetById(id)!);
      const args = {'sheetId': id};
      final read = await client.call('list_report_rows', args);
      expect(read['template'], template.toJson());
      expect(read['fields'], ['quantity', 'device']);
      expect(read['availableFields'], contains('unit'));
      expect(await client.pages('list_report_rows', args), [
        for (final r in data.rows) r.toJson(),
      ]);
      await client.call('list_report_rows', {
        ...args,
        'kind': 'wiring',
      }, 'invalid_schema');
      await client.call('list_report_rows', {
        'sheetId': project.pages.first.id,
      }, 'invalid_report');
      await client.call('list_report_rows', {}, 'invalid_schema');
      final response = await client.call('preview_actions', {
        ...args,
        'baseRevision': 7,
        'actions': [
          {'op': 'set_report_template', 'template': <String, Object>{}},
        ],
      });
      expect(response['newRevision'], 8);
      expect(response['affected'], [
        {'type': 'report', 'id': id, 'sheetId': id, 'change': 'updated'},
      ]);
      expect(
        (await client.call('list_report_rows', args))['template'],
        template.toJson(),
      );
      final command = ['report', file.path, '--sheet', id];
      final json = await cli.run(command);
      expect(json.exitCode, 0, reason: json.stderr.toString());
      expect(jsonDecode(json.stdout as String), {
        'documentId': snapshot.id,
        'revision': 7,
        ...data.header,
        'rows': [for (final row in data.rows) row.toJson()],
      });
      final csv = await cli.run([...command, '--csv']);
      expect(csv.stdout, reportCsv(data.columns, data.rows));
      await client.close();
      expect(await file.readAsString(), before);
    },
  );

  test(
    'wiring reports page through the same cells as a standalone table',
    () async {
      final snapshot = project.copyWith(
        documentLanguage: 'cs',
        pages: [
          for (final sheet in project.pages)
            if (sheet.report == null) sheet,
        ],
      );
      final before = jsonEncode(snapshot);
      await file.writeAsString(before);
      final client = await start();
      for (final kind in BomReportKind.wiringReports) {
        final table = buildWiringTable(snapshot, kind);
        final args = {'kind': kind.name};
        final first = await client.call('list_report_rows', {
          ...args,
          'limit': 1,
        });
        expect(first['columns'], table.columns);
        expect(first['language'], 'cs');
        expect(first['kind'], kind.name);
        expect(await client.pages('list_report_rows', args), [
          for (final row in table.rows) row.toJson(),
        ]);
      }
      await client.call('list_report_rows', {
        'kind': 'purchase',
      }, 'invalid_schema');
      await client.close();
      expect(await file.readAsString(), before);
    },
  );

  test(
    'physical details and totals are paged by layout, independent of view',
    () async {
      final snapshot = mechanicsProject(
        projection: MountingProjection.rearDrilling,
      ).copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(snapshot));
      final client = await start();
      const args = {'layoutId': 'panel'};
      final sheet = (await client.pages('list_sheets')).first;
      expect(sheet['projection'], 'rearDrilling');
      final catalog = await client.pages('list_articles');
      expect(
        catalog.singleWhere((a) => a['articleId'] == 'copper')['massKg'],
        5,
      );
      final surface = (await client.pages('list_mounting_layouts')).single;
      expect(surface['cabinetTotals']['massKg'], closeTo(12.81, 1e-8));
      final rows = await client.pages('list_cabinet_items', args);
      expect(rows, hasLength(6));
      expect((await client.pages('list_busbars', args)).single, {
        ...testBar.toJson(),
        'stockStatus': 'exact',
        'requiredStockMm': 170,
        'stockMm': 170,
      });
      expect(
        (await client.pages(
          'list_mounting_dimensions',
          args,
        )).single['lengthMm'],
        170,
      );
      final holes = await client.pages('list_drilling', args);
      expect(holes, hasLength(3));
      expect(holes.first['xMm'], 83);
      expect(holes.first['fromBottomMm'], 203);
      await client.call('list_drilling', {
        'layoutId': 'absent',
      }, 'missing_layout');
      expect(await file.readAsString(), jsonEncode(snapshot));
    },
  );

  test(
    'a busbar query compares cuts on every surface using the same stock',
    () async {
      final p = mechanicsProject();
      final other = MountingLayout(
        id: 'back',
        name: 'Back',
        widthMm: 280,
        heightMm: 240,
        busbars: [testBar.copyWith(id: 'otherBar')],
      );
      final snapshot = p.copyWith(
        id: project.id,
        revision: 7,
        mountingLayouts: [...p.mountingLayouts, other],
      );
      await file.writeAsString(jsonEncode(snapshot));
      final client = await start();
      final cut =
          (await client.pages('list_busbars', {'layoutId': 'panel'})).single;
      expect(cut['lengthMm'], 170);
      expect(cut['requiredStockMm'], 340);
      expect(cut['stockMm'], 170);
      expect(cut['stockStatus'], 'insufficient');
      await client.close();
    },
  );
  test(
    'cabinet reads share cut lengths and keep the snapshot intact',
    () async {
      final sample = cabinetProject();
      const zone = RectUnits(x: 80, y: 100, width: 20, height: 30);
      final snapshot = sample.copyWith(
        id: project.id,
        revision: 7,
        mountingLayouts: [
          sample.mountingLayouts.single.copyWith(
            floorOffsetMm: 270,
            keepoutsMm: [zone],
          ),
        ],
      );
      await file.writeAsString(jsonEncode(snapshot));
      final client = await start();
      final surface = (await client.pages('list_mounting_layouts')).single;
      expect(surface['enclosureComponentId'], 'box');
      expect(surface['surfaceComponentId'], 'plate');
      expect(surface['floorOffsetMm'], 270);
      expect(surface['zones'], 1);
      expect(
        await client.pages('list_mounting_zones', {
          'layoutId': surface['layoutId'],
        }),
        [zone.toJson()],
      );
      final rails = await client.pages('list_din_rails', {
        'layoutId': surface['layoutId'],
      });
      expect(rails, hasLength(2));
      expect(rails.first['freeMm'], 180);
      expect(rails.first['longestMm'], 148);
      expect(rails.first['longestStartMm'], 74);
      expect(rails.first['requiredStockMm'], 480);
      expect(rails.first['stockMm'], 480);
      expect(rails.first['stockStatus'], 'exact');
      final views = await client.pages('list_mounting', {'componentId': 'one'});
      expect(views, hasLength(2));
      expect(views.first['railId'], rails.first['railId']);
      expect(views.first['designation'], '-K0');
      expect(views.first['dimensionsMm'], {
        'width': 20,
        'height': 36,
        'depth': 45,
      });
      expect(views.first['entry'], 'top');
      expect(views.first['requirements'], benchItem.requirements.toJson());
      await client.call('list_din_rails', {
        'layoutId': 'other',
      }, 'missing_layout');
      await client.close();
      expect(await file.readAsString(), jsonEncode(snapshot));
    },
  );

  test(
    'cable reads distinguish a namesake and return both end references',
    () async {
      final snapshot = cableProject().copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(snapshot));
      final client = await start();
      final selected = await client.pages('list_components', {'cable': true});
      expect(selected.single['componentId'], 'run');
      expect(selected.single['cable'], testCable.cable!.toJson());
      expect(selected.single['quantity'], testCable.quantity.toJson());
      expect(selected.single['articleId'], 'flex');
      expect(selected.single['designation'], '-W1 [2]');
      expect(
        await client.pages('list_components', {'designation': "'-W1 [2]"}),
        selected,
      );
      expect(
        (await client.pages('list_components', {
          'designation': '-W1',
        })).single['componentId'],
        'component_W1',
      );
      expect(
        (await client.pages('list_components', {
          'cable': false,
          'designation': '-W1',
        })).single['componentId'],
        'component_W1',
      );
      expect(
        await client.pages('list_components', {
          'rowKey': selected.single['rowKey'],
        }),
        selected,
      );
      await client.call('list_components', {'cable': 'true'}, 'invalid_schema');
      await client.close();
      expect(await file.readAsString(), jsonEncode(snapshot));
    },
  );

  test(
    'linked line differences are paged and refresh is a preview action',
    () async {
      final p = SingleLineIndex(feederViews(multi: false)).preview('s').result;
      final view = p.pages.last;
      final data = p.copyWith(
        id: project.id,
        revision: 7,
        pages: [
          p.pages.first,
          view.copyWith(
            graphics: [view.graphics.first.copyWith(position: Vec2.zero)],
          ),
        ],
      );
      await file.writeAsString(jsonEncode(data));
      final client = await start(language: 'cs');
      expect((await client.pages('list_sheets')).last['lineSourceId'], 's');
      final query = {'sheetId': view.id, 'baseRevision': 7};
      final diff = await client.pages('list_line_differences', query);
      expect(diff, hasLength(6));
      expect(diff.first['before']['from']['deviceId'], view.devices.first.id);
      expect(diff.first['after']['from']['deviceId'], 's_Q1');
      expect(diff.first['message'], contains('Změněná trasa'));
      expect((await client.pages('list_line_differences')), isEmpty);
      await client.call('list_line_differences', {
        'sheetId': 's',
      }, 'unlinked_view');
      const refresh = {'op': 'refresh_line_view'};
      final ops = await client.pages('describe_actions');
      expect(
        ops.singleWhere((op) => op['op'] == 'refresh_line_view')['standalone'],
        isTrue,
      );
      final args = {
        ...query,
        'actions': [refresh],
      };
      final preview = await client.call('preview_actions', args);
      expect(preview['valid'], isTrue);
      expect(preview['newRevision'], 8);
      expect(preview['createdIds'], hasLength(5));
      final affected = (preview['affected'] as List).cast<Json>();
      expect(affected, hasLength(6));
      expect(affected.map((r) => r['type']), everyElement('graphic'));
      expect(
        affected.singleWhere((r) => r['change'] == 'updated')['id'],
        view.graphics.first.id,
      );
      await client.call('preview_actions', {
        ...args,
        'baseRevision': 6,
      }, 'stale_revision');
      await client.call('preview_actions', {
        ...args,
        'actions': [refresh, refresh],
      }, 'invalid_schema');
      expect(await client.pages('list_line_differences', query), diff);
      await client.close();
      expect(await file.readAsString(), jsonEncode(data));
    },
  );

  test(
    'grouped wires use the same priority in network and report reads',
    () async {
      final p = feederViews().copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(p));
      final client = await start();
      final status = await client.call('list_single_line', {});
      expect(status['wiringPriority'], 'unset');
      expect(status['hasWiringOverlap'], isTrue);
      expect(
        await client.pages('list_report_rows', {'kind': 'wiring'}),
        isEmpty,
      );
      final preview = await client.call('preview_actions', {
        'sheetId': 's',
        'baseRevision': 7,
        'actions': [
          {'op': 'set_wiring_priority', 'priority': 'singleLine'},
        ],
      });
      expect(preview['valid'], isTrue, reason: preview.toString());
      expect(preview['newRevision'], 8);
      expect(await client.pages('list_physical_connections'), isEmpty);
      await client.close();
      expect(await file.readAsString(), jsonEncode(p));
      final changed = p.copyWith(wiringPriority: WiringPriority.singleLine);
      await file.writeAsString(jsonEncode(changed));
      final next = await start();
      final table = buildWiringTable(changed, BomReportKind.wiring);
      final read = await next.call('list_report_rows', {'kind': 'wiring'});
      expect(
        read['totalDiagramLengthMm'],
        closeTo(table.totalDiagramLengthMm!, 1e-8),
      );
      expect(read['diagramNote'], table.diagramNote);
      expect(read['items'], [for (final row in table.rows) row.toJson()]);
      final wireId = changed.pages.first.wires.first.id;
      final paths = await next.pages('list_physical_connections', {
        'wireId': wireId,
      });
      expect(paths.map((x) => x['netId']).toSet(), hasLength(3));
      for (final path in paths) {
        final rows = await next.pages('list_net_wires', {
          'netId': path['netId'],
        });
        expect(rows.single['wireId'], wireId);
      }
      await next.close();
    },
  );

  test('line view queries and previews share the read-only snapshot', () async {
    final p = feederViews(multi: false).copyWith(id: project.id, revision: 7);
    await file.writeAsString(jsonEncode(p));
    final client = await start();
    final rows = await client.pages('list_single_line');
    expect(rows, hasLength(3));
    expect(rows.map((r) => r['status']), everyElement('planned'));
    final preview = await client.call('preview_line_view', {'sheetId': 's'});
    expect(preview['symbols'], 3);
    expect(preview['lines'], 6);
    expect(preview['sheetType'], 'multiLine');
    expect(preview['items'], isEmpty);
    expect(await client.pages('list_single_line'), rows);
    await client.call('preview_line_view', {
      'sheetId': 's',
      'baseRevision': 5,
    }, 'stale_revision');
    await client.call('preview_line_view', {
      'sheetId': 'absent',
    }, 'missing_sheet');
    await client.close();
    expect(await file.readAsString(), jsonEncode(p));
    await file.writeAsString(
      jsonEncode(feederViews(phases: 2).copyWith(id: project.id, revision: 7)),
    );
    final comparison = await start(language: 'cs');
    final differences = await comparison.pages('list_line_differences');
    expect(differences, hasLength(2));
    expect(differences.map((r) => r['code']), everyElement('missing_multi'));
    expect(differences.first['message'], contains('chybí'));
    await comparison.close();
  });

  test(
    'stdio and worker localize tool descriptions without changing schemas',
    () async {
      Object? tools;
      final czech = <String, String>{};
      for (final language in [null, 'en']) {
        final client = await start(language: language);
        final list = await client.send('tools/list');
        final entries = (list['tools'] as List<Object?>).cast<Json>();
        final help = {
          for (final entry in entries)
            entry['name'] as String: entry.remove('description') as String,
        };
        if (language == null) {
          czech.addAll(help);
          expect(help['list_single_line'], contains('jednočarovém'));
          expect(help['list_cabinet_items'], contains('rozváděče'));
        } else {
          for (final name in help.keys) {
            expect(help[name], isNot(czech[name]), reason: name);
          }
        }
        expect(
          help['list_properties'],
          Msg.listPropertiesHelp.render(language ?? 'cs'),
        );
        tools ??= entries;
        expect(entries, tools);
        client.process.stdin.writeln(
          '{"jsonrpc":"2.0","id":"integer","method":"tools/call","params":{"name":"preview_actions","arguments":{"actions":[{"op":"set_property","propertyId":"index","componentId":"component_relay","value":9007199254740990.9}]}}}',
        );
        final rejected = await client.receive();
        expect(rejected['id'], 'integer');
        expect(rejected['error']['data']['code'], 'invalid_property');
        expect(
          rejected['error']['message'],
          Msg.propertyInvalid.render(language ?? 'cs'),
        );
        client.process.stdin.writeln('{');
        final error = (await client.receive())['error'];
        expect(error['data']['code'], 'invalid_json');
        expect(
          error['message'],
          startsWith(language == null ? 'Neplatné' : 'Invalid'),
        );
        final result = await client.call('get_sheet', {
          'sheetId': 'missing',
        }, 'missing_sheet');
        expect(
          result['message'],
          Msg.sheetDoesNotExist('missing').render(language ?? 'cs'),
        );
        final missing = await client.call('list_occurrences', {
          'componentId': 'missing',
        }, 'missing_component');
        expect(
          missing['message'],
          Msg.missingId('missing').render(language ?? 'cs'),
        );
        final findings = await client.pages('list_findings', {
          'sheetId': 'sheet_control',
          'code': 'unconnected_port',
        });
        expect(
          findings.single['message'],
          Msg.terminalIsUnconnected('A2').render(language ?? 'cs'),
        );
        final severity = await client.call('list_findings', {
          'severity': 'urgent',
        }, 'invalid_schema');
        expect(
          severity['message'],
          Msg.invalidValueFor('severity').render(language ?? 'cs'),
        );
        final flag = await client.call('list_articles', {
          'assigned': 1,
        }, 'invalid_schema');
        expect(
          flag['message'],
          Msg.booleanExpected('assigned').render(language ?? 'cs'),
        );
        final method = await client.send('invalid', {}, -32601);
        expect(method['message'], Msg.methodNotFound.render(language ?? 'cs'));
        await client.close();
      }
    },
  );

  test(
    'CLI and MCP return the same visible contact and text targets',
    () async {
      final snapshot = contacts
          .contactProject(image: null)
          .copyWith(
            id: project.id,
            revision: 7,
            referenceSettings: const ReferenceSettings(
              automaticContactImages: true,
            ),
          );
      await file.writeAsString(jsonEncode(snapshot));
      final client = await start(language: 'cs');
      const device = {'deviceId': 'dev_coil'};
      final rows = await client.pages('list_reference_rows', device);
      expect(rows.map((r) => r['deviceId']), [
        'dev_other',
        'dev_power',
        'dev_open',
        'dev_closed',
        'dev_change',
        null,
      ]);
      expect(rows.first['kind'], 'text');
      expect(rows.last, {
        'kind': 'mirror',
        'functionId': 'reserve',
        'symbol': DeviceKind.contactNc.name,
        'left': '41',
        'right': '42',
      });
      expect(rows[2]['reference'], startsWith('2 · '));
      expect(
        (await client.pages(
          'list_cross_references',
          device,
        )).every((o) => o['isPreferred'] == true),
        isTrue,
      );
      final output = await cli.run(['references', file.path, 'dev_coil']);
      expect(output.exitCode, 0, reason: output.stderr.toString());
      expect(jsonDecode(output.stdout as String)['items'], rows);
      await client.close();
    },
  );

  test('only modern discovery and tool listings carry caching hints', () async {
    final client = await start();
    for (final method in ['server/discover', 'tools/list']) {
      final result = await client.send(method);
      expect(result['ttlMs'], 0);
      expect(result['cacheScope'], 'public');
    }
    final call = await client.send('tools/call', {'name': 'project_info'});
    expect(call, isNot(contains('ttlMs')));
    expect(call, isNot(contains('cacheScope')));
    await client.close();
  });

  test('ping is available throughout the handshake protocol only', () async {
    final client = await start();
    await client.send('ping', {}, -32601);
    client.modern = false;
    expect(await client.send('ping'), isEmpty);
    await client.send('tools/list', {}, -32602);
    await client.send('initialize', {
      'protocolVersion': '2025-11-25',
      'capabilities': <String, Object>{},
      'clientInfo': _client,
    });
    expect(await client.send('ping'), isEmpty);
    client.process.stdin.writeln(
      '{"jsonrpc":"2.0","method":"notifications/initialized"}',
    );
    expect(await client.send('ping'), isEmpty);
    final list = await client.send('tools/list');
    expect(list, isNot(contains('ttlMs')));
    expect(list, isNot(contains('cacheScope')));
    client.modern = true;
    await client.send('ping', {}, -32601);
    await client.close();
  });

  test(
    'initialize and page through every project collection without writing',
    () async {
      project = project.copyWith(
        articles: [
          project.articles.first.copyWith(
            composition: ArticleComposition(
              parts: const [
                ArticlePart(
                  articleId: 'fixture',
                  role: ArticlePartRole.requiredAccessory,
                ),
              ],
            ),
          ),
          ...project.articles.skip(1),
          const Article(
            id: 'fixture',
            name: 'Test fixture',
            unit: QuantityUnit.piece,
          ),
        ],
      );
      await file.writeAsString(jsonEncode(project));
      final before = await file.readAsBytes();
      final modified = await file.lastModified();
      final client = await start();
      client.modern = false;
      await client.send('tools/list', {}, -32602);
      final hello = await client.send('initialize', {
        'protocolVersion': '2025-11-25',
        'capabilities': <String, Object>{},
        'clientInfo': _client,
      });
      expect(hello['protocolVersion'], '2025-11-25');
      expect(hello['capabilities'], {'tools': <String, Object>{}});
      client.process.stdin.writeln(
        '{"jsonrpc":"2.0","method":"notifications/initialized"}',
      );
      final list = await client.send('tools/list');
      final descriptors = (list['tools'] as List<Object?>).cast<Json>();
      expect(descriptors.map((tool) => tool['name']), [
        'project_info',
        'list_sheets',
        'get_sheet',
        'list_ports',
        'get_net',
        ..._reads.keys,
        'list_single_line',
        'list_line_differences',
        'preview_line_view',
        'preview_device_numbering',
        'list_blocks',
        'list_block_instances',
        'list_symbols',
        'list_symbol_replacements',
        'validate',
        'describe_actions',
        'preview_actions',
      ]);
      final preview = descriptors.last;
      expect(preview['description'], contains('structuredContent'));
      expect(preview['description'], contains('256 KiB'));
      expect(preview['description'], contains('1 MiB'));
      final input = preview['inputSchema'];
      expect(input['required'], ['baseRevision', 'actions']);
      final actionsInput = input['properties']['actions'];
      expect(actionsInput['minItems'], 1);
      expect(actionsInput['maxItems'], AssistantActions.maxActions);
      expect(actionsInput['items']['oneOf'], AssistantActions.schemas.values);
      expect(input['properties']['selectedDeviceIds']['uniqueItems'], isTrue);
      final output = preview['outputSchema']['oneOf'][0];
      expect(output['additionalProperties'], isFalse);
      final simulated = await client.call('preview_actions', {
        'baseRevision': 7,
        'actions': [
          {'op': 'insert_device', 'kind': 'fuse'},
        ],
      });
      expect(simulated.keys, unorderedEquals(output['required'] as List));
      expect(simulated['valid'], isTrue);
      for (final tool in descriptors) {
        expect(tool['annotations']['readOnlyHint'], isTrue);
        expect(tool['inputSchema']['additionalProperties'], isFalse);
        expect(tool['outputSchema']['type'], 'object');
      }
      for (final tool in descriptors.where(
        (t) => _reads.containsKey(t['name']),
      )) {
        final name = tool['name'] as String;
        final input = tool['inputSchema'];
        final output = tool['outputSchema']['oneOf'][0];
        final batch = output['properties']['items'];
        if (name == 'list_report_rows') {
          expect(input['required'], isEmpty);
          expect(input['oneOf'], [
            {
              'required': ['kind'],
            },
            {
              'required': ['sheetId'],
            },
          ]);
        } else {
          expect(input['required'], _reads[name]!.keys);
        }
        expect(input['properties']['limit']['maximum'], 50);
        expect(batch['maxItems'], 50);
        final item = batch['items'];
        expect(item['additionalProperties'], isFalse);
        final rows = await client.pages(name, _reads[name]!);
        expect(
          rows,
          const {
                'list_properties',
                'list_harnesses',
                'list_harness_topology',
                'list_terminal_strips',
                'list_terminal_levels',
                'list_terminal_bridges',
                'list_connector_pins',
                'list_din_rails',
                'list_mounting_zones',
                'list_drilling',
                'list_ducts',
                'list_cabinet_routes',
                'list_cabinet_issues',
                'list_busbars',
                'list_mounting_dimensions',
              }.contains(name)
              ? isEmpty
              : isNotEmpty,
          reason: name,
        );
        for (final row in rows) {
          expect(row.keys, containsAll(item['required'] as List), reason: name);
          expect(
            (item['properties'] as Json).keys,
            containsAll(row.keys),
            reason: name,
          );
        }
      }
      final findings = descriptors.singleWhere(
        (t) => t['name'] == 'list_findings',
      );
      expect(
        findings['inputSchema']['properties']['severity']['enum'],
        DiagnosticSeverity.values.map((s) => s.name),
      );
      final key =
          findings['outputSchema']['oneOf'][0]['properties']['items']['items']['properties']['key'];
      expect(key['additionalProperties'], isFalse);
      expect(key['properties']['ends']['maxItems'], 2);
      final used = await client.pages('list_symbols', {'usedOnly': true});
      expect(
        used.map((r) => r['kind']),
        unorderedEquals(SymbolCatalog.usage(project).keys.map((k) => k.name)),
      );
      final breaker =
          (await client.pages('list_symbols', {'key': 'rcbo3n'})).single;
      expect(breaker['poles'], 4);
      expect(breaker['overcurrentPoles'], 3);
      expect(breaker['switchedNeutral'], isTrue);
      final choices = await client.call('list_symbol_replacements', {
        'sheetId': 'sheet_control',
        'deviceIds': ['dev_coil'],
      });
      expect(
        (choices['items'] as List).map((r) => r['kind']),
        isNot(contains('coil')),
      );
      expect((choices['items'] as List).every((r) => r['ports'] == 2), isTrue);
      expect(choices['nextOffset'], 20);
      for (final ids in [
        <String>[],
        ['dev_coil', 'dev_coil'],
        [3],
      ]) {
        await client.call('list_symbol_replacements', {
          'sheetId': 'sheet_control',
          'deviceIds': ids,
        }, 'invalid_schema');
      }
      await client.call('list_symbol_replacements', {
        'sheetId': 'sheet_contact',
        'deviceIds': ['dev_coil'],
      }, 'missing_device');
      final info = await client.call('project_info', {'baseRevision': 7});
      expect(info['name'], project.name);
      expect(info['counts']['sheets'], 5);
      expect(info['counts']['manualWires'], 2);
      final sheets = await client.pages('list_sheets');
      expect(sheets.map((s) => s['id']), project.pages.map((s) => s.id));
      final sheet = project.pages.first;
      final items = await client.pages('get_sheet', {'sheetId': sheet.id});
      expect(items.map((item) => item['type']), [
        'device',
        'continuation',
        'continuation',
        'corner',
        'wire',
        'wire',
      ]);
      final sheetTool = descriptors.singleWhere(
        (t) => t['name'] == 'get_sheet',
      );
      final schema =
          sheetTool['outputSchema']['oneOf'][0]['properties']['items']['items'];
      final cornerSchema = (schema['oneOf'] as List).singleWhere(
        (item) => item['properties']['type']['const'] == 'corner',
      );
      expect(
        cornerSchema['properties']['kind']['enum'],
        JunctionKind.values.map((k) => k.name),
      );
      expect(
        items.singleWhere((item) => item['type'] == 'corner')['kind'],
        'corner',
      );
      expect(items.first['position'], sheet.devices.first.position.toJson());
      for (final wire in AutoConnect.wires(sheet)) {
        final item = items.singleWhere((r) => r['id'] == wire.id);
        expect(item['automatic'], wire.isAutomatic);
        expect(
          item['route'],
          SheetRouting(
            sheet,
          ).route(wire).points.map((p) => p.toJson()).toList(),
        );
        expect(item['from'], wire.from.toJson());
        expect(item['to'], wire.to.toJson());
      }
      final ports = await client.pages('list_ports', {'sheetId': sheet.id});
      expect(ports, hasLength(6));
      expect(ports.first['terminalId'], 'terminal_a1');
      expect(ports.first['position'], {'x': 300, 'y': 240});
      final net = await client.pages('get_net', {
        'endpoint': ports.first['endpoint'],
        'sheetId': sheet.id,
      });
      expect(net.map((p) => p['designation']), [
        '-K1:13',
        '-K1:A1',
        'SIGNAL-A',
        'SIGNAL-A',
      ]);
      expect(await client.pages('get_net', {'designation': 'K1:a1'}), net);
      expect(await client.pages('get_net', {'designation': 'SIGNAL-A'}), net);
      final corner = await client.pages('get_net', {
        'endpoint': items.singleWhere((r) => r['automatic'] == true)['from'],
      });
      expect(corner, hasLength(3));
      expect(corner.first['designation'], 'PE');
      expect(
        await client.pages('validate'),
        validateProject(project).map((d) => d.toJson()).toList(),
      );
      final actions = await client.pages('describe_actions');
      expect({
        for (final row in actions) row['op']: row['schema'],
      }, AssistantActions.schemas);
      final connect =
          actions.singleWhere((a) => a['op'] == 'connect')['schema'] as Json;
      expect(connect['required'], ['op', 'from', 'to']);
      expect(
        connect['properties']['via']['maxItems'],
        ProjectLimits.maxWaypoints,
      );
      await client.close();
      expect(await file.readAsBytes(), before);
      expect(await file.lastModified(), modified);
      expect(directory.listSync(), hasLength(1));
    },
  );

  test('stdio leaves block text decisions to the editor', () async {
    final pair = createBuiltinComponent(
      componentId: 'original',
      deviceId: 'pin',
      kind: DeviceKind.coil,
      designation: '-K1',
      position: const Vec2(200, 200),
      description: r'Pump ${V} V',
    );
    final source = EcadProject(
      id: project.id,
      name: 'Wiring',
      components: [pair.component],
      pages: [
        Sheet(id: 's', name: 'Sheet', number: '1', devices: [pair.device]),
      ],
    );
    final d = BlockDefinition.capture(
      source,
      source.pages.single,
      {'pin'},
      name: 'Pump',
      variant: 'A',
      templates: {
        'original': BlockTextTemplate(['Pump ', ' V'], ['V']),
      },
      parameters: const [BlockParameter('V', BlockValue.number, initial: '12')],
    );
    final engine = ProjectEngine(source.copyWith(blockDefinitions: [d]));
    engine.execute([
      InsertBlock(
        's',
        d.revisionId,
        const SymbolTransform(origin: Vec2(500, 300)),
      ),
    ], confirmBlockText: (effect) => effect.confirm());
    final b = engine.project.pages.single.blocks.single;
    final id = b.ids['original']!;
    engine.execute([
      UpdateComponent(
        engine.project.componentById(id)!.copyWith(description: 'Pump 12e-3 V'),
      ),
    ], confirmBlockText: (effect) => effect.confirm());
    final before = jsonEncode(engine.project.copyWith(revision: 7));
    await file.writeAsString(before);
    final client = await start();
    Json request(Json extra) => {
      'baseRevision': 7,
      'sheetId': 's',
      'actions': [
        {'op': 'save_block', 'instanceId': b.id, ...extra},
      ],
    };
    final result = await client.call(
      'preview_actions',
      request({}),
      'block_text_conflict',
    );
    expect(result['valid'], isFalse);
    expect(result['confirmation']['template'], r'Pump ${V} V');
    expect(result['confirmation']['rendered'], 'Pump 12 V');
    expect(result['confirmation']['edited'], 'Pump 12e-3 V');
    expect(result['confirmation']['default'], 'preserve');
    final deletion = await client.call('preview_actions', {
      'baseRevision': 7,
      'sheetId': 's',
      'selectedDeviceIds': [b.ids['pin']],
      'actions': [
        {'op': 'delete_selected'},
      ],
    }, 'block_editor_required');
    expect(deletion['valid'], isFalse);
    expect(await file.readAsString(), before);
    final literal = d.revise(templates: {});
    final pinned = ProjectEngine(source.copyWith(blockDefinitions: [literal]))
      ..execute([
        InsertBlock(
          's',
          literal.revisionId,
          const SymbolTransform(origin: Vec2(500, 300)),
        ),
      ], confirmBlockText: (effect) => effect.confirm());
    final unbound = pinned.project.copyWith(
      revision: 7,
      blockDefinitions: [literal, d],
    );
    final input = File('${directory.path}/unbound.oecad');
    await input.writeAsString(jsonEncode(unbound));
    final separate = await start(input: input);
    final denied = await separate.call('preview_actions', {
      'baseRevision': 7,
      'sheetId': 's',
      'actions': [
        {
          'op': 'update_block',
          'instanceId': unbound.pages.single.blocks.single.id,
        },
      ],
    }, 'block_editor_required');
    expect(denied['valid'], isFalse);
    await separate.close();
    expect(await input.readAsString(), jsonEncode(unbound));
    for (final input in [
      '1e309',
      '1,25e-325',
      '4.9e-324',
      '9007199254740990.1',
    ]) {
      final failed = await client.call('preview_actions', {
        'sheetId': 's',
        'baseRevision': 7,
        'actions': [
          {
            'op': 'update_block',
            'instanceId': b.id,
            'values': {'V': input},
          },
        ],
      }, 'block_decimal');
      expect(failed['valid'], isFalse);
    }
    final list = await client.send('tools/list');
    final tool = (list['tools'] as List).singleWhere(
      (t) => t['name'] == 'preview_actions',
    );
    final failure = tool['outputSchema']['oneOf'][1];
    final confirmation = failure['properties']['confirmation'];
    expect(failure['required'], isNot(contains('confirmation')));
    expect(confirmation['required'], ['kind', 'instanceId', 'memberId']);
    expect(
      (confirmation['properties'] as Map).keys,
      unorderedEquals((result['confirmation'] as Map).keys),
    );
    for (final fields in [
      {
        'preserveText': [id],
      },
      {
        'literalText': [id],
      },
      {
        'templates': {id: r'${V}'},
      },
    ]) {
      final failed = await client.call(
        'preview_actions',
        request(fields),
        'invalid_schema',
      );
      expect(failed['valid'], isFalse);
      expect(failed.containsKey('confirmation'), isFalse);
    }
    await client.close();
    expect(await file.readAsString(), before);
  });

  test(
    'preview_actions returns the deletion and its wire-number decision',
    () async {
      final p = DemoProject.create().copyWith(revision: 6);
      final engine = ProjectEngine(p)..execute([
        WireNumbering(
          p,
        ).preview(fixed: [(wireId: 'wire_coil', number: 'F7')]).command,
      ]);
      final source = jsonEncode(engine.project);
      await file.writeAsString(source);
      final client = await start();
      final result = await client.call('preview_actions', {
        'baseRevision': engine.project.revision,
        'sheetId': 'sheet_control',
        'selectedDeviceIds': ['dev_coil'],
        'actions': [
          {'op': 'delete_selected'},
        ],
      });
      expect(result['valid'], isTrue);
      expect(result['requiresConfirmation'], isTrue);
      expect(result['newRevision'], engine.project.revision + 1);
      expect(
        (result['affected'] as List).cast<Json>().map((v) => v['id']),
        containsAll(['dev_coil', 'wire_coil']),
      );
      final change = (result['wireNumberReview'] as List).cast<Json>().single;
      expect(change['kind'], 'removed');
      expect(
        (change['previous'] as List).single,
        WireNumbering(engine.project).bindingFor('wire_coil')!.toJson(),
      );
      expect(change['choices'], ['reserve', 'release']);
      expect(change['targets'], isEmpty);
      await client.close();
      expect(await file.readAsString(), source);
    },
  );

  test(
    'deleting a terminal never silently drops an automatic ID over CLI or MCP',
    () async {
      final p = terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 250),
        'c': Vec2(200, 400),
      }).copyWith(id: project.id);
      final engine = ProjectEngine(p)
        ..execute([WireNumbering(p).preview().command]);
      final saved = jsonEncode(engine.project);
      await file.writeAsString(saved);
      final commands = File('${directory.path}/merge.json');
      await commands.writeAsString(
        jsonEncode([
          DeleteDevices('sheet', {'b'}),
        ]),
      );
      final result = await cli.run([
        'apply',
        file.path,
        commands.path,
        file.path,
      ]);
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('wire_number_review'));
      expect(await file.readAsString(), saved);
      final client = await start(revision: engine.project.revision);
      final pending = await client.call('preview_actions', {
        'baseRevision': engine.project.revision,
        'sheetId': 'sheet',
        'selectedDeviceIds': ['b'],
        'actions': [
          {'op': 'delete_selected'},
        ],
      });
      expect(pending['requiresConfirmation'], isTrue);
      final change = (pending['wireNumberReview'] as List).cast<Json>().single;
      expect(change['kind'], 'merged');
      expect(change['previous'], [
        for (final b in engine.project.wireNumbers!.bindings) b.toJson(),
      ]);
      expect(change['choices'], [1, 2]);
      expect(change['unselectedChoices'], ['reserve', 'release']);
      await client.close();
      expect(await file.readAsString(), saved);
    },
  );

  test(
    'preview_actions simulates one transaction without changing the snapshot or file',
    () async {
      await file.writeAsString(
        jsonEncode(DemoProject.create().copyWith(revision: 7)),
      );
      final bytes = await file.readAsBytes(),
          modified = await file.lastModified();
      for (final language in ['cs', 'en']) {
        final client = await start(language: language);
        final before = await client.pages('list_findings');
        const insert = {
          'op': 'insert_device',
          'kind': 'fuse',
          'designation': '-F1',
          'x': 950,
          'y': 500,
        };
        const connect = {'op': 'connect', 'from': '-K1:A2', 'to': 'PE'};
        final result = await client.call('preview_actions', {
          'baseRevision': 7,
          'sheetId': 'sheet_control',
          'actions': [insert, connect],
        });
        expect(result['valid'], isTrue);
        expect(result['newRevision'], 8);
        expect(result['sheetId'], 'sheet_control');
        final affected = (result['affected'] as List).cast<Json>();
        expect(
          affected.map((r) => r['type']),
          unorderedEquals([
            'component',
            'device',
            'terminal',
            'terminal',
            'function',
            'wire',
          ]),
        );
        expect(affected.every((row) => row['change'] == 'created'), isTrue);
        expect(result['createdIds'], affected.map((r) => r['id']));
        final device = affected.singleWhere((r) => r['type'] == 'device');
        expect(device['sheetId'], 'sheet_control');
        final added = (result['introduced'] as List).cast<Json>();
        expect(added.map((r) => r['code']), [
          'unassigned_article',
          'unconnected_port',
          'unconnected_port',
        ]);
        expect(
          added.first['message'],
          Msg.componentHasNoArticle.render(language),
        );
        expect(added.last['deviceId'], device['id']);
        expect(added.last['position'], {'x': 950, 'y': 500});
        expect(
          result['resolved'],
          before.where((row) => row['sheetId'] == 'sheet_control'),
        );
        expect(result['persisting'], before.length - 2);

        final failed = await client.call('preview_actions', {
          'baseRevision': 7,
          'actions': [
            insert,
            {'op': 'connect', 'from': 'SIGNAL-A', 'to': '-K1:A1'},
          ],
        }, 'duplicate_connection');
        expect(failed['valid'], isFalse);
        expect(
          failed['message'],
          Msg.aWireAlreadyConnectsTheseTerminalsOn('01').render(language),
        );
        expect(failed, isNot(contains('newRevision')));
        expect(failed, isNot(contains('createdIds')));
        final duplicate = await client.call('preview_actions', {
          'baseRevision': 7,
          'actions': [
            {'op': 'insert_device', 'kind': 'earth', 'designation': 'PE'},
            connect,
          ],
        }, 'duplicate_link_label');
        expect(duplicate['valid'], isFalse);
        expect(
          duplicate['message'],
          Msg.continuationLabelIsRepeated('PE').render(language),
        );
        final stale = await client.call('preview_actions', {
          'baseRevision': 6,
          'actions': [insert],
        }, 'stale_revision');
        expect(stale['message'], Msg.revisionMismatch(6, 7).render(language));
        expect(stale['valid'], isFalse);
        final history = await client.call('preview_actions', {
          'baseRevision': 7,
          'actions': [
            {'op': 'undo'},
          ],
        }, 'history_unavailable');
        expect(history['message'], Msg.historyUnavailable.render(language));
        expect(await client.pages('list_findings'), before);
        expect(
          (await client.call('project_info'))['counts']['components'],
          project.components.length,
        );
        await client.close();
        expect(await file.readAsBytes(), bytes);
        expect(await file.lastModified(), modified);
      }
    },
  );

  test(
    'preview_actions rejects malformed batches, unknown selections and oversized results',
    () async {
      final client = await start();
      const insert = {'op': 'insert_device', 'kind': 'fuse'};
      const batch = {
        'baseRevision': 7,
        'actions': [insert],
      };
      for (final args in <Json>[
        {
          'actions': [insert],
        },
        {'baseRevision': 7},
        {...batch, 'actions': <Json>[]},
        {...batch, 'actions': List.filled(21, insert)},
        {
          ...batch,
          'actions': [
            {'op': 'validate'},
            insert,
          ],
        },
        {
          ...batch,
          'actions': [
            {'op': 'apply'},
          ],
        },
        {
          ...batch,
          'actions': [
            {...insert, 'x': 30},
          ],
        },
        {
          ...batch,
          'actions': [
            {...insert, 'note': 'extra'},
          ],
        },
        {...batch, 'path': 'output'},
        {...batch, 'limit': 1},
        {
          ...batch,
          'selectedDeviceIds': ['dev_coil', 'dev_coil'],
        },
        {
          ...batch,
          'selectedDeviceIds': [false],
        },
        {...batch, 'sheetId': null},
      ]) {
        final error = await client.call(
          'preview_actions',
          args,
          'invalid_schema',
        );
        expect(error['valid'], isFalse);
      }
      await client.call('preview_actions', {
        ...batch,
        'sheetId': 'unknown',
      }, 'missing_sheet');
      await client.call('preview_actions', {
        ...batch,
        'selectedDeviceIds': ['dev_contact'],
      }, 'missing_device');
      await client.call('preview_actions', {
        ...batch,
        'actions': [
          {'op': 'rename_selected', 'designation': '-K2'},
        ],
      }, 'selection_required');
      await client.call('preview_actions', {
        ...batch,
        'actions': [
          {...insert, 'x': 300, 'y': 250},
        ],
      }, 'symbol_overlap');
      await client.call('preview_actions', {
        ...batch,
        'actions': [
          {...insert, 'kind': 'unknown'},
        ],
      }, 'invalid_action_value');
      await client.call('preview_actions', {
        ...batch,
        'actions': [
          {'op': 'redo'},
        ],
      }, 'history_unavailable');
      await client.call('preview_actions', {
        ...batch,
        'actions': [
          {'op': 'connect', 'from': '-K1:A2', 'to': 'PE'},
        ],
      }, 'net_split');
      await client.call('preview_actions', {
        ...batch,
        'selectedDeviceIds': ['dev_coil'],
        'actions': List.filled(3, {'op': 'duplicate_selected', 'count': 20}),
      }, 'limit_exceeded');
      final full = await client.call('preview_actions', {
        ...batch,
        'actions': List.filled(AssistantActions.maxActions, insert),
      });
      expect(
        (full['affected'] as List).where((r) => r['type'] == 'device'),
        hasLength(AssistantActions.maxActions),
      );
      final validation = await client.call('preview_actions', {
        ...batch,
        'actions': [
          {'op': 'validate'},
        ],
      });
      expect(validation['newRevision'], 7);
      expect(validation['affected'], isEmpty);
      expect(validation['persisting'], ProjectFindings(project).items.length);
      await client.close();

      final large = project.copyWith(
        pages: [
          project.pages.first.copyWith(
            devices: [
              ...project.pages.first.devices,
              for (var i = 0; i < 800; i++)
                project.pages.first.devices.single.copyWith(id: 'repeated_$i'),
            ],
          ),
          ...project.pages.skip(1),
        ],
      );
      await file.writeAsString(jsonEncode(large));
      final other = await start();
      final tooLarge = await other.call('preview_actions', {
        'baseRevision': 7,
        'selectedDeviceIds': [for (var i = 0; i < 800; i++) 'repeated_$i'],
        'actions': [
          {'op': 'delete_selected'},
        ],
      }, 'limit_exceeded');
      expect(tooLarge['message'], Msg.previewTooLarge.render('en'));
      expect(tooLarge, isNot(contains('affected')));
      await other.close();
    },
  );

  test('duplicate_selected keeps both lead limits on a translated wire', () {
    final original = wiredPoles();
    final sheet = original.pages.single;
    final wire = sheet.wires.first.copyWith(fromLeadLimit: 0, toLeadLimit: 1);
    final source = sheet.copyWith(wires: [wire, ...sheet.wires.skip(1)]);
    final project = original.copyWith(pages: [source]);
    final plan = ActionPlan.build(
      AssistantActions.decodeBatch([
        {'op': 'duplicate_selected'},
      ]),
      project: project,
      sheetId: source.id,
      selectedDeviceIds: {wire.from.ownerId, wire.to.ownerId},
    );
    final copy = plan.commands.whereType<AddWire>().single.wire;
    expect((copy.fromLeadLimit, copy.toLeadLimit), (0, 1));
    expect(copy.waypoints.first.x, greaterThan(wire.waypoints.first.x));
    expect(copy.from.ownerId, isNot(wire.from.ownerId));
    expect(copy.to.ownerId, isNot(wire.to.ownerId));
    ProjectEngine(project).execute(plan.commands);
  });

  test('preview_actions omits changed instances with equal content', () async {
    final client = await start();
    for (final labels in [
      ['-K1'],
      ['-K2', '-K1'],
    ]) {
      final result = await client.call('preview_actions', {
        'baseRevision': 7,
        'selectedDeviceIds': ['dev_coil'],
        'actions': [
          for (final label in labels)
            {'op': 'rename_selected', 'designation': label},
        ],
      });
      expect(result['valid'], isTrue);
      expect(result['affected'], isEmpty);
      expect(result['createdIds'], isEmpty);
    }
    await client.close();
  });

  test(
    'preview_actions includes implicit wire changes and provisional IDs',
    () async {
      final client = await start();
      const selected = {
        'baseRevision': 7,
        'selectedDeviceIds': ['dev_coil'],
      };
      Future<Json> preview(Json action) => client.call('preview_actions', {
        ...selected,
        'actions': [action],
      });
      final removed = await preview({'op': 'delete_selected'});
      expect(removed['affected'], [
        {
          'id': 'dev_coil',
          'type': 'device',
          'sheetId': 'sheet_control',
          'change': 'deleted',
        },
        {
          'id': 'wire_coil',
          'type': 'wire',
          'sheetId': 'sheet_control',
          'change': 'deleted',
        },
      ]);
      expect(removed['createdIds'], isEmpty);
      final dependent = await client.call('preview_actions', {
        ...selected,
        'actions': [
          {'op': 'insert_device', 'kind': 'fuse', 'designation': '-F1'},
          {'op': 'connect', 'from': '-K1:A2', 'to': '-F1:1'},
        ],
      });
      expect(dependent['newRevision'], 8);
      expect(
        (dependent['affected'] as List).where((r) => r['type'] == 'wire'),
        hasLength(1),
      );
      expect((dependent['resolved'] as List).single['deviceId'], 'dev_coil');
      final cut = await preview({
        'op': 'insert_into_wire',
        'kind': 'fuse',
        'from': 'SIGNAL-A',
        'to': '-K1:A1',
      });
      final wires = (cut['affected'] as List).cast<Json>().where(
        (row) => row['type'] == 'wire',
      );
      expect(
        wires.where((w) => w['change'] == 'deleted').single['id'],
        'wire_coil',
      );
      expect(wires.where((w) => w['change'] == 'created'), hasLength(2));
      final renamed = await preview({
        'op': 'rename_selected',
        'designation': '-K2',
      });
      expect(renamed['affected'], [
        {'type': 'component', 'id': 'component_relay', 'change': 'updated'},
      ]);
      final copies = await preview({'op': 'duplicate_selected', 'count': 2});
      expect(
        (copies['affected'] as List).where((r) => r['type'] == 'device'),
        hasLength(2),
      );
      final branch = await preview({'op': 'motor_branch'});
      expect(
        (branch['affected'] as List).where((r) => r['type'] == 'wire'),
        hasLength(10),
      );
      final terminal = await preview({
        'op': 'insert_device',
        'kind': 'terminal',
        'designation': 'X9:7',
      });
      expect(
        (terminal['affected'] as List).where((r) => r['type'] == 'strip'),
        hasLength(1),
      );
      expect(
        (await client.pages('get_sheet', {
          'sheetId': 'sheet_control',
        })).where((r) => r['id'] == 'wire_coil'),
        hasLength(1),
      );
      await client.close();
    },
  );

  test(
    'ports and wires report the same potential, source and conflict',
    () async {
      final snapshot = potentialChain([
        DeviceKind.fuse,
        DeviceKind.breaker,
        DeviceKind.contactor,
        DeviceKind.fuse,
      ], other: 'Other').copyWith(id: project.id, revision: project.revision);
      await file.writeAsString(jsonEncode(snapshot));
      final client = await start();
      final wires = await client.pages('list_physical_connections');
      final items = await client.pages('get_sheet', {'sheetId': 'diagram'});
      final markers = await client.pages('list_continuations');
      final source =
          markers.singleWhere((m) => m['markerId'] == 'start')['source'];
      expect(
        (source['scope'], source['name'], source['protective']),
        ('A', 'Supply [A]', false),
      );
      for (final wire in wires) {
        final item = items.singleWhere((row) => row['id'] == wire['wireId']);
        final net = await client.pages('list_net_wires', {
          'netId': wire['netId'],
        });
        final ports = await client.pages('get_net', {'endpoint': item['from']});
        expect(ports, hasLength(2));
        for (final row in [item, net.single, ...ports]) {
          expect(row['potential'], wire['potential']);
        }
      }
      final tail =
          wires.singleWhere((w) => w['wireId'] == 'wire1')['potential'];
      expect((tail['name'], tail['distance']), ('Supply [A]', 1));
      expect(tail['source'], source);
      final tie = wires.singleWhere((w) => w['wireId'] == 'wire2')['potential'];
      expect(tie, isNot(contains('name')));
      expect(tie['distance'], 2);
      expect(tie['source']['markerId'], 'end');
      expect(tie['conflict'], source);
      final issues = await client.pages('list_findings', {
        'code': 'potential_conflict',
      });
      expect(issues.single['key']['wireId'], 'wire2');
      expect(issues.single['potential'], tie);
      await client.close();
    },
  );

  test(
    'sheet, net and physical pages agree on wire sources and conflicts',
    () async {
      final snapshot = propertyRun(
        otherColor: 'RD',
      ).copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(snapshot));
      final client = await start();
      final list = await client.send('tools/list');
      final physical = await client.pages('list_physical_connections', {
        'wireId': 'middle',
      });
      final sheet = await client.pages('get_sheet', {'sheetId': 'sheet'});
      final net = await client.pages('list_net_wires', {
        'netId': physical.first['netId'],
      });
      expect(physical, hasLength(3));
      expect(net, hasLength(3));
      for (final (name, rows) in [
        ('get_sheet', sheet),
        ('list_physical_connections', physical),
        ('list_net_wires', net),
      ]) {
        final tool = (list['tools'] as List).singleWhere(
          (v) => v['name'] == name,
        );
        final item =
            tool['outputSchema']['oneOf'][0]['properties']['items']['items'];
        final schema =
            name == 'get_sheet'
                ? (item['oneOf'] as List).singleWhere(
                  (v) => v['properties']['type']['const'] == 'wire',
                )
                : item;
        final fields = schema['properties'] as Map;
        final sources = fields['propertySources'];
        expect(sources['additionalProperties'], isFalse);
        final color = sources['properties']['colorCode'];
        expect(color['additionalProperties'], isFalse);
        expect(color['properties']['origin']['enum'], [
          'local',
          'connected',
          'conflict',
        ]);
        expect(color['properties']['source']['additionalProperties'], isFalse);
        expect(
          color['properties']['source']['properties']['value']['maxLength'],
          ProjectLimits.maxWireColor,
        );
        final id = name == 'get_sheet' ? 'id' : 'wireId';
        final middle = rows.singleWhere((r) => r[id] == 'middle');
        expect(fields.keys, containsAll(middle.keys));
        expect(middle['effectiveCrossSectionMm2'], 2.5);
        expect(middle['effectiveWireClass'], 'Lighting');
        expect(middle, isNot(contains('effectiveColorCode')));
        expect(middle['propertySources']['colorCode'], {
          'origin': 'conflict',
          'source': {'sheetId': 'sheet', 'wireId': 'left', 'value': 'BN'},
          'conflict': {'sheetId': 'sheet', 'wireId': 'right', 'value': 'RD'},
        });
        expect(middle['propertySources']['wireClass']['origin'], 'connected');
        final left = rows.singleWhere((r) => r[id] == 'left');
        expect(left['propertySources']['colorCode']['origin'], 'local');
        expect(left['effectiveColorCode'], 'BN');
        if (name == 'get_sheet') {
          expect(left['colorCode'], 'BN');
          expect(left['wireClass'], 'Lighting');
          expect(middle, isNot(contains('wireClass')));
        }
      }
      await client.close();
      expect(await file.readAsString(), jsonEncode(snapshot));
    },
  );

  test('get_sheet marks a wire whose route could not be verified', () async {
    final page = Sheet(
      id: 'sheet',
      name: 'Sheet',
      number: '1',
      width: 4200,
      height: 2700,
      devices: [
        ...row(y: 1300, end: 3900),
        barrier('wall', const Vec2(2050, 1300), height: 4000),
      ],
      wires: [horizontal],
    );
    final snapshot = syntheticProject(
      id: project.id,
      name: project.name,
      pages: [page],
    ).copyWith(revision: project.revision);
    await file.writeAsString(jsonEncode(snapshot));
    final client = await start();
    final list = await client.send('tools/list');
    final getSheet = (list['tools'] as List).singleWhere(
      (tool) => tool['name'] == 'get_sheet',
    );
    final variants =
        getSheet['outputSchema']['oneOf'][0]['properties']['items']['items']['oneOf']
            as List;
    final schema = variants.singleWhere(
      (variant) => variant['properties']['type']['const'] == 'wire',
    );
    expect(schema['properties']['unverified']['type'], 'boolean');
    expect(schema['required'], isNot(contains('unverified')));
    final rows = await client.pages('get_sheet', {'sheetId': page.id});
    final wire = rows.singleWhere((item) => item['id'] == horizontal.id);
    expect(wire['unverified'], isTrue);
    expect(wire['route'], isEmpty);
    expect((schema['properties'] as Map).keys, containsAll(wire.keys));
    await client.close();
  });

  test('sheet schema includes isolated marker pairs and manual arms', () async {
    final sheet = project.pages.first;
    final marker = sheet.continuations.first;
    final copy = project.copyWith(
      continuationLinks: [
        for (final l in project.continuationLinks)
          l.id == marker.linkId ? l.copyWith(mode: ContinuationMode.pairs) : l,
      ],
      pages: [
        sheet.copyWith(
          continuations: [
            marker.copyWith(pairGroup: 'pair', manualOnly: true),
            ...sheet.continuations.skip(1),
          ],
          corners: [
            sheet.corners.single.copyWith(manualPorts: ManualPorts(['a'])),
          ],
        ),
        ...project.pages.skip(1),
      ],
    );
    await file.writeAsString(jsonEncode(copy));
    final client = await start();
    final list = await client.send('tools/list');
    final tool = (list['tools'] as List).singleWhere(
      (t) => t['name'] == 'get_sheet',
    );
    final variants =
        tool['outputSchema']['oneOf'][0]['properties']['items']['items']['oneOf']
            as List;
    final rows = await client.pages('get_sheet', {'sheetId': sheet.id});
    final item = rows.singleWhere((r) => r['id'] == marker.id);
    expect(item['pairGroup'], 'pair');
    expect(item['manualOnly'], isTrue);
    final corner = rows.singleWhere((r) => r['type'] == 'corner');
    expect(corner['manualPorts'], ['a']);
    for (final row in [item, corner]) {
      final schema = variants.singleWhere(
        (v) => v['properties']['type']['const'] == row['type'],
      );
      expect((schema['properties'] as Map).keys, containsAll(row.keys));
    }
    await client.close();
  });

  test('sheet and port pages ignore storage order within the sheet', () async {
    final other = createBuiltinComponent(
      componentId: 'earlier',
      deviceId: 'z_device',
      kind: DeviceKind.coil,
      designation: '-A1',
      position: const Vec2(700, 500),
    );
    final sheet = project.pages[1];
    final devices = [...sheet.devices, other.device];
    final markers = [
      ...sheet.continuations,
      const ContinuationMarker(
        id: 'z_marker',
        linkId: 'link_earth',
        position: Vec2(900, 130),
        direction: PortSide.bottom,
      ),
    ];
    const corners = [
      ConnectionCorner(
        id: 'z_corner',
        position: Vec2(900, 300),
        orientation: CornerOrientation.bottomLeft,
      ),
      ConnectionCorner(id: 'a_corner', position: Vec2(1050, 400)),
    ];
    final wires = [
      ...sheet.wires,
      Wire(
        id: 'a_wire',
        from: const ContinuationRef(markerId: 'z_marker'),
        to: const CornerRef(cornerId: 'z_corner', portId: 'a'),
      ),
    ];
    Future<(List<Json>, List<Json>, List<Json>)> read(bool reverse) async {
      List<T> ordered<T>(List<T> rows) =>
          reverse ? rows.reversed.toList() : rows;
      final variant = project.copyWith(
        components: [...project.components, other.component],
        pages: [
          project.pages.first,
          sheet.copyWith(
            devices: ordered(devices),
            continuations: ordered(markers),
            corners: ordered(corners),
            wires: ordered(wires),
          ),
          ...project.pages.skip(2),
        ],
      );
      await file.writeAsString(jsonEncode(variant));
      final client = await start();
      final args = {'sheetId': sheet.id};
      final items = await client.pages('get_sheet', args);
      final ports = await client.pages('list_ports', args);
      final allPorts = await client.pages('list_ports');
      await client.close();
      return (items, ports, allPorts);
    }

    final (items, ports, allPorts) = await read(false);
    final reversed = await read(true);
    expect(reversed.$1, items);
    expect(reversed.$2, ports);
    expect(reversed.$3, allPorts);
    expect(items.map((r) => r['id']), [
      'z_device',
      'dev_contact',
      'dev_reference',
      'z_marker',
      'marker_b',
      'a_corner',
      'z_corner',
      'a_wire',
      'wire_contact',
    ]);
    expect(ports.first['endpoint']['deviceId'], 'z_device');
    expect(ports.last['endpoint'], {
      'kind': 'corner',
      'cornerId': 'z_corner',
      'portId': 'b',
    });
  });

  test('findings keep key identity separate from current location', () async {
    final sheet = project.pages.first;
    final wire = sheet.wires.single;
    final withCopies = project.copyWith(
      pages: [
        sheet.copyWith(
          wires: [
            wire,
            for (final id in ['reverse', 'copy'])
              Wire(id: id, from: wire.to, to: wire.from),
          ],
        ),
        ...project.pages.skip(1),
      ],
    );
    await file.writeAsString(jsonEncode(withCopies));
    final client = await start();
    final rows = await client.pages('list_findings');
    final expected = ProjectFindings(withCopies).items;
    expect(rows.map((r) => r['code']), expected.map((f) => f.key.code));
    const filter = {'sheetId': 'sheet_control', 'code': 'unconnected_port'};
    final result = await client.pages('list_findings', {
      ...filter,
      'severity': 'warning',
    });
    expect(result.single, {
      'key': {
        'code': 'unconnected_port',
        'componentId': 'component_relay',
        'terminalId': 'terminal_a2',
      },
      'code': 'unconnected_port',
      'severity': 'warning',
      'message': Msg.terminalIsUnconnected('A2').render('en'),
      'sheetId': sheet.id,
      'position': sheet.devices.single.position.toJson(),
      'componentId': 'component_relay',
      'deviceId': 'dev_coil',
    });
    expect(
      await client.pages('list_findings', {...filter, 'severity': 'error'}),
      isEmpty,
    );
    final duplicates = await client.pages('list_findings', {
      'code': 'duplicate_connection',
    });
    expect(duplicates.map((r) => r['wireId']), ['reverse', 'wire_coil']);
    expect(duplicates.first['key'], duplicates.last['key']);
    expect(duplicates.first['key'], {
      'code': 'duplicate_connection',
      'sheetId': sheet.id,
      'ends': [
        {
          'ref': wire.to.toJson(),
          'node': {..._component, 'terminalId': 'terminal_a1'},
        },
        {
          'ref': wire.from.toJson(),
          'node': {'linkId': 'link_signal'},
        },
      ],
    });
    await client.close();
  });

  test(
    'order quantities and part counts are available without prices',
    () async {
      final article = project.articles.first.copyWith(
        packSize: const Quantity.pieces(5),
        unitPrice: ArticlePrice(amount: '874.09', currency: 'CZK'),
        composition: ArticleComposition(
          parts: const [
            ArticlePart(
              articleId: 'clip',
              role: ArticlePartRole.requiredAccessory,
              count: 3,
            ),
          ],
        ),
      );
      await file.writeAsString(
        jsonEncode(
          project.copyWith(
            articles: [
              article,
              ...project.articles.skip(1),
              const Article(id: 'clip', name: 'Clip', unit: QuantityUnit.piece),
            ],
          ),
        ),
      );
      final client = await start();
      final items = await client.pages('list_bom_items', {});
      final order = items.singleWhere((r) => r['articleId'] == article.id);
      expect(order['purchaseKnownBaseUnits'], 1);
      expect(order['purchaseUnknownQuantities'], 0);
      expect(order['packsToPurchase'], 1);
      expect(order['orderBaseUnits'], 5);
      expect(order['surplusBaseUnits'], 4);
      final missing = items.singleWhere((r) => r['articleId'] == null);
      expect(missing['purchaseUnknownQuantities'], 1);
      expect(missing.containsKey('orderBaseUnits'), isFalse);
      final parts = await client.pages('list_bom_parts', {});
      expect(parts, [
        {
          'articleId': 'clip',
          'role': 'requiredAccessory',
          'knownPieces': '3',
          'incomplete': false,
        },
      ]);
      final output = jsonEncode([
        items,
        parts,
        await client.pages('list_articles', {}),
      ]);
      expect(output, isNot(contains('874.09')));
      expect(output, isNot(contains('CZK')));
      await client.close();
    },
  );

  test('an auxiliary component can be queried without a BOM row', () async {
    final detached = project.components.first.copyWith(
      articleId: null,
      auxiliaryOnly: true,
    );
    final source = project.copyWith(
      components: [detached, ...project.components.skip(1)],
      mountingLayouts: const [],
      pages:
          project.pages
              .where((s) => s.type != SheetType.cabinetLayout)
              .toList(),
    );
    await file.writeAsString(jsonEncode(source));
    final client = await start();
    final item = (await client.pages('list_components', _component)).single;
    expect(item['auxiliaryOnly'], isTrue);
    expect(item.containsKey('rowKey'), isFalse);
    expect(item.containsKey('articleId'), isFalse);
    final rows = await client.pages('list_bom_items', {});
    for (final row in rows) {
      final linked = await client.pages('list_components', {
        'rowKey': row['rowKey'],
      });
      expect(linked.map((c) => c['componentId']), isNot(contains(detached.id)));
    }
    await client.close();
  });

  test(
    'bridge ends and connector counterparts have stable identities',
    () async {
      final p = contactProject(
        linked: true,
      ).copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(p));
      final client = await start();
      final edge =
          (await client.pages('list_terminal_bridges', {
            'stripId': 'strip',
          })).single;
      expect(edge['chain'], 1);
      expect(edge['a']['componentId'], 'component_a');
      expect(
        edge['b']['terminalId'],
        p.components[1].electrical!.terminals.single.id,
      );
      final pins = await client.pages('list_connector_pins', {});
      expect(pins.map((row) => row['counterpartId']), ['F', 'M']);
      final socket =
          (await client.pages('list_connector_pins', {
            'componentId': 'F',
          })).single;
      expect(socket['counterpartTerminalId'], pins.first['terminalId']);
      expect(socket['wiringOccurrences'], 1);
      await client.call('list_connector_pins', {
        'componentId': 'missing',
      }, 'missing_component');
      await client.close();
    },
  );

  test(
    'through terminals expose two wiring ports and automatic wires',
    () async {
      final strip = terminalProject(const {
        'above': Vec2(400, 150),
        'middle': Vec2(400, 300),
        'below': Vec2(400, 500),
      }).copyWith(id: project.id, revision: 7);
      await file.writeAsString(jsonEncode(strip));
      final client = await start();
      final summary = (await client.pages('list_terminal_strips', {})).single;
      expect(summary['bodies'], 3);
      expect(summary['wireEnds'], 4);
      final levels = await client.pages('list_terminal_levels', {
        'stripId': 'strip',
      });
      final paths = await client.pages('list_physical_connections', {
        'terminalId': levels.first['terminalId'],
      });
      expect(paths, hasLength(1));
      expect([
        paths.single['fromNode']['terminalId'],
        paths.single['toNode']['terminalId'],
      ], contains(levels.first['terminalId']));
      expect(levels.map((l) => l['level']), [1, 1, 1]);
      expect(levels.map((l) => l['occupied']), [1, 2, 1]);
      await client.call('list_terminal_levels', {
        'stripId': 'missing',
      }, 'missing_strip');
      final part =
          (await client.pages('list_components', {
            'stripId': 'strip',
            'terminalNumber': '2',
          })).single;
      final args = {'componentId': part['componentId']};
      final terminal = (await client.pages('list_terminals', args)).single;
      final ports = await client.pages('list_wiring_ports', args);
      expect(ports, hasLength(2));
      expect(ports.map((p) => p['wired']), everyElement(true));
      expect(
        ports.map((p) => p['terminalId']),
        everyElement(terminal['terminalId']),
      );
      final net = {'netId': terminal['netId']};
      expect(await client.pages('list_net_terminals', net), hasLength(3));
      final wires = await client.pages('list_net_wires', net);
      expect(
        wires.map((w) => w['wireId']),
        unorderedEquals(
          AutoConnect.automaticWires(strip.pages.single).map((w) => w.id),
        ),
      );
      expect(wires.map((w) => w['automatic']), everyElement(true));
      final physical = await client.pages('list_physical_connections', net);
      expect(
        physical.map((w) => w['wireId']),
        unorderedEquals(wires.map((w) => w['wireId'])),
      );
      for (final row in physical) {
        expect(row['automatic'], isTrue);
        expect(row['stepCount'], 1);
        expect(row['closed'], isFalse);
        final id = {'wireId': row['wireId']};
        expect(await client.pages('list_physical_connections', id), [row]);
        final targets = await client.pages('list_connection_targets', id);
        expect(targets.map((t) => t['side']), ['from', 'to']);
        expect(
          targets.map((t) => t['endpoint']),
          unorderedEquals([row['from'], row['to']]),
        );
        expect(
          targets.map((t) => t['reachingWireId']),
          everyElement(row['wireId']),
        );
      }
      await client.close();
    },
  );

  test(
    'follow a BOM row to views, ports and net members across sheets',
    () async {
      final client = await start();
      final articles = await client.pages('list_articles', {'assigned': true});
      expect(await client.pages('list_articles', {'assigned': false}), isEmpty);
      final row =
          (await client.pages('list_bom_items', {'represented': true})).single;
      expect(
        row['rowKey'],
        articles.singleWhere(
          (a) => a['articleId'] == 'article_relay',
        )['rowKey'],
      );
      final part =
          (await client.pages('list_components', {
            'rowKey': row['rowKey'],
            'represented': true,
            'designation': '-k1',
          })).single;
      expect(part['componentId'], 'component_relay');
      expect(part['occurrences'], 3);
      expect(part['quantity'], {'unit': 'piece', 'amount': '1'});
      final mounting = (await client.pages('list_mounting', _component)).single;
      expect(mounting['placementId'], part['placementId']);
      expect(mounting['centerMm'], {'x': 65, 'y': 55});
      final refs = await client.pages('list_cross_references', {
        'deviceId': 'dev_coil',
      });
      expect(
        refs,
        await client.pages('list_occurrences', {
          ..._component,
          'exceptDeviceId': 'dev_coil',
        }),
      );
      expect(refs.map((r) => r['mode']), ['wiring', 'reference']);
      final ports = await client.pages('list_wiring_ports', {
        ..._component,
        'terminalId': 'terminal_a1',
      });
      expect(ports.single['wired'], isTrue);
      expect(ports.single['endpoint']['deviceId'], 'dev_coil');
      final terminals = await client.pages('list_terminals', _component);
      expect(terminals, hasLength(4));
      expect(
        terminals.singleWhere((t) => t['designation'] == 'A2'),
        isNot(contains('netId')),
      );
      final pin = terminals.singleWhere(
        (t) => t['terminalId'] == ports.single['terminalId'],
      );
      final net = {'netId': pin['netId']};
      final others = await client.pages('list_net_terminals', {
        ...net,
        'exceptTerminalId': pin['terminalId'],
      });
      expect(others.single['terminalId'], 'terminal_13');
      final wires = await client.pages('list_net_wires', {
        ...net,
        'terminalId': pin['terminalId'],
      });
      expect(wires.single['to'], ports.single['endpoint']);
      expect(wires.single['toNode'], {
        ..._component,
        'terminalId': pin['terminalId'],
      });
      expect(wires.single['automatic'], isFalse);
      final target =
          (await client.pages('list_continuations', {
            'linkId': 'link_signal',
            'fromMarkerId': 'marker_a',
          })).single;
      expect(target['sheetId'], 'sheet_contact');
      expect(target['netId'], pin['netId']);
      await client.close();
    },
  );

  test(
    'functions with and without occurrences can be read separately',
    () async {
      final piece = project.components.first;
      final model = piece.electrical!;
      final extra = model.functions.first.copyWith(
        id: 'free',
        terminalIds: ['terminal_a2'],
      );
      final updated = project.copyWith(
        components: [
          piece.copyWith(
            electrical: model.copyWith(functions: [...model.functions, extra]),
          ),
          ...project.components.skip(1),
        ],
      );
      await file.writeAsString(jsonEncode(updated));
      final client = await start();
      final rows = await client.pages('list_functions', _component);
      expect(rows.map((r) => r['functionId']), [
        'function_coil',
        'function_contact',
        'free',
      ]);
      expect(rows.first['wiringOccurrences'], 1);
      expect(rows.first['referenceOccurrences'], 1);
      final tail = await client.call('list_functions', {
        ..._component,
        'terminalOffset': 1,
      });
      expect((tail['items'] as List).single, {
        ...rows.first,
        'terminalIds': ['terminal_a2'],
        'terminalOffset': 1,
      });
      expect(tail['nextOffset'], 1);
      expect(rows.last, {
        ..._component,
        'name': extra.name,
        'terminalIds': ['terminal_a2'],
        'functionId': 'free',
        'wiringOccurrences': 0,
        'referenceOccurrences': 0,
      });
      expect(
        await client.pages('list_functions', {
          ..._component,
          'represented': false,
        }),
        [rows.last],
      );
      expect(
        await client.pages('list_functions', {
          ..._component,
          'represented': true,
        }),
        rows.take(2),
      );
      await client.close();
    },
  );

  test(
    'unknown identifiers fail while incompatible existing IDs give an empty page',
    () async {
      final client = await start();
      for (final (tool, args, code) in <(String, Json, String)>[
        ('list_components', {'componentId': 'missing'}, 'missing_component'),
        ('list_components', {'stripId': 'missing'}, 'missing_strip'),
        ('list_components', {'articleId': 'missing'}, 'missing_article'),
        ('list_components', {'rowKey': 'missing'}, 'missing_bom_row'),
        ('list_functions', {'componentId': 'missing'}, 'missing_component'),
        (
          'list_occurrences',
          {..._component, 'exceptDeviceId': 'missing'},
          'missing_device',
        ),
        ('list_cross_references', {'deviceId': 'missing'}, 'missing_device'),
        ('list_reference_rows', {'deviceId': 'missing'}, 'missing_device'),
        ('list_mounting', {'componentId': 'missing'}, 'missing_component'),
        ('list_terminals', {'componentId': 'missing'}, 'missing_component'),
        (
          'list_wiring_ports',
          {..._component, 'terminalId': 'missing'},
          'missing_terminal',
        ),
        (
          'list_net_terminals',
          {..._net, 'exceptTerminalId': 'missing'},
          'missing_terminal',
        ),
        (
          'list_net_wires',
          {..._net, 'terminalId': 'missing'},
          'missing_terminal',
        ),
        ('list_net_terminals', {'netId': 'terminal_a1'}, 'missing_net'),
        ('list_net_wires', {'netId': 'missing'}, 'missing_net'),
        ('list_connection_targets', {'wireId': 'missing'}, 'missing_wire'),
        ('list_physical_connections', {'wireId': 'missing'}, 'missing_wire'),
        ('list_physical_connections', {'netId': 'missing'}, 'missing_net'),
        ('list_continuations', {'linkId': 'missing'}, 'missing_link'),
        ('list_continuations', {'fromMarkerId': 'missing'}, 'missing_marker'),
        (
          'get_net',
          {
            'endpoint': {
              'kind': 'corner',
              'cornerId': 'missing',
              'portId': 'a',
            },
          },
          'missing_corner',
        ),
        (
          'get_net',
          {
            'endpoint': {
              'kind': 'symbol',
              'deviceId': 'missing',
              'portId': 'a1',
            },
          },
          'missing_device',
        ),
        (
          'get_net',
          {
            'endpoint': {
              'kind': 'symbol',
              'deviceId': 'dev_coil',
              'portId': 'missing',
            },
          },
          'missing_port',
        ),
        (
          'get_net',
          {
            'endpoint': {'kind': 'continuation', 'markerId': 'missing'},
          },
          'missing_marker',
        ),
      ]) {
        await client.call(tool, args, code);
      }
      for (final (tool, args) in <(String, Json)>[
        ('list_components', {..._component, 'articleId': 'article_material'}),
        ('list_functions', {'componentId': 'material_run'}),
        ('list_occurrences', {'componentId': 'material_run'}),
        (
          'list_wiring_ports',
          {'componentId': 'material_spare', 'terminalId': 'terminal_a1'},
        ),
        ('list_net_wires', {..._net, 'terminalId': 'terminal_a2'}),
        (
          'list_continuations',
          {'linkId': 'link_earth', 'fromMarkerId': 'marker_a'},
        ),
        (
          'get_net',
          {
            'sheetId': 'sheet_contact',
            'endpoint': {
              'kind': 'symbol',
              'deviceId': 'dev_coil',
              'portId': 'a1',
            },
          },
        ),
      ]) {
        expect(await client.pages(tool, args), isEmpty, reason: tool);
      }
      await client.close();
    },
  );

  test(
    'net pages use full designation and endpoint IDs across reordered sheets',
    () async {
      final client = await start();
      final expected = await client.pages('get_net', {
        'designation': 'SIGNAL-A',
      });
      await client.close();
      await file.writeAsString(
        jsonEncode(project.copyWith(pages: project.pages.reversed.toList())),
      );
      final reordered = await start();
      expect(
        await reordered.pages('get_net', {'designation': '-K1:A1'}),
        expected,
      );
      expect(expected.map((p) => p['designation']), [
        '-K1:13',
        '-K1:A1',
        'SIGNAL-A',
        'SIGNAL-A',
      ]);
      expect(expected.skip(2).map((p) => p['endpoint']['markerId']), [
        'marker_a',
        'marker_b',
      ]);
      await reordered.close();
    },
  );

  test(
    'wire numbers are fixed across pages, filters and both locales',
    () async {
      const tool = 'preview_wire_numbering';
      const fixed = {'wireId': 'wire_contact', 'number': 'W010'};
      const options = {
        'start': 10,
        'step': 10,
        'prefix': 'W',
        'digits': 3,
        'fixed': [fixed],
        'reserved': ['W020'],
      };
      final before = await file.readAsBytes();
      for (final language in ['cs', 'en']) {
        final client = await start(language: language);
        final list = await client.send('tools/list');
        final schema =
            (list['tools'] as List).singleWhere(
              (t) => t['name'] == tool,
            )['inputSchema']['properties'];
        expect(schema['fixed']['maxItems'], WireNumbering.maxInputs);
        expect(schema['fixed']['items']['additionalProperties'], isFalse);
        expect(schema['fixed']['items']['required'], ['wireId', 'number']);
        expect(
          schema['reserved']['items']['maxLength'],
          WireNumbering.maxNumber,
        );
        expect(schema['digits']['maximum'], WireNumbering.maxDigits);
        final first = await client.call(tool, {...options, 'limit': 1});
        final coil = (first['items'] as List).single;
        expect(coil['number'], 'W030');
        expect(coil['fixed'], isFalse);
        expect(coil['firstWireId'], 'wire_coil');
        expect(coil['closed'], isFalse);
        expect(coil['stepCount'], 1);
        expect(first['nextOffset'], 1);
        final second = await client.call(tool, {
          ...options,
          'offset': 1,
          'limit': 1,
        });
        final automatic = (second['items'] as List).single;
        expect(automatic['firstWireId'], startsWith('@auto:'));
        expect(automatic['number'], 'W040');
        expect(second['nextOffset'], 2);
        final third = await client.call(tool, {
          ...options,
          'offset': 2,
          'limit': 1,
        });
        final contact = (third['items'] as List).single;
        expect(contact['number'], 'W010');
        expect(contact['fixed'], isTrue);
        expect(contact['firstWireId'], 'wire_contact');
        expect(third, isNot(contains('nextOffset')));
        expect(
          await client.pages(tool, {...options, 'sheetId': 'sheet_control'}),
          [coil, automatic],
        );
        expect(
          await client.pages(tool, {...options, 'sheetId': 'sheet_contact'}),
          [contact],
        );
        expect(
          (await client.pages(tool, {
            'sheetId': 'sheet_contact',
          })).single['number'],
          '3',
        );
        final pinned = await client.pages(tool, {
          'fixed': [
            {'wireId': automatic['firstWireId'], 'number': '1'},
          ],
        });
        expect(pinned.map((row) => row['number']), ['2', '1', '3']);
        final error = await client.call(tool, {
          ...options,
          'reserved': ['W010'],
        }, 'wire_number_in_use');
        expect(error['message'], Msg.wireNumberInUse('W010').render(language));
        await client.call(tool, {
          'fixed': [fixed, fixed],
        }, 'duplicate_wire_target');
        await client.call(tool, {
          'fixed': [
            {'wireId': 'missing', 'number': '1'},
          ],
        }, 'missing_wire');
        await client.call(tool, {'sheetId': 'missing'}, 'missing_sheet');
        final composed = await client.call(tool, {'prefix': ' Z\u030C '});
        expect(composed['items'][0]['number'], 'Ž1');
        await client.call(tool, {'prefix': 'Α'}, 'invalid_numbering');
        await client.call(tool, {
          'scope': 'potentialKind',
          'fields': ['counter'],
        }, 'invalid_numbering');
        for (final args in [
          {'digits': 13},
          {'start': 0},
          {'step': 0.5},
          {'prefix': 'W\n'},
          {
            'reserved': [''],
          },
          {
            'reserved': ['a,b'],
          },
          {'reserved': List.filled(1001, '0')},
          {'fixed': 'x'},
          {
            'fixed': [
              {'number': '1'},
            ],
          },
          {
            'fixed': [
              {'wireId': 'wire_coil', 'number': 1},
            ],
          },
          {
            'fixed': [
              {...fixed, 'extra': true},
            ],
          },
          {
            'fixed': [
              {...fixed, 'wireId': 'bad id'},
            ],
          },
          {
            'fixed': [
              {...fixed, 'number': 'ä' * 65},
            ],
          },
        ]) {
          await client.call(tool, args, 'invalid_schema');
        }
        await client.close();
      }
      expect(await file.readAsBytes(), before);
    },
  );

  test(
    'printed numbers and unrelated continuations return all candidates over stdio',
    () async {
      final p = numberedCollision();
      await file.writeAsString(jsonEncode(p));
      final client = await start(revision: p.revision);
      final ambiguous = await client.call('get_net', {
        'designation': '1',
      }, 'ambiguous_port');
      expect(ambiguous['candidates'], [
        const ContinuationRef(markerId: 'm2').toJson(),
      ]);
      expect(
        (ambiguous['wireCandidates'] as List).map((w) => w['wireId']),
        unorderedEquals(['w0', 'w1']),
      );
      final wires = await client.call('get_net', {
        'wireNumber': '01',
      }, 'ambiguous_port');
      expect(wires['wireCandidates'], ambiguous['wireCandidates']);
      expect(wires['candidates'], isEmpty);
      for (final n in [0, 1]) {
        final match = await client.call('get_net', {
          'wireNumber': '1',
          'sheetId': 'sheet$n',
          'series': p.id,
        });
        expect(match['wireMatch']['wireId'], 'w$n');
        expect(match['wireMatch']['wireIds'], ['w$n']);
        expect(match['wireMatch']['storedNumber'], '1');
        expect(match['items'], isNotEmpty);
        expect(
          match['items'],
          (await client.call('get_net', {
            'designation': '1',
            'sheetId': 'sheet$n',
          }))['items'],
        );
      }
      await client.call('get_net', {
        'wireNumber': '1',
        'series': 'missing',
      }, 'missing_wire');
      await client.call('get_net', {
        'wireNumber': '1',
        'sheetId': 'sheet2',
      }, 'missing_wire');
      final other = await client.call('get_net', {'designation': '02'});
      expect(other['wireMatch']['wireId'], 'w2');
      expect(
        other['items'],
        (await client.call('get_net', {
          'designation': '1',
          'sheetId': 'sheet2',
        }))['items'],
      );
      await client.close();
    },
  );

  test(
    'all query tools reject unadvertised fields and stale or invalid arguments',
    () async {
      final client = await start();
      for (final MapEntry(key: name, value: args) in _reads.entries) {
        await client.call(name, {...args, 'op': 'undo'}, 'invalid_schema');
        await client.call(name, {...args, 'baseRevision': 8}, 'stale_revision');
        await client.call(name, {...args, 'limit': 51}, 'invalid_schema');
        if (args.isNotEmpty) {
          await client.call(name, {}, 'invalid_schema');
          await client.call(name, {
            args.keys.single: 'bad id',
          }, 'invalid_schema');
        }
      }
      for (final args in [
        {'severity': null},
        {'severity': 'ERROR'},
        {'code': 'a' * 129},
        {'sheetId': ''},
        {'severity': 0},
        {'offset': 0.1},
      ]) {
        await client.call('list_findings', args, 'invalid_schema');
      }
      await client.call('list_findings', {
        'sheetId': 'unknown',
      }, 'missing_sheet');
      for (final args in [
        {'represented': 'true'},
        {'rowKey': 'x\u0000'},
        {'stripId': null},
        {'designation': 'x' * 4097},
        {'terminalNumber': '1' * 65},
      ]) {
        await client.call('list_components', args, 'invalid_schema');
      }
      await client.close();
    },
  );

  test(
    'the overlap cap yields a localized tool error and leaves validation available',
    () async {
      final dense = denseMountingProject().copyWith(
        id: project.id,
        revision: 7,
      );
      await file.writeAsString(jsonEncode(dense));
      for (final language in ['cs', 'en']) {
        final client = await start(language: language);
        final error = await client.call('list_findings', {
          'limit': 1,
        }, 'limit_exceeded');
        expect(error['message'], Msg.tooManyOverlaps('plate').render(language));
        final preview = await client.call('preview_actions', {
          'baseRevision': 7,
          'actions': [
            {'op': 'validate'},
          ],
        }, 'limit_exceeded');
        expect(preview['valid'], isFalse);
        expect(preview['message'], error['message']);
        expect((await client.call('validate'))['valid'], isTrue);
        await client.close();
      }
    },
  );

  test(
    'byte-limited component pages resume at the first unsent item',
    () async {
      final path = List.filled(16, '界' * 64);
      final structure = StructureContext(
        functionPath: path,
        locationPath: path,
        productPath: path,
      );
      final large = project.copyWith(
        components: [
          ...project.components,
          for (var i = 0; i < 50; i++)
            Component(
              id: 'id$i',
              reference: ComponentReference(
                context: structure,
                localDesignation: 'Q$i',
              ),
            ),
        ],
      );
      await file.writeAsString(jsonEncode(large));
      final client = await start();
      final args = {'limit': 50, 'represented': false};
      final first = await client.call('list_components', args);
      final offset = first['nextOffset'] as int;
      expect(offset, inInclusiveRange(1, 49));
      expect(first['items'], hasLength(offset));
      final next = await client.call('list_components', {
        ...args,
        'offset': offset,
      });
      final rows = [...first['items'] as List, ...next['items'] as List];
      expect(
        rows.map((r) => r['componentId']),
        ProjectQueries(large)
            .components(
              represented: false,
              window: const QueryWindow(limit: 100),
            )
            .items
            .map((r) => r.componentId),
      );
      expect(next, isNot(contains('nextOffset')));
      await client.close();
    },
  );

  test(
    'large designations shorten a page without skipping any sheets',
    () async {
      final path = List.filled(16, '界' * 64);
      final structure = StructureContext(
        functionPath: path,
        locationPath: path,
        productPath: path,
      );
      final sheets = [
        for (var i = 0; i < 50; i++)
          Sheet(id: 's$i', number: '$i', name: 'S$i', structure: structure),
      ];
      await file.writeAsString(jsonEncode(project.copyWith(pages: sheets)));
      final client = await start();
      final first = await client.call('list_sheets', {'limit': 50});
      final offset = first['nextOffset'] as int;
      expect(offset, inInclusiveRange(1, 49));
      final next = await client.call('list_sheets', {
        'offset': offset,
        'limit': 50,
      });
      final rows = [
        ...first['items'] as List<Object?>,
        ...next['items'] as List<Object?>,
      ];
      expect(
        rows.cast<Json>().map((row) => row['id']),
        sheets.map((s) => s.id),
      );
      await client.close();
    },
  );

  test(
    'pipelined calls honour cancellation and preserve the other request IDs',
    () async {
      final client = await start();
      final messages = [
        for (var id = 0; id < 16; id++) ...[
          {
            'jsonrpc': '2.0',
            'id': id,
            'method': 'tools/call',
            'params': {'name': 'project_info', '_meta': _meta},
          },
          if (id == 1)
            {
              'jsonrpc': '2.0',
              'method': 'notifications/cancelled',
              'params': {'requestId': id},
            },
        ],
      ];
      client.process.stdin.writeln(messages.map(jsonEncode).join('\n'));
      for (var id = 0; id < 16; id++) {
        if (id == 1) continue;
        expect((await client.receive())['id'], id);
      }
      await client.close();
    },
  );

  test(
    'tool integers accept integral decimals within the advertised bounds',
    () async {
      final client = await start();
      final page = await client.call('list_sheets', {
        'limit': 1.0,
        'offset': 1.0,
        'baseRevision': 7.0,
      });
      expect(page['limit'], isA<int>());
      expect(page['offset'], isA<int>());
      expect(page['items'], hasLength(1));
      expect(page['items'][0]['id'], project.pages[1].id);
      await client.call('project_info', {
        'baseRevision': 8.0,
      }, 'stale_revision');
      for (final name in ['limit', 'offset', 'baseRevision']) {
        for (final value in [1.1, -1.0, null, true, '1', 1e30]) {
          await client.call('list_sheets', {name: value}, 'invalid_schema');
        }
      }
      await client.call('list_sheets', {'limit': 51.0}, 'invalid_schema');
      expect(
        () => jsonInteger({'revision': 7.0}, 'revision'),
        throwsA(isA<EcadException>()),
      );
      await client.close();
    },
  );

  test('a large offset stops at the end of each collection', () async {
    final client = await start();
    for (final name in [
      'list_sheets',
      'get_sheet',
      'list_ports',
      'get_net',
      ..._reads.keys,
      'validate',
      'describe_actions',
    ]) {
      final page = await client.call(name, {
        ...?_reads[name],
        'offset': ProjectLimits.maxRevision.toDouble(),
        if (name == 'get_sheet') 'sheetId': project.pages.first.id,
        if (name == 'get_net') 'designation': 'PE',
      });
      expect(page['items'], isEmpty);
      expect(page, isNot(contains('nextOffset')));
    }
    await client.close();
  });

  test('tool strings count Unicode characters and exclude NUL', () async {
    final client = await start();
    for (final name in ['list_components', 'get_net']) {
      await client.call(name, {'designation': '\u0085'}, 'invalid_schema');
    }
    await client.call('get_net', {'designation': '😀' * 4096}, 'invalid_port');
    await client.call('get_net', {
      'designation': '😀' * 4097,
    }, 'invalid_schema');
    await client.call('get_net', {
      'designation': 'bad\u0000name',
    }, 'invalid_schema');
    await client.call('get_sheet', {
      'sheetId': 'bad\u0000id',
    }, 'invalid_schema');
    await client.call('get_net', {
      'endpoint': {'kind': 'continuation', 'markerId': 'bad\u0000id'},
    }, 'invalid_schema');
    await client.close();
  });

  test('modern calls are self-contained and use one snapshot', () async {
    final client = await start();
    final info = await client.call('project_info');
    await file.writeAsString('{}');
    final discover = await client.send('server/discover');
    expect(discover['supportedVersions'], contains('2026-07-28'));
    expect(discover['capabilities'], {'tools': <String, Object>{}});
    expect(
      (await client.send('tools/list'))['tools'],
      hasLength(16 + _reads.length),
    );
    final error = await client.send('tools/list', {
      '_meta': {..._meta, 'io.modelcontextprotocol/protocolVersion': 'unknown'},
    }, -32022);
    expect(error['data']['requested'], 'unknown');
    await client.send('tools/list', {'_meta': <String, Object>{}}, -32602);
    expect(await client.call('project_info'), info);
    await client.close();
    expect(await file.readAsString(), '{}');
  });

  test(
    'stdio allocates one shared series for a selection larger than 64 KiB',
    () async {
      final components = <Component>[];
      final sheets = <Sheet>[];
      final ids = <String>[];
      for (var n = 0; n < 100; n++) {
        final devices = <Device>[];
        for (var i = 0; i < 21; i++) {
          final id = newId('component');
          final name = i == 20 ? 'K${n * 2 + 1}' : 'K${3000 + n * 20 + i}';
          final part = createBuiltinComponent(
            componentId: id,
            deviceId: 'dev_${n}_$i',
            kind: DeviceKind.coil,
            designation: name,
            position: Vec2(120 + (i ~/ 7) * 280, 100 + (i % 7) * 86),
          );
          components.add(
            part.component.copyWith(
              designation: null,
              reference: ComponentReference(localDesignation: name),
            ),
          );
          devices.add(part.device);
          if (i != 20) ids.add(id);
        }
        sheets.add(
          Sheet(
            id: 'page$n',
            name: 'Electrical',
            number: '${n + 1}',
            devices: devices,
          ),
        );
      }
      final book = EcadProject(
        id: project.id,
        name: 'Selection',
        revision: project.revision,
        pages: sheets,
        components: components,
      );
      await file.writeAsString(jsonEncode(book));
      final client = await start();
      final args = {'componentIds': ids, 'baseRevision': 7, 'limit': 1};
      expect(utf8.encode(jsonEncode(args)).length, greaterThan(64 * 1024));
      for (final index in [0, 1, 1999]) {
        final page = await client.call('preview_device_numbering', {
          ...args,
          'offset': index,
        });
        final row = (page['items'] as List).single;
        expect(row['componentId'], ids[index]);
        expect(row['after'], index == 1999 ? '-K2100' : '-K${(index + 1) * 2}');
        expect(page['nextOffset'], index == 1999 ? null : index + 1);
      }
      final stream = client.process.stdin;
      for (final request in [
        {
          'method': 'tools/call',
          'params': {'name': 'list_sheets', 'arguments': args},
        },
        {
          'method': 'tools/call',
          'params': {
            'name': 'preview_device_numbering',
            'arguments': args,
            'extra': 'a' * 65537,
          },
        },
        {
          'method': 'tools/call',
          'params': {
            'name': 'preview_device_numbering',
            'arguments': args,
            'extra': 'a' * (3 * 1024 * 1024),
          },
        },
      ]) {
        stream.writeln(jsonEncode({'jsonrpc': '2.0', 'id': 10, ...request}));
        final response = await client.receive();
        expect(response['error']['data']['code'], 'limit_exceeded');
      }
      expect((await client.call('project_info'))['revision'], 7);
      await client.close();
    },
  );

  test(
    'recover after malformed, oversized, unknown and out-of-scope requests',
    () async {
      final other = await File(
        '${directory.path}/other.oecad',
      ).writeAsString('private contents');
      final client = await start();
      final input = client.process.stdin;
      input.writeln('{');
      input.add([0xff, 10]);
      input.writeln('[]');
      input.write('x' * 65537);
      input.writeln('{"jsonrpc":"2.0","id":9,"method":"ping"}');
      for (final code in [-32700, -32700, -32600, -32600]) {
        final reply = await client.receive();
        expect(reply['id'], isNull);
        expect(reply['error']['code'], code);
      }
      await client.send('apply', {}, -32601);
      await client.send('tools/call', {'name': 'insert_device'}, -32602);
      await client.send('tools/call', {
        'name': 'validate',
        'arguments': <Object>[],
      }, -32602);
      await client.send('tools/call', {
        'name': 'validate',
        'path': other.path,
      }, -32602);
      for (final args in [
        {'path': other.path},
        {'offset': -1},
        {'limit': 0},
        {'limit': 51},
        {'offset': 0.5},
      ]) {
        final error = await client.call('list_sheets', args, 'invalid_schema');
        expect(error.toString(), isNot(contains('private contents')));
      }
      await client.call('get_net', {
        'endpoint': <String, Object>{},
        'designation': 'PE',
      }, 'invalid_schema');
      await client.call('get_net', {'designation': 'absent'}, 'invalid_port');
      await client.call('get_net', {
        'endpoint': {
          'kind': 'continuation',
          'markerId': 'marker_a',
          'path': other.path,
        },
      }, 'invalid_schema');
      await client.call('get_sheet', {'sheetId': 'missing'}, 'missing_sheet');
      await client.call('validate', {'baseRevision': 6}, 'stale_revision');
      expect(
        (await client.call('list_sheets', {'offset': 5}))['items'],
        isEmpty,
      );
      await client.close();
      expect(await other.readAsString(), 'private contents');
    },
  );

  test(
    'validate identifies every invalid function terminal and port in both languages',
    () async {
      final piece = project.components.first;
      final model = piece.electrical!;
      final page = project.pages[1];
      final reference = page.devices.last;
      final symbol = reference.symbol as BuiltinSymbolSpec;
      final invalid = project.copyWith(
        components: [
          piece.copyWith(
            electrical: model.copyWith(
              functions: [
                model.functions.first.copyWith(
                  terminalIds: [
                    ...model.functions.first.terminalIds,
                    'missing_one',
                    'missing_two',
                  ],
                ),
                ...model.functions.skip(1),
              ],
            ),
          ),
          ...project.components.skip(1),
        ],
        pages: [
          project.pages.first,
          page.copyWith(
            devices: [
              page.devices.first,
              reference.copyWith(
                symbol: symbol.copyWith(
                  bindings: {'a1': 'wrong_one', 'a2': 'wrong_two'},
                ),
              ),
            ],
          ),
          ...project.pages.skip(2),
        ],
      );
      await file.writeAsString(jsonEncode(invalid));
      for (final language in ['cs', 'en']) {
        final client = await start(language: language);
        final rows = await client.pages('validate');
        final errors = rows.where(
          (r) =>
              r['code'] == 'invalid_function_terminals' ||
              r['code'] == 'invalid_port_binding',
        );
        expect(
          errors.map((r) => r['parameters']),
          unorderedEquals([
            {'terminalId': 'missing_one'},
            {'terminalId': 'missing_two'},
            {'terminalId': 'wrong_one', 'portId': 'a1'},
            {'terminalId': 'wrong_two', 'portId': 'a2'},
          ]),
        );
        for (final row in errors) {
          expect(row['functionId'], reference.functionId);
          expect(row['componentId'], piece.id);
          final terminal = row['parameters']['terminalId'] as String;
          final port = row['parameters']['portId'] as String?;
          if (port != null) {
            expect(row['deviceId'], reference.id);
            expect(row['sheetId'], page.id);
          }
          final text =
              port == null
                  ? Msg.unknownFunctionTerminal(terminal)
                  : Msg.invalidFunctionPortBinding(port, terminal);
          expect(row['message'], text.render(language));
        }
        await client.close();
      }
    },
  );

  test(
    'validate reports structural errors even when the editor cannot open a project',
    () async {
      final invalid = project.copyWith(
        pages: [...project.pages, project.pages.first],
      );
      await file.writeAsString(jsonEncode(invalid));
      final client = await start();
      final code = ProjectFindings(invalid).structuralErrors.first.code;
      await client.call('list_findings', {}, code);
      await client.call('list_components', {}, code);
      final preview = await client.call('preview_actions', {
        'baseRevision': 7,
        'actions': [
          {'op': 'insert_device', 'kind': 'fuse'},
        ],
      }, code);
      expect(preview['valid'], isFalse);
      final result = await client.call('validate');
      expect(result['valid'], isFalse);
      expect(
        result['items'],
        validateProject(invalid).map((d) => d.toJson()).toList(),
      );
      await client.close();
    },
  );
}
