// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/src/schematic_delta.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

EcadProject _book() => EcadProject(
  id: 'frames',
  name: 'Documentation',
  documentFields: const {'drawingRevision': 'ISSUED'},
  pages: [
    for (final id in ['a', 'b', 'c', 'd'])
      Sheet(
        id: id,
        name: id,
        number: id.toUpperCase(),
        locked: true,
        frame:
            id == 'c' ? const FrameChoice.none() : const FrameChoice.inherit(),
        documentFields:
            id == 'b' ? const {'drawingRevision': 'LOCAL'} : const {},
      ),
  ],
);

void main() {
  test('only visible inherited values lock the edit in both languages', () {
    final initial = _book();
    final engine = ProjectEngine(initial);
    final edit = SetProjectDocumentFields({'drawingRevision': 'NEW'});
    expect(
      () => engine.execute([edit]),
      throwsA(
        isA<EcadException>()
            .having((e) => e.code, 'code', 'locked_sheet')
            .having((e) => e.parameters['sheets'], 'sheets', 'A, D')
            .having(
              (e) => e.text.render('cs'),
              'cs',
              contains('zamčených listů (A, D)'),
            )
            .having(
              (e) => e.text.render('en'),
              'en',
              contains('locked sheets (A, D)'),
            ),
      ),
    );
    expect(engine.project, same(initial));
    expect(engine.canUndo, isFalse);
    engine.execute([
      SetProjectDocumentFields({...initial.documentFields, 'unused': 'NEW'}),
    ]);
    for (final id in ['a', 'd']) {
      engine.execute([SetSheetLocked(id, false)]);
    }
    engine.execute([edit]);
    expect(engine.project.revision, 4);
    expect(
      engine.project.sheetById('b')!.documentFields['drawingRevision'],
      'LOCAL',
    );
  });

  test('history checks lock boundaries one transaction at a time', () {
    final engine = ProjectEngine(_book());
    final edit = SetProjectDocumentFields({'drawingRevision': 'B'});
    for (final id in ['a', 'd']) {
      engine.execute([SetSheetLocked(id, false)]);
    }
    engine.execute([edit]);
    for (final id in ['a', 'd']) {
      engine.execute([SetSheetLocked(id, true)]);
    }
    final secondIssue = engine.project;
    engine.undoSteps(5);
    expect(engine.project.sameContent(_book()), isTrue);
    final history = engine.redoHistory.length;
    expect(
      () => engine.execute([const SetSheetLocked('a', false), edit]),
      failsWith('locked_sheet'),
    );
    expect(engine.redoHistory, hasLength(history));
    engine.redoSteps(5);
    expect(engine.project.sameContent(secondIssue), isTrue);
    expect(
      () => engine.execute([SetProjectDocumentFields({})]),
      failsWith('locked_sheet'),
    );
    expect(engine.project.revision, 15);
  });

  test(
    'document order, page totals, template contents and visible fields are protected',
    () {
      final p = _book();
      final frame = FrameTemplates.builtin;
      for (final command in [
        const RenameProject('External'),
        const SetDocumentLanguage('cs'),
        SetProjectDocumentFields({...p.documentFields, 'drawnBy': 'Designer'}),
        SetProjectFrame(const FrameChoice.none()),
        UpdateFrameTemplate(frame.copyWith(contentPaddingMm: 8)),
        ReorderSheets(['b', 'a', 'c', 'd']),
        AddSheet(Sheet(id: 'e', name: 'Extra', number: 'E')),
      ]) {
        final engine = ProjectEngine(p.copyWith(documentLanguage: 'en'));
        expect(
          () => engine.execute([command]),
          failsWith('locked_sheet'),
          reason: '$command',
        );
        expect(engine.project.revision, 0);
      }
    },
  );

  test('locked report and mounting links protect the exact destination', () {
    final seed = DemoProject.create();
    for (final id in ['sheet_components', 'sheet_mounting']) {
      final engine = ProjectEngine(
        seed.copyWith(
          pages: [
            for (final s in seed.pages)
              s.id == id ? s.copyWith(locked: true) : s,
          ],
        ),
      );
      final before = engine.project;
      final second = before.pages[1];
      final main = SetMainFunction(second.id, 'dev_reference');
      final next = ProjectEngine(seed)..execute([main]);
      final delta = SchematicDelta(
        SchematicIndex(before),
        before,
        next.project.copyWith(
          pages: [
            for (final s in next.project.pages)
              s.id == id ? before.sheetById(id)! : s,
          ],
        ),
      );
      expect(delta.affectedLockedSheets(), contains(before.sheetById(id)));
      expect(() => engine.execute([main]), failsWith('locked_sheet'));
      expect(engine.project, same(before));
    }
  });

  test('a locked report protects rows even without a frame', () {
    final seed = DemoProject.create();
    final engine = ProjectEngine(
      seed.copyWith(
        pages: [
          for (final page in seed.pages)
            page.id == 'sheet_components'
                ? page.copyWith(locked: true, showFrame: false)
                : page,
        ],
      ),
    );
    expect(
      () => engine.execute([
        UpdateComponent(
          seed.components.last.copyWith(description: 'Other material'),
        ),
      ]),
      failsWith('locked_sheet'),
    );
    expect(
      () => engine.execute([
        DeleteDevices(seed.pages.first.id, {'dev_coil'}),
      ]),
      failsWith('locked_sheet'),
    );
    expect(engine.canUndo, isFalse);
  });

  test('a changed landing or link identity reaches its dependent sheets', () {
    final p = DemoProject.create();
    final source = p.pages.first.copyWith(locked: true, showFrame: false);
    final target = p.pages[1];
    final marker = target.continuations.first;
    final initial = p.copyWith(pages: [source, target]);
    final engine = ProjectEngine(initial);
    expect(
      () => engine.execute([
        DeleteContinuationMarker(target.id, marker.id),
        AddContinuationMarker(target.id, marker.copyWith(id: 'replacement')),
      ]),
      failsWith('locked_sheet'),
    );
    expect(engine.project, same(initial));
  });

  test('undo reinstates print dependencies of a locked backlink', () {
    final p = contactProject(image: null);
    final engine = ProjectEngine(
      p.copyWith(pages: [p.pages.first, p.pages.last.copyWith(locked: true)]),
    );
    final coil = p.pages.first.devices.single;
    final move = MoveDevices('control', {coil.id: const Vec2(100, 100)});
    engine.execute([const SetSheetLocked('signals', false)]);
    engine.execute([move]);
    engine.undoSteps(2);
    expect(() => engine.execute([move]), failsWith('locked_sheet'));
    expect(engine.redoHistory, hasLength(2));
  });
}
