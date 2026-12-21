// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  const section = SheetSection(id: 's', name: 'Supply', number: '1');
  const profile = SheetProfile(
    id: 'draft',
    name: 'Draft',
    base: SheetType.multiLine,
    analysed: false,
  );
  final page = Sheet(id: 'p', name: 'Page', number: '1.1');
  final base = EcadProject(
    id: 'book',
    name: 'Book',
    pages: [page],
    sections: const [section],
    sheetProfiles: const [profile],
  );
  final attachment = SheetDocument('spec.txt', utf8.encode('A'));
  final form = page.copyWith(
    type: SheetType.form,
    document: attachment,
    graphics: [attachment.caption('note')],
  );
  final template = SheetTemplates.capture(base, page, 'Page template');
  test(
    'a sheet copy reserves parts and terminal numbers on the renamed strip',
    () {
      final strip = TerminalStrip(
        id: 'rail',
        reference: ComponentReference(localDesignation: 'X1'),
      );
      final terminals = [
        for (final n in [1, 2])
          createTerminalComponent(
            componentId: 'item$n',
            deviceId: 'terminal$n',
            stripId: strip.id,
            number: '$n',
            position: Vec2(200.0 * n, 300),
          ),
      ];
      final part = createBuiltinComponent(
        componentId: 'coil',
        deviceId: 'device',
        kind: DeviceKind.coil,
        designation: '-X2',
        position: const Vec2(700, 300),
      );
      final source = EcadProject(
        id: 'origin',
        name: 'Source',
        terminalStrips: [strip],
        components: [for (final t in terminals) t.component, part.component],
        pages: [
          page.copyWith(
            devices: [for (final t in terminals) t.device, part.device],
          ),
        ],
      );
      final target = base.copyWith(
        components: const [
          Component(id: 'literal', designation: 'x1'),
          Component(id: 'number', designation: '-X3:1'),
        ],
      );
      final selection = SheetTemplates.capture(
        source,
        source.pages.single,
        'Source',
      );
      final engine = ProjectEngine(target)..execute(
        SheetTemplates.copyContents(
          target,
          selection.sheet,
          page.copyWith(id: 'copy', number: '02'),
          origin: selection.content,
          sameDocument: false,
        ),
      );
      final result = engine.project;
      final row = result.terminalStrips.single;
      expect(row.reference.full, '-X3');
      final resolver = ProjectResolver(result);
      expect(result.components.skip(2).map(resolver.fullDesignation), [
        '-X3:3',
        '-X3:2',
        '-X2',
      ]);
      expect(nextTerminalNumber(result, row), '4');
      expect(nextLocalDesignation(result, page.structure, 'X'), 'X4');
      expect(DeviceNumbering(result).preview().changes, isEmpty);
      engine.undo();
      expect(engine.project.sameContent(target), isTrue);
      engine.redo();
      expect(engine.project.sameContent(result), isTrue);
    },
  );

  test('a sheet and its dependencies round-trip as one bounded operation', () {
    final origin = DemoProject.create();
    final selected = SheetTemplates.capture(
      origin,
      origin.pages.first,
      'Copied',
    );
    final commands = SheetTemplates.copyContents(
      base,
      selected.sheet,
      selected.sheet.copyWith(id: 'copy', number: '02'),
      origin: selected.content,
      sameDocument: false,
    );
    final raw = jsonDecode(jsonEncode(commands.single)) as Map<String, dynamic>;
    final add = EcadCommand.fromJson(raw) as AddSheet;
    expect(add.components, hasLength(1));
    expect(add.articles, hasLength(1));
    expect(add.continuationLinks, hasLength(2));
    final engine = ProjectEngine(base)..execute([add]);
    expect(
      engine.project.pages.last.devices.single.componentId,
      add.components.single.id,
    );
    expect(engine.project.components.single.articleId, add.articles.single.id);
    final before = engine.project;
    expect(
      () => engine.execute([
        AddSheet(
          page.copyWith(id: 'other', number: '03'),
          components: add.components,
        ),
      ]),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'duplicate_id'),
      ),
    );
    expect(engine.project, same(before));
    expect(engine.undoHistory, hasLength(1));
    expect(
      () => EcadCommand.fromJson({
        ...raw,
        'components': List.filled(ProjectLimits.maxComponents + 1, null),
      }),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'limit_exceeded'),
      ),
    );
    expect(
      () => EcadCommand.fromJson({...raw, 'commands': <Object?>[]}),
      throwsA(isA<EcadException>()),
    );
    engine.undo();
    expect(engine.project.sameContent(base), isTrue);
  });

  void check(
    String field,
    EcadCommand command,
    EcadProject expected, {
    EcadProject? initial,
  }) {
    test('changing only $field records one reversible edit', () {
      final original = initial ?? base;
      final engine = ProjectEngine(original);
      expect(original.sameContent(expected), isFalse);
      engine.execute([command], label: field);
      expect(engine.undoHistory.single.label, field);
      expect(engine.project.revision, 1);
      expect(engine.project.toJson(), expected.copyWith(revision: 1).toJson());
      final restored = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      expect(restored.sameContent(expected), isTrue);
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(original), isTrue);
      expect(engine.redo(), isTrue);
      expect(engine.project.sameContent(expected), isTrue);
    });
  }

  check(
    'locked',
    SetSheetLocked(page.id, true),
    base.copyWith(pages: [page.copyWith(locked: true)]),
  );
  check(
    'sectionId',
    SheetOrganizer(base).movePage(page.id, 's'),
    base.copyWith(pages: [page.copyWith(sectionId: 's')]),
  );
  check(
    'profileId',
    AssignSheetProfile(page.id, profile.id),
    base.copyWith(pages: [page.copyWith(profileId: profile.id)]),
  );
  final changed = form.copyWith(
    document: SheetDocument('spec.txt', utf8.encode('B')),
  );
  check(
    'document',
    UpdateSheet(changed),
    base.copyWith(pages: [changed]),
    initial: base.copyWith(pages: [form]),
  );
  final renamed = section.copyWith(name: 'New name');
  check(
    'sections',
    SheetOrganizer(base).setSection(renamed),
    base.copyWith(sections: [renamed]),
  );
  check(
    'pageSeparator',
    SheetOrganizer(base).setSeparator('-'),
    base.copyWith(pageSeparator: '-'),
  );
  check(
    'sheetProfiles',
    const DefineSheetProfile(profile),
    base,
    initial: base.copyWith(sheetProfiles: []),
  );
  check(
    'sheetTemplates',
    AddSheetTemplate(template),
    base.copyWith(sheetTemplates: [template]),
  );
}
