// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui' show PictureRecorder;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/cabinet_guides.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/widgets/cabinet_editor.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/sheet_settings.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import '../packages/ecad_core/test/mechanics_fixture.dart';

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Future<void> enter(WidgetTester t, String label, String value) async {
  final f =
      find
          .byWidgetPredicate(
            (w) => w is TextField && w.decoration?.labelText == label,
          )
          .last;
  await t.ensureVisible(f);
  await t.enterText(f, value);
  await t.pumpAndSettle();
}

Future<void> save(WidgetTester t) =>
    tap(t, find.widgetWithText(FilledButton, l10n.save).last);

Future<EditorController> open(
  WidgetTester t,
  EcadProject p, {
  String lang = 'cs',
  String? article,
  bool view = false,
}) async {
  final old = Languages.current;
  Languages.current = lang;
  addTearDown(() => Languages.current = old);
  final app = EditorController(initialProject: p, autosaveEnabled: false);
  addTearDown(app.dispose);
  await t.binding.setSurfaceSize(const Size(920, 770));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder:
              (context) => TextButton(
                onPressed: () {
                  if (view) {
                    editMountingView(context, app);
                  } else if (article != null) {
                    editArticle(context, app, article: p.articleById(article));
                  } else {
                    showCabinetMechanics(context, app);
                  }
                },
                child: const Text('Open'),
              ),
        ),
      ),
    ),
  );
  await tap(t, find.text('Open'));
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final lang in ['cs', 'en']) {
    testWidgets(
      'stage a bar, an attached hole and a dimension as one edit ($lang)',
      (t) async {
        final p = cabinetProject();
        final app = await open(t, p, lang: lang);
        expect(
          find.textContaining(l10n.cabinetIncomplete('0 kg', '5')),
          findsOneWidget,
        );
        await tap(t, find.text(l10n.mechanicalBar));
        await enter(t, l10n.barConductor, 'Line');
        await enter(t, l10n.cabinetRailStartX, '50');
        await enter(t, l10n.cabinetRailStartY, '50');
        await enter(t, l10n.cabinetLength, '100');
        await enter(t, l10n.widthMm, '12');
        await enter(t, l10n.cabinetLoss, lang == 'cs' ? '0,5' : '0.5');
        await save(t);
        expect(find.text(Msg.barCollision('Line').render()), findsOneWidget);
        await enter(t, l10n.cabinetRailStartY, '110');
        await save(t);
        expect(
          find.textContaining(lang == 'cs' ? '12,5 W' : '12.5 W'),
          findsOneWidget,
        );
        await tap(t, find.text(l10n.mechanicalHole));
        await tap(t, find.byType(DropdownButtonFormField<String>).last);
        await tap(t, find.textContaining('Line · X').last);
        await enter(t, l10n.holeCentreX, '30');
        await enter(t, l10n.holeCentreY, '0');
        await enter(t, l10n.holeSize, '4');
        await save(t);
        expect(find.textContaining('X 80 · Y 130'), findsOneWidget);
        await tap(t, find.text(l10n.mechanicalMeasure));
        await enter(t, l10n.spanFromX, '50');
        await enter(t, l10n.spanFromY, '110');
        await enter(t, l10n.spanToX, '150');
        await enter(t, l10n.spanToY, '110');
        await enter(t, l10n.spanOffset, '-14');
        await save(t);
        expect(app.project, same(p));
        await save(t);
        final l = app.activeLayout!;
        expect(l.busbars.single.lossWatts, 0.5);
        expect(l.busbars.single.thicknessMm, isNull);
        expect(l.openings.single.ownerId, l.busbars.single.id);
        expect(MountingGeometry(l).holes.single.centerMm, const Vec2(80, 110));
        expect(l.measures.single.lengthMm, 100);
        expect(app.project.revision, 1);
        app.undo();
        expect(app.project.sameContent(p), isTrue);
      },
    );
  }

  testWidgets(
    'edit and remove a rectangle and cancel or commit the staged changes',
    (t) async {
      final p = mechanicsProject();
      final app = await open(t, p);
      expect(find.textContaining('12,81 kg'), findsOneWidget);
      expect(find.textContaining('14 W'), findsOneWidget);
      await tap(t, find.textContaining('16 × 26'));
      await enter(t, l10n.widthMm, '20');
      await save(t);
      expect(find.textContaining('20 × 26'), findsOneWidget);
      await tap(t, find.text(l10n.cancel));
      expect(app.project, same(p));
      await tap(t, find.text('Open'));
      await tap(
        t,
        find.descendant(
          of: find.widgetWithText(
            ListTile,
            '${l10n.mechanicalSlot} · 16 × 26 mm',
          ),
          matching: find.byTooltip(l10n.removeMechanic),
        ),
      );
      await save(t);
      expect(app.activeLayout!.openings.map((h) => h.id), ['pin', 'lug']);
      app.undo();
      expect(app.project.sameContent(p), isTrue);
    },
  );

  testWidgets(
    'removing a bar can explicitly preserve its drilling on the plate',
    (t) async {
      final p = mechanicsProject();
      final app = await open(t, p);
      final remove = find.descendant(
        of: find.widgetWithText(ListTile, '${l10n.mechanicalBar} · Line A'),
        matching: find.byTooltip(l10n.removeMechanic),
      );
      await tap(t, remove);
      await tap(t, find.text(l10n.cancel).last);
      expect(app.project, same(p));
      await tap(t, remove);
      await tap(t, find.text(l10n.keepOpenings));
      await save(t);
      expect(app.activeLayout!.busbars, isEmpty);
      final hole = app.activeLayout!.openings.last;
      expect(hole.ownerId, isNull);
      expect(hole.centerMm, const Vec2(110, 130));
      expect(hole.widthMm, 4);
      expect(hole.clearanceMm, 2);
      app.undo();
      expect(app.project.sameContent(p), isTrue);
    },
  );

  testWidgets('a stale draft cannot change a different view', (t) async {
    final app = await open(t, mechanicsProject());
    await tap(t, find.byTooltip(l10n.removeMechanic).first);
    app.setSheet('detail');
    await save(t);
    expect(find.text(l10n.originalMountingViewIsNoLongerOpen), findsOneWidget);
    expect(app.activeLayout!.openings, hasLength(3));
  });

  testWidgets(
    'changing view and scale preserves every mm with another view locked',
    (t) async {
      final p = mechanicsProject(locked: true);
      final app = await open(t, p, view: true);
      await tap(t, find.byType(DropdownButtonFormField<MountingProjection>));
      await tap(
        t,
        find.text(MountingProjection.rearDrilling.label.render()).last,
      );
      await enter(t, l10n.scale1, '4');
      await tap(t, find.text(l10n.showMountingMeasures));
      await save(t);
      expect(
        app.sheet.mountingView!.projection,
        MountingProjection.rearDrilling,
      );
      expect(app.sheet.mountingView!.showMeasures, isFalse);
      expect(app.sheet.mountingView!.scaleDenominator, 4);
      expect(app.activeLayout, same(p.mountingLayouts.single));
      expect(app.project.pages.last, same(p.pages.last));
      app.undo();
      expect(app.project.sameContent(p), isTrue);
    },
  );

  testWidgets('zero is a known article mass', (t) async {
    final app = await open(t, mechanicsProject(), article: 'copper');
    await enter(t, l10n.massPerUnit('m'), '0');
    await save(t);
    expect(app.project.articleById('copper')!.massKg, 0);
    expect(
      ProjectQueries(app.project).cabinetTotals('panel').massKg,
      closeTo(11.96, 1e-8),
    );
  });

  test(
    'drill sheets exclude hardware from select all, delete and rotation',
    () {
      for (final view in [
        MountingProjection.drilling,
        MountingProjection.rearDrilling,
      ]) {
        final project = cabinetProject();
        final app = EditorController(
          initialProject: project,
          autosaveEnabled: false,
        );
        addTearDown(app.dispose);
        app.selectAll();
        expect(app.selectedPlacements, hasLength(1));
        expect(
          app.configureMounting(
            layout: app.activeLayout,
            width: 280,
            height: 240,
            scale: 1,
            projection: view,
          ),
          isTrue,
        );
        expect(app.selectedIds, isEmpty);
        app.rotateSelection();
        app.selectAll();
        app.deleteSelection();
        app.select({'first'});
        expect(app.selectedIds, isEmpty);
        app.selectedIds = {'first'};
        app.deleteSelection();
        app.rotateSelection();
        expect(app.activeLayout, same(project.mountingLayouts.single));
        expect(app.project.revision, 1);
      }
    },
  );

  testWidgets('detaching a cutout transfers current edits including size', (
    t,
  ) async {
    final p = mechanicsProject();
    final sample = p.copyWith(
      mountingLayouts: [
        p.mountingLayouts.single.copyWith(
          openings: const [
            MountingOpening(
              id: 'cut',
              ownerId: 'first',
              centerMm: Vec2(30, 40),
              widthMm: 8,
              heightMm: 6,
            ),
          ],
        ),
      ],
    );
    final app = await open(t, sample);
    await tap(t, find.textContaining('8 × 6'));
    await enter(t, l10n.holeCentreX, '40');
    await enter(t, l10n.widthMm, '12');
    await tap(t, find.text(l10n.holeDetach));
    await save(t);
    await save(t);
    final h = app.activeLayout!.openings.single;
    expect(h.ownerId, isNull);
    expect(h.centerMm, const Vec2(120, 90));
    expect(h.widthMm, 12);
    expect(h.heightMm, 6);
    app.undo();
    expect(app.project.sameContent(sample), isTrue);
  });

  testWidgets('article mass is declared per metre and cannot be negative', (
    t,
  ) async {
    final p = mechanicsProject();
    final app = await open(t, p, article: 'copper');
    final label = l10n.massPerUnit('m');
    await enter(t, label, '-1');
    await save(t);
    expect(find.text(Msg.invalidMass.render()), findsOneWidget);
    await enter(t, label, '4,5');
    await save(t);
    expect(app.project.articleById('copper')!.massKg, 4.5);
    expect(
      ProjectQueries(app.project).cabinetTotals('panel').massKg,
      closeTo(12.725, 1e-8),
    );
  });

  test('adjacent hole labels avoid other openings and each other', () async {
    await ExportFonts.load();
    final p = mechanicsProject(projection: MountingProjection.drilling);
    final panel = p.mountingLayouts.single.copyWith(
      openings: [
        for (var i = 0; i < 4; i++)
          MountingOpening(
            id: 'close_$i',
            centerMm: Vec2(60 + i * 12.0, 90),
            widthMm: 5,
          ),
      ],
    );
    final sheet = p.pages.last;
    final t = MountingTransform(
      sheet,
      sheet.mountingView!.copyWith(projection: MountingProjection.drilling),
    );
    final guides = CabinetGuides(ProjectResolver(p), panel, t);
    final labels =
        guides.labels.where((l) => l.kind == 'opening-label').toList();
    expect(labels, hasLength(4));
    for (final (i, label) in labels.indexed) {
      for (final circle in guides.circles) {
        expect(
          label.bounds.overlaps(
            Rect.fromCircle(center: circle.center, radius: circle.radius),
          ),
          isFalse,
        );
      }
      expect(
        labels.skip(i + 1).any((b) => b.bounds.overlaps(label.bounds)),
        isFalse,
      );
    }
  });

  test(
    'canvas, SVG and PDF share scaled mechanical features and omit hardware on drill sheets',
    () async {
      await ExportFonts.load();
      final service = ProjectExportService();
      for (final projection in MountingProjection.values) {
        final p = mechanicsProject(
          projection: projection,
        ).copyWith(documentLanguage: 'cs');
        final s = p.pages.first;
        final t = MountingTransform(s, s.mountingView!);
        final guides = CabinetGuides(
          ProjectResolver(p),
          p.mountingLayouts.single,
          t,
        );
        final svg = service.svg(p, sheetId: s.id);
        final first = guides.circles.first;
        expect(first.radius, 5);
        expect(
          first.center,
          Offset(projection.mirrored ? 672.5 : 247.5, 132.5),
        );
        expect(
          guides.lines.where((l) => l.kind == 'opening-cutout'),
          hasLength(4),
        );
        expect(
          guides.labels.singleWhere((l) => l.kind == 'measure-label').text,
          '170 mm',
        );
        expect(svg, contains('data-opening="pin"'));
        expect(svg, contains('data-opening-cutout="slot"'));
        expect(svg, contains('data-measure-line="span"'));
        expect(svg.contains('data-placement="first"'), !projection.holesOnly);
        expect(svg.contains('data-busbar="bar"'), !projection.holesOnly);
        expect(svg.contains('data-din-rail='), !projection.holesOnly);
        expect(guides.annotations.isEmpty, projection.holesOnly);
        if (projection.holesOnly) {
          expect(
            guides.labels.where((l) => l.kind == 'opening-label'),
            hasLength(3),
          );
          expect(svg, contains('Ø4'));
          expect(svg, contains('X 83  Y 203'));
          expect(svg, contains(translations('cs').drillDatum));
        }
        final recorder = PictureRecorder();
        guides.paint(
          Canvas(recorder),
          const Color(0xff000000),
          const Color(0xff888888),
        );
        recorder.endRecording().dispose();
        expect(await service.pdf(p), isNotEmpty);
      }
    },
  );

  test(
    'a cropped rear drilling view draws only its holes, with dimensions disabled',
    () {
      final p = mechanicsProject(projection: MountingProjection.rearDrilling);
      final s = p.pages.first;
      final sheet = s.copyWith(
        mountingView: s.mountingView!.copyWith(
          originMm: const Vec2(160, 0),
          viewport: const RectUnits(x: 40, y: 40, width: 280, height: 400),
          showMeasures: false,
        ),
      );
      final svg = ProjectExportService().svg(
        p.copyWith(pages: [sheet]),
        sheetId: s.id,
      );
      expect(svg, contains('data-opening-cutout="slot"'));
      expect(svg, isNot(contains('data-opening="pin"')));
      expect(svg, isNot(contains('data-measure-')));
    },
  );
}
