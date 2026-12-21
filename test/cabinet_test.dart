// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui' show PictureRecorder;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/cabinet_guides.dart';
import 'package:open_ecad/services/export_fonts.dart';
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
    testWidgets('set reserve, hinge and loop together ($lang)', (t) async {
      final original = cabinetProject();
      final app = await _show(t, original, lang: lang);
      await _tap(t, find.text(Msg.cabinetWiring.render()));
      await _enter(t, l10n.wireReserve, '35');
      await _tap(t, find.text(l10n.fixedPanel));
      await _tap(t, find.text(l10n.rightDoor).last);
      await _enter(t, l10n.wireLoop, '250');
      await _save(t);
      final settings = app.activeLayout!.wiring;
      expect(settings.hinge, DoorHinge.right);
      expect(settings.reserveMm, 35);
      expect(settings.loopMm, 250);
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    });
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

  testWidgets(
    'an axial shift moves the mounted component and reports excess separately',
    (tester) async {
      final original = cabinetProject(stockMm: 500);
      final app = await _show(tester, original);
      expect(
        find.textContaining(Msg.railStockExcess(480, 500).render()),
        findsWidgets,
      );
      await _tap(tester, find.text('Profile upper'));
      await _enter(tester, l10n.cabinetRailStartX, '25');
      await _save(tester);
      await _save(tester);
      expect(app.activeLayout!.placements.single.centerMm, const Vec2(85, 50));
      app.undo();
      expect(app.project.sameContent(original), isTrue);
    },
  );

  testWidgets('only a computed result is a proposal and edits invalidate it', (
    tester,
  ) async {
    await _show(tester, cabinetProject(), place: true);
    final name = l10n.cabinetRailChoice('Profile lower', '240');
    await _tap(tester, find.text(l10n.cabinetFree));
    await _tap(tester, find.text(name).last);
    expect(
      find.text(l10n.cabinetProposal('Profile lower', '50', '50')),
      findsNothing,
    );
    final proposed = find.text(
      l10n.cabinetProposal('Profile lower', decimal(42.0), decimal(190.0)),
    );
    await _tap(tester, find.text(l10n.cabinetSuggest));
    expect(proposed, findsOneWidget);
    await _enter(tester, l10n.cabinetFront, '2');
    expect(proposed, findsNothing);
    await _tap(tester, find.text(l10n.cabinetSuggest));
    expect(proposed, findsOneWidget);
    await _enter(tester, l10n.centreXMm, '56');
    expect(proposed, findsNothing);
    expect(
      find.text(l10n.cabinetProposal('Profile lower', '56', decimal(190.0))),
      findsNothing,
    );
    await _tap(tester, find.text(l10n.cabinetSuggest));
    await _tap(tester, find.text(name));
    await _tap(tester, find.text(l10n.cabinetFree).last);
    expect(proposed, findsNothing);
  });

  testWidgets('the rail picker keeps keyboard focus and the selected value', (
    tester,
  ) async {
    await _show(tester, cabinetProject(), place: true, lang: 'en');
    final picker = find.byKey(const ValueKey('cabinet-rail-choice'));
    bool insidePicker() =>
        find
            .ancestor(
              of: find.byElementPredicate(
                (e) => e == FocusManager.instance.primaryFocus?.context,
              ),
              matching: picker,
            )
            .evaluate()
            .isNotEmpty;
    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await tester.ensureVisible(picker);
    await tester.pumpAndSettle();
    for (var i = 0; i < 12 && !insidePicker(); i++) {
      await press(LogicalKeyboardKey.tab);
    }
    expect(insidePicker(), isTrue);
    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.enter);
    expect(insidePicker(), isTrue);
    expect(tester.state<FormFieldState<String>>(picker).value, 'upper');
    await press(LogicalKeyboardKey.tab);
    expect(insidePicker(), isFalse);
  });

  testWidgets('a cabled terminal starts with an unresolved direction', (
    tester,
  ) async {
    final project = wiredTerminalProject();
    final app = await _show(tester, project, edit: true);
    expect(find.text(l10n.cabinetEntryUnknown), findsOneWidget);
    expect(find.text(l10n.cabinetEntryNone), findsNothing);
    await _tap(tester, find.text(l10n.cabinetEntryUnknown));
    await _tap(tester, find.text(l10n.cabinetEntryTop).last);
    await _save(tester);
    expect(
      app.activeLayout!.placements.single.requirements.entry,
      CableEntry.top,
    );
    expect(
      validateProject(app.project).map((d) => d.code),
      isNot(contains('unknown_cable_entry')),
    );
  });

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
    expect(
      tester
          .state<FormFieldState<String>>(
            find.byKey(const ValueKey('cabinet-rail-choice')),
          )
          .value,
      'lower',
    );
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
    'cancelling removal keeps the rail and a stale draft cannot save',
    (tester) async {
      final project = cabinetProject();
      final app = await _show(tester, project);
      await _tap(tester, find.byTooltip(l10n.cabinetRailRemove).first);
      expect(
        find.text(l10n.cabinetConfirmDetach('Profile upper', '1')),
        findsOneWidget,
      );
      await _tap(tester, find.text(l10n.cancel).last);
      expect(find.text('Profile upper'), findsOneWidget);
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

  testWidgets(
    'removing a shifted rail preserves every draft centre in one edit',
    (tester) async {
      final p = cabinetProject();
      final project = p.copyWith(
        mountingLayouts: [
          p.mountingLayouts.single.copyWith(
            openings: const [
              MountingOpening(
                id: 'bolt',
                ownerId: 'upper',
                centerMm: Vec2(120, 0),
                widthMm: 4,
              ),
              MountingOpening(
                id: 'pin',
                ownerId: 'first',
                centerMm: Vec2(3, -13),
                widthMm: 4,
              ),
            ],
          ),
        ],
      );
      final app = await _show(tester, project);
      await _tap(tester, find.text('Profile upper'));
      await _enter(tester, l10n.cabinetRailStartY, '77');
      await _save(tester);
      await _tap(tester, find.byTooltip(l10n.cabinetRailRemove).first);
      await _tap(tester, find.text(l10n.cabinetDetach));
      await _tap(tester, find.text(l10n.keepOpenings));
      expect(app.project, same(project));
      await _save(tester);
      final layout = app.activeLayout!;
      expect(layout.placements.single.centerMm, const Vec2(80, 77));
      expect(layout.placements.single.railId, isNull);
      expect(MountingGeometry(layout).holes.map((h) => h.centerMm), const [
        Vec2(140, 77),
        Vec2(83, 64),
      ]);
      final saved = app.project;
      app.undo();
      expect(app.project.sameContent(project), isTrue);
      app.redo();
      expect(app.project.sameContent(saved), isTrue);
    },
  );

  for (final occupied in [false, true]) {
    testWidgets(
      'rail removal stages the opening decision and has one undo, occupied $occupied',
      (tester) async {
        final p = cabinetProject();
        final rail = occupied ? 'upper' : 'lower';
        final project = p.copyWith(
          mountingLayouts: [
            p.mountingLayouts.single.copyWith(
              openings: [
                MountingOpening(
                  id: 'bolt',
                  ownerId: rail,
                  centerMm: const Vec2(120, 0),
                  widthMm: 4,
                ),
              ],
            ),
          ],
        );
        final app = await _show(tester, project);
        for (final keep in [null, false, true]) {
          final buttons = find.byTooltip(l10n.cabinetRailRemove);
          await _tap(tester, occupied ? buttons.first : buttons.last);
          if (occupied) await _tap(tester, find.text(l10n.cabinetDetach));
          await _tap(
            tester,
            find
                .text(
                  keep == null
                      ? l10n.cancel
                      : keep
                      ? l10n.keepOpenings
                      : l10n.removeOpenings,
                )
                .last,
          );
          expect(app.project.sameContent(project), isTrue);
          if (keep == null) continue;
          await _save(tester);
          final layout = app.activeLayout!;
          expect(layout.rails, hasLength(1));
          if (occupied) expect(layout.placements.single.railId, isNull);
          if (keep) {
            expect(layout.openings.single.ownerId, isNull);
            expect(
              layout.openings.single.centerMm,
              Vec2(140, occupied ? 50 : 190),
            );
          } else {
            expect(layout.openings, isEmpty);
          }
          app.undo();
          expect(app.project.sameContent(project), isTrue);
          if (!keep) await _tap(tester, find.text('Open'));
        }
      },
    );
  }

  testWidgets('confirmed removal detaches in place only on outer save', (
    tester,
  ) async {
    final project = cabinetProject();
    final app = await _show(tester, project, lang: 'en');
    for (final accept in [false, true]) {
      await _tap(tester, find.byTooltip(l10n.cabinetRailRemove).first);
      await _tap(tester, find.text(l10n.cabinetDetach));
      expect(find.text('Profile upper'), findsNothing);
      expect(app.project, same(project));
      if (!accept) {
        await _tap(tester, find.text(l10n.cancel));
        expect(app.project, same(project));
        await _tap(tester, find.text('Open'));
      } else {
        await _save(tester);
      }
    }
    expect(app.activeLayout!.rails.single.id, 'lower');
    expect(
      app.activeLayout!.placements.single.toJson(),
      benchItem.copyWith(railId: null).toJson(),
    );
    app.undo();
    expect(app.project.sameContent(project), isTrue);
  });

  testWidgets('editing a rail origin, floor and restricted area is atomic', (
    tester,
  ) async {
    final project = cabinetProject();
    final app = await _show(tester, project);
    await _enter(tester, l10n.cabinetFloor, '800');
    await _tap(tester, find.text('Profile upper'));
    expect(find.text(l10n.cabinetMoveHint), findsOneWidget);
    await _enter(tester, l10n.cabinetRailStartY, '80');
    await _enter(tester, l10n.cabinetRailStartX, '24');
    await _enter(tester, l10n.cabinetRailType, 'Alpha');
    await _save(tester);
    await _tap(tester, find.text(l10n.cabinetZoneAdd));
    await _enter(tester, l10n.cabinetZoneX, '44');
    await _enter(tester, l10n.cabinetZoneY, '110');
    await _enter(tester, l10n.cabinetZoneWidth, '50');
    await _enter(tester, l10n.cabinetZoneHeight, '20');
    await _save(tester);
    expect(app.project, same(project));
    await _save(tester);
    final layout = app.activeLayout!;
    expect(layout.rails.first.startMm, const Vec2(24, 80));
    expect(layout.rails.first.profileType, 'Alpha');
    expect(layout.placements.single.centerMm, const Vec2(84, 80));
    expect(layout.heightAboveFloor(layout.placements.single.centerMm), 960);
    expect(layout.keepoutsMm.single.topLeft, const Vec2(44, 110));
    app.undo();
    expect(app.project.sameContent(project), isTrue);
  });

  testWidgets('a suggested position honours height and profile type', (
    tester,
  ) async {
    final initial = cabinetProject(
      rails: [
        benchRail(profileType: 'Alpha'),
        benchRail(id: 'lower', y: 190, profileType: 'Beta'),
      ],
    );
    final project = initial.copyWith(
      mountingLayouts: [
        initial.mountingLayouts.single.copyWith(floorOffsetMm: 800),
      ],
    );
    final app = await _show(tester, project, place: true, lang: 'en');
    await _enter(tester, l10n.cabinetRequiredType, 'Beta');
    await _enter(tester, l10n.cabinetMinHeight, '840');
    await _enter(tester, l10n.cabinetMaxHeight, '860');
    await _tap(tester, find.text(l10n.cabinetSuggest));
    expect(find.text(l10n.cabinetHeight('850')), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, l10n.place));
    final item = app.selectedPlacements.single;
    expect(item.railId, 'lower');
    expect(item.requirements.railType, 'Beta');
    expect(item.requirements.minHeightMm, 840);
    expect(item.requirements.maxHeightMm, 860);
  });

  testWidgets('the support chooser excludes devices on a different surface', (
    tester,
  ) async {
    final p = cabinetProject(placements: []);
    final other = MountingLayout(
      id: 'door',
      name: 'Door',
      widthMm: 200,
      heightMm: 200,
      enclosureComponentId: 'box',
      placements: [benchItem.copyWith(railId: null)],
    );
    final app = await _show(
      tester,
      p.copyWith(mountingLayouts: [...p.mountingLayouts, other]),
    );
    for (final title in [l10n.cabinetPart, l10n.cabinetPlate]) {
      await _tap(tester, find.text(title));
      await _enter(tester, l10n.search, 'ONE');
      expect(find.text('one'), findsNothing);
      await _enter(tester, l10n.search, 'BOX');
      expect(find.text('box'), findsOneWidget);
      await _tap(tester, find.text(l10n.cancel).last);
    }
    await _tap(tester, find.text(l10n.cancel));
    expect(app.project.revision, 0);
  });

  test(
    'a narrow right crop keeps the shaft and both wings of a flush entry',
    () async {
      final initial = cabinetProject(
        rails: [],
        placements: [
          benchItem.copyWith(
            railId: null,
            centerMm: const Vec2(210, 18),
            requirements: const MountingRequirements(entry: CableEntry.top),
          ),
        ],
      );
      final sheet = initial.pages.first.copyWith(
        mountingView: initial.pages.first.mountingView!.copyWith(
          originMm: const Vec2(210, 0),
          viewport: const RectUnits(x: 40, y: 40, width: 175, height: 600),
        ),
      );
      final p = initial.copyWith(
        pages: [sheet],
        components: [
          for (final c in initial.components)
            if (c.id == 'one')
              c.copyWith(
                mountingSizeOverrideMm: const DimensionsMm(
                  width: 140,
                  height: 36,
                  depth: 10,
                ),
              )
            else
              c,
        ],
        mountingLayouts: [
          initial.mountingLayouts.single.copyWith(
            marginsMm: const MountingMargins(),
          ),
        ],
      );
      requireValidProject(p);
      final guides = CabinetGuides(
        ProjectResolver(p),
        p.mountingLayouts.single,
        MountingTransform(sheet, sheet.mountingView!),
      );
      final arrow = guides.lines.where((line) => line.kind == 'entry-top');
      expect(arrow, hasLength(3));
      for (final line in arrow) {
        expect(line.a.dx, inInclusiveRange(40, 215));
        expect(line.b.dx, inInclusiveRange(40, 215));
      }
      final export = ProjectExportService();
      expect(
        'data-entry-top="first"'.allMatches(export.svg(p, sheetId: sheet.id)),
        hasLength(3),
      );
      expect(await export.pdf(p), isNotEmpty);
    },
  );

  test(
    'pending directions have distinct callouts for adjoining devices at half scale',
    () async {
      await ExportFonts.load();
      const pending = MountingRequirements(entry: CableEntry.unknown);
      final p = cabinetProject(
        placements: [
          benchItem.copyWith(requirements: pending),
          looseItem.copyWith(
            railId: 'upper',
            centerMm: const Vec2(100, 50),
            requirements: pending,
          ),
        ],
      );
      final sheet = p.pages.last;
      for (final language in ['cs', 'en']) {
        final document = p.copyWith(documentLanguage: language);
        final guides = CabinetGuides(
          ProjectResolver(document),
          p.mountingLayouts.single,
          MountingTransform(sheet, sheet.mountingView!),
        );
        final labels =
            guides.labels.where((l) => l.kind == 'entry-label').toList();
        expect(labels, hasLength(2));
        expect(labels.first.bounds.overlaps(labels.last.bounds), isFalse);
        for (final label in labels) {
          final top = MountingTransform(
            sheet,
            sheet.mountingView!,
          ).toSheet(const Vec2(20, 41));
          final profile = Rect.fromLTWH(top.x, top.y, 300, 22.5);
          expect(label.bounds.overlaps(profile), isFalse);
          expect(
            guides.annotations.any((a) => a.bounds.overlaps(label.bounds)),
            isFalse,
          );
          expect(
            guides.lines.where(
              (l) => l.kind == 'entry-leader' && l.id == label.id,
            ),
            hasLength(1),
          );
        }
        final export = ProjectExportService();
        final svg = export.svg(document, sheetId: sheet.id);
        expect('data-entry-leader='.allMatches(svg), hasLength(2));
        expect(await export.pdf(document), isNotEmpty);
      }
    },
  );

  test('changing a cable endpoint cannot add a mark to a locked drawing', () {
    final base = wiredTerminalProject(external: false);
    final p = base.copyWith(pages: [base.pages.first.copyWith(locked: true)]);
    final app = ProjectEngine(p);
    final export = ProjectExportService();
    final before = export.svg(p, sheetId: 'front');
    expect(before, isNot(contains('data-entry-unknown')));
    expect(
      () => app.execute([
        UpdateComponent(wiredTerminalProject().componentById('cable')!),
      ]),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
      ),
    );
    expect(export.svg(app.project, sheetId: 'front'), before);
  });

  test(
    'entries stay visible at both flush edges and pending directions use the document language',
    () async {
      final initial = cabinetProject(
        rails: [],
        placements: [
          benchItem.copyWith(railId: null, centerMm: const Vec2(80, 18)),
          looseItem.copyWith(
            centerMm: const Vec2(140, 222),
            requirements: const MountingRequirements(entry: CableEntry.bottom),
          ),
          const MountingPlacement(
            id: 'pending',
            componentId: 'three',
            centerMm: Vec2(80, 100),
            requirements: MountingRequirements(entry: CableEntry.unknown),
          ),
        ],
      );
      final project = initial.copyWith(
        documentLanguage: 'cs',
        mountingLayouts: [
          initial.mountingLayouts.single.copyWith(
            marginsMm: const MountingMargins(),
          ),
        ],
      );
      requireValidProject(project);
      final sheet = project.pages.first;
      final transform = MountingTransform(sheet, sheet.mountingView!);
      final guides = CabinetGuides(
        ProjectResolver(project),
        project.mountingLayouts.single,
        transform,
      );
      for (final (kind, id, x, y) in [
        ('entry-top', 'first', 80.0, 0.0),
        ('entry-bottom', 'second', 140.0, 240.0),
      ]) {
        final lines = guides.lines.where((l) => l.kind == kind);
        expect(lines, hasLength(3));
        final line = lines.first;
        final edge = transform.toSheet(Vec2(x, y));
        expect(line.id, id);
        expect((line.a.dy - edge.y).abs(), inInclusiveRange(1, 4));
        expect(line.a.dx, closeTo(edge.x, .01));
        expect(line.b.dy > line.a.dy, kind == 'entry-top');
        expect((line.b - line.a).distance, greaterThanOrEqualTo(9));
      }
      expect(
        guides.lines.where((l) => l.kind == 'entry-unknown'),
        hasLength(4),
      );
      expect(guides.labels.single.text, Msg.mountEntryPending.render('cs'));
      final export = ProjectExportService();
      for (final lang in ['cs', 'en']) {
        final p = project.copyWith(documentLanguage: lang);
        final svg = export.svg(p, sheetId: sheet.id);
        expect(svg, contains('data-entry-top="first"'));
        expect(svg, contains('data-entry-bottom="second"'));
        expect(svg, contains('data-entry-unknown="pending"'));
        expect(svg, contains(Msg.mountEntryPending.render(lang)));
        expect(await export.pdf(p), isNotEmpty);
      }
      final terminal = wiredTerminalProject();
      expect(
        export.svg(terminal, sheetId: 'front'),
        contains('data-entry-unknown="first"'),
      );
    },
  );

  test(
    'long dashed margins preserve their phase across a cropped viewport',
    () {
      final sample = cabinetProject(rails: [], placements: []);
      final layout = sample.mountingLayouts.single.copyWith(widthMm: 6000);
      final sheet = sample.pages.first;
      final view = sheet.mountingView!.copyWith(originMm: const Vec2(2800, 0));
      final project = sample.copyWith(
        mountingLayouts: [layout],
        pages: [sheet.copyWith(mountingView: view)],
      );
      final guides = CabinetGuides(
        ProjectResolver(project),
        layout,
        MountingTransform(sheet, view),
      );
      final line = guides.lines.firstWhere((l) => l.kind == 'usable-area');
      expect((line.b - line.a).distance, greaterThan(10000));
      final strokes = guides.dashes(line).toList();
      expect(strokes.length, inInclusiveRange(119, 121));
      for (final (a, b) in strokes) {
        expect(a.dx, greaterThanOrEqualTo(view.viewport.x));
        expect(b.dx, lessThanOrEqualTo(view.viewport.x + view.viewport.width));
        expect(b.dx - a.dx, lessThanOrEqualTo(4));
        if (a.dx > view.viewport.x) expect((a.dx - line.a.dx) % 7, 0);
      }
      expect(
        ProjectExportService().svg(project, sheetId: sheet.id),
        contains('stroke-dasharray="4 3"'),
      );
    },
  );

  test('a crop skips hidden rows and dragging reuses unaffected labels', () {
    final sample = cabinetProject(
      rails: [
        benchRail(),
        benchRail(id: 'lower', y: 190),
        benchRail(id: 'hidden', y: 510),
      ],
      placements: [
        benchItem,
        looseItem.copyWith(centerMm: const Vec2(80, 510), railId: 'hidden'),
      ],
    );
    final layout = sample.mountingLayouts.single.copyWith(heightMm: 600);
    final project = sample.copyWith(mountingLayouts: [layout]);
    final sheet = project.pages.first;
    final guides = CabinetGuides(
      ProjectResolver(project),
      layout,
      MountingTransform(sheet, sheet.mountingView!),
    );
    expect(guides.visible.map((p) => p.id), ['first']);
    expect(guides.lines.where((l) => l.id == 'hidden'), isEmpty);
    final svg = ProjectExportService().svg(project, sheetId: sheet.id);
    expect(svg, isNot(contains('data-din-rail="hidden"')));
    expect(svg, isNot(contains('data-placement="second"')));
    GuideLabel label(CabinetGuides g, String id) =>
        g.labels.singleWhere((l) => l.id == id);
    final moved = guides.forDrag(
      layout.copyWith(
        placements: [
          benchItem.copyWith(centerMm: const Vec2(104, 50)),
          layout.placements.last,
        ],
      ),
    );
    expect(label(moved, 'upper').origin, isNot(label(guides, 'upper').origin));
    expect(label(moved, 'lower'), same(label(guides, 'lower')));
    final detached = guides.forDrag(
      layout.copyWith(
        placements: [
          benchItem.copyWith(centerMm: const Vec2(100, 190), railId: null),
          layout.placements.last,
        ],
      ),
    );
    for (final id in ['upper', 'lower']) {
      expect(label(detached, id), isNot(same(label(guides, id))));
    }
  });

  test(
    'the canvas, SVG and PDF use the same positions and clipped views',
    () async {
      final initial = cabinetProject(
        placements: [
          benchItem,
          looseItem.copyWith(
            centerMm: const Vec2(120, 190),
            railId: 'lower',
            requirements: const MountingRequirements(entry: CableEntry.bottom),
          ),
        ],
      );
      final project = initial.copyWith(
        mountingLayouts: [
          initial.mountingLayouts.single.copyWith(
            keepoutsMm: const [RectUnits(x: 50, y: 105, width: 20, height: 30)],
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
          ('mounting-zone', 'panel'),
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
