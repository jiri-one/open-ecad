// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/theme.dart';
import 'package:open_ecad/editor/schematic_canvas.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/report_batch_native.dart'
    if (dart.library.js_interop) 'package:open_ecad/services/report_batch_browser.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'package:open_ecad/widgets/sheet_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'page_navigation_test.dart' show mount;

EcadProject _project(String language) {
  final demo = DemoProject.create(language: language);
  final terminal = createTerminalComponent(
    componentId: 'clamp',
    deviceId: 'pin',
    stripId: 'strip',
    number: '7',
    position: const Vec2(700, 300),
  );
  final harness = HarnessIndex(demo).select('H1', ['wire_coil']);
  return demo.copyWith(
    harnesses: [
      harness.copyWith(
        branches: [
          harness.branches.first.copyWith(
            parts: const [
              HarnessPart(HarnessPartKind.braid, 'article_material'),
            ],
          ),
          harness.branches.last,
        ],
      ),
    ],
    terminalStrips: [
      TerminalStrip(
        id: 'strip',
        reference: ComponentReference(localDesignation: 'X1'),
      ),
    ],
    components: [
      for (final c in demo.components)
        if (c.id == 'material_run')
          c.copyWith(
            description: 'Lead, "Lab"',
            designation: '-W4',
            cable: const CableSpec(type: 'Control', coreCount: 3),
          )
        else
          c,
      terminal.component,
    ],
    pages: [
      ...demo.pages.take(3),
      Sheet(
        id: 'contacts',
        number: '04',
        name: 'Contacts',
        devices: [terminal.device],
      ),
      for (final (i, kind) in BomReportKind.wiringReports.indexed)
        Sheet(
          id: 'r$i',
          name: 'Rows $i',
          number: 'R$i',
          type: SheetType.billOfMaterials,
          paperSizeMm: SizeMm.a4Landscape,
          report: BomTableSpec(kind: kind),
        ),
    ],
  );
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

class _ReportFile extends ProjectPersistence {
  final saved = <String>[];
  @override
  Future<String?> saveBytes(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
    required String extension,
  }) async {
    expect(extension, 'csv');
    expect(mimeType, 'text/csv');
    saved.add(utf8.decode(bytes));
    return fileName;
  }
}

EcadProject _book([int count = 300]) => EcadProject(
  id: 'book',
  name: 'Large',
  continuationLinks: [
    for (var i = 0; i < 16; i++) ContinuationLink(id: 'l$i', label: 'L$i'),
  ],
  pages: [
    for (var i = 0; i < count; i++)
      Sheet(
        id: 'diagram$i',
        number: 'S$i',
        name: 'Diagram',
        continuations: [
          for (var j = 0; j < 16; j++)
            ContinuationMarker(
              id: 'm${i}_$j',
              linkId: 'l$j',
              position: Vec2(100 + (j % 2) * 350.0, 100 + (j ~/ 2) * 60.0),
            ),
        ],
        wires: [
          for (var j = 0; j < 16; j += 2)
            Wire(
              id: 'w${i}_$j',
              from: ContinuationRef(markerId: 'm${i}_$j'),
              to: ContinuationRef(markerId: 'm${i}_${j + 1}'),
            ),
        ],
      ),
    Sheet(
      id: 'wiring',
      number: 'R',
      name: 'Wiring',
      type: SheetType.billOfMaterials,
      report: const BomTableSpec(kind: BomReportKind.wiring),
    ),
  ],
);

EcadProject _supply({bool bridge = false}) {
  final parts = [
    for (var i = 0; i < 2400; i++)
      if (bridge && i < 2)
        createTerminalComponent(
          componentId: 'load$i',
          deviceId: 'view$i',
          stripId: 'strip',
          number: '${i + 1}',
          kind: DeviceKind.termN,
          position: Vec2(495, 100 + i * 60.0),
        )
      else
        createBuiltinComponent(
          componentId: 'load$i',
          deviceId: 'view$i',
          designation: '-XP${i + 1}',
          kind: DeviceKind.plugM,
          position: Vec2(495, 100 + (i % 8) * 60.0),
        ),
  ];
  BridgeEnd terminal(int index) {
    final c = parts[index].component;
    return BridgeEnd(c.id, c.electrical!.terminals.single.id);
  }

  final sheets = <Sheet>[];
  for (var start = 0; start < parts.length; start += 8) {
    final devices = parts.getRange(start, start + 8).map((part) => part.device);
    sheets.add(
      Sheet(
        id: 's$start',
        name: 'Supply',
        number: 'S${start ~/ 8}',
        devices: devices.toList(),
        continuations: [
          for (final device in devices)
            ContinuationMarker(
              id: 'm${device.id}',
              linkId: 'supply',
              position: Vec2(100, device.position.y),
              direction: PortSide.right,
              glyph:
                  identical(device, parts.first.device)
                      ? ContinuationGlyph.potential
                      : ContinuationGlyph.arrow,
            ),
        ],
        wires: [
          for (final device in devices)
            Wire(
              id: 'w${device.id}',
              from: ContinuationRef(markerId: 'm${device.id}'),
              to: TerminalRef(
                deviceId: device.id,
                portId: geometryFor(device).ports.first.id,
              ),
            ),
        ],
      ),
    );
  }
  return EcadProject(
    id: 'supplyBook',
    name: 'Supply',
    terminalStrips: [
      if (bridge)
        TerminalStrip(
          id: 'strip',
          reference: ComponentReference(localDesignation: 'X1'),
        ),
    ],
    electricalLinks: ElectricalLinks(
      bridges: [if (bridge) TerminalBridge(terminal(0), terminal(1))],
    ),
    components: [for (final part in parts) part.component],
    continuationLinks: const [ContinuationLink(id: 'supply', label: '24 V')],
    pages: [
      ...sheets,
      Sheet(
        id: 'report',
        number: 'R',
        name: 'Supply',
        type: SheetType.billOfMaterials,
        report: const BomTableSpec(kind: BomReportKind.potentials),
      ),
    ],
  );
}

Future<void> _responsive(String label, Future<void> Function() work) async {
  final clock = Stopwatch()..start();
  int? first;
  Timer.run(() => first = clock.elapsedMicroseconds);
  var last = 0, gap = 0, events = 0;
  void sample() {
    final now = clock.elapsedMicroseconds;
    if (now - last > gap) gap = now - last;
    last = now;
  }

  final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
    events++;
    sample();
  });
  try {
    await work();
    sample();
    expect(first, isNotNull, reason: label);
    if (const bool.fromEnvironment('ECAD_REPORT_TIMINGS')) {
      debugPrint(
        '$label max gap ${gap / 1000}ms, first ${first! / 1000}ms, ${clock.elapsedMilliseconds}ms total, $events events',
      );
      final limit = label == 'drawing' || label == 'template' ? 100000 : 125000;
      expect(gap, lessThan(limit));
    }
  } finally {
    timer.cancel();
  }
}

void main() {
  test(
    'CSV action saves the current report only and leaves the document intact',
    () async {
      final files = _ReportFile();
      final p = _project('cs');
      final app = EditorController(
        initialProject: p,
        persistence: files,
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      expect(app.canExportReport, isFalse);
      await app.exportReportCsv();
      expect(files.saved, isEmpty);
      for (final s in p.pages.where((s) => s.report != null)) {
        app.setSheet(s.id);
        expect(app.canExportReport, isTrue);
        await app.exportReportCsv();
        expect(files.saved.last, app.exporter.csv(p, sheetId: s.id));
      }
      expect(files.saved, hasLength(BomReportKind.wiringReports.length));
      expect(app.project, same(p));
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) setUpAll(ExportFonts.load);

  test(
    'a 300-sheet drawing prepares addresses before its first layout',
    () async {
      final book = _supply();
      final project = book.copyWith(pages: book.pages.take(300).toList());
      for (final p in [project, project.copyWith(revision: 1)]) {
        final resolver = ProjectResolver(p);
        expect(resolver.addressesReady, isFalse);
        final watch = Stopwatch();
        final slices = <int>[];
        var longest = 0, registry = 0, layoutMax = 0;
        void sample() {
          final elapsed = watch.elapsedMicroseconds;
          if (resolver.addressesReady) {
            if (elapsed > layoutMax) layoutMax = elapsed;
          } else if (elapsed > registry) {
            registry = elapsed;
          }
          if (elapsed > longest) longest = elapsed;
          slices.add(elapsed);
        }

        await _responsive('drawing', () async {
          watch.start();
          await prepareDrawing(
            p,
            p.pages.first,
            current: () => true,
            yieldControl: () async {
              sample();
              await nextReportBatch();
              watch.reset();
            },
          );
          sample();
          expect(resolver.addressesReady, isTrue);
          watch.reset();
          final layout = SchematicLayout(resolver, p.pages.first);
          final elapsed = watch.elapsedMicroseconds;
          expect(layout.ports, hasLength(8));
          expect(layout.ports['view0']!.single.port.address, '-XP1:1');
          expect(prepareDrawing(p, p.pages.first, current: () => true), isNull);
          if (const bool.fromEnvironment('ECAD_REPORT_TIMINGS')) {
            slices.sort();
            final slow = slices.where((s) => s > 16000);
            final p95 = slices[(slices.length * .95).ceil() - 1];
            debugPrint(
              'Drawing ${p.revision}, registry ${registry / 1000}ms, layout ${layoutMax / 1000}ms, all batches ${longest / 1000}ms across ${slices.length} batches, p95 ${p95 / 1000}ms, over 16ms ${slow.length}, layout read ${elapsed / 1000}ms',
            );
            expect(longest, lessThan(100000));
          }
        });
      }
    },
  );
  test('a 300-sheet template reuses the visible rows for CSV', () async {
    final seed = _book();
    final sheet = seed.pages.last;
    final template = ReportTemplate(
      columns: const [
        ReportColumn(ReportField.to),
        ReportColumn(ReportField.from),
      ],
      filterBy: ReportField.sheets,
      filter: '*',
      sortBy: ReportField.to,
      groupBy: ReportField.sheets,
      totals: true,
    );
    final project = seed.copyWith(
      pages: [
        ...seed.pages.take(300),
        sheet.copyWith(report: sheet.report!.copyWith(template: template)),
      ],
    );
    final editor = EditorDocument();
    addTearDown(editor.dispose);
    final ready = Completer<void>();
    await _responsive('template', () async {
      expect(editor.read(project, ready.complete), isNull);
      await ready.future;
    });
    final result = editor.read(project, () => fail('cached'))!;
    final report = result.reports[sheet.id]!;
    final rows = report.data.rows;
    expect(rows.where((r) => r.kind == ReportRowKind.item), hasLength(2400));
    expect(rows.where((r) => r.kind == ReportRowKind.subtotal), hasLength(300));
    expect(rows.last.kind, ReportRowKind.total);
    expect(
      await prepareCsvData(project, project.pages.last),
      same(report.data),
    );
  });

  test(
    'a 300-sheet edit paints its frame before report pagination and ignores superseded work',
    () async {
      final p = _book();
      final editor = EditorDocument();
      addTearDown(editor.dispose);
      final sheet = p.pages.first;
      var expired = false;
      final first = editor.page(p, sheet, () {
        expired = true;
      });
      expect(first.frame.source.texts.map((t) => t.text).join(), contains('…'));
      final changed = sheet.copyWith(
        wires: [
          sheet.wires.first.copyWith(crossSectionMm2: 2.5),
          ...sheet.wires.skip(1),
        ],
      );
      final next = p.copyWith(
        revision: 1,
        pages: [changed, ...p.pages.skip(1)],
      );
      final ready = Completer<void>();
      await _responsive('layout', () async {
        final live = editor.page(next, changed, ready.complete);
        expect(
          live.frame.source.texts.map((t) => t.text).join(),
          contains('…'),
        );
        await Future<void>.delayed(Duration.zero);
        expect(ready.isCompleted, isFalse);
        await ready.future;
      });
      expect(expired, isFalse);
      final result = editor.read(next, () => fail('already prepared'))!;
      final report = result.reports['wiring']!;
      expect(report.data.rows, hasLength(2400));
      expect(
        report.data.rows.first.cells[4],
        Languages.decimal('2.5', next.documentLanguage),
      );
      final finalPage = editor.page(next, changed, () => fail('cached'));
      expect(finalPage, same(result.firstPageFor('diagram0')));
      expect(
        finalPage.frame.source.texts.map((t) => t.text).join(),
        contains('1 / ${result.pages.length}'),
      );
      expect(report.pages.length, greaterThan(1));
      expect(await prepareCsvData(next, next.pages.last), same(report.data));
      final files = _ReportFile();
      final app = EditorController(
        initialProject: next,
        persistence: files,
        autosaveEnabled: false,
      )..setSheet('wiring');
      addTearDown(app.dispose);
      await _responsive('csv', () async {
        final export = app.exportReportCsv();
        app.setSheet('diagram0');
        await export;
      });
      expect(
        files.saved.single,
        reportCsv(report.data.columns, report.data.rows),
      );
    },
  );

  for (final bridge in [false, true]) {
    test(
      'a 300-sheet potential with 2400 pins yields within its only row, bridge=$bridge',
      () async {
        final project = _supply(bridge: bridge);
        final editor = EditorDocument();
        addTearDown(editor.dispose);
        await _responsive('supply bridge=$bridge', () async {
          final ready = Completer<void>();
          expect(editor.read(project, ready.complete), isNull);
          await ready.future;
        });
        final report =
            editor.read(project, () => fail('cached'))!.reports['report']!;
        final row = report.data.rows.single;
        expect(row.cells.first, '24 V');
        expect(row.componentIds, hasLength(2400));
        expect(row.cells[3].split(', '), hasLength(2401));
        expect(report.pages.length, greaterThan(1));
      },
      timeout: const Timeout(Duration(seconds: 120)),
    );
  }

  for (final kind in [
    BomReportKind.connectionPoints,
    BomReportKind.mountingMaterials,
  ]) {
    test('a 300-sheet ${kind.name} report yields between batches', () async {
      final p = _supply();
      final project = p.copyWith(
        components: [
          ...p.components,
          Component(
            id: 'material',
            kind: ComponentKind.material,
            description: 'Installed part',
            quantity: const Quantity.pieces(1),
          ),
        ],
        pages: [
          ...p.pages.take(300),
          p.pages.last.copyWith(report: BomTableSpec(kind: kind)),
        ],
      );
      final editor = EditorDocument();
      addTearDown(editor.dispose);
      await _responsive(kind.name, () async {
        final ready = Completer<void>();
        expect(editor.read(project, ready.complete), isNull);
        await ready.future;
      });
      final data =
          editor.read(project, () => fail('cached'))!.reports['report']!.data;
      if (kind == BomReportKind.connectionPoints) {
        expect(data.rows, hasLength(2400));
        expect(data.rows.first.cells.first, '-XP1:1');
        expect(data.rows.last.cells.first, '-XP2400:1');
      } else {
        expect(data.rows.single.cells.first, 'Installed part');
      }
      if (const bool.fromEnvironment('ECAD_REPORT_TIMINGS')) {
        final copy = project.copyWith(revision: project.revision + 1);
        for (final _ in prepareProjectValidation(copy)) {}
        final steps = prepareWiringTable(copy, kind).iterator;
        final clock = Stopwatch()..start();
        var last = 0, longest = 0;
        while (true) {
          final start = clock.elapsedMicroseconds;
          final more = steps.moveNext();
          final now = clock.elapsedMicroseconds;
          if (now - start > longest) longest = now - start;
          if (!more) break;
          if (now - last >= 5000) {
            await nextReportBatch();
            last = clock.elapsedMicroseconds;
          }
        }
        debugPrint('${kind.name} longest table step ${longest / 1000}ms');
        expect(longest, lessThan(100000));
      }
    }, timeout: const Timeout(Duration(seconds: 120)));
  }

  test('changing a 300-sheet report cancels a running table job', () async {
    final old = _book();
    final updated = old.copyWith(
      revision: 1,
      components: [
        Component(
          id: 'part',
          kind: ComponentKind.material,
          description: 'Field part',
          quantity: const Quantity.pieces(1),
        ),
      ],
      pages: [
        ...old.pages.take(300),
        old.pages.last.copyWith(
          report: const BomTableSpec(kind: BomReportKind.mountingMaterials),
        ),
      ],
    );
    final editor = EditorDocument();
    addTearDown(editor.dispose);
    expect(editor.read(old, () => fail('stale layout')), isNull);
    await Future<void>.delayed(Duration(milliseconds: kIsWeb ? 150 : 25));
    final previous = editor.tablePreparation!;
    final ready = Completer<void>();
    await _responsive('revision', () async {
      expect(editor.read(updated, ready.complete), isNull);
      expect(await previous, isFalse);
      await ready.future;
    });
    final data =
        editor.read(updated, () => fail('cached'))!.reports['wiring']!.data;
    expect(data.sourceRevision, 1);
    expect(data.rows.single.cells.first, 'Field part');
  });

  for (final closeFirst in [false, true]) {
    test(
      'a second view takes over the same report in one frame, close first=$closeFirst',
      () async {
        final project = _book();
        final drawing = EditorDocument(), report = EditorDocument();
        addTearDown(report.dispose);
        drawing.page(project, project.pages.first, () => fail('closed view'));
        await Future<void>.delayed(Duration.zero);
        final previous = drawing.tablePreparation!;
        final ready = Completer<void>();
        if (closeFirst) drawing.dispose();
        expect(report.read(project, ready.complete), isNull);
        if (!closeFirst) drawing.dispose();
        expect(await previous, isTrue);
        await ready.future;
        final data =
            report.read(project, () => fail('cached'))!.reports['wiring']!.data;
        expect(data.rows, hasLength(2400));
      },
    );
  }

  test('saveCsv claims an open report before closing its view', () async {
    final p = _book();
    final editor = EditorDocument();
    expect(editor.read(p, () => fail('closed view')), isNull);
    await Future<void>.delayed(Duration.zero);
    final previous = editor.tablePreparation!;
    final file = _ReportFile();
    final exporter = ProjectExportService(persistence: file);
    final save = exporter.saveCsv(p, sheetId: p.pages.last.id);
    editor.dispose();
    expect(await previous, isTrue);
    expect(await save, isNotNull);
    expect(file.saved.single, exporter.csv(p, sheetId: p.pages.last.id));
  });

  test('disposing the editor preserves a pending CSV reader', () async {
    final p = _book(36);
    final editor = EditorDocument();
    expect(editor.read(p, () => fail('disposed')), isNull);
    await Future<void>.delayed(Duration.zero);
    final previous = editor.tablePreparation!;
    final csv = prepareCsvData(p, p.pages.last);
    editor.dispose();
    expect(await previous, isTrue);
    final result = await csv;
    expect(result.rows, hasLength(288));
    expect(await prepareCsvData(p, p.pages.last), same(result));
  });

  testWidgets('replacing and disposing cold drawings leave no pending timers', (
    tester,
  ) async {
    final viewport = SchematicViewportController();
    addTearDown(viewport.dispose);
    for (final project in [_book(6), _book(7)]) {
      expect(ProjectResolver(project).addressesReady, isFalse);
      await tester.pumpWidget(
        MaterialApp(
          home: SchematicCanvas(
            project: project,
            sheet: project.pages.first,
            selectedIds: const {},
            mode: CanvasMode.select,
            showGrid: true,
            palette: EcadColors.forAppearance(EcadAppearance.ink).canvasPalette,
            controller: viewport,
            onSelectionChanged: (_) {},
            onMoveDevices: (_) {},
            onPlaceDevice: (_, _) {},
            onConnect: (_, _, _) {},
            onDeleteWire: (_) {},
          ),
        ),
      );
      expect(viewport.canInteract, isFalse);
    }
    // Keep virtual time frozen so teardown catches any uncancelled batch.
    await tester.pumpWidget(const SizedBox.shrink());
    expect(viewport.currentView, isNull);
  });

  testWidgets('a jump to a cold drawing waits for its first layout', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final p = _supply();
    final project = p.copyWith(
      pages: [
        Sheet(id: 'blank', number: '0', name: 'Blank'),
        ...p.pages.take(300),
      ],
    );
    final workspace = await mount(tester, project: project);
    final app = workspace.active;
    app.navigateToDevice('s0', 'view0');
    if (kIsWeb) {
      await tester.pump();
      for (var i = 0; i < 250 && !app.viewport.canInteract; i++) {
        await tester.runAsync(nextReportBatch);
        await tester.pump();
      }
    }
    await tester.pumpAndSettle();
    expect(app.sheet.id, 's0');
    expect(app.selectedIds, {'view0'});
    expect(app.viewport.deviceFocus, app.sheet.devices.first.position);
  });

  testWidgets('back restores the page once the revised report is ready', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final project = _book(130);
    layoutDocument(project);
    final workspace = await mount(tester, project: project);
    final app = workspace.active;
    workspace.openSheet(app, 'wiring');
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip(l10n.nextReportPage));
    final saved = app.viewport.currentView!;
    expect(saved.page, 1);
    workspace.openSheet(app, 'diagram0');
    await tester.pumpAndSettle();
    expect(
      app.executeEdit([
        UpdateSheet(app.sheet.copyWith(name: 'Edited')),
      ], () => 'Edit'),
      isTrue,
    );
    await tester.pump();
    app.stepView();
    await tester.pump();
    expect(app.activeSheetId, 'wiring');
    final loading = find.byType(CircularProgressIndicator);
    expect(loading, findsOneWidget);
    for (var i = 0; i < 200 && loading.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(loading, findsNothing);
    await tester.pumpAndSettle();
    expect(app.viewport.currentView?.page, saved.page);
    expect(find.textContaining(' · 2/'), findsOneWidget);
  }, skip: kIsWeb);

  for (final language in ['cs', 'en']) {
    test(
      'numbered wiring and label sheets print and export saved values in $language',
      () async {
        final original = _project(language);
        final engine = ProjectEngine(original)..execute([
          WireNumbering(original)
              .preview(
                prefix: 'K',
                fixed: [(wireId: 'wire_coil', number: 'TW09')],
              )
              .command,
        ]);
        final p = engine.project;
        final exporter = ProjectExportService();
        layoutDocument(p).requireExportable();
        for (final kind in [BomReportKind.wiring, BomReportKind.labels]) {
          final page = p.pages.singleWhere((s) => s.report?.kind == kind);
          final svg = exporter.svg(p, sheetId: page.id);
          final csv = exporter.csv(p, sheetId: page.id);
          expect(svg, contains('>TW09</text>'));
          expect(csv, contains('"TW09"'));
          if (kind == BomReportKind.wiring) {
            expect(csv, contains(Msg.reportNumberFixed.render(language)));
            expect(csv, contains(Msg.reportNumberAssigned.render(language)));
          }
          if (!kIsWeb) {
            expect(await exporter.pdf(p, sheetId: page.id), isNotEmpty);
          }
        }
      },
    );

    test(
      'wiring sheets share layout, PDF, SVG and CSV data in $language',
      () async {
        final p = _project(language);
        final previous = jsonEncode(p);
        final exporter = ProjectExportService();
        layoutDocument(p).requireExportable();
        for (final page in p.pages.where((s) => s.report != null)) {
          final kind = page.report!.kind;
          final table = buildWiringTable(p, kind);
          final title = reportKindTitle(kind, language);
          final layout = layoutReport(p, page);
          expect(table.rows, isNotEmpty, reason: kind.name);
          expect(
            layout.pages.expand((pg) => pg.texts).map((t) => t.text),
            contains(title),
          );
          expect(
            layout.pages
                .expand((pg) => pg.rowFragments)
                .where((f) => !f.continuesBefore)
                .map((f) => f.sourceKey),
            table.rows.map((r) => r.sourceKey),
          );
          final svg = exporter.svg(p, sheetId: page.id);
          expect(svg, contains('>$title</text>'));
          final csv = exporter.csv(p, sheetId: page.id);
          expect(
            csv.split('\r\n').first,
            table.columns.map((c) => '"$c"').join(','),
          );
          expect(csv.split('\r\n'), hasLength(table.rows.length + 2));
          if (kind == BomReportKind.mountingMaterials) {
            expect(csv, contains('Lead, ""Lab""'));
            expect(
              csv,
              contains(
                language == 'cs'
                    ? '"Osazeno","2,75","m"'
                    : '"Installed","2.75","m"',
              ),
            );
          }
          if (kind == BomReportKind.labels) {
            expect(csv, contains("\"'-K1\""));
            expect(svg, contains('>-K1</text>'));
          }
          if (kind == BomReportKind.terminals) {
            expect(svg, contains('>-X1:7</text>'));
            expect(
              csv,
              contains(
                language == 'cs'
                    ? '1 → Volné\n2 → Volné'
                    : '1 → Free\n2 → Free',
              ),
            );
          }
        }
        if (!kIsWeb) expect(await exporter.pdf(p), isNotEmpty);
        expect(jsonEncode(p), previous);
      },
    );
  }

  testWidgets(
    'sheet settings offer all wiring reports in one undoable edit each',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 1250);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final demo = DemoProject.create(
        language: Languages.current == 'cs' ? 'en' : 'cs',
      );
      final app = EditorController(
        initialProject: demo.copyWith(
          pages: [demo.sheetById('sheet_bom')!, ...demo.pages.take(3)],
        ),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => editSheetSettings(context, app),
                    child: const Text('Sheet'),
                  ),
            ),
          ),
        ),
      );
      for (final kind in BomReportKind.wiringReports) {
        final before = app.project;
        final count = app.undoHistory.length;
        await _tap(tester, find.text('Sheet'));
        await _tap(tester, find.byType(DropdownButtonFormField<BomReportKind>));
        await _tap(
          tester,
          find.text(reportKindTitle(kind, Languages.current)).last,
        );
        await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
        expect(find.byType(AlertDialog), findsNothing);
        expect(app.sheet.report!.kind, kind);
        expect(app.undoHistory, hasLength(count + 1));
        app.undo();
        expect(app.project.sameContent(before), isTrue);
        app.redo();
        expect(app.sheet.report!.kind, kind);
      }
    },
  );
}
