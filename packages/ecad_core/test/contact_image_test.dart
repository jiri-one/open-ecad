// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'contact_image_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

void main() {
  test('a typed contact block follows the pole order of its function', () {
    final p = contactProject();
    final engine = ProjectEngine(p);
    final target = p.pages.last.deviceById('dev_open')!;
    final pins = (target.symbol as BuiltinSymbolSpec).bindings;
    final block = PortBlockSpec(
      width: 50,
      height: 40,
      ports: [
        BlockPort(
          id: 'out',
          terminalId: pins['out']!,
          side: PortSide.right,
          fraction: .5,
        ),
        BlockPort(
          id: 'in',
          terminalId: pins['in']!,
          side: PortSide.left,
          fraction: .5,
        ),
      ],
    );
    for (final (ports, expected) in [
      (block.ports, ('13', '14')),
      ([block.ports.first], ('', '14')),
      ([block.ports.last], ('13', '')),
    ]) {
      final spec = PortBlockSpec(width: 50, height: 40, ports: ports);
      engine.execute([UpdateDevice('signals', target.copyWith(symbol: spec))]);
      final rows = ProjectResolver(
        engine.project,
      ).contactRows(p.pages.first.devices.single);
      final row = rows.singleWhere((r) => r.functionId == 'open');
      expect(row.target!.device.id, target.id);
      expect((row.left, row.right), expected);
    }
  });

  test('the cross separates normally closed and open power contacts', () {
    final p = contactProject(
      image: const ContactImageSettings(form: ContactImageForm.cross),
    );
    final source = p.pages.first.devices.single;
    final original = ProjectResolver(p).contactRows(source).first;
    final power = p.pages.last.deviceById('dev_power')!;
    final symbol = power.symbol as BuiltinSymbolSpec;
    final component = p.components.single;
    final model = component.electrical!;
    final engine = ProjectEngine(p)..execute([
      UpdateComponent(
        component.copyWith(
          electrical: model.copyWith(
            functions: [
              for (final f in model.functions)
                f.id == power.functionId
                    ? f.copyWith(symbolKind: DeviceKind.main3Nc)
                    : f,
            ],
          ),
        ),
      ),
      UpdateDevice(
        'signals',
        power.copyWith(
          symbol: BuiltinSymbolSpec(
            kind: DeviceKind.main3Nc,
            bindings: symbol.bindings,
          ),
        ),
      ),
    ]);
    final rows = ProjectResolver(engine.project).contactRows(source);
    expect(contactColumns(rows).first.symbol, DeviceKind.main3Nc);
    final mixed = contactColumns([original, ...rows]);
    expect(mixed.map((c) => c.symbol), [
      DeviceKind.contactor,
      DeviceKind.main3Nc,
      DeviceKind.contactNo,
      DeviceKind.contactNc,
    ]);
    expect(mixed.first.rows.single, original);
    expect(mixed[1].rows.single.symbol, DeviceKind.main3Nc);
  });

  test('locked images protect remote links and visible port assignments', () {
    for (final form in ContactImageForm.values) {
      final p = contactProject(image: ContactImageSettings(form: form));
      final engine = ProjectEngine(p)
        ..execute([const SetSheetLocked('control', true)]);
      final device = p.pages.last.deviceById('dev_open')!;
      final symbol = device.symbol as BuiltinSymbolSpec;
      final swap = UpdateDevice(
        'signals',
        device.copyWith(
          symbol: symbol.copyWith(
            bindings: {
              'in': symbol.bindings['out']!,
              'out': symbol.bindings['in']!,
            },
          ),
        ),
      );
      final locked = engine.project;
      for (final command in [
        DeleteDevices('signals', {device.id}),
        UpdateDevice(
          'signals',
          device.copyWith(position: const Vec2(600, 350)),
        ),
      ]) {
        expect(() => engine.execute([command]), failsWith('locked_sheet'));
        expect(engine.project, same(locked));
        expect(engine.undoHistory, hasLength(1));
      }
      engine.execute([swap]);
      final row = ProjectResolver(engine.project)
          .contactRows(p.pages.first.devices.single)
          .singleWhere((r) => r.functionId == 'open');
      expect((row.left, row.right), ('13', '14'));
      engine.execute([
        UpdateDevice(
          'signals',
          p.pages.last
              .deviceById('dev_other')!
              .copyWith(labels: DeviceLabels(caption: const Vec2(25, 30))),
        ),
      ]);
    }
  });

  test('locked images protect only the contact designations they print', () {
    for (final form in ContactImageForm.values) {
      final p = contactProject(image: ContactImageSettings(form: form));
      final engine = ProjectEngine(p)
        ..execute([const SetSheetLocked('control', true)]);
      final relay = p.components.single;
      final model = relay.electrical!;
      final edit = UpdateComponent(
        relay.copyWith(
          electrical: model.copyWith(
            terminals: [
              for (final t in model.terminals)
                t.designation == '13' ? t.copyWith(designation: '53') : t,
            ],
          ),
        ),
      );
      if (form == ContactImageForm.mirror) {
        expect(() => engine.execute([edit]), failsWith('locked_sheet'));
        expect(engine.undoHistory, hasLength(1));
      } else {
        engine.execute([edit]);
        expect(engine.undoHistory, hasLength(2));
      }
    }
  });

  test('removing a drawing moves its contact to the unlinked reserves', () {
    final p = contactProject();
    final engine = ProjectEngine(p);
    final coil = p.pages.first.devices.single;
    ContactRow open() => ProjectResolver(
      engine.project,
    ).contactRows(coil).singleWhere((r) => r.functionId == 'open');
    engine.execute([
      DeleteDevices('signals', {'dev_open'}),
    ]);
    expect(open().target, isNull);
    expect((open().left, open().right), ('13', '14'));
    engine.undo();
    expect(open().target!.device.id, 'dev_open');
    engine.redo();
    expect(open().target, isNull);
  });

  test(
    'only the main coil lists contacts, mapped poles and unused functions',
    () {
      final project = contactProject();
      requireValidProject(project);
      final first = project.pages.first.devices.single;
      final second = project.pages.last.deviceById('dev_other')!;
      final resolver = ProjectResolver(project);
      final rows = resolver.contactRows(first);
      expect(rows.map((r) => (r.left, r.right, r.target?.device.id)), [
        ('1 3 5', '2 4 6', 'dev_power'),
        ('13', '14', 'dev_open'),
        ('25', '26', 'dev_closed'),
        ('31', '32 34', 'dev_change'),
        ('41', '42', null),
      ]);
      expect(resolver.contactRows(second), isEmpty);
      final engine = ProjectEngine(project)
        ..execute([SetMainFunction('signals', second.id)]);
      final changed = ProjectResolver(engine.project);
      expect(changed.contactRows(first), isEmpty);
      expect(
        changed.contactRows(second).map((r) => r.functionId),
        rows.map((r) => r.functionId),
      );
      engine.undo();
      expect(ProjectResolver(engine.project).contactRows(first), rows);
    },
  );

  test('the cross shares changeovers and appends reserves without links', () {
    final p = contactProject();
    final rows = ProjectResolver(p).contactRows(p.pages.first.devices.single);
    List<List<String>> columns(List<ContactRow> rows) => [
      for (final column in contactColumns(rows))
        [for (final row in column.rows) row.functionId],
    ];
    expect(columns(rows), [
      ['power'],
      ['open', 'change'],
      ['closed', 'change', 'reserve'],
    ]);
    expect(columns(rows.sublist(1)), [
      ['open', 'change'],
      ['closed', 'change', 'reserve'],
    ]);
    expect(columns([rows.last]), [
      <String>[],
      ['reserve'],
    ]);
  });

  test(
    'explicit placement, form, reset and readback are single reversible edits',
    () {
      final before = contactProject(image: null);
      final engine = ProjectEngine(before);
      final source = before.pages.first.devices.single;
      void change(ContactImageSettings? image) {
        final next = source.copyWith(
          labels: source.labels.copyWith(contactImage: image),
        );
        final command = UpdateDevice('control', next);
        engine.execute([EcadCommand.fromJson(jsonDecode(jsonEncode(command)))]);
      }

      expect(source.toJson(), isNot(contains('labels')));
      change(const ContactImageSettings());
      final active = engine.project;
      expect(active.sameContent(before), isFalse);
      expect(active.pages.first.devices.single.labels.toJson(), {
        'contactImage': <String, Object?>{},
      });
      change(const ContactImageSettings(form: ContactImageForm.cross));
      final cross = engine.project;
      expect(cross.sameContent(active), isFalse);
      change(
        const ContactImageSettings(
          form: ContactImageForm.cross,
          place: ContactImagePlace.bottom,
        ),
      );
      final bottom = engine.project;
      expect(bottom.sameContent(cross), isFalse);
      const hand = ContactImageSettings(
        form: ContactImageForm.cross,
        place: ContactImagePlace.bottom,
        anchor: Vec2(-20, 30),
      );
      change(hand);
      final loaded = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      expect(loaded.sameContent(engine.project), isTrue);
      expect(loaded.sameContent(bottom), isFalse);
      expect(
        loaded.pages.first.devices.single.labels.contactImage!.toJson(),
        hand.toJson(),
      );
      expect(engine.undoHistory, hasLength(4));
      engine.undo();
      expect(engine.project.sameContent(bottom), isTrue);
      engine.redo();
      expect(engine.project.sameContent(loaded), isTrue);
      change(null);
      expect(engine.project.sameContent(before), isTrue);
    },
  );

  test('invalid form, anchor and a locked drawing cannot change the image', () {
    for (final data in [
      {'form': 'table'},
      {'place': 'top'},
      {'extra': true},
    ]) {
      expect(
        () => DeviceLabels.fromJson({'contactImage': data}),
        failsWith('invalid_schema'),
      );
    }
    final project = contactProject();
    final engine = ProjectEngine(project);
    final source = project.pages.first.devices.single;
    for (final labels in [
      DeviceLabels(automaticImageAnchor: const Vec2(0, double.nan)),
      DeviceLabels(
        automaticImageAnchor: Vec2.zero,
        contactImage: const ContactImageSettings(),
      ),
    ]) {
      expect(
        () => engine.execute([
          UpdateDevice('control', source.copyWith(labels: labels)),
        ], expectedRevision: 0),
        failsWith('invalid_label'),
      );
    }
    expect(
      () => engine.execute([
        UpdateDevice(
          'control',
          source.copyWith(
            labels: DeviceLabels(
              contactImage: const ContactImageSettings(
                anchor: Vec2(double.nan, 0),
              ),
            ),
          ),
        ),
      ]),
      failsWith('invalid_label'),
    );
    expect(engine.canUndo, isFalse);
    engine.execute([const SetSheetLocked('control', true)]);
    expect(
      () => engine.execute([
        UpdateDevice(
          'control',
          source.copyWith(labels: const DeviceLabels.automatic()),
        ),
      ]),
      failsWith('locked_sheet'),
    );
    expect(engine.undoHistory, hasLength(1));
  });

  test(
    'copies and sheet templates keep the image and target only their new contacts',
    () {
      const image = ContactImageSettings(
        form: ContactImageForm.cross,
        anchor: Vec2(60, 150),
      );
      final project = contactProject(image: image, sameSheet: true);
      final source = project.pages.single;
      final target = Sheet(id: 'copy', number: '2', name: 'Copy');
      final selection = SchematicSelection.capture(
        project,
        source,
        source.devices.map((d) => d.id).toSet(),
      );
      final preview =
          selection.prepareCopy(project, target, sameDocument: true).preview;
      final template = SheetTemplate.fromJson(
        jsonDecode(
          jsonEncode(SheetTemplates.capture(project, source, 'Relay')),
        ),
      );
      final engine = ProjectEngine(project)..execute(
        SheetTemplates.copyContents(
          project,
          template.sheet,
          target,
          origin: template.content,
        ),
      );
      for (final copy in [preview, engine.project]) {
        final sheet = copy.pages.last;
        final main = sheet.devices.singleWhere((d) => d.isMainFunction);
        expect(main.id, isNot('dev_coil'));
        expect(main.labels.contactImage!.toJson(), image.toJson());
        final rows = ProjectResolver(copy).contactRows(main);
        expect(rows, hasLength(5));
        expect(
          rows.where((r) => r.target != null).map((r) => r.target!.sheet.id),
          everyElement(sheet.id),
        );
        for (final row in rows) {
          expect(source.deviceById(row.target?.device.id ?? ''), isNull);
        }
      }
    },
  );
}
