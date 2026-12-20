// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-core/src/forms/tests.rs and
// crates/openecraft-core/src/render/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'localization_test.dart' show pdfText;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test('fit keeps a long value intact and honours explicit lines', () async {
    const code = 'PN-7896012345678';
    final source = FrameTemplates.builtin;
    final template = source.copyWith(
      titleBlock: FrameTitleBlock(
        widthMm: 160,
        heightMm: 36,
        fields: const [
          FrameField(
            id: 'code',
            rectMm: RectMm(x: 2, y: 1, width: 42, height: 33),
            fontSizeMm: 7,
            text: '{{document.documentNumber}}',
          ),
          FrameField(
            id: 'desc',
            rectMm: RectMm(x: 55, y: 1, width: 100, height: 32),
            text: '{{project.description}}',
          ),
        ],
      ),
    );
    final p = EcadProject(
      id: 'sheet',
      name: 'Plant',
      description: 'Čerpadlo A & B\n<Panel>',
      frameTemplates: [template],
      documentFields: const {'documentNumber': code},
      pages: [Sheet(id: 'first', number: '1', name: 'Frame')],
    );
    final frame = layoutDocument(p).pages.single.frame;
    final line = frame.lines.singleWhere((l) => l.text == code);
    expect(line.fontSize, inExclusiveRange(2, 7));
    expect(frame.overflowFieldIds, isEmpty);
    expect(
      frame.lines.map((l) => l.text),
      containsAllInOrder(['Čerpadlo A & B', '<Panel>']),
    );
    final export = ProjectExportService();
    final svg = export.svg(p);
    expect(svg, contains('>$code</text>'));
    expect(svg, contains('Čerpadlo A &amp; B'));
    expect(svg, contains('&lt;Panel&gt;'));
    if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
      final text = await pdfText(await export.pdf(p), python);
      expect(text, contains(code));
      expect(text, contains('Čerpadlo A & B'));
    }
  });
}
