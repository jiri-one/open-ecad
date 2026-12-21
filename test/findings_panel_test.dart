// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show CheckedState, SemanticsAction, Tristate;

import 'package:flutter/services.dart';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/live_findings.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/findings_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

@pragma('vm:isolate-unsendable')
class _LocalPath extends DrawingElement {
  _LocalPath(int index)
    : super(
        id: 'path_$index',
        kind: DrawingKind.path,
        position: Vec2.zero,
        width: 10,
        height: 10,
        path: [
          PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
          PathSegment(verb: PathVerb.lineTo, points: [const Vec2(10, 10)]),
        ],
      );
}

const _article = Article(id: 'part', name: 'Q', unit: QuantityUnit.piece);
const _delay = Duration(milliseconds: 150);

Finder _key(String value) => find.byKey(ValueKey(value));
Finder _inPanel(Finder finder) =>
    find.descendant(of: find.byType(FindingsPanel), matching: finder);

Future<EditorController> _mount(
  WidgetTester tester,
  EcadProject project,
) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = EditorController(initialProject: project, autosaveEnabled: false);
  addTearDown(app.dispose);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await tester.pump(_delay);
  await tester.pumpAndSettle();
  return app;
}

EcadProject _empty() => EcadProject(
  id: 'empty',
  name: 'Test',
  pages: [Sheet(id: 'first', name: 'A', number: '1')],
);

Future<void> _openRow(WidgetTester tester, int index) async {
  final row = _key('finding-$index');
  final scrollable = find.descendant(
    of: _key('diagnostics-list'),
    matching: find.byType(Scrollable),
  );
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pump();
  await tester.scrollUntilVisible(row, 60, scrollable: scrollable);
  await tester.pumpAndSettle();
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  for (final language in ['cs', 'en']) {
    testWidgets('live counts, new, fixed, undo and redo in $language', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final app = await _mount(tester, _empty());
      final status = _key('findings-status');
      expect(find.byType(FindingsPanel), findsNothing);
      expect(
        find.descendant(of: status, matching: find.text('0')),
        findsNWidgets(2),
      );
      expect(app.saveArticle(_article), isTrue);
      await tester.pump(_delay);
      expect(
        find.descendant(of: status, matching: find.text('1')),
        findsOneWidget,
      );
      await tester.tap(status);
      await tester.pumpAndSettle();

      void check({required bool added}) {
        final count = added ? 1 : 0;
        expect(_inPanel(find.text('${l10n.findingErrors} 0')), findsOneWidget);
        expect(
          _inPanel(find.text('${l10n.findingWarnings} $count')),
          findsOneWidget,
        );
        expect(_inPanel(find.text('${l10n.findingInfo} 0')), findsOneWidget);
        expect(
          _inPanel(find.text(language == 'cs' ? 'Nové' : 'New')),
          added ? findsOneWidget : findsNothing,
        );
        expect(find.text(l10n.resolvedFindings(1 - count)), findsOneWidget);
        expect(find.text(l10n.onlyCurrentSheet), findsOneWidget);
        expect(app.findings.current!.findings.revision, app.project.revision);
      }

      check(added: true);
      expect(
        _inPanel(
          find.textContaining(
            Msg.articleLacksManufacturerAndPartNumber('Q').render(),
          ),
        ),
        findsOneWidget,
      );
      expect(
        app.saveArticle(
          _article.copyWith(manufacturer: 'Test', partNumber: '1'),
        ),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text(l10n.checkingProject), findsOneWidget);
      expect(_key('finding-0'), findsNothing);
      await tester.pump(_delay);
      check(added: false);
      app.undo();
      await tester.pump(_delay);
      check(added: true);
      app.redo();
      await tester.pump(_delay);
      check(added: false);
      app.undo();
      final validation = app.validate();
      // Validation can yield to a zero-duration timer under load.
      await tester.pump(Duration.zero);
      await validation;
      check(added: true);
      final result = app.findings.current;
      app.select({});
      await tester.pump(_delay);
      expect(app.findings.current, same(result));
    });
  }

  test('large drawings keep vector data on the original isolate', () async {
    final project = _empty();
    final large = project.copyWith(
      pages: [
        project.pages.single.copyWith(
          graphics: List.generate(120, _LocalPath.new),
        ),
      ],
    );
    final state = LiveFindings(large);
    addTearDown(state.dispose);
    await state.refresh();
    state.update(large.copyWith(name: 'Changed', revision: 1));
    await state.refresh();
    expect(state.current!.items, isEmpty);
    expect(state.current!.resolved, 0);
  });

  test(
    'live checks yield between groups of terminals after a dense sheet edit',
    () async {
      await ExportFonts.load();
      final items = [
        for (var i = 0; i < 1001; i++)
          createTerminalComponent(
            componentId: 'component-$i',
            deviceId: 'terminal-$i',
            stripId: 'strip-${i ~/ 100}',
            number: '${i + 1}',
            position: Vec2(25 + 26.0 * (i % 40), 23 + 29.0 * (i ~/ 40)),
          ),
      ];
      final sheet = Sheet(
        id: 'sheet',
        name: 'Dense',
        number: '1',
        paperSizeMm: SizeMm.a4Landscape,
        frame: const FrameChoice.none(),
        devices: [for (final item in items) item.device],
      );
      final source = EcadProject(
        id: 'dense',
        name: 'Dense',
        components: [for (final item in items) item.component],
        terminalStrips: [
          for (var i = 0; i <= 10; i++)
            TerminalStrip(
              id: 'strip-$i',
              reference: ComponentReference(localDesignation: 'X${i + 1}'),
            ),
        ],
        pages: [sheet],
      );
      final running =
          SchematicLayout.prepare(ProjectResolver(source), sheet).iterator;
      expect(running.moveNext(), isTrue);
      expect(running.current, isNull);
      final editor = SchematicLayout(ProjectResolver(source), sheet);
      expect(running.moveNext(), isTrue);
      expect(running.current, same(editor));
      expect(running.moveNext(), isFalse);
      expect(editor.terminals, hasLength(1001));
      expect(
        SchematicLayout.prepare(ProjectResolver(source), sheet).single,
        same(editor),
      );
      final state = LiveFindings(source);
      addTearDown(state.dispose);
      await state.refresh();
      final moved = sheet.copyWith(
        devices: [
          sheet.devices.first.copyWith(position: const Vec2(27, 23)),
          ...sheet.devices.skip(1),
        ],
      );
      final project = source.copyWith(pages: [moved], revision: 1);
      state.update(project);
      final intervals = <int>[];
      final clock = Stopwatch()..start();
      var last = 0;
      void sample() {
        final now = clock.elapsedMicroseconds;
        intervals.add(now - last);
        last = now;
      }

      final timer = Timer.periodic(
        const Duration(milliseconds: 4),
        (_) => sample(),
      );
      try {
        await state.refresh();
        sample();
      } finally {
        timer.cancel();
      }
      expect(state.current!.findings.revision, 1);
      expect(intervals.length, greaterThan(2));
      intervals.sort();
      debugPrint(
        '1001 terminals, 4 ms timer, ${intervals.length} samples, '
        'median ${intervals[intervals.length ~/ 2]} µs, max ${intervals.last} µs',
      );
      expect(intervals.last, lessThan(100000));
      final completed =
          SchematicLayout.prepare(ProjectResolver(project), moved).single!;
      expect(completed, isNot(same(editor)));
      expect(completed.terminals, hasLength(1001));
      expect(SchematicLayout(ProjectResolver(project), moved), same(completed));
    },
  );

  test('large checks leave the event queue responsive', () async {
    final project = _empty().copyWith(
      articles: [for (var i = 0; i < 3200; i++) _article.copyWith(id: 'a$i')],
    );
    final state = LiveFindings(project);
    addTearDown(state.dispose);
    var ticks = 0;
    final events = Timer.periodic(Duration.zero, (_) => ticks++);
    addTearDown(events.cancel);
    await state.refresh();
    expect(state.current!.warnings, project.articles.length);
    expect(ticks, greaterThanOrEqualTo(2));
  });

  testWidgets('a queued check waits until the next drag ends', (tester) async {
    final app = await _mount(tester, DemoProject.create());
    app.moveDevices({app.sheet.devices.single.id: const Vec2(650, 400)});
    await tester.pump();
    final point = app.sheet.devices.single.position;
    final start =
        tester.getTopLeft(find.byType(SchematicCanvas)) +
        app.viewport.worldToLocal(point)!;
    final drag = await tester.startGesture(start);
    await drag.moveBy(const Offset(50, 0));
    final before = app.project;
    await tester.pump(_delay);
    expect(app.viewport.hasActiveGesture, isTrue);
    expect(app.findings.current, isNull);
    await drag.cancel();
    await tester.pump(_delay);
    expect(app.project, same(before));
    expect(app.findings.current!.findings.revision, before.revision);
  });

  testWidgets(
    'a finding reopens its closed sheet before revealing the device',
    (tester) async {
      final app = await _mount(tester, DemoProject.create());
      final workspace =
          tester
              .widget<EditorWorkspace>(find.byType(EditorWorkspace))
              .workspace!;
      app.showDiagnostics();
      await tester.pumpAndSettle();
      workspace.closeTab(workspace.activeTab!);
      await tester.pumpAndSettle();
      expect(find.byType(SchematicCanvas), findsNothing);
      final index = app.diagnostics.indexWhere(
        (f) => f.sheetId == app.activeSheetId && f.deviceId != null,
      );
      await _openRow(tester, index);
      expect(workspace.activeTab?.sheetId, app.activeSheetId);
      expect(find.byType(SchematicCanvas), findsOneWidget);
      expect(app.selectedIds, {app.diagnostics[index].deviceId!});
      expect(app.viewport.deviceFocus, app.sheet.devices.single.position);
    },
  );

  testWidgets('a sheet warning opens its tab without an object ID', (
    tester,
  ) async {
    final project = _empty();
    final app = await _mount(
      tester,
      project.copyWith(
        mountingLayouts: [
          MountingLayout(
            id: 'layout',
            name: 'Panel',
            widthMm: 300,
            heightMm: 200,
          ),
        ],
        pages: [
          ...project.pages,
          Sheet(
            id: 'mounting',
            name: 'Mounting',
            number: '2',
            type: SheetType.cabinetLayout,
            mountingView: const MountingView(
              layoutId: 'layout',
              viewport: RectUnits(x: -10, y: 30, width: 250, height: 150),
            ),
          ),
        ],
      ),
    );
    app.showDiagnostics();
    await tester.pumpAndSettle();
    expect(app.diagnostics.single.key.code, 'viewport_outside_sheet');
    await _openRow(tester, 0);
    expect(app.activeSheetId, 'mounting');
    expect(app.selectedIds, isEmpty);
  });

  for (final (language, severity) in [
    ('en', 'Warning'),
    ('cs', 'Upozornění'),
  ]) {
    testWidgets('finding severity and single checked filter in $language', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      final app = await _mount(tester, _empty().copyWith(articles: [_article]));
      app.showDiagnostics();
      await tester.pumpAndSettle();
      final row = tester.getSemantics(_key('finding-0')).getSemanticsData();
      expect(row.label, contains(severity));
      expect(row.hasAction(SemanticsAction.tap), isTrue);
      for (final checked in [CheckedState.isFalse, CheckedState.isTrue]) {
        final node = tester.getSemantics(_key('findings-sheet'));
        final data = node.getSemanticsData();
        expect(data.label, l10n.onlyCurrentSheet);
        expect(data.flagsCollection.isChecked, checked);
        expect(node.childrenCount, 0);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        node.owner!.performAction(node.id, SemanticsAction.tap);
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets(
    'sheet filter exposes keyboard focus and the space action on the same node',
    (tester) async {
      final app = await _mount(tester, _empty().copyWith(articles: [_article]));
      app.showDiagnostics();
      await tester.pumpAndSettle();
      final finder = _key('findings-sheet');
      final focus = Focus.of(
        tester.element(
          find.descendant(
            of: finder,
            matching: find.text(l10n.onlyCurrentSheet),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pumpAndSettle();
      expect(focus.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      final node = tester.getSemantics(finder);
      final data = node.getSemanticsData();
      expect(node.childrenCount, 0);
      expect(data.label, l10n.onlyCurrentSheet);
      expect(data.flagsCollection.isChecked, CheckedState.isTrue);
      expect(data.flagsCollection.isFocused, Tristate.isTrue);
      focus.unfocus();
      await tester.pumpAndSettle();
      expect(
        tester
            .getSemantics(finder)
            .getSemanticsData()
            .flagsCollection
            .isFocused,
        Tristate.isFalse,
      );
    },
  );

  testWidgets('a drag refreshes findings only after confirmation', (
    tester,
  ) async {
    final app = await _mount(tester, DemoProject.create());
    final before = app.findings.current!;
    final point = app.sheet.devices.single.position;
    final start =
        tester.getTopLeft(find.byType(SchematicCanvas)) +
        app.viewport.worldToLocal(point)!;
    final drag = await tester.startGesture(start);
    await drag.moveBy(const Offset(50, 0));
    await tester.pump(_delay);
    expect(app.viewport.hasActiveGesture, isTrue);
    expect(app.findings.current, same(before));
    await drag.up();
    await tester.pump(_delay);
    expect(app.project.revision, before.findings.revision + 1);
    expect(app.findings.current!.findings.revision, app.project.revision);
    expect(app.findings.current!.introduced, isEmpty);
  });

  testWidgets('compares adjacent commits even when the timer skips one', (
    tester,
  ) async {
    final app = await _mount(tester, _empty());
    app.showDiagnostics();
    app.saveArticle(_article);
    app.renameProject('Test 2');
    await tester.pump(_delay);
    expect(app.findings.current!.warnings, 1);
    expect(_inPanel(find.text(l10n.newFinding)), findsNothing);
    app.undo();
    app.undo();
    await tester.pump(_delay);
    expect(find.text(l10n.resolvedFindings(1)), findsOneWidget);
    app.newProject(demo: true);
    await tester.pump(_delay);
    expect(app.diagnosticsVisible, isFalse);
    expect(app.findings.current!.introduced, isEmpty);
    expect(app.findings.current!.resolved, 0);
  });

  testWidgets('filters preserve query order and follow the current sheet', (
    tester,
  ) async {
    final app = await _mount(tester, DemoProject.create());
    await tester.tap(_key('findings-status'));
    await tester.pumpAndSettle();
    final result = app.findings.current!;
    final queries = ProjectQueries(app.project);
    expect(
      result.findings.items.map((f) => f.key),
      queries.findings().items.map((f) => f.key),
    );
    expect(result.introduced, isEmpty);
    await tester.tap(_key('findings-error'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.noQueryResults), findsOneWidget);
    await tester.tap(_key('findings-warning'));
    await tester.tap(find.text(l10n.onlyCurrentSheet));
    await tester.pumpAndSettle();
    for (final sheet in app.project.pages.take(2)) {
      app.setSheet(sheet.id);
      await tester.pumpAndSettle();
      final expected =
          queries
              .findings(sheetId: sheet.id, severity: DiagnosticSeverity.warning)
              .items;
      final list = tester.widget<ListView>(_key('diagnostics-list'));
      expect(list.childrenDelegate.estimatedChildCount, expected.length);
      expect(
        _inPanel(find.textContaining(expected.first.text.render())),
        findsWidgets,
      );
      expect(app.findings.current, same(result));
    }
    await tester.tap(_key('findings-info'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.noQueryResults), findsOneWidget);
    await tester.tap(_key('findings-all'));
    await tester.pumpAndSettle();
    expect(_key('diagnostics-list'), findsOneWidget);
  });

  testWidgets('switches sheet and centres device, continuation and wire', (
    tester,
  ) async {
    final demo = DemoProject.create();
    final sheet = demo.pages.first;
    final wire = sheet.wires.single;
    final project = demo.copyWith(
      pages: [
        sheet.copyWith(wires: [wire, wire.copyWith(id: 'wire_copy')]),
        ...demo.pages.skip(1),
      ],
    );
    final app = await _mount(tester, project);
    app.showDiagnostics();
    await tester.pumpAndSettle();
    final items = app.findings.current!.findings.items;
    for (final code in [
      'unconnected_port',
      'unconnected_continuation',
      'duplicate_connection',
    ]) {
      app.setSheet(demo.pages[1].id);
      await tester.pumpAndSettle();
      final index = items.indexWhere(
        (f) => f.sheetId == sheet.id && f.key.code == code,
      );
      expect(index, isNonNegative, reason: code);
      final entry = items[index];
      final zoom = app.viewport.zoom;
      await _openRow(tester, index);
      expect(app.activeSheetId, sheet.id);
      expect(app.viewport.zoom, closeTo(zoom, 0.001));
      final centre = app.viewport.worldViewport!.center;
      if (entry.deviceId case final id?) {
        expect(app.selectedIds, {id});
        expect(app.viewport.deviceFocus, sheet.deviceById(id)!.position);
      } else if (entry.key.markerId case final id?) {
        expect(app.selectedIds, {id});
        expect(
          app.viewport.continuationFocus,
          sheet.continuations.firstWhere((m) => m.id == id).position,
        );
      } else {
        expect(app.selectedIds, {entry.wireId});
      }
      if (entry.wireId case final id?) {
        final selected = project.pages.first.wires.singleWhere(
          (w) => w.id == id,
        );
        final points = SheetRouting(project.pages.first).route(selected).points;
        expect(
          [
            for (var i = 1; i < points.length; i++)
              Offset(
                (points[i - 1].x + points[i].x) / 2,
                (points[i - 1].y + points[i].y) / 2,
              ),
          ].any((point) => (centre - point).distance < 0.001),
          isTrue,
        );
      } else {
        final target =
            app.viewport.deviceFocus ?? app.viewport.continuationFocus!;
        expect(centre.dx, closeTo(target.x, 0.001));
        expect(centre.dy, closeTo(target.y, 0.001));
      }
      expect(find.byType(AlertDialog), findsNothing);
    }
  });

  testWidgets('opens the existing component and article editors', (
    tester,
  ) async {
    final app = await _mount(tester, DemoProject.create());
    app.showDiagnostics();
    await tester.pumpAndSettle();
    final items = app.findings.current!.findings.items;
    for (final (code, title) in [
      ('unassigned_article', l10n.componentMaterial),
      ('incomplete_article', l10n.articleLabel),
    ]) {
      await _openRow(tester, items.indexWhere((f) => f.key.code == code));
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(title),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
    }
  });

  test('only excess duplicate connections are marked new', () async {
    final demo = DemoProject.create();
    final sheet = demo.pages.first;
    final wire = sheet.wires.single;
    EcadProject copies(int revision) => demo.copyWith(
      revision: revision,
      pages: [
        sheet.copyWith(
          wires: [
            wire,
            for (var i = 0; i <= revision; i++)
              wire.copyWith(id: 'wire_copy_$i'),
          ],
        ),
        ...demo.pages.skip(1),
      ],
    );
    final state = LiveFindings(copies(0));
    addTearDown(state.dispose);
    await state.refresh();
    state.update(copies(1));
    await state.refresh();
    final result = state.current!;
    expect(result.items[result.introduced.single].wireId, 'wire_copy_1');
    expect(result.resolved, 0);
  });

  test(
    'overlapping refreshes publish only the latest revision and use its predecessor',
    () async {
      final original = _empty().copyWith(
        articles: [for (var i = 0; i < 120; i++) _article.copyWith(id: 'a$i')],
      );
      final state = LiveFindings(original);
      addTearDown(state.dispose);
      final published = <int>[];
      state.addListener(() => published.add(state.current!.findings.revision));
      final first = state.refresh();
      state.update(
        original.copyWith(
          revision: 1,
          articles: original.articles.skip(1).toList(),
        ),
      );
      final second = state.refresh();
      state.update(
        original.copyWith(
          revision: 2,
          articles: original.articles.skip(2).toList(),
        ),
      );
      final third = state.refresh();
      expect(state.refresh(), same(third));
      await Future.wait([first, second, third]);
      expect(published, [2]);
      expect(state.current!.resolved, 1);
      expect(state.current!.warnings, 118);
      state.update(original.copyWith(revision: 3));
      await state.refresh();
      expect(state.current!.introduced, hasLength(2));
      expect(published, [2, 3]);
    },
  );

  test('obsolete background results cannot overwrite a new document', () async {
    final project = _empty().copyWith(
      articles: [for (var i = 0; i < 120; i++) _article.copyWith(id: 'a$i')],
    );
    final state = LiveFindings(project);
    addTearDown(state.dispose);
    final old = state.refresh();
    state.update(_empty(), reset: true);
    await state.refresh();
    await old;
    expect(state.current!.warnings, 0);
  });
}
