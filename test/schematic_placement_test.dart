// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/services/schematic_placement.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_editing_feedback_test.dart' as ui;
import 'wiring_fixtures.dart';

class _ObservedWire extends Wire {
  _ObservedWire()
    : super(
        id: 'wire',
        from: const TerminalRef(deviceId: 'a', portId: 'p'),
        to: const TerminalRef(deviceId: 'b', portId: 'p'),
      );
  int reads = 0;
  @override
  List<Vec2> get waypoints {
    reads++;
    return super.waypoints;
  }
}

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

SchematicFragment _copy(EditorController app, Iterable<Device> devices) =>
    SchematicFragment.capture(
      project: app.project,
      sheet: app.sheet,
      selectedIds: devices.map((device) => device.id).toSet(),
      sessionId: 'session',
      instanceId: 'instance',
      generation: 1,
    );

ClipboardPlacement _preparePaste(
  EditorController app,
  SchematicFragment fragment,
) => fragment.prepare(
  project: app.project,
  target: app.sheet,
  sessionId: 'session',
  instanceId: 'instance',
  generation: 1,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'a wire-only edit does not reroute the sheet to compare body bounds',
    () {
      final before = wiringScene();
      final wire = _ObservedWire();
      final after = before.copyWith(
        pages: [
          before.pages.single.copyWith(wires: [wire]),
        ],
      );
      checkSchematicPlacement(before, after);
      expect(wire.reads, 0);
    },
  );

  test('successive assistant previews can both be applied', () async {
    final app = _editor();
    for (var i = 0; i < 2; i++) {
      await app.sendPrompt('Přidej třípólový jistič');
      expect(app.showingProposal, isTrue, reason: app.status);
      app.applyProposal();
      expect(app.sheet.devices, hasLength(i + 1), reason: app.status);
      expect(app.sheet.devices.last.kind, DeviceKind.threePoleBreaker);
    }
  });

  test(
    'explicit colliding coordinates never produce an applicable proposal',
    () {
      final app = _editor();
      app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
      final proposal = app.assistant.fromActions(
        [
          {'op': 'insert_device', 'kind': 'breaker', 'x': 300, 'y': 200},
        ],
        project: app.project,
        sheetId: app.sheet.id,
      );
      expect(proposal.canApply, isFalse);
      expect(proposal.message, contains(occupiedMessage));
    },
  );

  void extendDescription(EditorController app) {
    final first = app.project.components.first;
    app.execute([
      UpdateComponent(
        first.copyWith(
          description: 'Jistič zásuvkového okruhu v kuchyni a jídelně',
        ),
      ),
    ], 'Popis');
  }

  test(
    'stacked breakers keep both port numbers clear of their automatic wire',
    () {
      final app = _editor();
      app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
      app.placeDevice(DeviceKind.breaker, const Vec2(300, 240));
      final [upper, lower] = app.sheet.devices;
      final a = layoutPortAnnotations(app.resolver, upper).last;
      final b = layoutPortAnnotations(app.resolver, lower).first;
      expect(a.bounds.overlaps(b.bounds), isFalse);
      final wire = AutoConnect.wires(app.sheet).single;
      final stroke = strokeAreas(app.resolver.wirePath(app.sheet, wire)).single;
      final svg = ProjectExportService().svg(app.project);
      for (final pin in [a, b]) {
        expect(pin.bounds.overlaps(stroke), isFalse);
        final match = RegExp(
          '<text x="([^ "]+)[^"]*" y="([^"]+)" font-size="9" fill="#26374d">${pin.text}</text>',
        ).allMatches(svg);
        expect(
          match.any(
            (m) =>
                (double.parse(m[1]!) - pin.bounds.left).abs() < .000001 &&
                (double.parse(m[2]!) - pin.baselines.single).abs() < .000001,
          ),
          isTrue,
        );
      }
    },
  );

  test(
    'a longer component caption moves to the free side on the unchanged sheet',
    () {
      final app = _editor();
      app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
      app.placeDevice(DeviceKind.breaker, const Vec2(460, 200));
      final sheet = app.sheet;
      final [left, right] = sheet.devices;
      final body = symbolBounds(left);
      final before =
          SchematicLayout(app.resolver, sheet).captionAreas[left.id]!;
      expect(before.left, greaterThan(body.right));
      extendDescription(app);
      expect(app.sheet, same(sheet));
      expect(app.project.components.first.description, isNotEmpty);
      final area = SchematicLayout(app.resolver, sheet).captionAreas[left.id]!;
      expect(area.right, lessThan(body.left));
      expect(area.overlaps(symbolBounds(right)), isFalse);
      final svg = ProjectExportService().svg(app.project);
      final description =
          RegExp(
            '<text x="([^ "]+)[^"]*" [^>]+>Jistič zásuvkového',
          ).firstMatch(svg)!;
      expect(double.parse(description[1]!), closeTo(area.left, .001));
      app.undo();
      expect(
        SchematicLayout(app.resolver, app.sheet).captionAreas[left.id],
        before,
      );
    },
  );

  test(
    'a remote contact moves the coil reference away from an existing terminal',
    () {
      final app = _editor();
      app.placeDevice(DeviceKind.coil, const Vec2(300, 200));
      app.placeTerminal(const Vec2(420, 220));
      final [coil, terminal] = app.sheet.devices;
      expect(
        app.execute([
          AddSheet(Sheet(id: 's2', number: '020225-CH1', name: 'Two')),
        ], 'page'),
        isTrue,
      );
      expect(
        app.addOccurrence(
          app.project.components.first,
          kind: DeviceKind.contactNo,
          sheetId: 's2',
          position: const Vec2(400, 300),
        ),
        isTrue,
        reason: app.status,
      );
      final link = layoutDeviceCrossReferences(app.resolver, coil).single;
      expect(link.bounds.overlaps(symbolBounds(terminal)), isFalse);
      expect(link.text, contains('020225-CH1'));
      final svg = ProjectExportService().svg(app.project, sheetId: 's');
      final ref =
          RegExp(
            '<text data-cross-reference="[^"]+" x="([^ "]+)[^"]*" y="([^"]+)" [^>]+>viz 020225-CH1',
          ).firstMatch(svg)!;
      expect(double.parse(ref[1]!), closeTo(link.bounds.left, .001));
      expect(double.parse(ref[2]!), closeTo(link.baseline, .001));
      app.undo();
      expect(layoutDeviceCrossReferences(app.resolver, coil), isEmpty);
    },
  );

  test('further occurrence skips positions blocked by a long caption', () {
    final app = _editor();
    app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
    extendDescription(app);
    expect(
      app.addOccurrence(
        app.project.components.single,
        functionId: app.sheet.devices.single.functionId,
        kind: DeviceKind.breaker,
        mode: OccurrenceMode.reference,
      ),
      isTrue,
      reason: app.status,
    );
    expect(app.sheet.devices, hasLength(2));
  });

  test('duplicate shifts past the existing description', () {
    final app = _editor();
    app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
    extendDescription(app);
    app.select({app.sheet.devices.single.id});
    app.duplicateSelection();
    expect(app.sheet.devices, hasLength(2), reason: app.status);
    expect(app.sheet.devices.last.position.x, greaterThan(460));
  });

  test(
    'moving a group preserves pre-existing overlaps but cannot create new ones',
    () {
      final app = _editor();
      app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
      app.placeDevice(DeviceKind.breaker, const Vec2(460, 200));
      app.placeTerminal(const Vec2(300, 500));
      extendDescription(app);
      void move(double dy) => app.moveDevices({
        for (final d in app.sheet.devices.take(2))
          d.id: d.position + Vec2(0, dy),
      });
      move(100);
      expect(app.sheet.devices.first.position.y, 300);
      final original = app.project;
      move(200);
      expect(app.project, same(original));
      expect(app.status, occupiedMessage);
    },
  );

  test('a terminal number clears the port immediately above it', () {
    final app = _editor();
    app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
    app.placeTerminal(const Vec2(300, 250));
    final ports = layoutPortAnnotations(app.resolver, app.sheet.devices.first);
    final labels = layoutTerminalLabels(app.resolver, app.sheet);
    final number = labels[app.sheet.devices.last.id]!.last.bounds;
    expect(ports.any((p) => p.bounds.overlaps(number)), isFalse);
    expect((number.center.dy - 250).abs(), lessThan(20));
  });

  test(
    'the wrapped description reserves the same space on screen and in print',
    () {
      final app = _editor();
      app.placeDevice(DeviceKind.breaker, const Vec2(300, 200));
      extendDescription(app);
      final original = app.project;
      const position = Vec2(360, 230);
      final body = placementBounds(DeviceKind.terminal, position);
      final device = app.sheet.devices.single;
      final layout = SchematicLayout(app.resolver, app.sheet);
      expect(layout.captions[device.id]!.overlaps(body), isTrue);
      expect(
        layout.captionLines[device.id]!
            .skip(2)
            .any((line) => line.bounds.overlaps(body)),
        isTrue,
      );
      final occupancy = SchematicOccupancy(app.sheet, app.resolver);
      expect(occupancy.blocksInsertion(body), isTrue);
      app.placeTerminal(position);
      expect(app.project, same(original));
      expect(app.status, occupiedMessage);
    },
  );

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
    final fragment = _copy(app, [terminal]);
    final paste = _preparePaste(app, fragment);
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
    final fragment = _copy(app, app.sheet.devices.take(2));
    final paste = _preparePaste(app, fragment);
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
    final fragment = _copy(app, app.sheet.devices);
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
    final paste = _preparePaste(app, fragment);
    final [a, b] = paste.preview.components;
    expect(b.terminal!.stripId, second.id);
    expect(a.terminal!.stripId, isNot(second.id));
  });

  test('rotated terminal columns regroup after moving a member', () {
    final app = _editor();
    app.setTerminalTool({PortSide.top}, strip: null);
    app.placeTerminal(const Vec2(300, 350));
    app.placeTerminal(const Vec2(300, 370));
    app.cancelTool();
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
      await ui.click(tester, 'Vybrat svorkovnici na listu');
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text('Před výběrem svorkovnice použijte změny vlastností.'),
        findsOneWidget,
      );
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
