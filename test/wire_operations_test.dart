// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connection_corner_ui_test.dart' as ui;
import 'model_fixtures.dart';

EcadProject _project({bool blocked = false, double x = 500}) => testProject(
  id: 'p',
  name: 'Wiring',
  pages: [
    Sheet(
      id: 's',
      name: 'Sheet',
      number: '1',
      showFrame: false,
      devices: [
        testBuiltin(
          id: 'q',
          kind: DeviceKind.breaker,
          designation: '-Q1',
          position: const Vec2(300, 150),
        ),
        testBuiltin(
          id: 'k',
          kind: DeviceKind.breaker,
          designation: '-K1',
          position: Vec2(x, 500),
        ),
        if (blocked)
          testBuiltin(
            id: 'f',
            kind: DeviceKind.fuse,
            designation: '-F1',
            position: const Vec2(400, 300),
          ),
      ],
    ),
  ],
);

EditorController _editor(EcadProject project) {
  final app = EditorController(
    initialProject: project,
    persistence: ui.MemoryPersistence(),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  return app;
}

Future<void> _mount(WidgetTester tester, EditorController app) async {
  tester.view.physicalSize = const Size(1100, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: ListenableBuilder(
        listenable: app,
        builder:
            (context, _) => SchematicCanvas(
              sheet: app.sheet,
              project: app.project,
              selectedIds: app.selectedIds,
              mode: app.mode,
              placingKind: app.placingKind,
              terminalSides: app.terminalSides,
              showGrid: false,
              palette: const CanvasPalette(
                background: Colors.white,
                paper: Colors.white,
                ink: Colors.black,
                muted: Colors.black,
                grid: Colors.grey,
                selection: Colors.blue,
                wire: Colors.black,
                sheetBorder: Colors.black,
              ),
              controller: app.viewport,
              onSelectionChanged: app.select,
              onMoveDevices: app.moveDevices,
              onPlaceDevice: app.placeDevice,
              onConnect: app.connect,
              onDeleteWire: app.deleteWire,
              onPlacementError: app.reportStatus,
            ),
      ),
    ),
  );
  app.viewport.reset();
  await tester.pump();
}

const _connect = {
  'op': 'connect',
  'from': '-Q1:2',
  'to': '-K1:1',
  'via': [
    {'x': 300, 'y': 300},
    {'x': 500, 'y': 300},
  ],
};
const _a = TerminalRef(deviceId: 'q', portId: 'out');
const _b = TerminalRef(deviceId: 'k', portId: 'in');
const _via = [Vec2(300, 300), Vec2(500, 300)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('assistant resolves terminal names and reports the nets in preview', () {
    final project = _project();
    final assistant = AssistantService();
    final proposal = assistant.fromActions(
      [_connect],
      project: project,
      sheetId: 's',
    );
    expect(proposal.canApply, isTrue, reason: proposal.message);
    expect(proposal.message, contains('Spojí se sítě [-Q1:2] a [-K1:1]'));
    final preview = proposal.preview(project);
    final wire = preview.pages.single.wires.single;
    expect((wire.from, wire.to), (_a, _b));
    expect(wire.waypoints, _via);
    final engine = ProjectEngine(project)..execute(proposal.commands);
    expect(engine.project.toJson(), preview.toJson());
    final again = assistant.propose(
      'Propoj -K1:1 a -Q1:2',
      project: preview,
      sheetId: 's',
    );
    expect(again.code, 'duplicate_connection');
    expect(again.canApply, isFalse);
  });

  test('assistant and editor reject the same blocked route', () {
    final project = _project(blocked: true);
    final proposal = AssistantService().fromActions(
      [_connect],
      project: project,
      sheetId: 's',
    );
    expect(proposal.code, 'no_route');
    expect(proposal.message, contains('Posuňte přístroj'));
    expect(proposal.preview(project), same(project));
    final app = _editor(project)..connect(_a, _b, _via);
    expect(app.status, proposal.message);
    expect(app.project, same(project));
    expect(app.canUndo, isFalse);
  });

  testWidgets(
    'intermediate clicks preview one wire and Escape discards every point',
    (tester) async {
      final app = _editor(_project())..setMode(CanvasMode.wire);
      await _mount(tester, app);
      final before = app.project;
      Future<void> start() async {
        for (final point in const [
          Offset(300, 160),
          Offset(302, 298),
          Offset(501, 301),
        ]) {
          await tester.tapAt(point);
          await tester.pump();
        }
      }

      await start();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(500, 460));
      await mouse.moveTo(const Offset(500, 480));
      await tester.pump();
      final bounds = <Rect>[];
      expect(
        find
            .descendant(
              of: find.byType(SchematicCanvas),
              matching: find.byType(CustomPaint),
            )
            .first,
        paints..everything((method, args) {
          if (method == #drawPath &&
              ((args.last as Paint).strokeWidth - 1.6).abs() < .001) {
            bounds.add((args.first as Path).getBounds());
          }
          return true;
        }),
      );
      final preview = bounds.reduce((a, b) => a.expandToInclude(b));
      expect(preview.top, 160);
      expect(preview.bottom, greaterThan(474));
      expect(preview.left, 300);
      expect(preview.right, 500);
      await mouse.removePointer();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(app.project, same(before));
      await start();
      await tester.tapAt(const Offset(500, 490));
      await tester.pump();
      expect(app.sheet.wires.single.waypoints, _via);
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.sheet.wires, isEmpty);
      await tester.pump();
    },
  );
}
