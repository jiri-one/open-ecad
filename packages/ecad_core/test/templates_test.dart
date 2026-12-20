// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  EcadProject reload(EcadProject project) =>
      EcadProject.fromJson(jsonDecode(jsonEncode(project)));
  test('built-in pages set the sheet kind, frame and physical size', () {
    for (final language in ['cs', 'en']) {
      final templates = SheetTemplates.builtins(language);
      for (final t in templates) {
        requireValidProject(reload(t.content));
        expect(resolveSheetFrame(t.content, t.sheet), isNotNull);
      }
      final form = templates.singleWhere((t) => t.sheet.type == SheetType.form);
      expect(form.sheet.paperSizeMm.width, 210);
      expect(form.sheet.paperSizeMm.height, 297);
      expect(form.sheet.locked, isFalse);
      expect(form.name, Msg.templateFormPortrait.render(language));
    }
  });

  test(
    'templates save only referenced dependencies, survive command replay and never nest',
    () {
      final original = DemoProject.create();
      for (final page in original.pages) {
        final t = SheetTemplates.capture(
          original,
          page.copyWith(locked: true),
          '  One sheet  ',
        );
        expect(t.name, 'One sheet');
        expect(t.content.pages.single.locked, isFalse);
        expect(
          t.content.components.length,
          lessThanOrEqualTo(original.components.length),
        );
        if (page == original.pages.first)
          expect(
            t.content.components.length,
            lessThan(original.components.length),
          );
        final engine = ProjectEngine(original);
        void run(EcadCommand command) => engine.execute([
          EcadCommand.fromJson(jsonDecode(jsonEncode(command))),
        ], label: 'template');
        run(AddSheetTemplate(t));
        final saved = engine.project;
        final second = SheetTemplates.capture(saved, page, 'Another');
        expect(second.content.sheetTemplates, isEmpty);
        expect(reload(saved).sheetTemplates.single.toJson(), t.toJson());
        expect(
          () => run(
            AddSheetTemplate(SheetTemplates.capture(saved, page, 'ONE Sheet')),
          ),
          throwsA(isA<EcadException>()),
        );
        expect(engine.project, same(saved));
        expect(engine.undoHistory, hasLength(1));
        expect(
          () => SheetTemplate.fromJson(saved.toJson()),
          throwsA(isA<EcadException>()),
        );
        expect(
          () => EcadCommand.fromJson({
            ...DeleteSheetTemplate(t.id).toJson(),
            'extra': true,
          }),
          throwsA(isA<EcadException>()),
        );
        expect(
          () => run(const DeleteSheetTemplate('absent')),
          throwsA(isA<EcadException>()),
        );
        expect(engine.project, same(saved));
        run(DeleteSheetTemplate(t.id));
        expect(engine.project.sheetTemplates, isEmpty);
        engine.undo();
        expect(engine.project.sheetTemplates.single.toJson(), t.toJson());
        engine.undo();
        expect(engine.project.sheetTemplates, isEmpty);
        engine.redo();
        engine.redo();
        expect(engine.project.sheetTemplates, isEmpty);
      }
    },
  );

  test(
    'project templates keep revision fields and placeholders but drop locks and editing identity',
    () {
      final prototype = ProjectTemplates.builtins('en').first;
      final sheet = prototype.pages.first.copyWith(
        name: r'${LINE} · ${PROJECT}',
        locked: true,
        documentFields: const {'label': r'${COUNT}'},
      );
      final source = prototype.copyWith(
        revision: 45,
        description: r'${LINE} · ${ACTIVE}',
        documentFields: const {
          'drawingRevision': '0',
          'issueDate': '2000-02-01',
          'customer': r'${LINE}',
        },
        pages: [sheet, ...prototype.pages.skip(1)],
        sheetTemplates: [SheetTemplates.capture(prototype, sheet, 'Page')],
      );
      final template = reload(ProjectTemplates.capture(source, ' Assembly '));
      expect(template.name, 'Assembly');
      expect(template.id, isNot(source.id));
      expect(template.documentFields, source.documentFields);
      expect(template.pages.first.locked, isFalse);
      expect(template.revision, 0);
      expect(ProjectTemplates.parameters(template), {
        'LINE',
        'COUNT',
        'ACTIVE',
      });
      EcadProject create(String name) => ProjectTemplates.instantiate(
        template,
        name,
        values: const {'LINE': 'A', 'COUNT': 2, 'ACTIVE': true},
        date: DateTime(2026, 12, 20),
      );
      final project = create('West');
      expect(project.id, isNot(template.id));
      expect(project.id, isNot(create('East').id));
      expect(project.documentFields, {
        'drawingRevision': '0',
        'issueDate': '2026-12-20',
        'customer': 'A',
      });
      expect(project.description, 'A · true');
      expect(project.pages.first.name, 'A · West');
      expect(project.pages.first.documentFields['label'], '2');
      expect(project.pages.first.graphics.single.text, 'West');
      expect(project.sheetTemplates.single.sheet.name, sheet.name);
      expect(source.pages.first.locked, isTrue);
      expect(source.revision, 45);
      expect(reload(project).toJson(), project.toJson());
    },
  );

  test('built-in projects pass validation in both languages', () {
    for (final language in ['en', 'cs']) {
      for (final template in ProjectTemplates.builtins(language)) {
        final instance = ProjectTemplates.instantiate(template, 'A');
        expect(validateProject(instance), isEmpty);
        expect(
          instance.pages.map((p) => p.id).toSet().length,
          instance.pages.length,
        );
        expect(instance.pages.first.type, SheetType.form);
        expect(instance.pages.last.report, isNotNull);
        expect(instance.documentLanguage, language);
        expect(instance.pages.first.graphics.single.text, 'A');
      }
    }
  });

  test(
    'project template parameters reject missing, extra, empty, non-scalar and invalid values',
    () {
      final template = ProjectTemplates.builtins(
        'en',
      ).first.copyWith(description: r'${VALUE}');
      for (final values in <Map<String, Object>>[
        {},
        {'OTHER': true},
        {'VALUE': ' '},
        {'VALUE': 1, 'OTHER': true},
        {'VALUE': double.infinity},
        {
          'VALUE': [1],
        },
        {'VALUE': 'X' * 2049},
      ]) {
        expect(
          () => ProjectTemplates.instantiate(
            template,
            'Instance',
            values: values,
          ),
          throwsA(isA<EcadException>()),
        );
      }
      expect(
        () => ProjectTemplates.capture(template, '  '),
        throwsA(isA<EcadException>()),
      );
    },
  );
}
