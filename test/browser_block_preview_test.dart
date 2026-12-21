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

void main() {
  test(
    'bulk and dense previews yield throughout expansion, checks and review',
    () async {
      final original = manyBlockSheets(300);
      for (final count in [0, 300, 1800]) {
        for (var i = 0; i < 3; i++) {
          final source = count == 0 ? original : _dense(original, count);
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
          late Future<({List<EcadCommand> commands, BlockReview changes})>
          pending;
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
            'Preview ${source.pages.length} sheets, ${source.components.length} coils, pass ${i + 1}, next event $event ms, longest gap ${maxGap / 1000} ms, p95 ${p95 / 1000} ms, ${gaps.length} ticks in ${clock.elapsedMilliseconds} ms',
          );
          expect(event, lessThan(100));
          expect(maxGap, lessThan(100000));
          expect(gaps.length, greaterThan(3));
          expect(result.commands, hasLength(2 * source.pages.length));
          expect(result.changes.members, hasLength(source.pages.length));
          if (i == 0) {
            final engine = ProjectEngine(source)
              ..execute(result.commands, expectedRevision: source.revision);
            final after = engine.project;
            expect(after.revision, source.revision + 1);
            engine.undo();
            expect(engine.project.sameContent(source), isTrue);
            expect(engine.canUndo, isFalse);
            engine.redo();
            expect(engine.project.sameContent(after), isTrue);
          }
        }
      }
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
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, 'Značky'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.linkedBlocks));
      await tester.pumpAndSettle();
      final button = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == l10n.blockRefreshAll,
        ),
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
      await tester.pumpAndSettle();
      expect(
        app.project.components.where((c) => c.description == 'Main pump 24 V'),
        hasLength(300),
      );
      app.undo();
      expect(app.project.sameContent(source), isTrue);
      expect(app.canUndo, isFalse);
    },
  );
}
