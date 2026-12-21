// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace_controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_storage_web.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'page_navigation_test.dart' show mount, pagesProject, sheetRow;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final factory = ProjectPersistence.storageFactory;
    ProjectPersistence.storageFactory = PreferencesProjectStorage.new;
    addTearDown(() => ProjectPersistence.storageFactory = factory);
  });

  test(
    'saving, inserting and deleting a sheet template each take one reversible step',
    () {
      final demo = DemoProject.create();
      final source = demo.pages.first.copyWith(
        locked: true,
        documentFields: const {'drawingRevision': 'B'},
      );
      final doc = EditorController(
        initialProject: demo.copyWith(pages: [source, ...demo.pages.skip(1)]),
        autosaveEnabled: false,
      );
      addTearDown(doc.dispose);
      void step(bool Function() apply, String label) {
        final before = doc.project;
        final size = doc.undoHistory.length;
        expect(apply(), isTrue, reason: doc.status);
        final after = doc.project;
        expect(doc.undoHistory, hasLength(size + 1));
        expect(doc.undoHistory.first.label, label);
        doc.undo();
        expect(
          doc.project.copyWith(revision: before.revision).toJson(),
          before.toJson(),
        );
        doc.redo();
        expect(
          doc.project.copyWith(revision: after.revision).toJson(),
          after.toJson(),
        );
      }

      step(
        () => doc.saveSheetTemplate(source.id, ' Test '),
        l10n.sheetTemplateSaved,
      );
      final saved = doc.project;
      expect(doc.saveSheetTemplate(source.id, 'TEST'), isFalse);
      expect(doc.project, same(saved));
      final template =
          EcadProject.fromJson(
            jsonDecode(jsonEncode(saved)),
          ).sheetTemplates.single;
      expect(doc.insertSheetTemplate(template), isFalse);
      expect(doc.project, same(saved));
      expect(
        doc.status,
        contains(Msg.lockedSheetPrint(source.number).render()),
      );
      doc.toggleSheetLock(source.id);
      step(() => doc.insertSheetTemplate(template), l10n.sheetTemplateInserted);
      final copy = doc.project.pages[1];
      final part = copy.devices.single;
      expect(copy.documentFields, source.documentFields);
      expect(copy.locked, isFalse);
      expect(copy.id, isNot(source.id));
      expect(copy.wires.single.to.ownerId, part.id);
      expect(copy.continuations.first.id, isNot(source.continuations.first.id));
      expect(
        copy.continuations.first.linkId,
        isNot(source.continuations.first.linkId),
      );
      final old = demo.componentById(source.devices.single.componentId)!;
      final created = doc.project.componentById(part.componentId)!;
      expect(created.id, isNot(old.id));
      expect(created.articleId, old.articleId);
      expect(doc.project.articles, hasLength(demo.articles.length));
      step(
        () => doc.deleteSheetTemplate(template.id),
        l10n.sheetTemplateDeleted,
      );
      expect(doc.project.sheetTemplates, isEmpty);
      expect(doc.project.sheetById(copy.id), isNotNull);
    },
  );

  test(
    'a sheet still inserts after source and frame removal into the selected section',
    () {
      final original = pagesProject('Test');
      final frame = FrameTemplates.builtin.copyWith(id: 'own', name: 'Own');
      final sheet = original.pages.first.copyWith(
        frame: const FrameChoice.template('own', zones: false),
      );
      final source = original.copyWith(
        frameTemplates: [...original.frameTemplates, frame],
        pages: [sheet, ...original.pages.skip(1)],
      );
      final content = SheetTemplates.capture(source, sheet, 'One');
      final doc = EditorController(
        initialProject: original.copyWith(
          sections: const [SheetSection(id: 's', name: '', number: '9')],
          pages: [original.pages.last.copyWith(number: '9.1', sectionId: 's')],
          sheetTemplates: [content],
        ),
        autosaveEnabled: false,
      );
      addTearDown(doc.dispose);
      expect(doc.insertSheetTemplate(content), isTrue, reason: doc.status);
      expect(doc.sheet.number, '9.2');
      expect(doc.sheet.frame.templateId, 'own');
      expect(doc.sheet.frame.zones, isFalse);
      expect(doc.project.frameTemplateById('own')?.name, 'Own');
      doc.undo();
      expect(doc.project.frameTemplateById('own'), isNull);
      expect(doc.project.pages, hasLength(1));
      expect(
        doc.insertSheetTemplate(SheetTemplates.builtins('en').last),
        isTrue,
        reason: doc.status,
      );
      expect(doc.sheet.type, SheetType.form);
      expect(doc.sheet.paperSizeMm.height, 297);
    },
  );

  for (final id in ['draft', 'multiLine']) {
    test('a $id snapshot preserves analysis after a profile change', () {
      final demo = DemoProject.create();
      final original = demo.pages.first.copyWith(
        profileId: id == 'draft' ? id : '',
      );
      SheetProfile profile(bool analysed) => SheetProfile(
        id: id,
        name: 'Circuit',
        base: SheetType.multiLine,
        analysed: analysed,
      );
      final project = demo.copyWith(
        pages: [original, ...demo.pages.skip(1)],
        sheetProfiles: [profile(false)],
      );
      final doc = EditorController(
        initialProject: project,
        autosaveEnabled: false,
      );
      addTearDown(doc.dispose);
      expect(doc.saveSheetTemplate(original.id, 'Draft'), isTrue);
      final saved = doc.project.sheetTemplates.single;
      expect(
        doc.execute([DefineSheetProfile(profile(true))], 'Release'),
        isTrue,
      );
      expect(doc.insertSheetTemplate(saved), isTrue, reason: doc.status);
      final copy = doc.sheet;
      expect(doc.project.analyses(original), isTrue);
      expect(doc.project.analyses(copy), isFalse);
      final wires = ConnectivityIndex.build(doc.project).wires.map((w) => w.id);
      expect(wires, contains(original.wires.single.id));
      expect(wires, isNot(contains(copy.wires.single.id)));
      expect(doc.insertSheetTemplate(saved), isTrue, reason: doc.status);
      expect(doc.sheet.profileId, copy.profileId);
      expect(doc.project.sheetProfiles, hasLength(2));
      doc.undo();
      doc.undo();
      expect(doc.project.sheetProfiles, hasLength(1));
      doc.redo();
      expect(doc.project.analyses(doc.project.sheetById(copy.id)!), isFalse);
    });
  }

  test('default analysis survives a target with a draft default', () {
    final demo = DemoProject.create();
    final saved = SheetTemplates.capture(demo, demo.pages.first, 'Wiring');
    final project = demo.copyWith(
      sheetProfiles: const [
        SheetProfile(
          id: 'multiLine',
          name: 'Draft',
          base: SheetType.multiLine,
          analysed: false,
        ),
      ],
    );
    final doc = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    );
    addTearDown(doc.dispose);
    expect(doc.insertSheetTemplate(saved), isTrue, reason: doc.status);
    expect(doc.project.analyses(doc.sheet), isTrue);
    expect(doc.project.analyses(project.pages.first), isFalse);
  });

  test('a mounting snapshot is independent of its live layout and parts', () {
    final demo = DemoProject.create();
    const surface = Component(
      id: 'surface',
      designation: '-A1',
      description: 'Surface',
    );
    final project = demo.copyWith(
      components: [...demo.components, surface],
      mountingLayouts: [
        demo.mountingLayouts.single.copyWith(surfaceComponentId: surface.id),
      ],
    );
    final doc = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    )..setSheet('sheet_mounting');
    addTearDown(doc.dispose);
    final source = doc.sheet;
    final layout = doc.activeLayout!;
    final relay = layout.placements.single;
    final original = doc.project.componentById(relay.componentId)!;
    expect(doc.saveSheetTemplate(source.id, 'Layout'), isTrue);
    final saved = SheetTemplate.fromJson(
      jsonDecode(jsonEncode(doc.project.sheetTemplates.single)),
    );
    final moved = relay.copyWith(centerMm: const Vec2(90, 75));
    expect(doc.updatePlacement(moved), isTrue);
    expect(
      doc.saveComponent(original.copyWith(description: 'Changed')),
      isTrue,
    );
    final before = doc.project;
    expect(doc.insertSheetTemplate(saved), isTrue, reason: doc.status);
    final inserted = doc.project;
    final copy = doc.activeLayout!;
    final placement = copy.placements.single;
    expect(copy.id, isNot(layout.id));
    expect(copy.surfaceComponentId, isNot(surface.id));
    expect(
      doc.project.componentById(copy.surfaceComponentId!)!.description,
      surface.description,
    );
    expect(placement.centerMm, relay.centerMm);
    expect(placement.id, isNot(relay.id));
    expect(placement.componentId, isNot(relay.componentId));
    expect(
      doc.project.componentById(placement.componentId)!.description,
      original.description,
    );
    expect(
      doc.project.mountingLayoutById(layout.id)!.placements.single.centerMm,
      moved.centerMm,
    );
    doc.undo();
    expect(doc.project.sameContent(before), isTrue);
    doc.redo();
    expect(doc.project.sameContent(inserted), isTrue);
    doc.undo();
    expect(
      doc.execute([
        DeleteSheet(source.id),
        DeleteMountingLayout(layout.id),
      ], 'Remove source'),
      isTrue,
    );
    expect(doc.insertSheetTemplate(saved), isTrue, reason: doc.status);
    expect(doc.activeLayout!.placements.single.centerMm, relay.centerMm);
    final empty = EditorController(
      initialProject: pagesProject('Test'),
      autosaveEnabled: false,
    );
    addTearDown(empty.dispose);
    expect(empty.insertSheetTemplate(saved), isTrue, reason: empty.status);
    expect(empty.activeLayout!.placements.single.centerMm, relay.centerMm);
    requireValidProject(
      EcadProject.fromJson(jsonDecode(jsonEncode(empty.project))),
    );
  });

  test('a copied built-in frame keeps its local name across insertions', () {
    final base = pagesProject('Test');
    final target = base.copyWith(
      documentLanguage: 'cs',
      frameTemplates: [
        FrameTemplates.builtin.copyWith(name: 'Local', contentPaddingMm: 7),
      ],
    );
    final doc = EditorController(
      initialProject: target,
      autosaveEnabled: false,
    );
    addTearDown(doc.dispose);
    final saved = SheetTemplates.capture(base, base.pages.first, 'Test');
    for (var i = 0; i < 2; i++) {
      expect(doc.insertSheetTemplate(saved), isTrue, reason: doc.status);
      expect(doc.project.frameTemplates.map((f) => f.name), [
        'Local',
        'Základní rámeček',
      ]);
    }
  });

  test('a snapshot keeps its title source when the target reuses its ID', () {
    final base = pagesProject('Test');
    final frame = FrameTemplates.builtin;
    final title = frame.copyWith(
      id: 'title',
      name: 'Source',
      titleBlock: FrameTitleBlock(widthMm: 120, heightMm: 20),
    );
    final source = base.copyWith(
      frameTemplates: [frame, title],
      defaultFrame: FrameChoice.template(
        frame.id,
        titles: FrameTitleSources({SheetType.multiLine: title.id}),
      ),
    );
    final saved = SheetTemplates.capture(source, source.pages.first, 'Saved');
    final template = SheetTemplate.fromJson(jsonDecode(jsonEncode(saved)));
    final target = base.copyWith(
      frameTemplates: [frame, frame.copyWith(id: title.id, name: 'Local')],
    );
    final doc = EditorController(
      initialProject: target,
      autosaveEnabled: false,
    );
    addTearDown(doc.dispose);
    expect(doc.insertSheetTemplate(template), isTrue, reason: doc.status);
    final inserted = resolveSheetFrame(doc.project, doc.sheet)!;
    expect(inserted.titleSource?.titleBlock.widthMm, 120);
    expect(inserted.titleSource!.id, isNot(title.id));
    expect(doc.project.frameTemplateById(title.id)!.name, 'Local');
    expect(doc.insertSheetTemplate(template), isTrue, reason: doc.status);
    expect(doc.project.frameTemplates, hasLength(3));
    doc.undo();
    doc.undo();
    expect(doc.project.sameContent(target), isTrue);
  });

  test('a template restores an included supply without a drawn occurrence', () {
    final demo = DemoProject.create();
    final source = demo.copyWith(
      components: [
        for (final c in demo.components)
          if (c.id == 'component_relay')
            c.copyWith(
              procurement: const Procurement(
                source: ProcurementSource.included,
                includedInComponentId: 'material_unknown',
              ),
            )
          else
            c,
      ],
    );
    final template = SheetTemplates.capture(
      source,
      source.pages.first,
      'Snapshot',
    );
    final doc = EditorController(
      initialProject: pagesProject('Target'),
      autosaveEnabled: false,
    );
    addTearDown(doc.dispose);
    final before = doc.project;
    expect(doc.insertSheetTemplate(template), isTrue, reason: doc.status);
    final part =
        doc.project.componentById(doc.sheet.devices.single.componentId)!;
    final parent =
        doc.project.componentById(part.procurement.includedInComponentId!)!;
    expect(parent.id, isNot('material_unknown'));
    expect(parent.kind, ComponentKind.material);
    expect(
      parent.description,
      source.componentById('material_unknown')!.description,
    );
    expect(doc.project.components, hasLength(2));
    requireValidProject(doc.project);
    doc.undo();
    expect(doc.project.sameContent(before), isTrue);
    doc.redo();
    expect(doc.project.componentById(parent.id), isNotNull);
  });

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> checkSheetMenu(
    WidgetTester tester,
    WorkspaceController workspace,
  ) async {
    final doc = workspace.active;
    await tester.tap(
      sheetRow('1 · First page'),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text(l10n.saveSheetTemplate));
    await tester.enterText(find.byType(TextFormField), 'Repeated');
    await tap(tester, find.text(l10n.save));
    expect(doc.project.sheetTemplates.single.name, 'Repeated');
    Future<void> open() async {
      await tap(
        tester,
        find.byTooltip(l10n.projectWithDetails(doc.project.name)),
      );
      await tap(tester, find.text(l10n.sheetTemplates));
    }

    await open();
    await tap(tester, find.text('Repeated'));
    expect(workspace.activeTab?.sheetId, doc.activeSheetId);
    expect(doc.sheet.name, 'First page');
    expect(doc.activeSheetId, isNot('first'));
    await open();
    await tap(tester, find.byTooltip(l10n.deleteSavedTemplate));
    expect(doc.project.sheetTemplates, isEmpty);
  }

  testWidgets(
    'sheet templates and independent projects from user and built-in templates',
    (tester) async {
      final source = pagesProject('Original').copyWith(description: r'${LINE}');
      final workspace = await mount(tester, project: source);
      final doc = workspace.active;
      Future<void> file(String action) async {
        await tap(tester, find.byTooltip(l10n.file));
        await tap(tester, find.text(action));
      }

      await checkSheetMenu(tester, workspace);
      final current = doc.project;
      final history = doc.undoHistory.length;
      await file(l10n.saveProjectTemplate);
      await tester.enterText(find.byType(TextFormField), 'Saved prototype');
      await tap(tester, find.text(l10n.save));
      await doc.persistence.saveTemplate(doc.project, 'Broken');
      final broken = (await doc.persistence.listTemplates()).singleWhere(
        (s) => s.name == 'Broken',
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '${PreferencesProjectStorage.prefix}${broken.sessionId}',
        '{broken',
      );
      await file(l10n.projectTemplates);
      expect(find.text(l10n.unreadableTemplate), findsOneWidget);
      expect(find.text(broken.sessionId), findsOneWidget);
      await tap(tester, find.text('Saved prototype'));
      await tap(tester, find.text(l10n.createFromTemplate));
      expect(workspace.documents, hasLength(1));
      expect(find.text(Msg.invalidProjectTemplate.render()), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, 'Project B');
      await tester.enterText(find.byType(TextFormField).last, 'East');
      await tap(tester, find.text(l10n.createFromTemplate));
      expect(workspace.documents, hasLength(2));
      expect(doc.project, same(current));
      expect(doc.undoHistory, hasLength(history));
      expect(workspace.active.project.name, 'Project B');
      expect(workspace.active.project.description, 'East');
      expect(workspace.active.currentFile, isNull);
      expect(workspace.active.project.id, isNot(source.id));
      expect(workspace.active.documentSessionId, isNot(doc.documentSessionId));
      await file(l10n.projectTemplates);
      await tap(tester, find.byTooltip(l10n.deleteSavedTemplate));
      await tap(tester, find.text(l10n.deleteSavedTemplate));
      expect(find.text('Saved prototype'), findsNothing);
      expect(await doc.persistence.listTemplates(), isEmpty);
      await tap(
        tester,
        find.text(Msg.templateMachine.render(source.documentLanguage)),
      );
      await tap(tester, find.text(l10n.createFromTemplate));
      expect(workspace.documents, hasLength(3));
      expect(workspace.active.sheet.type, SheetType.form);
    },
  );
}
