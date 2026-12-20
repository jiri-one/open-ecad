// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-analysis/tests/it/design_crate/ops.rs: transformed clipboard.
// openecraft-analysis/tests/it/model_crate/graphics.rs: reflected sector.
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/support.dart';
import 'clipboard_service_test.dart' show capture, prepare;
import 'connection_corner_ui_test.dart' show MemoryPersistence;

Future<EditorController> mountEditor(
  WidgetTester tester,
  EcadProject project,
) async {
  final app = EditorController(
    initialProject: project,
    persistence: MemoryPersistence(),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await tester.pumpAndSettle();
  app.viewport.focus();
  await tester.pump();
  return app;
}

Offset screenPoint(WidgetTester tester, EditorController app, Vec2 p) =>
    tester.getTopLeft(find.byType(SchematicCanvas)) +
    app.viewport.worldToLocal(p)!;

Future<void> rightClick(WidgetTester tester, Offset point) async {
  final mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await mouse.addPointer(location: point);
  await mouse.down(point);
  await mouse.up();
  await mouse.removePointer();
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final lang in ['cs', 'en']) {
    testWidgets('mirror a wired device from the menu and keyboard ($lang)', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = lang;
      final base = wiredPoles();
      final app = await mountEditor(tester, base);
      final export = ProjectExportService();
      final svg = export.svg(base);
      await rightClick(tester, screenPoint(tester, app, const Vec2(300, 300)));
      await tester.tap(find.text(l10n.mirrorSymbols));
      await tester.pumpAndSettle();
      expect(app.sheet.devices.first.mirrored, isTrue, reason: app.status);
      expect(app.undoHistory, hasLength(1));
      final mirrored = export.svg(app.project);
      expect(mirrored, isNot(svg));
      expect(
        export.svg(EcadProject.fromJson(jsonDecode(jsonEncode(app.project)))),
        mirrored,
      );
      app.undo();
      expect(export.svg(app.project), svg);
      app.redo();
      expect(export.svg(app.project), mirrored);
      app.select({'q'});
      app.viewport.focus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pumpAndSettle();
      expect(app.sheet.toJson(), base.pages.single.toJson());
      expect(export.svg(app.project), svg);
      expect(app.undoHistory, hasLength(2));
      await tester.tap(find.byTooltip(l10n.toolGroup));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w is CheckedPopupMenuItem &&
              w.child is Text &&
              (w.child as Text).data == l10n.editing,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.toolGroup));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining(l10n.mirrorSymbols).last);
      await tester.pumpAndSettle();
      expect(app.sheet.devices.first.mirrored, isTrue);
    });
  }

  testWidgets(
    'the prepared symbol follows M and R without editing the selection',
    (tester) async {
      final base = wiredPoles();
      final app = await mountEditor(tester, base);
      app
        ..select({'q'})
        ..setMode(CanvasMode.place, kind: DeviceKind.contactChangeover);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      final pending = app.placingDevice!;
      expect(pending.mirrored, isTrue);
      expect(pending.rotation, 90);
      expect(app.project, same(base));
      expect(app.canUndo, isFalse);
      await tester.tapAt(screenPoint(tester, app, const Vec2(750, 420)));
      await tester.pumpAndSettle();
      final saved = app.sheet.devices.last;
      expect(saved.id, pending.id, reason: app.status);
      expect(saved.mirrored, isTrue);
      expect(saved.rotation, 90);
      expect(app.sheet.devices.first.mirrored, isFalse);
      expect(app.undoHistory, hasLength(1));
    },
  );

  test(
    'a reflected copy carries terminals, wire bends, corner arms and a curved sector',
    () {
      final device = syntheticDevice(
        id: 'f',
        kind: DeviceKind.fuse,
        position: const Vec2(100, 100),
        rotation: 270,
      );
      final sheet = Sheet(
        id: 's',
        number: '1',
        name: 'Copy',
        devices: [device],
        corners: const [
          ConnectionCorner(
            id: 'c',
            position: Vec2(300, 100),
            orientation: CornerOrientation.topRight,
          ),
        ],
        wires: [
          Wire(
            id: 'w',
            from: const TerminalRef(deviceId: 'f', portId: 'out'),
            to: const CornerRef(cornerId: 'c', portId: 'b'),
            waypoints: const [Vec2(200, 100)],
            fromLeadLimit: 0,
          ),
        ],
        graphics: [
          DrawingElement(
            id: 'arc',
            kind: DrawingKind.path,
            position: const Vec2(180, 180),
            width: 10,
            height: 10,
            stroke: '#000000',
            path: [
              PathSegment(verb: PathVerb.moveTo, points: const [Vec2(10, 0)]),
              PathSegment(
                verb: PathVerb.cubicTo,
                points: const [Vec2(10, -6), Vec2(6, -10), Vec2(0, -10)],
              ),
            ],
          ),
        ],
      );
      final project = syntheticProject(id: 'p', name: 'Copy', pages: [sheet]);
      final paste = prepare(capture(project, {'f', 'c', 'arc'}), project);
      const reflect = SymbolTransform(mirrored: true);
      final mirrored = paste.transformed(reflect);
      final source = paste.preview.pages.single;
      expect(
        mirrored.transformed(reflect).preview.toJson(),
        paste.preview.toJson(),
      );
      final svg = ProjectExportService().svg(mirrored.preview);
      expect(svg, contains('M-10 0'));
      expect(svg, contains('C-10 -6 -6 -10 0 -10'));
      for (final turn in [0.0, 90.0, 180.0, 270.0]) {
        final result = mirrored.transformed(SymbolTransform(rotation: turn));
        final page = result.preview.pages.single;
        final wire = page.wires.single;
        final d = page.devices.single;
        Vec2 expected(Vec2 at) =>
            paste.anchor + reflect.vector(at - paste.anchor).rotated(turn);
        expect(
          worldPortPosition(d, 'out'),
          expected(worldPortPosition(source.devices.single, 'out')),
        );
        expect(
          page.corners.single.portPosition((wire.to as CornerRef).portId),
          expected(source.corners.single.portPosition('b')!),
        );
        expect(
          wire.waypoints.single,
          expected(source.wires.single.waypoints.single),
        );
        expect(SheetRouting(page).route(wire).conflict, isNull);
        expect(wire.fromLeadLimit, 0);
        final engine = ProjectEngine(project)
          ..execute(result.commandsAt(paste.anchor + const Vec2(500, 350)));
        expect(engine.project.pages.single.devices.last.mirrored, isTrue);
        expect(engine.project.pages.single.wires.last.fromLeadLimit, 0);
        expect(engine.undoHistory, hasLength(1));
      }
    },
  );
}
