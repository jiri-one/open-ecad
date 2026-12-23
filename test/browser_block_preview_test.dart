// SPDX-License-Identifier: GPL-3.0-or-later
@TestOn('browser')
library;

import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/block_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'linked_block_fixture.dart';

Future<double> _nextEvent(void Function() action) {
  final watch = Stopwatch()..start();
  final event = Completer<double>();
  Timer.run(() => event.complete(watch.elapsedMicroseconds / 1000));
  action();
  return event.future;
}

Future<void> _openEditor(WidgetTester tester, EditorController app) async {
  addTearDown(app.dispose);
  // Idle encoding cannot run while the first animation blocks it in fake time.
  await tester.pump(Duration.zero);
  await tester.pumpWidget(OpenEcadApp(controller: app));
  await _settleEditor(tester);
}

Future<void> _settleEditor(WidgetTester tester) async {
  // Large drawings yield to the browser scheduler, outside the test clock.
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (!tester.binding.hasScheduledFrame) return;
  }
  fail('Editor did not settle');
}

EcadProject _dense(EcadProject source, int count) {
  final first = source.pages.first;
  final devices = [
    first.devices.first,
    for (final (i, device)
        in source.pages
            .expand((s) => s.devices)
            .skip(1)
            .take(count - 1)
            .indexed)
      device.copyWith(
        position: Vec2(350 + 120.0 * (i % 48), 250 + 110.0 * (i ~/ 48)),
      ),
  ];
  final ids = devices.map((d) => d.componentId).toSet();
  return source.copyWith(
    components: source.components.where((c) => ids.contains(c.id)).toList(),
    pages: [first.copyWith(devices: devices)],
  );
}

EcadProject _largeOccurrence(int count) {
  final base = emptyBlockProject();
  final coils = [
    for (var i = 0; i < 360; i++)
      createBuiltinComponent(
        componentId: 'c$i',
        deviceId: 'd$i',
        kind: DeviceKind.coil,
        designation: '-K${i + 1}',
        position: Vec2(200 + 120.0 * (i % 32), 200 + 120.0 * (i ~/ 32)),
      ),
  ];
  final page = base.pages.single.copyWith(
    devices: [for (final coil in coils) coil.device],
    graphics: [
      for (var i = 0; i < count; i++)
        DrawingElement(
          id: 'g$i',
          kind: DrawingKind.text,
          text: 'Position $i',
          position: Vec2(200 + 32.0 * (i % 90), 3000 + 26.0 * (i ~/ 90)),
          width: 30,
          height: 24,
        ),
    ],
  );
  final original = BlockDefinition.capture(
    base.copyWith(
      pages: [page],
      components: [for (final coil in coils) coil.component],
    ),
    page,
    {
      for (final device in page.devices) device.id,
      for (final g in page.graphics) g.id,
    },
    name: 'Drive',
    variant: 'A',
  );
  final e = ProjectEngine(base.copyWith(blockDefinitions: [original]));
  e.execute([
    InsertBlock(
      's',
      original.revisionId,
      SymbolTransform(origin: original.source.anchor),
    ),
  ], confirmBlockText: (effect) => effect.confirm());
  final next = original.revise(
    source: BlockDefinition.withText(original.source, {
      'c0': BlockTextTemplate(['Changed'], []),
    }),
  );
  e.execute([DefineBlock(next, basedOn: original.revisionId)]);
  return e.project;
}

EcadProject _combined() {
  final labels = _largeOccurrence(5000);
  final sheets = manyBlockSheets(299);
  final page = labels.pages.single;
  return sheets.copyWith(
    pages: [
      page.copyWith(
        drawingLayers: const [DrawingLayer(id: 'labels', name: 'Labels')],
        graphics: [
          for (final g in page.graphics) g.copyWith(layerId: 'labels'),
        ],
      ),
      for (final (i, p) in sheets.pages.indexed) p.copyWith(number: '${i + 2}'),
    ],
    components: [
      for (final (i, c) in labels.components.indexed)
        c.copyWith(reference: null, designation: '-K${10000 + i}'),
      ...sheets.components,
    ],
    blockDefinitions: [...labels.blockDefinitions, ...sheets.blockDefinitions],
  );
}

Future<void> _drawingEdit(EcadProject source, bool layers) async {
  final app = EditorController(initialProject: source, autosaveEnabled: false);
  try {
    final page = source.pages.first;
    app.setSheet(page.id, fitViewport: false);
    if (!layers) app.select({page.graphics.first.id});
    final ready = Completer<void Function()>();
    final watch = Stopwatch()..start();
    final work = <int>[];
    var resumed = 0, count = 0;
    void review(List<BlockTextEffect> effects, void Function() apply) {
      count = effects.length;
      ready.complete(apply);
    }

    final event = await _nextEvent(
      () => runZoned(
        () {
          if (layers) {
            app.applyDrawingLayers(
              page,
              const [
                DrawingLayer(id: 'labels', name: 'Labels', printable: false),
              ],
              page.activeLayerId,
              review: review,
            );
          } else {
            app.deleteSelection(review: review);
          }
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (_, parent, zone, duration, body) {
            if (duration != Duration.zero) {
              return parent.createTimer(zone, duration, body);
            }
            work.add(watch.elapsedMicroseconds - resumed);
            return parent.createTimer(zone, duration, () {
              resumed = watch.elapsedMicroseconds;
              body();
            });
          },
        ),
      ),
    );
    final apply = await ready.future;
    work.add(watch.elapsedMicroseconds - resumed);
    work.sort();
    final p95 = work[((work.length - 1) * .95).round()];
    final elapsed = watch.elapsedMilliseconds;
    expect(app.project, same(source));
    expect(count, layers ? 5000 : 1);
    watch.reset();
    apply();
    final commit = watch.elapsedMicroseconds / 1000;
    debugPrint(
      'Drawing ${layers ? "layers" : "delete"} 300 sheets, 5000 labels, next event $event ms, longest work ${work.last / 1000} ms, p95 ${p95 / 1000} ms, ${work.length} steps in $elapsed ms, commit $commit ms, effects $count',
    );
    expect(event, lessThan(100));
    expect(work.length, greaterThan(3));
    expect(p95, lessThan(17000));
    expect(work.last, lessThan(100000));
    expect(commit, lessThan(100));
    expect(app.project.revision, source.revision + 1);
    app.undo();
    expect(app.project.sameContent(source), isTrue);
    expect(app.canUndo, isFalse);
  } finally {
    app.dispose();
  }
}

void main() {
  late final original = manyBlockSheets(300);
  for (final (count, labels) in [
    (0, 0),
    (300, 0),
    (1800, 0),
    (360, 0),
    (360, 5000),
  ]) {
    final scenario =
        count == 0 ? '300 sheets' : '$count coils with $labels labels';
    test(
      'preview yields throughout expansion, checks and review of $scenario',
      () async {
        final large = count == 360 ? _largeOccurrence(labels) : null;
        for (var i = 0; i < 3; i++) {
          final source =
              large ?? (count == 0 ? original : _dense(original, count));
          final operation = UpdateBlock(
            source.pages.map((p) => p.blocks.single.id),
          );
          expect(source.components, hasLength(count == 0 ? 1800 : count));
          final clock = Stopwatch()..start();
          final gaps = <int>[];
          var previous = 0;
          void tick() {
            final now = clock.elapsedMicroseconds;
            gaps.add(now - previous);
            previous = now;
          }

          final timer = Timer.periodic(
            const Duration(milliseconds: 5),
            (_) => tick(),
          );
          addTearDown(timer.cancel);
          late Future<BlockUpdatePreview<BlockReview>> pending;
          final event = await _nextEvent(() {
            pending = prepareBlockUpdate(
              source,
              operation,
              BlockReview.prepare,
            );
          });
          final result = await pending;
          tick();
          timer.cancel();
          gaps.sort();
          final maxGap = gaps.last,
              p95 = gaps[((gaps.length - 1) * .95).round()];
          debugPrint(
            'Preview ${source.pages.length} sheets, ${source.components.length} coils, $labels labels, pass ${i + 1}, next event $event ms, longest gap ${maxGap / 1000} ms, p95 ${p95 / 1000} ms, ${gaps.length} ticks in ${clock.elapsedMilliseconds} ms',
          );
          expect(event, lessThan(100));
          expect(p95, lessThan(17000));
          expect(maxGap, lessThan(100000));
          expect(gaps.length, greaterThan(3));
          expect(result.commands, hasLength(2 * source.pages.length));
          expect(result.changes.members, hasLength(source.pages.length));
          if (i == 0) {
            final engine = ProjectEngine(source);
            expect(result.effects, hasLength(source.pages.length));
            if (count == 360) {
              expect(result.effects.single.kind, BlockTextEffectKind.output);
              expect(result.effects.single.rendered, 'Changed');
            }
            engine.execute(
              result.commands,
              expectedRevision: source.revision,
              confirmBlockText: (effect) => effect.confirm(),
            );
            final after = engine.project;
            expect(after.revision, source.revision + 1);
            engine.undo(confirmBlockText: (effect) => effect.confirm());
            expect(engine.project.sameContent(source), isTrue);
            expect(engine.canUndo, isFalse);
            engine.redo(confirmBlockText: (effect) => effect.confirm());
            expect(engine.project.sameContent(after), isTrue);
          }
        }
      },
    );
  }

  test(
    'drawing review yields on a 300 sheet project with 5000 labels',
    () async {
      final source = _combined();
      for (var i = 0; i < 3; i++) {
        await _drawingEdit(source, false);
        await _drawingEdit(source, true);
      }
    },
  );

  test(
    'cancellation interrupts the rendering of a single large instance',
    () async {
      final source = _largeOccurrence(5000);
      final operation = UpdateBlock([source.pages.single.blocks.single.id]);
      var checks = 0, events = 0;
      var described = false;
      final timer = Timer.periodic(
        const Duration(milliseconds: 1),
        (_) => events++,
      );
      addTearDown(timer.cancel);
      await expectLater(
        prepareBlockUpdate(source, operation, (a, b) {
          described = true;
          return BlockReview.prepare(a, b);
        }, cancelled: () => ++checks > 80 && events > 1),
        throwsA(same(staleBlock)),
      );
      expect(described, isFalse);
      expect(source.components.first.description, isNot('Changed'));
    },
  );

  test('a dense preview can be cancelled inside a single occurrence', () async {
    final source = _dense(manyBlockSheets(300), 1800);
    requireValidProject(source);
    final original = source.toJson();
    var checks = 0;
    await expectLater(
      prepareBlockUpdate(
        source,
        UpdateBlock([source.pages.single.blocks.single.id]),
        BlockReview.prepare,
        cancelled: () => ++checks > 45,
      ),
      throwsA(same(staleBlock)),
    );
    expect(source.toJson(), original);
  });

  test(
    'a coil move stays responsive with or without an unused definition',
    () async {
      final source = manyBlockSheets(300);
      final project = source.copyWith(
        pages: [for (final page in source.pages) page.copyWith(blocks: [])],
      );
      for (final count in [0, 1, 1, 0, 0, 1, 1, 0]) {
        final engine = ProjectEngine(
          project.copyWith(
            blockDefinitions: project.blockDefinitions.take(count).toList(),
          ),
        );
        final page = project.pages.first;
        final moved = page.copyWith(
          devices: [
            page.devices.first.copyWith(
              position: page.devices.first.position + const Vec2(-20, 0),
            ),
            ...page.devices.skip(1),
          ],
        );
        final event = await _nextEvent(
          () => engine.execute([
            UpdateSheet(moved),
          ], expectedRevision: project.revision),
        );
        debugPrint('Coil move, $count definitions, next event $event ms');
        expect(engine.project.revision, project.revision + 1);
        expect(event, lessThan(100));
      }
    },
  );

  for (final restore in [false, true]) {
    testWidgets(
      'review reports binding changes and local overrides before commit (restore $restore)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var engine = placedTextBlock(bound: restore);
        final original = engine.project;
        final d = original.blockDefinitions.single;
        final b = original.pages.single.blocks.single;
        var coil = 'coil';
        if (restore) {
          engine.execute([
            UpdateComponent(
              original.components.single.copyWith(description: 'Pump 48 V'),
            ),
          ], confirmBlockText: (effect) => effect.confirm());
          coil = b.ids['coil']!;
          final captured = BlockDefinition.capture(
            engine.project,
            engine.project.pages.single,
            {b.ids['pin']!, b.ids['label']!},
            name: 'Local',
            variant: 'A',
          );
          final package = BlockDefinition.decode(captured.encode());
          engine = ProjectEngine(
            emptyBlockProject().copyWith(blockDefinitions: [package]),
          );
          engine.execute([
            InsertBlock(
              's',
              package.revisionId,
              SymbolTransform(origin: package.source.anchor),
              values: {'V': '48'},
            ),
          ], confirmBlockText: (effect) => effect.confirm());
        } else {
          engine.execute([
            DefineBlock(
              d.revise(templates: textBindings()),
              basedOn: d.revisionId,
            ),
          ], confirmBlockText: (effect) => effect.confirm());
        }
        final source = engine.project;
        final app = EditorController(
          initialProject: source,
          autosaveEnabled: false,
        );
        await _openEditor(tester, app);
        Future<void> tap(Finder finder) async {
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        await tap(find.widgetWithText(Tab, 'Značky'));
        await tap(find.byTooltip(l10n.linkedBlocks));
        await tap(find.byTooltip(l10n.blockRefresh));
        Future<void> review() async {
          await tester.tap(find.text(l10n.libraryChanges));
          await tester.pumpAndSettle();
          expect(find.text(l10n.apply), findsOneWidget);
          expect(app.project, same(source));
          expect(app.canUndo, isFalse);
        }

        if (restore) {
          await tester.enterText(find.byType(TextFormField).first, '63');
          expect(find.text(l10n.libraryChanges), findsNothing);
          await tap(find.text(l10n.apply));
          expect(find.text(l10n.blockReview), findsNothing);
          expect(app.sheet.blocks.single.values['V'], '63');
          expect(app.undoHistory, hasLength(1));
          expect(app.project.components.single.description, 'Pump 48 V');
          app.undo();
          await tester.pumpAndSettle();
          expect(app.project.sameContent(source), isTrue);
          await tap(find.byTooltip(l10n.linkedBlocks));
          await tap(find.byTooltip(l10n.blockRefresh));
          await tap(
            find.byKey(
              ValueKey((
                'restoreText',
                source.pages.single.blocks.single.id,
                coil,
              )),
            ),
          );
          await tap(find.text(l10n.libraryChanges));
          expect(find.textContaining(l10n.blockRestoreText), findsOneWidget);
          expect(app.sheet.blocks.single.textStates[coil], 'Pump 48 V');
        } else {
          for (final cancel in [true, false]) {
            await review();
            expect(
              find.textContaining(l10n.blockBindingChange),
              findsNWidgets(2),
            );
            expect(find.textContaining(b.id), findsNWidgets(2));
            if (cancel) await tap(find.text(l10n.cancel));
          }
        }
        await tap(find.text(l10n.apply));
        expect(app.sheet.blocks.single.textStates[coil], isNull);
        expect(
          app.project.components.single.description,
          restore ? 'Pump 48 V' : 'Pump 12 V',
        );
        expect(app.undoHistory, hasLength(1));
        app.undo();
        await _settleEditor(tester);
        expect(app.project.sameContent(source), isTrue);
      },
    );
  }

  testWidgets(
    'the bulk update button yields before reviewing and commits once',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final source = manyBlockSheets(300);
      final app = EditorController(
        initialProject: source,
        autosaveEnabled: false,
      );
      await _openEditor(tester, app);
      await tester.tap(find.widgetWithText(Tab, 'Značky'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.linkedBlocks));
      await tester.pumpAndSettle();
      final button = tester.widget<TextButton>(
        find.widgetWithText(TextButton, l10n.blockRefreshAll),
      );
      final event = await tester.runAsync(() => _nextEvent(button.onPressed!));
      debugPrint('Bulk update button, next event $event ms');
      expect(event, lessThan(100));
      await tester.pump();
      expect(find.text(l10n.blockUpdating), findsOneWidget);
      for (
        var i = 0;
        i < 200 && find.text(l10n.blockUpdating).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(find.text(l10n.apply), findsOneWidget);
      expect(app.project, same(source));
      await tester.tap(find.text(l10n.apply));
      await _settleEditor(tester);
      expect(
        app.project.components.where((c) => c.description == 'Main pump 24 V'),
        hasLength(300),
      );
      app.undo();
      await _settleEditor(tester);
      expect(app.project.sameContent(source), isTrue);
      expect(app.canUndo, isFalse);
    },
  );
}
