// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/services/schematic_placement.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_editing_feedback_test.dart' as ui;

EditorController _editor() {
  final app = EditorController(
    initialProject: EcadProject(
      id: 'p',
      name: 'Test',
      pages: [Sheet(id: 's', number: '1', name: 'Test')],
    ),
    persistence: ui.MemoryPersistence(),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('occupied clicks do not consume numbers, strips or undo steps', () {
    final app = _editor();
    app.placeDevice(DeviceKind.threePoleBreaker, const Vec2(302, 196));
    final first = app.project;
    expect(app.sheet.devices.single.position, const Vec2(300, 200));
    for (final at in const [Vec2(300, 200), Vec2(330, 220), Vec2(370, 200)]) {
      app.placeDevice(DeviceKind.breaker, at);
      expect(app.status, occupiedMessage);
      expect(app.project, same(first));
    }
    app.placeTerminal(const Vec2(299, 203));
    expect(app.project, same(first));
    expect(app.project.terminalStrips, isEmpty);
    app.placeTerminal(const Vec2(278, 303));
    final placed = app.project;
    expect(app.sheet.devices.last.position, const Vec2(280, 300));
    app.placeTerminal(const Vec2(290, 300));
    expect(app.project, same(placed));
    app.placeTerminal(const Vec2(300, 300));
    expect(app.project.components.last.terminal!.number, '2');
    app.undo();
    expect(app.sheet.devices, hasLength(2));
    app.undo();
    expect(app.project.terminalStrips, isEmpty);
    app.undo();
    expect(app.sheet.devices, isEmpty);
  });

  test('moves and pastes reject collisions atomically on the target sheet', () {
    final app = _editor();
    app.placeDevice(DeviceKind.fuse, const Vec2(200, 200));
    final fuse = app.sheet.devices.single;
    app.rotateSelection();
    app.placeDevice(DeviceKind.terminal, const Vec2(230, 200));
    expect(app.status, occupiedMessage);
    app.placeTerminal(const Vec2(200, 350));
    final terminal = app.sheet.devices.last;
    final original = app.project;
    app.moveSelection(devices: {terminal.id: fuse.position}, graphics: {});
    expect(app.project, same(original));
    expect(app.status, occupiedMessage);
    final fragment = SchematicFragment.capture(
      project: original,
      sheet: app.sheet,
      selectedIds: {terminal.id},
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );
    final paste = fragment.prepare(
      project: original,
      target: app.sheet,
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );
    expect(app.execute(paste.commandsAt(fuse.position), 'Paste'), isFalse);
    expect(app.project, same(original));
    app.moveDevices({fuse.id: terminal.position, terminal.id: fuse.position});
    expect(app.sheet.devices.first.position, terminal.position);
    expect(app.sheet.devices.last.position, fuse.position);
    app.undo();
    expect(app.sheet.devices.first.position, fuse.position);
  });

  test(
    'one strip label per spatial run, independent of insertion order',
    () async {
      final app = _editor();
      app.placeDevice(DeviceKind.threePoleBreaker, const Vec2(300, 200));
      for (final x in [320.0, 280.0, 300.0, 500.0]) {
        app.placeTerminal(Vec2(x, 350));
      }
      final pieces = app.project.components.skip(1).toList();
      expect(pieces.map((c) => c.terminal!.stripId).toSet(), hasLength(1));
      expect(pieces.map((c) => c.terminal!.number), ['1', '2', '3', '4']);
      final resolver = app.resolver;
      expect(
        app.sheet.devices
            .skip(1)
            .map((d) => resolver.ports(d).first.node)
            .toSet(),
        hasLength(4),
      );
      final labels = layoutTerminalLabels(resolver, app.sheet);
      expect(labels[app.sheet.devices[2].id]!.map((l) => l.text), ['-X1', '2']);
      expect(labels[app.sheet.devices[1].id]!.single.text, '1');
      final exporter = ProjectExportService();
      final svg = exporter.svg(app.project);
      expect(RegExp('>-X1</text>').allMatches(svg), hasLength(2));
      for (final label in labels.values.expand((l) => l)) {
        expect(svg, contains('>${label.text}</text>'));
      }
      expect(
        ascii.decode((await exporter.pdf(app.project)).take(4).toList()),
        '%PDF',
      );
      app.setTerminalTool({PortSide.top, PortSide.bottom}, strip: null);
      app.placeTerminal(const Vec2(340, 350));
      final all =
          layoutTerminalLabels(
            app.resolver,
            app.sheet,
          ).values.expand((l) => l).toList();
      expect(all.where((l) => l.bold).map((l) => l.text), [
        '-X1',
        '-X2',
        '-X1',
      ]);
      for (final (i, label) in all.indexed) {
        for (final other in all.skip(i + 1)) {
          expect(label.bounds.overlaps(other.bounds), isFalse);
        }
      }
    },
  );

  test('copying terminals preserves separate strips and numbers in each', () {
    final app = _editor();
    app.placeTerminal(const Vec2(200, 200));
    app.setTerminalTool({PortSide.top, PortSide.bottom}, strip: null);
    app.placeTerminal(const Vec2(200, 300));
    final second = app.project.components.last;
    app.duplicateSelection();
    expect(app.resolver.fullDesignation(app.project.components.last), '-X2:2');
    final copy = app.duplicateInventoryComponent(second)!;
    expect(app.resolver.fullDesignation(copy), '-X2:3');
    final fragment = SchematicFragment.capture(
      project: app.project,
      sheet: app.sheet,
      selectedIds: app.sheet.devices.take(2).map((d) => d.id).toSet(),
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );
    final paste = fragment.prepare(
      project: app.project,
      target: app.sheet,
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );
    expect(
      app.execute(paste.commandsAt(const Vec2(600, 200)), 'Paste'),
      isTrue,
    );
    expect(app.project.components.skip(4).map(app.resolver.fullDesignation), [
      '-X1:2',
      '-X2:4',
    ]);
  });

  test('a reused strip name cannot merge two copied strips', () {
    final app = _editor();
    app.placeTerminal(const Vec2(200, 200));
    app.setTerminalTool({PortSide.top, PortSide.bottom}, strip: null);
    app.placeTerminal(const Vec2(220, 200));
    final fragment = SchematicFragment.capture(
      project: app.project,
      sheet: app.sheet,
      selectedIds: app.sheet.devices.map((d) => d.id).toSet(),
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );
    final [first, second] = app.project.terminalStrips;
    final moved = ComponentReference(
      context: StructureContext(locationPath: ['OTHER']),
      localDesignation: 'X1',
    );
    expect(
      app.execute([
        UpdateTerminalStrip(first.copyWith(reference: moved)),
        UpdateTerminalStrip(second.copyWith(reference: first.reference)),
      ], 'Rename'),
      isTrue,
    );
    final paste = fragment.prepare(
      project: app.project,
      target: app.sheet,
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );
    final [a, b] = paste.preview.components;
    expect(b.terminal!.stripId, second.id);
    expect(a.terminal!.stripId, isNot(second.id));
  });

  test('rotated terminal columns regroup after moving a member', () {
    final app = _editor();
    app.placeTerminal(const Vec2(300, 350));
    app.placeTerminal(const Vec2(300, 370));
    app.selectAll();
    app.rotateSelection();
    String svg() => ProjectExportService().svg(app.project);
    expect(RegExp('>-X1</text>').allMatches(svg()), hasLength(1));
    app.moveDevices({app.sheet.devices.first.id: const Vec2(300, 200)});
    expect(RegExp('>-X1</text>').allMatches(svg()), hasLength(2));
    app.undo();
    expect(RegExp('>-X1</text>').allMatches(svg()), hasLength(1));
  });

  testWidgets(
    'hide the strip label without renaming or disconnecting a terminal',
    (tester) async {
      final app = _editor();
      app.placeTerminal(const Vec2(550, 390));
      app.placeTerminal(const Vec2(570, 390));
      await ui.mountEditor(tester, app);
      await ui.doubleClickSymbol(tester);
      await ui.click(tester, 'Skrýt označení svorkovnice');
      await ui.click(tester, 'Použít vlastnosti');
      final saved = EcadProject.fromJson(
        jsonDecode(jsonEncode(app.project.toJson())),
      );
      expect(
        (saved.pages.single.devices.first.symbol as TerminalSymbolSpec)
            .hideStripLabel,
        isTrue,
      );
      expect(
        ProjectResolver(saved).fullDesignation(saved.components.first),
        '-X1:1',
      );
      final svg = ProjectExportService().svg(saved);
      expect(svg, isNot(contains('>-X1</text>')));
      expect(svg, contains('>1</text>'));
      expect(svg, contains('>2</text>'));
      app.undo();
      expect(ProjectExportService().svg(app.project), contains('>-X1</text>'));
      await tester.pumpAndSettle();
      await ui.click(tester, 'Vybrat svorkovnici na listu');
      expect(app.selectedIds, app.sheet.devices.map((d) => d.id).toSet());
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
