// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/src/schematic_delta.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

EcadProject _views() {
  final p = contactProject(image: null);
  final open = p.pages.last.deviceById('dev_open')!;
  return p.copyWith(
    sheetProfiles: const [
      SheetProfile(
        id: 'draft',
        name: 'Draft',
        base: SheetType.multiLine,
        analysed: false,
      ),
    ],
    pages: [
      p.pages.first,
      Sheet(
        id: 'notes',
        profileId: 'draft',
        name: 'Draft',
        number: '5',
        devices: [open.copyWith(id: 'draft_open')],
      ),
      p.pages.last,
      Sheet(
        id: 'later',
        number: '3',
        name: 'Later',
        devices: [
          open.copyWith(id: 'later_open'),
          open.copyWith(
            id: 'ref',
            mode: OccurrenceMode.reference,
            position: const Vec2(500, 300),
          ),
        ],
      ),
      Sheet(
        id: 'overview',
        type: SheetType.singleLine,
        number: '4',
        name: 'Overview',
        devices: [
          open.copyWith(id: 'one', mode: OccurrenceMode.reference),
          open.copyWith(
            id: 'a_later',
            mode: OccurrenceMode.reference,
            position: const Vec2(500, 300),
          ),
        ],
      ),
    ],
  );
}

ReferenceDisplay _display(EcadProject project, [String deviceId = 'dev_coil']) {
  final device = project.pages
      .expand((p) => p.devices)
      .singleWhere((d) => d.id == deviceId);
  return ProjectResolver(project).referenceDisplay(device);
}

List<String> _text(EcadProject project, [String deviceId = 'dev_coil']) =>
    _display(project, deviceId).text.map((o) => o.device.id).toList();

void main() {
  test(
    'definition and natural terminal order keep the main occurrence first',
    () {
      final seed = contactProject(image: null);
      final relay = seed.components.single;
      final model = relay.electrical!;
      final closed = model.functionById('closed')!;
      final p = seed.copyWith(
        components: [
          relay.copyWith(
            electrical: model.copyWith(
              functions: model.functions.reversed.toList(),
              terminals: [
                for (final t in model.terminals)
                  if (t.id == closed.terminalIds.first)
                    t.copyWith(designation: '9')
                  else
                    t,
              ],
            ),
          ),
        ],
      );
      final engine = ProjectEngine(p);
      expect(_text(p), [
        'dev_power',
        'dev_open',
        'dev_closed',
        'dev_change',
        'dev_other',
      ]);
      for (final (order, targets) in [
        (
          ReferenceOrder.definition,
          ['dev_other', 'dev_change', 'dev_closed', 'dev_open', 'dev_power'],
        ),
        (
          ReferenceOrder.number,
          ['dev_power', 'dev_closed', 'dev_open', 'dev_change', 'dev_other'],
        ),
      ]) {
        engine.execute([
          SetReferenceSettings(ReferenceSettings(order: order)),
        ], expectedRevision: engine.project.revision);
        expect(_text(engine.project), targets);
        expect(_text(engine.project, 'dev_other').first, 'dev_coil');
        expect(
          ProjectQueries(
            engine.project,
          ).crossReferences('dev_other').items.first.isMain,
          isTrue,
        );
      }
    },
  );

  test(
    'first groups by function, sheet type and mode, search retains drafts',
    () {
      final p = _views();
      final engine = ProjectEngine(p);
      expect(_text(p), hasLength(10));
      expect(_text(p, 'dev_open'), [
        'dev_coil',
        'draft_open',
        'later_open',
        'ref',
        'one',
        'a_later',
      ]);
      expect(
        ProjectResolver(p).preferredOccurrence('relay', 'open')!.device.id,
        'draft_open',
      );
      engine.execute(const [
        SetReferenceSettings(
          ReferenceSettings(
            firstOnly: true,
            includeDrafts: false,
            automaticContactImages: true,
          ),
        ),
        SetPreferredOccurrence('later', 'later_open'),
      ], expectedRevision: 0);
      final after = engine.project;
      final display = _display(after);
      expect(display.contacts.map((r) => r.target?.device.id), [
        'dev_power',
        'dev_closed',
        'dev_change',
        'later_open',
        null,
      ]);
      expect(_text(after), ['dev_other', 'ref', 'one']);
      expect(_text(after, 'dev_open'), [
        'dev_coil',
        'later_open',
        'ref',
        'one',
      ]);
      final q = ProjectQueries(after);
      final all = q.crossReferences('dev_coil').items;
      expect(all, hasLength(10));
      expect(all.any((o) => o.deviceId == 'draft_open'), isTrue);
      expect(
        all
            .where((o) => o.functionId == 'open' && o.isPreferred)
            .single
            .deviceId,
        'later_open',
      );
      final rows = q.referenceRows('dev_coil').toList();
      expect(rows.map((r) => r['deviceId']), [
        'dev_other',
        'ref',
        'one',
        'dev_power',
        'dev_closed',
        'dev_change',
        'later_open',
        null,
      ]);
      expect(rows.last.keys, isNot(contains('reference')));
      expect(engine.undoHistory, hasLength(1));
      expect(
        after.sameContent(
          EcadProject.fromJson(jsonDecode(jsonEncode(after.toJson()))),
        ),
        isTrue,
      );
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
      engine.redo();
      expect(engine.project.sameContent(after), isTrue);
    },
  );

  test(
    'a hidden draft is still a used contact and is never listed as a reserve',
    () {
      final p = _views();
      final filtered = p.copyWith(
        pages: [p.pages.first, p.pages[1]],
        referenceSettings: const ReferenceSettings(
          includeDrafts: false,
          automaticContactImages: true,
        ),
      );
      requireValidProject(filtered);
      expect(_text(filtered), isEmpty);
      expect(_display(filtered).contacts.map((r) => r.functionId), [
        'power',
        'closed',
        'change',
        'reserve',
      ]);
      expect(
        ProjectQueries(
          filtered,
        ).crossReferences('dev_coil').items.single.deviceId,
        'draft_open',
      );
    },
  );

  test(
    'contact image and main occurrence share one preference per function',
    () {
      final p = _views();
      final other = p.pages.first.devices.single.copyWith(
        id: 'coil_view',
        isMainFunction: false,
        mode: OccurrenceMode.reference,
      );
      final engine = ProjectEngine(p);
      engine.execute([
        AddDevice('later', other),
        const SetPreferredOccurrence('later', 'coil_view'),
        const SetPreferredOccurrence('overview', 'a_later'),
        const SetReferenceSettings(
          ReferenceSettings(automaticContactImages: true),
        ),
      ], expectedRevision: 0);
      final resolver = ProjectResolver(engine.project);
      expect(
        resolver.preferredOccurrence('relay', 'coil'),
        resolver.mainOccurrence('relay'),
      );
      expect(resolver.mainOccurrence('relay')!.device.id, 'coil_view');
      expect(_text(engine.project, 'dev_open').first, 'coil_view');
      expect(_display(engine.project).contacts, isEmpty);
      final display = _display(engine.project, 'coil_view');
      expect(
        display.contacts
            .singleWhere((r) => r.functionId == 'open')
            .target!
            .device
            .id,
        'a_later',
      );
      expect(
        display.text.map((o) => o.device.id),
        containsAll([
          'dev_coil',
          'dev_open',
          'one',
          'ref',
          'later_open',
          'draft_open',
        ]),
      );
      expect(display.text.map((o) => o.device.id), isNot(contains('a_later')));
      engine.execute(const [
        SetMainFunction('signals', 'dev_other'),
      ], expectedRevision: 1);
      final moved = ProjectResolver(engine.project);
      expect(moved.mainOccurrence('relay')!.device.id, 'dev_other');
      expect(
        moved.preferredOccurrence('relay', 'coil')!.device.id,
        'coil_view',
      );
      expect(moved.preferredOccurrence('relay', 'open')!.device.id, 'a_later');
      engine.execute(const [
        SetMainFunction('control', 'dev_coil'),
      ], expectedRevision: 2);
      expect(
        ProjectResolver(
          engine.project,
        ).preferredOccurrence('relay', 'coil')!.device.id,
        'dev_coil',
      );
    },
  );

  test(
    'a preferred reference on an unchanged page participates in incremental validation',
    () {
      final p = _views();
      final engine = ProjectEngine(p);
      engine.execute(const [
        SetPreferredOccurrence('overview', 'a_later'),
      ], expectedRevision: 0);
      final before = engine.project;
      final open = p.sheetById('signals')!.deviceById('dev_open')!;
      expect(
        () => engine.execute([
          UpdateDevice('signals', open.copyWith(preferred: true)),
        ], expectedRevision: 1),
        failsWith('duplicate_preferred_occurrence'),
      );
      expect(engine.project, same(before));
      engine.execute(const [
        SetPreferredOccurrence('signals', 'dev_open'),
      ], expectedRevision: 1);
      expect(
        engine.project.pages.last.deviceById('a_later')!.preferred,
        isFalse,
      );
    },
  );

  test(
    'a local reference keeps the zone and abbreviates only the same scope',
    () {
      final p = contactProject(image: null);
      final location = StructureContext(locationPath: ['A']);
      final project = p.copyWith(
        sections: const [SheetSection(id: 'g', name: 'Group', number: '9')],
        pages: [
          for (final sheet in p.pages)
            sheet.copyWith(
              sectionId: 'g',
              number: '9.${sheet.number}',
              documentCode: 'S',
              structure: location,
            ),
        ],
      );
      final source = project.pages.first;
      final target = project.pages.last;
      final r = ProjectResolver(project);
      final view = r.preferredOccurrence('relay', 'open')!;
      final zone = r.occurrenceZone(view)!.label;
      expect(r.referenceText(view, from: source), '2 · $zone');
      expect(
        r.referenceText(view, from: source.copyWith(documentCode: 'P')),
        '&S/2 · $zone',
      );
      for (final s in [
        source.copyWith(sectionId: ''),
        source.copyWith(structure: StructureContext(locationPath: ['B'])),
      ]) {
        expect(r.referenceText(view, from: s), '+A&S/9.2 · $zone');
      }
      expect(
        ProjectQueries(project)
            .referenceRows('dev_coil')
            .singleWhere(
              (o) => o['sheetId'] == target.id && o['functionId'] == 'open',
            )['reference'],
        '2 · $zone',
      );
    },
  );

  test(
    'only explicit visibility choices persist, from project to occurrence',
    () {
      final p = contactProject(image: null);
      final coil = p.pages.first.devices.single;
      final engine = ProjectEngine(p);
      expect(p.toJson(), isNot(contains('referenceSettings')));
      expect(coil.toJson(), isNot(contains('showReferences')));
      expect(coil.toJson(), isNot(contains('preferred')));
      expect(p.components.single.toJson(), isNot(contains('showReferences')));
      final edits = [
        const SetReferenceSettings(ReferenceSettings(showReferences: false)),
        const SetReferenceOverrides('relay', 'coil', componentText: true),
        const SetReferenceOverrides(
          'relay',
          'coil',
          componentText: true,
          functionText: false,
        ),
        UpdateDevice('control', coil.copyWith(showReferences: true)),
        UpdateDevice('control', coil),
        const SetReferenceOverrides('relay', 'coil'),
        const SetReferenceSettings(ReferenceSettings()),
      ];
      for (final (i, command) in edits.indexed) {
        final before = engine.project;
        final decoded = EcadCommand.fromJson(
          jsonDecode(jsonEncode(command.toJson())),
        );
        expect(decoded.toJson(), command.toJson());
        engine.execute([decoded], expectedRevision: i);
        expect(engine.project.sameContent(before), isFalse);
        expect(
          _text(engine.project).isNotEmpty,
          [false, true, false, true, false, false, true][i],
        );
        expect(engine.undoHistory, hasLength(i + 1));
      }
      expect(engine.project.sameContent(p), isTrue);
      expect(
        () => engine.execute([edits.first], expectedRevision: 0),
        failsWith('stale_revision'),
      );
      expect(
        () => engine.execute(const [
          SetReferenceOverrides('missing', 'coil'),
        ], expectedRevision: 7),
        failsWith('missing_component'),
      );
      expect(
        () => engine.execute(const [
          SetReferenceOverrides('relay', 'missing'),
        ], expectedRevision: 7),
        failsWith('missing_function'),
      );
    },
  );

  test(
    'automatic images allow device exceptions and do not depend on text',
    () {
      for (final kind in [DeviceKind.coil, DeviceKind.ol3, DeviceKind.mps3]) {
        final p = contactProject(image: null, source: kind);
        final engine = ProjectEngine(p);
        expect(_display(p).image, isNull);
        final eligible = kind != DeviceKind.mps3;
        engine.execute(const [
          SetReferenceOverrides('relay', 'coil', automaticContactImages: true),
        ], expectedRevision: 0);
        expect(_display(engine.project).contacts.isNotEmpty, eligible);
        engine.execute(const [
          SetReferenceSettings(
            ReferenceSettings(
              automaticContactImages: true,
              showReferences: false,
            ),
          ),
          SetReferenceOverrides('relay', 'coil', automaticContactImages: false),
        ], expectedRevision: 1);
        expect(_display(engine.project).image, isNull);
        expect(_text(engine.project), isEmpty);
        engine.execute(const [
          SetReferenceOverrides('relay', 'coil'),
        ], expectedRevision: 2);
        final display = _display(engine.project);
        expect(display.contacts, hasLength(eligible ? 5 : 0));
        expect(display.text, isEmpty);
        expect(_display(engine.project, 'dev_other').image, isNull);
        expect(
          ProjectQueries(engine.project).referenceRows('dev_coil'),
          hasLength(eligible ? 5 : 0),
        );
        expect(
          ProjectQueries(engine.project).crossReferences('dev_coil').items,
          hasLength(5),
        );
        expect(
          engine.project.components.single.electrical!.toJson(),
          p.components.single.electrical!.toJson(),
        );
      }
    },
  );

  test(
    'reserve rows rely on the function type and never renumber contacts',
    () {
      final p = contactProject(image: null);
      final relay = p.components.single;
      final model = relay.electrical!;
      final extra = ComponentFunction(
        id: 'nameOnly',
        name: 'Normally open contact',
        terminalIds: ['extra1', 'extra2'],
      );
      final edited = relay.copyWith(
        electrical: model.copyWith(
          terminals: [
            ...model.terminals,
            const ComponentTerminal(id: 'extra1', designation: '93'),
            const ComponentTerminal(id: 'extra2', designation: '94'),
          ],
          functions: [...model.functions, extra],
        ),
      );
      final before = p.copyWith(components: [edited]);
      final engine = ProjectEngine(before);
      engine.execute([
        const SetReferenceSettings(
          ReferenceSettings(
            order: ReferenceOrder.number,
            automaticContactImages: true,
          ),
        ),
        DeleteDevices('signals', {'dev_open', 'dev_closed'}),
      ], expectedRevision: 0);
      final rows = _display(engine.project).contacts;
      expect(rows.map((r) => r.functionId), [
        'power',
        'change',
        'open',
        'closed',
        'reserve',
      ]);
      expect(rows.skip(2).map((r) => (r.target, r.left, r.right)), [
        (null, '13', '14'),
        (null, '25', '26'),
        (null, '41', '42'),
      ]);
      expect(engine.project.components.single.toJson(), edited.toJson());
      engine.undo();
      expect(engine.project.sameContent(before), isTrue);
    },
  );

  test(
    'a locked sheet protects visible links even when their targets are remote',
    () {
      final p = _views();
      final engine = ProjectEngine(p);
      engine.execute(const [
        SetReferenceSettings(ReferenceSettings(automaticContactImages: true)),
        SetSheetLocked('control', true),
      ], expectedRevision: 0);
      final locked = engine.project;
      for (final command in const [
        SetReferenceSettings(
          ReferenceSettings(
            showReferences: false,
            automaticContactImages: true,
          ),
        ),
        SetReferenceOverrides('relay', 'coil', automaticContactImages: false),
        SetPreferredOccurrence('later', 'later_open'),
      ]) {
        expect(
          () => engine.execute([command], expectedRevision: 1),
          failsWith('locked_sheet'),
        );
        expect(engine.project, same(locked));
      }
    },
  );

  test('a locked reference-only view protects its remote main after undo', () {
    final seed = _views();
    final overview = seed.pages.last.copyWith(locked: true);
    final project = seed.copyWith(pages: [...seed.pages.take(4), overview]);
    final engine = ProjectEngine(project);
    final source = project.pages.first.devices.single;
    final move = MoveDevices('control', {source.id: const Vec2(800, 420)});
    for (final change in [
      move,
      const SetReferenceOverrides('relay', 'open', functionText: false),
      const SetReferenceSettings(ReferenceSettings(showReferences: false)),
    ]) {
      expect(
        () => engine.execute([change], expectedRevision: 0),
        failsWith('locked_sheet'),
      );
      expect(engine.project, same(project));
    }
    engine.execute([SetSheetLocked(overview.id, false)], expectedRevision: 0);
    engine.execute([move], expectedRevision: 1);
    expect(engine.undoSteps(2), isTrue);
    expect(
      () => engine.execute([move], expectedRevision: 4),
      failsWith('locked_sheet'),
    );
  });

  test('moving a coil skips the references on 498 unrelated locked sheets', () {
    final seed = relaySheets(250, 4);
    final first = seed.pages.first;
    final project = seed.copyWith(
      pages: [
        first.copyWith(
          devices: [
            for (final d in first.devices)
              d.copyWith(
                manualPorts: ManualPorts(
                  (d.symbol as BuiltinSymbolSpec).bindings.keys,
                ),
              ),
          ],
        ),
        seed.pages[1],
        for (final sheet in seed.pages.skip(2)) sheet.copyWith(locked: true),
      ],
      referenceSettings: const ReferenceSettings(automaticContactImages: true),
    );
    final index = SchematicIndex(project);
    final engine = ProjectEngine(project);
    final coil = project.pages.first.devices.first;
    final times = <int>[];
    for (var pass = 0; pass < 10; pass++) {
      final before = engine.project;
      final move = MoveDevices(first.id, {
        coil.id: coil.position + Vec2(pass.isEven ? 20 : -20, 0),
      });
      final timer = Stopwatch()..start();
      engine.execute([move], expectedRevision: pass);
      times.add(timer.elapsedMicroseconds);
      final delta = SchematicDelta(index, before, engine.project);
      expect(delta.affectedLockedReferences(), isEmpty);
      delta.commit();
      expect(
        ProjectQueries(engine.project).referenceRows(coil.id),
        hasLength(6),
      );
    }
    final warm = times.skip(4).toList()..sort();
    expect(
      warm[3],
      lessThan(100000),
      reason: 'Microseconds for a local move: $times',
    );
  });

  test('500 sheets share one pass for reference and contact lookup', () {
    final p = relaySheets(250, 4);
    final engine = ProjectEngine(p);
    final coil = p.pages.first.devices.first;
    final times = <int>[];
    for (var pass = 0; pass < 4; pass++) {
      final clock = Stopwatch()..start();
      engine.execute(const [
        SetReferenceSettings(
          ReferenceSettings(
            order: ReferenceOrder.number,
            automaticContactImages: true,
          ),
        ),
      ], expectedRevision: engine.project.revision);
      final resolver = ProjectResolver(engine.project);
      final first = resolver.referenceDisplay(coil);
      times.add(clock.elapsedMicroseconds);
      expect(first.contacts, hasLength(5));
      expect(
        ProjectQueries(engine.project).referenceRows(coil.id),
        hasLength(6),
      );
      var rows = 0;
      for (final sheet in p.pages) {
        for (final d in sheet.devices) {
          final display = resolver.referenceDisplay(d);
          rows += display.text.length + display.contacts.length;
        }
      }
      expect(rows, 15000);
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      engine.undo();
    }
    final warm = times.skip(1).toList()..sort();
    expect(
      warm[1],
      lessThan(100000),
      reason: 'Microseconds to apply and display the first coil: $times',
    );
  });
}
