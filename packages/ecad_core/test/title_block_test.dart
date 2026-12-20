// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-core/src/forms/tests.rs and
// crates/openecraft-core/src/render/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

FrameTemplate _template(String text) => FrameTemplates.builtin.copyWith(
  titleBlock: FrameTitleBlock(
    widthMm: 180,
    heightMm: 24,
    fields: [
      FrameField(
        id: 'info',
        rectMm: const RectMm(x: 1, y: 1, width: 175, height: 20),
        text: text,
      ),
    ],
  ),
);

EcadProject _project(String text) => EcadProject(
  id: 'doc',
  name: 'Drawing',
  description: 'Line one\nLine two',
  frameTemplates: [_template(text)],
  documentFields: const {'customer': 'Plant', 'drawingRevision': '12'},
  pages: [
    Sheet(id: 's1', name: 'Start', number: 'S1'),
    Sheet(
      id: 's2',
      name: 'Relay',
      number: 'R2',
      structure: StructureContext(functionPath: ['F'], locationPath: ['C']),
      documentCode: 'EL',
      documentFields: const {
        'customer': '',
        'drawingRevision': '{{page.number}}',
      },
    ),
    Sheet(
      id: 's3',
      name: 'End',
      number: 'T3',
      frame: const FrameChoice.inherit(zones: false),
    ),
  ],
);

String _bound(EcadProject project, int index) {
  final s = project.pages[index];
  final layout = layoutFrameGeometry(
    s.paperSizeMm,
    resolveSheetFrame(project, s),
  );
  return bindFrame(
    layout,
    project,
    s,
    FramePageContext(
      number: fullPageDesignation(s),
      documentIndex: index + 1,
      documentCount: project.pages.length,
    ),
  ).texts.last.text;
}

void main() {
  test('each available binding resolves, missing custom fields are blank', () {
    final all = [...frameBuiltinBindings, 'document.unset'];
    final project = _project(all.map((k) => '{{$k}}').join('|'));
    final values = Map.fromIterables(all, _bound(project, 1).split('|'));
    expect(values['page.number'], '=F+C&EL/R2');
    expect(values['project.description'], 'Line one\nLine two');
    expect(values['sheet.structure'], '=F+C');
    expect(values['document.unset'], '');
    expect(values['project.sheetCount'], '3');
    expect(values['frame.rowCount'], '7');
    expect(values['frame.columnCount'], '10');
  });
  test(
    'neighbours and grid ranges follow order and disappear without strips',
    () {
      final p = _project(
        '{{sheet.previous}}|{{sheet.next}}|{{frame.firstColumn}}|{{frame.lastColumn}}|{{document.customer}}|{{document.drawingRevision}}',
      );
      expect(_bound(p, 0), '|=F+C&EL/R2|1|10|Plant|12');
      expect(_bound(p, 1), 'S1|T3|1|10||{{page.number}}');
      expect(_bound(p, 2), '=F+C&EL/R2||||Plant|12');
      final reversed = p.copyWith(pages: p.pages.reversed.toList());
      expect(_bound(reversed, 1), 'T3|S1|1|10||{{page.number}}');
    },
  );
}
