// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

Device _alternate(Device contact) {
  final terminals = (contact.symbol as BuiltinSymbolSpec).bindings;
  final ports = definitionFor(DeviceKind.coil).ports;
  return contact.copyWith(
    id: 'alternate',
    mode: OccurrenceMode.reference,
    position: const Vec2(470, 370),
    symbol: BuiltinSymbolSpec(
      kind: DeviceKind.coil,
      bindings: {
        ports.first.id: terminals['in']!,
        ports.last.id: terminals['out']!,
      },
    ),
  );
}

List<ContactRow> _rows(EcadProject project) =>
    ProjectResolver(
      project,
    ).referenceDisplay(project.pages.first.devices.single).contacts;

Iterable<EcadProject> _drawings() sync* {
  final p = contactProject(image: null);
  final open = p.pages.last.deviceById('dev_open')!;
  final structure = StructureContext(locationPath: ['A']);
  for (final order in ReferenceOrder.values) {
    for (final first in [false, true]) {
      for (final drafts in [false, true]) {
        for (final choice in ['', 'draft_open', 'alternate', 'last_open']) {
          for (final section in ['control_group', 'other_group']) {
            final same = section == 'control_group';
            yield p.copyWith(
              sheetProfiles: const [
                SheetProfile(
                  id: 'draft',
                  name: 'Draft',
                  base: SheetType.multiLine,
                  analysed: false,
                ),
              ],
              sections: const [
                SheetSection(id: 'control_group', name: 'Control', number: '9'),
                SheetSection(id: 'other_group', name: 'Other', number: '2'),
              ],
              pages: [
                p.pages.first.copyWith(
                  sectionId: 'control_group',
                  number: '9.1',
                  structure: structure,
                  documentCode: 'S',
                ),
                Sheet(
                  id: 'draft_sheet',
                  name: 'Draft',
                  number: '9.2',
                  profileId: 'draft',
                  sectionId: 'control_group',
                  structure: structure,
                  documentCode: 'P',
                  devices: [
                    open.copyWith(
                      id: 'draft_open',
                      preferred: choice == 'draft_open',
                    ),
                  ],
                ),
                p.pages.last.copyWith(
                  locked: true,
                  sectionId: section,
                  number: same ? '9.3' : '2.3',
                  structure: structure,
                  documentCode: 'S',
                  devices: [
                    ...p.pages.last.devices,
                    _alternate(open).copyWith(preferred: choice == 'alternate'),
                  ],
                ),
                Sheet(
                  id: 'last',
                  name: 'Last',
                  number: '9.4',
                  sectionId: 'control_group',
                  structure: StructureContext(locationPath: ['B']),
                  documentCode: 'S',
                  devices: [
                    open.copyWith(
                      id: 'last_open',
                      preferred: choice == 'last_open',
                    ),
                  ],
                ),
              ],
              referenceSettings: ReferenceSettings(
                order: order,
                firstOnly: first,
                includeDrafts: drafts,
              ),
            );
          }
        }
      }
    }
  }
}

void main() {
  test(
    'a preferred coil does not select a main function for the whole relay',
    () {
      final seed = contactProject(image: null);
      final coil = seed.pages.first.devices.single.copyWith(
        isMainFunction: false,
      );
      final engine = ProjectEngine(
        seed.copyWith(
          pages: [
            seed.pages.first.copyWith(devices: [coil]),
            seed.pages.last,
          ],
        ),
      );
      final before = ProjectResolver(engine.project).navigationTargets('relay');
      expect(before, hasLength(6));
      engine.execute([const SetPreferredOccurrence('control', 'dev_coil')]);
      final resolver = ProjectResolver(engine.project);
      expect(resolver.navigationTarget('relay'), isNull);
      expect(
        resolver.navigationTargets('relay').map((o) => o.device.id),
        before.map((o) => o.device.id),
      );
      engine.execute([const SetMainFunction('control', 'dev_coil')]);
      expect(
        ProjectResolver(engine.project).navigationTarget('relay')!.device.id,
        coil.id,
      );
    },
  );

  test(
    'a hidden main keeps its role and contacts link to its visible view',
    () {
      final p = contactProject(image: null);
      final coil = p.pages.first.devices.single;
      final project = p.copyWith(
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
        referenceSettings: const ReferenceSettings(
          includeDrafts: false,
          firstOnly: true,
        ),
        pages: [
          p.pages.first.copyWith(profileId: 'draft'),
          p.pages.last,
          Sheet(
            id: 'issued',
            number: '3',
            name: 'Issued',
            devices: [coil.copyWith(id: 'issued_coil', isMainFunction: false)],
          ),
        ],
      );
      requireValidProject(project);
      final resolver = ProjectResolver(project);
      expect(resolver.mainOccurrence('relay')!.device.id, coil.id);
      expect(resolver.navigationTarget('relay')!.device.id, 'issued_coil');
      final query = ProjectQueries(project);
      expect(query.referenceRows('dev_open').map((r) => r['deviceId']), [
        'issued_coil',
      ]);
      final views = query
          .occurrences('relay')
          .items
          .where((o) => o.functionId == 'coil');
      expect(views.singleWhere((o) => o.isMain).deviceId, coil.id);
      expect(views.singleWhere((o) => o.isPreferred).deviceId, 'issued_coil');
    },
  );

  for (final count in [1, 2]) {
    test('a filtered main leaves $count available wiring targets', () {
      final seed = contactProject(image: null);
      final visible = seed.pages.last.devices.take(count).toList();
      final project = seed.copyWith(
        sheetProfiles: const [
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
        referenceSettings: const ReferenceSettings(includeDrafts: false),
        pages: [
          seed.pages.first.copyWith(profileId: 'draft'),
          seed.pages.last.copyWith(devices: visible),
        ],
      );
      requireValidProject(project);
      final resolver = ProjectResolver(project);
      expect(resolver.mainOccurrence('relay')!.device.isMainFunction, isTrue);
      expect(
        resolver.navigationTargets('relay').map((o) => o.device.id),
        unorderedEquals(visible.map((d) => d.id)),
      );
      expect(resolver.navigationTarget('relay')?.device, visible.singleOrNull);
    });
  }

  test(
    'both image forms agree with text, navigation and unplaced functions',
    () {
      var count = 0;
      for (final p in _drawings()) {
        count++;
        requireValidProject(p);
        final source = p.pages.first;
        final coil = source.devices.single;
        final resolver = ProjectResolver(p);
        final q = ProjectQueries(p);
        final text = q.referenceRows(coil.id).toList();
        final navigation = {
          for (final o in q.crossReferences(coil.id).items)
            if (o.isPreferred) o.functionId: o.deviceId,
        };
        final settings = p.referenceSettings;
        final preferred =
            p.pages
                .expand((s) => s.devices)
                .where((d) => d.functionId == 'open' && d.preferred)
                .firstOrNull
                ?.id;
        final defaultView = settings.includeDrafts ? 'draft_open' : 'dev_open';
        expect(
          navigation['open'],
          preferred == 'draft_open' ? defaultView : preferred ?? defaultView,
        );
        expect(
          text.any((r) => r['deviceId'] == 'draft_open'),
          settings.includeDrafts &&
              (!settings.firstOnly || preferred != 'last_open'),
        );
        for (final row in text) {
          final page = p.sheetById(row['sheetId']! as String)!;
          final device = page.deviceById(row['deviceId']! as String)!;
          final zone = resolver.occurrenceZone((sheet: page, device: device))!;
          final address = switch (page.id) {
            'draft_sheet' => '&P/2',
            'last' => '+B&S/9.4',
            _ => page.sectionId == source.sectionId ? '3' : '+A&S/2.3',
          };
          expect(row['reference'], '$address · ${zone.label}');
        }
        final unused = q
            .functions('relay', represented: false)
            .items
            .map((row) => row.function.id);
        for (final form in ContactImageForm.values) {
          final project = p.copyWith(
            pages: [
              source.copyWith(
                devices: [
                  coil.copyWith(
                    labels: DeviceLabels(
                      contactImage: ContactImageSettings(form: form),
                    ),
                  ),
                ],
              ),
              ...p.pages.skip(1),
            ],
          );
          final rows = ProjectQueries(project).referenceRows(coil.id).toList();
          expect(
            rows
                .where((r) => !r.containsKey('deviceId'))
                .map((r) => r['functionId']),
            unused,
          );
          expect(rows.last['functionId'], 'reserve');
          expect(rows.last, isNot(contains('reference')));
          final linked = rows.where((r) => r['deviceId'] != null);
          expect(
            linked.map((r) => r['deviceId']),
            unorderedEquals(text.map((r) => r['deviceId'])),
          );
          for (final id in ['power', 'open', 'closed', 'change']) {
            final row = linked.singleWhere(
              (r) => r['kind'] == form.name && r['functionId'] == id,
            );
            final target = text.singleWhere(
              (r) => r['deviceId'] == navigation[id],
            );
            for (final field in ['deviceId', 'sheetId', 'reference']) {
              expect(
                row[field],
                target[field],
                reason: 'Drawing $count, $form, $id',
              );
            }
          }
          final columns = contactColumns(_rows(project));
          expect(columns.last.rows.last.functionId, 'reserve');
          expect(columns.last.rows.last.target, isNull);
        }
      }
      expect(count, 96);
    },
  );

  test('first and all select the same reference even with reversed IDs', () {
    final p = contactProject();
    final sheet = p.pages.last;
    final open = sheet
        .deviceById('dev_open')!
        .copyWith(mode: OccurrenceMode.reference);
    for (final first in [false, true]) {
      final book = p.copyWith(
        referenceSettings: ReferenceSettings(firstOnly: first),
        pages: [
          p.pages.first,
          sheet.copyWith(
            devices: [
              open.copyWith(id: 'a_later', position: const Vec2(200, 300)),
              open.copyWith(id: 'z_first'),
            ],
          ),
        ],
      );
      requireValidProject(book);
      final target = _rows(book).first.target!.device.id;
      expect(target, 'z_first');
      expect(
        ProjectQueries(book)
            .crossReferences('dev_coil')
            .items
            .singleWhere((o) => o.isPreferred)
            .deviceId,
        target,
      );
    }
  });

  test('a saved image on a main contact still includes the whole device', () {
    final p = contactProject(source: DeviceKind.contactor);
    requireValidProject(p);
    expect(_rows(p).map((r) => r.target?.device.id), [
      'dev_power',
      'dev_open',
      'dev_closed',
      'dev_change',
      null,
    ]);
    expect(
      ProjectQueries(
        p,
      ).referenceRows('dev_coil').where((r) => r['kind'] == 'text'),
      isEmpty,
    );
  });

  test(
    'a typed contact uses its physical type and the preferred mapped view',
    () {
      final p = contactProject();
      final sheet = p.pages.last;
      final alt = _alternate(sheet.deviceById('dev_open')!);
      final engine = ProjectEngine(p);
      engine.execute([
        AddDevice(sheet.id, alt),
        SetPreferredOccurrence(sheet.id, alt.id),
      ], expectedRevision: 0);
      final row = _rows(
        engine.project,
      ).singleWhere((r) => r.functionId == 'open');
      expect(
        (row.symbol, row.left, row.right, row.target!.device.id),
        (DeviceKind.contactNo, '13', '14', alt.id),
      );
      expect(
        ProjectQueries(
          engine.project,
        ).referenceRows(alt.id).map((r) => r['deviceId']),
        ['dev_coil', 'dev_open'],
      );
    },
  );

  test('a preferred view cannot reorder or promote physical poles', () {
    final p = contactProject();
    final model = p.components.single.electrical!;
    for (final (id, kind, order, left, right) in [
      ('change', DeviceKind.potentiometer, [1, 0, 2], '31', '32 34'),
      ('change', DeviceKind.coil, [2, 1], '', '32 34'),
      ('power', DeviceKind.main3, [5, 2, 4, 1, 3, 0], '1 3 5', '2 4 6'),
      ('power', DeviceKind.coil, [4, 2], '5', '4'),
    ]) {
      final pins = model.functionById(id)!.terminalIds;
      final ports = definitionFor(kind).ports;
      final original = p.pages.last.deviceById('dev_$id')!;
      for (final symbol in [
        BuiltinSymbolSpec(
          kind: kind,
          bindings: {for (final (i, n) in order.indexed) ports[i].id: pins[n]},
        ),
        PortBlockSpec(
          width: 60,
          height: 100,
          ports: [
            for (final (i, n) in order.indexed)
              BlockPort(
                id: 'p$i',
                terminalId: pins[n],
                side: PortSide.left,
                fraction: (i + 1) / (order.length + 1),
              ),
          ],
        ),
      ]) {
        final view = original.copyWith(
          id: 'other_view',
          mode: OccurrenceMode.reference,
          position: const Vec2(500, 300),
          symbol: symbol,
        );
        final engine = ProjectEngine(p)..execute([
          AddDevice('signals', view),
          SetPreferredOccurrence('signals', view.id),
        ]);
        final row = ProjectQueries(engine.project)
            .referenceRows('dev_coil')
            .singleWhere((r) => r['deviceId'] == view.id);
        expect((row['left'], row['right']), (left, right));
      }
    }
  });

  test('rebinding a main view transfers preference in one reversible edit', () {
    final p = contactProject(image: null);
    final coil = p.pages.first.devices.single;
    final open = p.pages.last.deviceById('dev_open')!;
    final next = coil.copyWith(
      functionId: open.functionId,
      symbol: _alternate(open).symbol,
      preferred: false,
    );
    for (final command in [
      UpdateDevice('control', next),
      UpdateDevices('control', [next]),
    ]) {
      final engine = ProjectEngine(p);
      engine.execute(const [
        SetPreferredOccurrence('signals', 'dev_open'),
      ], expectedRevision: 0);
      final before = engine.project;
      engine.execute([command], expectedRevision: 1);
      final resolver = ProjectResolver(engine.project);
      final preferred = resolver.preferredOccurrence('relay', 'open');
      expect(preferred, resolver.mainOccurrence('relay'));
      expect(preferred!.device.id, coil.id);
      expect(engine.project.pages.last.deviceById(open.id)!.preferred, isFalse);
      expect(engine.undoHistory, hasLength(2));
      engine.undo();
      expect(engine.project.sameContent(before), isTrue);
      engine.execute(const [
        SetSheetLocked('signals', true),
      ], expectedRevision: 3);
      final locked = engine.project;
      expect(
        () => engine.execute([command], expectedRevision: 4),
        failsWith('locked_sheet'),
      );
      expect(engine.project, same(locked));
    }
  });

  test('an old locked sheet number stays nonempty and unambiguous', () {
    final p = contactProject(image: null);
    final target = p.pages.last.deviceById('dev_open')!;
    final book = p.copyWith(
      sections: const [
        SheetSection(id: 'section', name: 'Electrics', number: '21'),
      ],
      pageSeparator: '',
      pages: [
        p.pages.first.copyWith(sectionId: 'section', number: '211'),
        p.pages.last.copyWith(
          sectionId: 'section',
          number: '21',
          locked: true,
          devices: [target],
        ),
        for (final number in ['2121', '212121'])
          Sheet(
            id: 'sheet$number',
            name: 'View',
            sectionId: 'section',
            number: number,
            devices: [target.copyWith(id: 'view$number')],
          ),
      ],
    );
    requireValidProject(book);
    final rows = ProjectQueries(book).referenceRows('dev_coil');
    expect(rows.map((r) => r['reference']), [
      '21 · A3',
      '2121 · A3',
      '212121 · A3',
    ]);
  });
}
