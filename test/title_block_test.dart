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
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/widgets/frame_settings_draft.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'frame_settings_test.dart' show mount, click, select, sample;
import 'localization_test.dart' show pdfText;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'a project chooses a title by sheet type, copies it independently and undoes the choice',
    (tester) async {
      final base = sample();
      final block = FrameTitleBlock(
        widthMm: 125,
        heightMm: 19,
        fields: const [
          FrameField(
            id: 'caption',
            text: 'Cut sheet',
            rectMm: RectMm(x: 1, y: 1, width: 100, height: 10),
          ),
        ],
      );
      final source = FrameTemplates.builtin.copyWith(
        id: 'type-title',
        name: 'Alternate',
        titleBlock: block,
      );
      final app = EditorController(
        initialProject: base.copyWith(
          frameTemplates: [...base.frameTemplates, source],
        ),
      );
      addTearDown(app.dispose);
      await mount(tester, app);
      await click(tester, l10n.frameTitlesByType);
      await select(tester, SheetType.multiLine.label, 'Alternate');
      await click(tester, l10n.save);
      expect(app.undoHistory, hasLength(1));
      expect(ProjectExportService().svg(app.project), contains('Cut sheet'));
      final draft = FrameSettingsDraft(app.project, sheetId: 's1');
      expect(draft.uses(source.id), 2);
      expect(() => draft.delete(source.id), throwsFormatException);
      final local = draft.copyForSelection(draft.selectedTemplate!);
      expect(local.titleBlock.heightMm, 19);
      expect(draft.uses(source.id), 1);
      app.undo();
      expect(
        ProjectExportService().svg(app.project),
        isNot(contains('Cut sheet')),
      );
    },
  );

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
