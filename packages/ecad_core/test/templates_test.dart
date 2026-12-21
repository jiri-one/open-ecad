// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  EcadProject reload(EcadProject project) =>
      EcadProject.fromJson(jsonDecode(jsonEncode(project)));

  test('expanded project parameters must fit alongside saved snapshots', () {
    final document = SheetDocument(
      'notes.txt',
      Uint8List(SheetDocument.maxBytes - 2048),
    );
    final source = EcadProject(
      id: 'p',
      name: 'Template',
      description: r'${PROJECT}' * 40,
      pages: [
        for (var i = 1; i <= 3; i++)
          Sheet(
            id: 'p$i',
            name: 'Page $i',
            number: '$i',
            type: SheetType.form,
            document: document,
            graphics: [document.caption('caption$i')],
          ),
      ],
    );
    final template = source.copyWith(
      sheetTemplates: [
        for (final page in source.pages)
          SheetTemplates.capture(source, page, page.name),
      ],
    );
    expect(ProjectTemplates.instantiate(template, 'A').description, 'A' * 40);
    expect(
      () => ProjectTemplates.instantiate(template, '★' * 200),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'limit_exceeded'),
      ),
    );
  });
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

  test('sheet types and built-in templates use the document terminology', () {
    for (final (language, single, multi, cabinet) in [
      ('cs', 'Jednopólové schéma', 'Vícepólové schéma', 'Rozváděč'),
      ('en', 'Single-line diagram', 'Multi-line diagram', 'Distribution board'),
    ]) {
      expect(SheetType.singleLine.title.render(language), single);
      expect(SheetType.multiLine.title.render(language), multi);
      final diagram = SheetTemplates.builtins(
        language,
      ).singleWhere((t) => t.sheet.type == SheetType.multiLine);
      expect(diagram.name, startsWith(multi));
      final board = ProjectTemplates.builtins(
        language,
      ).singleWhere((p) => p.name == cabinet);
      final overview = board.pages.singleWhere(
        (p) => p.type == SheetType.singleLine,
      );
      expect(overview.name, single);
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

  test('the board has a mounting view and reports the entered ratings', () {
    final board = ProjectTemplates.builtins('en').last;
    const values = {
      'VOLTAGE_V': 400,
      'FREQUENCY_HZ': 50,
      'CURRENT_A': 32,
      'ICC_KA': 10,
    };
    final instance = ProjectTemplates.instantiate(
      board,
      'Panel',
      values: values,
    );
    final layout = instance.mountingLayouts.single;
    expect(layout.name, '+DB1');
    expect(
      instance.pages
          .singleWhere((p) => p.type == SheetType.cabinetLayout)
          .mountingView!
          .layoutId,
      layout.id,
    );
    final report = instance.pages.singleWhere(
      (p) => p.name == Msg.templateRatings.render('en'),
    );
    for (final entry in values.entries) {
      expect(instance.documentFields[entry.key], entry.value.toString());
      expect(
        report.graphics.any((g) => g.text.endsWith('   ${entry.value}')),
        isTrue,
      );
    }
    for (final invalid in ['unknown', '0', '-3', 'NaN']) {
      expect(
        () => ProjectTemplates.instantiate(
          board,
          'Panel',
          values: {...values, 'CURRENT_A': invalid},
        ),
        throwsA(isA<EcadException>()),
      );
    }
  });

  for (final (language, current, fault) in [
    ('cs', '32,5', '7,50'),
    ('en', '32.5', '7.50'),
  ]) {
    test('template ratings follow $language without altering user text', () {
      final board = ProjectTemplates.builtins(language).last;
      final project = ProjectTemplates.instantiate(
        board.copyWith(description: r'${PART} · ${LENGTH}'),
        'Panel',
        values: const {
          'VOLTAGE_V': 400,
          'FREQUENCY_HZ': 50,
          'CURRENT_A': 32.5,
          'ICC_KA': '7,50',
          'PART': 'A.12.5',
          'LENGTH': 32.5,
        },
      );
      expect(project.description, 'A.12.5 · $current');
      expect(project.documentFields['CURRENT_A'], current);
      expect(project.documentFields['ICC_KA'], fault);
      final labels = project.pages
          .expand((page) => page.graphics)
          .map((g) => g.text);
      expect(labels, contains(endsWith('   $current')));
      expect(labels, contains(endsWith('   $fault')));
    });
  }

  test('built-in projects pass validation in both languages', () {
    for (final language in ['en', 'cs']) {
      for (final template in ProjectTemplates.builtins(language)) {
        final instance = ProjectTemplates.instantiate(
          template,
          'A',
          values: {
            for (final key in ProjectTemplates.parameters(template)) key: 1,
          },
        );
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
