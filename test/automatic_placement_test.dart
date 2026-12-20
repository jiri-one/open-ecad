// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/schematic_placement.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'connection_corner_ui_test.dart' as ui;

const _breaker = {'op': 'insert_device', 'kind': 'breaker'};
const _earth = {'op': 'insert_device', 'kind': 'earth'};

EcadProject _project(Sheet sheet) => EcadProject(
  id: 'p',
  name: 'Project',
  pages: [sheet],
  continuationLinks: const [
    ContinuationLink(id: 'p1', label: 'L'),
    ContinuationLink(id: 'p2', label: 'P'),
  ],
);

List<ContinuationMarker> _markers(double y) => [
  ContinuationMarker(
    id: 'm1',
    linkId: 'p1',
    position: Vec2(40, y),
    direction: PortSide.right,
  ),
  ContinuationMarker(
    id: 'm2',
    linkId: 'p2',
    position: Vec2(520, y),
    direction: PortSide.left,
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final blank = Sheet(id: 's', name: 'Sheet', number: '1');
  EditorController editor(Sheet sheet) {
    final app = EditorController(
      initialProject: _project(sheet),
      persistence: ui.MemoryPersistence(),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  test('a batch of automatically placed breakers adds no connections', () {
    final project = _project(blank);
    final proposal = AssistantService().fromActions(
      List.filled(20, _breaker),
      project: project,
      sheetId: blank.id,
    );
    expect(proposal.canApply, isTrue, reason: proposal.message);
    final sheet = proposal.preview(project).pages.single;
    expect(sheet.devices, hasLength(20));
    expect(AutoConnect.wires(sheet), isEmpty);
  });

  test('only explicit coordinates may connect a breaker to a free port', () {
    final app = editor(blank);
    app.placeDevice(DeviceKind.breaker, const Vec2(200, 200));
    const cursor = Vec2(200, 500);
    Sheet preview(Map<String, Object> action) {
      final proposal = app.assistant.fromActions(
        [action],
        project: app.project,
        sheetId: blank.id,
        insertionPoint: cursor,
      );
      expect(proposal.canApply, isTrue, reason: proposal.message);
      return proposal.preview(app.project).pages.single;
    }

    final automatic = preview(_breaker);
    expect(automatic.devices, hasLength(2));
    expect(automatic.devices.last.position, isNot(cursor));
    expect(AutoConnect.wires(automatic), isEmpty);

    final explicit = preview({..._breaker, 'x': cursor.x, 'y': cursor.y});
    expect(explicit.devices.last.position, cursor);
    expect(AutoConnect.automaticWires(explicit), hasLength(1));
  });

  test('Ctrl+D keeps a rotated breaker disconnected from its copy', () {
    final app = editor(blank);
    app.placeDevice(DeviceKind.breaker, const Vec2(200, 200));
    app.rotateSelection();
    final original = app.sheet.devices.single;
    expect(original.rotation, 90);
    app.duplicateSelection();
    expect(app.sheet.devices, hasLength(2), reason: app.status);
    final copy = app.sheet.devices.last;
    expect(copy.rotation, original.rotation);
    expect(copy.position.x, greaterThan(original.position.x));
    expect(copy.position.y, isNot(original.position.y));
    expect(AutoConnect.wires(app.sheet), isEmpty);
    app.undo();
    expect(app.sheet.devices.single.id, original.id);
  });

  test('a copy near the bottom edge can use the row above', () {
    final app = editor(blank);
    app.placeDevice(DeviceKind.breaker, const Vec2(200, 620));
    app.rotateSelection();
    app.duplicateSelection();
    expect(app.sheet.devices, hasLength(2), reason: app.status);
    final copy = app.sheet.devices.last;
    expect(copy.position.y, lessThan(620));
    expect(AutoConnect.wires(app.sheet), isEmpty);
    expect(
      symbolBounds(copy).bottom,
      lessThan(schematicContent(app.project, app.sheet).bottom),
    );
  });

  test(
    'automatic placement skips an occupied cursor and takes the first safe grid point',
    () {
      final app = editor(blank.copyWith(continuations: _markers(70)));
      final wire = AutoConnect.automaticWires(app.sheet).single;
      final path = app.resolver.wirePath(app.sheet, wire);
      final proposal = app.assistant.fromActions(
        [_breaker],
        project: app.project,
        sheetId: 's',
        insertionPoint: const Vec2(300, 70),
      );
      expect(proposal.canApply, isTrue, reason: proposal.message);
      final preview = proposal.preview(app.project);
      final sheet = preview.pages.single;
      expect(sheet.devices.single.position, const Vec2(550, 70));
      final layout = SchematicLayout(ProjectResolver(preview), sheet);
      final body = symbolBounds(sheet.devices.single);
      for (final m in sheet.continuations) {
        expect(body.overlaps(continuationBounds(m)), isFalse);
        expect(layout.texts(m.id).any(body.overlaps), isFalse);
      }
      final after = AutoConnect.automaticWires(sheet).single;
      expect((after.from, after.to), (wire.from, wire.to));
      expect(ProjectResolver(preview).wirePath(sheet, after), path);
      expect(app.sheet.devices, isEmpty);
      expect(app.execute(proposal.commands, 'insert'), isTrue);
      expect(app.sheet.devices.single.position, sheet.devices.single.position);
      app.undo();
      expect(AutoConnect.automaticWires(app.sheet).single.id, wire.id);
    },
  );

  test(
    'a derived wire between earlier insertions survives the rest of the batch',
    () {
      final project = _project(blank);
      final proposal = AssistantService().fromActions(
        [
          for (final y in [150, 450])
            {'op': 'insert_device', 'kind': 'terminal', 'x': 300, 'y': y},
          _breaker,
        ],
        project: project,
        sheetId: 's',
        insertionPoint: const Vec2(300, 300),
      );
      expect(proposal.canApply, isTrue, reason: proposal.message);
      final preview = proposal.preview(project);
      final sheet = preview.pages.single;
      final wire = AutoConnect.automaticWires(sheet).single;
      expect(ProjectResolver(preview).wirePath(sheet, wire), const [
        Vec2(300, 160),
        Vec2(300, 440),
      ]);
      expect(sheet.devices.last.position, isNot(const Vec2(300, 300)));
    },
  );

  test('a clear point that joins unrelated nets is skipped', () {
    final seed = createBuiltinComponent(
      componentId: 'component',
      deviceId: 'first',
      kind: DeviceKind.breaker,
      designation: 'Q1',
      position: const Vec2(200, 200),
    );
    final sheet = blank.copyWith(
      devices: [seed.device],
      continuations: const [
        ContinuationMarker(
          id: 'm',
          linkId: 'p1',
          position: Vec2(600, 450),
          direction: PortSide.top,
        ),
      ],
    );
    final project = _project(sheet).copyWith(components: [seed.component]);
    final copy = seed.device.copyWith(id: 'copy', position: Vec2.zero);
    final source = blank.copyWith(devices: [copy]);
    const cursor = Vec2(600, 200);
    expect(
      () => ProjectEngine(
        project,
      ).execute(insertSchematicObjects(source, cursor)),
      throwsA(isA<EcadException>().having((e) => e.code, 'code', 'net_merge')),
    );
    final offset = SchematicOccupancy(
      sheet,
      ProjectResolver(project),
    ).freePosition(source, cursor: cursor);
    expect(offset, isNotNull);
    expect(offset, isNot(cursor));
    final engine = ProjectEngine(project);
    engine.execute(insertSchematicObjects(source, offset!));
    expect(AutoConnect.wires(engine.project.pages.single), isEmpty);
  });

  test(
    'a wire across the only row reports no safe space and leaves the project alone',
    () {
      final sheet = Sheet(
        id: 's',
        number: '1',
        name: 'Small sheet',
        showFrame: false,
        width: 560,
        height: 80,
        paperSizeMm: const SizeMm(width: 560, height: 80),
      );
      final assistant = AssistantService();
      expect(
        assistant
            .fromActions([_breaker], project: _project(sheet), sheetId: 's')
            .canApply,
        isTrue,
      );
      final app = editor(sheet.copyWith(continuations: _markers(40)));
      final proposal = assistant.fromActions(
        [_breaker],
        project: app.project,
        sheetId: 's',
      );
      expect(proposal.commands, isEmpty);
      expect(proposal.message, noSpaceMessage);
      expect(app.canUndo, isFalse);
    },
  );

  test(
    'editor and assistant reserve a corner and each actual manual segment',
    () {
      final sheet = blank.copyWith(
        continuations: _markers(200),
        corners: const [ConnectionCorner(id: 'c', position: Vec2(700, 300))],
        wires: [
          Wire(
            id: 'w',
            from: const ContinuationRef(markerId: 'm1'),
            to: const ContinuationRef(markerId: 'm2'),
            waypoints: const [
              Vec2(180, 200),
              Vec2(180, 400),
              Vec2(400, 400),
              Vec2(400, 200),
            ],
          ),
        ],
      );
      final app = editor(sheet);
      app.setTerminalTool({PortSide.left, PortSide.bottom}, strip: null);
      final before = app.project;
      for (final point in const [
        Vec2(700, 300),
        Vec2(300, 400),
        Vec2(180, 300),
      ]) {
        app.placeTerminal(point);
        expect(app.project, same(before), reason: '$point');
        expect(app.status, occupiedMessage);
        final proposal = app.assistant.fromActions(
          [_breaker],
          project: before,
          sheetId: 's',
          insertionPoint: point,
        );
        expect(proposal.canApply, isTrue, reason: proposal.message);
        expect(
          proposal.preview(before).pages.single.devices.single.position,
          isNot(point),
        );
      }
      const free = Vec2(260, 300);
      final proposal = app.assistant.fromActions(
        [_breaker],
        project: before,
        sheetId: 's',
        insertionPoint: free,
      );
      expect(
        proposal.preview(before).pages.single.devices.single.position,
        free,
      );
      expect(app.canUndo, isFalse);
    },
  );

  test('motor phase labels stay beside their pins between supply wires', () {
    final project = _project(blank);
    final proposal = AssistantService().propose(
      'Vytvoř motorový vývod',
      project: project,
      sheetId: blank.id,
    );
    final preview = proposal.preview(project);
    final sheet = preview.pages.single;
    final layout = SchematicLayout(ProjectResolver(preview), sheet);
    final motor = sheet.devices.singleWhere((d) => d.kind == DeviceKind.motor);
    final strokes = layout.routes.values.expand(strokeAreas).toList();
    final pins = layout.ports[motor.id]!;
    expect(pins, hasLength(4));
    for (final pin in pins) {
      final p = pin.port.geometry.point;
      final center = pin.bounds.center;
      expect(Vec2(center.dx, center.dy).distanceTo(p), lessThan(20));
      expect(strokes.any(pin.bounds.overlaps), isFalse);
    }
  });

  test('an old overlap does not prevent an unrelated insertion or undo', () {
    final [a, b] = _markers(200);
    final app = editor(
      blank.copyWith(continuations: [a, b.copyWith(position: a.position)]),
    );
    app.placeTerminal(const Vec2(500, 300));
    expect(app.sheet.devices, hasLength(1), reason: app.status);
    app.undo();
    expect(app.sheet.devices, isEmpty);
    expect(app.sheet.continuations.map((m) => m.position), [
      a.position,
      a.position,
    ]);
  });

  void expectEarthPair(EcadProject project) {
    final sheet = project.pages.single;
    final [first, second] = sheet.continuations;
    expect(first.glyph, ContinuationGlyph.earth);
    expect(second.glyph, ContinuationGlyph.earth);
    expect(first.linkId, isNot(second.linkId));
    final layout = SchematicLayout(ProjectResolver(project), sheet);
    for (final a in [...layout.bodies[first.id]!, ...layout.texts(first.id)]) {
      for (final b in [
        ...layout.bodies[second.id]!,
        ...layout.texts(second.id),
      ]) {
        expect(a.overlaps(b), isFalse);
      }
    }
  }

  test(
    'two earth actions reserve separate glyphs and labels before applying',
    () {
      final app = editor(blank);
      final proposal = app.assistant.fromActions(
        [_earth, _earth],
        project: app.project,
        sheetId: 's',
        insertionPoint: const Vec2(300, 300),
      );
      expect(proposal.canApply, isTrue, reason: proposal.message);
      expectEarthPair(proposal.preview(app.project));
      expect(app.execute(proposal.commands, 'earth'), isTrue);
      expectEarthPair(app.project);
      final original = app.project;
      expect(
        app.addContinuation(
          position: app.sheet.continuations.first.position,
          label: 'PE3',
          glyph: ContinuationGlyph.earth,
          direction: PortSide.top,
        ),
        isFalse,
      );
      expect(app.project, same(original));
      app.undo();
      expect(app.sheet.continuations, isEmpty);
    },
  );

  test('successive local requests do not stack earth markers', () async {
    final app = editor(blank);
    for (var i = 0; i < 2; i++) {
      await app.sendPrompt('Vlož ochranné uzemnění');
      expect(app.showingProposal, isTrue, reason: app.conversation.last.text);
      app.applyProposal();
    }
    expectEarthPair(app.project);
  });
}
