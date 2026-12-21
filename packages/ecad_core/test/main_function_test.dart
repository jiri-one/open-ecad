// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

EcadProject _project() {
  final seed = createBuiltinComponent(
    componentId: 'supply',
    deviceId: 'main',
    kind: DeviceKind.supply,
    designation: '-P1',
    position: const Vec2(300, 200),
  );
  return EcadProject(
    id: 'project',
    name: 'Synthetic functions',
    components: [seed.component],
    pages: [
      Sheet(id: 'first', number: '1', name: 'First', devices: [seed.device]),
      Sheet(
        id: 'second',
        number: '2',
        name: 'Second',
        devices: [
          seed.device.copyWith(
            id: 'aux',
            position: const Vec2(800, 500),
            mode: OccurrenceMode.reference,
          ),
          seed.device.copyWith(
            id: 'repeat',
            position: const Vec2(400, 350),
            mode: OccurrenceMode.reference,
          ),
        ],
      ),
    ],
  );
}

void main() {
  test('copy resolves the main symbol even on another sheet', () {
    final seed = _project();
    final sheet = seed.pages.last;
    final reference = sheet.devices.first;
    final project = seed.copyWith(
      pages: [
        seed.pages.first,
        sheet.copyWith(
          devices: [
            reference.copyWith(isMainFunction: true),
            sheet.devices.last,
          ],
        ),
      ],
    );
    for (final page in project.pages) {
      for (final device in page.devices) {
        final copied = SchematicSelection.selectedComponents(project, [device]);
        expect(copied.single.auxiliaryOnly, device.id != reference.id);
      }
    }
  });

  test('cross-references follow main, drawing order, position and ID', () {
    final seed = _project();
    final first = seed.pages.first;
    final main = first.devices.single;
    final second = seed.pages.last;
    final source = second.devices.last;
    final devices = [
      ...second.devices,
      source.copyWith(id: 'left', position: const Vec2(200, 500)),
      source.copyWith(id: 'top_z', position: const Vec2(900, 200)),
      source.copyWith(id: 'top_a', position: const Vec2(900, 200)),
    ];
    for (final reverse in [false, true]) {
      final a = first.copyWith(
        devices: [
          main,
          source.copyWith(id: 'other', position: const Vec2(500, 300)),
        ],
      );
      final b = second.copyWith(
        devices: reverse ? devices.reversed.toList() : devices,
      );
      for (final drawing in [
        [a, b],
        [b, a],
      ]) {
        final project = seed.copyWith(pages: drawing);
        final expected = [
          main.id,
          if (drawing.first == a) 'other',
          'top_a',
          'top_z',
          'left',
          'aux',
          if (drawing.last == a) 'other',
        ];
        expect(
          ProjectResolver(
            project,
          ).otherOccurrences(source).map((o) => o.device.id),
          expected,
        );
        final queries = ProjectQueries(project);
        for (final (offset, id) in expected.indexed) {
          final page = queries.crossReferences(
            source.id,
            window: QueryWindow(offset: offset, limit: 1),
          );
          expect(page.items.single.deviceId, id);
          expect(page.items.single.isMain, offset == 0);
        }
      }
    }
  });

  test('main occurrence follows priority, function order and device ID', () {
    final demo = DemoProject.create();
    final coil = demo.pages.first.devices.single;
    final second = demo.pages[1];
    final earlier = coil.copyWith(
      id: 'another_coil',
      position: const Vec2(700, 500),
    );

    void check(EcadProject project, String expected) {
      final resolver = ProjectResolver(project);
      final queries = ProjectQueries(project);
      expect(resolver.mainOccurrence(coil.componentId)!.device.id, expected);
      expect(
        queries
            .occurrences(coil.componentId)
            .items
            .singleWhere((o) => o.isMain)
            .deviceId,
        expected,
      );
      expect(
        queries
            .crossReferences('dev_contact')
            .items
            .singleWhere((o) => o.isMain)
            .deviceId,
        expected,
      );
    }

    check(demo, coil.id);
    check(demo.copyWith(pages: demo.pages.reversed.toList()), coil.id);
    for (final reverse in [true, false]) {
      EcadProject withCopy({bool explicit = false}) {
        final devices = [
          for (final d in second.devices)
            d.copyWith(
              isMainFunction: explicit && d.mode == OccurrenceMode.reference,
            ),
          second.devices.first.copyWith(
            id: 'a_contact',
            position: const Vec2(500, 300),
          ),
          earlier,
        ];
        return demo.copyWith(
          pages: [
            second.copyWith(
              devices: reverse ? devices.reversed.toList() : devices,
            ),
            demo.pages.first,
            ...demo.pages.skip(2),
          ],
        );
      }

      check(withCopy(), earlier.id);
      check(withCopy(explicit: true), 'dev_reference');
    }
  });

  test(
    'main function is unique, serializable and changed in one undo step',
    () {
      final initial = _project();
      final engine = ProjectEngine(initial);
      expect(
        ProjectResolver(initial).mainOccurrence('supply')!.device.id,
        'main',
      );
      final command = EcadCommand.fromJson(
        const SetMainFunction('second', 'aux').toJson(),
      );
      engine.execute([command], label: 'Promote function');
      final resolver = ProjectResolver(engine.project);
      expect(resolver.mainOccurrence('supply')!.device.id, 'aux');
      expect(
        resolver
            .otherOccurrences(initial.pages.first.devices.single)
            .map((o) => o.device.id),
        ['aux', 'repeat'],
      );
      expect(buildBom(engine.project).components, hasLength(1));
      final reopened = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project.toJson())),
      );
      expect(
        ProjectResolver(reopened).mainOccurrence('supply')!.device.id,
        'aux',
      );
      expect(
        engine.project.pages.last.devices.first.mode,
        OccurrenceMode.reference,
      );
      engine.undo();
      expect(
        ProjectResolver(engine.project).mainOccurrence('supply')!.device.id,
        'main',
      );
      expect(engine.canUndo, isFalse);
      engine.redo();
      expect(
        ProjectResolver(engine.project).mainOccurrence('supply')!.device.id,
        'aux',
      );
      engine.execute([const SetMainFunction('first', 'main')]);
      expect(engine.project.pages.last.devices.first.isMainFunction, isFalse);
    },
  );

  test(
    'deleting the main occurrence or its sheet resolves a remaining function',
    () {
      for (final removeSheet in [false, true]) {
        final engine = ProjectEngine(_project());
        engine.execute([const SetMainFunction('first', 'main')]);
        engine.execute([
          if (removeSheet)
            const DeleteSheet('first')
          else
            DeleteDevices('first', {'main'}),
        ]);
        expect(
          ProjectResolver(engine.project).mainOccurrence('supply')!.device.id,
          'repeat',
        );
        engine.undo();
        expect(
          ProjectResolver(engine.project).mainOccurrence('supply')!.device.id,
          'main',
        );
      }
    },
  );

  test(
    'a transaction cannot introduce two main functions or an invalid target',
    () {
      final engine = ProjectEngine(_project());
      engine.execute([const SetMainFunction('first', 'main')]);
      final before = engine.project;
      expect(
        () => engine.execute([
          UpdateDevice(
            'second',
            before.pages.last.devices.first.copyWith(isMainFunction: true),
          ),
        ]),
        throwsA(isA<EcadException>()),
      );
      expect(engine.project, same(before));
      expect(
        () => engine.execute([const SetMainFunction('first', 'absent')]),
        throwsA(isA<EcadException>()),
      );
      expect(engine.project, same(before));
    },
  );
}
