// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'model_fixtures.dart';
import 'package:open_ecad/services/project_import.dart';
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/provider_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

DrawingElement _text({String id = 'text'}) => DrawingElement(
  id: id,
  kind: DrawingKind.text,
  position: const Vec2(40, 50),
  width: 100,
  height: 14,
  text: 'Přívod',
  fill: '#000000',
);

EcadProject _project() => testProject(
  id: 'pdf',
  name: 'Import',
  pages: [
    Sheet(
      id: 'page',
      name: 'Schéma',
      number: '1',
      width: 1191.05,
      height: 842.39,
      showFrame: false,
      sourcePage: 1,
      graphics: [_text()],
      devices: [
        testBuiltin(
          id: 'device',
          kind: DeviceKind.terminal,
          designation: '-X1',
          position: Vec2(200, 200),
        ),
      ],
    ),
  ],
);

class _PdfPersistence extends ProjectImportService {
  final result = Completer<EcadProject?>();
  @override
  Future<EcadProject?> importPdf() => result.future;
}

class _DelayedStartup extends ProjectPersistence {
  final settings = Completer<AiProviderSettings?>();
  @override
  Future<AiProviderSettings?> loadAiSettings() => settings.future;
  @override
  Future<WorkingCopy?> loadAutosave({String? sessionId}) async =>
      WorkingCopy(_project(), sessionId: 'test');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'alignment and distribution carry the selected pins and preserve the end objects',
    () {
      final project = testProject(
        id: 'arrange',
        name: 'Group',
        pages: [
          Sheet(
            id: 'diagram',
            number: '1',
            name: 'Wiring',
            showFrame: false,
            devices: [
              for (final (i, p)
                  in const [
                    Vec2(110.5, 220),
                    Vec2(230.25, 300),
                    Vec2(490, 400),
                    Vec2(230.25, 80),
                  ].indexed)
                testBuiltin(
                  id: 'q$i',
                  kind: DeviceKind.breaker,
                  designation: '-Q${i + 1}',
                  position: p,
                ),
            ],
            wires: [
              Wire(
                id: 'w',
                from: const TerminalRef(deviceId: 'q3', portId: 'out'),
                to: const TerminalRef(deviceId: 'q1', portId: 'in'),
              ),
            ],
          ),
        ],
      );
      final app = EditorController(
        initialProject: project,
        autosaveEnabled: false,
      )..select({'q2', 'q0', 'q1'});
      addTearDown(app.dispose);
      final source = app.sheet.devices;
      void attached() {
        final sheet = app.sheet;
        final wire = sheet.wires.single;
        final route = SheetRouting(sheet).route(wire);
        expect(wire.id, 'w');
        expect(route.problem, isNull);
        expect(
          route.points.last,
          worldPortPosition(sheet.deviceById('q1')!, 'in'),
        );
        expect(route.points.first, worldPortPosition(source.last, 'out'));
      }

      app.arrangeSelection(SelectionArrangement.top);
      expect(
        app.sheet.devices.take(3).map((d) => d.position.y),
        everyElement(220),
        reason: app.status,
      );
      attached();
      app.arrangeSelection(SelectionArrangement.top);
      expect(app.undoHistory, hasLength(1));
      app.arrangeSelection(SelectionArrangement.horizontal);
      expect(app.sheet.devices.take(3).map((d) => d.position.x), [
        110.5,
        300.25,
        490,
      ]);
      expect(app.sheet.devices.last, same(source.last));
      attached();
      expect(app.undoHistory, hasLength(2));
      app.arrangeSelection(SelectionArrangement.left);
      expect(app.undoHistory, hasLength(2));
      expect(app.sheet.devices[1].position.x, 300.25);
      app.undo();
      expect(app.sheet.devices[1].position.x, 230.25);
      app.undo();
      expect(app.sheet, same(project.pages.single));
      app.arrangeSelection(SelectionArrangement.vertical);
      expect(app.sheet.devices.take(3).map((d) => d.position.y), [
        220,
        310,
        400,
      ]);
      attached();
    },
  );

  test(
    'late startup recovery does not overwrite edits made during initialization',
    () async {
      final persistence = _DelayedStartup();
      final app = EditorController(persistence: persistence);
      addTearDown(app.dispose);
      final initializing = app.initialize();
      app.renameProject('Novější práce');
      persistence.settings.complete(null);
      await initializing;
      expect(app.project.name, 'Novější práce');
      expect(app.canUndo, isTrue);
    },
  );

  test(
    'whole imported page can rotate beyond the transaction command count',
    () {
      final project = _project().copyWith(
        pages: [
          _project().pages.single.copyWith(
            devices: [],
            graphics: List.generate(2001, (i) => _text(id: 'graphic$i')),
          ),
        ],
      );
      final app = EditorController(initialProject: project);
      addTearDown(app.dispose);
      app.selectAll();
      app.rotateSelection();
      expect(app.sheet.graphics.every((g) => g.rotation == 90), isTrue);
      app.undo();
      expect(app.sheet.graphics.every((g) => g.rotation == 0), isTrue);
    },
  );

  test('more devices than one transaction holds rotate in one step', () {
    final terminals = [
      for (var i = 0; i < 1001; i++)
        testBuiltin(
          id: 'terminal$i',
          kind: DeviceKind.terminal,
          designation: '-X${i + 1}',
          position: Vec2(
            40.0 + (i % 40) * 130 + i ~/ 40,
            60.0 + (i ~/ 40) * 50 + i % 40,
          ),
        ),
    ];
    final project = _project().copyWith(
      components: fixtureComponents(terminals),
      pages: [
        _project().pages.single.copyWith(
          devices: terminals,
          wires: [
            Wire(
              id: 'bridge',
              from: const TerminalRef(deviceId: 'terminal0', portId: 'bottom'),
              to: const TerminalRef(deviceId: 'terminal1', portId: 'bottom'),
            ),
          ],
        ),
      ],
    );
    final app = EditorController(initialProject: project);
    addTearDown(app.dispose);
    app.selectAll();
    final selection = {...app.selectedIds};
    expect(selection, hasLength(1002 + AutoConnect.wires(app.sheet).length));
    expect(selection, contains('bridge'));
    app.rotateSelection();
    expect(app.status, 'Výběr otočen o 90°');
    expect(app.sheet.devices.every((d) => d.rotation == 90), isTrue);
    expect(app.sheet.graphics.single.rotation, 90);
    expect(app.sheet.wires.single.id, 'bridge');
    expect(app.selectedIds, selection);
    app.undo();
    expect(app.sheet.devices.every((d) => d.rotation == 0), isTrue);
    expect(app.sheet.graphics.single.rotation, 0);
    expect(app.canUndo, isFalse);
    expect(app.selectedIds, selection);
  });

  test('manual duplicate is limited by the engine, not the assistant', () {
    Device terminal(int i) => testBuiltin(
      id: 'terminal$i',
      kind: DeviceKind.terminal,
      designation: '-X${i + 1}',
      position: Vec2(40.0 + (i % 20) * 130, 150.0 + (i ~/ 20) * 80),
    );
    final chain = [
      for (var i = 0; i < 59; i++)
        Wire(
          id: 'link$i',
          from: TerminalRef(deviceId: 'terminal$i', portId: 'bottom'),
          to: TerminalRef(deviceId: 'terminal${i + 1}', portId: 'top'),
          waypoints: i == 0 ? const [Vec2(40, 200)] : const [],
        ),
      Wire(
        id: 'outside',
        from: const TerminalRef(deviceId: 'terminal59', portId: 'bottom'),
        to: const TerminalRef(deviceId: 'terminal60', portId: 'top'),
      ),
    ];
    final project = _project().copyWith(
      components: fixtureComponents([for (var i = 0; i < 61; i++) terminal(i)]),
      pages: [
        _project().pages.single.copyWith(
          devices: [for (var i = 0; i < 61; i++) terminal(i)],
          wires: chain,
        ),
      ],
    );
    final app = EditorController(initialProject: project);
    addTearDown(app.dispose);
    app.select({for (var i = 0; i < 60; i++) 'terminal$i', 'text'});
    final assistantLimit = app.assistant.propose(
      'Duplikuj výběr',
      project: app.project,
      sheetId: app.activeSheetId,
      selectedDeviceIds: app.selectedDevices.map((d) => d.id).toSet(),
    );
    expect(assistantLimit.supported, isFalse);
    expect(assistantLimit.message, contains('limit 100 změn'));

    app.duplicateSelection();
    expect(app.status, 'Výběr duplikován');
    final copies = app.sheet.devices.skip(61).toList();
    expect(copies, hasLength(60));
    final offset = copies.first.position - terminal(0).position;
    expect(offset.x, greaterThan(0));
    final copyIds = {for (final device in copies) device.id};
    final newWires = app.sheet.wires.skip(chain.length).toList();
    expect(newWires, hasLength(59));
    for (final wire in newWires) {
      expect(copyIds, containsAll([wire.from.ownerId, wire.to.ownerId]));
    }
    expect(newWires.first.waypoints.single, const Vec2(40, 200) + offset);
    expect(
      app.sheet.graphics.last.position - app.sheet.graphics.first.position,
      offset,
    );
    final designations = app.project.pages
        .expand((page) => page.devices)
        .map((device) => app.componentFor(device).designation);
    expect(designations.toSet(), hasLength(designations.length));
    app.undo();
    expect(app.sheet.devices, hasLength(61));
    expect(app.sheet.wires, hasLength(chain.length));
    expect(app.sheet.graphics, hasLength(1));

    final revision = app.project.revision;
    final many = EditorController(
      initialProject: project.copyWith(
        components: fixtureComponents([
          for (var i = 0; i < 1001; i++) terminal(i),
        ]),
        pages: [
          project.pages.single.copyWith(
            devices: [for (var i = 0; i < 1001; i++) terminal(i)],
            wires: const [],
          ),
        ],
      ),
    );
    addTearDown(many.dispose);
    many.selectAll();
    many.duplicateSelection();
    expect(many.status, contains('limit 1000 změn'));
    expect(many.sheet.devices, hasLength(1001));
    expect(app.project.revision, revision);
  });

  test(
    'mixed selection moves, duplicates, rotates and deletes in atomic undo steps',
    () {
      final app = EditorController(initialProject: _project());
      addTearDown(app.dispose);
      app.selectAll();
      expect(app.selectedIds, {'device', 'text'});
      app.moveSelection(
        devices: {'device': const Vec2(220, 230)},
        graphics: {'text': const Vec2(60, 80)},
      );
      expect(app.sheet.devices.single.position, const Vec2(220, 230));
      expect(app.sheet.graphics.single.position, const Vec2(60, 80));
      app.undo();
      expect(app.sheet.devices.single.position, const Vec2(200, 200));
      expect(app.sheet.graphics.single.position, const Vec2(40, 50));
      app.duplicateSelection();
      expect(app.sheet.devices, hasLength(2));
      expect(app.sheet.graphics, hasLength(2));
      expect(app.sheet.graphics.last.id, isNot('text'));
      expect(app.sheet.graphics.last.text, 'Přívod');
      expect(
        app.sheet.graphics.last.position - app.sheet.graphics.first.position,
        app.sheet.devices.last.position - app.sheet.devices.first.position,
      );
      app.undo();
      expect(app.sheet.devices, hasLength(1));
      expect(app.sheet.graphics, hasLength(1));
      app.rotateSelection();
      expect(app.sheet.devices.single.rotation, 90);
      expect(app.sheet.graphics.single.rotation, 90);
      app.undo();
      app.deleteSelection();
      expect(app.sheet.devices, isEmpty);
      expect(app.sheet.graphics, isEmpty);
      app.undo();
      expect(app.sheet.graphics.single.text, 'Přívod');
      expect(app.componentFor(app.sheet.devices.single).designation, '-X1');
    },
  );

  test(
    'new graphic is selected for editing and text update survives serialization',
    () {
      final app = EditorController(initialProject: _project());
      addTearDown(app.dispose);
      app.setMode(CanvasMode.drawText);
      app.createGraphic(_text(id: 'added'));
      expect(app.mode, CanvasMode.select);
      expect(app.sidePanel, SidePanel.properties);
      expect(app.selectedIds, {'added'});
      expect(
        app.updateGraphic(
          app.selectedGraphics.single.copyWith(text: 'Čerpadlo 2'),
        ),
        isTrue,
      );
      final persistence = ProjectPersistence();
      final restored = persistence.decode(persistence.encode(app.project));
      expect(restored.pages.single.graphics.last.text, 'Čerpadlo 2');
      expect(restored.pages.single.sourcePage, 1);
      expect(restored.pages.single.width, 1191.05);
      app.undo();
      expect(app.selectedGraphics.single.text, 'Přívod');
    },
  );

  test(
    'PDF import opens an unsaved drawing with the source paper and no grid',
    () async {
      final persistence = _PdfPersistence();
      final app = EditorController(importer: persistence);
      addTearDown(app.dispose);
      app.setMode(CanvasMode.wire);
      final importing = app.openProject(importPdf: true);
      expect(app.ioBusy, isTrue);
      persistence.result.complete(_project());
      await importing;
      expect(app.dirty, isTrue);
      expect(app.ioBusy, isFalse);
      expect(app.mode, CanvasMode.select);
      expect(app.showGrid, isFalse);
      expect(app.status, contains('bez elektrických vazeb'));
    },
  );

  test(
    'initial grid follows source provenance independently of frame choice',
    () {
      for (final imported in [false, true]) {
        for (final frame in [
          const FrameChoice.none(),
          const FrameChoice.inherit(),
        ]) {
          final app = EditorController(
            initialProject: _project().copyWith(
              pages: [
                _project().pages.single.copyWith(
                  sourcePage: imported ? 1 : null,
                  frame: frame,
                ),
              ],
            ),
          );
          addTearDown(app.dispose);
          expect(app.showGrid, !imported);
          app.execute([
            SetSheetFrame(
              app.sheet.id,
              const FrameChoice.inherit(titleBlock: false),
            ),
          ], 'Frame choice');
          expect(app.showGrid, !imported);
          app.toggleGrid();
          expect(app.showGrid, imported);
        }
      }
    },
  );

  test('late PDF result cannot replace edits made during conversion', () async {
    final persistence = _PdfPersistence();
    final app = EditorController(importer: persistence);
    addTearDown(app.dispose);
    final importing = app.openProject(importPdf: true);
    app.renameProject('Novější práce');
    persistence.result.complete(_project());
    await importing;
    expect(app.project.name, 'Novější práce');
    expect(app.status, contains('projekt se během'));
  });

  test(
    'large imported graphics are automatically saved without the old object limit',
    () async {
      final persistence = ProjectPersistence();
      var token = await persistence.saveWorkingCopy(
        WorkingCopy(_project(), sessionId: 'test'),
      );
      final large = _project().copyWith(
        pages: [
          _project().pages.single.copyWith(
            graphics: List.generate(15001, (i) => _text(id: 'g$i')),
          ),
        ],
      );
      token = await persistence.saveWorkingCopy(
        WorkingCopy(large, sessionId: 'test', storageToken: token),
      );
      expect(
        (await persistence.loadAutosave())!.project.pages.single.graphics,
        hasLength(15001),
      );
      await persistence.saveWorkingCopy(
        WorkingCopy(_project(), sessionId: 'test', storageToken: token),
      );
      expect((await persistence.loadAutosave())!.project.name, 'Import');
    },
  );
}
