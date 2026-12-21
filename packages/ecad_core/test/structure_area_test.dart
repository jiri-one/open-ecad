// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

StructureArea area(
  String id,
  String location, {
  Vec2 start = Vec2.zero,
  Vec2 end = const Vec2(500, 500),
  String? function,
}) => StructureArea(
  id: id,
  start: start,
  end: end,
  structure: StructureContext(
    locationPath: [location],
    functionPath: [if (function != null) function],
  ),
);

EcadProject book({bool locked = false}) {
  final demo = DemoProject.create();
  return demo.copyWith(
    components: [
      demo.components.first.copyWith(
        designation: null,
        reference: ComponentReference(
          context: StructureContext(
            locationPath: ['A', 'R1'],
            productPath: ['M'],
          ),
          manual: [StructureAspect.product],
          localDesignation: 'K1',
        ),
      ),
      ...demo.components.skip(1),
    ],
    pages: [
      demo.pages.first.copyWith(
        structure: StructureContext(functionPath: ['F'], productPath: ['P']),
      ),
      demo.pages[1].copyWith(locked: locked),
      ...demo.pages.skip(2),
    ],
  );
}

Matcher fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));
EcadCommand roundtrip(EcadCommand command) =>
    EcadCommand.fromJson(jsonDecode(jsonEncode(command.toJson())));

void main() {
  test(
    'main wiring insertion point chooses each aspect once, independently',
    () {
      final project = book(), page = project.pages.first;
      final engine = ProjectEngine(project);
      final outer = area('outer', 'Cab', function: 'W');
      final inner = area('inner', 'Bay', start: const Vec2(300, 250));
      final draft = page.copyWith(structureAreas: [inner, outer]);
      final row = structureSuggestions(project, draft).single;
      expect(row.next.full, '=W+Bay-M-K1');
      expect(row.aspects.last.manual, isTrue);
      expect(structureSuggestions(project, project.pages[1]), isEmpty);
      expect(project.components.first.designation, '+A+R1-M-K1');
      engine.execute([
        UpdateSheet(draft),
        roundtrip(ApplyStructureSuggestions(page.id)),
      ], expectedRevision: project.revision);
      expect(engine.project.components.first.designation, '=W+Bay-M-K1');
      final loaded = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project.toJson())),
      );
      expect(loaded.sameContent(engine.project), isTrue);
      expect(loaded.components.first.reference!.manual, {
        StructureAspect.product,
      });
      engine.undo();
      expect(engine.project.sameContent(project), isTrue);
      engine.redo();
      engine.execute([UpdateSheet(page)]);
      expect(engine.project.components.first.designation, '=W+Bay-M-K1');
      expect(
        structureSuggestions(engine.project, page).single.next.full,
        '=F-M-K1',
      );
    },
  );
  test('edge, overlap and coincident outlines never depend on draw order', () {
    final p = book(), s = p.pages.first;
    for (final x in [300.0, 250.0, 0.0]) {
      final a = area('left', 'L', end: Vec2(600 - x, 500)),
          b = area('right', 'R', start: Vec2(x, 0), end: const Vec2(600, 500));
      final sheet = s.copyWith(structureAreas: [a, b]);
      final engine = ProjectEngine(p);
      expect(
        () => engine.execute([
          UpdateSheet(sheet),
          ApplyStructureSuggestions(s.id),
        ]),
        fails('structure_area_conflict'),
      );
      expect(engine.project, same(p));
      expect(
        structureSuggestions(
          p,
          s.copyWith(structureAreas: [b, a]),
        ).single.conflict,
        isTrue,
      );
      final shared =
          structureSuggestions(
            p,
            s.copyWith(structureAreas: [a, b.copyWith(structure: a.structure)]),
          ).single;
      expect(shared.conflict, isFalse);
      expect(shared.aspects[1].sources, hasLength(2));
      engine.execute([
        UpdateSheet(sheet),
        roundtrip(
          ApplyStructureSuggestions(s.id, {
            ('component_relay', StructureAspect.location): 'right',
          }),
        ),
      ]);
      expect(engine.project.components.first.designation, '=F+R-M-K1');
    }
  });
  test(
    'only area changes count, including in copies, templates and history',
    () {
      final p = book(), s = p.pages.first;
      final sheet = s.copyWith(structureAreas: [area('box', 'A')]);
      final engine = ProjectEngine(p)..execute([UpdateSheet(sheet)]);
      expect(engine.project.sameContent(p), isFalse);
      final saved = SheetTemplates.capture(engine.project, sheet, 'T');
      final copy = SheetTemplates.copyContents(
        engine.project,
        saved.sheet,
        sheet.copyWith(id: 'other', number: '9'),
        origin: saved.content,
      );
      engine.execute(copy);
      expect(engine.project.pages.last.structureAreas.single.id, isNot('box'));
      engine.undo();
      engine.execute([
        RenameStructureBranch(StructureAspect.location, ['A'], ['B']),
      ]);
      expect(
        engine.project.pages.first.structureAreas.single.structure.prefix,
        '+B',
      );
      expect(engine.project.components.first.reference!.manual, {
        StructureAspect.product,
      });
    },
  );
  test(
    'invalid geometry, duplicate IDs and printed collisions roll back the batch',
    () {
      final p = book(), s = p.pages.first;
      final engine = ProjectEngine(p);
      for (final a in [
        area('bad', 'B', start: const Vec2(double.nan, 10)),
        area('bad', 'B', end: Vec2.zero),
        area(s.id, 'B'),
      ]) {
        expect(
          () => engine.execute([
            UpdateSheet(s.copyWith(structureAreas: [a])),
          ]),
          throwsA(isA<EcadException>()),
        );
      }
      expect(
        () => engine.execute([
          UpdateSheet(s.copyWith(structureAreas: [area('box', 'R')])),
          const AddComponent(Component(id: 'other', designation: '=F+R-M-K01')),
          ApplyStructureSuggestions(s.id),
        ]),
        fails('duplicate_designation'),
      );
      expect(engine.project, same(p));
      expect(engine.canUndo, isFalse);
    },
  );
  test(
    'foreign printed label on locked sheet protects move, rename and adoption',
    () {
      final p = book(locked: true);
      for (final cmd in [
        RenameStructureBranch(StructureAspect.location, ['A'], ['B']),
        MoveStructureBranch(StructureAspect.location, ['A'], ['B', 'A']),
        ApplyStructureSuggestions(p.pages.first.id),
      ]) {
        expect(() => ProjectEngine(p).execute([cmd]), fails('locked_sheet'));
      }
    },
  );
  test(
    'separate branch move includes areas and rejects occupied destinations',
    () {
      final p = book(), s = p.pages.first;
      final engine = ProjectEngine(p)..execute([
        UpdateSheet(s.copyWith(structureAreas: [area('box', 'B')])),
      ]);
      final before = engine.project;
      final aspect = StructureAspect.location;
      expect(
        () => engine.execute([
          RenameStructureBranch(aspect, ['A', 'R1'], ['C', 'R1']),
        ]),
        fails('invalid_structure'),
      );
      expect(
        () => engine.execute([
          MoveStructureBranch(aspect, ['A', 'R1'], ['B']),
        ]),
        fails('duplicate_structure_branch'),
      );
      engine.execute([
        roundtrip(MoveStructureBranch(aspect, ['A', 'R1'], ['C', 'R1'])),
      ]);
      expect(structureDifferences(before, engine.project).single, (
        '+A+R1-M-K1',
        '+C+R1-M-K1',
      ));
    },
  );
}
