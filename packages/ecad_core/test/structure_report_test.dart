// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('an unstructured project has contents but no invented identifiers', () {
    final p = DemoProject.create();
    final rows = StructureReport(p);
    expect(rows.sections, isEmpty);
    expect(rows.identifiers, isEmpty);
    expect(rows.documents, isEmpty);
    expect(rows.contents.map((r) => r.sheet), p.pages);
    expect(rows.contents[1].componentIds, ['component_relay']);
    expect(rows.contents[1].designation, '02');
  });

  test(
    'contents retain nested section paths and the saved numbers of locked pages',
    () {
      final p = EcadProject(
        id: 'book',
        name: 'Book',
        sections: const [
          SheetSection(
            id: 'nested',
            number: '3',
            name: 'Detail',
            parentId: 'root',
          ),
          SheetSection(id: 'root', number: 'A', name: 'Supply'),
          SheetSection(id: 'empty', number: 'B', name: 'Empty'),
        ],
        pages: [
          Sheet(
            id: 's1',
            number: 'A.3.1',
            name: 'Detail',
            sectionId: 'nested',
            documentCode: 'D',
          ),
          Sheet(
            id: 's2',
            number: '01',
            locked: true,
            name: 'Supply',
            sectionId: 'root',
            documentCode: 'd',
          ),
        ],
      );
      final rows = StructureReport(p);
      expect(rows.sections.map((s) => s.number), ['A', 'A.3', 'B']);
      expect(rows.sections.map((s) => s.sheets.length), [2, 1, 0]);
      expect(rows.documents.single.code, 'D');
      expect(rows.documents.single.sheets, p.pages);
      expect(rows.contents.first.sections.map((s) => s.name), [
        'Supply',
        'Detail',
      ]);
      expect(rows.contents.map((r) => r.designation), ['&D/A.3.1', '&d/01']);
      expect(rows.contents.first.sections.clear, throwsUnsupportedError);
    },
  );

  test(
    'each aspect counts actual component identities, including the strip context',
    () {
      final base = terminalProject(const {
        'a': Vec2(200, 300),
        'b': Vec2(420, 300),
      });
      final context = StructureContext(
        functionPath: ['F10'],
        locationPath: ['C', 'B'],
        productPath: ['B'],
      );
      final strip = base.terminalStrips.single;
      final p = base.copyWith(
        pages: [
          base.pages.single.copyWith(structure: context),
          Sheet(
            id: 'empty',
            name: 'Empty',
            number: '2',
            structure: StructureContext(
              functionPath: ['F2'],
              locationPath: ['c', 'b'],
            ),
          ),
        ],
        terminalStrips: [
          strip.copyWith(
            reference: ComponentReference(
              context: context,
              localDesignation: 'X1',
            ),
          ),
        ],
        components: [
          ...base.components,
          const Component(id: 'literal', designation: '=F2+Z-Q1'),
        ],
      );
      final rows = StructureReport(p);
      expect(rows.identifiers.map((r) => r.designation), [
        '=F2',
        '=F10',
        '+C+B',
        '-B',
      ]);
      expect(rows.identifiers.first.components, isEmpty);
      final location = rows.identifiers.singleWhere(
        (r) => r.aspect == StructureAspect.location,
      );
      expect(location.sheets, p.pages);
      expect(location.components.map((c) => c.id), [
        'component_a',
        'component_b',
      ]);
      expect(location.strips.single.id, 'strip');
      expect(StructureReport(p), same(rows));
      expect(StructureReport(base).identifiers, isEmpty);
    },
  );
}
