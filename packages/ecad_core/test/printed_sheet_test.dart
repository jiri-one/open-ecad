// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/src/schematic_delta.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart';
import 'print_edits.dart';
import 'wire_insertion_test.dart' show failsWith;
import 'wire_property_scene.dart';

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
  test('inherited revision bindings and measured lines share one layout', () {
    final project = _book();
    final print = PrintedDocument(project);
    FrameLayout layout(Sheet page) => print.sheet(page).frame(0).layout;
    FrameTextSpec revision(FrameLayout frame) =>
        frame.texts.singleWhere((field) => field.id == 'revision');
    final a = layout(project.pages.first), d = layout(project.pages.last);
    expect(revision(a).text.trim(), 'ISSUED');
    expect(revision(d), same(revision(a)));
    expect(d.fields.last.lines, same(a.fields.last.lines));
    expect(revision(layout(project.pages[1])).text.trim(), 'LOCAL');
    expect(d.texts.singleWhere((f) => f.id == 'page').text, 'D · 4 / 4');
    final scaled = project.pages.last.copyWith(
      mountingView: const MountingView(
        layoutId: 'panel',
        scaleDenominator: 5,
        viewport: RectUnits(x: 0, y: 0, width: 100, height: 100),
      ),
    );
    expect(revision(layout(scaled)).text, 'ISSUED  1:5');
    final changed = EcadProject.sheetRevision(
      project,
      1,
      documentFields: {'drawingRevision': 'NEW'},
    );
    PrintedDocument.reuseDrawings(project, changed);
    final next = PrintedDocument(changed).sheet(changed.pages.first);
    expect(next.geometry, same(a.geometry));
    expect(revision(next.frame(0).layout).text.trim(), 'NEW');
  });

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
        UpdateFrameTemplate(frame.copyWith(strokeWidthMm: .5)),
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

  test('an issued form can change the clearance of its empty working area', () {
    final form = Sheet(
      id: 'form',
      name: 'Form',
      number: '1',
      type: SheetType.form,
      locked: true,
    );
    final before = EcadProject(id: 'forms', name: 'Forms', pages: [form]);
    final frame = FrameTemplates.builtin;
    final engine = ProjectEngine(before)..execute([
      UpdateFrameTemplate(
        frame.copyWith(contentPaddingMm: frame.contentPaddingMm + 1),
      ),
    ]);
    final after = engine.project;
    final a = PrintedDocument(before).sheet(form);
    final b = PrintedDocument(after).sheet(after.pages.single);
    expect(a.content.toJson(), isNot(b.content.toJson()));
    expect(a.sameFramesAs(b), isTrue);
    expect(a.sameAs(b), isTrue);
    expect(after.pages.single.locked, isTrue);
    engine.undo();
    expect(engine.project.sameContent(before), isTrue);
    engine.redo();
    expect(engine.project.sameContent(after), isTrue);
  });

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

  test('a locked wiring report protects colours on a remote sheet', () {
    final source = propertyRun();
    final page = Sheet(
      id: 'list',
      name: 'Wiring',
      number: '2',
      type: SheetType.billOfMaterials,
      report: BomTableSpec(kind: BomReportKind.wiring),
      locked: true,
      showFrame: false,
    );
    final engine = ProjectEngine(
      source.copyWith(pages: [...source.pages, page]),
    );
    final wire = source.pages.single.wires.first;
    final edit = UpdateWire('sheet', wire.copyWith(colorCode: 'BU'));
    expect(() => engine.execute([edit]), failsWith('locked_sheet'));
    engine.execute([const SetSheetLocked('list', false)]);
    engine.execute([edit]);
    expect(
      buildReport(engine.project, engine.project.pages.last).rows.single.cells,
      contains('BU'),
    );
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

  test('indexed candidates match a full scan for valid edits and history', () {
    final seed = wiredExample();
    final initial = seed.copyWith(
      pages: [
        for (final s in seed.pages)
          s.id == 'sheet_contact' ? s : s.copyWith(locked: true),
      ],
    );
    final index = SchematicIndex(initial);
    Set<String> check(
      EcadProject before,
      EcadProject after, {
      required String reason,
    }) {
      final old = PrintedDocument(before), next = PrintedDocument(after);
      Set<String> changed(Iterable<Sheet> sheets) => {
        for (final page in sheets)
          if (!old.sheet(page).sameAs(next.sheet(after.sheetById(page.id)!)))
            page.id,
      };
      final delta = SchematicDelta(index, before, after);
      final full = changed(before.pages.where((s) => s.locked));
      expect(changed(delta.affectedLockedSheets()!), full, reason: reason);
      return full;
    }

    final engine = ProjectEngine(initial);
    var accepted = 0, rejected = 0;
    for (final (i, batch) in localPrintEdits(seed, Random(2703)).indexed) {
      final reason = 'batch $i ${batch.map((c) => c.runtimeType).join(", ")}';
      final control = ProjectEngine(seed)..execute(batch);
      requireValidProject(control.project);
      final after = control.project.copyWith(
        pages: [
          for (final s in control.project.pages)
            s.id == 'sheet_contact' ? s : initial.sheetById(s.id)!,
        ],
      );
      final result = check(initial, after, reason: reason);
      check(after, initial, reason: 'undo $reason');
      if (result.isEmpty) {
        engine.execute(batch);
        expect(engine.project.sameContent(after), isTrue, reason: reason);
        expect(engine.undo(), isTrue);
        expect(engine.redo(), isTrue);
        expect(engine.undo(), isTrue);
        accepted++;
      } else {
        expect(
          () => engine.execute(batch),
          failsWith('locked_sheet'),
          reason: reason,
        );
        rejected++;
      }
      expect(engine.project.sameContent(initial), isTrue, reason: reason);
    }
    expect(rejected, greaterThan(0));
    expect(accepted, greaterThan(0));
    final prior = engine.project;
    expect(
      () => engine.execute([
        const SetPreferredOccurrence('sheet_contact', 'dev_reference'),
        const DeleteWire('sheet_contact', 'absent'),
      ]),
      throwsA(isA<EcadException>()),
    );
    expect(engine.project, same(prior));
    final remote = prior.pages[1];
    engine.execute([
      UpdateDevice(
        remote.id,
        remote.devices.last.copyWith(showReferences: false),
      ),
    ]);
    expect(
      check(prior, engine.project, reason: 'local edit after rollback'),
      isEmpty,
    );
    for (final value in ['one', 'two', 'three']) {
      final before = engine.project;
      engine.execute([
        SetProjectDocumentFields({'unused': value}),
      ]);
      expect(check(before, engine.project, reason: value), isEmpty);
    }
    engine.undoSteps(4);
    expect(engine.project.sameContent(prior), isTrue);
    expect(check(prior, engine.project, reason: 'undo history'), isEmpty);
    engine.redoSteps(4);
    expect(check(prior, engine.project, reason: 'redo history'), isEmpty);
    expect(engine.project.documentFields['unused'], 'three');
  });

  test('overflow is rejected on issue and cannot trap saved locks', () {
    final base = FrameTemplates.builtin;
    final initial = EcadProject(
      id: 'p',
      name: 'Frames',
      pages: [
        for (final id in ['a', 'b']) Sheet(id: id, name: id, number: id),
      ],
      frameTemplates: [
        base.copyWith(
          titleBlock: base.titleBlock.copyWith(
            fields: [
              base.titleBlock.fields.first.copyWith(
                text: '{{document.note}}' * 20,
              ),
            ],
          ),
        ),
      ],
      documentFields: {'note': 'z' * 1800},
    );
    final engine = ProjectEngine(initial);
    expect(
      () => engine.execute([const SetSheetLocked('a', true)]),
      failsWith('limit_exceeded'),
    );
    expect(engine.project, same(initial));
    expect(engine.canUndo, isFalse);
    final saved = initial.copyWith(
      pages: [for (final page in initial.pages) page.copyWith(locked: true)],
    );
    for (final first in ['a', 'b']) {
      final reopened = ProjectEngine(saved);
      for (final id in [first, first == 'a' ? 'b' : 'a']) {
        reopened.execute([SetSheetLocked(id, false)]);
        expect(reopened.project.sheetById(id)!.locked, isFalse);
      }
      reopened.undoSteps(2);
      expect(reopened.project.sameContent(saved), isTrue);
      reopened.redoSteps(2);
      reopened.execute([
        SetProjectDocumentFields({'note': 'OK'}),
      ]);
      reopened.execute([SetSheetLocked(first, true)]);
      expect(reopened.project.sheetById(first)!.locked, isTrue);
    }
  });

  test('mutual sheet references never force renumbering on unlock', () {
    final base = FrameTemplates.builtin;
    const section = SheetSection(id: 's', number: '9', name: 'Section');
    final p = EcadProject(
      id: 'paired',
      name: 'Two sheets',
      sections: const [section],
      pages: [
        for (final id in ['1', '2'])
          Sheet(
            id: 's$id',
            name: id,
            number: '9.$id',
            locked: true,
            sectionId: section.id,
          ),
      ],
      frameTemplates: [
        base.copyWith(
          titleBlock: base.titleBlock.copyWith(
            fields: [
              base.titleBlock.fields.first.copyWith(
                text: '{{sheet.previous}} {{sheet.next}}',
              ),
            ],
          ),
        ),
      ],
    );
    for (final first in ['s1', 's2']) {
      final engine = ProjectEngine(p)
        ..execute([SheetOrganizer(p).setSeparator('-')]);
      engine.execute([SetSheetLocked(first, false)]);
      expect(engine.project.pages.map((s) => s.number), ['9.1', '9.2']);
      expect(engine.project.pages.singleWhere((s) => !s.locked).id, first);
      engine.execute([SetSheetLocked(first == 's1' ? 's2' : 's1', false)]);
      engine.undoSteps(3);
      expect(engine.project.sameContent(p), isTrue);
      engine.redoSteps(3);
      expect(engine.project.pages.map((s) => s.number), ['9.1', '9.2']);
    }
  });

  test(
    'component text readers cover a repaginated report even without local occurrences',
    () {
      final seed = DemoProject.create(language: 'en');
      final cover = Sheet(
        id: 'cover',
        name: 'Cover',
        number: '0',
        locked: true,
      );
      final before = seed.copyWith(pages: [cover, ...seed.pages]);
      final index = SchematicIndex(before);
      for (final note in ['a short note', 'wide text ' * 450]) {
        final part = before.components.first.copyWith(note: note);
        final after = before.copyWith(
          components: [part, ...before.components.skip(1)],
        );
        final changed =
            !PrintedDocument(
              before,
            ).sheet(cover).sameAs(PrintedDocument(after).sheet(cover));
        final readers = index.componentTextReaders(before, after, part.id);
        expect(readers.contains(cover), changed);
        expect(changed, note.length > 100);
        final engine = ProjectEngine(before);
        void edit() => engine.execute([UpdateComponent(part)]);
        if (changed) {
          expect(edit, failsWith('locked_sheet'));
          expect(engine.project, same(before));
        } else {
          edit();
          expect(engine.undo(), isTrue);
          expect(engine.project.sameContent(before), isTrue);
        }
      }
    },
  );

  test('wrapped and truncated fields compare the visible lines', () {
    final base = FrameTemplates.builtin;
    for (final (before, after) in [
      ('Field  value', 'Field value'),
      ('${'detail ' * 60}first', '${'detail ' * 60}second'),
    ]) {
      final original = EcadProject(
        id: 'frames',
        name: 'Documentation',
        pages: [Sheet(id: 'a', name: 'Cover', number: '1', locked: true)],
        documentFields: {'note': before},
        frameTemplates: [
          base.copyWith(
            titleBlock: base.titleBlock.copyWith(
              fields: [
                base.titleBlock.fields.first.copyWith(
                  text: '{{document.note}}',
                  overflow: FrameTextOverflow.wrap,
                ),
              ],
            ),
          ),
        ],
      );
      final engine = ProjectEngine(original);
      engine.execute([
        SetProjectDocumentFields({'note': after}),
      ]);
      expect(engine.project.documentFields['note'], after);
      expect(engine.undo(), isTrue);
      expect(engine.redo(), isTrue);
      expect(
        () => engine.execute([
          SetProjectDocumentFields({'note': 'Changed'}),
        ]),
        failsWith('locked_sheet'),
      );
    }
  });

  test(
    'a locked report protects the original searchable cell after wrapping',
    () {
      final seed = DemoProject.create(language: 'en');
      final component = seed.components.first;
      final original = seed.copyWith(
        pages: [
          for (final p in seed.pages) p.copyWith(locked: p.report != null),
        ],
        components: [
          component.copyWith(description: 'Relay  assembly'),
          ...seed.components.skip(1),
        ],
      );
      final engine = ProjectEngine(original);
      expect(
        () => engine.execute([
          UpdateComponent(component.copyWith(description: 'Relay assembly')),
        ]),
        failsWith('locked_sheet'),
      );
      expect(engine.canUndo, isFalse);
      expect(
        () => engine.execute([
          UpdateComponent(component.copyWith(description: 'Relay')),
        ]),
        failsWith('locked_sheet'),
      );
    },
  );

  test(
    'effective title fields ignore overrides, normalized dates and cancelling edits',
    () {
      final base = FrameTemplates.builtin;
      final page = Sheet(
        id: 'cover',
        name: 'Cover',
        number: '0',
        locked: true,
        documentFields: const {'local': 'unchanged'},
      );
      final p = EcadProject(
        id: 'book',
        name: 'Book',
        documentLanguage: 'cs',
        pages: [page],
        documentFields: const {
          'issueDate': '2026-01-03',
          'start': 'a',
          'end': 'bc',
        },
        frameTemplates: [
          base.copyWith(
            titleBlock: base.titleBlock.copyWith(
              fields: [
                base.titleBlock.fields.first.copyWith(
                  text:
                      '{{document.issueDate}} {{document.local}} {{document.start}}{{document.end}}',
                ),
              ],
            ),
          ),
        ],
      );
      final engine = ProjectEngine(p);
      final date = Msg.calendarDate(2026, 1, 3).render('cs');
      engine.execute([
        SetProjectDocumentFields({
          ...p.documentFields,
          'issueDate': date,
          'local': 'overridden',
        }),
      ]);
      engine.execute([
        SetProjectDocumentFields({
          ...engine.project.documentFields,
          'start': 'ab',
          'end': 'c',
        }),
      ]);
      expect(
        PrintedDocument(
          p,
        ).sheet(page).sameAs(PrintedDocument(engine.project).sheet(page)),
        isTrue,
      );
      expect(
        () => engine.execute([
          SetProjectDocumentFields({...p.documentFields, 'start': 'different'}),
        ]),
        failsWith('locked_sheet'),
      );
      engine.undoSteps(2);
      expect(engine.project.sameContent(p), isTrue);
    },
  );

  test(
    'a shared field keeps the drawing and refreshes the report revision',
    () {
      final p = DemoProject.create();
      final engine = ProjectEngine(p);
      final printed = PrintedDocument(p);
      final rows = printed.sheet(p.pages.last).reportPages;
      final symbols = printed.sheet(p.pages.first).symbols;
      engine.execute([
        SetProjectDocumentFields({'unused': 'field'}),
      ]);
      final next = PrintedDocument(engine.project);
      expect(next.sheet(p.pages.last).reportPages, same(rows));
      expect(next.sheet(p.pages.first).symbols, same(symbols));
      expect(
        next.sheet(p.pages.last).report!.sourceRevision,
        engine.project.revision,
      );
      expect(
        () => engine.execute([
          SetProjectDocumentFields({'bad key': 'x'}),
        ]),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => engine.execute([
          SetProjectDocumentFields({'note': 'x' * 40000}),
        ]),
        throwsA(isA<EcadException>()),
      );
      expect(engine.undoHistory, hasLength(1));
    },
  );
}
