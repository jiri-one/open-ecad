// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/assistant_preview.dart';
import 'package:open_ecad/services/assistant_service.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';
import 'package:open_ecad/widgets/cable_cores.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/cable_fixture.dart';
import '../packages/ecad_core/test/support.dart'
    show block, syntheticComponent, terminalProject;
import 'clipboard_service_test.dart' show capture, prepare;
import 'localization_test.dart' show pdfText;
import 'mirror_test.dart' show mountEditor, rightClick, screenPoint;

Future<EditorController> _show(
  WidgetTester tester,
  String lang, {
  bool withCable = true,
}) async {
  final old = Languages.current;
  Languages.current = lang;
  addTearDown(() => Languages.current = old);
  final app = EditorController(
    initialProject: cableProject(withCable: withCable),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  await tester.binding.setSurfaceSize(const Size(900, 1100));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: app,
          builder: (_, _) => InventoryPanel(app: app),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return app;
}

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = _field(label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) =>
    _tap(tester, find.widgetWithText(FilledButton, l10n.save));

EcadProject _wiredTerminals({bool manual = false}) {
  final base = terminalProject(const {
    'a': Vec2(200, 100),
    'b': Vec2(200, 350),
  });
  final sheet = base.pages.single;
  final auto = AutoConnect.automaticWires(sheet).single;
  final p = base.copyWith(
    components: [
      ...base.components,
      const Component(
        id: 'lead',
        designation: '-W5',
        kind: ComponentKind.material,
        quantity: Quantity.millimetres(null),
        cable: CableSpec(type: 'Control', coreCount: 2),
      ),
    ],
    pages: [
      sheet.copyWith(
        wires: [if (manual) Wire(id: 'wire', from: auto.from, to: auto.to)],
        graphics: [
          drawingFromPoints(
            'mark',
            DrawingGeometry(DrawingShape.line, const [
              Vec2(125, 215),
              Vec2(275, 215),
            ]),
          ),
        ],
      ),
    ],
  );
  final edit = CableAssignments(p).across('lead', sheet.id, 'mark');
  return (ProjectEngine(p)..execute(edit.commandsFor(p))).project;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  testWidgets(
    'a blocked paste over an assigned auto wire recovers on moving away',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final base = _wiredTerminals();
      final sheet = base.pages.single;
      final wall = block('wall', const Vec2(680, 220), PortSide.top);
      final p = base.copyWith(
        components: [...base.components, syntheticComponent(wall)],
        pages: [
          sheet.copyWith(devices: [...sheet.devices, wall]),
        ],
      );
      var text = '';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          text = (call.arguments as Map)['text'] as String;
        }
        if (call.method == 'Clipboard.getData') return {'text': text};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final app = await mountEditor(tester, p);
      app.select({'wall'});
      await app.copySelectionToClipboard();
      await app.beginClipboardPaste();
      await tester.pumpAndSettle();
      final preview = app.pastePreview!;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final free = screenPoint(tester, app, const Vec2(480, 220));
      await mouse.addPointer(location: free);
      await tester.pump();
      await mouse.moveTo(screenPoint(tester, app, const Vec2(200, 280)));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text(l10n.occupiedChooseAClearPosition), findsOneWidget);
      expect(app.project, same(p));
      await mouse.moveTo(free);
      await tester.pump();
      expect(find.text(l10n.occupiedChooseAClearPosition), findsNothing);
      expect(app.pastePreview, same(preview));
      expect(
        app.placeClipboard(app.viewport.pastePosition!),
        isTrue,
        reason: app.status,
      );
      expect(app.sheet.devices, hasLength(4));
      await mouse.removePointer();
    },
  );

  test('an assigned automatic wire can be duplicated on its own sheet', () {
    final p = _wiredTerminals();
    final fragment = capture(p, {'a', 'b', 'mark'});
    final copy = prepare(fragment, p);
    final engine = ProjectEngine(p)
      ..execute(copy.commandsAt(copy.anchor + const Vec2(350, 0)));
    final wires = AutoConnect.automaticWires(engine.project.pages.single);
    expect(wires, hasLength(2));
    final index = CableAssignments(engine.project);
    expect(wires.map((w) => index.owner(w.id)!.cable.id).toSet(), hasLength(2));
    final response = ProjectReadTools(p).call('preview_actions', {
      'sheetId': 'sheet',
      'baseRevision': p.revision,
      'selectedDeviceIds': ['a', 'b'],
      'actions': [
        {'op': 'duplicate_selected', 'count': 1},
      ],
    });
    expect(response['valid'], isTrue, reason: response.toString());
  });

  test(
    'rotated terminal copies keep the actual automatic wire in the preview and commit',
    () {
      final p = _wiredTerminals();
      final fragment = capture(p, {'a', 'b', 'mark'});
      const position = Vec2(530, 380);
      for (final existing in [false, true]) {
        final target = EcadProject(
          id: 'other',
          name: 'Test',
          pages: [Sheet(id: 'new', number: '1', name: 'Empty')],
          components: [
            if (existing)
              p
                  .componentById('lead')!
                  .copyWith(
                    id: 'target',
                    cable: const CableSpec(type: 'Control', coreCount: 2),
                  ),
          ],
        );
        final initial = fragment.prepare(
          project: target,
          target: target.pages.single,
          sessionId: 'target',
          instanceId: 'instance',
          generation: 1,
          cableTargets: {if (existing) 'lead': 'target'},
        );
        for (final angle in [90.0, 180.0, 270.0, 0.0]) {
          final copy = initial.transformed(SymbolTransform(rotation: angle));
          final placed = copy.previewAt(position);
          expect(placed.layout.cableLabels, hasLength(2));
          final engine = ProjectEngine(target)
            ..execute(copy.commandsAt(position));
          for (final doc in [copy.preview, placed.project, engine.project]) {
            final wire = AutoConnect.automaticWires(doc.pages.single).single;
            final owner = CableAssignments(doc).owner(wire.id)!;
            expect(owner.core.connection!.wireId, wire.id);
            if (existing) expect(owner.cable.id, 'target');
          }
        }
      }
    },
  );

  test('two copies of an assigned manual wire commit and undo as a batch', () {
    final initial = _wiredTerminals(manual: true);
    final numbered = ProjectEngine(initial)
      ..execute([WireNumbering(initial).preview(start: 101).command]);
    final p = numbered.project;
    final copy = multipleSchematicCopies(
      p,
      p.pages.single,
      {'a', 'b', 'mark'},
      2,
      const Vec2(220, 40),
    );
    final engine = ProjectEngine(p)..execute(copy.commands);
    final wires = engine.project.pages.single.wires;
    expect(wires, hasLength(3));
    expect(copy.commands.whereType<NumberPastedWires>(), isEmpty);
    final index = CableAssignments(engine.project);
    expect(wires.map((w) => index.owner(w.id)!.cable.id).toSet(), hasLength(3));
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(p), isTrue);
  });
  DrawingElement line() => drawingFromPoints(
    'line',
    DrawingGeometry(DrawingShape.line, const [Vec2(240, 110), Vec2(240, 240)]),
  );
  Future<void> menu(
    WidgetTester tester,
    EditorController app,
    String item,
  ) async {
    final row = find.byKey(PageStorageKey('${app.documentSessionId}-run'));
    await _tap(
      tester,
      find.descendant(of: row, matching: find.byType(PopupMenuButton<String>)),
    );
    await _tap(tester, find.widgetWithText(PopupMenuItem<String>, item));
  }

  for (final lang in ['cs', 'en']) {
    testWidgets(
      'a core keeps its wire through a rename and a reorder in $lang',
      (tester) async {
        final app = await _show(tester, lang);
        final original = app.project;
        await menu(tester, app, l10n.cableSchedule);
        await _tap(tester, find.byKey(const ValueKey(('core-wire', 0))));
        await _tap(tester, find.byKey(const ValueKey(('core-target', 'link'))));
        await tester.enterText(
          find.byKey(const ValueKey(('core-name', 0))),
          'BN',
        );
        await _tap(tester, find.byTooltip(l10n.coreMoveDown).first);
        await _tap(tester, find.text(Msg.shieldNone.render()).first);
        await _tap(tester, find.text(Msg.shieldBoth.render()).last);
        expect(app.project, same(original));
        await _save(tester);
        expect(tester.takeException(), isNull);
        final spec = app.project.componentById('run')!.cable!;
        expect(spec.rows[1].name, 'BN');
        expect(spec.rows[1].connection!.wireId, 'link');
        expect(spec.shield!.termination, ShieldTermination.both);
        expect(app.undoHistory, hasLength(1));
        await menu(tester, app, l10n.cableSchedule);
        await tester.enterText(
          find.byKey(const ValueKey(('core-name', 1))),
          'BK',
        );
        await _tap(tester, find.byTooltip(l10n.coreRelease).at(1));
        await _save(tester);
        final free = app.project.componentById('run')!.cable!.rows[1];
        expect(free.name, 'BK');
        expect(free.id, spec.rows[1].id);
        expect(free.connection, isNull);
        app.undo();
        app.undo();
        expect(app.project.sameContent(original), isTrue);
      },
    );

    testWidgets('a changed revision invalidates the wire picker in $lang', (
      tester,
    ) async {
      final app = await _show(tester, lang);
      await menu(tester, app, l10n.cableSchedule);
      await tester.enterText(
        find.byKey(const ValueKey(('core-name', 0))),
        'BK',
      );
      app.saveComponent(testCable.copyWith(designation: '-W8'));
      await tester.pumpAndSettle();
      await _save(tester);
      expect(find.text(l10n.cableDraftExpired), findsOneWidget);
      expect(app.undoHistory, hasLength(1));
      expect(app.project.componentById('run')!.cable!.rows, isEmpty);
    });
  }

  for (final existing in [false, true]) {
    testWidgets(
      'a selected line and ${existing ? 'existing' : 'new'} cable make one undo step',
      (tester) async {
        final app = await _show(tester, 'cs', withCable: existing);
        expect(
          app.executeEdit([
            AddGraphics('s', [line()]),
          ], () => 'Draw'),
          isTrue,
        );
        app.select({'line'});
        await tester.pumpAndSettle();
        final before = app.project;
        if (existing) {
          await menu(tester, app, l10n.cableMark);
          expect(find.text('link'), findsOneWidget);
        } else {
          await _tap(tester, find.text(l10n.newCable));
          await _enter(tester, l10n.cableDesignation, 'W2');
          await _enter(tester, l10n.cableType, 'Control');
          await _enter(tester, l10n.cableCoreCount, '4');
          await _tap(tester, find.text(l10n.cableMark));
        }
        await _save(tester);
        expect(tester.takeException(), isNull);
        expect(find.byType(AlertDialog), findsNothing);
        final c = app.project.components.singleWhere((c) => c.cable != null);
        expect(app.sheet.graphics.single.cableId, c.id);
        expect(c.cable!.rows.first.connection!.wireId, 'link');
        app.undo();
        expect(app.project.sameContent(before), isTrue);
      },
    );
  }

  test(
    'the editor can preview a mark without sending the drawing elsewhere',
    () async {
      final p = cableProject();
      final source = p.copyWith(
        pages: [
          p.pages.single.copyWith(graphics: [line()]),
        ],
      );
      final action = {
        'op': 'mark_cable',
        'cableId': 'run',
        'graphicId': 'line',
      };
      final args = jsonEncode({
        'actions': [action],
        'baseRevision': source.revision,
      });
      final result = await AssistantPreview(
        args,
        0,
        useSelection: true,
      ).runInEditor(source, 's', {});
      expect(result['valid'], isTrue, reason: result.toString());
      final proposal = AssistantService().fromActions(
        [action],
        project: source,
        sheetId: 's',
        selectedDeviceIds: {},
      );
      expect(proposal.canApply, isTrue, reason: proposal.message);
      final after = proposal.preview(source);
      expect(after.pages.single.graphics.single.cableId, 'run');
      expect(CableAssignments(after).owner('link')!.cable.id, 'run');
      expect(source.pages.single.graphics.single.cableId, isNull);
      expect(source.componentById('run')!.cable!.rows, isEmpty);
    },
  );

  testWidgets(
    'a two-hole gland offers the second hole after the first one is used',
    (tester) async {
      final app = await _show(tester, 'cs');
      app.saveComponent(
        app.project.componentById('gland')!.copyWith(glandHoles: 2),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text(l10n.newCable));
      await _enter(tester, l10n.cableDesignation, 'W4');
      await _enter(tester, l10n.cableType, 'Control');
      await _enter(tester, l10n.cableCoreCount, '2');
      await _tap(tester, find.text(l10n.cableGland).first);
      await _tap(tester, find.byKey(const ValueKey(('cable-item', 'gland'))));
      await _save(tester);
      final selected = app.project.components.last.cable!.from;
      expect(selected.glandComponentId, 'gland');
      expect(selected.glandHole, 2);
      expect(app.project.componentById('run')!.cable!.from.glandHole, 1);
    },
  );

  testWidgets(
    'the clipboard dialog can use a destination without importing a second gland',
    (tester) async {
      final app = await _show(tester, 'en');
      final p = cableProject().copyWith(id: 'other');
      final source = p.copyWith(
        pages: [
          p.pages.single.copyWith(graphics: [line()]),
        ],
      );
      final edit = CableAssignments(source).across('run', 's', 'line');
      final after =
          (ProjectEngine(source)..execute(edit.commandsFor(source))).project;
      final fragment = SchematicFragment.capture(
        project: after,
        sheet: after.pages.single,
        selectedIds: {'W1', 'B2', 'line'},
        sessionId: 'other',
        instanceId: 'other',
        generation: 1,
      );
      final selection = chooseCableTargets(
        tester.element(find.byType(InventoryPanel)),
        fragment.data,
        app.project,
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.text(l10n.cablePasteNew).first);
      await _tap(tester, find.textContaining('Flexible ·').last);
      await _tap(tester, find.widgetWithText(FilledButton, l10n.apply));
      final chosen = await selection;
      expect(chosen, {'run': 'run'});
      final copy = fragment.prepare(
        project: app.project,
        target: app.sheet,
        sessionId: 'target',
        instanceId: 'target',
        generation: 1,
        cableTargets: chosen!,
      );
      final before = app.project;
      expect(
        app.executeEdit(
          copy.commandsAt(copy.anchor + const Vec2(0, 200)),
          () => 'Insert',
        ),
        isTrue,
        reason: app.status,
      );
      final result = app.project;
      expect(result.components.where((c) => c.canBeCableGland), hasLength(1));
      expect(result.components.where((c) => c.cable != null), hasLength(1));
      expect(app.sheet.graphics.single.cableId, 'run');
      expect(
        CableAssignments(result).owner(app.sheet.wires.last.id)!.cable.id,
        'run',
      );
      app.undo();
      expect(app.project.sameContent(before), isTrue);
    },
  );

  testWidgets('a core label can be dragged directly and reset from the mark', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final p = cableProject();
    final source = p.copyWith(
      pages: [
        p.pages.single.copyWith(graphics: [line()]),
      ],
    );
    final edit = CableAssignments(source).across('run', 's', 'line');
    final engine = ProjectEngine(source)..execute(edit.commandsFor(source));
    final app = await mountEditor(tester, engine.project);
    final core = app.project.componentById('run')!.cable!.rows.first;
    Offset center() =>
        SchematicLayout(
          app.resolver,
          app.sheet,
        ).cableLabels[('line', core.id)]!.bounds.center;
    Offset screen(Offset point) =>
        screenPoint(tester, app, Vec2(point.dx, point.dy));
    final start = center();
    final drag = await tester.startGesture(screen(start));
    const end = Offset(400, 270);
    await drag.moveTo(screen(end));
    await drag.up();
    await tester.pumpAndSettle();
    expect((center() - end).distance, lessThan(.001), reason: app.status);
    expect(app.sheet.graphics.single.cableAnchors.keys, [core.id]);
    expect(app.undoHistory, hasLength(1));
    await rightClick(tester, screen(const Offset(240, 130)));
    await tester.tap(find.text(l10n.alignCableLabels));
    await tester.pumpAndSettle();
    expect((center() - start).distance, lessThan(.001));
    expect(app.sheet.graphics.single.cableAnchors, hasLength(2));
    await rightClick(tester, screen(const Offset(240, 130)));
    await tester.tap(find.text(l10n.resetCableLabels));
    await tester.pumpAndSettle();
    expect(app.sheet.graphics.single.cableAnchors, isEmpty);
    expect(app.project.sameContent(engine.project), isTrue);
  });

  test(
    'a printed core label can move, reset or be omitted as one object',
    () async {
      final p = cableProject();
      final source = p.copyWith(
        pages: [
          p.pages.single.copyWith(graphics: [line()]),
        ],
      );
      final edit = CableAssignments(source).across('run', 's', 'line');
      final engine = ProjectEngine(source)..execute(edit.commandsFor(source));
      engine.execute([
        WireNumbering(
          engine.project,
        ).preview(fixed: [(wireId: 'link', number: 'CP-42')]).command,
      ]);
      final a = engine.project;
      final rows = a.componentById('run')!.cable!.rows;
      engine.execute(
        CableAssignments(a)
            .preview('run', [
              rows.first.rename('Ftw-22'),
              ...rows.skip(1),
            ], shield: null)
            .commandsFor(a),
      );
      Sheet sheet() => engine.project.pages.single;
      SchematicLayout layout() =>
          SchematicLayout(ProjectResolver(engine.project), sheet());
      final key = ('line', rows.first.id);
      final original = layout().cableLabels[key]!;
      expect(original.text, 'Ftw-22');
      final label = layout().labels
          .query(original.bounds)
          .singleWhere(
            (l) => l.part == LabelPart.cable && l.portId == rows.first.id,
          );
      expect(label.hasAnchor(sheet()), isFalse);
      engine.execute([label.move(sheet(), const Offset(400, 270))]);
      expect(label.hasAnchor(sheet()), isTrue);
      expect(layout().cableLabels[key]!.bounds.center, const Offset(400, 270));
      final exporter = ProjectExportService();
      String svg() => exporter.svg(engine.project, sheetId: 's');
      expect('Ftw-22'.allMatches(svg()), hasLength(1));
      final schedule = buildWiringTable(
        engine.project,
        BomReportKind.cableCores,
      );
      expect(schedule.rows.first.cells.last, 'CP-42');
      expect(schedule.rows.last.cells.last, isEmpty);
      expect('CP-42'.allMatches(svg()), hasLength(1));
      final pdf = await exporter.pdf(engine.project);
      expect(pdf, isNotEmpty);
      final python = kIsWeb ? null : Platform.environment['ECAD_PDF_PYTHON'];
      if (python != null) {
        final text = await pdfText(pdf, python);
        expect('Ftw-22'.allMatches(text), hasLength(1));
        expect('CP-42'.allMatches(text), hasLength(1));
      }
      engine.execute([label.move(sheet(), const Offset(-200, -200))]);
      expect(layout().cableLabels[key], isNull);
      expect(
        layout().warnings.any(
          (d) => d.code == 'cable_label_omitted' && d.graphicId == 'line',
        ),
        isTrue,
      );
      expect(svg(), isNot(contains('Ftw-22')));
      expect(
        sheet().graphics.single.geometry!.toJson(),
        line().geometry!.toJson(),
      );
      final aligned = PrintedDocument(
        engine.project,
      ).sheet(sheet()).alignCableLabels('line');
      expect(
        aligned.cableAnchors.keys,
        unorderedEquals(['run', rows.first.id]),
      );
      engine.execute([UpdateGraphic('s', aligned)]);
      expect(layout().cableLabels[key]!.bounds, original.bounds);
      expect(engine.undo(), isTrue);
      expect(layout().cableLabels[key], isNull);
      engine.execute([label.move(sheet(), null)]);
      expect(layout().cableLabels[key]!.bounds, original.bounds);
    },
  );

  test(
    'clipboard remaps cable dependencies without copying unrelated inventory',
    () {
      final p = cableDelivery();
      for (final cut in [false, true]) {
        final fragment = SchematicFragment.capture(
          project: p,
          sheet: p.pages.single,
          selectedIds: {'W1'},
          sessionId: 'session',
          instanceId: 'source',
          generation: 1,
          cut: cut,
        );
        expect(fragment.data.components, hasLength(3));
        final target = cableProject().copyWith(id: 'other');
        final copy =
            fragment
                .prepare(
                  project: target,
                  target: target.pages.single,
                  sessionId: 'other',
                  instanceId: 'other',
                  generation: 1,
                )
                .preview;
        final cable = copy.components.singleWhere((c) => c.cable != null);
        expect(
          cable.cable!.from.componentId,
          copy.pages.single.devices.single.componentId,
        );
        expect(
          cable.cable!.from.glandComponentId,
          copy.components.singleWhere((c) => c.canBeCableGland).id,
        );
        expect(cable.cable!.from.glandComponentId, isNot('gland'));
      }
    },
  );

  test('clipboard follows cable supplies through undrawn inventory', () {
    final p = cableDelivery();
    Procurement included(String id) => Procurement(
      source: ProcurementSource.included,
      includedInComponentId: id,
    );
    final source = p.copyWith(
      components: [
        for (final c in p.components)
          if (c.id == 'gland')
            c.copyWith(procurement: included('component_B2'))
          else if (c.id == 'component_B2')
            c.copyWith(procurement: included('kit'))
          else
            c,
        const Component(id: 'kit', designation: '-A1', note: 'Hidden'),
        const Component(id: 'unused', designation: '-A2'),
      ],
    );
    requireValidProject(source);
    for (final selection in [
      {'W1'},
      {'W1', 'B2'},
    ]) {
      final fragment = SchematicFragment.capture(
        project: source,
        sheet: source.pages.single,
        selectedIds: selection,
        sessionId: 'session',
        instanceId: 'source',
        generation: 1,
      );
      expect(
        fragment.data.components.map((c) => c.id),
        unorderedEquals([
          'component_W1',
          'run',
          'gland',
          'component_B2',
          'kit',
        ]),
      );
      expect(fragment.sheet.devices, hasLength(selection.length));
      final target = cableProject().copyWith(id: 'target');
      final copy =
          fragment
              .prepare(
                project: target,
                target: target.pages.single,
                sessionId: 'other',
                instanceId: 'target',
                generation: 1,
              )
              .preview;
      requireValidProject(copy);
      final gland = copy.components.singleWhere((c) => c.canBeCableGland);
      Component ownerOf(Component c) =>
          copy.componentById(c.procurement.includedInComponentId!)!;
      final device = ownerOf(gland);
      expect(device.id, isNot('component_B2'));
      expect(device.articleId, 'device');
      expect(ownerOf(device).designation, '-A1');
      expect(ownerOf(device).id, isNot('kit'));
      expect(ownerOf(device).note, isEmpty);
    }
  });

  for (final removeGland in [false, true]) {
    testWidgets(
      'an edit before first paint cannot ${removeGland ? 'break the gland link' : 'overwrite a newer type'}',
      (tester) async {
        final app = await _show(tester, 'en');
        await tester.tap(find.text(l10n.cableName('-W1 [2]')));
        final spec = testCable.cable!;
        final updated =
            removeGland
                ? spec.copyWith(
                  from: CableEnd(componentId: spec.from.componentId),
                )
                : spec.copyWith(type: 'Updated type');
        expect(
          app.executeEdit([
            UpdateComponent(testCable.copyWith(cable: updated)),
            if (removeGland) const DeleteComponent('gland'),
          ], () => 'Changed'),
          isTrue,
        );
        final current = app.project;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Flexible'), findsOneWidget);
        expect(find.text('Entry · Test seal'), findsOneWidget);
        await _enter(tester, l10n.cableCoreCount, '5');
        await _save(tester);
        expect(find.text(l10n.cableDraftExpired).hitTestable(), findsOneWidget);
        expect(app.project, same(current));
        expect(app.undoHistory, hasLength(1));
        await _tap(tester, find.text(l10n.cancel));
        await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
        await _enter(tester, l10n.cableCoreCount, '5');
        await _save(tester);
        expect(
          app.project.componentById('run')!.cable!.toJson(),
          updated.copyWith(coreCount: 5).toJson(),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('save reveals a rejected cable in a short dialog', (
    tester,
  ) async {
    final app = await _show(tester, 'cs');
    await tester.binding.setSurfaceSize(const Size(960, 640));
    await tester.pumpAndSettle();
    final initial = app.project;
    await _tap(tester, find.text(l10n.newCable));
    await _save(tester);
    final message = find.textContaining(Msg.invalidCableDesignation.render());
    expect(message.hitTestable(), findsOneWidget);
    expect(app.project, same(initial));
    await _enter(tester, l10n.cableDesignation, 'W3');
    await _enter(tester, l10n.cableType, 'Flexible');
    await _enter(tester, l10n.cableCoreCount, '3');
    await _save(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.project.components.last.designation, '-W3');
  });

  testWidgets(
    'a template keeps the cable type and article but starts with free ends',
    (tester) async {
      final app = await _show(tester, 'cs');
      final original = app.project;
      final row = find.byKey(PageStorageKey('${app.documentSessionId}-run'));
      final menu = find.descendant(
        of: row,
        matching: find.byType(PopupMenuButton<String>),
      );
      await _tap(tester, menu);
      await _tap(tester, find.text(l10n.copyCable));
      await _tap(tester, find.text(l10n.cancel));
      expect(app.project, same(original));
      await _tap(tester, menu);
      await _tap(tester, find.text(l10n.copyCable));
      await _enter(tester, l10n.cableDesignation, 'W3');
      await _save(tester);
      final copy = app.project.components.last;
      expect(copy.articleId, 'flex');
      expect(copy.cable!.type, 'Flexible');
      expect(copy.cable!.coreCount, 4);
      expect(copy.cable!.from.toJson(), isEmpty);
      expect(copy.cable!.to.toJson(), isEmpty);
      expect(copy.quantity.baseUnits, isNull);
      expect(copy.id, isNot(testCable.id));
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  testWidgets(
    'replacement confirms the edited cable, leaving the device untouched',
    (tester) async {
      final app = await _show(tester, 'en');
      final original = app.project;
      await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
      await _enter(tester, l10n.cableDesignation, '-W5');
      await _tap(tester, find.text('Test flex · Part-flex').last);
      await _tap(tester, find.text('Test round · Part-round').last);
      await _save(tester);
      expect(app.project, same(original));
      expect(find.text(l10n.cableName('-W5')), findsOneWidget);
      await _tap(
        tester,
        find.widgetWithText(FilledButton, l10n.articleReplace),
      );
      final changed = app.project.componentById('run')!;
      expect(changed.designation, '-W5');
      expect(changed.articleId, 'round');
      expect(changed.cable!.toJson(), testCable.cable!.toJson());
      expect(app.project.components.first, same(original.components.first));
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  for (final lang in ['cs', 'en']) {
    testWidgets(
      'a cable with a namesake, explicit end and gland is a single edit in $lang',
      (tester) async {
        final app = await _show(tester, lang, withCable: false);
        final original = app.project;
        await _tap(tester, find.text(l10n.newCable));
        await _enter(tester, l10n.cableDesignation, 'W1');
        await _enter(
          tester,
          l10n.cableLength,
          lang == 'cs' ? '2,375' : '2.375',
        );
        await _enter(tester, l10n.cableType, 'Flexible');
        await _enter(tester, l10n.cableCoreCount, '4');
        await _tap(tester, find.text(l10n.unassignedArticle));
        expect(find.text('Test device · Part-device'), findsNothing);
        await _tap(tester, find.text('Test flex · Part-flex').last);
        await _tap(tester, find.text(l10n.cableStart));
        expect(
          find.byKey(const ValueKey(('cable-item', 'gland'))),
          findsNothing,
        );
        await _tap(
          tester,
          find.byKey(const ValueKey(('cable-item', 'component_W1'))),
        );
        await _tap(tester, find.text(l10n.cableGland).first);
        expect(
          find.byKey(const ValueKey(('cable-item', 'component_W1'))),
          findsNothing,
        );
        await _tap(tester, find.byKey(const ValueKey(('cable-item', 'gland'))));
        await _enter(tester, l10n.cableExternalTarget, 'Bench');
        expect(app.project, same(original));
        await _save(tester);
        expect(tester.takeException(), isNull);
        final result = app.project;
        expect(app.undoHistory, hasLength(1));
        final cable = result.components.last;
        expect(cable.id, isNot('component_W1'));
        expect(cable.designation, '-W1');
        expect(cable.quantity.baseUnits, 2375);
        expect(cable.articleId, 'flex');
        expect(cable.cable!.toJson(), testCable.cable!.toJson());
        expect(result.components.first, same(original.components.first));
        expect(find.text(l10n.cableName('-W1 [2]')), findsOneWidget);
        app.undo();
        expect(app.project.sameContent(original), isTrue);
        app.redo();
        expect(app.project.sameContent(result), isTrue);
      },
    );

    testWidgets(
      'cancel, invalid count and stale rename do not write in $lang',
      (tester) async {
        final app = await _show(tester, lang);
        final initial = app.project;
        await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
        await _enter(tester, l10n.cableDesignation, '-W7');
        await _enter(tester, l10n.cableCoreCount, '0');
        await _save(tester);
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(Msg.invalidCoreCount.render()),
          ),
          findsOneWidget,
        );
        expect(app.project, same(initial));
        await _tap(tester, find.text(l10n.cancel));
        expect(app.undoHistory, isEmpty);
        await _tap(tester, find.text(l10n.cableName('-W1 [2]')));
        await _enter(tester, l10n.cableDesignation, '-W9');
        app.saveComponent(testCable.copyWith(designation: '-W8'));
        await tester.pumpAndSettle();
        await _save(tester);
        expect(find.text(l10n.cableDraftExpired), findsOneWidget);
        expect(app.project.componentById('run')!.designation, '-W8');
        expect(app.undoHistory, hasLength(1));
        await _tap(tester, find.text(l10n.cancel));
        await _tap(tester, find.text(l10n.cableName('-W8')));
        await _enter(tester, l10n.cableDesignation, '-W9');
        await _save(tester);
        expect(app.project.componentById('run')!.designation, '-W9');
        expect(app.project.components.first, same(initial.components.first));
        expect(
          app.project.componentById('run')!.cable!.toJson(),
          testCable.cable!.toJson(),
        );
        app.undo();
        expect(app.project.componentById('run')!.designation, '-W8');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
