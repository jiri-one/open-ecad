// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// Adapted section and numbering scenarios in THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

Sheet page(String id, String number, [String section = '']) =>
    Sheet(id: id, name: id, number: number, sectionId: section);

EcadProject book() => EcadProject(
  id: 'book',
  name: 'Book',
  sections: const [
    SheetSection(id: 's', name: 'Supply', number: '1'),
    SheetSection(id: 'm', name: 'Main', number: '1', parentId: 's'),
    SheetSection(id: 'c', name: 'Controls', number: '2'),
  ],
  pages: [
    page('cover', '1'),
    page('one', '1.1', 's'),
    page('two', '1.2', 's'),
    page('sub', '1.1.1', 'm'),
  ],
);

List<String> numbers(EcadProject project) => [
  for (final p in project.pages) p.number,
];

void main() {
  late ProjectEngine engine;
  setUp(() => engine = ProjectEngine(book()));
  SheetOrganizer organizer() => SheetOrganizer(engine.project);

  void apply(ArrangeSheets change) {
    final initial = engine.project;
    final command = EcadCommand.fromJson(jsonDecode(jsonEncode(change)));
    engine.execute([command], label: 'Arrange');
    final after = engine.project;
    expect(after.revision, initial.revision + 1);
    expect(engine.undoLabel, 'Arrange');
    expect(engine.undo(), isTrue);
    expect(
      engine.project.copyWith(revision: initial.revision).toJson(),
      initial.toJson(),
    );
    expect(engine.redo(), isTrue);
    expect(
      engine.project.copyWith(revision: after.revision).toJson(),
      after.toJson(),
    );
    final loaded = EcadProject.fromJson(jsonDecode(jsonEncode(after)));
    requireValidProject(loaded);
    expect(loaded.toJson(), after.toJson());
  }

  test('prefixes follow section edits and only the last separator changes', () {
    expect(organizer().fullNumber('m'), '1.1');
    expect(nextPageNumber(engine.project, engine.project.pages[1]), '1.3');
    expect(nextPageNumber(engine.project, engine.project.pages.first), '2');
    apply(
      organizer().setSection(
        const SheetSection(id: 's', number: 'C', name: 'Incoming'),
      ),
    );
    expect(numbers(engine.project), ['1', 'C.1', 'C.2', 'C.1.1']);
    apply(organizer().setSeparator('-'));
    expect(numbers(engine.project), ['1', 'C-1', 'C-2', 'C.1-1']);
    apply(organizer().setSeparator(''));
    expect(numbers(engine.project), ['1', 'C1', 'C2', 'C.11']);
    expect(nextPageNumber(engine.project, engine.project.pages[1]), 'C3');
    apply(organizer().renumber(sections: true));
    expect(numbers(engine.project), ['1', '11', '12', '1.11']);
  });

  test('move between siblings or parents, preserving free numbers and IDs', () {
    apply(organizer().movePage('two', 's', before: 'one'));
    expect(numbers(engine.project), ['1', '1.2', '1.1', '1.1.1']);
    apply(organizer().movePage('two', 'c'));
    expect(numbers(engine.project), ['1', '1.1', '1.1.1', '2.2']);
    apply(organizer().moveSection('m', ''));
    expect(numbers(engine.project), ['1', '1.1', '2.2', '3.1']);
    apply(organizer().moveSection('m', '', before: 's'));
    expect(numbers(engine.project), ['1', '3.1', '1.1', '2.2']);
    apply(organizer().moveSection('m', 'c'));
    expect(numbers(engine.project), ['1', '1.1', '2.2', '2.3.1']);
    expect(engine.project.pages.last.id, 'sub');
  });

  test(
    'delete promotes children, resolves collisions and retains page content',
    () {
      apply(organizer().deleteSection('s'));
      expect(numbers(engine.project), ['1', '2', '3', '1.1']);
      expect(engine.project.pages.map((p) => p.id), [
        'cover',
        'one',
        'two',
        'sub',
      ]);
      expect(organizer().fullNumber('m'), '1');
      apply(organizer().deleteSection('m'));
      expect(numbers(engine.project), ['1', '2', '3', '4']);
    },
  );

  test(
    'cycles, unsupported separators and duplicate sibling numbers cannot modify history',
    () {
      final before = engine.project;
      void rejected(ArrangeSheets Function() change) {
        expect(() => engine.execute([change()]), throwsA(isA<EcadException>()));
        expect(engine.project, same(before));
        expect(engine.canUndo, isFalse);
      }

      rejected(() => organizer().moveSection('s', 'm'));
      rejected(() => organizer().moveSection('s', 's'));
      rejected(() => organizer().movePage('one', 'nonexistent'));
      rejected(() => organizer().movePage('one', 's', before: 'sub'));
      rejected(() => organizer().deleteSection('missing'));
      for (final value in ['-1', '0', '01', 'a b', '1/2', '1.1', '2']) {
        rejected(
          () => organizer().setSection(
            SheetSection(id: 's', name: 'S', number: value),
          ),
        );
      }
      for (final value in ['a', '1', ' ', '/', '--']) {
        rejected(() => organizer().setSeparator(value));
      }
    },
  );

  test(
    'removing the separator refuses two pages that would both print as 111',
    () {
      engine = ProjectEngine(
        EcadProject(
          id: 'p',
          name: 'Book',
          sections: const [
            SheetSection(id: 'a', number: '1', name: 'A'),
            SheetSection(id: 'b', number: '11', name: 'B'),
          ],
          pages: [page('one', '1.11', 'a'), page('two', '11.1', 'b')],
        ),
      );
      final before = engine.project;
      expect(
        () => engine.execute([organizer().setSeparator('')]),
        throwsA(isA<EcadException>()),
      );
      expect(engine.project, same(before));
      expect(engine.canUndo, isFalse);
    },
  );

  test('subpage suffixes and numbering per structure and section', () {
    engine = ProjectEngine(
      book().copyWith(
        pages: [
          page('one', '1'),
          page('two', '7'),
          page('three', '7.a'),
          page('four', '9'),
          page(
            'five',
            '10',
          ).copyWith(structure: StructureContext(functionPath: ['A2'])),
          page('six', '1.4', 's'),
          page('seven', '1.4.a', 's'),
          page('eight', '1.1.7', 'm'),
        ],
      ),
    );
    apply(organizer().renumber());
    expect(numbers(engine.project), [
      '1',
      '2',
      '2.a',
      '3',
      '4',
      '1.1',
      '1.1.a',
      '1.1.1',
    ]);
    apply(
      organizer().renumber(
        start: 10,
        step: 10,
        perStructure: true,
        subpages: false,
      ),
    );
    expect(numbers(engine.project), [
      '10',
      '20',
      '30',
      '40',
      '10',
      '1.10',
      '1.20',
      '1.1.10',
    ]);
  });

  test(
    'numeric stems, leading zeros, very large imports and printed collisions',
    () {
      for (final (values, next) in [
        (['1.a', '2.b', '20a', '0009.c', 'Legend'], '21'),
        (['4294967295.a'], '4294967296'),
        (['01', '18446744073709551615.a'], '02'),
        (['005', '003.1'], '006'),
      ]) {
        final pages = [for (final (i, n) in values.indexed) page('p$i', n)];
        final project = EcadProject(id: 'p', name: 'P', pages: pages);
        expect(nextPageNumber(project, pages.first), next);
      }
      final project = book().copyWith(
        pages: [
          page('cover', '1.3'),
          page('one', '1.1.a', 's'),
          page('two', '1.2.a', 's'),
        ],
      );
      expect(nextPageNumber(project, project.pages.last), '1.4');
    },
  );
  test('unlock preserves the issued number until explicit numbering', () {
    final page = engine.project.pages[1];
    engine.execute([SetSheetLocked(page.id, true)]);
    apply(organizer().setSeparator('-'));
    expect(numbers(engine.project), ['1', '1.1', '1-2', '1.1-1']);
    engine.execute([
      EcadCommand.fromJson(SetSheetLocked(page.id, false).toJson()),
    ]);
    expect(numbers(engine.project), ['1', '1.1', '1-2', '1.1-1']);
    final loaded = EcadProject.fromJson(engine.project.toJson());
    requireValidProject(loaded);
    expect(loaded.pages[1].locked, isFalse);
    apply(organizer().renumber(subpages: false));
    expect(engine.project.pages[1].number, '1-1');
    expect(engine.undo(), isTrue);
    expect(engine.undo(), isTrue);
    expect(engine.project.pages[1].locked, isTrue);
    expect(engine.project.pages[1].number, '1.1');
    expect(
      () =>
          EcadCommand.fromJson({'type': 'setSheetLocked', 'sheetId': page.id}),
      throwsA(isA<EcadException>()),
    );
  });

  test('a locked number remains reserved during renumbering', () {
    engine = ProjectEngine(
      book().copyWith(
        pages: [
          page('first', '13'),
          page('fixed', '1').copyWith(locked: true),
          page('last', '7'),
        ],
      ),
    );
    apply(organizer().renumber());
    expect(numbers(engine.project), ['2', '1', '3']);
  });

  test(
    'an alphanumeric parent keeps its generated subpages in either order',
    () {
      final parent = page('alpha', '1.A', 's');
      final project = book().copyWith(pages: [parent]);
      final child = page(
        'child',
        nextPageNumber(project, parent, subpage: true),
        's',
      );
      expect(child.number, '1.A.a');
      engine = ProjectEngine(
        project.copyWith(pages: [child, page('other', '1.2B', 's'), parent]),
      );
      apply(organizer().renumber(start: 10, step: 10));
      expect(numbers(engine.project), ['1.10.a', '1.20', '1.10']);
    },
  );

  test('a subpage before its parent reserves one number for the family', () {
    engine = ProjectEngine(
      book().copyWith(
        pages: [
          page('child', '5.a'),
          page('other', '8'),
          page('parent', '5'),
          page('numeric', '5.1'),
          page(
            'different',
            '5',
          ).copyWith(structure: StructureContext(functionPath: ['A2'])),
        ],
      ),
    );
    apply(organizer().renumber(start: 10, step: 10));
    expect(numbers(engine.project), ['10.a', '20', '10', '10.1', '30']);
    engine.execute([SetSheetLocked('other', true)]);
    apply(organizer().renumber(start: 20, step: 10));
    expect(numbers(engine.project), ['30.a', '20', '30', '30.1', '40']);
  });

  test('new templates allocate numbers independently of unlocking', () {
    engine = ProjectEngine(
      book().copyWith(
        pages: [
          for (final (id, number) in [('first', '1.1'), ('second', '1.2')])
            page(id, number, 's').copyWith(
              locked: true,
              frame: const FrameChoice.inherit(titleBlock: false),
            ),
          page('third', '1.3', 's'),
          page('reserved', '3.4'),
        ],
      ),
    );
    apply(
      organizer().setSection(
        const SheetSection(id: 's', name: 'Supply', number: '3'),
      ),
    );
    final original = engine.project;
    final template = ProjectTemplates.capture(original, 'Book');
    engine.execute([SetSheetLocked('first', false)]);
    engine.execute([SetSheetLocked('second', false)]);
    expect(numbers(engine.project), numbers(original));
    expect(numbers(template), ['3.4', '3.5', '3.6', '3.3']);
    expect(template.pages.any((page) => page.locked), isFalse);
    expect(numbers(original), ['3.4', '1.1', '1.2', '3.3']);
    expect(original.sheetById('first')!.locked, isTrue);
    requireValidProject(ProjectTemplates.instantiate(template, 'New'));
  });
}
