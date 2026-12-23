// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_batch_native.dart'
    if (dart.library.js_interop) 'package:open_ecad/services/report_batch_browser.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/properties_panel.dart';
import 'package:open_ecad/widgets/wire_numbering.dart';
import 'package:pdf/pdf.dart' show TtfParser;
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/ecad_core/test/junction_scene.dart' as junction;
import '../packages/ecad_core/test/support.dart'
    show block, syntheticProject, terminalProject;
import 'localization_test.dart' show pdfText;
import 'mirror_test.dart' show mountEditor, screenPoint, rightClick;

Future<EditorController> _open(
  WidgetTester tester,
  String language, {
  bool second = false,
}) async {
  final old = Languages.current;
  Languages.current = language;
  addTearDown(() => Languages.current = old);
  await tester.binding.setSurfaceSize(const Size(920, 800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final app = EditorController(
    initialProject: DemoProject.create(language: language),
    autosaveEnabled: false,
  );
  addTearDown(app.dispose);
  if (second) app.setSheet('sheet_contact');
  app.select({second ? 'wire_contact' : 'wire_coil'});
  await tester.pumpWidget(
    MaterialApp(
      theme: buildEcadTheme(EcadAppearance.paper),
      home: Scaffold(body: PropertiesPanel(controller: app)),
    ),
  );
  await tester.tap(find.text(l10n.wireNumberPreview));
  await tester.pumpAndSettle();
  return app;
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _input(WidgetTester tester, Finder field, String value) async {
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump(const Duration(milliseconds: 150));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) setUpAll(ExportFonts.load);

  test('printed shape keys match both bundled fonts', () async {
    for (final style in ['Regular', 'SemiBold']) {
      final font = TtfParser(
        await rootBundle.load('assets/fonts/NotoSans-$style.ttf'),
      );
      final outlines = <String, String>{};
      for (var code = 33; code <= 0x1eff; code++) {
        final letter = String.fromCharCode(code);
        if (!isPrintedIdentifier(letter)) continue;
        final index = font.charToGlyphIndexMap[code];
        expect(index, isNot(anyOf(isNull, 0)), reason: '$style $letter');
        var glyph = font.readGlyph(index!);
        final data = glyph.data;
        if (glyph.compounds.length == 1 &&
            data.length == 16 &&
            data[14] == 0 &&
            data[15] == 0) {
          glyph = font.readGlyph(glyph.compounds.single);
        }
        outlines.update(
          base64Encode(glyph.data),
          (s) => s + letter,
          ifAbsent: () => letter,
        );
      }
      expect(
        outlines.values.where((group) => group.length > 1),
        unorderedEquals(printedShapeGroups),
      );
    }
  });

  test('SVG uses composed wire numbers', () {
    final p = DemoProject.create();
    final engine = ProjectEngine(p)..execute([
      WireNumbering(
        p,
      ).preview(fixed: [(wireId: 'wire_coil', number: 'Z\u030C12')]).command,
    ]);
    expect(ProjectExportService().svg(engine.project), contains('>Ž12</text>'));
  });

  test(
    '300-sheet numbering confirmation and colour edits yield to the next event',
    () async {
      final p = EcadProject(
        id: 'scale',
        name: 'Wiring',
        continuationLinks: [
          for (var n = 0; n < 50; n++)
            ContinuationLink(id: 'l$n', label: 'L$n'),
        ],
        pages: [
          for (var i = 0; i < 300; i++)
            Sheet(
              id: 's$i',
              number: '${i + 1}',
              name: 'Sheet',
              continuations: [
                for (var n = 0; n < 48; n++)
                  ContinuationMarker(
                    id: 'm${i}_$n',
                    linkId: 'l$n',
                    position: Vec2(
                      (n.isEven ? 100.0 : 490.0) + (n ~/ 24) * 650,
                      100 + (n ~/ 2 % 12) * 56.0,
                    ),
                    direction: n.isEven ? PortSide.right : PortSide.left,
                  ),
              ],
              wires: [
                for (var n = 0; n < 48; n += 2)
                  Wire(
                    id: 'w${i}_$n',
                    from: ContinuationRef(markerId: 'm${i}_$n'),
                    to: ContinuationRef(markerId: 'm${i}_${n + 1}'),
                  ),
              ],
            ),
        ],
      );
      final numbered = ProjectEngine(p), plain = ProjectEngine(p);
      final proposal = WireNumbering(p).preview();
      expect(proposal.rowsFor(p), hasLength(7200));
      final durations = <String, List<int>>{};
      final totals = <String, List<int>>{};
      final reads = <String, List<int>>{};
      Future<int> gap(
        ProjectEngine engine,
        EcadCommand? command, {
        bool undo = false,
        bool layout = false,
      }) async {
        final time = Stopwatch()..start();
        final next = Completer<int>();
        Timer.run(() => next.complete(time.elapsedMicroseconds));
        if (command != null) {
          engine.execute([command]);
        } else {
          expect(undo ? engine.undo() : engine.redo(), isTrue);
        }
        final sheet = engine.project.pages.first;
        final wire = sheet.wires.first;
        if (engine.project.wireNumbers != null) {
          final index = WireNumbering(engine.project);
          final labels = index.labelsForSheet('s0').toList();
          expect(labels, hasLength(24));
          final edited = labels.singleWhere(
            (l) => l.part.path.steps.single.wire.id == 'w0_0',
          );
          expect(index.bindingFor('w0_0'), same(edited.binding));
          expect(edited.part.path.steps.single.wire, same(wire));
          if (command is MoveWireNumber) {
            expect(edited.binding.offsets[wire.id], command.offset);
          }
        }
        if (layout) {
          final series =
              engine.project.wireNumbers == null ? 'plain' : 'numbered';
          expect(ProjectResolver(engine.project).addressesReady, isTrue);
          if (totals[series] == null) {
            final batches = <int>[];
            var start = 0, last = 0, longest = 0;
            void sample() {
              final now = time.elapsedMicroseconds;
              if (now - last > longest) longest = now - last;
              last = now;
            }

            final events = Timer.periodic(
              const Duration(milliseconds: 4),
              (_) => sample(),
            );
            try {
              await prepareDrawing(
                engine.project,
                sheet,
                current: () => true,
                yieldControl: () async {
                  batches.add(time.elapsedMicroseconds - start);
                  await nextReportBatch();
                  start = time.elapsedMicroseconds;
                },
              );
            } finally {
              events.cancel();
            }
            sample();
            batches.add(last - start);
            if (const bool.fromEnvironment('ECAD_REPORT_TIMINGS')) {
              debugPrint(
                'Cold layout (us) $series longest gap=$longest, batches=$batches',
              );
              expect(longest, lessThan(100000));
            }
          }
          final annotations = SchematicLayout(
            ProjectResolver(engine.project),
            sheet,
          );
          (totals[series] ??= []).add(time.elapsedMicroseconds);
          expect(annotations.routes.keys, contains(wire));
          expect(
            annotations.wireNumbers,
            hasLength(engine.project.wireNumbers == null ? 0 : 24),
          );
        }
        final kind =
            command is UpdateWire
                ? (command.wire.waypoints.isEmpty ? 'colour' : 'bend')
                : command is MoveWireNumber
                ? 'label'
                : command == null
                ? (undo ? 'undo' : 'redo')
                : 'issue';
        final series =
            engine.project.wireNumbers == null ? 'plain' : 'numbered';
        if (!layout) {
          (reads['$series $kind'] ??= []).add(time.elapsedMicroseconds);
        }
        return next.future;
      }

      final confirmation = await gap(numbered, proposal.command);
      Future<List<int>> edits(
        ProjectEngine engine, {
        bool layout = false,
      }) async {
        final book = engine.project.wireNumbers;
        final times = <int>[];
        for (var i = 0; i < 6; i++) {
          final w = engine.project.pages.first.wires.first;
          times.add(
            await gap(
              engine,
              UpdateWire('s0', w.copyWith(colorCode: i.isEven ? 'BU' : 'BN')),
              layout: layout,
            ),
          );
          expect(engine.project.wireNumbers, same(book));
        }
        return times;
      }

      final plainGaps = await edits(plain),
          numberedGaps = await edits(numbered);
      expect(numbered.project.wireNumbers!.bindings, hasLength(7200));
      for (final engine in [plain, numbered]) {
        final withNumbers = identical(engine, numbered);
        final kind = withNumbers ? 'numbered' : 'plain';
        durations['$kind layout'] = await edits(engine, layout: true);
        for (var i = 0; i < 6; i++) {
          if (withNumbers) {
            (durations['label'] ??= []).add(
              await gap(engine, MoveWireNumber('w0_0', Vec2(3.0 + i, -3))),
            );
          }
          final old = engine.project;
          final wire = old.pages.first.wires.first;
          final y = i.isEven ? 85.0 : 79.0;
          (durations['$kind bend'] ??= []).add(
            await gap(
              engine,
              UpdateWire(
                's0',
                wire.copyWith(waypoints: [Vec2(235, y), Vec2(378, y)]),
              ),
            ),
          );
          final next = engine.project;
          expect(next.wireNumbers, same(old.wireNumbers));
          if (withNumbers) {
            (durations['undo'] ??= []).add(await gap(engine, null, undo: true));
            expect(engine.project.sameContent(old), isTrue);
            (durations['redo'] ??= []).add(await gap(engine, null));
            expect(engine.project.sameContent(next), isTrue);
          }
        }
      }
      final fixed = ProjectEngine(p)..execute([
        WireNumbering(
          p,
        ).preview(fixed: [(wireId: 'w299_46', number: 'FIX29')]).command,
      ]);
      for (final (kind, engine, expected) in [
        ('plain', plain, null),
        ('numbered', numbered, '7201'),
        ('remote fixed', fixed, '7200'),
      ]) {
        final remote = WireNumbering(engine.project).bindingFor('w299_46');
        if (engine == fixed) expect(remote!.number, 'FIX29');
        const samples = bool.fromEnvironment('ECAD_REPORT_TIMINGS') ? 14 : 2;
        for (var trial = 0; trial < samples; trial++) {
          final watch = Stopwatch()..start();
          final event = Completer<int>();
          Timer.run(() => event.complete(watch.elapsedMicroseconds));
          engine.execute([
            for (final n in [48, 49])
              AddContinuationMarker(
                's0',
                ContinuationMarker(
                  id: 'm0_$n',
                  linkId: 'l$n',
                  position: Vec2(n.isEven ? 100 : 490, 780),
                  direction: n.isEven ? PortSide.right : PortSide.left,
                ),
              ),
            AddWire(
              's0',
              Wire(
                id: 'added',
                from: const ContinuationRef(markerId: 'm0_48'),
                to: const ContinuationRef(markerId: 'm0_49'),
              ),
            ),
          ]);
          if (expected != null) {
            final index = WireNumbering(engine.project);
            expect(index.labelsForSheet('s0'), hasLength(25));
            expect(index.bindingFor('added')!.number, expected);
            expect(index.occurrences(expected).single.wireId, 'added');
            expect(remote, isNotNull);
            expect(index.bindingFor('w299_46'), same(remote));
          }
          (reads['$kind add'] ??= []).add(watch.elapsedMicroseconds);
          (durations['$kind add'] ??= []).add(await event.future);
          expect(engine.undo(), isTrue);
          expect(WireNumbering(engine.project).bindingFor('added'), isNull);
        }
      }
      if (const bool.fromEnvironment('ECAD_REPORT_TIMINGS')) {
        debugPrint(
          'Event delay (us) plain=$plainGaps numbered=$numberedGaps apply=$confirmation',
        );
        for (final e in totals.entries) {
          debugPrint('Layout total (us) ${e.key}=${e.value}');
        }
        for (final e in reads.entries) {
          debugPrint('Edit with lookup (us) ${e.key}=${e.value}');
        }
        for (final e in durations.entries) {
          debugPrint('Event delay (us) ${e.key}=${e.value}');
        }
        expect([
          confirmation,
          ...plainGaps,
          ...numberedGaps,
          ...durations.values.expand((values) => values),
        ], everyElement(lessThan(100000)));
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final blocked in [false, true]) {
    testWidgets(
      blocked
          ? 'a split blocked by a caption never opens a number review'
          : 'a split keeps the insertion preview and selects the new terminal after approval',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final base = junction.scene(crossing: false);
        final sheet = base.pages.single;
        final p = base.copyWith(
          pages: [
            sheet.copyWith(
              devices: [
                for (final d in sheet.devices)
                  d.copyWith(
                    labels: DeviceLabels(
                      caption:
                          blocked && d.id == 'north'
                              ? const Vec2(0, 140)
                              : const Vec2(0, -50),
                    ),
                  ),
              ],
            ),
          ],
        );
        final engine = ProjectEngine(p)..execute([
          WireNumbering(
            p,
          ).preview(fixed: [(wireId: 'rail', number: 'TW09')]).command,
        ]);
        final app = await mountEditor(tester, engine.project);
        app.setTerminalTool({PortSide.left, PortSide.right}, strip: null);
        await tester.pumpAndSettle();
        if (blocked) {
          expect(
            app.previewWireInsertion(DeviceKind.terminal, junction.center),
            isNull,
          );
          app.placeTerminal(junction.center);
          await tester.pumpAndSettle();
          expect(find.text(l10n.wireNumberSplit), findsNothing);
          expect(app.project, same(engine.project));
          expect(app.undoHistory, isEmpty);
          return;
        }
        expect(
          app.previewWireInsertion(DeviceKind.terminal, junction.center)?.id,
          'rail',
        );
        app.placeTerminal(junction.center);
        await tester.pumpAndSettle();
        expect(app.project, same(engine.project));
        expect(
          find.text(l10n.wireNumberSplit),
          findsOneWidget,
          reason: app.status,
        );
        await tester.tap(find.widgetWithText(FilledButton, l10n.apply));
        await tester.pumpAndSettle();
        expect(app.sheet.devices, hasLength(4), reason: app.status);
        expect(app.selectedIds.single, app.sheet.devices.last.id);
        expect(
          app.project.wireNumbers!.bindings.map((v) => v.number),
          unorderedEquals(['TW09', '1']),
        );
        app.undo();
        await tester.pumpAndSettle();
        expect(app.project.sameContent(engine.project), isTrue);
      },
    );
  }
  for (final visible in [true, false]) {
    testWidgets('settings explain locked wire number visibility ($visible)', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final p = junction.scene(crossing: false);
      final engine = ProjectEngine(p)
        ..execute([WireNumbering(p).preview().command]);
      if (!visible) engine.execute([const SetWireNumberVisibility(false)]);
      engine.execute([SetSheetLocked(p.pages.single.id, true)]);
      final app = await mountEditor(tester, engine.project);
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      final item = find.widgetWithText(
        CheckedPopupMenuItem<String>,
        l10n.wireShowNumbers,
      );
      final toggle = tester.widget<CheckedPopupMenuItem<String>>(item);
      expect(toggle.enabled, isFalse);
      expect(toggle.checked, visible);
      expect(find.text(lockedSheetError(app.sheet).message), findsOneWidget);
      await tester.tap(item, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(app.project.wireNumbers!.visible, visible);
      expect(app.canUndo, isFalse);
    });
  }

  testWidgets('settings hide saved labels in a single undo step', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final p = junction.scene(crossing: false);
    final engine = ProjectEngine(p)
      ..execute([WireNumbering(p).preview().command]);
    final app = await mountEditor(tester, engine.project);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<String>, l10n.wireShowNumbers),
    );
    await tester.pumpAndSettle();
    expect(app.project.wireNumbers!.visible, isFalse);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    await tester.pumpAndSettle();
    expect(app.project.sameContent(engine.project), isTrue);
  });

  for (final manual in [true, false]) {
    testWidgets(
      'drag and reset the label without changing the route, manual=$manual',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final base = junction.scene(crossing: false, manualRail: manual);
        final issued = ProjectEngine(base)
          ..execute([WireNumbering(base).preview(prefix: 'TW').command]);
        final app = await mountEditor(tester, issued.project);
        Rect bounds() =>
            SchematicLayout(
              ProjectResolver(app.project),
              app.sheet,
            ).wireNumbers.values.single.bounds;
        Offset screen(Offset point) =>
            screenPoint(tester, app, Vec2(point.dx, point.dy));
        final start = bounds();
        final drag = await tester.startGesture(screen(start.center));
        final end = start.center + const Offset(102, 72);
        await drag.moveTo(screen(end));
        await drag.up();
        await tester.pumpAndSettle();
        expect(
          (bounds().center - end).distance,
          lessThan(.001),
          reason: app.status,
        );
        expect(app.sheet, same(base.pages.single));
        expect(app.undoHistory, hasLength(1));
        await rightClick(tester, screen(bounds().center));
        await tester.tap(find.text(l10n.resetLabel));
        await tester.pumpAndSettle();
        expect(bounds(), start);
        expect(app.project.wireNumbers!.bindings.single.offsets, isEmpty);
      },
    );
  }

  testWidgets('changing scope offers only distinct printed formats', (
    tester,
  ) async {
    final app = await _open(tester, 'en');
    await tester.tap(find.text(l10n.wireNumberSettings));
    await tester.pumpAndSettle();
    final scopes = find.byType(DropdownButtonFormField<WireNumberScope>);
    await tester.ensureVisible(scopes);
    await tester.tap(scopes);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.wireScopePotential).last);
    await tester.pumpAndSettle();
    final formats = find.byKey(const ValueKey(WireNumberScope.potentialKind));
    await tester.ensureVisible(formats);
    await tester.tap(formats);
    await tester.pumpAndSettle();
    expect(find.text(l10n.wireCounterField), findsNothing);
    final format = [l10n.wireScopePotential, l10n.wireCounterField].join(' · ');
    await tester.tap(find.text(format).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.wireApplyNumbers));
    await tester.pumpAndSettle();
    expect(app.project.wireNumbers!.series.fields, [
      WireNumberField.group,
      WireNumberField.counter,
    ]);
  });

  testWidgets('ranges, fixed labels and clearing use one confirmed edit each', (
    tester,
  ) async {
    final app = await _open(tester, 'cs');
    await _input(
      tester,
      find.byKey(const ValueKey(('wire-fixed', 'wire_coil'))),
      'R02',
    );
    await tester.tap(find.text(l10n.wireNumberSettings));
    await tester.pumpAndSettle();
    await _input(tester, _field(l10n.wireCounterRanges), '8-1');
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, l10n.wireApplyNumbers),
          )
          .onPressed,
      isNull,
    );
    await _input(tester, _field(l10n.wireCounterRanges), '1–12, 14-50');
    expect(app.canUndo, isFalse);
    await tester.tap(find.text(l10n.wireApplyNumbers));
    await tester.pumpAndSettle();
    final saved = app.project;
    expect(saved.wireNumbers!.bindings.map((b) => (b.number, b.fixed)), [
      ('R02', true),
      ('13', false),
    ]);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.project.wireNumbers, isNull);
    app.redo();
    expect(app.project.sameContent(saved), isTrue);
    app.select({'wire_coil'});
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.wireNumberPreview));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(
            find.byKey(const ValueKey(('wire-fixed', 'wire_coil'))),
          )
          .initialValue,
      'R02',
    );
    await tester.tap(find.text(l10n.wireClearNumbers));
    await tester.pumpAndSettle();
    expect(find.text(l10n.wireClearWarning), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.wireClearNumbers));
    await tester.pumpAndSettle();
    expect(app.project.wireNumbers, isNull);
    app.undo();
    expect(app.project.sameContent(saved), isTrue);
  });

  testWidgets('a merge shows both bindings and can release the discarded one', (
    tester,
  ) async {
    final p = terminalProject(const {
      'a': Vec2(200, 100),
      'b': Vec2(200, 250),
      'c': Vec2(200, 400),
    });
    final numbers = WireNumbering(p);
    final engine = ProjectEngine(p)..execute([
      numbers
          .preview(
            fixed: [
              (wireId: numbers.targets.first.firstWireId, number: 'FIX77'),
            ],
          )
          .command,
    ]);
    final saved = engine.project;
    final app = await mountEditor(tester, saved);
    expect(
      app.executeEdit([
        DeleteDevices('sheet', {'b'}),
      ], () => l10n.wireRemoved),
      isFalse,
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.wireNumberMerge), findsOneWidget);
    expect(find.textContaining('FIX77 ·'), findsWidgets);
    expect(find.textContaining('1 ·'), findsWidgets);
    expect(app.project, same(saved));
    final release = find.byType(DropdownButtonFormField<bool>);
    await tester.ensureVisible(release);
    await tester.tap(release);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.wireNumberRelease).last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.apply));
    await tester.pumpAndSettle();
    final book = app.project.wireNumbers!;
    expect(book.bindings.single.number, 'FIX77');
    expect(book.series.reserved, isEmpty);
    app.undo();
    expect(app.project.sameContent(saved), isTrue);
  });

  testWidgets(
    'deletion asks before reserving and never replays over a newer edit',
    (tester) async {
      final app = await _open(tester, 'en');
      await tester.tap(find.text(l10n.wireApplyNumbers));
      await tester.pumpAndSettle();
      final saved = app.project;
      app.reviewNumbers =
          (review) => reviewWireNumbers(
            tester.element(find.byType(PropertiesPanel)),
            review,
          );
      bool remove() => app.executeEdit([
        DeleteWiring('sheet_control', markerIds: {'marker_a'}),
      ], () => l10n.wireRemoved);
      expect(remove(), isFalse);
      await tester.pumpAndSettle();
      expect(find.text(l10n.wireNumberDeleted), findsOneWidget);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      expect(app.project, same(saved));
      expect(remove(), isFalse);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.apply));
      await tester.pumpAndSettle();
      expect(app.project.wireNumbers!.series.reserved, ['1']);
      expect(app.undoHistory, hasLength(2));
      app.undo();
      expect(app.project.sameContent(saved), isTrue);
      final wait = Completer<void>();
      app.reviewNumbers = (review) async {
        await wait.future;
        return review.approve([0]);
      };
      expect(remove(), isFalse);
      app.saveComponent(
        app.project.components.first.copyWith(description: 'Changed'),
      );
      final updated = app.project;
      wait.complete();
      await tester.pumpAndSettle();
      expect(app.project, same(updated));
      expect(app.project.wireNumbers!.series.reserved, isEmpty);
    },
  );

  test(
    'wire text on a locked sheet stays put when two paired runs exchange order elsewhere',
    () {
      for (final moved in [0, 1]) {
        final links = [
          for (final n in [0, 1])
            ContinuationLink(
              id: 'l$n',
              label: 'Line $n',
              mode: ContinuationMode.pairs,
            ),
        ];
        final p = syntheticProject(
          id: 'twin',
          name: 'Twin',
          pages: [
            for (final s in [0, 1])
              Sheet(
                id: 's$s',
                name: 'Twin',
                number: '$s',
                showFrame: false,
                devices: [
                  for (final n in [0, 1])
                    block(
                      'd${s}_$n',
                      Vec2(100, 150 + n * 250.0),
                      PortSide.right,
                    ),
                ],
                continuations: [
                  for (final n in [0, 1])
                    ContinuationMarker(
                      id: 'm${s}_$n',
                      linkId: links[n].id,
                      pairGroup: 'ends',
                      position: Vec2(520, 150 + n * 250.0),
                      direction: PortSide.left,
                    ),
                ],
                wires: [
                  for (final n in [0, 1])
                    Wire(
                      id: 'w${s}_$n',
                      from: TerminalRef(deviceId: 'd${s}_$n', portId: 'port'),
                      to: ContinuationRef(markerId: 'm${s}_$n'),
                    ),
                ],
              ),
          ],
        ).copyWith(continuationLinks: links);
        final engine = ProjectEngine(p)
          ..execute([WireNumbering(p).preview(prefix: 'TW').command]);
        SchematicLayout scene() => SchematicLayout(
          ProjectResolver(engine.project),
          engine.project.pages.last,
        );
        final initial = scene();
        final layout = initial.wireNumbers;
        final label = initial.labels
            .query(layout['w1_$moved']!.bounds)
            .singleWhere((l) => l.part == LabelPart.wireNumber);
        engine.execute([
          label.move(
            engine.project.pages.last,
            layout['w1_${1 - moved}']!.bounds.center,
          ),
        ]);
        engine.execute([const SetSheetLocked('s1', true)]);
        final locked = engine.project.pages.last;
        final exporter = ProjectExportService();
        String drawing() => exporter.svg(engine.project, sheetId: 's1');
        final reference = drawing();
        final original = scene().wireNumbers;
        void check() {
          expect(engine.project.pages.last, same(locked));
          final next = scene().wireNumbers;
          expect(next['w1_0']!.bounds.overlaps(next['w1_1']!.bounds), isFalse);
          for (final key in original.keys) {
            expect(next[key]!.text, original[key]!.text);
            expect(next[key]!.bounds, original[key]!.bounds);
          }
          expect(drawing() == reference, isTrue);
        }

        check();
        final peer = engine.project.pages.first;
        engine.execute([
          UpdateSheet(
            peer.copyWith(
              devices: [
                peer.devices.first.copyWith(position: const Vec2(100, 620)),
                peer.devices.last,
              ],
              continuations: [
                peer.continuations.first.copyWith(
                  position: const Vec2(520, 620),
                ),
                peer.continuations.last,
              ],
            ),
          ),
        ]);
        check();
        engine.undo();
        check();
        engine.redo();
        check();
      }
    },
  );

  for (final (full, printable) in [
    (false, true),
    (false, false),
    (true, true),
    (true, false),
  ]) {
    test(
      'wire text stays on paper and warns about printable obstacles, full=$full printable=$printable',
      () async {
        final p = junction.scene(crossing: false);
        final sheet = p.pages.single.copyWith(showFrame: false);
        final paper = schematicContent(p, sheet);
        final width =
            full
                ? paper.width
                : printable
                ? 68.0
                : 340.0;
        final x =
            full
                ? paper.left
                : printable
                ? 266.0
                : 84.0;
        final bar = DrawingElement(
          id: 'bar',
          layerId: 'notes',
          kind: DrawingKind.path,
          position: Vec2(x, paper.top),
          width: width,
          height: paper.height,
          fill: '#d8d8d8',
          path: [
            PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
            PathSegment(verb: PathVerb.lineTo, points: [Vec2(width, 0)]),
            PathSegment(
              verb: PathVerb.lineTo,
              points: [Vec2(width, paper.height)],
            ),
            PathSegment(verb: PathVerb.lineTo, points: [Vec2(0, paper.height)]),
            PathSegment(verb: PathVerb.close),
          ],
        );
        final source = p.copyWith(
          pages: [
            sheet.copyWith(
              graphics: [bar],
              drawingLayers: [
                DrawingLayer(id: 'notes', name: 'Notes', printable: printable),
              ],
            ),
          ],
        );
        final engine = ProjectEngine(source)..execute([
          WireNumbering(
            source,
          ).preview(fixed: [(wireId: 'rail', number: 'TW09')]).command,
        ]);
        final project = engine.project;
        final layout = SchematicLayout(
          ProjectResolver(project),
          project.pages.single,
        );
        final bounds = layout.wireNumbers.values.single.bounds;
        expect(paper.intersect(bounds), bounds);
        final exporter = ProjectExportService();
        if (full) expect(layout.unplacedWireNumbers, contains('rail'));
        final page = layoutDocument(project).pages.single;
        expect(page.layoutError, isNull);
        final warnings = page.readability.where(
          (issue) => issue.kind == ReadabilityKind.wireNumber,
        );
        if (full && printable) {
          expect(warnings.single.severity, DiagnosticSeverity.warning);
          expect(warnings.single.item, 'rail');
          expect(
            page.diagnostics,
            contains(
              l10n.wireNumberNoSpace(
                fullPageDesignation(sheet),
                'rail',
                'TW09',
              ),
            ),
          );
        } else {
          expect(warnings, isEmpty);
        }
        if (!full) {
          expect(layout.unplacedWireNumbers, isEmpty);
          expect(bounds.right <= x || bounds.left >= x + width, isTrue);
        }
        Future<void> checkOutput(
          EcadProject current, {
          required bool visible,
          Rect? expected,
        }) async {
          final svg = exporter.svg(current);
          expect(svg.contains('>TW09</text>'), visible);
          if (expected != null) {
            final match =
                RegExp('data-wire-number="rail" x="([^"]+)"').firstMatch(svg)!;
            expect(
              double.parse(match[1]!.split(' ').first),
              closeTo(expected.left, .01),
            );
          }
          if (!kIsWeb && Platform.environment['ECAD_PDF_PYTHON'] != null) {
            final text = await pdfText(
              await exporter.pdf(current),
              Platform.environment['ECAD_PDF_PYTHON']!,
            );
            expect(text.contains('TW09'), visible);
          }
        }

        await checkOutput(project, visible: !full || !printable);
        if (!full && !printable) {
          SchematicLayout scene(EcadProject p, {bool printing = false}) =>
              SchematicLayout(
                ProjectResolver(p),
                p.pages.single,
                printing: printing,
              );
          final screen = scene(project);
          final original = screen.wireNumbers['rail']!.bounds;
          final automatic =
              scene(project, printing: true).wireNumbers['rail']!.bounds;
          expect(original.center.dx, greaterThan(automatic.center.dx + 100));
          final label = screen.labels
              .query(original)
              .singleWhere((l) => l.part == LabelPart.wireNumber);
          expect(label.hasAnchor(sheet), isFalse);
          const target = Offset(46.5, 180);
          engine.execute([label.move(sheet, target)]);
          final moved = engine.project;
          final rect = scene(moved).wireNumbers['rail']!.bounds;
          expect(rect.center, target);
          expect(
            scene(moved, printing: true).wireNumbers['rail']!.bounds,
            rect,
          );
          expect(
            moved.wireNumbers!.bindings.single.offsets['rail'],
            const Vec2(-253.5, -60),
          );
          await checkOutput(moved, visible: true, expected: rect);
          for (final (center, kind) in [
            (const Offset(-50, 180), ReadabilityKind.wireNumberOutside),
            (const Offset(300, 240), ReadabilityKind.wireNumber),
          ]) {
            engine.execute([
              EcadCommand.fromJson(label.move(sheet, center).toJson()),
            ]);
            final outside = engine.project;
            expect(scene(outside).wireNumbers['rail']!.bounds.center, center);
            final diagnostic = layoutDocument(outside).pages.single.readability
                .singleWhere((issue) => issue.kind == kind);
            expect(diagnostic.item, 'rail');
            expect(
              diagnostic.message,
              allOf(
                contains('rail'),
                contains('TW09'),
                contains(fullPageDesignation(sheet)),
              ),
            );
            await checkOutput(outside, visible: false);
            expect(engine.undo(), isTrue);
            expect(engine.project.sameContent(moved), isTrue);
          }
          engine.execute([
            EcadCommand.fromJson(label.move(sheet, null).toJson()),
          ]);
          expect(scene(engine.project).wireNumbers['rail']!.bounds, original);
        }
      },
    );
  }
  test(
    'paired wires print twice, move independently and hide together',
    () async {
      final p = DemoProject.create();
      final engine = ProjectEngine(p)..execute([
        UpdateContinuationLink(
          p.continuationLinks.first.copyWith(mode: ContinuationMode.pairs),
        ),
        for (final page in p.pages.take(2))
          UpdateContinuationMarker(
            page.id,
            page.continuations
                .firstWhere((m) => m.linkId == 'link_signal')
                .copyWith(pairGroup: 'pair'),
          ),
      ]);
      engine.execute([
        WireNumbering(
          engine.project,
        ).preview(fixed: [(wireId: 'wire_coil', number: 'TW09')]).command,
      ]);
      final exporter = ProjectExportService();
      SchematicLayout layout(int i) => SchematicLayout(
        ProjectResolver(engine.project),
        engine.project.pages[i],
      );
      SchematicLabel label(int i) {
        final scene = layout(i);
        final line = scene.wireNumbers.values.single;
        expect(line.text, 'TW09');
        return scene.labels
            .query(line.bounds)
            .singleWhere((l) => l.part == LabelPart.wireNumber);
      }

      final first = label(0), second = label(1);
      for (final page in engine.project.pages.take(2)) {
        final svg = exporter.svg(engine.project, sheetId: page.id);
        expect(svg, contains('data-wire-number='));
        expect(svg, contains('>TW09</text>'));
      }
      if (!kIsWeb) {
        final pdf = await exporter.pdf(engine.project);
        expect(pdf, isNotEmpty);
        if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
          expect('TW09'.allMatches(await pdfText(pdf, python)), hasLength(2));
        }
      }
      final center = first.bounds.center + const Offset(5, -9);
      engine.execute([first.move(engine.project.pages.first, center)]);
      expect(label(0).bounds.center, center);
      expect(label(1).bounds, second.bounds);
      expect(label(0).hasAnchor(engine.project.pages.first), isTrue);
      engine.execute([label(0).move(engine.project.pages.first, null)]);
      expect(label(0).bounds, first.bounds);
      engine.execute([const SetWireNumberVisibility(false)]);
      for (final i in [0, 1]) {
        expect(layout(i).wireNumbers, isEmpty);
        expect(
          exporter.svg(engine.project, sheetId: engine.project.pages[i].id),
          isNot(contains('data-wire-number=')),
        );
      }
      expect(engine.project.wireNumbers!.bindings.single.number, 'TW09');
      engine.undo();
      expect(label(0).bounds, first.bounds);
    },
  );

  for (final language in ['cs', 'en']) {
    testWidgets(
      'a fixed number preempts the series and closing discards it ($language)',
      (tester) async {
        final app = await _open(tester, language);
        final original = app.project;
        expect(find.text(l10n.wireNumberHint), findsOneWidget);
        await _input(tester, _field(l10n.wireNumberPrefix), 'W');
        await _input(tester, _field(l10n.wireNumberDigits), '3');
        await _input(tester, _field(l10n.sheetStart), '10');
        await _input(tester, _field(l10n.sheetStep), '10');
        final reserved = _field(l10n.wireNumberReserved);
        await _input(tester, reserved, 'W020, W050');
        expect(find.text('W010'), findsOneWidget);
        expect(find.text('W030'), findsOneWidget);
        final fixed = find.byKey(
          const ValueKey(('wire-fixed', 'wire_contact')),
        );
        await _input(tester, fixed, 'W010');
        expect(
          tester.getTopLeft(find.text('W030')).dy,
          lessThan(tester.getTopLeft(fixed).dy),
        );
        await _input(tester, reserved, 'W010');
        expect(
          find.text(Msg.wireNumberInUse('W010').render(language)),
          findsOneWidget,
        );
        expect(find.text('W030'), findsNothing);
        await _input(tester, fixed, '');
        expect(find.text('W020'), findsOneWidget);
        expect(find.text('W030'), findsOneWidget);
        await tester.tap(find.text(l10n.close));
        await tester.pumpAndSettle();
        expect(app.project, same(original));
        expect(app.canUndo, isFalse);
        await tester.tap(find.text(l10n.wireNumberPreview));
        await tester.pumpAndSettle();
        expect(find.text('W020'), findsNothing);
        expect(
          tester
              .widget<TextField>(_field(l10n.wireNumberPrefix))
              .controller!
              .text,
          isEmpty,
        );
      },
    );
  }

  testWidgets(
    'the selected run stays first without renumbering and changes invalidate the dialog',
    (tester) async {
      final app = await _open(tester, 'en', second: true);
      final first = find.byKey(const ValueKey(('wire-fixed', 'wire_coil')));
      final second = find.byKey(const ValueKey(('wire-fixed', 'wire_contact')));
      await _input(tester, _field(l10n.wireNumberPrefix), 'K');
      expect(
        tester.getTopLeft(second).dy,
        lessThan(tester.getTopLeft(first).dy),
      );
      expect(
        tester.getTopLeft(find.text('K2')).dy,
        lessThan(tester.getTopLeft(find.text('K1')).dy),
      );
      await tester.enterText(first, 'R8');
      app.saveComponent(
        app.project.components.first.copyWith(description: 'Changed'),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text(l10n.numberingOutdated), findsOneWidget);
      expect(first, findsNothing);
      expect(find.text('K2'), findsNothing);
      await tester.tap(find.text(l10n.close));
      await tester.pumpAndSettle();
      expect(app.undoHistory, hasLength(1));
    },
  );
}
