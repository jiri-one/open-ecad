// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:ecad_core/src/mcp/channel.dart' show channelName;
import 'package:ecad_core/src/mcp/unix_socket.dart' show unixChannelDirectory;
import 'package:ecad_core/src/mcp/windows_pipe.dart' show connectPipe;
import 'package:test/test.dart';

import 'cli_support.dart';
import 'mcp_outputs.dart';
import 'contact_image_fixture.dart';
import 'single_line_fixture.dart';
import 'support.dart' show syntheticDevice, syntheticProject;

typedef Json = Map<String, dynamic>;

class _Client {
  _Client(this.process)
    : lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
      errors = process.stderr.transform(utf8.decoder).join();
  final Process process;
  final StreamIterator<String> lines;
  final Future<String> errors;
  int _id = 0;
  McpOutputs? outputs;

  Future<Json> send(String method, [Json params = const {}]) async {
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': ++_id,
        'method': method,
        'params': {
          '_meta': {
            'io.modelcontextprotocol/protocolVersion': '2026-07-28',
            'io.modelcontextprotocol/clientCapabilities': <String, Object>{},
            'io.modelcontextprotocol/clientInfo': {
              'name': 'Test editor',
              'version': '1',
            },
          },
          ...params,
        },
      }),
    );
    if (!await lines.moveNext().timeout(const Duration(seconds: 12))) {
      throw StateError('MCP terminated before replying');
    }
    final reply = jsonDecode(lines.current) as Json;
    if (reply['id'] != _id) throw StateError('Unexpected response ID');
    return reply;
  }

  Future<Json> tool(String name, [Json args = const {}]) async {
    final reply = await send('tools/call', {'name': name, 'arguments': args});
    if (reply['error'] != null) throw StateError('Unexpected RPC error');
    final result = reply['result'] as Json;
    final data = result['structuredContent'] as Json;
    outputs?.check(name, data);
    if (result['isError'] != data.containsKey('code')) {
      throw StateError('Inconsistent error flag');
    }
    return data;
  }

  Future<void> stop() async {
    await process.stdin.close();
    final code = await process.exitCode.timeout(const Duration(seconds: 10));
    if (code != 0 || (await errors).isNotEmpty) {
      throw StateError('MCP exited abnormally');
    }
    await lines.cancel();
  }
}

EcadProject _empty() => EcadProject(
  id: 'board',
  name: 'Board',
  pages: [Sheet(id: 'sheet', name: 'Power', number: '1')],
);

Json _key(Json status) => {
  'documentId': status['documentId'],
  'sessionId': status['sessionId'],
  'requestId': 'edit-1',
};

Json _batch(Json status) => {
  ..._key(status),
  'sheetId': 'sheet',
  'baseRevision': status['revision'],
  'issuedAt': status['now'],
  'selectedDeviceIds': <String>[],
  'actions': [
    {'op': 'insert_device', 'kind': 'fuse'},
    {'op': 'insert_device', 'kind': 'lamp'},
  ],
};

void main() {
  late ProjectEngine engine;
  late McpSession session;
  late DateTime time;
  late bool busy;
  late Json status;

  setUp(() async {
    engine = ProjectEngine(_empty());
    busy = false;
    time = DateTime.utc(2026, 1, 1);
    session = McpSession(
      current: () => engine.project,
      busy: () => busy,
      changed: () {},
      clock: () => time,
    );
    addTearDown(session.close);
    status = await session.call('editor_status', {});
  });

  test(
    'a report template stays pending until approval and undoes in one step',
    () async {
      final initial = DemoProject.create().copyWith(id: engine.project.id);
      engine = ProjectEngine(initial);
      const id = 'sheet_components';
      const action = {
        'op': 'set_report_template',
        'template': {
          'columns': [
            {'field': 'device', 'header': 'ID', 'width': 20},
            {'field': 'quantity', 'alignment': 'right'},
          ],
          'groupBy': 'location',
          'totals': true,
        },
      };
      final change = {
        ..._batch(status),
        'sheetId': id,
        'actions': [action],
      };
      final invalid = await session.call('propose_actions', {
        ...change,
        'requestId': 'mixed',
        'actions': [action, action],
      });
      expect(invalid['code'], 'invalid_schema');
      final overflowing = await session.call('propose_actions', {
        ...change,
        'requestId': 'overflow',
        'actions': [
          {
            'op': 'set_report_template',
            'template': {
              'columns': [
                {'field': 'device', 'header': 'W\n' * 59},
              ],
            },
          },
        ],
      });
      expect(
        overflowing['code'],
        'invalid_report_layout',
        reason: '$overflowing',
      );
      expect(session.pending, isNull);
      final proposed = await session.call('propose_actions', change);
      expect(proposed['status'], 'pending', reason: '$proposed');
      expect(engine.canUndo, isFalse);
      final pending = session.pending!;
      expect(pending.plan.commands.single, isA<UpdateSheet>());
      expect(
        pending.after.sheetById(id)!.report!.template!.toJson(),
        action['template'],
      );
      expect(
        session.approve(pending, () {
          engine.execute(
            pending.plan.commands,
            expectedRevision: pending.before.revision,
          );
          return true;
        }),
        isTrue,
      );
      expect(engine.undoHistory, hasLength(1));
      expect(
        (await session.call('list_report_rows', {'sheetId': id}))['fields'],
        ['device', 'quantity'],
      );
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(initial), isTrue);
    },
  );

  test(
    'a proposed insertion cannot change a locked component report',
    () async {
      final initial = _empty();
      engine = ProjectEngine(
        initial.copyWith(
          pages: [
            ...initial.pages,
            Sheet(
              id: 'report',
              number: 'R1',
              name: 'Report',
              type: SheetType.billOfMaterials,
              locked: true,
              report: const BomTableSpec(kind: BomReportKind.components),
            ),
          ],
        ),
      );
      final result = await session.call('propose_actions', _batch(status));
      expect(result['code'], 'locked_sheet', reason: '$result');
      expect(result['message'], contains('R1'));
      expect(session.pending, isNull);
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'requires an explicit target, current session, fresh time and an edit',
    () async {
      final batch = _batch(status);
      for (final (patch, code) in <(Json, String)>[
        ({'documentId': 'other'}, 'wrong_session'),
        ({'sessionId': 'other'}, 'wrong_session'),
        ({'baseRevision': 1}, 'stale_revision'),
        ({'issuedAt': status['now'] - 120000}, 'expired'),
        ({'issuedAt': status['now'] + 5001}, 'expired'),
        ({'sheetId': 'other'}, 'missing_sheet'),
        (
          {
            'selectedDeviceIds': ['missing'],
          },
          'missing_device',
        ),
        (
          {
            'selectedDeviceIds': ['a', 'a'],
          },
          'invalid_schema',
        ),
        ({'path': 'file'}, 'invalid_schema'),
        (
          {
            'actions': List.filled(21, {'op': 'insert_device', 'kind': 'fuse'}),
          },
          'invalid_schema',
        ),
        for (final op in ['undo', 'redo', 'validate'])
          (
            {
              'actions': [
                {'op': op},
              ],
            },
            'invalid_schema',
          ),
        (
          {
            'actions': ['a' * 65536],
          },
          'limit_exceeded',
        ),
      ]) {
        final result = await session.call('propose_actions', {
          ...batch,
          ...patch,
        });
        expect(result['code'], code, reason: '$patch → $result');
      }
      for (final field in batch.keys) {
        final result = await session.call(
          'propose_actions',
          {...batch}..remove(field),
        );
        expect(result['code'], 'invalid_schema', reason: field);
      }
      expect(session.pending, isNull);
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'busy or pending work wins and a replay cannot replace the proposal',
    () async {
      busy = true;
      final batch = _batch(status);
      expect(
        (await session.call('propose_actions', batch))['code'],
        'editor_busy',
      );
      busy = false;
      expect(
        (await session.call('propose_actions', batch))['status'],
        'pending',
      );
      final first = session.pending!;
      expect(
        (await session.call(
          'propose_actions',
          Map.fromEntries(batch.entries.toList().reversed),
        ))['status'],
        'pending',
      );
      expect(
        (await session.call('propose_actions', {
          ...batch,
          'sheetId': 'other',
        }))['code'],
        'duplicate_request',
      );
      final second = {...batch, 'requestId': 'next'};
      expect(
        (await session.call('propose_actions', second))['code'],
        'editor_busy',
      );
      expect(session.pending, same(first));
      session.reject(first);
      expect(
        (await session.call('propose_actions', batch))['status'],
        'rejected',
      );
      expect(
        (await session.call('propose_actions', second))['status'],
        'pending',
      );
      expect(session.approve(first, () => fail('old approval')), isFalse);
      time = time.add(const Duration(minutes: 2));
      expect(
        session.approve(session.pending!, () => fail('expired approval')),
        isFalse,
      );
      expect(
        (await session.call('propose_actions', second))['status'],
        'expired',
      );
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'edit, undo and redo invalidate pending operations and keep the live ID',
    () async {
      for (var i = 0; i < 3; i++) {
        final batch = {..._batch(status), 'requestId': 'edit-$i'};
        expect(
          (await session.call('propose_actions', batch))['status'],
          'pending',
        );
        final proposal = session.pending!;
        switch (i) {
          case 0:
            engine.execute(proposal.plan.commands);
          case 1:
            expect(engine.undo(), isTrue);
          case 2:
            expect(engine.redo(), isTrue);
        }
        expect(
          session.approve(proposal, () => fail('stale approval')),
          isFalse,
        );
        expect(
          (await session.call('propose_actions', batch))['code'],
          'stale_revision',
        );
        final read = await session.call('project_info', {});
        expect(read['sessionId'], status['sessionId']);
        expect(read['revision'], i + 1);
        status = await session.call('editor_status', {});
      }
    },
  );

  test(
    'live reference rows follow contact settings and undo without proposals',
    () async {
      final seed = contactProject(image: null);
      engine.execute([
        AddComponent(seed.components.single),
        for (final (i, sheet) in seed.pages.indexed)
          AddSheet(sheet.copyWith(number: '${i + 2}')),
      ], expectedRevision: 0);
      Future<List<String>> kinds(int revision) async {
        final result = await session.call('list_reference_rows', {
          'deviceId': 'dev_coil',
          'baseRevision': revision,
        });
        expect(result['sessionId'], status['sessionId']);
        expect(result['revision'], revision);
        final rows = (result['items'] as List).cast<Json>();
        expect(
          rows,
          ProjectQueries(engine.project).referenceRows('dev_coil').toList(),
        );
        expect(session.pending, isNull);
        return [for (final row in rows) row['kind'] as String];
      }

      expect(await kinds(1), List.filled(5, 'text'));
      engine.execute(const [
        SetReferenceSettings(
          ReferenceSettings(
            showReferences: false,
            automaticContactImages: true,
          ),
        ),
      ], expectedRevision: 1);
      expect(await kinds(2), List.filled(5, 'mirror'));
      final stale = await session.call('list_reference_rows', {
        'deviceId': 'dev_coil',
        'baseRevision': 1,
      });
      expect(stale['code'], 'stale_revision');
      expect(engine.undo(), isTrue);
      expect(await kinds(3), List.filled(5, 'text'));
      expect(engine.undoHistory, hasLength(1));
    },
  );

  test('failed approval and revocation leave history unchanged', () async {
    await session.call('propose_actions', _batch(status));
    expect(session.approve(session.pending!, () => false), isFalse);
    expect(
      (await session.call('proposal_status', _key(status)))['status'],
      'failed',
    );
    await session.call('propose_actions', {
      ..._batch(status),
      'requestId': 'second',
    });
    final pending = session.pending!;
    session.close();
    expect(session.approve(pending, () => fail('disconnected')), isFalse);
    expect((await session.call('editor_status', {}))['code'], 'disconnected');
    expect(engine.canUndo, isFalse);
  });

  test('rate limit recovers after a minute', () async {
    for (int i = 1; i < 120; i++) {
      await session.call('editor_status', {});
    }
    expect((await session.call('editor_status', {}))['code'], 'rate_limited');
    time = time.add(const Duration(minutes: 1));
    expect((await session.call('editor_status', {}))['status'], 'connected');
  });

  test('large live previews keep dispatching editor events', () async {
    final project = syntheticProject(
      id: engine.project.id,
      name: 'Fuses',
      pages: [
        for (var i = 0; i < 100; i++)
          Sheet(
            id: 's$i',
            name: 'Panel $i',
            number: '${i + 1}',
            devices: [
              for (var j = 0; j < 21; j++)
                syntheticDevice(
                  id: 'F${i}_$j',
                  kind: DeviceKind.fuse,
                  position: Vec2(100.0 + 130 * (j % 7), 120.0 + 180 * (j ~/ 7)),
                ),
            ],
          ),
      ],
    );
    engine = ProjectEngine(project);
    final edit = {
      'sheetId': 's0',
      'selectedDeviceIds': ['F0_0'],
      'baseRevision': project.revision,
      'actions': [
        {'op': 'delete_selected'},
      ],
    };
    for (final tool in ['propose_actions', 'preview_actions']) {
      var ticks = 0;
      final timer = Timer.periodic(
        const Duration(milliseconds: 5),
        (_) => ticks++,
      );
      final Json result;
      try {
        result = await session.call(tool, {
          if (tool == 'propose_actions') ..._batch(status),
          ...edit,
        });
      } finally {
        timer.cancel();
      }
      expect(ticks, greaterThan(1), reason: tool);
      if (tool == 'propose_actions') {
        expect(result['status'], 'pending', reason: '$result');
        final proposal = session.pending!;
        expect(proposal.before, same(project));
        expect(proposal.after.pages.first.devices, hasLength(20));
        expect(proposal.affected.map((a) => a.id), contains('F0_0'));
      } else {
        expect(result['valid'], isTrue, reason: '$result');
        expect(result['sessionId'], status['sessionId']);
      }
      expect(engine.project, same(project));
      expect(engine.canUndo, isFalse);
    }
  });

  test(
    'the editor checks placement with graphics and shared unchanged sheets',
    () async {
      final graphic = DrawingElement(
        id: 'label',
        kind: DrawingKind.text,
        position: const Vec2(100, 100),
        width: 120,
        height: 40,
        text: 'Panel',
        fill: '#000000',
      );
      final base = _empty();
      final project = base.copyWith(
        pages: [
          base.pages.single.copyWith(graphics: [graphic]),
          Sheet(id: 'second', name: 'Other', number: '2'),
        ],
      );
      var checked = false;
      final editor = McpSession(
        current: () => project,
        busy: () => false,
        changed: () => fail('Rejected placement must not be published'),
        checkPlacement: (before, after, commands) {
          expect(after.pages.last, same(before.pages.last));
          expect(after.pages.first.graphics.single.toJson(), graphic.toJson());
          checked = true;
          throw const EcadException(Msg.occupied, code: 'symbol_overlap');
        },
      );
      addTearDown(editor.close);
      final request = _batch(await editor.call('editor_status', {}));
      final result = await editor.call('propose_actions', request);
      expect(checked, isTrue);
      expect(result['code'], 'symbol_overlap');
      expect(editor.pending, isNull);
    },
  );

  test(
    'work in progress cannot publish over a manual edit or a second request',
    () async {
      final batch = _batch(status);
      final trial = session.call('propose_actions', batch);
      expect(session.pending, isNull);
      final competing = await session.call('propose_actions', {
        ...batch,
        'requestId': 'other',
      });
      expect(competing['code'], 'editor_busy');
      engine.execute([const RenameProject('Manual')]);
      expect((await trial)['code'], 'stale_revision');
      expect(session.pending, isNull);
      expect(engine.project.name, 'Manual');
      expect(engine.undoHistory, hasLength(1));
    },
  );

  test(
    'a gesture, expiry or revocation can interrupt a live preview',
    () async {
      final batch = _batch(status);
      final gesture = session.call('propose_actions', batch);
      busy = true;
      expect((await gesture)['code'], 'editor_busy');
      busy = false;
      final expired = session.call('propose_actions', batch);
      time = time.add(const Duration(minutes: 2));
      expect((await expired)['code'], 'expired');
      final revoked = session.call('propose_actions', {
        ...batch,
        'issuedAt': time.millisecondsSinceEpoch,
      });
      session.close();
      expect((await revoked)['code'], 'disconnected');
      expect(session.pending, isNull);
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'CreateFileW receives explicit identification-only SQOS for the pipe',
    () {
      int? flags;
      expect(
        () => connectPipe(
          'test',
          createFile: (_, _, _, _, _, options, _) {
            flags = options;
            return -1;
          },
        ),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'disconnected'),
        ),
      );
      expect(flags, 0x00110000);
    },
  );

  test(
    'cancelling an unused code removes the private Linux listener',
    () async {
      final host = McpHost(createSession: () => session, changed: () {});
      addTearDown(host.close);
      await host.start();
      final code = host.code!;
      final path = unixChannelDirectory(channelName(code));
      expect(path.statSync().mode & 0x1ff, 0x1c0);
      expect(FileStat.statSync('${path.path}/editor.sock').mode & 0x1ff, 0x180);
      await host.close();
      expect(path.existsSync(), isFalse);
      final client = McpBroker(code);
      addTearDown(client.close);
      expect(
        (await client.call('editor_status', {}, 'Tool'))['code'],
        'disconnected',
      );
    },
    skip: !Platform.isLinux,
  );

  test(
    'a change of client ends the session and withdraws pending work',
    () async {
      final ended = Completer<void>();
      late final McpHost host;
      host = McpHost(
        createSession: () => session,
        changed: () {
          if (host.closed) ended.complete();
        },
      );
      addTearDown(host.close);
      await host.start();
      final client = McpBroker(host.code);
      addTearDown(client.close);
      const source = 'Tool';
      await client.pair(source);
      host.confirm();
      expect(
        (await client.call('propose_actions', {
          'oversize': 'x' * 65536,
        }, source))['code'],
        'limit_exceeded',
      );
      expect(
        (await client.call(
          'propose_actions',
          _batch(status),
          source,
        ))['status'],
        'pending',
      );
      expect(
        (await client.call('editor_status', {}, 'Other'))['code'],
        'disconnected',
      );
      await ended.future.timeout(const Duration(seconds: 5));
      expect(session.pending, isNull);
      expect(engine.canUndo, isFalse);
    },
    skip: !McpHost.supported,
  );

  group('local stdio broker', () {
    final cli = CompiledCli();
    setUpAll(cli.compile);
    tearDownAll(cli.dispose);

    Future<_Client> start(String code, {String? language}) async {
      final process = await cli.start(
        [
          'mcp',
          if (language != null) ...['--lang', language],
        ],
        environment: {'OPEN_ECAD_PAIR_CODE': code},
      );
      final client = _Client(process);
      addTearDown(client.stop);
      return client;
    }

    test('optional client info can arrive after approval', () async {
      final host = McpHost(createSession: () => session, changed: () {});
      addTearDown(host.close);
      await host.start();
      final client = await start(host.code!);
      await client.send('tools/list', {
        '_meta': {
          'io.modelcontextprotocol/protocolVersion': '2026-07-28',
          'io.modelcontextprotocol/clientCapabilities': <String, Object>{},
        },
      });
      expect(host.client, 'MCP');
      expect(host.pid, client.process.pid);
      host.confirm();
      final live = await client.tool('editor_status');
      expect(live['status'], 'connected');
      expect(live['sessionId'], status['sessionId']);
      expect(host.client, 'MCP');
      expect(host.pid, client.process.pid);
      expect(
        (await client.tool('project_info'))['sessionId'],
        live['sessionId'],
      );
    });

    test('tools/list offers a standalone line refresh for approval', () async {
      final linked =
          SingleLineIndex(feederViews(single: false)).preview('m').result;
      final view = linked.pages.last;
      engine = ProjectEngine(
        linked.copyWith(
          id: engine.project.id,
          pages: [linked.pages.first.copyWith(wires: []), view],
        ),
      );
      final host = McpHost(createSession: () => session, changed: () {});
      addTearDown(host.close);
      await host.start();
      final client = await start(host.code!, language: 'cs');
      final listed = await client.send('tools/list');
      final tools = (listed['result']['tools'] as List).cast<Json>();
      for (final (name, message) in [
        ('editor_status', Msg.editorStatusHelp),
        ('propose_actions', Msg.proposeActionsHelp),
        ('proposal_status', Msg.proposalStatusHelp),
      ]) {
        final tool = tools.singleWhere((t) => t['name'] == name);
        expect(tool['description'], message.render('cs'));
      }
      const refresh = {'op': 'refresh_line_view'};
      for (final name in ['preview_actions', 'propose_actions']) {
        final tool = tools.singleWhere((t) => t['name'] == name);
        final actions = tool['inputSchema']['properties']['actions'];
        final ops = [
          for (final schema in actions['items']['oneOf'] as List)
            schema['properties']['op']['const'],
        ];
        expect(ops, contains(refresh['op']), reason: name);
        expect(actions['minItems'], 1);
        expect(actions['if']['minItems'], 2);
        expect(
          actions['then']['not']['contains']['properties']['op']['enum'],
          contains(refresh['op']),
        );
        if (name == 'propose_actions') {
          expect(
            ops,
            isNot(
              anyOf(contains('undo'), contains('redo'), contains('validate')),
            ),
          );
        }
      }
      host.confirm();
      final live = await client.tool('editor_status');
      final request = {
        ..._batch(live),
        'sheetId': view.id,
        'actions': [refresh],
      };
      final invalid = await client.tool('propose_actions', {
        ...request,
        'requestId': 'mixed',
        'actions': [refresh, refresh],
      });
      expect(invalid['code'], 'invalid_schema');
      expect(session.pending, isNull);
      final proposal = await client.tool('propose_actions', request);
      expect(proposal['status'], 'pending', reason: '$proposal');
      expect(engine.canUndo, isFalse);
      final pending = session.pending!;
      expect(pending.plan.commands.single, isA<RefreshLineView>());
      expect(
        session.approve(pending, () {
          engine.execute(
            pending.plan.commands,
            expectedRevision: pending.before.revision,
          );
          return true;
        }),
        isTrue,
      );
      expect(engine.project.pages.last.graphics, isEmpty);
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(pending.before), isTrue);
    });

    test('one pairing, editor approval, exact commands and one undo', () async {
      final host = McpHost(createSession: () => session, changed: () {});
      addTearDown(host.close);
      await host.start();
      final code = host.code!;
      final wrong = await start('0' * 32);
      expect((await wrong.tool('editor_status'))['code'], 'disconnected');
      expect(host.code, code);
      final client = await start(code);
      final listed = await client.send('tools/list');
      client.outputs = McpOutputs(listed['result']['tools'] as List);
      final names = [
        for (final tool in listed['result']['tools'] as List) tool['name'],
      ];
      expect(
        names,
        containsAll([
          'editor_status',
          'propose_actions',
          'proposal_status',
          'preview_actions',
        ]),
      );
      expect(names, isNot(contains('approve')));
      expect(listed.toString(), isNot(contains(code)));
      expect(
        (await client.tool('editor_status'))['status'],
        'awaiting_confirmation',
      );
      expect(host.code, isNull);
      expect(host.client, 'Test editor');
      expect(host.pid, client.process.pid);
      final denied = await client.tool('project_info');
      expect(denied['code'], 'not_paired');
      expect(denied, isNot(contains('documentId')));
      expect(
        (await client.tool('propose_actions', _batch(status)))['code'],
        'not_paired',
      );
      expect(session.pending, isNull);
      host.confirm();
      final again = await start(code);
      expect((await again.tool('editor_status'))['code'], 'disconnected');
      final live = await client.tool('editor_status');
      final batch = _batch(live);
      expect(
        (await client.tool('propose_actions', batch))['status'],
        'pending',
      );
      final proposal = session.pending!;
      expect(proposal.affected.where((a) => a.type == 'device'), hasLength(2));
      expect(engine.canUndo, isFalse);
      final forbidden = await client.send('tools/call', {'name': 'approve'});
      expect(forbidden['error']['data']['code'], 'unknown_tool');
      expect(
        session.approve(proposal, () {
          engine.execute(
            proposal.plan.commands,
            expectedRevision: proposal.before.revision,
          );
          return true;
        }),
        isTrue,
      );
      expect(engine.project.toJson(), proposal.after.toJson());
      expect(
        (await client.tool('proposal_status', _key(live)))['appliedRevision'],
        1,
      );
      expect(
        (await client.tool('propose_actions', batch))['status'],
        'applied',
      );
      expect((await client.tool('project_info'))['revision'], 1);
      expect(engine.undo(), isTrue);
      expect(engine.canUndo, isFalse);
      expect(engine.project.pages.single.devices, isEmpty);
      expect((await client.tool('project_info'))['revision'], 2);
      expect(
        (await client.tool('propose_actions', {
          ...batch,
          'requestId': 'stale',
        }))['code'],
        'stale_revision',
      );
      host.close();
      expect((await client.tool('project_info'))['code'], 'disconnected');
    });
  }, skip: !McpHost.supported);
}
