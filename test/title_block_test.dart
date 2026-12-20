// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-core/src/forms/tests.rs and
// crates/openecraft-core/src/render/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/frame_layout.dart';
import 'package:open_ecad/services/frame_template_files.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/widgets/frame_settings_draft.dart';
import 'package:open_ecad/widgets/frame_template_preview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'frame_settings_test.dart' show mount, click, select, sample;
import 'frame_template_editor_test.dart' show fieldPoint, openEditor;
import 'localization_test.dart' show pdfText;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const png =
      'iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAIAAADwyuo0AAAAEElEQVR4nGPYLdkCRwzIHACNkgrBjeAHkQAAAABJRU5ErkJggg==';
  const box = RectMm(x: 146, y: 2, width: 32, height: 8);
  EcadProject withLogo([String pixels = png]) {
    final source = FrameTemplates.builtin;
    return EcadProject(
      id: 'test',
      name: 'Document',
      frameTemplates: [
        source.copyWith(
          titleBlock: source.titleBlock.copyWith(
            logo: FrameLogo(rectMm: box, imageData: pixels),
          ),
        ),
      ],
      pages: [Sheet(id: 'first', number: '1', name: 'First')],
    );
  }

  test('damaged compressed pixels are rejected when loading a project', () {
    final project = withLogo().toJson();
    final block =
        ((project['frameTemplates'] as List).single as Map)['titleBlock']
            as Map;
    (block['logo'] as Map)['imageData'] =
        'iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAIAAADwyuo0AAAAFElEQVRubyBjb21wcmVzc2VkIHBpeGVsc8HHtssAAAAASUVORK5CYII=';
    expect(
      () => ProjectPersistence().decode(jsonEncode(project)),
      throwsA(isA<EcadException>()),
    );
  });

  test(
    'a shared logo is a single PDF image even with different positions',
    () async {
      final p = withLogo();
      final source = p.frameTemplates.single;
      final second = source.copyWith(
        id: 'lower',
        titleBlock: source.titleBlock.copyWith(
          logo: source.titleBlock.logo!.withRect(
            box.copyWith(y: 13, width: 20),
          ),
        ),
      );
      final project = p.copyWith(
        frameTemplates: [source, second],
        pages: [
          p.pages.first,
          Sheet(
            id: 'detail',
            number: '2',
            name: 'Detail',
            frame: const FrameChoice.template('lower'),
          ),
          Sheet(id: 'last', number: '3', name: 'Last'),
        ],
      );
      final data = await ProjectExportService().pdf(project);
      expect('/Subtype/Image'.allMatches(latin1.decode(data)), hasLength(1));
    },
  );

  test('a transparent logo shares both its pixels and its PDF mask', () async {
    final image = raster.Image(width: 4, height: 2, numChannels: 4);
    image.setPixelRgba(0, 0, 20, 85, 188, 150);
    final project = withLogo(base64Encode(raster.encodePng(image)));
    final bytes = await ProjectExportService().pdf(
      project.copyWith(
        pages: [...project.pages, Sheet(id: 'copy', number: '2', name: 'Copy')],
      ),
    );
    final pdf = latin1.decode(bytes);
    expect('/Subtype/Image'.allMatches(pdf), hasLength(2));
    expect('/SMask'.allMatches(pdf), hasLength(1));
  });

  test('frame text preserves repeated spaces in SVG', () {
    final project = withLogo().copyWith(name: 'Pump     A & B');
    final svg = ProjectExportService().svg(project);
    expect(svg, contains('xml:space="preserve"'));
    expect(svg, contains('Pump     A &amp; B'));
  });

  testWidgets('a hidden example title remains editable in its template', (
    tester,
  ) async {
    final p = withLogo();
    final app = EditorController(
      initialProject: p.copyWith(
        defaultFrame: FrameChoice.template(
          p.frameTemplates.single.id,
          titles: FrameTitleSources({SheetType.multiLine: null}),
        ),
      ),
    );
    addTearDown(app.dispose);
    await mount(tester, app);
    await click(tester, l10n.editSharedTemplate);
    final preview = tester.widget<FrameTemplatePreview>(
      find.byType(FrameTemplatePreview).last,
    );
    expect(preview.frame.source.geometry.logo, isNotNull);
    await tester.dragFrom(fieldPoint(tester, null), const ui.Offset(-77, 42));
    await tester.pumpAndSettle();
    await click(tester, l10n.applyToDraft);
    await click(tester, l10n.save);
    expect(
      app.project.frameTemplates.single.titleBlock.logo!.rectMm.x,
      lessThan(box.x),
    );
    expect(
      layoutDocument(app.project).pages.single.frame.source.geometry.logo,
      isNull,
    );
  });

  test(
    'a sheet copy keeps the resolved logo after its project source changes',
    () {
      final project = withLogo();
      final base = project.frameTemplates.single;
      final slot = base.copyWith(
        id: 'detail',
        titleBlock: base.titleBlock.copyWith(
          logo: null,
          projectLogoRectMm: box,
        ),
      );
      final source = FrameChoice.template(
        base.id,
        titles: FrameTitleSources({SheetType.multiLine: slot.id}),
      );
      for (final choice in [const FrameChoice.inherit(), source]) {
        final draft = FrameSettingsDraft(
          project.copyWith(
            frameTemplates: [base, slot],
            defaultFrame: source,
            pages: [project.pages.single.copyWith(frame: choice)],
          ),
          sheetId: 'first',
        );
        final copy = draft.copyForSelection(base);
        expect(copy.titleBlock.logo!.imageData, png);
        expect(copy.titleBlock.projectLogoRectMm, isNull);
        draft.replace(FrameTemplates.builtin);
        final page = layoutDocument(draft.project).pages.single;
        expect(page.frame.source.geometry.logo!.imageData, png);
      }
    },
  );

  testWidgets(
    'a move in the title preview updates the logo slot and keeps its proportions',
    (tester) async {
      final initial = withLogo().frameTemplates.single;
      FrameTemplate? changed;
      await openEditor(tester, (value) => changed = value, initial: initial);
      await tester.dragFrom(fieldPoint(tester, null), const ui.Offset(-75, 55));
      await tester.pumpAndSettle();
      await click(tester, l10n.applyToDraft);
      final moved = changed!.titleBlock.logo!;
      expect(moved.rectMm.x, lessThan(box.x));
      expect(moved.rectMm.y, greaterThan(box.y));
      expect(moved.fitted.width / moved.fitted.height, 2);
      expect(moved.bytes, same(initial.titleBlock.logo!.bytes));
    },
  );

  test(
    'the frame painter decodes and centres the logo in paper coordinates',
    () async {
      final frame = layoutDocument(withLogo()).pages.first.frame;
      final rect = frame.source.geometry.logo!.rectMm;
      final ready = Completer<void>();
      void loaded() {
        if (!ready.isCompleted) ready.complete();
      }

      frame.repaint!.addListener(loaded);
      addTearDown(() => frame.repaint!.removeListener(loaded));
      ui.Picture draw() {
        final recorder = ui.PictureRecorder();
        paintFrameLayout(ui.Canvas(recorder)..scale(3), frame);
        return recorder.endRecording();
      }

      draw().dispose();
      await ready.future.timeout(const Duration(seconds: 5));
      final picture = draw();
      final image = await picture.toImage(1260, 891);
      final bytes = (await image.toByteData())!;
      int color(double offset) =>
          bytes.getUint32(
            4 *
                (((rect.y + 4) * 3).floor() * 1260 +
                    ((rect.x + offset) * 3).floor()),
          ) >>
          8;
      expect(color(8), 0xbb1984);
      expect(color(-3), isNot(0xbb1984));
      image.dispose();
      picture.dispose();
    },
  );

  test(
    'SVG and PDF place the same embedded RGB image and suppress a hidden title',
    () async {
      final project = withLogo();
      final exporter = ProjectExportService();
      final svg = exporter.svg(project);
      expect(svg, contains('data:image/png;base64,$png'));
      expect(svg, contains('width="16.000000" height="8.000000"'));
      final pdf = await exporter.pdf(project);
      expect(latin1.decode(pdf), contains('/Subtype/Image'));
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        final worker = await Process.start(python, [
          '-I',
          '-c',
          '''
import json, sys, pymupdf
doc = pymupdf.open(stream=sys.stdin.buffer.read(), filetype="pdf")
print(json.dumps([[v*25.4/72 for v in i["bbox"]] for i in doc[0].get_image_info()]))
''',
        ]);
        final output = worker.stdout.transform(utf8.decoder).join();
        final errors = worker.stderr.transform(utf8.decoder).join();
        worker.stdin.add(pdf);
        await worker.stdin.close();
        expect(await worker.exitCode, 0, reason: await errors);
        final actual =
            ((jsonDecode(await output) as List).single as List).cast<num>();
        final rect =
            layoutDocument(
              project,
            ).pages.first.frame.source.geometry.logo!.rectMm;
        final expected = [rect.x, rect.y, rect.right, rect.bottom];
        for (var i = 0; i < 4; i++) {
          expect(actual[i], closeTo(expected[i], .02));
        }
      }
      final hidden = project.copyWith(
        pages: [
          project.pages.single.copyWith(
            frame: const FrameChoice.inherit(titleBlock: false),
          ),
        ],
      );
      expect(exporter.svg(hidden), isNot(contains('data:image')));
      expect(
        latin1.decode(await exporter.pdf(hidden)),
        isNot(contains('/Subtype/Image')),
      );
    },
  );

  testWidgets(
    'a template logo previews, saves, undoes and removes without creating a sheet object',
    (tester) async {
      final app = EditorController(initialProject: sample());
      addTearDown(app.dispose);
      final files = FrameTemplateFiles(readLogo: () async => base64Decode(png));
      await mount(tester, app, files: files);
      await click(tester, l10n.editSharedTemplate);
      await click(tester, l10n.frameLogoFile);
      final preview = tester.widget<FrameTemplatePreview>(
        find.byType(FrameTemplatePreview).last,
      );
      expect(preview.frame.source.geometry.logo!.imageData, png);
      await click(tester, l10n.applyToDraft);
      expect(app.undoHistory, isEmpty);
      await click(tester, l10n.save);
      expect(app.undoHistory, hasLength(1));
      expect(app.sheet.graphics, isEmpty);
      expect(app.project.frameTemplates.single.titleBlock.logo!.imageData, png);
      app.undo();
      expect(app.project.frameTemplates.single.titleBlock.logo, isNull);
      app.redo();
      await mount(tester, app, files: files);
      await click(tester, l10n.editSharedTemplate);
      await click(tester, l10n.frameLogoRemove);
      await click(tester, l10n.applyToDraft);
      await click(tester, l10n.save);
      expect(app.project.frameTemplates.single.titleBlock.logo, isNull);
    },
  );

  test('cancelled, stale and damaged logo inputs cannot be applied', () async {
    final files = FrameTemplateFiles(readLogo: () async => base64Decode(png));
    expect(
      await FrameTemplateFiles(
        readLogo: () async => null,
      ).importLogo(box, canCommit: () => true),
      isNull,
    );
    await expectLater(
      files.importLogo(box, canCommit: () => false),
      throwsFormatException,
    );
    final bytes = base64Decode(png)..[44] = 0;
    final invalid = FrameTemplateFiles(readLogo: () async => bytes);
    await expectLater(
      invalid.importLogo(box, canCommit: () => true),
      throwsFormatException,
    );
  });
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
