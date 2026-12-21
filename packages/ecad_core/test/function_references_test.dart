// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

EcadProject _reload(EcadProject project) =>
    EcadProject.fromJson(jsonDecode(jsonEncode(project)));

void main() {
  test('a contact on the outer frame edge keeps its zone', () {
    final demo = DemoProject.create(language: 'en');
    final first = demo.pages.first;
    final second = demo.pages[1];
    final contact = second.devices.first;
    final template = FrameTemplates.builtin.copyWith(
      marginsMm: const FrameMargins(top: 9.9),
    );
    for (final (y, expected) in [
      (26.0, '02 · A2'),
      (26 - 1e-6, '02'),
      (26 + 1e-6, '02 · A2'),
    ]) {
      final project = demo.copyWith(
        pages: [
          first,
          second.copyWith(devices: [contact.copyWith(position: Vec2(200, y))]),
        ],
        frameTemplates: [template],
      );
      expect(
        ProjectResolver(project).crossReferences(first.devices.single),
        expected,
        reason: 'y=$y',
      );
    }
  });

  test(
    'the target frame, language and page designation belong to the document',
    () {
      final demo = DemoProject.create(language: 'cs');
      final first = demo.pages.first;
      final second = demo.pages[1];
      final coil = first.devices.single;
      final contact = second.devices.first;
      final source = Sheet(
        id: 'source',
        number: '1',
        name: 'Contact',
        devices: [contact],
      );
      for (final (language, suffix, decimal) in [
        ('en', 'M', '.'),
        ('cs', 'H', ','),
      ]) {
        final target = Sheet(
          id: 'target',
          number: '1',
          name: 'Coil',
          documentCode: 'S',
          structure: StructureContext(functionPath: ['A1']),
          devices: [coil],
        );
        final project = demo.copyWith(
          documentLanguage: language,
          pages: [source, target],
        );
        final page = '=A1&S/1 ($suffix)';
        final zone = frameAddress(project, target, coil.position)!.label;
        expect(
          ProjectResolver(project).crossReferences(contact),
          '$page · $zone',
        );
        for (final point in [
          const Vec2(0, 200),
          const Vec2(1100, 200),
          const Vec2(400, 0),
          const Vec2(400, 780),
        ]) {
          final moved = target.copyWith(
            devices: [coil.copyWith(position: point)],
          );
          final next = project.copyWith(pages: [source, moved]);
          expect(ProjectResolver(next).crossReferences(contact), page);
          expect(frameAddress(next, moved, point), isNotNull);
        }
        final off = project.copyWith(
          pages: [
            source,
            target.copyWith(frame: const FrameChoice.inherit(zones: false)),
          ],
        );
        expect(
          ProjectResolver(off).crossReferences(contact),
          '$page · 300${decimal}0/250${decimal}0',
        );
      }
    },
  );

  test(
    'live links follow edits, removal and reuse of a sheet ID across history and reload',
    () {
      final seed = DemoProject.create(language: 'en');
      final coil = seed.pages.first.devices.single;
      final contact = seed.pages[1].devices.first;
      final copy = seed.pages[1].devices.last;
      final first = Sheet(
        id: 'first',
        name: 'Coil',
        number: '1',
        devices: [coil],
      );
      final second = Sheet(
        id: 'second',
        name: 'Contact',
        number: '2',
        devices: [contact],
      );
      final third = Sheet(
        id: 'third',
        name: 'Copy',
        number: '3',
        devices: [copy],
      );
      final original = seed.copyWith(pages: [first, second, third]);
      final engine = ProjectEngine(original);
      var queries = ProjectQueries(original);
      void check(List<String> expected) {
        final project = engine.project;
        final fresh = _reload(project);
        queries = queries.updated(project);
        final rows = queries.crossReferences(copy.id).items;
        expect(rows, ProjectQueries(fresh).crossReferences(copy.id).items);
        expect(rows.map((item) => item.deviceId), expected);
        final result = ProjectReadTools(
          fresh,
        ).call('list_cross_references', {'deviceId': copy.id});
        expect(
          (result['items'] as List).map(
            (r) => (r['deviceId'], r['sheetId'], r['functionId'], r['isMain']),
          ),
          rows.map((r) => (r.deviceId, r.sheetId, r.functionId, r.isMain)),
        );
        expect(
          ProjectResolver(project).crossReferences(copy),
          ProjectResolver(fresh).crossReferences(copy),
        );
      }

      check([coil.id, contact.id]);
      expect(queries.updated(original), same(queries));
      engine.execute([UpdateSheet(first.copyWith(number: '37a'))]);
      check([coil.id, contact.id]);
      expect(
        ProjectResolver(_reload(engine.project)).crossReferences(copy),
        startsWith('37a (M)'),
      );
      engine.execute([SetMainFunction(second.id, contact.id)]);
      check([contact.id, coil.id]);
      engine.execute([DeleteSheet(second.id)]);
      check([coil.id]);
      final newContact = contact.copyWith(
        id: 'replaced',
        position: const Vec2(760, 540),
      );
      engine.execute([
        AddSheet(second.copyWith(number: '4', devices: [newContact])),
      ]);
      check([coil.id, newContact.id]);
      expect(queries.crossReferences(contact.id).items, isEmpty);
      expect(
        queries.crossReferences(copy.id).items.last.position,
        newContact.position,
      );
      expect(engine.undoSteps(2), isTrue);
      check([contact.id, coil.id]);
      expect(engine.redoSteps(2), isTrue);
      check([coil.id, newContact.id]);
      engine.execute([DeleteSheet(first.id), DeleteSheet(second.id)]);
      check([]);
      expect(
        ProjectResolver(_reload(engine.project)).crossReferences(copy),
        isEmpty,
      );
    },
  );

  test(
    'unchanged sheets use the current component definition for the main role',
    () {
      final seed = DemoProject.create();
      final original = ProjectQueries(seed);
      final first = seed.pages.first;
      final relay = seed.components.first;
      final model = relay.electrical!;
      final engine = ProjectEngine(seed);
      final queries = original.updated(seed.copyWith(name: 'New title'));
      expect(
        queries.crossReferences('dev_reference').items.first.deviceId,
        'dev_coil',
      );
      engine.execute([
        UpdateComponent(
          relay.copyWith(
            electrical: model.copyWith(
              functions: model.functions.reversed.toList(),
            ),
          ),
        ),
      ]);
      expect(engine.project.pages.first, same(first));
      final updated =
          queries
              .updated(engine.project)
              .crossReferences('dev_reference')
              .items;
      expect(updated.first.deviceId, 'dev_contact');
      expect(
        updated,
        ProjectQueries(
          _reload(engine.project),
        ).crossReferences('dev_reference').items,
      );
      expect(
        original.crossReferences('dev_reference').items.first.deviceId,
        'dev_coil',
      );
    },
  );

  test(
    'equal revisions do not share occurrence identities across replacement projects',
    () {
      final demo = DemoProject.create();
      final coil = demo.pages.first.devices.single;
      final contact = demo.pages[1].devices.first;
      final original = ProjectQueries(demo);
      final single = demo.copyWith(
        pages: [
          Sheet(
            id: demo.pages.first.id,
            name: 'Only',
            number: '1',
            devices: [coil],
          ),
        ],
      );
      final smaller = original.updated(single);
      expect(smaller.crossReferences(coil.id).items, isEmpty);
      expect(smaller.deviceById(contact.id), isNull);
      expect(original.crossReferences(coil.id).items.map((r) => r.deviceId), [
        contact.id,
        'dev_reference',
      ]);
      expect(
        smaller.updated(demo).crossReferences(coil.id).items,
        original.crossReferences(coil.id).items,
      );
    },
  );

  test(
    'strip terminals retain their own placements in reverse storage order',
    () {
      final parts = [
        for (var n = 0; n < 40; n++)
          createTerminalComponent(
            componentId: 'part$n',
            deviceId: 'device$n',
            stripId: 'strip',
            number: '${n + 1}',
            position: Vec2(80 + n * 24.0, 240),
          ),
      ];
      final project = EcadProject(
        id: 'terminals',
        name: 'Strip',
        terminalStrips: [
          TerminalStrip(
            id: 'strip',
            reference: ComponentReference(
              context: const StructureContext.empty(),
              localDesignation: 'X1',
            ),
          ),
        ],
        components: [for (final p in parts) p.component],
        pages: [
          Sheet(
            id: 'first',
            number: '1',
            name: 'First',
            devices: [for (final p in parts) p.device],
          ),
          for (final n in [2, 3])
            Sheet(
              id: 'sheet$n',
              number: '$n',
              name: 'View $n',
              devices: [
                for (final p in parts.reversed)
                  p.device.copyWith(
                    id: 'view${n}_${p.device.id}',
                    mode: OccurrenceMode.reference,
                  ),
                if (n == 3)
                  parts[5].device.copyWith(
                    id: 'extra',
                    mode: OccurrenceMode.reference,
                    position: const Vec2(200, 510),
                  ),
              ],
            ),
        ],
      );
      final queries = ProjectQueries(_reload(project));
      for (final p in parts) {
        final rows = queries.crossReferences(p.device.id).items;
        expect(rows.map((r) => r.deviceId), [
          'view2_${p.device.id}',
          'view3_${p.device.id}',
          if (p.device.id == 'device5') 'extra',
        ]);
        expect(rows.every((r) => r.functionId == p.device.functionId), isTrue);
      }
    },
  );
}
