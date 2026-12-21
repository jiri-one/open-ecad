// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Adapted scenarios from OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

const _root = StructureContext.empty();
const _relay = 'component_relay';

typedef _Piece = ({Component component, Device device});

_Piece _piece(
  String id,
  String name,
  double x,
  double y, {
  StructureContext context = _root,
  OccurrenceMode mode = OccurrenceMode.wiring,
}) {
  final pair = createBuiltinComponent(
    componentId: id,
    deviceId: 'dev_$id',
    kind: DeviceKind.coil,
    designation: name,
    position: Vec2(x, y),
    mode: mode,
  );
  return (
    component: pair.component.copyWith(
      designation: null,
      reference: ComponentReference(context: context, localDesignation: name),
    ),
    device: pair.device,
  );
}

EcadProject _book(List<_Piece> pieces, [List<_Piece> others = const []]) =>
    EcadProject(
      id: 'book',
      name: 'Control',
      pages: [
        Sheet(
          id: 'first',
          name: 'First',
          number: '9',
          devices: pieces.map((p) => p.device).toList(),
        ),
        Sheet(
          id: 'second',
          name: 'Second',
          number: '2',
          devices: others.map((p) => p.device).toList(),
        ),
      ],
      components: [
        for (final p in [...pieces, ...others]) p.component,
      ],
    );

EcadProject _swap() {
  final demo = DemoProject.create();
  final other = _piece('other', 'K1', 850, 330);
  return demo.copyWith(
    components: [
      demo.components.first.copyWith(
        designation: null,
        reference: ComponentReference(localDesignation: 'K2'),
      ),
      ...demo.components.skip(1),
      other.component,
    ],
    pages: [
      demo.pages.first.copyWith(
        devices: [other.device, ...demo.pages.first.devices],
      ),
      ...demo.pages.skip(1),
    ],
  );
}

Map<String, String> _names(DeviceNumberingPreview preview) =>
    preview.changes.map((id, ref) => MapEntry(id, ref.full));

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test(
    'counter aliases share a reservation without changing the printed number',
    () {
      final seed = _book([_piece('a', 'K8', 110, 120)]);
      final protected = Component(
        id: 'held',
        reference: ComponentReference(localDesignation: 'k001'),
        designationProtected: true,
      );
      final project = seed.copyWith(
        components: [...seed.components, protected],
      );
      expect(nextLocalDesignation(project, _root, 'K'), 'K2');
      final sequence = LocalDesignationSequence(seed)
        ..reserveIncoming(protected.reference!);
      expect(sequence.take(_root, prefix: 'K').localDesignation, 'K2');
      final preview = DeviceNumbering(project).preview(step: 2);
      expect(_names(preview), {'a': '-K3'});
      final engine = ProjectEngine(project)
        ..execute([preview.command], expectedRevision: 0);
      expect(
        EcadProject.fromJson(
          engine.project.toJson(),
        ).componentById('held')!.designation,
        '-k001',
      );
      expect(
        () => engine.execute([
          UpdateComponent(
            engine.project.components.first.copyWith(
              reference: ComponentReference(localDesignation: 'K1'),
            ),
          ),
        ]),
        _fails('duplicate_designation'),
      );
      engine.undo();
      expect(engine.project.sameContent(project), isTrue);
    },
  );

  test('only the final device counter is numeric within a structure', () {
    final other = StructureContext(locationPath: ['ROOM01']);
    final book = _book([
      _piece('a', '1', 110, 120),
      _piece('b', '01', 220, 250),
      _piece('c', '001', 330, 350),
      _piece('d', '001', 440, 450, context: other),
      _piece(
        'e',
        '1',
        550,
        550,
        context: StructureContext(locationPath: ['ROOM1']),
      ),
    ]);
    final duplicates = validateProject(
      book,
    ).where((d) => d.code == 'duplicate_designation');
    expect(duplicates.map((d) => d.componentId), ['b', 'c']);
  });
  test(
    'profile, protection and class survive a save and explicit conversion is reversible',
    () {
      final book = _book([
        _piece('a', 'K9', 100, 100),
        _piece('held', 'Q1', 200, 100),
        _piece('unknown', 'B8', 300, 100),
      ]);
      final p = book.copyWith(
        components: [
          book.components.first,
          book.components[1].copyWith(designationProtected: true),
          book.components.last.copyWith(designationClass: null),
        ],
      );
      final engine = ProjectEngine(p);
      final profile = DesignationProfile(
        draftEdition: 'Draft',
        overrides: {SymbolFunction.coil: 'Q'},
      );
      final command = SetDesignationProfile(profile);
      engine.execute([EcadCommand.fromJson(command.toJson())]);
      expect(engine.project.components.map((c) => c.designation), [
        '-K9',
        '-Q1',
        '-B8',
      ]);
      final restored = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project.toJson())),
      );
      expect(restored.sameContent(engine.project), isTrue);
      expect(restored.designationProfile.toJson(), profile.toJson());
      expect(restored.components.first.designationClass, SymbolFunction.coil);
      expect(restored.components[1].designationProtected, isTrue);
      final numbering = DeviceNumbering(restored);
      expect(_names(numbering.preview()), {'a': '-K1', 'unknown': '-B1'});
      expect(
        () => numbering.preview(componentIds: ['held']),
        _fails('invalid_numbering_selection'),
      );
      final change = numbering.preview(convertProfile: true);
      expect(_names(change), {'a': '-Q2', 'unknown': '-B1'});
      final converted = ProjectEngine(restored)
        ..execute([EcadCommand.fromJson(change.command.toJson())]);
      expect(converted.project.components.first.designation, '-Q2');
      expect(converted.project.components[1].designation, '-Q1');
      converted.undo();
      expect(converted.project.sameContent(restored), isTrue);
      expect(
        () => converted.execute([change.command]),
        _fails('stale_revision'),
      );
      converted.redo();
      expect(
        () => converted.execute([change.command]),
        _fails('stale_revision'),
      );
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
      engine.redo();
      expect(engine.project.sameContent(restored), isTrue);
    },
  );
  test(
    'above maximum respects the original series, scope, step and arbitrary sized counters',
    () {
      final scope = StructureContext(locationPath: ['R1']);
      final p = _book([
        _piece('a', 'K8', 100, 100),
        _piece('b', 'k5', 220, 100),
        _piece('c', 'K3', 340, 100, context: scope),
      ]).copyWith(designationProfile: DesignationProfile(aboveMaximum: true));
      expect(nextLocalDesignation(p, _root, 'K'), 'K9');
      expect(nextLocalDesignation(p, scope, 'K'), 'K4');
      expect(nextLocalDesignation(p, scope, 'F'), 'F1');
      expect(_names(DeviceNumbering(p).preview(start: 1, step: 3)), {
        'a': '-K10',
        'b': '-k13',
        'c': '+R1-K4',
      });
      expect(_names(DeviceNumbering(p).preview(aboveMaximum: false)), {
        'a': '-K1',
        'b': '-k2',
        'c': '+R1-K1',
      });
      final big = p.copyWith(
        components: [
          ...p.components,
          const Component(id: 'large', designation: 'F9999999999999999999999'),
        ],
      );
      expect(nextLocalDesignation(big, _root, 'F'), 'F10000000000000000000000');
      final preview = DeviceNumbering(p).preview();
      final engine = ProjectEngine(p)
        ..execute([EcadCommand.fromJson(preview.command.toJson())]);
      expect(engine.project.componentById('a')!.designation, '-K9');
    },
  );
  test(
    'a reference main requires an explicit ID and cannot select a class from its symbol',
    () {
      final book = _book([
        _piece('ref', 'K8', 100, 100, mode: OccurrenceMode.reference),
      ]);
      final p = book.copyWith(
        designationProfile: DesignationProfile(
          overrides: {SymbolFunction.coil: 'Y', SymbolFunction.relay: 'R'},
        ),
        components: [
          book.components.single.copyWith(
            designationClass: SymbolFunction.relay,
          ),
        ],
      );
      final numbering = DeviceNumbering(p);
      expect(numbering.preview(convertProfile: true).changes, isEmpty);
      expect(numbering.selectable.single.device.mode, OccurrenceMode.reference);
      final change = numbering.preview(
        componentIds: ['ref'],
        convertProfile: true,
      );
      expect(_names(change), {'ref': '-R1'});
      final result = ProjectReadTools(p).call('preview_device_numbering', {
        'componentIds': ['ref'],
        'convertProfile': true,
        'aboveMaximum': false,
      });
      expect((result['items'] as List).single['after'], '-R1');
      expect(
        () => ProjectReadTools(
          p,
        ).call('preview_device_numbering', {'convertProfile': 1}),
        _fails('invalid_schema'),
      );
      expect(p.components.single.designation, '-K8');
    },
  );
  test(
    'invalid profiles and non-letter exceptions fail at the input boundary',
    () {
      final json = const DesignationProfile.defaults().toJson();
      for (final value in ['A-', '1', 'x2', '', 'A' * 17]) {
        expect(
          () => DesignationProfile(overrides: {SymbolFunction.relay: value}),
          _fails('invalid_designation_profile'),
        );
      }
      expect(
        () => DesignationProfile.fromJson({...json, 'version': 2}),
        _fails('invalid_designation_profile'),
      );
      expect(
        () => DesignationProfile.fromJson({
          ...json,
          'overrides': {'unknown': 'A'},
        }),
        _fails('invalid_schema'),
      );
      expect(
        () => DesignationProfile.fromJson({...json, 'approved': true}),
        _fails('invalid_schema'),
      );
    },
  );
  test(
    'sheet order, frame columns and independent case-insensitive series',
    () {
      final book = _book(
        [
          _piece('right', 'Ka9', 880, 80),
          _piece('lower', 'ka8', 100, 550),
          _piece('upper', 'KA7', 115, 150),
          _piece('other', 'K9', 320, 300),
          _piece(
            'branch',
            'KA5',
            510,
            200,
            context: StructureContext(locationPath: ['East']),
          ),
        ],
        [_piece('last', 'KA1', 90, 90)],
      );
      final numbering = DeviceNumbering(book);
      final rows = numbering.candidates;
      expect(rows.map((r) => r.device.componentId), [
        'upper',
        'lower',
        'other',
        'branch',
        'right',
        'last',
      ]);
      expect(rows.first.address!.column, rows[1].address!.column);
      expect(_names(numbering.preview()), {
        'upper': '-KA1',
        'lower': '-ka2',
        'other': '-K1',
        'branch': '+East-KA1',
        'right': '-Ka3',
        'last': '-KA4',
      });
      expect(_names(numbering.preview(sheetId: 'first', start: 5, step: 4)), {
        'upper': '-KA5',
        'lower': '-ka9',
        'other': '-K5',
        'right': '-Ka13',
      });
      expect(
        numbering.preview(sheetId: 'first').changes['upper']!.full,
        '-KA2',
      );
      final engine = ProjectEngine(book)
        ..execute([numbering.preview().command]);
      expect(DeviceNumbering(engine.project).preview().changes, isEmpty);
    },
  );

  test('sheets without zones use Y, X and a stable ID for ties', () {
    final book = _book([
      _piece('below', 'B5', 100, 200),
      _piece('right', 'B4', 830, 100),
      _piece('z', 'B8', 500, 100),
      _piece('a', 'B6', 500, 100),
    ]).copyWith(defaultFrame: const FrameChoice.none());
    final numbering = DeviceNumbering(book);
    expect(numbering.candidates.first.address, isNull);
    expect(numbering.preview().command.componentIds, [
      'a',
      'z',
      'right',
      'below',
    ]);
  });

  test(
    'partial preparation and incoming names share full designation keys',
    () {
      final bay = StructureContext(productPath: ['Bay']);
      final project = _book([]).copyWith(
        components: const [
          Component(id: 'legacy', designation: ' k1 '),
          Component(id: 'accent', designation: 'Ř1'),
          Component(id: 'release', designation: '-K5'),
          Component(id: 'branch', designation: '-bay-K1'),
        ],
      );
      final sequence = LocalDesignationSequence(
        project,
        excluding: {'release'},
        start: 1,
        step: 2,
      );
      expect(sequence.prepare().take(1), hasLength(1));
      sequence.reserveIncoming(ComponentReference(localDesignation: 'k3'));
      expect(sequence.take(_root, prefix: 'K', preferred: 'K1').full, '-K5');
      expect(sequence.take(bay, prefix: 'K').full, '-Bay-K3');
      expect(sequence.take(_root, prefix: 'k', preferred: 'K3').full, '-K3');
      expect(sequence.take(_root, prefix: 'k').full, '-k7');
      expect(sequence.take(_root, prefix: 'ř').full, '-ř3');
      expect(sequence.prepare(), isEmpty);
    },
  );

  test('unselected, unplaced, strip and literal names remain reserved', () {
    final bay = StructureContext(productPath: ['Bay']);
    final book = _book([
      _piece('kept', 'K4', 90, 120),
      _piece('root', 'K9', 300, 240),
      _piece('bay', 'K9', 550, 170, context: bay),
      _piece(
        'next',
        'k8',
        800,
        170,
        context: StructureContext(productPath: ['BAY']),
      ),
    ]);
    final project = book.copyWith(
      components: [
        ...book.components,
        const Component(id: 'bare', designation: ' k1 '),
        const Component(id: 'literal', designation: ' -bay-K1 '),
        Component(
          id: 'unplaced',
          reference: ComponentReference(localDesignation: 'K3'),
        ),
      ],
      terminalStrips: [
        TerminalStrip(
          id: 'strip',
          reference: ComponentReference(localDesignation: 'K2'),
        ),
      ],
    );
    final preview = DeviceNumbering(
      project,
    ).preview(componentIds: ['next', 'bay', 'root']);
    expect(_names(preview), {
      'root': '-K5',
      'bay': '-Bay-K2',
      'next': '-BAY-k3',
    });
    expect(nextLocalDesignation(project, _root, 'K'), 'K5');
    final engine = ProjectEngine(project)..execute([preview.command]);
    expect(nextLocalDesignation(engine.project, _root, 'K'), 'K6');
    expect(engine.project.componentById('kept')!.designation, '-K4');
    expect(engine.project.terminalStrips.single.reference.full, '-K2');
    expect(
      _names(
        DeviceNumbering(
          project,
        ).preview(componentIds: ['root'], start: 1, step: 3),
      ),
      {'root': '-K7'},
    );
  });

  test(
    'opaque, padded, reference-only, terminal and draft pieces stay out',
    () {
      final terminal = createTerminalComponent(
        componentId: 'piece',
        deviceId: 'terminal',
        stripId: 'strip',
        position: const Vec2(780, 300),
      );
      final book = _book(
        [
          _piece('padded', 'K05', 100, 100),
          _piece('zero', 'K0', 250, 140),
          _piece('special', '1K7', 400, 180),
          _piece('reference', 'K1', 500, 300, mode: OccurrenceMode.reference),
          _piece('literal', 'K2', 600, 300),
          _piece('eligible', 'K9', 700, 300),
          terminal,
        ],
        [_piece('draft', 'K3', 160, 240)],
      );
      final project = book.copyWith(
        components: [
          for (final c in book.components)
            c.id == 'literal'
                ? c.copyWith(designation: '-K2', reference: null)
                : c,
        ],
        terminalStrips: [
          TerminalStrip(
            id: 'strip',
            reference: ComponentReference(localDesignation: 'X9'),
          ),
        ],
        sheetProfiles: const [
          SheetProfile(
            id: 'draftProfile',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
        pages: [
          book.pages.first,
          book.pages.last.copyWith(profileId: 'draftProfile'),
        ],
      );
      final numbering = DeviceNumbering(project);
      expect(numbering.preview().command.componentIds, ['eligible']);
      expect(_names(numbering.preview()), {'eligible': '-K4'});
      final engine = ProjectEngine(project)
        ..execute([numbering.preview().command]);
      expect(engine.project.componentById('piece')!.terminal!.number, '1');
    },
  );

  test(
    'main occurrence controls scope, any locked view protects the piece',
    () {
      final book = _swap();
      final contact = book.pages[1];
      final main = book.copyWith(
        pages: [
          book.pages.first,
          contact.copyWith(
            devices: [
              contact.devices.first.copyWith(isMainFunction: true),
              contact.devices.last,
            ],
          ),
          ...book.pages.skip(2),
        ],
      );
      final numbering = DeviceNumbering(main);
      expect(numbering.preview(sheetId: 'sheet_contact').command.componentIds, [
        _relay,
      ]);
      expect(numbering.preview(sheetId: 'sheet_control').command.componentIds, [
        'other',
      ]);
      expect(numbering.candidates.last.device.id, 'dev_contact');
      for (final index in [0, 1, 2]) {
        final locked = book.copyWith(
          pages: [
            for (final (i, page) in book.pages.indexed)
              page.copyWith(locked: i == index),
          ],
        );
        final preview = DeviceNumbering(locked).preview(start: 2);
        expect(preview.command.componentIds, index == 0 ? isEmpty : ['other']);
        if (index != 0) expect(_names(preview), {'other': '-K3'});
        expect(
          () => ProjectEngine(
            locked,
          ).execute([DeviceNumbering(book).preview().command]),
          _fails('invalid_numbering_selection'),
        );
      }
    },
  );

  test(
    'a reference can protect its owner without participating in numbering',
    () {
      final book = _swap();
      final contact = book.pages[1];
      final reference = contact.devices.last;
      final separate = book.copyWith(
        pages: [
          book.pages.first,
          contact.copyWith(devices: [contact.devices.first]),
          ...book.pages.skip(2),
          Sheet(
            id: 'copy',
            name: 'Copy',
            number: '5',
            frame: const FrameChoice.inherit(titleBlock: false),
            locked: true,
            devices: [reference],
          ),
        ],
      );
      final preview = DeviceNumbering(separate).preview(start: 2);
      expect(_names(preview), {'other': '-K3'});
      final engine = ProjectEngine(separate)..execute([preview.command]);
      expect(engine.project.componentById(_relay)!.designation, '-K2');
      final main = book.copyWith(
        pages: [
          book.pages.first,
          contact.copyWith(
            devices: [
              contact.devices.first,
              reference.copyWith(isMainFunction: true),
            ],
          ),
          ...book.pages.skip(2),
        ],
      );
      expect(DeviceNumbering(main).preview().command.componentIds, ['other']);
    },
  );

  test(
    'swap via JSON keeps functions, wiring, mounting and BOM ownership through undo',
    () {
      final book = _swap();
      final engine = ProjectEngine(book);
      final preview = DeviceNumbering(book).preview();
      expect(_names(preview), {_relay: '-K1', 'other': '-K2'});
      expect(engine.project, same(book));
      expect(engine.canUndo, isFalse);
      final command = EcadCommand.fromJson(
        jsonDecode(jsonEncode(preview.command.toJson())),
      );
      engine.execute([command]);
      final result = engine.project;
      expect(engine.undoHistory, hasLength(1));
      expect(result.pages, book.pages);
      expect(result.mountingLayouts, book.mountingLayouts);
      expect(
        result.componentById(_relay)!.electrical,
        same(book.componentById(_relay)!.electrical),
      );
      expect(
        ConnectivityIndex.build(result).portNodes,
        ConnectivityIndex.build(book).portNodes,
      );
      final before = ProjectQueries(book), after = ProjectQueries(result);
      expect(after.terminals(_relay).items, before.terminals(_relay).items);
      expect(
        after.occurrences(_relay).items.map((o) => o.deviceId),
        unorderedEquals(['dev_coil', 'dev_contact', 'dev_reference']),
      );
      expect(
        after.components(designation: '-K2').items.single.componentId,
        'other',
      );
      final bom = buildBom(result);
      expect(
        bom.articles
            .singleWhere((a) => a.articleId == 'article_relay')
            .designations,
        ['-K1'],
      );
      expect(
        bom.components.singleWhere((r) => r.component.id == _relay).placementId,
        'placement_relay',
      );
      expect(
        EcadProject.fromJson(
          jsonDecode(jsonEncode(result.toJson())),
        ).sameContent(result),
        isTrue,
      );
      engine.execute([DeviceNumbering(result).preview().command]);
      expect(engine.project, same(result));
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(book), isTrue);
      expect(engine.canUndo, isFalse);
      expect(() => engine.execute([command]), _fails('stale_revision'));
      expect(engine.redo(), isTrue);
      expect(engine.project.sameContent(result), isTrue);
    },
  );

  test(
    'invalid selection, document, batch and stale preview fail atomically',
    () {
      final book = _swap();
      final engine = ProjectEngine(book);
      final numbering = DeviceNumbering(book);
      final command = numbering.preview().command;
      for (final ids in [
        [_relay, _relay],
        ['unknown'],
        ['material_run'],
      ]) {
        final invalid = EcadCommand.fromJson({
          ...command.toJson(),
          'assignments': [
            for (final id in ids)
              {'componentId': id, 'before': '-K2', 'after': 'K1'},
          ],
        });
        expect(
          () => engine.execute([invalid]),
          _fails('invalid_numbering_selection'),
        );
      }
      expect(
        () =>
            numbering.preview(componentIds: [_relay], sheetId: 'sheet_contact'),
        _fails('invalid_numbering_selection'),
      );
      expect(
        () => ProjectEngine(book.copyWith(id: 'elsewhere')).execute([command]),
        _fails('invalid_command'),
      );
      expect(
        () => engine.execute([command, const RenameProject('Extra')]),
        _fails('invalid_command'),
      );
      expect(engine.project, same(book));
      expect(engine.canUndo, isFalse);
      engine.execute([const RenameProject('Changed')]);
      expect(() => engine.execute([command]), _fails('stale_revision'));
      expect(engine.project.name, 'Changed');
    },
  );

  test(
    'independent edits can reserve a different number at the same revision',
    () {
      final seed = _book([_piece('coil', 'K8', 150, 150)]);
      final reserve = Component(
        id: 'spare',
        reference: ComponentReference(localDesignation: 'K7'),
      );
      final book = seed.copyWith(components: [...seed.components, reserve]);
      final a = ProjectEngine(book)..execute([const RenameProject('Saved')]);
      final b = ProjectEngine(book)..execute([
        UpdateComponent(
          reserve.copyWith(
            reference: ComponentReference(localDesignation: 'K1'),
          ),
        ),
      ]);
      final preview = DeviceNumbering(a.project).preview();
      expect(preview.changes['coil']!.full, '-K1');
      expect(DeviceNumbering(b.project).preview().changes['coil']!.full, '-K2');
      expect(a.project.revision, b.project.revision);
      final before = b.project;
      for (final _ in preview.prepareEdit()) {}
      for (final command in [
        preview.command,
        EcadCommand.fromJson(jsonDecode(jsonEncode(preview.command.toJson()))),
      ]) {
        expect(() => b.execute([command]), _fails('numbering_mismatch'));
        expect(b.project, same(before));
        expect(b.undoHistory, hasLength(1));
      }
      final different = ProjectEngine(
        before.copyWith(
          components: [
            before.components.first.copyWith(
              reference: ComponentReference(localDesignation: 'K6'),
            ),
            reserve,
          ],
        ),
      );
      expect(
        () => different.execute([preview.command]),
        _fails('numbering_mismatch'),
      );
      expect(different.canUndo, isFalse);
      a.execute([preview.command]);
      expect(a.project.components.first.designation, '-K1');
    },
  );

  test('bounds reject invalid steps and an overlong generated local code', () {
    final numbering = DeviceNumbering(_swap());
    for (final bad in [-1, 0, 1000001]) {
      expect(() => numbering.preview(start: bad), _fails('invalid_numbering'));
      expect(() => numbering.preview(step: bad), _fails('invalid_numbering'));
    }
    expect(_names(numbering.preview(start: 1000000, step: 1000000)), {
      _relay: '-K1000000',
      'other': '-K2000000',
    });
    final oversized = _book([_piece('long', "${'A' * 63}4", 100, 200)]);
    expect(
      () => DeviceNumbering(oversized).preview(start: 10),
      _fails('invalid_structure'),
    );
  });

  test('a selection larger than the command limit remains one edit', () {
    const count = ProjectLimits.maxCommands + 1;
    final book = _book([
      for (var i = 0; i < count; i++)
        _piece(
          'coil$i',
          'K${count + i + 1}',
          100 + (i % 40) * 100.0,
          100 + (i ~/ 40) * 150.0,
        ),
    ]);
    final project = book.copyWith(
      pages: [book.pages.first.copyWith(width: 4200, height: 4200)],
    );
    final preview = DeviceNumbering(project).preview();
    expect(preview.changes, hasLength(count));
    final engine = ProjectEngine(project)..execute([preview.command]);
    expect(engine.undoHistory, hasLength(1));
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(project), isTrue);
  });

  test('MCP pages the core preview and never changes the snapshot', () {
    final book = _swap();
    final original = jsonEncode(book.toJson());
    final tools = ProjectReadTools(book);
    const tool = 'preview_device_numbering';
    final first = tools.call(tool, {'limit': 1, 'baseRevision': 0});
    expect(first['nextOffset'], 1);
    expect((first['items'] as List).single, {
      'componentId': _relay,
      'deviceId': 'dev_coil',
      'sheetId': 'sheet_control',
      'address':
          frameAddress(book, book.pages.first, const Vec2(300, 250))!.label,
      'before': '-K2',
      'after': '-K1',
    });
    final last = tools.call(tool, {'offset': first['nextOffset']});
    expect((last['items'] as List).single['after'], '-K2');
    expect(last.containsKey('nextOffset'), isFalse);
    final subset = tools.call(tool, {
      'componentIds': ['other'],
      'sheetId': 'sheet_control',
      'start': 2,
      'step': 7,
    });
    expect((subset['items'] as List).single['after'], '-K9');
    expect(
      () => tools.call(tool, {'baseRevision': 1}),
      _fails('stale_revision'),
    );
    expect(
      () => tools.call(tool, {
        'componentIds': ['other', 'other'],
      }),
      _fails('invalid_schema'),
    );
    expect(
      () => tools.call(tool, {
        'sheetId': 'sheet_contact',
        'componentIds': [_relay],
      }),
      _fails('invalid_numbering_selection'),
    );
    expect(jsonEncode(book.toJson()), original);
  });
}
