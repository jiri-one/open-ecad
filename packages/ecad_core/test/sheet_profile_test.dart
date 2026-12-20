// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

void main() {
  const draft = SheetProfile(
    id: 'draft',
    name: 'Draft',
    base: SheetType.multiLine,
    analysed: false,
  );
  test(
    'built-in types follow their base and only schematics contribute nets',
    () {
      final project = DemoProject.create();
      for (final type in SheetType.values) {
        final page = Sheet(id: 's', name: 'S', number: '1', type: type);
        expect(
          project.analyses(page),
          [SheetType.multiLine, SheetType.singleLine].contains(type),
        );
        expect(project.typeLabel(page), type.label);
      }
    },
  );
  test(
    'drafts leave electrical checks and nets but retain editable wires and parts',
    () {
      final project = DemoProject.create();
      final engine = ProjectEngine(project);
      final sheet = project.pages.first;
      final wire = sheet.wires.single;
      final old = ProjectQueries(project).findings(sheetId: sheet.id).items;
      expect(old, isNotEmpty);
      void run(List<EcadCommand> commands) {
        engine.execute([
          for (final c in commands)
            EcadCommand.fromJson(jsonDecode(jsonEncode(c))),
        ], label: 'Profile');
      }

      run([
        const DefineSheetProfile(draft),
        AssignSheetProfile(sheet.id, draft.id),
      ]);
      final current = engine.project;
      expect(current.typeLabel(current.pages.first), draft.name);
      expect(
        ProjectQueries(current).findings(sheetId: sheet.id).items,
        isEmpty,
      );
      expect(
        ConnectivityIndex.build(current).wires.map((w) => w.id),
        isNot(contains(wire.id)),
      );
      expect(
        ConnectivityIndex.forEditing(current).wires.map((w) => w.id),
        contains(wire.id),
      );
      expect(
        buildBom(current).components.length,
        buildBom(project).components.length,
      );
      final marker = ProjectQueries(
        current,
      ).continuations().items.firstWhere((m) => m.sheetId == sheet.id);
      expect(marker.wired, isFalse);
      expect(marker.netId, isNull);
      expect(
        validateProject(
          current,
        ).where((d) => d.code == 'orphan_continuation').map((d) => d.markerId),
        ['marker_b'],
      );
      expect(
        ProjectQueries(
          current,
        ).continuations(fromMarkerId: 'marker_b').items.single.markerId,
        'marker_a',
      );
      final read = ProjectReadTools(current);
      expect(
        read.call('get_net', {'endpoint': wire.from.toJson()})['items'],
        isEmpty,
      );
      expect(
        read.call('get_sheet', {'sheetId': sheet.id})['items'],
        isNotEmpty,
      );
      final net =
          read.call('get_net', {'designation': 'SIGNAL-A'})['items'] as List;
      expect(net, isNotEmpty);
      expect(net.map((p) => p['sheetId']), isNot(contains(sheet.id)));
      final decoded = EcadProject.fromJson(jsonDecode(jsonEncode(current)));
      requireValidProject(decoded);
      expect(decoded.analyses(decoded.pages.first), isFalse);
      final template = SheetTemplates.capture(
        decoded,
        decoded.pages.first,
        'Template',
      );
      requireValidProject(template.content);
      expect(template.content.profileOf(template.sheet)?.name, draft.name);
      run([
        const DefineSheetProfile(
          SheetProfile(
            id: 'draft',
            name: 'Released',
            base: SheetType.multiLine,
            analysed: true,
          ),
        ),
      ]);
      expect(
        ConnectivityIndex.build(engine.project).wires.map((w) => w.id),
        contains(wire.id),
      );
      expect(
        ProjectQueries(
          engine.project,
        ).findings(sheetId: sheet.id).items.map((f) => f.key),
        old.map((f) => f.key),
      );
      engine.undo();
      run([const DeleteSheetProfile('draft')]);
      expect(engine.project.pages.first.profileId, isEmpty);
      expect(engine.project.analyses(engine.project.pages.first), isTrue);
      engine.undo();
      expect(
        engine.project.copyWith(revision: current.revision).toJson(),
        current.toJson(),
      );
    },
  );

  test(
    'base changes or graphics-only types cannot hide electrical content',
    () {
      final project = DemoProject.create();
      final engine = ProjectEngine(project);
      final sheet = project.pages.first;
      engine.execute([
        const DefineSheetProfile(draft),
        AssignSheetProfile(sheet.id, draft.id),
      ]);
      final before = engine.project;
      for (final command in [
        const DefineSheetProfile(
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.form,
            analysed: false,
          ),
        ),
        const DefineSheetProfile(
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
            graphicsOnly: true,
          ),
        ),
        AssignSheetProfile(sheet.id, 'unknown'),
        AssignSheetProfile('sheet_bom', draft.id),
        const DeleteSheetProfile('unknown'),
      ]) {
        expect(() => engine.execute([command]), throwsA(isA<EcadException>()));
        expect(engine.project, same(before));
      }
      expect(
        () => EcadCommand.fromJson({
          ...const DefineSheetProfile(draft).toJson(),
          'extra': true,
        }),
        throwsA(isA<EcadException>()),
      );
      engine.execute([
        const DefineSheetProfile(
          SheetProfile(
            id: 'multiLine',
            name: 'Plant',
            base: SheetType.multiLine,
            analysed: true,
          ),
        ),
        const DeleteSheetProfile('draft'),
      ]);
      expect(engine.project.typeLabel(engine.project.pages.first), 'Plant');
    },
  );
}
