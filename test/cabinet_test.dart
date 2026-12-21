// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui' show PictureRecorder;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/cabinet_guides.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/widgets/cabinet_editor.dart';
import 'package:open_ecad/widgets/inventory.dart' show decimal;

import '../packages/ecad_core/test/cabinet_fixture.dart';

Future<EditorController> _show(
  WidgetTester tester,
  EcadProject project, {
  String lang = 'cs',
  bool place = false,
  bool edit = false,
}) async {
  final old = Languages.current;
  Languages.current = lang;
  addTearDown(() => Languages.current = old);
  final app = EditorController(initialProject: project, autosaveEnabled: false);
  addTearDown(app.dispose);
  await tester.binding.setSurfaceSize(const Size(920, 700));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder:
              (context) => TextButton(
                onPressed: () {
                  if (place) {
                    showMountPlacementDialog(
                      context,
                      app,
                      component: project.componentById('two'),
                    );
                  } else if (edit) {
                    showMountPlacementDialog(
                      context,
                      app,
                      placement: app.activeLayout!.placements.first,
                    );
                  } else {
                    showCabinetSetup(context, app);
                  }
                },
                child: const Text('Open'),
              ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('Open'));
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
    _tap(tester, find.widgetWithText(FilledButton, l10n.save).last);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final lang in ['cs', 'en']) {
    testWidgets('a new rail and its stock are one reversible edit ($lang)', (
      tester,
    ) async {
      final project = cabinetProject(rails: [], placements: []);
      final app = await _show(tester, project, lang: lang);
      await _enter(tester, l10n.cabinetAreaName, 'Test panel');
      await _enter(tester, l10n.cabinetDepth, '72');
      await _tap(tester, find.text(l10n.cabinetPart));
      await _tap(tester, find.text(l10n.clearSelection));
      await _tap(tester, find.text(l10n.cabinetRailAdd));
      await _enter(tester, l10n.cabinetRailLabel, 'Row A');
      await _enter(tester, l10n.cabinetRailStartX, '24');
      await _enter(tester, l10n.cabinetRailStartY, '54');
      await _enter(
        tester,
        l10n.cabinetLength,
        lang == 'cs' ? '180,5' : '180.5',
      );
      await _enter(tester, l10n.cabinetWidth, '18');
      await _enter(tester, l10n.cabinetRailStart, '12');
      await _tap(tester, find.text(l10n.cabinetProfile));
      await _enter(tester, l10n.search, 'Profi');
      expect(find.text('box'), findsNothing);
      await _tap(tester, find.text('stock'));
      await _save(tester);
      expect(app.project, same(project));
      expect(find.text('Row A'), findsOneWidget);
      expect(
        find.textContaining(
          l10n.cabinetRoom(decimal(168.5), decimal(180.5), decimal(168.5)),
        ),
        findsOneWidget,
      );
      await _save(tester);
      final layout = app.activeLayout!;
      expect(layout.name, 'Test panel');
      expect(layout.usableDepthMm, 72);
      expect(layout.enclosureComponentId, isNull);
      expect(layout.surfaceComponentId, 'plate');
      expect(layout.rails.single.startMm, const Vec2(24, 54));
      expect(layout.rails.single.materialComponentId, 'stock');
      expect(layout.rails.single.lengthMm, 180.5);
      final beforeUndo = app.project;
      app.undo();
      expect(app.project.sameContent(project), isTrue);
      app.redo();
      expect(app.project.sameContent(beforeUndo), isTrue);
      await _tap(tester, find.text('Open'));
      await _tap(tester, find.text('Row A'));
      expect(find.text('12–${decimal(180.5)}'), findsOneWidget);
      await _tap(tester, find.text(l10n.cancel).last);
      await _tap(tester, find.byTooltip(l10n.cabinetRailRemove));
      await _tap(tester, find.text(l10n.cancel));
      expect(app.project.sameContent(beforeUndo), isTrue);
    });
  }

  testWidgets('a proposal respects the entry and waits for confirmation', (
    tester,
  ) async {
    final project = cabinetProject();
    final app = await _show(tester, project, place: true);
    await _tap(tester, find.text(l10n.cabinetEntryNone));
    await _tap(tester, find.text(l10n.cabinetEntryBottom).last);
    await _enter(tester, l10n.cabinetLoss, '0,5');
    await _enter(tester, l10n.leftLabel, '2');
    await _tap(tester, find.text(l10n.cabinetSensitive));
    await _tap(tester, find.text(l10n.cabinetSuggest));
    expect(
      find
          .text(
            l10n.cabinetProposal(
              'Profile lower',
              decimal(44.0),
              decimal(190.0),
            ),
          )
          .hitTestable(),
      findsOneWidget,
    );
    expect(app.project, same(project));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.place));
    final item = app.selectedPlacements.single;
    expect(item.componentId, 'two');
    expect(item.railId, 'lower');
    expect(item.centerMm, const Vec2(44, 190));
    expect(item.requirements.lossWatts, 0.5);
    expect(item.requirements.heatSensitive, isTrue);
    expect(item.requirements.entry, CableEntry.bottom);
    expect(app.activeLayout!.placements.first.toJson(), benchItem.toJson());
    app.undo();
    expect(app.project.sameContent(project), isTrue);
  });

  testWidgets('detach and change requirements without moving any body', (
    tester,
  ) async {
    final project = cabinetProject();
    final app = await _show(tester, project, edit: true, lang: 'en');
    await _tap(
      tester,
      find.text(l10n.cabinetRailChoice('Profile upper', '240')),
    );
    await _tap(tester, find.text(l10n.cabinetFree).last);
    await _enter(tester, l10n.cabinetFront, '8.5');
    await _save(tester);
    final item = app.activeLayout!.placements.single;
    expect(item.id, benchItem.id);
    expect(item.centerMm, benchItem.centerMm);
    expect(item.railId, isNull);
    expect(item.requirements.frontMm, 8.5);
    expect(item.requirements.entry, CableEntry.top);
    expect(item.requirements.lossWatts, 12);
  });

  testWidgets('snap uses the closest valid point on the requested axis', (
    tester,
  ) async {
    final project = cabinetProject();
    final app = await _show(tester, project, place: true);
    await _enter(tester, l10n.centreXMm, '89');
    await _enter(tester, l10n.centreYMm, '150');
    await _tap(tester, find.text(l10n.cabinetFree));
    await _tap(
      tester,
      find.text(l10n.cabinetRailChoice('Profile upper', '240')).last,
    );
    await _tap(tester, find.text(l10n.cabinetNearest));
    expect(app.project, same(project));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.place));
    final item = app.selectedPlacements.single;
    expect(item.centerMm, const Vec2(104, 50));
    expect(item.railId, 'upper');
    expect(app.activeLayout!.placements.first.toJson(), benchItem.toJson());
  });

  testWidgets('insufficient room leaves the draft and inventory intact', (
    tester,
  ) async {
    final project = cabinetProject(
      rails: [benchRail(length: 40)],
      placements: [],
    );
    final app = await _show(tester, project, place: true);
    await _tap(tester, find.text(l10n.cabinetSuggest));
    expect(
      find.text(Msg.railSpaceInsufficient.render()).hitTestable(),
      findsOneWidget,
    );
    expect(app.project, same(project));
    await _tap(tester, find.text(l10n.cancel));
    expect(app.project, same(project));
  });

  testWidgets(
    'an occupied rail cannot be removed and a stale draft cannot save',
    (tester) async {
      final project = cabinetProject();
      final app = await _show(tester, project);
      await _tap(tester, find.byTooltip(l10n.cabinetRailRemove).first);
      expect(find.text(Msg.railNotOnSurface.render()), findsOneWidget);
      expect(app.project, same(project));
      expect(
        app.saveComponent(
          project.componentById('one')!.copyWith(description: 'Changed'),
        ),
        isTrue,
      );
      final updated = app.project;
      await _save(tester);
      expect(
        find.text(l10n.originalMountingViewIsNoLongerOpen),
        findsOneWidget,
      );
      expect(app.project, same(updated));
      await _tap(tester, find.text(l10n.cancel));
    },
  );

  test(
    'the canvas, SVG and PDF use the same positions and clipped views',
    () async {
      final project = cabinetProject(
        placements: [
          benchItem,
          looseItem.copyWith(
            centerMm: const Vec2(120, 190),
            railId: 'lower',
            requirements: const MountingRequirements(entry: CableEntry.bottom),
          ),
        ],
      );
      final resolver = ProjectResolver(project);
      final exporter = ProjectExportService();
      final snapshot = project.toJson();
      for (final sheet in project.pages) {
        final transform = MountingTransform(sheet, sheet.mountingView!);
        final guides = CabinetGuides(
          resolver,
          project.mountingLayouts.single,
          transform,
        );
        final start = guides.lines.firstWhere((l) => l.kind == 'din-rail').a;
        final point = transform.toSheet(const Vec2(20, 41));
        expect(start, Offset(point.x, point.y));
        final recorder = PictureRecorder();
        guides.paint(Canvas(recorder), Colors.black, Colors.grey);
        recorder.endRecording().dispose();
        final svg = exporter.svg(project, sheetId: sheet.id);
        for (final (kind, id) in [
          ('din-rail', 'upper'),
          ('rail-reserve', 'lower'),
          ('entry-top', 'first'),
          ('entry-bottom', 'second'),
          ('clearance', 'first'),
          ('usable-area', 'panel'),
          ('rail-label', 'upper'),
        ]) {
          expect(svg, contains('data-$kind="$id"'));
        }
        expect(svg, contains('stroke-dasharray="4 3"'));
      }
      expect(await exporter.pdf(project), isNotEmpty);
      expect(project.toJson(), snapshot);
    },
  );
}
