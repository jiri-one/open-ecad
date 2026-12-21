// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/widgets/inventory.dart';

import '../packages/ecad_core/test/cabinet_route_fixture.dart';
import '../packages/ecad_core/test/cable_fixture.dart';
import '../packages/ecad_core/test/single_line_fixture.dart';
import '../packages/ecad_core/tool/benchmark_fixture.dart';
import 'localization_test.dart' show pdfText;

Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<EditorController> open(
  WidgetTester tester,
  String language, {
  EcadProject? source,
  String wireId = 'link',
}) async {
  final old = Languages.current;
  Languages.current = language;
  addTearDown(() => Languages.current = old);
  final app = EditorController(
    initialProject: source ?? cableProject(),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  await tester.binding.setSurfaceSize(const Size(1060, 880));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  if (source != null && source.sheetById('s') != null) app.setSheet('s');
  app.select({wireId});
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
  final h = app.project.harnesses.singleOrNull;
  await tap(
    tester,
    h == null
        ? find.text(Msg.newHarness.render())
        : find.byKey(ValueKey(('harness', h.id))),
  );
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final lang in ['cs', 'en']) {
    testWidgets(
      'a selected wire, its branches and drawing save in one edit ($lang)',
      (tester) async {
        final app = await open(tester, lang);
        final before = app.project;
        expect(find.text(Msg.harnessSelectedCount(1).render()), findsOneWidget);
        await tester.enterText(field(l10n.designation), 'WH1');
        await tester.enterText(field(Msg.harnessMin.render()), '650');
        await tap(tester, find.text(Msg.harnessBranchTab.render()));
        await tester.enterText(field(Msg.harnessBranch.render()).first, 'Top');
        await tester.enterText(field(Msg.harnessLength.render()).first, '400');
        await tap(tester, find.text(Msg.harnessParts.render()).first);
        await tap(tester, find.text(Msg.harnessBraid.render()).first);
        await tap(
          tester,
          find.byKey(const ValueKey(('choose-article', 'round'))),
        );
        await tap(tester, find.text(Msg.addNailboard.render()));
        await tap(tester, find.widgetWithText(FilledButton, l10n.save));
        expect(app.sheet.type, SheetType.nailboard, reason: app.status);
        final h = app.project.harnesses.single;
        expect(app.sheet.harnessId, h.id);
        expect(h.name, 'WH1');
        expect(h.wires.single.minimumMm, 650);
        expect(h.branches.first.name, 'Top');
        expect(h.branches.first.parts.single.articleId, 'round');
        expect(
          buildBom(app.project).articles
              .singleWhere((r) => r.articleId == 'round')
              .installed
              .knownBaseUnits,
          400,
        );
        expect(
          validateProject(app.project).where((d) => d.code.contains('harness')),
          isEmpty,
        );
        app.undo();
        await tester.pumpAndSettle();
        expect(app.project.sameContent(before), isTrue);
        expect(app.canUndo, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a selected single-line feeder prints every pair of pins', (
    tester,
  ) async {
    final app = await open(
      tester,
      'cs',
      source: feederViews(multi: false),
      wireId: 's_0_1_0',
    );
    expect(find.text(Msg.harnessSelectedCount(3).render()), findsOneWidget);
    await tester.enterText(field(l10n.designation), 'WH1');
    await tap(tester, find.text(Msg.addNailboard.render()));
    await tap(tester, find.widgetWithText(FilledButton, l10n.save));
    expect(app.sheet.type, SheetType.nailboard, reason: app.status);
    final project = app.project;
    expect(project.harnesses.single.wires, hasLength(3));
    final board = PrintedDocument(project).sheet(app.sheet).nailboard!;
    expect(board.omitted, isEmpty);
    final export = ProjectExportService();
    final svg = export.svg(project, sheetId: app.sheet.id);
    final text = await tester.runAsync(() async {
      final pdf = await export.pdf(project, sheetId: app.sheet.id);
      expect(pdf, isNotEmpty);
      final python = Platform.environment['ECAD_PDF_PYTHON'];
      return python == null ? null : await pdfText(pdf, python);
    });
    for (final i in [1, 3, 5]) {
      final pair = '-K1:$i → -Q1:${i + 1}';
      expect(board.texts.map((t) => t.run.source), contains(pair));
      expect(svg, contains(pair));
      if (text != null) expect(text, contains(pair));
    }
  });

  testWidgets(
    'temporarily hiding a connection keeps both branch drafts and pin accessories',
    (tester) async {
      final p = feederViews(
        single: false,
      ).copyWith(articles: cableProject().articles);
      const wire = 'm_0_1_0';
      final selected = HarnessIndex(p).select('H1', [wire, 'm_1_2_0']);
      final h = selected.copyWith(
        branches: [
          for (final b in selected.branches)
            if (b.ownerId == 'm_M1')
              b
            else
              b.copyWith(
                lengthMm: 400,
                name: b.ownerId == 'm_Q1' ? 'Dveře' : 'Panel',
                parts: [
                  const HarnessPart(HarnessPartKind.braid, 'round'),
                  const HarnessPart(
                    HarnessPartKind.termination,
                    'seal',
                    wireId: wire,
                  ),
                  if (b.ownerId == 'm_K1')
                    const HarnessPart(
                      HarnessPartKind.termination,
                      'seal',
                      wireId: 'm_1_2_0',
                    ),
                ],
              ),
        ],
      );
      final app = await open(tester, 'cs', source: p.copyWith(harnesses: [h]));
      final branchTab = find.text(Msg.harnessBranchTab.render());
      final member = find.descendant(
        of: find.byKey(const ValueKey(('member', wire))),
        matching: find.byType(CheckboxListTile),
      );
      await tap(tester, branchTab);
      await tester.enterText(field(Msg.harnessLength.render()).first, '410');
      await tap(tester, find.text(l10n.wires));
      await tap(tester, member);
      await tap(tester, branchTab);
      expect(find.text('Dveře'), findsNothing);
      await tap(tester, find.text(l10n.wires));
      await tap(tester, member);
      await tap(tester, find.widgetWithText(FilledButton, l10n.save));
      final stored = app.project.harnesses.single;
      expect(stored.branches.map((b) => b.toJson()), [
        h.branches.first.copyWith(lengthMm: 410).toJson(),
        ...h.branches.skip(1).map((b) => b.toJson()),
      ]);
    },
  );

  testWidgets(
    'rebuilding an offscreen branch shows its current label and length',
    (tester) async {
      final p = createBenchmarkProject(deviceCount: 40, devicesPerSheet: 5);
      final h = HarnessIndex(
        p,
      ).select('H1', p.pages.map((s) => s.wires.first.id));
      final app = await open(tester, 'cs', source: p.copyWith(harnesses: [h]));
      await tap(tester, find.text(Msg.harnessBranchTab.render()));
      final names = field(Msg.harnessBranch.render());
      final lengths = field(Msg.harnessLength.render());
      await tester.enterText(names.first, 'Přívod');
      await tester.enterText(lengths.first, '625');
      await tester.tap(names.at(1));
      await tester.pumpAndSettle();
      final scroll = Scrollable.of(tester.element(names.first)).position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('625'), findsNothing);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(names.first).controller!.text, 'Přívod');
      expect(tester.widget<TextField>(lengths.first).controller!.text, '625');
      await tap(tester, find.widgetWithText(FilledButton, l10n.save));
      final first = app.project.harnesses.single.branches.first;
      expect(
        (first.id, first.name, first.lengthMm),
        (h.branches.first.id, 'Přívod', 625),
      );
    },
  );

  testWidgets('a routed branch can keep its own manual length', (tester) async {
    final app = await open(tester, 'cs', source: routedPanel());
    await tester.enterText(field(l10n.designation), 'WH1');
    await tap(tester, find.text(Msg.harnessBranchTab.render()));
    final first = field(Msg.harnessLength.render()).first;
    expect(tester.widget<TextField>(first).controller!.text, '145');
    expect(tester.widget<TextField>(first).enabled, isFalse);
    await tap(tester, find.text(Msg.harnessUseRoute.render()).first);
    expect(tester.widget<TextField>(first).controller!.text, '250');
    await tester.enterText(first, '175');
    await tap(tester, find.widgetWithText(FilledButton, l10n.save));
    final h = app.project.harnesses.single;
    final view = HarnessIndex(app.project).topology(h);
    expect(h.branches.first.useRoute, isFalse);
    expect(view.lengthOf(h.branches.first), 175);
    expect(view.lengthOf(h.branches.last), 145);
  });

  testWidgets('a project edit invalidates an open harness dialog', (
    tester,
  ) async {
    final app = await open(tester, 'en');
    await tester.enterText(field(l10n.designation), 'Harness A');
    app.renameProject('Revised');
    await tap(tester, find.widgetWithText(FilledButton, l10n.save));
    expect(find.text(Msg.harnessInvalidated.render()), findsOneWidget);
    expect(app.project.harnesses, isEmpty);
  });

  test('canvas, SVG and searchable PDF share the assembled drawing', () async {
    final p = cableProject();
    final index = HarnessIndex(p);
    final h = index.select('Orlí-42', ['link']);
    final board = index.nailboard(h, p.pages.first).sheet;
    final project = p.copyWith(harnesses: [h], pages: [...p.pages, board]);
    final page = layoutDocument(project).firstPageFor(board.id);
    expect(page.diagnostics, isEmpty);
    final rows = page.printed.nailboard!.texts;
    expect(rows.any((t) => t.run.source.contains('→')), isTrue);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(3);
    page.drawing.paintNailboard(canvas, Colors.black);
    final picture = recorder.endRecording();
    final image = await picture.toImage(1260, 891);
    final data = (await image.toByteData())!.buffer.asUint8List();
    expect(data.where((v) => v != 0).length, greaterThan(1000));
    image.dispose();
    picture.dispose();
    final exporter = ProjectExportService();
    final svg = exporter.svg(project, sheetId: board.id);
    expect(svg, contains('data-nailboard="${h.id}"'));
    for (final b in h.branches) {
      expect(svg, contains('data-branch="${b.id}"'));
    }
    expect('Orlí-42</text>'.allMatches(svg), hasLength(1));
    final pdf = await exporter.pdf(project, sheetId: board.id);
    expect(pdf, isNotEmpty);
    if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
      final text = await pdfText(pdf, python);
      expect('Orlí-42'.allMatches(text), hasLength(1));
      expect(text, contains('250 mm'));
      expect(text, contains('→'));
    }
  });

  test(
    'a 300-sheet nailboard drops superseded work without a report sheet',
    () async {
      final source = cableProject();
      final index = HarnessIndex(source);
      final h = index.select('A1', ['link']);
      final board = index.nailboard(h, source.pages.first).sheet;
      final p = source.copyWith(
        harnesses: [h],
        pages: [
          ...source.pages,
          board,
          for (var i = 3; i <= 300; i++)
            Sheet(id: 'page$i', number: '$i', name: 'Page $i'),
        ],
      );
      final editor = EditorDocument();
      addTearDown(editor.dispose);
      final first = editor.page(p, board, () => fail('stale drawing'));
      expect(first.pending, isTrue);
      final after = p.copyWith(
        revision: 1,
        harnesses: [
          h.copyWith(
            branches: [
              h.branches.first.copyWith(lengthMm: 480),
              h.branches.last,
            ],
          ),
        ],
      );
      final ready = Completer<void>();
      expect(editor.page(after, board, ready.complete).pending, isTrue);
      await ready.future;
      final result = editor.page(after, board, () => fail('already prepared'));
      expect(result.pending, isFalse);
      expect(
        result.printed.nailboard!.texts.any(
          (t) => t.run.source.contains('480 mm'),
        ),
        isTrue,
      );
    },
  );

  test('an overwide title is omitted whole and leaves every branch', () {
    final p = cableProject();
    final index = HarnessIndex(p);
    final h = index.select('W' * 64, ['link']);
    final board = index
        .nailboard(h, p.pages.first)
        .sheet
        .copyWith(paperSizeMm: SizeMm.a4Landscape);
    final project = p.copyWith(harnesses: [h], pages: [...p.pages, board]);
    final issue = validateProject(
      project,
    ).singleWhere((d) => d.code == 'nailboard_text_omitted');
    expect(issue.message, contains(h.name));
    final svg = ProjectExportService().svg(project, sheetId: board.id);
    expect(svg.contains(h.name), isFalse);
    for (final b in h.branches) {
      expect(svg, contains('data-branch="${b.id}"'));
    }
  });
}
