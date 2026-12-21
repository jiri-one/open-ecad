// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/report_layout.dart';
import 'package:open_ecad/widgets/report_view.dart';
import 'package:open_ecad/widgets/sheet_settings.dart';
import 'package:pdf/pdf.dart';

import 'mounting_navigation_test.dart' show navigationProject;
import 'pdf_drawing.dart';

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  Future<EditorController> openEditor(
    WidgetTester tester,
    EcadProject initial,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 1250);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final app = EditorController(
      initialProject: initial,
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
    await _tap(tester, find.text('Sheet'));
    await _tap(tester, find.text(l10n.reportTemplateEdit));
    return app;
  }

  testWidgets('sorting keeps explicit wiring columns until reset', (
    tester,
  ) async {
    final seed = DemoProject.create();
    const spec = BomTableSpec(kind: BomReportKind.wiring);
    final sheet = seed
        .sheetById('sheet_components')!
        .copyWith(
          report: spec.copyWith(
            template: ReportTemplate(columns: spec.visibleColumns(seed)),
          ),
        );
    final app = await openEditor(
      tester,
      seed.copyWith(
        pages: [sheet, ...seed.pages.where((s) => s.id != sheet.id)],
      ),
    );
    await _tap(tester, find.text(l10n.reportTemplateRules));
    await _tap(tester, find.byKey(ValueKey(l10n.reportSortBy)));
    await _tap(tester, find.text(Msg.reportTo.render()).last);
    await _tap(tester, find.text(l10n.applyToDraft));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
    expect(app.sheet.report!.template!.sortBy, ReportField.to);
    expect(
      app.executeEdit(
        [WireNumbering(app.project).preview(prefix: 'K').command],
        () => 'Number',
        expectedRevision: app.project.revision,
      ),
      isTrue,
    );
    final saved = buildReport(app.project, app.sheet);
    expect(saved.columns, hasLength(9));
    expect(saved.layout.last.field, ReportField.wireLength);
    await _tap(tester, find.text('Sheet'));
    await _tap(tester, find.text(l10n.reportTemplateEdit));
    await _tap(tester, find.text(l10n.reportTemplateReset));
    await _tap(tester, find.text(l10n.applyToDraft));
    await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
    final reset = buildReport(app.project, app.sheet);
    expect(reset.columns, hasLength(11));
    expect(reset.layout.skip(8).map((c) => c.field), [
      ReportField.wireNumber,
      ReportField.wireNumberKind,
      ReportField.wireLength,
    ]);
  });

  testWidgets('edit and preview a report in one undoable change', (
    tester,
  ) async {
    final seed = navigationProject();
    final sample = seed.pages.last.copyWith(
      report: BomTableSpec(
        kind: BomReportKind.components,
        template: ReportTemplate(
          columns: const [ReportColumn(ReportField.device, header: 'Panel ID')],
        ),
      ),
    );
    final initial = seed.copyWith(
      sheetTemplates: [SheetTemplates.capture(seed, sample, 'Workshop')],
      pages: [seed.pages.last, ...seed.pages.take(seed.pages.length - 1)],
    );
    final app = await openEditor(tester, initial);
    await _tap(tester, find.text(l10n.reportTemplateCopy));
    await _tap(tester, find.text('Workshop'));
    expect(find.text('Panel ID'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-header-article')), findsNothing);
    await _tap(tester, find.text(l10n.reportTemplateReset));
    expect(find.text('Panel ID'), findsNothing);
    final width = find.byKey(const ValueKey('report-width-device'));
    await tester.enterText(width, '0');
    await _tap(tester, find.text(l10n.applyToDraft));
    expect(find.text(l10n.reportColumnWidthError), findsOneWidget);
    await tester.enterText(width, '17');
    await tester.enterText(
      find.byKey(const ValueKey('report-header-device')),
      'ID',
    );
    await _tap(tester, find.byTooltip(l10n.reportColumnDown).first);
    await _tap(tester, find.byKey(const ValueKey('report-visible-quantity')));
    await _tap(tester, find.text(l10n.reportTemplateRules));
    await _tap(tester, find.byKey(ValueKey(l10n.reportGroupBy)));
    await _tap(tester, find.text(Msg.sheets.render()).last);
    await _tap(tester, find.text(l10n.reportNewGroupPage));
    await _tap(tester, find.text(l10n.reportAddTotals));
    await _tap(tester, find.text(l10n.captionPreview).last);
    expect(find.byType(ReportPreview), findsOneWidget);
    expect(find.textContaining('1/3'), findsOneWidget);
    await _tap(tester, find.byTooltip(l10n.nextReportPage));
    expect(find.textContaining('2/3'), findsOneWidget);
    await _tap(tester, find.text(l10n.close));
    await _tap(tester, find.text(l10n.applyToDraft));
    expect(app.project.sameContent(initial), isTrue);
    await _tap(tester, find.widgetWithText(FilledButton, l10n.save));
    expect(app.undoHistory, hasLength(1));
    final edited = app.project;
    final template = app.sheet.report!.template!;
    final fields = template.columns!.map((c) => c.field);
    expect(fields.take(2), [ReportField.article, ReportField.device]);
    expect(fields, isNot(contains(ReportField.quantity)));
    expect(template.columns![1].header, 'ID');
    expect(template.columns![1].width, 17);
    expect(template.groupBy, ReportField.sheets);
    expect(template.pagePerGroup, isTrue);
    expect(template.totals, isTrue);
    app.undo();
    expect(app.project.sameContent(initial), isTrue);
    app.redo();
    expect(app.project.sameContent(edited), isTrue);
  });

  for (final language in ['cs', 'en']) {
    test(
      'wrapped headers, logical rows and moved or hidden links in $language',
      () async {
        const header = 'Označení přístroje podle projektové dokumentace';
        final note = 'Rozváděč  B4  ${'dlouhý popis ' * 35}Přívod';
        final seed = navigationProject();
        final sheet = seed.pages.last;
        final exporter = ProjectExportService();
        for (final showDevice in [true, false]) {
          final spec = sheet.report!.copyWith(
            template: ReportTemplate(
              columns: [
                const ReportColumn(ReportField.note, width: 48),
                if (showDevice)
                  const ReportColumn(
                    ReportField.device,
                    width: 5,
                    header: header,
                  ),
              ],
              groupBy: ReportField.sheets,
              pagePerGroup: true,
              totals: true,
            ),
          );
          final p = seed.copyWith(
            documentLanguage: language,
            components: [
              seed.components.first.copyWith(note: note),
              ...seed.components.skip(1),
            ],
            pages: [
              ...seed.pages.take(seed.pages.length - 1),
              sheet.copyWith(report: spec),
            ],
          );
          final layout = layoutReport(p, p.pages.last);
          final pages = layoutDocument(
            p,
          ).pages.where((p) => p.sheet.id == sheet.id);
          expect(pages.map((p) => p.number), ['6', '6.2', '6.3']);
          final issues = <CoreText>[];
          final svg = exporter.svg(p, sheetId: sheet.id, onWarning: issues.add);
          expect(issues, isEmpty);
          expect('>$note</text>'.allMatches(svg), hasLength(1));
          expect(
            '>$header</text>'.allMatches(svg),
            hasLength(showDevice ? 3 : 0),
          );
          expect(
            exporter.csv(p, sheetId: sheet.id),
            reportCsv(layout.data.columns, layout.data.rows),
          );
          final pdf = PdfDrawing(await exporter.pdf(p));
          final text = StringBuffer();
          var count = 0;
          for (final page in pages) {
            expect(svg, contains('data-page="${page.number}"'));
            final report = page.report!;
            final lines = report.texts.where((t) => t.source == header);
            if (showDevice) expect(lines.single.text, isNot(header));
            final expected = layoutReportNavigationLinks(layout, report);
            final links = pdf.links.where((l) => l.page == page.index);
            expect(links.length, expected.length);
            if (showDevice) {
              final link = links.single;
              final cell = expected.single.bounds;
              expect(link.target, expected.single.target.device.id);
              expect(cell.left, greaterThan(sheet.paperSizeMm.width * .7));
              expect(
                link.rect.left,
                closeTo(cell.left * PdfPageFormat.mm, .01),
              );
              expect(
                link.rect.right,
                closeTo(cell.right * PdfPageFormat.mm, .01),
              );
              count++;
            } else {
              expect(links, isEmpty);
            }
            text.write(pdf.page(page.index)[1]);
          }
          expect(count, showDevice ? 3 : 0);
          for (final s in [note, header]) {
            final hex =
                s.codeUnits
                    .map((n) => n.toRadixString(16).padLeft(4, '0'))
                    .join();
            expect(
              '/ActualText <feff$hex>'.allMatches(text.toString()),
              hasLength(
                s == note
                    ? 1
                    : showDevice
                    ? 3
                    : 0,
              ),
            );
          }
        }
      },
    );
  }
}
