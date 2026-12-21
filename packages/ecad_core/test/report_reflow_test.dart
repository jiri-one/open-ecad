// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'wire_insertion_test.dart' show failsWith;

EcadProject _book() => EcadProject(
  id: 'book',
  name: 'Reports',
  documentLanguage: 'en',
  components: [
    for (var i = 0; i < 105; i++)
      Component(
        id: 'component_$i',
        description: 'Part $i',
        kind: ComponentKind.material,
        quantity: const Quantity.pieces(1),
      ),
  ],
  pages: [
    for (final kind in BomReportKind.values)
      Sheet(
        id: kind.name,
        name: kind.name,
        number: 'R${kind.index}',
        type: SheetType.billOfMaterials,
        paperSizeMm: SizeMm.a4Landscape,
        report: BomTableSpec(
          kind: kind,
          showPrices: kind == BomReportKind.purchase,
        ),
      ),
    Sheet(id: 'last', name: 'Last', number: 'L'),
  ],
);

void _compareWithFreshPrint(EcadProject project) {
  final fresh = EcadProject.fromJson(jsonDecode(jsonEncode(project)));
  requireValidProject(fresh);
  final current = PrintedDocument(project);
  final full = PrintedDocument(fresh);
  for (final sheet in project.pages) {
    final actual = current.sheet(sheet);
    final expected = full.sheet(fresh.sheetById(sheet.id)!);
    expect(actual.physicalCount, expected.physicalCount, reason: sheet.id);
    expect(actual.sameAs(expected), isTrue, reason: sheet.id);
    if (sheet.report == null) continue;
    for (final csv in [false, true]) {
      final rows = buildReport(project, sheet, forCsv: csv);
      final reference = buildReport(fresh, expected.sheet, forCsv: csv);
      expect(rows.sourceRevision, project.revision);
      expect(rows.rows.map((r) => r.cells), reference.rows.map((r) => r.cells));
    }
    for (final (i, page) in actual.reportPages.indexed) {
      final reference = expected.reportPages[i];
      expect((page.index, page.number), (i, reference.number));
      expect(
        page.rowFragments.map((f) => f.cells),
        reference.rowFragments.map((f) => f.cells),
      );
      expect(
        page.rowFragments.map(
          (f) => (f.rowIndex, f.sourceKey, f.startLine, f.endLine),
        ),
        reference.rowFragments.map(
          (f) => (f.rowIndex, f.sourceKey, f.startLine, f.endLine),
        ),
      );
    }
  }
}

void main() {
  test('a text edit shares totals, unaffected rows and complete pages', () {
    final book = _book();
    final engine = ProjectEngine(book);
    final sheet = book.sheetById('components')!;
    final printed = PrintedDocument(book).sheet(sheet);
    final pages = printed.reportPages;
    expect(pages.length, greaterThan(3));
    final changed = pages[1].rowFragments[2].rowIndex;
    final id = printed.reportComponent(changed)!;
    final edit = book.componentById(id)!.copyWith(description: 'Edited');
    engine.execute([UpdateComponent(edit)]);
    final updated = PrintedDocument(engine.project).sheet(sheet);
    expect(buildBom(engine.project).articles, same(buildBom(book).articles));
    expect(updated.report!.rows.first, same(printed.report!.rows.first));
    expect(updated.reportPages.first, same(pages.first));
    expect(updated.reportPages[1], isNot(same(pages[1])));
    expect(updated.reportPages[2], same(pages[2]));
    _compareWithFreshPrint(engine.project);
    final previous = updated.reportPages;
    engine.execute([AddSheet(Sheet(id: 'extra', name: 'Extra', number: 'E'))]);
    expect(
      PrintedDocument(engine.project).sheet(sheet).reportPages,
      same(previous),
    );
    _compareWithFreshPrint(engine.project);
  });

  test('growth, splits and shrinking match a full layout in every report', () {
    final engine = ProjectEngine(_book());
    _compareWithFreshPrint(engine.project);
    final sheet = engine.project.sheetById('components')!;
    final initial = PrintedDocument(engine.project).sheet(sheet);
    final boundary = initial.reportPages[1].rowFragments.first.rowIndex;
    final id = initial.reportComponent(boundary)!;
    for (final (key, description, note) in [
      (id, 'Wide text ' * 60, 'note ' * 780),
      (id, 'S', ''),
      ('component_0', 'First', 'long text ' * 800),
      ('component_104', 'Last', 'final ' * 200),
      ('component_0', 'Short', ''),
    ]) {
      final component = engine.project.componentById(key)!;
      engine.execute([
        UpdateComponent(
          component.copyWith(description: description, note: note),
        ),
      ]);
      _compareWithFreshPrint(engine.project);
    }
    engine.undoSteps(3);
    _compareWithFreshPrint(engine.project);
    engine.redoSteps(3);
    _compareWithFreshPrint(engine.project);
  });

  test(
    'appending changes only effective totals and the previous last neighbour',
    () {
      final seed = _book();
      final template = FrameTemplates.builtin;
      for (final (token, changed) in [
        ('{{project.sheetCount}}', true),
        ('{{page.count}}', true),
        ('{{page.index}}', false),
        ('{{sheet.next}}', true),
        ('{{sheet.previous}}', false),
        ('${'detail ' * 60}{{page.count}}', false),
      ]) {
        final last = seed.pages.last.copyWith(locked: true);
        final book = seed.copyWith(
          pages: [...seed.pages.take(seed.pages.length - 1), last],
          frameTemplates: [
            template.copyWith(
              titleBlock: template.titleBlock.copyWith(
                fields: [
                  template.titleBlock.fields.first.copyWith(
                    text: token,
                    overflow: FrameTextOverflow.wrap,
                  ),
                ],
              ),
            ),
          ],
        );
        final extra = Sheet(id: 'extra', name: 'Extra', number: 'E');
        final next = book.copyWith(pages: [...book.pages, extra]);
        expect(
          PrintedDocument(
            book,
          ).sheet(last).sameAs(PrintedDocument(next).sheet(last)),
          !changed,
        );
        final engine = ProjectEngine(book);
        void append() => engine.execute([AddSheet(extra)]);
        if (changed) {
          expect(append, failsWith('locked_sheet'), reason: token);
          expect(engine.project, same(book));
        } else {
          append();
          _compareWithFreshPrint(engine.project);
        }
      }
    },
  );

  test('the short validation path preserves IDs, numbers and text limits', () {
    final book = _book();
    final engine = ProjectEngine(book);
    for (final (command, code) in <(EcadCommand, String)>[
      (
        AddSheet(
          Sheet(id: book.components.first.id, name: 'Extra', number: 'E'),
        ),
        'duplicate_id',
      ),
      (
        AddSheet(Sheet(id: 'extra', name: 'Extra', number: 'L')),
        'duplicate_sheet_number',
      ),
      (
        AddSheet(
          Sheet(
            id: 'extra',
            name: 'Extra',
            number: '${book.pages.first.number}.2',
          ),
        ),
        'reserved_sheet_number',
      ),
      (
        AddSheet(
          Sheet(
            id: 'extra',
            name: 'Extra',
            number: 'E',
            activeLayerId: 'missing',
          ),
        ),
        'invalid_layer',
      ),
      (
        UpdateComponent(book.components.first.copyWith(note: 'x' * 8193)),
        'invalid_metadata',
      ),
      (
        UpdateComponent(
          book.components.first.copyWith(
            description: 'x' * (ProjectLimits.maxComponentDescription + 1),
          ),
        ),
        'invalid_metadata',
      ),
    ]) {
      expect(() => engine.execute([command]), failsWith(code));
      expect(engine.project, same(book));
      expect(engine.canUndo, isFalse);
    }
  });
}
