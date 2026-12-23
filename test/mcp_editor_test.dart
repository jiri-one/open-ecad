// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:ecad_core/src/mcp/channel.dart' show channelName;
import 'package:ecad_core/src/mcp/unix_socket.dart' show unixChannelDirectory;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/mounting_canvas.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../packages/ecad_core/test/cable_fixture.dart';
import '../packages/ecad_core/test/cabinet_route_fixture.dart';
import '../packages/ecad_core/test/support.dart';
import 'mirror_test.dart' show mountEditor, screenPoint;
import 'tooltip_finder.dart';

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

typedef Json = Map<String, Object?>;

Future<McpBroker> _pair(WidgetTester tester, EditorController app) async {
  await _tap(tester, findTooltip(l10n.mcpTitle));
  expect(find.text(l10n.mcpPair), findsOneWidget);
  await tester.runAsync(app.startMcp);
  await tester.pumpAndSettle();
  final host = app.mcp!;
  expect(find.text(host.code!), findsOneWidget);
  final client = McpBroker(host.code);
  addTearDown(client.close);
  final waiting = await tester.runAsync(
    () => client.call('editor_status', {}, 'Test editor'),
  );
  expect(waiting!['status'], 'awaiting_confirmation');
  await tester.pumpAndSettle();
  expect(find.text(l10n.mcpClient('Test editor', pid)), findsOneWidget);
  expect(host.session, isNull);
  await _tap(tester, find.text(l10n.mcpConnect));
  expect(app.mcpProposal, isNull);
  expect(find.text(l10n.mcpWait), findsOneWidget);
  await _tap(tester, find.text(l10n.close));
  return client;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('closing the last project disconnects its live MCP session', (
    tester,
  ) async {
    final doc = await mountEditor(tester, wiredPoles());
    final workspace =
        tester.widget<EditorWorkspace>(find.byType(EditorWorkspace)).workspace!;
    await _pair(tester, doc);
    final host = doc.mcp!;
    expect(host.session, isNotNull);
    expect(await tester.runAsync(() => workspace.closeDocument(doc)), isTrue);
    await tester.pumpAndSettle();
    expect(host.closed, isTrue);
    expect(host.session, isNull);
    expect(doc.mcp, isNull);
    expect(workspace.activeOrNull, isNull);
    expect(findTooltip(l10n.mcpTitle), findsNothing);
    workspace.create();
    await tester.pumpAndSettle();
    expect(workspace.active.mcp, isNull);
    expect(findTooltip(l10n.mcpTitle), findsOneWidget);
  }, skip: !McpHost.supported);

  testWidgets('window destruction waits for every unused pairing code', (
    tester,
  ) async {
    final first = await mountEditor(tester, wiredPoles());
    final editor = find.byType(EditorWorkspace);
    final workspace = tester.widget<EditorWorkspace>(editor).workspace!;
    final other = EditorController(
      initialProject: wiredPoles().copyWith(id: 'other'),
      persistence: first.persistence,
    );
    workspace.add(other);
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future.wait([first.startMcp(), other.startMcp()]),
    );
    final hosts = [first.mcp!, other.mcp!];
    final paths = [
      for (final host in hosts) unixChannelDirectory(channelName(host.code!)),
    ];
    expect(paths.every((path) => path.existsSync()), isTrue);
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    var destroyed = false;
    var cleanedUp = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'destroy') {
        destroyed = true;
        cleanedUp =
            hosts.every((host) => host.closed) &&
            paths.every((path) => !path.existsSync());
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final listener = tester.state(editor) as WindowListener;
    await tester.runAsync(listener.onWindowClose as Future<void> Function());
    expect(destroyed, isTrue);
    expect(cleanedUp, isTrue);
    await tester.pumpAndSettle();
  }, skip: !Platform.isLinux);

  for (final language in ['cs', 'en']) {
    testWidgets(
      'Windows pairing shows the bundled CLI command ($language)',
      (tester) async {
        final original = Languages.current;
        addTearDown(() => Languages.current = original);
        Languages.current = language;
        final app = await mountEditor(tester, wiredPoles());
        await _tap(tester, findTooltip(l10n.mcpTitle));
        await tester.runAsync(app.startMcp);
        await tester.pumpAndSettle();
        expect(find.textContaining(r'.\open_ecad_cli.exe mcp'), findsOneWidget);
        expect(find.textContaining('OPEN_ECAD_PAIR_CODE'), findsOneWidget);
        await tester.runAsync(app.mcp!.close);
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      skip: !McpHost.supported,
    );

    testWidgets('review one live batch, reject, apply and undo ($language)', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final base = wiredPoles();
      final app = await mountEditor(tester, base);
      final client = await _pair(tester, app);
      Future<Json> call(String name, [Json args = const {}]) async =>
          (await tester.runAsync(
            () => client.call(name, args, 'Test editor'),
          ))!;
      final status = await call('editor_status');
      final batch = {
        'requestId': 'change',
        'documentId': status['documentId'],
        'sessionId': status['sessionId'],
        'sheetId': app.activeSheetId,
        'baseRevision': status['revision'],
        'issuedAt': status['now'],
        'selectedDeviceIds': ['q'],
        'actions': [
          {'op': 'delete_selected'},
          {'op': 'insert_device', 'kind': 'fuse'},
        ],
      };
      app.setMode(CanvasMode.wire);
      expect((await call('propose_actions', batch))['code'], 'editor_busy');
      app.setMode(CanvasMode.select);
      expect((await call('propose_actions', batch))['status'], 'pending');
      await tester.pumpAndSettle();
      expect(app.project, same(base));
      expect(app.canUndo, isFalse);
      final first = app.mcpProposal!;
      expect(
        first.affected.where((a) => a.type == 'wire' && a.change == 'deleted'),
        hasLength(3),
      );
      await _tap(tester, find.widgetWithText(FilledButton, l10n.mcpReview));
      final dialog = find.byType(Dialog);
      final drawing = find.descendant(
        of: dialog,
        matching: find.byType(SchematicCanvas),
      );
      expect(
        tester.widget<SchematicCanvas>(drawing).project,
        same(first.after),
      );
      expect(
        find.text(l10n.mcpTotals(first.affected.length, 4, 3)),
        findsOneWidget,
      );
      final delta = first.preview.delta;
      expect(
        find.text(
          l10n.mcpFindings(
            delta.introduced.length,
            delta.resolved.length,
            delta.persisting.length,
          ),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.widgetWithText(TextButton, l10n.mcpBefore));
      expect(tester.widget<SchematicCanvas>(drawing).project, same(base));
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, l10n.applyChanges),
            )
            .onPressed,
        isNull,
      );
      await _tap(tester, find.text(l10n.mcpReject));
      expect(app.project, same(base));
      expect(app.canUndo, isFalse);
      expect((await call('propose_actions', batch))['status'], 'rejected');
      final next = {...batch, 'requestId': 'next'};
      expect((await call('propose_actions', next))['status'], 'pending');
      await tester.pumpAndSettle();
      final preview = app.mcpProposal!;
      await _tap(tester, find.widgetWithText(FilledButton, l10n.mcpReview));
      await _tap(tester, find.text(l10n.applyChanges));
      expect(jsonEncode(app.project), jsonEncode(preview.after));
      expect(app.undoHistory, hasLength(1));
      expect(app.changesSaved, isTrue);
      expect((await call('propose_actions', next))['status'], 'applied');
      app.undo();
      await tester.pumpAndSettle();
      expect(app.canUndo, isFalse);
      expect(app.sheet.devices, base.pages.single.devices);
      expect(app.sheet.wires, base.pages.single.wires);
      expect((await call('project_info'))['revision'], 2);
      await _tap(tester, findTooltip(l10n.mcpTitle));
      await _tap(tester, find.text(l10n.mcpDisconnect));
      expect(app.mcp, isNull);
      expect((await call('project_info'))['code'], 'disconnected');
      await _tap(tester, find.text(l10n.close));
    }, skip: !McpHost.supported);
  }

  testWidgets(
    'a nailboard proposal shows the new sheet before a single undoable edit',
    (tester) async {
      final p = cableProject();
      final h = HarnessIndex(p).select('H1', ['link']);
      final base = p.copyWith(harnesses: [h]);
      final app = await mountEditor(tester, base);
      final client = await _pair(tester, app);
      final status =
          (await tester.runAsync(
            () => client.call('editor_status', {}, 'Test editor'),
          ))!;
      final reply = await tester.runAsync(
        () => client.call('propose_actions', {
          'requestId': 'board',
          'documentId': status['documentId'],
          'sessionId': status['sessionId'],
          'sheetId': app.activeSheetId,
          'baseRevision': status['revision'],
          'issuedAt': status['now'],
          'selectedDeviceIds': <String>[],
          'actions': [
            {'op': 'add_nailboard', 'harnessId': h.id},
          ],
        }, 'Test editor'),
      );
      expect(reply!['status'], 'pending');
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(FilledButton, l10n.mcpReview));
      final drawing = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(SchematicCanvas),
      );
      expect(tester.widget<SchematicCanvas>(drawing).sheet.harnessId, h.id);
      expect(app.project, same(base));
      await _tap(tester, find.text(l10n.applyChanges));
      expect(app.project.pages.last.harnessId, h.id);
      app.undo();
      await tester.pumpAndSettle();
      expect(app.project.sameContent(base), isTrue);
      expect(app.canUndo, isFalse);
    },
    skip: !McpHost.supported,
  );

  testWidgets('compare a duct on the mounting view before approval and undo', (
    tester,
  ) async {
    final p = routedPanel(withDuct: false);
    final app = await mountEditor(tester, p);
    await _pair(tester, app);
    final session = app.mcp!.session!;
    final status = await session.call('editor_status', {});
    final reply = await tester.runAsync(
      () => session.call('propose_actions', {
        'requestId': 'cabinet',
        'documentId': status['documentId'],
        'sessionId': status['sessionId'],
        'sheetId': app.activeSheetId,
        'baseRevision': status['revision'],
        'issuedAt': status['now'],
        'selectedDeviceIds': <String>[],
        'actions': [
          {
            'op': 'set_duct',
            'name': 'K1',
            'materialComponentId': 'stock',
            'axis': 'horizontal',
            'lengthMm': 220,
            'xMm': 30,
            'yMm': 40,
          },
        ],
      }),
    );
    expect(reply!['status'], 'pending', reason: reply.toString());
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(FilledButton, l10n.mcpReview));
    MountingLayout preview() =>
        tester
            .widget<MountingPreview>(find.byType(MountingPreview))
            .resolver
            .layouts['panel']!;
    expect(preview().ducts.single.name, 'K1');
    await _tap(tester, find.widgetWithText(TextButton, l10n.mcpBefore));
    expect(preview().ducts, isEmpty);
    expect(app.project, same(p));
    await _tap(tester, find.widgetWithText(TextButton, l10n.mcpAfter));
    await _tap(tester, find.text(l10n.applyChanges));
    expect(app.activeLayout!.ducts.single.name, 'K1');
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pumpAndSettle();
    expect(app.project.sameContent(p), isTrue);
  }, skip: !McpHost.supported);

  testWidgets('manual work, existing proposals and replacement documents win', (
    tester,
  ) async {
    final app = await mountEditor(tester, wiredPoles());
    final client = await _pair(tester, app);
    final session = app.mcp!.session!;
    final status = await session.call('editor_status', {});
    Future<Json> propose(Json args) async =>
        (await tester.runAsync(() => session.call('propose_actions', args)))!;
    final batch = {
      'requestId': 'manual',
      'documentId': status['documentId'],
      'sessionId': status['sessionId'],
      'sheetId': app.activeSheetId,
      'baseRevision': status['revision'],
      'issuedAt': status['now'],
      'selectedDeviceIds': ['q'],
      'actions': [
        {'op': 'delete_selected'},
      ],
    };
    final drag = await tester.startGesture(
      screenPoint(tester, app, const Vec2(300, 300)),
    );
    await drag.moveBy(const Offset(45, 0));
    await tester.pump();
    expect(app.viewport.hasActiveGesture, isTrue);
    expect((await propose(batch))['code'], 'editor_busy');
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(app.canUndo, isFalse);
    final prompt = app.sendPrompt(l10n.addAMotorBranch);
    await tester.pumpAndSettle();
    await prompt;
    final local = app.proposal;
    expect(local, isNotNull);
    expect((await propose(batch))['code'], 'editor_busy');
    expect(app.proposal, same(local));
    app.discardProposal();
    expect((await propose(batch))['status'], 'pending');
    final stale = app.mcpProposal!;
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(FilledButton, l10n.mcpReview));
    expect(app.execute([const RenameProject('Manual')], 'Manual'), isTrue);
    expect(app.mcpProposal, isNull);
    expect(app.applyMcp(stale), isFalse);
    await tester.pumpAndSettle();
    expect(find.text(l10n.mcpStale), findsOneWidget);
    expect(find.text(l10n.applyChanges), findsNothing);
    await _tap(tester, find.text(l10n.close));
    expect((await propose(batch))['code'], 'stale_revision');
    expect(app.project.name, 'Manual');
    expect(app.undoHistory, hasLength(1));
    expect(
      (await propose({
        ...batch,
        'requestId': 'last',
        'baseRevision': 1,
      }))['status'],
      'pending',
    );
    final last = app.mcpProposal!;
    app.newProject();
    expect(app.mcp, isNull);
    expect(app.applyMcp(last), isFalse);
    expect(
      (await tester.runAsync(
        () => client.call('editor_status', {}, 'Test editor'),
      ))!['code'],
      'disconnected',
    );
    await tester.pumpAndSettle();
  }, skip: !McpHost.supported);
}
