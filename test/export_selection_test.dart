// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-core/src/page_select/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/export_options.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/widgets/export_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mirror_test.dart' show mountEditor;
import 'tooltip_finder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final project = EcadProject(
    id: 'p',
    name: 'Selection',
    pages: [
      Sheet(id: 'a', name: 'Start', number: '1'),
      Sheet(
        id: 'b',
        name: 'Relay',
        number: '2-B',
        documentCode: 'R',
        structure: StructureContext(functionPath: ['F'], locationPath: ['N']),
      ),
      Sheet(
        id: 'c',
        name: 'Panel',
        number: '3',
        documentCode: 'R',
        structure: StructureContext(
          functionPath: ['F', 'S'],
          productPath: ['P'],
        ),
      ),
      Sheet(
        id: 'd',
        name: 'Load',
        number: '3',
        documentCode: 'L',
        structure: StructureContext(functionPath: ['F2']),
      ),
      Sheet(id: 'e', name: 'Last', number: '5'),
    ],
  );
  Set<String> select(String input) => selectExportSheets(project.pages, input);

  test(
    'numbers and reversed ranges retain project order without duplicates',
    () {
      expect(select('').toList(), ['a', 'b', 'c', 'd', 'e']);
      expect(select('2-B').toList(), ['b']);
      expect(select('5, 2-B-1; 2-B').toList(), ['a', 'b', 'e']);
      expect(select('1–2-B').toList(), ['a', 'b']);
      expect(select('=F2&L/3 - 2-B').toList(), ['b', 'c', 'd']);
      for (final item in [
        '3',
        '1-3',
        '3-5',
        '7',
        '1,bad',
        '1,',
        '1--5',
        '&X',
      ]) {
        expect(() => select(item), throwsFormatException, reason: item);
      }
    },
  );

  test('delimiters need quotes when a label also names a list', () {
    final sheets = [
      for (final n in ['A,B', 'A', 'B', 'C;D', 'C', 'D', '1"2,3'])
        Sheet(id: n, name: 'Diagram', number: n),
    ];
    Set<String> parse(String text) => selectExportSheets(sheets, text);
    for (final ambiguous in [
      'A,B',
      'C;D',
      'C,A,B,D',
      'C;D;A',
      'C-A,B',
      'A,B-D',
    ]) {
      expect(() => parse(ambiguous), throwsFormatException, reason: ambiguous);
    }
    expect(parse('"A,B"'), {'A,B'});
    expect(parse('"A","B"'), {'A', 'B'});
    expect(parse('B; "C;D", "1""2,3"'), {'B', 'C;D', '1"2,3'});
    expect(parse('"A,B"–B'), {'A,B', 'A', 'B'});
    expect(() => parse('"A,B'), throwsFormatException);
  });

  test('a full designation wins over another sheet’s short number', () {
    final sheets = [
      for (final (function, number) in [('F', '9'), ('G', '=F/9')])
        Sheet(
          id: function,
          name: 'Sheet',
          number: number,
          structure: StructureContext(functionPath: [function]),
        ),
    ];
    expect(selectExportSheets(sheets, '=F/9'), {'F'});
    expect(selectExportSheets(sheets, '=G/=F/9'), {'G'});
    expect(selectExportSheets(sheets, '=F/9-=G/=F/9'), {'F', 'G'});
  });

  test('section paths match whole segments and intersect across aspects', () {
    expect(select('=f').toList(), ['b', 'c']);
    expect(select('=F=S-P').toList(), ['c']);
    expect(select('=F+N&R').toList(), ['b']);
    expect(select('&L, &R').toList(), ['b', 'c', 'd']);
    expect(select('=F=S-P&R/3').toList(), ['c']);
    expect(() => select('=F&L'), throwsFormatException);
  });

  test('a range with two valid splits requires disambiguation', () {
    final sheets = [
      for (final n in ['1', '1-2', '2-3', '3'])
        Sheet(id: 's$n', number: n, name: n),
    ];
    expect(() => selectExportSheets(sheets, '1-2-3'), throwsFormatException);
    expect(selectExportSheets(sheets, '1-2 – 3').toList(), [
      's1-2',
      's2-3',
      's3',
    ]);
  });

  test('SVG uses a validated subset in project order with no gaps', () async {
    final service = ProjectExportService();
    final svg = service.svg(
      project,
      options: ExportOptions(sheetIds: select('5, 2-B')),
    );
    expect(RegExp(r'data-sheet="([^"]*)"').allMatches(svg).map((m) => m[1]), [
      'b',
      'e',
    ]);
    expect(svg, contains('height="594mm"'));
    expect(svg, contains('data-page="5" x="0" y="297"'));
    for (final options in [
      const ExportOptions(sheetIds: {}),
      const ExportOptions(sheetIds: {'a', 'missing'}),
      const ExportOptions(minimumWidthMm: -1),
      const ExportOptions(minimumWidthMm: .70001),
      const ExportOptions(minimumWidthMm: 2),
      const ExportOptions(minimumWidthMm: double.nan),
      const ExportOptions(minimumWidthMm: double.infinity),
    ]) {
      expect(
        () => service.svg(project, options: options),
        throwsFormatException,
      );
      await expectLater(
        service.pdf(project, options: options),
        throwsFormatException,
      );
    }
  });

  testWidgets(
    'a section includes its descendants and can be partially selected',
    (tester) async {
      final doc = EcadProject(
        id: 'book',
        name: 'Book',
        sections: const [
          SheetSection(id: 's', name: 'Power', number: '1'),
          SheetSection(id: 'c', name: 'Relay', number: '2', parentId: 's'),
        ],
        pages: [
          Sheet(id: 'first', name: 'Feed', number: '1.1', sectionId: 's'),
          Sheet(id: 'second', name: 'Output', number: '1.2.1', sectionId: 'c'),
          Sheet(id: 'last', name: 'Other', number: '3'),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExportDialog(
              project: doc,
              current: doc.pages.last,
              pdf: true,
            ),
          ),
        ),
      );
      await tester.tap(find.text(l10n.exportAll).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.exportChoose).last);
      await tester.pumpAndSettle();
      final whole = find.text(l10n.exportSection('1  Power'));
      await tester.tap(whole);
      await tester.pumpAndSettle();
      expect(find.text(l10n.exportCount(2)), findsOneWidget);
      await tester.tap(find.text(l10n.exportSection('1.2  Relay')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.exportCount(1)), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(
              find.ancestor(of: whole, matching: find.byType(CheckboxListTile)),
            )
            .value,
        isNull,
      );
      await tester.enterText(find.byType(TextField), '1.2.1');
      await tester.pumpAndSettle();
      expect(find.text(l10n.exportCount(1)), findsOneWidget);
    },
  );

  testWidgets(
    'file menu and palette open the same dialog with format defaults',
    (tester) async {
      await tester.runAsync(ExportFonts.load);
      SharedPreferences.setMockInitialValues({});
      final app = await mountEditor(tester, project);
      app.setSheet('e');
      await tester.pumpAndSettle();
      final source = app.project;
      await tester.tap(findTooltip(l10n.file));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.exportPdfLabel));
      await tester.pumpAndSettle();
      expect(find.text(l10n.exportAll), findsOneWidget);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      final search = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == l10n.searchCommands,
      );
      await tester.enterText(search, l10n.exportSvg);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.exportSvg).last);
      await tester.pumpAndSettle();
      expect(find.text('${l10n.exportActive} · 5'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ExportDialog), findsNothing);
      expect(app.ioBusy, isFalse);
      expect(app.project, same(source));
      expect(app.undoHistory, isEmpty);
    },
  );

  for (final language in ['cs', 'en']) {
    testWidgets('selection, errors and print settings ($language)', (
      tester,
    ) async {
      final original = Languages.current;
      addTearDown(() => Languages.current = original);
      Languages.current = language;
      ExportOptions? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder:
                (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async {
                      result = await showDialog<ExportOptions>(
                        context: context,
                        builder:
                            (_) => ExportDialog(
                              project: project,
                              current: project.pages[2],
                              pdf: false,
                            ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
          ),
        ),
      );
      Future<void> tap(String text) async {
        final item = find.text(text).last;
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tap('Open');
      await tap(l10n.exportConfirm);
      expect(result!.sheetIds, {'c'});
      await tap('Open');
      await tap('${l10n.exportActive} · =F=S-P&R/3');
      await tap(l10n.exportChoose);
      await tester.enterText(find.byType(TextField), '3');
      await tester.pumpAndSettle();
      expect(find.text(l10n.ambiguousSheetSelection('3')), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextField), '5,=F');
      await tester.pumpAndSettle();
      expect(find.text(l10n.exportCount(3)), findsOneWidget);
      await tap('1 · Start');
      await tap(l10n.exportColour);
      await tap(l10n.exportMono);
      await tap(l10n.exportOriginalWidth);
      await tap(l10n.exportWidthMm(localDecimal('0.25')));
      await tap(l10n.exportConfirm);
      expect(result!.sheetIds, {'a', 'b', 'c', 'e'});
      expect(result!.mode, PrintMode.monochrome);
      expect(result!.minimumWidthMm, .25);
    });
  }
}
