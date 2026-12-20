// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final project = DemoProject.create().copyWith(revision: 7);
  final assistant = AssistantService();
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

  test('local queries use the same filtered pages as the read tools', () {
    const component = {'componentId': 'component_relay'};
    const net = {'netId': 'link_signal'};
    final tools = ProjectReadTools(project);
    for (final (name, args) in [
      ('list_findings', {'code': 'unconnected_port', 'offset': 1, 'limit': 1}),
      ('list_components', {'designation': '-K1'}),
      ('list_articles', {'assigned': true}),
      ('list_bom_items', {'represented': false}),
      ('list_occurrences', component),
      ('list_cross_references', {'deviceId': 'dev_coil'}),
      ('list_mounting', component),
      ('list_terminals', component),
      ('list_wiring_ports', component),
      ('list_net_terminals', net),
      ('list_net_wires', net),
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

  test('reads cannot run actions and never enter an edit batch', () {
    for (final (prompt, code) in [
      ('Read undo', 'unknown_tool'),
      ('Čti insert_device {"kind":"fuse"}', 'unknown_tool'),
      ('Read list_findings {', 'invalid_json'),
      ('Read list_findings null', 'invalid_schema'),
      ('Read list_findings {"limit":51}', 'invalid_schema'),
      ('Read list_components {"op":"delete_selected"}', 'invalid_schema'),
      ('Read list_net_wires {}', 'invalid_schema'),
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
      expect(app.project, same(before));
      expect(app.proposal, isNull);
      expect(app.showingProposal, isFalse);
      expect(app.undoHistory, hasLength(1));
      expect(app.redoHistory, isEmpty);
    },
  );
}
