// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_service.dart';

@pragma('vm:isolate-unsendable')
class _LocalPath extends DrawingElement {
  _LocalPath()
    : super(
        id: 'local_path',
        kind: DrawingKind.path,
        position: Vec2.zero,
        width: 10,
        height: 10,
        path: [
          PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
          PathSegment(verb: PathVerb.lineTo, points: [const Vec2(10, 10)]),
        ],
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final project = DemoProject.create().copyWith(revision: 7);
  final assistant = AssistantService();
  final path = List.filled(16, '"' * 64);
  final structure = StructureContext(
    functionPath: path,
    locationPath: path,
    productPath: path,
  );
  AssistantProposal read(
    String prompt, {
    EcadProject? snapshot,
    Set<String> selected = const {},
  }) {
    final current = snapshot ?? project;
    final result = assistant.propose(
      prompt,
      project: current,
      sheetId: current.pages.first.id,
      selectedDeviceIds: selected,
    );
    expect(result.commands, isEmpty);
    expect(result.action, AssistantAction.none);
    expect(result.baseRevision, current.revision);
    expect(result.canApply, isFalse);
    expect(result.preview(current), same(current));
    return result;
  }

  test('read commands accept escaped filters up to the MCP byte limit', () {
    final ref = ComponentReference(context: structure, localDesignation: 'K1');
    final wide = project.copyWith(
      components: [
        project.components.first.copyWith(reference: ref),
        ...project.components.skip(1),
      ],
    );
    final args = jsonEncode({'designation': ref.full});
    expect(args.length, greaterThan(4000));
    for (final verb in ['Read', 'Čti']) {
      final prefix = '$verb list_components ';
      final padding = 65536 - utf8.encode(prefix + args).length;
      final exact = prefix + ' ' * padding + args;
      final response = read(exact, snapshot: wide);
      expect(response.supported, isTrue, reason: response.message);
      expect(
        jsonDecode(response.message)['items'].single['componentId'],
        'component_relay',
      );
      expect(
        read(prefix + ' ' * (padding + 1) + args, snapshot: wide).code,
        'limit_exceeded',
      );
    }
    expect(read('Insert ${'a' * 4000}').message, l10n.enterACommandOf1To4);
  });

  test(
    'connections offer a pasteable endpoint continuation from the first hidden row',
    () {
      final ref = ComponentReference(
        context: structure,
        localDesignation: 'K1',
      );
      final first = project.pages.first;
      final wide = project.copyWith(
        components: [
          project.components.first.copyWith(reference: ref),
          ...project.components.skip(1),
        ],
        pages: [
          first.copyWith(
            continuations: [
              ...first.continuations,
              for (var i = 0; i < 5; i++)
                ContinuationMarker(
                  id: 'extra$i',
                  linkId: 'link_signal',
                  position: Vec2(500.0 + i * 50, 500),
                ),
            ],
          ),
          ...project.pages.skip(1),
        ],
      );
      final summary = read('Spoje ${ref.full}:A1', snapshot: wide).message;
      final command = summary.split('\n').last;
      expect(command, startsWith('read get_net '));
      expect(command.length, lessThan(512));
      expect(command, contains('"endpoint"'));
      expect(utf8.encode(summary).length, lessThanOrEqualTo(4096));
      final shown = summary.split('\n').length - 2;
      expect(shown, inInclusiveRange(1, 5));
      final page = jsonDecode(read(command, snapshot: wide).message);
      expect(page['offset'], shown);
      expect(page['items'], hasLength(9 - shown));
      expect(
        read(command, snapshot: wide.copyWith(revision: 8)).code,
        'stale_revision',
      );
    },
  );

  test('an oversized first summary row can be read from offset zero', () {
    final locale = Languages.current;
    addTearDown(() => Languages.current = locale);
    final path = List.filled(16, 'ě' * 64);
    final ref = ComponentReference(
      context: StructureContext(
        functionPath: path,
        locationPath: path,
        productPath: path,
      ),
      localDesignation: 'K1',
    );
    final wide = project.copyWith(
      components: [
        project.components.first.copyWith(reference: ref),
        ...project.components.skip(1),
      ],
    );
    final result = read('Spoje ${ref.full}:A1', snapshot: wide);
    for (final lang in ['cs', 'en']) {
      Languages.current = lang;
      final summary = result.message.split('\n');
      expect(summary.first, l10n.readFirstPageAsJson);
      final page = jsonDecode(read(summary.last, snapshot: wide).message);
      expect(page['offset'], 0);
      expect(page['items'].first['designation'], '${ref.full}:13');
    }
  });

  for (final count in [130, 256]) {
    test('a function with $count long terminal IDs resumes within 16 KiB', () {
      final terminals = [
        for (var i = 0; i < count; i++)
          ComponentTerminal(
            id: 't${i.toString().padLeft(127, '0')}',
            designation: '$i',
          ),
      ];
      final ids = terminals.map((t) => t.id).toList().reversed.toList();
      final wide = project.copyWith(
        components: [
          ...project.components,
          Component(
            id: 'component',
            designation: '-A99',
            electrical: ElectricalModel(
              terminals: terminals,
              functions: [
                ComponentFunction(id: 'small', name: 'A'),
                ComponentFunction(
                  id: 'large',
                  name: 'Ž' * 200,
                  terminalIds: ids,
                ),
                ComponentFunction(id: 'last', name: 'B'),
              ],
            ),
          ),
        ],
      );
      final args = {
        'componentId': 'component',
        'represented': false,
        'baseRevision': wide.revision,
        'offset': 1,
        'limit': 1,
      };
      final full = ProjectReadTools(wide).call('list_functions', args);
      expect((full['items'] as List).single['terminalIds'], ids);
      for (final verb in ['Čti', 'Read']) {
        final received = <String>[];
        int? start;
        do {
          final request = {...args, if (start != null) 'terminalOffset': start};
          final result = read(
            '$verb list_functions ${jsonEncode(request)}',
            snapshot: wide,
          );
          expect(result.supported, isTrue, reason: result.message);
          expect(
            utf8.encode(result.message).length,
            lessThanOrEqualTo(16 * 1024),
          );
          final page = jsonDecode(result.message);
          expect(page['nextOffset'], 2);
          final item = page['items'].single;
          expect(item['functionId'], 'large');
          expect(item['wiringOccurrences'], 0);
          expect(item['referenceOccurrences'], 0);
          expect(item['terminalOffset'], received.length);
          expect(item['terminalIds'], isNotEmpty);
          received.addAll((item['terminalIds'] as List).cast<String>());
          start = item['nextTerminalOffset'] as int?;
          if (start != null) expect(start, received.length);
        } while (start != null);
        expect(received, ids);
      }
    });
  }

  test('large local JSON pages resume without dropping or cutting a row', () {
    final wide = project.copyWith(
      components: [
        ...project.components,
        for (var i = 0; i < 50; i++)
          Component(
            id: 'long$i',
            reference: ComponentReference(
              context: structure,
              localDesignation: 'Q$i',
            ),
          ),
      ],
    );
    final received = <String>[];
    int? offset = 0;
    while (offset != null) {
      final args = {'represented': false, 'limit': 50, 'offset': offset};
      final response = read(
        'Read list_components ${jsonEncode(args)}',
        snapshot: wide,
      );
      expect(
        utf8.encode(response.message).length,
        lessThanOrEqualTo(16 * 1024),
      );
      final page = jsonDecode(response.message);
      expect(page['offset'], received.length);
      expect(page['items'], isNotEmpty);
      for (final item in page['items']) {
        received.add(item['componentId'] as String);
      }
      offset = page['nextOffset'] as int?;
      if (offset != null) expect(offset, received.length);
    }
    expect(
      received,
      ProjectQueries(wide)
          .components(represented: false, window: const QueryWindow(limit: 100))
          .items
          .map((c) => c.componentId),
    );
  });

  test(
    'the local assistant checks identifiers and follows stable net order',
    () {
      final reversed = project.copyWith(pages: project.pages.reversed.toList());
      expect(
        read('Spoje -K1:A1', snapshot: reversed).message,
        read('Spoje -K1:A1').message,
      );
      expect(
        read('Read list_net_wires {"netId":"missing"}').code,
        'missing_net',
      );
      expect(read('Odkazy', selected: {'missing'}).code, 'missing_device');
      expect(
        read('Čti list_components {"articleId":"missing"}').code,
        'missing_article',
      );
    },
  );

  test('local reads keep stable pages and put the main reference first', () {
    final sheet = project.pages[1];
    final devices = [
      sheet.devices.first.copyWith(isMainFunction: true),
      sheet.devices.last,
      sheet.devices.first.copyWith(
        id: 'z_contact',
        position: const Vec2(700, 500),
      ),
    ];
    for (final order in [devices, devices.reversed.toList()]) {
      final snapshot = project.copyWith(
        pages: [
          project.pages.first,
          sheet.copyWith(devices: order),
          ...project.pages.skip(2),
        ],
      );
      List<Map<String, dynamic>> items(String command) {
        final page = jsonDecode(read(command, snapshot: snapshot).message);
        return (page['items'] as List<Object?>).cast<Map<String, dynamic>>();
      }

      const filter = '{"sheetId":"sheet_contact","limit":1}';
      expect(items('Čti get_sheet $filter').single['id'], 'dev_contact');
      expect(
        items('Read list_ports $filter').single['endpoint']['deviceId'],
        'dev_contact',
      );
      final refs = items(
        'Read list_cross_references {"deviceId":"dev_reference"}',
      );
      const expected = ['dev_contact', 'dev_coil', 'z_contact'];
      expect(refs.map((row) => row['deviceId']), expected);
      final summary = read(
        'Odkazy',
        snapshot: snapshot,
        selected: {'dev_reference'},
      );
      expect(
        summary.message.split('\n').map((line) => line.split(' · ').last),
        expected,
      );
    }
  });

  test('local queries use the same filtered pages as the read tools', () {
    const component = {'componentId': 'component_relay'};
    const net = {'netId': 'link_signal'};
    final tools = ProjectReadTools(project);
    for (final (name, args) in [
      ('list_findings', {'code': 'unconnected_port', 'offset': 1, 'limit': 1}),
      ('list_components', {'designation': '-K1'}),
      ('list_articles', {'assigned': true}),
      ('list_article_parts', {'articleId': 'article_relay'}),
      ('list_bom_items', {'represented': false}),
      ('list_bom_parts', {}),
      ('list_functions', component),
      ('list_occurrences', component),
      ('list_cross_references', {'deviceId': 'dev_coil'}),
      ('list_reference_rows', {'deviceId': 'dev_coil'}),
      ('list_mounting_layouts', {}),
      ('list_mounting_zones', {'layoutId': 'layout_demo'}),
      ('list_drilling', {'layoutId': 'layout_demo'}),
      ('list_ducts', {'layoutId': 'layout_demo'}),
      ('list_cabinet_routes', {'layoutId': 'layout_demo'}),
      ('list_cabinet_issues', {'layoutId': 'layout_demo'}),
      ('list_busbars', {'layoutId': 'layout_demo'}),
      ('list_mounting_dimensions', {'layoutId': 'layout_demo'}),
      ('list_cabinet_items', {'layoutId': 'layout_demo'}),
      ('list_din_rails', {'layoutId': 'layout_demo'}),
      ('list_mounting', component),
      ('list_terminals', component),
      ('list_wiring_ports', component),
      ('list_net_terminals', net),
      ('list_net_wires', net),
      (
        'preview_wire_numbering',
        {
          'prefix': 'W',
          'digits': 3,
          'start': 10,
          'step': 10,
          'fixed': [
            {'wireId': 'wire_contact', 'number': 'W010'},
          ],
          'reserved': ['W020'],
          'limit': 1,
        },
      ),
      ('list_physical_connections', {...net, 'limit': 1}),
      ('list_connection_targets', {'wireId': 'wire_contact'}),
      ('list_continuations', {'fromMarkerId': 'marker_a'}),
    ]) {
      final result = read('Čti $name ${jsonEncode(args)}');
      expect(result.supported, isTrue, reason: result.message);
      final data = jsonDecode(result.message) as Map<String, dynamic>;
      expect(
        data..remove('sessionId'),
        tools.call(name, args)..remove('sessionId'),
      );
    }
  });

  test(
    'shortcuts resolve the current selection, sheets and physical terminals',
    () {
      final locale = Languages.current;
      addTearDown(() => Languages.current = locale);
      Languages.current = 'cs';
      final issues = read('Prosím závady');
      expect(issues.message, read('Findings').message);
      expect(issues.message, contains('unconnected_port'));
      expect(
        issues.message,
        contains(Msg.terminalIsUnconnected('A2').render()),
      );
      final net = read('Spoje -K1:A1');
      expect(net.message, read('Connections -K1:A1').message);
      expect(net.message, contains('list 02 · -K1:13'));
      final refs = read('Odkazy', selected: {'dev_coil'});
      expect(refs.message, contains('dev_reference'));
      expect(refs.message, contains('dev_contact'));
      expect(refs.message, isNot(contains('dev_coil')));
      expect(read('References').message, l10n.selectOneForReferences);
      final invalid = read('Connections missing');
      Languages.current = 'en';
      expect(invalid.message, Msg.portNotOnSheet('missing').render());
      expect(
        issues.message,
        contains(Msg.terminalIsUnconnected('A2').render()),
      );
      expect(net.message, contains('sheet 02 · -K1:13'));
    },
  );

  test('a short answer offers a continuation for the same revision only', () {
    final many = project.copyWith(
      components: [
        ...project.components,
        for (var i = 0; i < 10; i++)
          Component(id: 'extra$i', designation: '-Q$i'),
      ],
    );
    final summary = read('Findings', snapshot: many).message;
    final command = summary.substring(summary.indexOf('read list_findings'));
    final next = jsonDecode(read(command, snapshot: many).message);
    expect(next['offset'], 6);
    expect(next['items'], hasLength(ProjectFindings(many).items.length - 6));
    expect(
      read(command, snapshot: many.copyWith(revision: 8)).code,
      'stale_revision',
    );
    expect(read('Read list_findings').message, isNot(contains('extra0')));
  });

  test('Try preserves the pending commands, their preview and approval', () async {
    for (final (language, verb) in [
      ('en', 'Please Try'),
      ('cs', 'Prosím Zkus'),
    ]) {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final app = EditorController(
        initialProject: project,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await app.sendPrompt('Add fuse F9');
      final pending = app.proposal!;
      final preview = app.proposalPreview!;
      for (final (input, valid) in [
        (
          '$verb {"baseRevision":7,"actions":[{"op":"insert_device","kind":"fuse"}]}',
          true,
        ),
        (
          '$verb {"baseRevision":7,"actions":[{"op":"delete_selected"}]}',
          false,
        ),
        ('$verb {', false),
        (
          'Read preview_actions {"baseRevision":7,"actions":[{"op":"validate"}]}',
          true,
        ),
      ]) {
        final length = app.conversation.length;
        await app.sendPrompt(input);
        expect(app.conversation, hasLength(length + 2));
        expect(jsonDecode(app.conversation.last.text)['valid'], valid);
        expect(app.proposal, same(pending));
        expect(app.proposalPreview, same(preview));
        expect(app.showingProposal, isTrue);
        expect(app.proposalIsCurrent, isTrue);
        expect(app.project, same(project));
      }
      app.toggleProposalPreview();
      await app.sendPrompt(
        '$verb {"baseRevision":7,"actions":[{"op":"validate"}]}',
      );
      expect(app.showingProposal, isFalse);
      expect(app.proposalPreview, same(preview));
      app.applyProposal();
      expect(app.project.toJson(), preview.toJson());
      expect(app.undoHistory, hasLength(1));
    }
  });

  test('Try excludes drawing paths from the isolate transfer', () async {
    final path = _LocalPath();
    final source = project.copyWith(
      pages: [
        project.pages.first.copyWith(graphics: [path]),
        ...project.pages.skip(1),
      ],
    );
    final app = EditorController(
      initialProject: source,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    const input = 'Try {"baseRevision":7,"actions":[{"op":"validate"}]}';
    await app.sendPrompt(input);
    expect(
      jsonDecode(app.conversation.last.text)..remove('sessionId'),
      jsonDecode(read(input, snapshot: source).message)..remove('sessionId'),
    );
    expect(app.project.pages.first.graphics.single, same(path));
  });

  test('wire previews let the editor process events before replying', () async {
    final app = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    for (final prompt in [
      'Read preview_wire_numbering {"limit":1}',
      'Prosím čti preview_wire_numbering',
      'Please read preview_wire_numbering {"reserved":["7","7"]}',
    ]) {
      var dispatched = false;
      Timer.run(() => dispatched = app.busy);
      final completion = app.sendPrompt(prompt);
      expect(app.busy, isTrue);
      await completion;
      expect(dispatched, isTrue);
      final reply = app.conversation.last.text;
      final expected = read(prompt);
      if (expected.supported) {
        expect(
          jsonDecode(reply)..remove('sessionId'),
          jsonDecode(expected.message)..remove('sessionId'),
        );
      } else {
        expect(expected.code, 'wire_number_in_use');
        expect(reply, expected.message);
      }
      expect(app.project, same(project));
      expect(app.canUndo, isFalse);
      expect(app.proposal, isNull);
    }
  });

  test('an edit cancels a pending wire numbering page', () async {
    final app = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    final completion = app.sendPrompt('Čti preview_wire_numbering');
    app.renameProject('Changed');
    await completion;
    expect(
      app.conversation.last.text,
      l10n.theProjectChangedDuringPreparationRepeatThe,
    );
    expect(app.busy, isFalse);
    expect(app.project.revision, 8);
    expect(app.proposal, isNull);
  });

  test('events can run during Try before success and late rejection', () async {
    final app = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    final insert = {'op': 'insert_device', 'kind': 'fuse'};
    for (final valid in [true, false]) {
      final batch = {
        'baseRevision': 7,
        'actions': [
          insert,
          insert,
          if (!valid) {'op': 'delete_selected'},
        ],
      };
      var dispatched = false;
      Timer.run(() => Timer.run(() => dispatched = true));
      final completion = app.sendPrompt('Try ${jsonEncode(batch)}');
      expect(app.busy, isTrue);
      await completion;
      expect(dispatched, isTrue);
      expect(jsonDecode(app.conversation.last.text)['valid'], valid);
      expect(app.project, same(project));
      expect(app.busy, isFalse);
    }
  });

  test(
    'an editor change while Try runs cannot publish an obsolete result',
    () async {
      final app = EditorController(
        initialProject: project,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      final completion = app.sendPrompt(
        'Try {"baseRevision":7,"actions":[{"op":"validate"}]}',
      );
      app.renameProject('Changed');
      await completion;
      expect(app.project.name, 'Changed');
      final reply = jsonDecode(app.conversation.last.text);
      expect(reply['valid'], isFalse);
      expect(reply['code'], 'stale_revision');
      expect(reply['revision'], 8);
    },
  );

  test(
    'invalid JSON and large Try prompts use the localized JSON envelope',
    () async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      for (final (language, verb) in [('en', 'Try'), ('cs', 'Zkus')]) {
        Languages.current = language;
        final app = EditorController(
          initialProject: project,
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        for (final (prompt, code, message) in [
          ('$verb {', 'invalid_json', Msg.invalidJson),
          ('$verb ${'ě' * 32768}', 'limit_exceeded', Msg.requestSizeLimit),
          (
            '$verb {"baseRevision":7,"actions":[{"op":"validate"}]}'.padRight(
              65537,
            ),
            'limit_exceeded',
            Msg.requestSizeLimit,
          ),
        ]) {
          await app.sendPrompt(prompt);
          for (final text in [
            read(prompt).message,
            app.conversation.last.text,
          ]) {
            final data = jsonDecode(text);
            expect(data['valid'], isFalse);
            expect(data['code'], code);
            expect(data['message'], message.render(language));
            expect(data['revision'], 7);
            expect(data['documentId'], project.id);
          }
        }
      }
    },
  );

  test('duplicate preview and approval use the gap between the symbols', () {
    final seeds = [
      for (final (i, x) in [200.0, 600.0, 960.0].indexed)
        createBuiltinComponent(
          componentId: 'c$i',
          deviceId: 'd$i',
          kind: DeviceKind.fuse,
          designation: '-F${i + 1}',
          position: Vec2(x, 400),
        ),
    ];
    final source = EcadProject(
      id: 'gap',
      name: 'Gap',
      components: [for (final seed in seeds) seed.component],
      pages: [
        Sheet(
          id: 's',
          name: 'Sheet',
          number: '1',
          devices: [for (final seed in seeds) seed.device],
        ),
      ],
    );
    const actions = [
      {'op': 'duplicate_selected'},
    ];
    const selection = {'d0', 'd1'};
    final proposed = assistant.fromActions(
      actions,
      project: source,
      sheetId: 's',
      selectedDeviceIds: selection,
    );
    final simulated = ActionPlan.build(
      AssistantActions.decodeBatch(actions),
      project: source,
      sheetId: 's',
      selectedDeviceIds: selection,
    );
    for (final commands in [simulated.commands, proposed.commands]) {
      expect(commands.whereType<AddDevice>().map((c) => c.device.position), [
        const Vec2(760, 400),
        const Vec2(1160, 400),
      ]);
    }
  });

  test('Try and Zkus simulate the same batch as the snapshot tool', () {
    final locale = Languages.current;
    addTearDown(() => Languages.current = locale);
    const batch = {
      'baseRevision': 7,
      'actions': [
        {'op': 'delete_selected'},
      ],
    };
    for (final (language, verb) in [('en', 'Try'), ('cs', 'Zkus')]) {
      Languages.current = language;
      final result = read('$verb ${jsonEncode(batch)}', selected: {'dev_coil'});
      expect(result.supported, isTrue);
      final data = jsonDecode(result.message) as Map<String, dynamic>;
      expect(
        data..remove('sessionId'),
        ProjectReadTools(project).call('preview_actions', {
          ...batch,
          'selectedDeviceIds': ['dev_coil'],
        })..remove('sessionId'),
      );
      final rejected = read('$verb ${jsonEncode(batch)}');
      expect(rejected.code, 'selection_required');
      final error = jsonDecode(rejected.message);
      expect(error['valid'], isFalse);
      expect(
        error['message'],
        Msg.selectADeviceInTheDrawingFirst.render(language),
      );
      expect(error['code'], rejected.code);
    }
  });

  test(
    'Try defaults to the current sheet and respects explicit selections',
    () {
      AssistantProposal simulate(Map<String, Object> args) {
        final batch = {
          'baseRevision': 7,
          'actions': [
            {'op': 'delete_selected'},
          ],
          ...args,
        };
        return assistant.propose(
          'Try ${jsonEncode(batch)}',
          project: project,
          sheetId: 'sheet_contact',
          selectedDeviceIds: {'dev_contact'},
        );
      }

      final here = jsonDecode(simulate({}).message);
      expect(here['sheetId'], 'sheet_contact');
      expect(here['affected'], contains(containsPair('id', 'dev_contact')));
      expect(
        simulate({'selectedDeviceIds': <String>[]}).code,
        'selection_required',
      );
      expect(simulate({'sheetId': 'sheet_control'}).code, 'selection_required');
      final other = simulate({
        'sheetId': 'sheet_control',
        'selectedDeviceIds': ['dev_coil'],
      });
      expect(
        jsonDecode(other.message)['affected'],
        contains(containsPair('id', 'dev_coil')),
      );
    },
  );

  test(
    'Try enforces strict inputs and returns a complete result or an error',
    () {
      for (final (prompt, code) in [
        ('Try {', 'invalid_json'),
        ('Zkus []', 'invalid_schema'),
        ('Try {"actions":[{"op":"validate"}]}', 'invalid_schema'),
        (
          'Try {"baseRevision":6,"actions":[{"op":"validate"}]}',
          'stale_revision',
        ),
        (
          'Zkus {"baseRevision":7,"actions":[{"op":"redo"}]}',
          'history_unavailable',
        ),
        ('Try {"baseRevision":7,"actions":[{"op":"save"}]}', 'invalid_schema'),
        ('Try ${'ě' * 32768}', 'limit_exceeded'),
      ]) {
        final result = read(prompt);
        expect(result.supported, isFalse);
        expect(result.code, code);
      }
      final tooLarge = read(
        'Try {"baseRevision":7,"actions":[{"op":"duplicate_selected","count":20}]}',
        selected: {'dev_coil'},
      );
      expect(tooLarge.code, 'limit_exceeded');
      expect(
        jsonDecode(tooLarge.message)['message'],
        Msg.previewTooLarge.render(),
      );
    },
  );

  test('reads cannot run actions and never enter an edit batch', () {
    for (final (prompt, code) in [
      ('Read undo', 'unknown_tool'),
      ('Čti insert_device {"kind":"fuse"}', 'unknown_tool'),
      ('Read list_findings {', 'invalid_json'),
      ('Read list_findings null', 'invalid_schema'),
      ('Read list_findings {"limit":51}', 'invalid_schema'),
      ('Read list_components {"op":"delete_selected"}', 'invalid_schema'),
      ('Read list_net_wires {}', 'invalid_schema'),
      ('Read list_connection_targets {}', 'invalid_schema'),
      ('Read list_physical_connections {"wireId":"@auto:"}', 'invalid_schema'),
      ('Read list_bom_items {"baseRevision":6}', 'stale_revision'),
      ('Connections missing', 'invalid_port'),
    ]) {
      final result = read(prompt);
      expect(result.supported, isFalse);
      expect(result.code, code, reason: prompt);
    }
    final mixed = assistant.fromActions(
      [
        {'op': 'rename_selected', 'designation': '-K2'},
        {'op': 'list_findings'},
      ],
      project: project,
      sheetId: project.pages.first.id,
      selectedDeviceIds: {'dev_coil'},
    );
    expect(mixed.supported, isFalse);
    expect(mixed.commands, isEmpty);
  });

  test(
    'the editor reads unsaved edits without preview or history changes',
    () async {
      final app = EditorController(
        initialProject: project,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      app.renameProject('Unsaved');
      final before = app.project;
      await app.sendPrompt('Read project_info');
      expect(jsonDecode(app.conversation.last.text)['name'], 'Unsaved');
      await app.sendPrompt(
        'Read list_occurrences {"componentId":"component_relay"}',
      );
      expect(jsonDecode(app.conversation.last.text)['items'], hasLength(3));
      app.select({'dev_coil'});
      await app.sendPrompt(
        'Zkus {"baseRevision":8,"actions":[{"op":"delete_selected"}]}',
      );
      final simulated = jsonDecode(app.conversation.last.text);
      expect(simulated['revision'], 8);
      expect(simulated['newRevision'], 9);
      expect(simulated['affected'], contains(containsPair('id', 'dev_coil')));
      expect(app.project, same(before));
      expect(app.proposal, isNull);
      expect(app.showingProposal, isFalse);
      expect(app.undoHistory, hasLength(1));
      expect(app.redoHistory, isEmpty);
    },
  );
}
