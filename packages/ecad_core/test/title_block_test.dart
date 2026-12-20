// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-core/src/forms/tests.rs and
// crates/openecraft-core/src/render/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:image/image.dart' as raster;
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
  const logoData =
      'iVBORw0KGgoAAAANSUhEUgAAAAQAAAACCAIAAADwyuo0AAAAEElEQVR4nGPYLdkCRwzIHACNkgrBjeAHkQAAAABJRU5ErkJggg==';
  const box = RectMm(x: 146, y: 2, width: 32, height: 8);
  final base = FrameTemplates.builtin;
  final logo = FrameLogo(rectMm: box, imageData: logoData);
  final template = base.copyWith(
    titleBlock: base.titleBlock.copyWith(logo: logo),
  );
  final project = EcadProject(
    id: 'frames',
    name: 'Sheets',
    frameTemplates: [template],
    pages: [Sheet(id: 's', name: 'Drawing', number: '1')],
  );
  final replacement = FrameLogo(
    rectMm: box,
    imageData: base64Encode(
      raster.encodePng(raster.Image(width: 4, height: 2)),
    ),
  );
  for (final change
      in <String, EcadCommand>{
        'title source by sheet type': SetProjectFrame(
          project.defaultFrame.copyWith(
            titles: FrameTitleSources({SheetType.multiLine: null}),
          ),
        ),
        'sheet title visibility': const SetSheetFrame(
          's',
          FrameChoice.inherit(titleBlock: false),
        ),
        'column numbering': UpdateFrameTemplate(
          template.copyWith(
            zones: template.zones.copyWith(numbering: FrameNumbering.project),
          ),
        ),
        'grid pitch': UpdateFrameTemplate(
          template.copyWith(
            zones: template.zones.copyWith(pitch: FramePitch.mm50),
          ),
        ),
        'logo pixels': UpdateFrameTemplate(
          template.copyWith(
            titleBlock: template.titleBlock.copyWith(logo: replacement),
          ),
        ),
        'logo position': UpdateFrameTemplate(
          template.copyWith(
            titleBlock: template.titleBlock.copyWith(
              logo: logo.withRect(box.copyWith(x: 140)),
            ),
          ),
        ),
      }.entries) {
    test('changing only ${change.key} makes one undoable edit', () {
      final engine = ProjectEngine(project);
      engine.execute([change.value]);
      final changed = engine.project;
      expect(changed.sameContent(project), isFalse);
      engine.execute([change.value]);
      expect(engine.undoHistory, hasLength(1));
      engine.undo();
      expect(engine.project.sameContent(project), isTrue);
      engine.redo();
      expect(engine.project.sameContent(changed), isTrue);
    });
  }

  test(
    'a template carries its PNG, preserves its aspect ratio and supplies shared logo slots',
    () {
      final base = FrameTemplates.builtin;
      final logo = FrameLogo(rectMm: box, imageData: logoData);
      final embedded = base.copyWith(
        titleBlock: base.titleBlock.copyWith(logo: logo),
      );
      final decoded = FrameTemplateCodec.decode(
        FrameTemplateCodec.encode(embedded),
      );
      expect(decoded.titleBlock.logo!.imageData, logoData);
      final inherited = base.copyWith(
        id: 'shared',
        titleBlock: base.titleBlock.copyWith(
          projectLogoRectMm: const RectMm(x: 2, y: 1, width: 12, height: 12),
        ),
      );
      expect(FrameTemplateCodec.encode(inherited), isNot(contains(logoData)));
      final p = _project('Logo').copyWith(
        frameTemplates: [decoded, inherited],
        pages: [
          Sheet(id: 'first', number: '1', name: 'Logo'),
          Sheet(
            id: 'second',
            number: '2',
            name: 'Default',
            frame: const FrameChoice.template('shared'),
          ),
          Sheet(
            id: 'off',
            number: '3',
            name: 'Disabled',
            frame: const FrameChoice.inherit(titleBlock: false),
          ),
        ],
      );
      final project = EcadProject.fromJson(p.toJson());
      requireValidProject(project);
      FrameGeometry layout(EcadProject project, int i) {
        final s = project.pages[i];
        return layoutFrameGeometry(
          s.paperSizeMm,
          resolveSheetFrame(project, s),
        );
      }

      final first = layout(project, 0);
      final a = first.logo!.rectMm;
      expect(a.x, first.titleBlockRectMm!.x + 154);
      expect(a.y, first.titleBlockRectMm!.y + 2);
      expect(a.width, 16);
      expect(a.height, 8);
      expect(first.titleFieldSlots.first.rectMm.right, lessThan(a.x));
      final other = layout(project, 1);
      expect(other.logo!.imageData, logoData);
      expect(other.logo!.rectMm.y, other.titleBlockRectMm!.y + 4);
      expect(other.logo!.rectMm.height, 6);
      expect(layout(project, 2).logo, isNull);
      expect(
        layout(project.copyWith(frameTemplates: [base, inherited]), 1).logo,
        isNull,
      );
      expect(project.pages.expand((s) => s.graphics), isEmpty);
    },
  );
  test(
    'a title logo has bounded image data and a single source inside its block',
    () {
      final truncated = base64Encode(base64Decode(logoData).sublist(0, 33));
      for (final value in [
        'https://invalid.example/logo.png',
        truncated,
        'A' * (FrameLimits.logoChars + 4),
      ]) {
        expect(
          () => FrameLogo(rectMm: box, imageData: value),
          throwsA(isA<EcadException>()),
        );
      }
      final base = FrameTemplates.builtin;
      final logo = FrameLogo(rectMm: box, imageData: logoData);
      for (final b in [
        base.titleBlock.copyWith(logo: logo.withRect(box.copyWith(x: 170))),
        base.titleBlock.copyWith(projectLogoRectMm: box.copyWith(width: 0)),
        base.titleBlock.copyWith(logo: logo, projectLogoRectMm: box),
      ]) {
        expect(
          () => base.copyWith(titleBlock: b).validate(),
          throwsA(isA<EcadException>()),
        );
      }
    },
  );

  test(
    'changing a sheet type replaces only the title and survives undo and the codec',
    () {
      final base = _project('Base');
      final source = _template('Panel {{page.number}}').copyWith(
        id: 'panel',
        name: 'Panel',
        marginsMm: const FrameMargins(left: 23),
        titleBlock: _template(
          'Panel {{page.number}}',
        ).titleBlock.copyWith(heightMm: 32),
      );
      final engine = ProjectEngine(
        base.copyWith(frameTemplates: [...base.frameTemplates, source]),
      );
      final choice = FrameChoice.template(
        FrameTemplates.builtinId,
        titles: FrameTitleSources({
          SheetType.singleLine: 'panel',
          SheetType.form: null,
        }),
      );
      engine.execute([
        SetProjectFrame(choice),
        const SetSheetType('s1', SheetType.singleLine),
      ]);
      final project = EcadProject.fromJson(engine.project.toJson());
      final first = project.pages.first;
      final frame = resolveSheetFrame(project, first);
      final geometry = layoutFrameGeometry(first.paperSizeMm, frame);
      expect(geometry.titleBlockRectMm!.height, 32);
      expect(geometry.borderRectMm!.x, 10);
      expect(_bound(project, 0), 'Panel S1');
      expect(_bound(project, 1), 'Base');
      final custom = first.copyWith(
        frame: const FrameChoice.template(FrameTemplates.builtinId),
      );
      expect(resolveSheetFrame(project, custom)!.titleSource, isNull);
      final form = first.copyWith(type: SheetType.form);
      expect(resolveSheetFrame(project, form)!.titleBlock, isFalse);
      expect(
        resolveSheetFrame(
          project,
          form.copyWith(frame: const FrameChoice.inherit(titleBlock: true)),
        )!.titleBlock,
        isTrue,
      );
      expect(
        () => engine.execute([const DeleteFrameTemplate('panel')]),
        throwsA(isA<EcadException>()),
      );
      engine.undo();
      expect(_bound(engine.project, 0), 'Base');
      engine.redo();
      expect(_bound(engine.project, 0), 'Panel S1');
    },
  );
  test(
    'even dormant title choices reject missing and unrecognised references',
    () {
      final project = _project('Current');
      expect(
        () => validateProjectFrames(
          project.copyWith(
            defaultFrame: FrameChoice.template(
              FrameTemplates.builtinId,
              titles: FrameTitleSources({SheetType.form: 'missing'}),
            ),
          ),
        ),
        throwsA(isA<EcadException>()),
      );
      expect(
        () => FrameChoice.fromJson({
          'mode': 'template',
          'templateId': 'base',
          'titleBlocks': {'unknown': 'panel'},
        }),
        throwsA(isA<EcadException>()),
      );
    },
  );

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
