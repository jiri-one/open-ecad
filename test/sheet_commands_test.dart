// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// Adapted page commands and session scenarios in THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace_controller.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';

import 'device_editing_feedback_test.dart' show MemoryPersistence;
import 'wiring_fixtures.dart' show wiringScene;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  EditorController open(EcadProject project) {
    final app = EditorController(
      initialProject: project,
      persistence: MemoryPersistence(),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    return app;
  }

  void checkStep(
    EditorController app,
    void Function() change, {
    String? label,
  }) {
    final before = app.project;
    final count = app.undoHistory.length;
    change();
    final after = app.project;
    expect(after.revision, before.revision + 1, reason: app.status);
    expect(app.undoHistory, hasLength(count + 1));
    expect(app.undoHistory.first.label, label ?? isNotEmpty);
    expect(app.project.sheetById(app.activeSheetId), isNotNull);
    app.undo();
    expect(app.undoHistory, hasLength(count));
    expect(app.redoHistory, hasLength(1));
    expect(
      app.project.copyWith(revision: before.revision).toJson(),
      before.toJson(),
    );
    expect(app.project.sheetById(app.activeSheetId), isNotNull);
    app.redo();
    expect(
      app.project.copyWith(revision: after.revision).toJson(),
      after.toJson(),
    );
    expect(app.project.sheetById(app.activeSheetId), isNotNull);
    expect(app.redoHistory, isEmpty);
  }

  test('each sheet command is one named step with exact undo and redo', () {
    final app = open(DemoProject.create());
    final original = app.sheet.id;
    checkStep(app, () => app.addSheet(name: 'Test'));
    final added = app.project.pages.last;
    expect(added.name, 'Test');
    expect(added.number, '04');
    app.setSheet(added.id);
    checkStep(app, () => app.renameSheet('Overview'), label: l10n.sheetRenamed);
    expect(app.sheet.name, 'Overview');
    checkStep(
      app,
      () => app.moveSheet(added.id, before: original),
      label: l10n.sheetOrderChanged,
    );
    expect(app.project.pages.first.id, added.id);
    checkStep(app, () => app.duplicateSheet(), label: l10n.sheetDuplicated);
    expect(app.project.pages[1].name, 'Overview');
    expect(app.project.pages[1].id, isNot(added.id));
    app.setSheet(added.id);
    checkStep(app, app.deleteSheet, label: l10n.sheetRemovedComponentsRetained);
    expect(app.project.sheetById(added.id), isNull);
  });

  test('rejected edits preserve document, selection, tab and redo branch', () {
    final app = open(DemoProject.create());
    app.addSheet();
    app.undo();
    app.select({'dev_coil'});
    final before = app.project;
    final next = app.redoHistory.single.label;
    app.renameSheet(' ');
    app.renameSheet(app.sheet.name);
    app.setSheet('missing');
    expect(app.moveSheet(app.sheet.id, before: 'missing'), isFalse);
    expect(app.moveSheet(app.sheet.id, before: before.pages[1].id), isFalse);
    expect(app.duplicateSheet(sheetId: 'missing'), isFalse);
    expect(
      app.execute([
        RenameSheet(app.sheet.id, 'Partial'),
        ReorderSheets([app.sheet.id, app.sheet.id]),
      ], 'Invalid order'),
      isFalse,
    );
    expect(
      app.execute([
        AddSheet(app.sheet.copyWith(id: 'copy', number: '98')),
      ], 'Invalid objects'),
      isFalse,
    );
    expect(app.project, same(before));
    expect(app.undoHistory, isEmpty);
    expect(app.redoHistory.single.label, next);
    expect(app.selectedIds, {'dev_coil'});
    expect(app.activeSheetId, before.pages.first.id);
  });

  test('subpages join their siblings and inherit the full structure', () {
    final app = open(
      EcadProject(
        id: 'p',
        name: 'P',
        pages: [
          Sheet(
            id: 'first',
            number: '3',
            name: 'A',
            structure: StructureContext(functionPath: ['A2']),
          ),
          Sheet(id: 'next', number: '4', name: 'B'),
        ],
      ),
    );
    app.addSheet(subpage: true);
    final child = app.activeSheetId;
    app.setSheet('first');
    app.addSheet(subpage: true);
    app.setSheet(child);
    app.addSheet(subpage: true);
    expect(app.project.pages.map((p) => p.number), [
      '3',
      '3.1',
      '3.2',
      '3.3',
      '4',
    ]);
    expect(app.sheet.structure.functionPath, ['A2']);
    expect(app.undoHistory, hasLength(3));
  });

  test('the last sheet cannot be deleted, even after a successful rename', () {
    final app = open(
      EcadProject(
        id: 'p',
        name: 'P',
        pages: [Sheet(id: 's', number: '1', name: 'Test')],
      ),
    );
    app.renameSheet('Last');
    final before = app.project;
    app.deleteSheet();
    expect(app.project, same(before));
    expect(app.undoHistory, hasLength(1));
    expect(app.undoHistory.first.label, l10n.sheetRenamed);
  });

  test(
    'duplication remaps physical parts, occurrences, wire ends and graphics',
    () {
      final demo = DemoProject.create();
      final original = demo.pages.first.copyWith(
        wires: [
          demo.pages.first.wires.single.copyWith(
            crossSectionMm2: 1.5,
            colorCode: 'BK',
            wireClass: 'Control',
          ),
        ],
        drawingLayers: const [
          DrawingLayer(id: 'notes', name: 'Notes', locked: true),
        ],
        continuations: [
          ...demo.pages.first.continuations,
          demo.pages.first.continuations.first.copyWith(
            id: 'local_signal',
            position: const Vec2(540, 130),
            referenceFormat: defaultContinuationFormat,
          ),
        ],
        graphics: [
          DrawingElement(
            id: 'caption',
            layerId: 'notes',
            kind: DrawingKind.text,
            text: 'A',
            position: const Vec2(500, 500),
            width: 30,
            height: 30,
          ),
        ],
      );
      final app = open(
        demo.copyWith(
          continuationFormat: 'To {ref}',
          continuationLinks: [
            demo.continuationLinks.first.copyWith(
              scope: 'Control',
              mode: ContinuationMode.pairs,
            ),
            ...demo.continuationLinks.skip(1),
          ],
          pages: [original, ...demo.pages.skip(1)],
        ),
      );
      checkStep(app, () => app.duplicateSheet());
      final page = app.project.pages[1];
      final part = page.devices.single;
      expect(part.id, isNot(original.devices.single.id));
      expect(part.position, original.devices.single.position);
      expect(part.componentId, isNot(original.devices.single.componentId));
      expect(part.functionId, isNot(original.devices.single.functionId));
      expect(app.project.components.length, demo.components.length + 1);
      expect(page.wires.single.id, isNot(original.wires.single.id));
      expect(page.wires.single.to.ownerId, part.id);
      expect(page.wires.single.from.ownerId, page.continuations.first.id);
      final link = page.continuations.first.linkId;
      expect(link, isNot(original.continuations.first.linkId));
      expect(page.continuations.last.linkId, link);
      expect(page.continuations[1].linkId, isNot(link));
      expect(
        page.continuations.last.referenceFormat,
        defaultContinuationFormat,
      );
      final copiedWire = page.wires.single;
      expect(
        (
          copiedWire.crossSectionMm2,
          copiedWire.colorCode,
          copiedWire.wireClass,
        ),
        (1.5, 'BK', 'Control'),
      );
      expect(
        WirePropertyIndex(app.project).ofWire(copiedWire.id).wireClass!.source,
        (sheetId: page.id, wireId: copiedWire.id, value: 'Control'),
      );
      final copiedLink = app.project.continuationLinkById(link)!;
      expect(copiedLink.scope, 'Control');
      expect(copiedLink.mode, ContinuationMode.pairs);
      expect(copiedLink.label, 'SIGNAL-A (2)');
      final index = ConnectivityIndex.build(app.project);
      final remote =
          index.portNodes[const TerminalRef(
            deviceId: 'dev_contact',
            portId: 'in',
          )]!;
      final old = index.portNodes[original.wires.single.to]!;
      final copied = index.portNodes[page.wires.single.to]!;
      expect(index.connected(old, remote), isTrue);
      expect(index.connected(copied, remote), isFalse);
      expect(
        index.connected(copied, index.portNodes[page.wires.single.from]!),
        isTrue,
      );
      expect(page.graphics.single.id, isNot('caption'));
      expect(page.graphics.single.layerId, 'notes');
      expect(page.drawingLayers.single.locked, isTrue);
      expect(page.graphics.single.text, 'A');
      requireValidProject(
        EcadProject.fromJson(jsonDecode(jsonEncode(app.project))),
      );
    },
  );

  test(
    'copies remap corner ports and preserve report and mounting references',
    () {
      final app = open(wiringScene(withCorner: true));
      final corner = app.sheet.corners.single;
      checkStep(app, () => app.duplicateSheet());
      final copy = app.project.pages[1];
      expect(copy.corners.single.id, isNot(corner.id));
      expect(copy.corners.single.position, corner.position);
      final ends =
          AutoConnect.wires(
            copy,
          ).expand((w) => [w.from, w.to]).whereType<CornerRef>();
      expect(ends, isNotEmpty);
      expect(ends.map((e) => e.cornerId), everyElement(copy.corners.single.id));
      for (final page in DemoProject.create().pages.where(
        (p) => p.mountingView != null || p.report != null,
      )) {
        final current = open(DemoProject.create())..setSheet(page.id);
        checkStep(current, () => current.duplicateSheet());
        final target =
            current.project.pages[current.project.pages.indexOf(
                  current.project.sheetById(page.id)!,
                ) +
                1];
        expect(target.report?.toJson(), page.report?.toJson());
        expect(target.mountingView?.toJson(), page.mountingView?.toJson());
      }
    },
  );

  test(
    'a locked view protects its shared mounting layout and both history stacks',
    () {
      final app = open(DemoProject.create())..setSheet('sheet_mounting');
      final id = app.activeSheetId;
      expect(app.duplicateSheet(), isTrue);
      final copy = app.activeSheetId;
      app.toggleSheetLock(id);
      app.renameSheet('Spare');
      app.undo();
      app.setSheet(copy);
      final original = app.project;
      final undo = app.undoHistory.length, redo = app.redoHistory.length;
      expect(redo, greaterThan(0));
      final placement = app.activeLayout!.placements.single.copyWith(
        centerMm: const Vec2(90, 75),
      );
      expect(app.updatePlacement(placement), isFalse);
      expect(app.project, same(original));
      expect(app.undoHistory, hasLength(undo));
      expect(app.redoHistory, hasLength(redo));
      app.toggleSheetLock(id);
      expect(app.updatePlacement(placement), isTrue);
      expect(app.activeLayout!.placements.single.centerMm, placement.centerMm);
    },
  );
  test(
    'locked sheets keep their content and can only be unlocked separately',
    () {
      final app = open(DemoProject.create());
      final page = app.sheet;
      checkStep(
        app,
        () => app.toggleSheetLock(page.id),
        label: l10n.sheetLockChanged,
      );
      final locked = app.project;
      expect(
        EcadProject.fromJson(jsonDecode(jsonEncode(locked))).pages.first.locked,
        isTrue,
      );
      app.renameSheet('Draft');
      app.deleteSheet();
      expect(app.moveSheet(page.id), isFalse);
      expect(app.updateSheet(page.copyWith(name: 'Other')), isFalse);
      expect(
        app.execute([
          SetSheetLocked(page.id, false),
          RenameSheet(page.id, 'Other'),
        ], 'Edit'),
        isFalse,
      );
      expect(
        app.execute([
          DeleteDevices(page.id, {page.devices.single.id}),
        ], 'Delete'),
        isFalse,
      );
      expect(app.project, same(locked));
      expect(app.undoHistory, hasLength(1));
      checkStep(app, () => app.toggleSheetLock(page.id));
      expect(app.sheet.locked, isFalse);
    },
  );

  test(
    'manual order drives navigation, leaving a sheet clears the current gesture',
    () {
      final app = open(DemoProject.create());
      final workspace = WorkspaceController(app);
      addTearDown(workspace.dispose);
      final first = app.sheet;
      final last = app.project.pages.last;
      expect(app.moveSheet(last.id, before: first.id), isTrue);
      expect(app.documentOrder, isTrue);
      expect(workspace.adjacentSheet(-1)?.id, last.id);
      app.select({first.devices.single.id});
      app.setMode(CanvasMode.wire);
      app.addSheet();
      expect(app.mode, CanvasMode.select);
      expect(app.selectedIds, isEmpty);
      final added = workspace.activeTab!;
      expect(added.sheetId, app.activeSheetId);
      app.undo();
      expect(workspace.tabs, isNot(contains(added)));
      expect(workspace.activeTab?.sheetId, app.activeSheetId);
    },
  );
}
