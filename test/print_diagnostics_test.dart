// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/layout_diagnostics.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';

import 'package:open_ecad/widgets/export_dialog.dart';

import 'print_pixels.dart';

EcadProject _framed({double inset = .25}) {
  final template = FrameTemplates.builtin.copyWith(
    titleBlock: FrameTitleBlock(
      widthMm: 180,
      heightMm: 36,
      fields: [
        FrameField(
          id: 'identity',
          rectMm: RectMm(x: inset, y: 2, width: 96, height: 14),
          text: 'I 7\nI 8',
        ),
      ],
    ),
  );
  final sheet = Sheet(
    id: 'sample',
    name: 'Single',
    number: '42',
    paperSizeMm: SizeMm.a4Landscape,
  );
  final transform = SheetTransform(sheet);
  final drawing = sheet.copyWith(
    graphics: [
      DrawingElement(
        id: 'margin',
        kind: DrawingKind.text,
        position: transform.fromPaperMm(Vec2(10 + inset, 34)),
        width: 30,
        height: 22,
        text: 'Note\nTwo',
      ),
    ],
  );
  return EcadProject(
    id: 'test',
    name: 'Frame',
    frameTemplates: [template],
    pages: [drawing],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final language in ['cs', 'en']) {
    test(
      'frame fields and fixed notes use the actual printed width ($language)',
      () async {
        final previous = Languages.current;
        addTearDown(() => Languages.current = previous);
        Languages.current = language;
        final p = _framed().copyWith(documentLanguage: language);
        for (final width in [0.0, ...ExportOptions.minimumWidthsMm, .51, .61]) {
          final options = ExportOptions(minimumWidthMm: width);
          final page = layoutDocument(p, options: options).pages.single;
          final fields = page.frame.lines.where(
            (l) => page.frame.source.texts[l.slotIndex].id == 'identity',
          );
          expect(fields.map((l) => l.text), ['I 7', 'I 8']);
          final issues = page.readability.where(
            (i) => i.kind == ReadabilityKind.frameLine,
          );
          expect(
            issues.map((i) => i.item),
            unorderedEquals(width >= .61 ? ['margin'] : <String>[]),
            reason: '$width',
          );
          for (final id in ['margin', 'identity']) {
            final message = l10n.sheet(
              '42',
              l10n.printOmission(l10n.textOnFrameLine(id)),
            );
            expect(
              page.diagnostics.where((m) => m == message),
              hasLength(width >= .61 && id == 'margin' ? 1 : 0),
            );
          }
          if (width != .50 && width != .70) continue;
          final service = ProjectExportService();
          final svg = service.svg(p, options: options);
          final pdf = await service.pdf(p, options: options);
          for (final line in ['I 7', 'I 8', 'Note', 'Two']) {
            final visible = width == .50 || line.startsWith('I');
            expect(
              svg,
              visible
                  ? contains('>$line</text>')
                  : isNot(contains('>$line</text>')),
            );
          }
          if (width == .50 && Platform.environment['ECAD_PDF_PYTHON'] != null) {
            List<double> bounds(Rect r) => [
              for (final v in [r.left, r.top, r.right, r.bottom]) v * 72 / 25.4,
            ];
            await checkPrintPixels(
              pdf: pdf,
              svg: svg,
              pages: [
                {
                  'rows': [
                    for (final field in fields)
                      [field.text, bounds(field.boundsMm)],
                  ],
                },
              ],
            );
          }
        }
      },
    );
  }

  test('a short row and an empty row leave the rest of the note free', () {
    final p = _framed();
    final sheet = p.pages.single;
    final label = DrawingElement(
      id: 'fixed',
      kind: DrawingKind.text,
      position: const Vec2(250, 250),
      width: 120,
      height: 42,
      text: 'Wide heading\nI\n',
    );
    final stroke = DrawingElement(
      id: 'rule',
      kind: DrawingKind.path,
      position: const Vec2(340, 271),
      stroke: '#000000',
      width: 1,
      height: 14,
      path: [
        PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
        PathSegment(verb: PathVerb.lineTo, points: [const Vec2(0, 14)]),
      ],
    );
    List<ReadabilityIssue> lines(double x) {
      final actual = p.copyWith(
        pages: [
          sheet.copyWith(
            graphics: [label, stroke.copyWith(position: Vec2(x, 271))],
          ),
        ],
      );
      return layoutDocument(
            actual,
            options: const ExportOptions(minimumWidthMm: .7),
          ).pages.single.readability
          .where((i) => i.kind == ReadabilityKind.line)
          .toList();
    }

    expect(lines(340), isEmpty);
    expect(lines(251).single.item, 'fixed');
  });
  testWidgets(
    'a selection keeps its warning summary beside the confirmation at 960 x 640',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final project = _framed(inset: .1);
      final on = project.pages.single;
      final clean = Sheet(
        id: 'empty',
        number: '43',
        name: 'Blank',
        frame: const FrameChoice.none(),
      );
      final source = project.copyWith(pages: [on, clean]);
      ExportOptions? accepted;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      accepted = await showDialog<ExportOptions>(
                        context: context,
                        builder:
                            (_) => ExportDialog(
                              project: source,
                              current: on,
                              pdf: true,
                            ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        final hit = find.text(label).last;
        await tester.ensureVisible(hit);
        await tester.tap(hit);
        await tester.pumpAndSettle();
      }

      await tap('Open');
      await tap(l10n.exportOriginalWidth);
      await tap(l10n.exportWidthMm(localDecimal('0.70')));
      await tap(l10n.exportAll);
      await tap(l10n.exportChoose);
      final confirm = find.widgetWithText(FilledButton, l10n.exportConfirm);
      final icon = find.byIcon(Icons.warning_amber_rounded);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(find.byType(TextField), '43');
      await tester.pumpAndSettle();
      expect(icon, findsNothing);
      await tester.enterText(find.byType(TextField), '42');
      await tester.pumpAndSettle();
      expect(icon.hitTestable(), findsOneWidget);
      expect(confirm.hitTestable(), findsOneWidget);
      expect(
        (tester.getCenter(icon).dy - tester.getCenter(confirm).dy).abs(),
        lessThan(16),
      );
      expect(
        find.textContaining(l10n.layoutWarnings).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(icon);
      await tester.pumpAndSettle();
      for (final id in ['margin', 'identity']) {
        expect(
          find.textContaining(
            l10n.sheet('42', l10n.printOmission(l10n.textOnFrameLine(id))),
          ),
          findsOneWidget,
        );
      }
      await tap(l10n.close);
      await tap(l10n.exportConfirm);
      final result = accepted! as ExportPreview;
      expect(result.sheetIds, {'sample'});
      expect(result.minimumWidthMm, .70);
      expect(result.warnings, result.layout.firstPageFor('sample').diagnostics);
      layoutDocument(source, options: const ExportOptions(minimumWidthMm: .35));
      expect(layoutDocument(source, options: result), same(result.layout));
      expect(
        prepareExportLayout(source, options: result).last,
        same(result.layout),
      );
      expect(
        ProjectExportService().svg(source, options: result),
        isNot(contains('data-sheet="empty"')),
      );
      expect(
        await tester.runAsync(
          () => ProjectExportService().pdf(source, options: result),
        ),
        isNotEmpty,
      );
    },
  );

  test(
    'cancelled print settings leave no unfinished diagnostics in the cache',
    () async {
      final p = _dense();
      var checks = 0;
      const narrow = ExportOptions(minimumWidthMm: .25);
      final superseded = await ExportPreview.prepare(
        p,
        narrow,
        cancelled: () => ++checks > 2,
      );
      expect(superseded, isNull);
      expect(checks, 3);
      final original = await _responsivePreview(p, const ExportOptions());
      final wide = await _responsivePreview(
        p,
        const ExportOptions(minimumWidthMm: .50),
      );
      for (final page in wide.layout.pages) {
        expect(page.schematic.terminals, hasLength(1001));
        expect(page.minimumWidthMm, .50);
      }
      expect(original.layout, isNot(same(wide.layout)));
      final restored = await ExportPreview.prepare(
        p,
        narrow,
        cancelled: () => false,
      );
      expect(restored!.layout.pages.first.schematic.terminals, hasLength(1001));
    },
  );

  testWidgets(
    'switching project closes the active export route during preparation',
    (tester) async {
      final app = EditorController(
        initialProject: _dense(),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => TextButton(
                    onPressed: () => showExportDialog(context, app, pdf: true),
                    child: const Text('Print'),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Print'));
      await tester.pump();
      await tester.pump();
      final confirm = find.widgetWithText(FilledButton, l10n.exportConfirm);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      app.newProject();
      await tester.pumpAndSettle();
      expect(confirm, findsNothing);
      expect(find.byType(ExportDialog), findsNothing);
      expect(find.text('Print'), findsOneWidget);
    },
  );

  testWidgets('only the most recent request can enable confirmation', (
    tester,
  ) async {
    final source = _framed();
    Widget dialog(EcadProject project) => MaterialApp(
      home: Scaffold(
        body: ExportDialog(
          project: project,
          current: project.pages.first,
          pdf: true,
        ),
      ),
    );
    await tester.pumpWidget(dialog(source));
    final confirm = find.widgetWithText(FilledButton, l10n.exportConfirm);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    final choice = tester.widget<DropdownButton<double>>(
      find.byType(DropdownButton<double>),
    );
    choice.onChanged!(.7);
    choice.onChanged!(.35);
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    expect(find.byType(LayoutDiagnostics), findsOneWidget);
    final messages =
        tester
            .widget<LayoutDiagnostics>(find.byType(LayoutDiagnostics))
            .messages;
    expect(
      messages,
      layoutDocument(
        source,
        options: const ExportOptions(minimumWidthMm: .35),
      ).pages.single.diagnostics,
    );
    choice.onChanged!(.7);
    await tester.pumpWidget(dialog(_framed(inset: 2)));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LayoutDiagnostics>(find.byType(LayoutDiagnostics))
          .messages
          .join(),
      isNot(contains('identity')),
    );
  });
}

EcadProject _dense() {
  final items = [
    for (var i = 0; i < 2002; i++)
      createTerminalComponent(
        componentId: 'part-$i',
        deviceId: 'terminal-$i',
        stripId: 'x${i ~/ 100}',
        number: '${i + 1}',
        position: Vec2(
          25 + 26.0 * (i % 1001 % 40),
          23 + 29.0 * (i % 1001 ~/ 40),
        ),
      ),
  ];
  return EcadProject(
    id: 'pair',
    name: 'Print',
    components: [for (final item in items) item.component],
    terminalStrips: [
      for (var i = 0; i <= 20; i++)
        TerminalStrip(
          id: 'x$i',
          reference: ComponentReference(localDesignation: 'X${i + 1}'),
        ),
    ],
    pages: [
      for (var n = 0; n < 2; n++)
        Sheet(
          id: 'page$n',
          number: '${n + 1}',
          name: 'Dense',
          paperSizeMm: SizeMm.a4Landscape,
          frame: const FrameChoice.none(),
          devices: [
            for (final item in items.skip(n * 1001).take(1001)) item.device,
          ],
        ),
    ],
  );
}

Future<ExportPreview> _responsivePreview(
  EcadProject source,
  ExportOptions options,
) async {
  var ticks = 0;
  final tick = Timer.periodic(const Duration(milliseconds: 4), (_) => ticks++);
  try {
    final result = await ExportPreview.prepare(
      source,
      options,
      cancelled: () => false,
    );
    expect(ticks, greaterThan(2));
    return result!;
  } finally {
    tick.cancel();
  }
}
