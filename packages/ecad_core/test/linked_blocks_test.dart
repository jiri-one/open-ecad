// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

Matcher fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));
EcadProject _source() {
  final pair = [
    for (var i = 1; i <= 2; i++)
      createBuiltinComponent(
        componentId: 'c$i',
        deviceId: 'd$i',
        kind: DeviceKind.coil,
        designation: '-K$i',
        description: r'Drive ${V}',
        position: Vec2(100, 100.0 * i),
      ),
  ];
  return EcadProject(
    id: 'p',
    name: 'P',
    components: [for (final v in pair) v.component],
    pages: [
      Sheet(
        id: 's',
        name: 'S',
        number: '1',
        devices: [for (final v in pair) v.device],
      ),
      Sheet(id: 't', name: 'T', number: '2'),
    ],
  );
}

final base = _source();
BlockDefinition _definition() => BlockDefinition.capture(
  base,
  base.pages.first,
  {'d1', 'd2'},
  name: 'Motor',
  templates: {
    for (final id in ['c1', 'c2']) id: BlockTextTemplate(['Drive ', ''], ['V']),
  },
  variant: 'A',
  parameters: [
    const BlockParameter('V', BlockValue.number, initial: '24', required: true),
  ],
);
BlockDefinition _change(BlockDefinition d, BlockTextTemplate description) {
  final fields = {...d.templates, 'c1': description};
  return d.revise(
    source: BlockDefinition.withText(d.source, fields),
    templates: {
      for (final e in fields.entries)
        if (e.value.parameters.isNotEmpty) e.key: e.value,
    },
  );
}

BlockTextConflict _conflict(EcadProject project, SaveBlock operation) {
  try {
    expandBlock(project, operation);
  } on BlockTextConflict catch (error) {
    return error;
  }
  fail('Expected a separate review of the edited text');
}

ProjectEngine _setup(BlockDefinition d) {
  final e = ProjectEngine(base);
  e.edit([DefineBlock(d)], expectedRevision: 0);
  e.execute([
    InsertBlock(
      's',
      d.revisionId,
      const SymbolTransform(
        origin: Vec2(400, 200),
        rotation: 90,
        mirrored: true,
      ),
      values: {'V': '12'},
    ),
  ], expectedRevision: 1);
  e.execute([
    InsertBlock(
      't',
      d.revisionId,
      const SymbolTransform(origin: Vec2(400, 200)),
    ),
  ], expectedRevision: 2);
  return e;
}

extension _EditorFixture on ProjectEngine {
  void edit(List<EcadCommand> commands, {int? expectedRevision}) => execute(
    commands,
    expectedRevision: expectedRevision ?? project.revision,
    confirmBlockText: (effect) => effect.confirm(),
  );
}

void main() {
  test('no command or assistant action accepts a serialized approval', () {
    final source = File('lib/src/commands.dart').readAsStringSync();
    final types =
        RegExp(
          r"case '([a-zA-Z]+)':",
        ).allMatches(source).map((m) => m[1]!).toSet();
    expect(
      types,
      containsAll(['defineBlock', 'updateComponent', 'linkBlock', 'saveBlock']),
    );
    for (final key in [
      'literalText',
      'decisions',
      'confirmBlockText',
      'approval',
      'preserveText',
    ]) {
      final approval = {
        key: {'instanceId': 'one', 'memberId': 'c1', 'revision': 1},
      };
      for (final type in types) {
        expect(
          () => EcadCommand.fromJson({'type': type, ...approval}),
          fails('invalid_schema'),
          reason: '$type / $key',
        );
      }
      for (final op in AssistantActions.schemas.keys) {
        expect(
          () => AssistantActions.decode({'op': op, ...approval}),
          fails('invalid_schema'),
          reason: '$op / $key',
        );
      }
    }
  });

  test('the editor and MCP both stop on an exponent or a new prefix', () {
    const template = r'Pump ${V} V';
    final d = _change(_definition(), BlockTextTemplate(['Pump ', ' V'], ['V']));
    for (final edited in [
      'Pump 12e-3 V',
      'Main cooling Pump 12 V',
      'Pump 12E+5 V',
    ]) {
      final e = _setup(d);
      final a = e.project.pages.first.blocks.single;
      final id = a.ids['c1']!;
      e.edit([
        UpdateComponent(
          e.project.componentById(id)!.copyWith(description: edited),
        ),
      ]);
      final before = e.project;
      expect(
        () => e.execute([SaveBlock('s', a.id)]),
        fails('block_text_conflict'),
      );
      final tools = ProjectReadTools(before);
      try {
        tools.call('preview_actions', {
          'sheetId': 's',
          'baseRevision': before.revision,
          'actions': [
            {'op': 'save_block', 'instanceId': a.id},
          ],
        });
        fail('Preview accepted a local edit');
      } on BlockTextConflict catch (error) {
        final response = tools.failure('preview_actions', error);
        expect(response['valid'], isFalse);
        expect(response['code'], 'block_text_conflict');
        expect(response['confirmation'], {
          'kind': 'block_text',
          'instanceId': a.id,
          'memberId': id,
          'template': template,
          'rendered': 'Pump 12 V',
          'edited': edited,
          'default': 'preserve',
          'choices': ['preserve', 'literal'],
        });
        final limited = ProjectReadTools(
          before,
          maxPageBytes: 380,
        ).failure('preview_actions', error);
        expect(limited.containsKey('confirmation'), isFalse);
        final compact = ProjectReadTools(before, maxPageBytes: 1024).failure(
          'preview_actions',
          _conflict(
            before.copyWith(
              components: [
                for (final c in before.components)
                  if (c.id == id) c.copyWith(description: 'X' * 8192) else c,
              ],
            ),
            SaveBlock('s', a.id),
          ),
        );
        expect(compact['confirmation'], {
          'kind': 'block_text',
          'instanceId': a.id,
          'memberId': id,
        });
        expect(utf8.encode(jsonEncode(limited)).length, lessThanOrEqualTo(380));
      }
      expect(e.project, same(before));
      e.execute([
        SaveBlock(
          's',
          a.id,
        ).confirm(_conflict(e.project, SaveBlock('s', a.id)).keep()),
      ]);
      expect(
        e.project.latestBlocks[d.variantId]!.source.data
            .componentById(id)!
            .description,
        template,
      );
      expect(e.project.componentById(id)!.description, edited);
      expect(e.project.pages.first.blocks.single.values['V'], '12');
      e.undo();
      expect(e.project.sameContent(before), isTrue);
    }
  });

  test(
    'template editing keeps whole tokens in order, even for equal and empty values',
    () {
      final t = BlockTextTemplate(['', ' / ', ' · ', ''], ['V', 'EMPTY', 'V']);
      expect(t.original, r'${V} / ${EMPTY} · ${V}');
      expect(
        t.render({'V': r'${EMPTY}', 'EMPTY': ''}, 'en', {}),
        r'${EMPTY} /  · ${EMPTY}',
      );
      final d = _definition(), e = _setup(d);
      final a = e.project.pages.first.blocks.single;
      final id = a.ids['c1']!;
      e.edit([
        UpdateComponent(
          e.project.componentById(id)!.copyWith(description: r'${V}'),
        ),
      ]);
      final save = SaveBlock('s', a.id);
      final conflict = _conflict(e.project, save);
      expect(() => conflict.keep(['all gone']), fails('block_template_tokens'));
      final reviewed = save.confirm(conflict.fixed());
      expect(reviewed.toJson, fails('invalid_block'));
      for (final key in [
        'literalText',
        'templates',
        'preserveText',
        'decisions',
      ]) {
        expect(
          () => EcadCommand.fromJson({
            ...save.toJson(),
            key: [id],
          }),
          fails('invalid_schema'),
        );
      }
      expect(
        () => SaveBlock('t', a.id).confirm(conflict.fixed()),
        fails('stale_block'),
      );
      expect(
        () => SaveBlock('s', 'other').confirm(conflict.fixed()),
        fails('stale_block'),
      );
      expect(
        () => expandBlock(e.project.copyWith(), reviewed),
        fails('stale_block'),
      );
      expect(
        () => expandBlock(e.project.copyWith(revision: 100), reviewed),
        fails('stale_block'),
      );
      e.execute([reviewed]);
      final revision = e.project.latestBlocks[d.variantId]!;
      expect(revision.templates.containsKey('c1'), isFalse);
      expect(
        revision.render({'V': '48'}, 'en').data.componentById(id)!.description,
        r'${V}',
      );
    },
  );

  test('a number moved into a note requires explicit binding confirmation', () {
    const template = r'Pump ${V} V';
    const note = 'Pump 36 V, previously 12 V.';
    final d = _change(_definition(), BlockTextTemplate(['Pump ', ' V'], ['V']));
    final e = _setup(d);
    final a = e.project.pages.first.blocks.single,
        b = e.project.pages.last.blocks.single;
    final id = a.ids['c1']!;
    e.execute([
      UpdateBlock([b.id], values: {'V': '48'}),
    ]);
    e.edit([
      UpdateComponent(e.project.componentById(id)!.copyWith(description: note)),
    ]);
    final before = e.project;
    expect(
      () => e.execute([SaveBlock('s', a.id)]),
      throwsA(
        isA<BlockTextConflict>().having(
          (v) => v.template,
          'template',
          template,
        ),
      ),
    );
    for (final text in [
      note,
      'Pump 36 V, previously 12 V',
      'Revised 36 V, previously 12 V',
    ]) {
      expect(
        () => expandBlock(
          before.copyWith(
            components: [
              for (final c in before.components)
                if (c.id == id) c.copyWith(description: text) else c,
            ],
          ),
          SaveBlock('s', a.id),
        ),
        fails('block_text_conflict'),
      );
    }
    expect(e.project, same(before));
    for (final choice in ['preserveText', 'literalText', 'templates']) {
      expect(
        () => ProjectReadTools(before).call('preview_actions', {
          'baseRevision': before.revision,
          'sheetId': 's',
          'actions': [
            {
              'op': 'save_block',
              'instanceId': a.id,
              choice: choice == 'templates' ? {id: template} : [id],
            },
          ],
        }),
        fails('invalid_schema'),
      );
      expect(e.project, same(before));
    }
    final keep = SaveBlock(
      's',
      a.id,
    ).confirm(_conflict(e.project, SaveBlock('s', a.id)).keep());
    e.execute([keep]);
    expect(
      e.project.latestBlocks[d.variantId]!.source.data
          .componentById(id)!
          .description,
      template,
    );
    expect(e.project.componentById(id)!.description, note);
    e.execute([
      UpdateBlock([b.id]),
    ]);
    expect(e.project.componentById(b.ids['c1']!)!.description, 'Pump 48 V');
    e.undoSteps(2);
    expect(e.project.sameContent(before), isTrue);
    e.execute([
      SaveBlock(
        's',
        a.id,
      ).confirm(_conflict(e.project, SaveBlock('s', a.id)).fixed()),
    ]);
    expect(
      e.project.latestBlocks[d.variantId]!.source.data
          .componentById(id)!
          .description,
      note,
    );
  });

  test('local edits enforce hidden pins and reserve linked identities', () {
    final original = _definition();
    final d = original.revise(pins: {});
    final e = _setup(d);
    final b = e.project.pages.last.blocks.single;
    final outside = createBuiltinComponent(
      componentId: 'external',
      deviceId: 'feed',
      kind: DeviceKind.coil,
      designation: '-K99',
      position: const Vec2(200, 100),
    );
    e.execute([
      AddComponent(outside.component),
      AddDevice('t', outside.device),
    ]);
    final before = e.project;
    expect(
      () => e.execute([
        AddWire(
          't',
          Wire(
            id: 'wire',
            from: const TerminalRef(deviceId: 'feed', portId: 'a2'),
            to: b.interface(original)['P1']!,
          ),
        ),
      ]),
      fails('block_pin'),
    );
    expect(
      () => e.execute([
        AddDevice(
          't',
          outside.device.copyWith(
            id: b.id,
            position: const Vec2(700, 300),
            isMainFunction: false,
          ),
        ),
      ]),
      fails('duplicate_id'),
    );
    expect(e.project, same(before));
    e.execute([
      DeleteDevices('t', {b.ids['d1']!}),
    ]);
    expect(
      () => e.execute([
        AddDevice(
          's',
          outside.device.copyWith(id: b.ids['d1']!, isMainFunction: false),
        ),
      ]),
      fails('invalid_block'),
    );
  });

  test(
    'portable revisions, free designations, immutable pins, typed values and automatic edges',
    () {
      final d = _definition();
      final saved = BlockDefinition.decode(d.encode());
      expect(saved.encode(), d.encode());
      final e = _setup(saved);
      final s = e.project.pages.first, t = e.project.pages.last;
      final a = s.blocks.single, b = t.blocks.single;
      expect(a.ids.values.toSet().intersection(b.ids.values.toSet()), isEmpty);
      expect(e.project.components.map((c) => c.designation).toSet().length, 6);
      expect(e.project.componentById(a.ids['c1']!)!.description, 'Drive 12');
      expect(e.project.componentById(b.ids['c1']!)!.description, 'Drive 24');
      expect(d.pins.length, 2);
      expect(AutoConnect.wires(s), hasLength(2));
      expect(AutoConnect.wires(t), hasLength(1));
      final copy = EcadProject.fromJson(jsonDecode(jsonEncode(e.project)));
      expect(copy.sameContent(e.project), isTrue);
      expect(
        () => e.execute([
          UpdateBlock([a.id], values: {'V': 'wrong'}),
        ]),
        fails('block_decimal'),
      );
      expect(
        () => e.execute([DefineBlock(d.revise())]),
        fails('block_name_conflict'),
      );
      expect(
        () => e.execute([
          UpdateBlock([a.id]),
        ], expectedRevision: 0),
        fails('stale_revision'),
      );
      expect(e.project.revision, 3);
    },
  );
  test(
    'refresh merges independent fields and preserves local tags and orientation across sheets',
    () {
      final d = _definition(), e = _setup(d);
      final ids = [for (final page in e.project.pages) page.blocks.single.id];
      final a = e.project.pages.first.blocks.single;
      final local = e.project.componentById(a.ids['c1']!)!;
      final position = e.project.pages.first.deviceById(a.ids['d1']!)!.position;
      e.edit([
        UpdateComponent(
          local.copyWith(reference: null, designation: '-K98', location: 'A'),
        ),
      ]);
      final changed = _change(d, BlockTextTemplate(['Motor ', ''], ['V']));
      e.edit([DefineBlock(changed, basedOn: d.revisionId)]);
      final before = e.project;
      expect(() => e.execute([SaveBlock('s', a.id)]), fails('stale_block'));
      e.execute([UpdateBlock(ids)], expectedRevision: before.revision);
      final refreshed = e.project;
      final c = refreshed.componentById(local.id)!;
      expect(
        [c.description, c.designation, c.location],
        ['Motor 12', '-K98', 'A'],
      );
      final device = refreshed.pages.first.deviceById(a.ids['d1']!)!;
      expect(
        [device.position, device.rotation, device.mirrored],
        [position, 90, true],
      );
      for (final page in refreshed.pages) {
        expect(page.blocks.single.revisionId, changed.revisionId);
      }
      e.undo();
      expect(before.sameContent(e.project), isTrue);
      e.redo();
      expect(refreshed.sameContent(e.project), isTrue);
    },
  );
  test(
    'save back reuses keys, keeps placeholders and refuses a three-way conflict',
    () {
      final d = _definition(), e = _setup(d);
      final a = e.project.pages.first.blocks.single,
          b = e.project.pages.last.blocks.single;
      Component member(BlockInstance i) =>
          e.project.componentById(i.ids['c2']!)!;
      e.edit([
        UpdateComponent(member(a).copyWith(description: 'Changed')),
        UpdateComponent(member(b).copyWith(description: 'Other')),
      ]);
      expect(
        () => e.execute([SaveBlock('s', a.id)]),
        fails('block_text_conflict'),
      );
      e.execute([
        SaveBlock(
          's',
          a.id,
        ).confirm(_conflict(e.project, SaveBlock('s', a.id)).fixed()),
      ]);
      final revision = e.project.latestBlocks[d.variantId]!;
      expect(revision.source.data.components.first.description, r'Drive ${V}');
      expect(revision.key(member(a).id), 'c2');
      final before = e.project;
      expect(
        () => e.execute([
          UpdateBlock([b.id]),
        ]),
        fails('block_conflict'),
      );
      expect(e.project, same(before));
      e.execute([DetachBlock('t', b.id)]);
      expect(member(b).description, 'Other');
      expect(e.project.pages.last.blocks, isEmpty);
    },
  );
  test(
    'occupied interface waits for an explicit remap, detaching leaves all physical objects',
    () {
      final d = _definition(), e = _setup(d);
      final b = e.project.pages.last.blocks.single;
      final pin = b.interface(d)['P1']!;
      final outside = createBuiltinComponent(
        componentId: 'outside',
        deviceId: 'feed',
        kind: DeviceKind.coil,
        designation: '-K99',
        position: const Vec2(200, 100),
      );
      e.execute([
        AddComponent(outside.component),
        AddDevice('t', outside.device),
        AddWire(
          't',
          Wire(
            id: 'external',
            from: const TerminalRef(deviceId: 'feed', portId: 'a2'),
            to: pin,
          ),
        ),
      ]);
      final next = d.revise(pins: {'line': d.pins['P2']!, 'P2': d.pins['P1']!});
      e.edit([DefineBlock(next, basedOn: d.revisionId)]);
      expect(
        () => e.execute([
          UpdateBlock([b.id]),
        ]),
        fails('block_pin'),
      );
      e.execute([
        UpdateBlock([b.id], ports: {'P1': 'line'}),
      ]);
      final before = e.project;
      expect(
        () => e.execute([DeleteBlock(d.variantId)]),
        fails('block_in_use'),
      );
      e.execute([DeleteBlock(d.variantId, detach: true)]);
      expect(e.project.blockDefinitions, isEmpty);
      expect(e.project.pages.expand((p) => p.blocks), isEmpty);
      expect(e.project.pages.last.wires.single.to, b.interface(d)['P2']);
      expect(e.project.pages.last.wires.single.id, 'external');
      expect(e.project.components, before.components);
      e.undo();
      expect(e.project.sameContent(before), isTrue);
    },
  );
  test('locked sheet rolls back cross-sheet update and deletion', () {
    final d = _definition(), e = _setup(d);
    e.edit([
      DefineBlock(
        _change(d, BlockTextTemplate(['revision'], [])),
        basedOn: d.revisionId,
      ),
      const SetSheetLocked('t', true),
    ]);
    final before = e.project;
    expect(
      () =>
          e.execute([UpdateBlock(before.pages.map((p) => p.blocks.single.id))]),
      fails('locked_sheet'),
    );
    expect(
      () => e.execute([DeleteBlock(d.variantId, detach: true)]),
      fails('locked_sheet'),
    );
    expect(e.project, same(before));
  });

  test(
    'portable article defaults, terminal binding and explicit local choices',
    () {
      final source = base.copyWith(
        components: [
          base.components.first.copyWith(note: 'private memo'),
          base.components.last,
        ],
        articles: const [
          Article(
            id: 'part',
            name: 'Imported coil',
            unit: QuantityUnit.piece,
            note: 'private price',
          ),
        ],
      );
      final pin = source.components.first.electrical!.terminals.first.id;
      final exported = BlockDefinition.capture(
        source,
        source.pages.first,
        {'d1'},
        name: 'Coil',
        variant: 'DC',
        parameters: [
          const BlockParameter('V', BlockValue.number, initial: '24'),
          const BlockParameter(
            'PART',
            BlockValue.article,
            initial: 'part',
            target: 'c1',
            required: true,
          ),
          BlockParameter(
            'SIGNAL',
            BlockValue.terminalSignal,
            target: pin,
            required: true,
          ),
        ],
      );
      expect(exported.encode(), isNot(contains('private')));
      final d = BlockDefinition.decode(exported.encode());
      final e = ProjectEngine(
        base.copyWith(
          articles: const [
            Article(id: 'part', name: 'Local fuse', unit: QuantityUnit.piece),
          ],
        ),
      )..edit([DefineBlock(d)]);
      final before = e.project;
      const pose = SymbolTransform(origin: Vec2(440, 240));
      expect(
        () => e.execute([InsertBlock('t', d.revisionId, pose)]),
        fails('block_parameter'),
      );
      final prepared = prepareLinkedBlock(
        e.project,
        e.project.pages.last,
        d,
        values: {'SIGNAL': 'L1'},
        pose: pose,
      );
      expect(e.project, same(before));
      expect(
        buildBom(prepared.preview).articles.map((r) => r.article?.name),
        contains('Imported coil'),
      );
      e.execute(prepared.commands(), expectedRevision: before.revision);
      final b = e.project.pages.last.blocks.single;
      Component current() => e.project.componentById(b.ids['c1']!)!;
      expect(current().articleId, isNot('part'));
      expect(b.values['PART'], current().articleId);
      expect(current().electrical!.terminals.first.signal, 'L1');
      final electrical = current().electrical!;
      e.execute([
        UpdateComponent(
          current().copyWith(
            electrical: electrical.copyWith(
              terminals: [
                electrical.terminals.first,
                electrical.terminals.last.copyWith(signal: 'PE'),
              ],
            ),
          ),
        ),
      ]);
      expect(e.project.articleById('part')!.name, 'Local fuse');
      e.execute([
        UpdateBlock([b.id], values: {'PART': 'part', 'SIGNAL': 'L2'}),
      ]);
      expect(current().articleId, 'part');
      expect(current().electrical!.terminals.first.signal, 'L2');
      expect(current().electrical!.terminals.last.signal, 'PE');
      e.execute([SaveBlock('t', b.id)]);
      final saved = e.project.latestBlocks[d.variantId]!;
      expect(saved.source.data.components.single.articleId, isNull);
      expect(saved.source.data.articles.single.name, 'Imported coil');
      expect(
        saved.source.data.components.single.electrical!.terminals.first.signal,
        '',
      );
      expect(current().articleId, 'part');
      expect(
        () => e.execute([
          UpdateBlock([b.id], values: {'PART': 'unknown'}),
        ]),
        fails('block_parameter'),
      );
    },
  );

  test(
    'explicitly clearing an optional article differs from restoring its default in the BOM',
    () {
      final source = base.copyWith(
        articles: const [
          Article(
            id: 'catalog-article',
            name: 'Pilot',
            unit: QuantityUnit.piece,
          ),
        ],
        components: [
          base.components.first.copyWith(articleId: 'catalog-article'),
          base.components.last,
        ],
      );
      final d = BlockDefinition.capture(
        source,
        source.pages.first,
        {'d1'},
        name: 'Pilot',
        variant: 'A',
        parameters: const [
          BlockParameter('V', BlockValue.number, initial: '24'),
          BlockParameter(
            'PART',
            BlockValue.article,
            initial: 'catalog-article',
            target: 'c1',
          ),
        ],
      );
      final e = ProjectEngine(base.copyWith(blockDefinitions: [d]));
      final prepared = prepareLinkedBlock(
        e.project,
        e.project.pages.last,
        d,
        values: {'PART': ''},
      );
      expect(prepared.preview.components.single.articleId, isNull);
      expect(prepared.dependencies.whereType<AddArticles>(), isEmpty);
      e.execute(prepared.commands(), expectedRevision: 0);
      final b = e.project.pages.last.blocks.single;
      expect(b.values['PART'], '');
      final reset = UpdateBlock([b.id], defaults: {'PART'});
      e.execute([
        EcadCommand.fromJson(reset.toJson()),
      ], expectedRevision: e.project.revision);
      final assigned = e.project;
      expect(
        assigned
            .articleById(assigned.componentById(b.ids['c1']!)!.articleId!)!
            .name,
        'Pilot',
      );
      e.execute([
        UpdateBlock([b.id], values: {'PART': ''}),
      ], expectedRevision: e.project.revision);
      expect(e.project.componentById(b.ids['c1']!)!.articleId, isNull);
      expect(e.project.pages.last.blocks.single.values['PART'], '');
      expect(
        bomChanges(
          assigned,
          e.project,
        ).singleWhere((c) => c.row.article?.name == 'Pilot').after,
        '0',
      );
      e.undo();
      expect(e.project.sameContent(assigned), isTrue);
      final required = d.revise(
        parameters: [
          d.parameters.first,
          const BlockParameter(
            'PART',
            BlockValue.article,
            initial: 'catalog-article',
            target: 'c1',
            required: true,
          ),
        ],
      );
      expect(
        () => prepareLinkedBlock(
          e.project,
          e.project.pages.last,
          required,
          values: {'PART': ''},
        ),
        fails('block_parameter'),
      );
    },
  );

  test(
    'saving a larger variant and then removing a member keeps the other identities',
    () {
      final d = _definition(), e = _setup(d);
      final a = e.project.pages.first.blocks.single,
          b = e.project.pages.last.blocks.single;
      final extra = createBuiltinComponent(
        componentId: 'third',
        deviceId: 'thirdDevice',
        kind: DeviceKind.coil,
        designation: '-K33',
        position: const Vec2(550, 340),
      );
      e.execute([
        AddComponent(extra.component),
        AddDevice('s', extra.device),
        UpdateComponent(
          e.project.componentById(a.ids['c2']!)!.copyWith(location: 'L2'),
        ),
      ]);
      e.execute([
        SaveBlock('s', a.id, members: {extra.device.id}),
      ]);
      final saved = e.project;
      e.execute([
        UpdateBlock([b.id]),
      ]);
      final t = e.project.pages.last;
      final updated = t.blocks.single;
      for (final entry in b.ids.entries) {
        expect(updated.ids[entry.key], entry.value);
      }
      expect(t.devices, hasLength(3));
      expect(updated.ids['third'], isNot(extra.component.id));
      expect(e.project.componentById(b.ids['c2']!)!.location, 'L2');
      expect(e.project.componentById(b.ids['c2']!)!.description, 'Drive 24');
      expect(
        e.project.componentById(updated.ids['third']!)!.designation,
        isNot('-K33'),
      );
      e.undo();
      expect(saved.sameContent(e.project), isTrue);
      e.redo();
      e.execute([
        DeleteDevices('s', {'thirdDevice'}),
      ]);
      e.execute([SaveBlock('s', a.id)]);
      e.execute([
        UpdateBlock([b.id]),
      ]);
      expect(e.project.pages.last.devices, hasLength(2));
      expect(e.project.componentById(updated.ids['third']!), isNull);
      expect(e.project.pages.last.blocks.single.ids, b.ids);
    },
  );

  test(
    'a structural update stages new tags and both instances on the same sheet',
    () {
      final d = _definition();
      final engine = _setup(d);
      engine.execute([
        InsertBlock(
          't',
          d.revisionId,
          const SymbolTransform(origin: Vec2(700, 300)),
        ),
      ]);
      final extra = createBuiltinComponent(
        componentId: 'third',
        deviceId: 'thirdDevice',
        kind: DeviceKind.coil,
        designation: '-K33',
        position: const Vec2(200, 100),
      );
      final next = d.revise(
        source: SchematicSelection(
          d.source.data.copyWith(
            components: [...d.source.data.components, extra.component],
            pages: [
              d.source.sheet.copyWith(
                devices: [...d.source.sheet.devices, extra.device],
              ),
            ],
          ),
          d.source.anchor,
        ),
      );
      engine.edit([DefineBlock(next, basedOn: d.revisionId)]);
      final before = engine.project;
      engine.execute([
        UpdateBlock(before.pages.last.blocks.map((b) => b.id)),
      ], expectedRevision: before.revision);
      final sheet = engine.project.pages.last;
      expect(sheet.devices, hasLength(6));
      expect(
        sheet.blocks.map((b) => b.revisionId),
        everyElement(next.revisionId),
      );
      expect(
        sheet.blocks
            .map(
              (b) => engine.project.componentById(b.ids['third']!)!.designation,
            )
            .toSet(),
        hasLength(2),
      );
      expect(engine.project.pages.first.blocks.single.revisionId, d.revisionId);
      engine.undo();
      expect(engine.project.sameContent(before), isTrue);
    },
  );

  test(
    'different variants stay independent and the assistant only previews changes',
    () {
      final d = _definition(), e = _setup(d);
      final second = d.revise(variantId: 'alt', variant: 'B');
      e.edit([DefineBlock(second)]);
      final before = e.project;
      final read = ProjectReadTools(before);
      expect(read.call('list_blocks')['items'], hasLength(2));
      expect(
        read.call('list_block_instances', {'sheetId': 't'})['items'],
        hasLength(1),
      );
      final b = before.pages.last.blocks.single;
      for (final action in [
        {
          'op': 'insert_block',
          'revisionId': second.revisionId,
          'x': 700,
          'y': 400,
        },
        {
          'op': 'update_block',
          'instanceId': b.id,
          'values': {'V': '72'},
        },
        {'op': 'save_block', 'instanceId': b.id},
        {'op': 'detach_block', 'instanceId': b.id},
      ]) {
        final result = read.call('preview_actions', {
          'baseRevision': before.revision,
          'sheetId': 't',
          'actions': [action],
        });
        expect(result['valid'], isTrue);
        expect(result['affected'], isNotEmpty);
        if (action['op'] == 'insert_block')
          expect(result['bomChanges'], isNotEmpty);
        expect(e.project, same(before));
      }
      e.execute([DeleteBlock(second.variantId)]);
      expect(e.project.latestBlocks.values.single, d);
      expect(e.project.pages.last.blocks.single, b);
    },
  );

  test(
    'malformed packages, unknown tokens and duplicate stable keys cannot be installed',
    () {
      final d = _definition();
      expect(() => d.revise(keys: {'c1': 'd2'}), fails('invalid_block'));
      expect(
        () => d.revise(
          pins: {'X': d.pins.values.first, 'Y': d.pins.values.first},
        ),
        fails('invalid_block'),
      );
      expect(
        () => _change(d, BlockTextTemplate(['', ''], ['UNDECLARED'])),
        fails('block_parameter'),
      );
      expect(
        () => d.revise(
          parameters: [
            ...d.parameters,
            const BlockParameter('PART', BlockValue.article, target: 'd1'),
          ],
        ),
        fails('block_parameter'),
      );
      expect(
        () => d.revise(
          parameters: [
            ...d.parameters,
            const BlockParameter('V', BlockValue.boolean),
          ],
        ),
        fails('block_parameter'),
      );
      final bad = d.toJson();
      (bad['content'] as Map)['blockDefinitions'] = [d.toJson()];
      expect(() => BlockDefinition.fromJson(bad), fails('invalid_block'));
      expect(
        () => BlockDefinition.decode(
          jsonEncode({'format': 'other', 'version': 1}),
        ),
        throwsA(isA<EcadException>()),
      );
    },
  );

  test(
    'a block keeps its drawing on import even when a local symbol uses its key',
    () {
      final s = CustomSymbol(
        key: 'local',
        name: 'Coil',
        revision: 1,
        drawing: definitionFor(DeviceKind.coil),
      );
      final origin = ProjectEngine(base)
        ..execute(symbolUpdate(base, s, copyFrom: DeviceKind.coil));
      final d = BlockDefinition.capture(
        origin.project,
        origin.project.pages.first,
        {'d1', 'd2'},
        name: 'C',
        variant: 'A',
        parameters: _definition().parameters,
      );
      final target = ProjectEngine(base)
        ..execute([InstallSymbol(s.copyWith(scale: 2))]);
      final saved = BlockDefinition.decode(d.encode());
      for (final command in [
        DefineBlock(saved),
        InsertBlock(
          't',
          saved.revisionId,
          const SymbolTransform(origin: Vec2(300, 220)),
        ),
      ]) {
        target.execute([
          EcadCommand.fromJson(jsonDecode(jsonEncode(command))),
        ], expectedRevision: target.project.revision);
      }
      expect(target.project.customSymbol('local')!.scale, 2);
      expect(
        target.project.pages.last.devices.every((v) => v.snapshot!.same(s)),
        isTrue,
      );
      final restored = EcadProject.fromJson(
        jsonDecode(jsonEncode(target.project)),
      );
      expect(restored.sameContent(target.project), isTrue);
      final b = restored.pages.last.blocks.single;
      final wrong = BlockInstance(
        id: b.id,
        revisionId: b.revisionId,
        transform: b.transform,
        ids: {...b.ids, 'c1': b.ids['d1']!, 'd1': b.ids['c1']!},
        values: b.values,
      );
      expect(
        () => ProjectEngine(
          restored.copyWith(
            pages: [
              restored.pages.first,
              restored.pages.last.copyWith(blocks: [wrong]),
            ],
          ),
        ),
        fails('invalid_block'),
      );
    },
  );

  test('moving a member in the source updates only its relative location', () {
    final d = _definition(), e = _setup(d);
    final src = e.project.pages.first, t = e.project.pages.last;
    final a = src.blocks.single, b = t.blocks.single;
    final moved = src.deviceById(a.ids['d2']!)!;
    final old = t.deviceById(b.ids['d2']!)!;
    final delta = a.transform.vector(const Vec2(0, 40));
    e.execute([
      UpdateDevice('s', moved.copyWith(position: moved.position + delta)),
    ]);
    e.execute([SaveBlock('s', a.id)]);
    e.execute([
      UpdateBlock([b.id]),
    ]);
    final refreshed = e.project.pages.last.deviceById(old.id)!;
    expect(refreshed.position, old.position + const Vec2(0, 40));
    expect(refreshed.rotation, old.rotation);
    expect(AutoConnect.automaticWires(e.project.pages.last), hasLength(1));
  });

  test(
    'a re-export strips imported private data but retains default article dependencies and full project content',
    () {
      final src = _definition();
      final data = src.source.data;
      final original = src.revise(
        source: SchematicSelection(
          data.copyWith(
            components: [
              data.components.first.copyWith(note: 'private memo'),
              data.components.last,
            ],
            articles: [
              Article(
                id: 'unit',
                name: 'Unit',
                unit: QuantityUnit.piece,
                note: 'private note',
                unitPrice: ArticlePrice(amount: '123.45', currency: 'EUR'),
                sourceUrl: 'https://example.org/private',
                attachments: ArticleAttachments([
                  SheetDocument('private.txt', utf8.encode('private data')),
                ]),
                composition: ArticleComposition(
                  parts: const [
                    ArticlePart(
                      articleId: 'part',
                      role: ArticlePartRole.requiredAccessory,
                    ),
                  ],
                ),
              ),
              const Article(
                id: 'part',
                name: 'Part',
                unit: QuantityUnit.piece,
                note: 'private part',
              ),
            ],
          ),
          src.source.anchor,
        ),
        parameters: [
          ...src.parameters,
          const BlockParameter(
            'PART',
            BlockValue.article,
            initial: 'unit',
            target: 'c1',
          ),
        ],
      );
      final raw = jsonEncode({
        'format': 'open-ecad-block',
        'version': 1,
        'definition': original.toJson(),
      });
      final imported = BlockDefinition.decode(raw);
      final engine = ProjectEngine(base)..edit([DefineBlock(imported)]);
      final stored = engine.project.blockDefinitions.single;
      expect(stored.same(original), isTrue);
      expect(jsonEncode(engine.project), contains('private memo'));
      final portable = BlockDefinition.decode(stored.encode());
      expect(portable.same(stored), isFalse);
      expect(portable.source.data.components.first.note, isEmpty);
      expect(portable.source.data.articles.map((a) => a.id), ['unit', 'part']);
      for (final a in portable.source.data.articles) {
        expect(a.note, isEmpty);
        expect(a.unitPrice, isNull);
        expect(a.sourceUrl, isNull);
        expect(a.attachments.files, isEmpty);
      }
      expect(stored.encode(), isNot(contains('private')));
      expect(
        portable.source.data.articles.first.composition.parts.single.articleId,
        'part',
      );
      expect(stored.source.data.articles.first.attachments.files, isNotEmpty);
    },
  );

  test(
    'explicit template edits preserve bindings in labels and descriptions across revisions',
    () {
      final src = _definition();
      final data = src.source.data;
      final text = DrawingElement(
        id: 'label',
        kind: DrawingKind.text,
        position: const Vec2(200, 100),
        width: 150,
        height: 30,
        fontSize: 12,
        text: r'Voltage ${V} V',
      );
      final d = src.revise(
        templates: {
          ...src.templates,
          'label': BlockTextTemplate(['Voltage ', ' V'], ['V']),
        },
        source: SchematicSelection(
          data.copyWith(
            pages: [
              src.source.sheet.copyWith(graphics: [text]),
            ],
          ),
          src.source.anchor,
        ),
      );
      final e = _setup(d);
      final a = e.project.pages.last.blocks.single,
          b = e.project.pages.first.blocks.single;
      final g = e.project.pages.last.graphicById(a.ids['label']!)!;
      e.edit([
        UpdateComponent(
          e.project
              .componentById(a.ids['c1']!)!
              .copyWith(description: 'Main cooling Drive 24 V'),
        ),
        UpdateGraphic('t', g.copyWith(text: 'Main cooling Voltage 24 V')),
      ]);
      final before = e.project;
      expect(
        () => e.execute([SaveBlock('t', a.id)]),
        fails('block_text_conflict'),
      );
      final op = SaveBlock('t', a.id);
      final first = _conflict(before, op);
      expect(first.id, g.id);
      final partial = op.confirm(first.keep(['Main cooling Voltage ', ' V']));
      expect(() => e.execute([partial]), fails('block_text_conflict'));
      expect(e.project, same(before));
      final second = _conflict(before, partial);
      expect(second.id, a.ids['c1']);
      e.execute([
        partial.confirm(second.keep(['Main cooling Drive ', ' V'])),
      ]);
      final updated = e.project.latestBlocks[d.variantId]!;
      expect(
        updated.source.sheet.graphics.single.text,
        r'Main cooling Voltage ${V} V',
      );
      expect(
        updated.source.data.components.first.description,
        r'Main cooling Drive ${V} V',
      );
      e.execute([
        UpdateBlock([b.id]),
      ]);
      expect(
        e.project.componentById(b.ids['c1']!)!.description,
        'Main cooling Drive 12 V',
      );
      expect(
        e.project.pages.first.graphicById(b.ids['label']!)!.text,
        'Main cooling Voltage 12 V',
      );
      for (final text in [
        'Voltage 240 V',
        'Voltage 24.5 V',
        'Voltage -24 V',
        'Voltage 24e-3 V',
        'Voltage 24 V or 24 V',
      ]) {
        final modified = ProjectEngine(before)
          ..edit([UpdateGraphic('t', g.copyWith(text: text))]);
        expect(_conflict(modified.project, op).edited, text);
      }
    },
  );

  test(
    'a document language change compares the previous rendering before applying new decimals',
    () {
      final d = _definition();
      final e =
          ProjectEngine(base.copyWith(documentLanguage: 'en'))
            ..edit([DefineBlock(d)])
            ..execute([
              InsertBlock(
                't',
                d.revisionId,
                const SymbolTransform(origin: Vec2(300, 300)),
                values: {'V': '12.5'},
              ),
            ]);
      final b = e.project.pages.last.blocks.single;
      expect(e.project.componentById(b.ids['c1']!)!.description, 'Drive 12.5');
      e.edit([
        const SetDocumentLanguage('cs'),
        DefineBlock(
          _change(d, BlockTextTemplate(['Main ', ' V'], ['V'])),
          basedOn: d.revisionId,
        ),
      ]);
      final reloaded = ProjectEngine(
        EcadProject.fromJson(jsonDecode(jsonEncode(e.project))),
      );
      reloaded.execute([
        UpdateBlock([b.id]),
      ]);
      expect(
        reloaded.project.componentById(b.ids['c1']!)!.description,
        'Main 12,5 V',
      );
      expect(reloaded.project.pages.last.blocks.single.language, 'cs');
      reloaded.undo();
      expect(reloaded.project.pages.last.blocks.single.language, 'en');
    },
  );

  test(
    'a local move does not shift new members, while whole moves, turns and mirrors change the saved pose',
    () {
      final original = _source();
      final src = original.copyWith(
        pages: [
          original.pages.first.copyWith(
            devices: [
              original.pages.first.devices.first,
              original.pages.first.devices.last.copyWith(
                position: const Vec2(200, 100),
              ),
            ],
          ),
          original.pages.last,
        ],
      );
      final d = BlockDefinition.capture(
        src,
        src.pages.first,
        {'d1', 'd2'},
        name: 'A',
        variant: 'B',
        parameters: _definition().parameters,
      );
      final e =
          ProjectEngine(src)
            ..edit([DefineBlock(d)])
            ..execute([
              InsertBlock(
                't',
                d.revisionId,
                const SymbolTransform(origin: Vec2(400, 300)),
              ),
            ]);
      Sheet page() => e.project.pages.last;
      BlockInstance instance() => page().blocks.single;
      final a = instance();
      e.execute([
        MoveDevices('t', {a.ids['d1']!: const Vec2(440, 300)}),
      ]);
      final extra = createBuiltinComponent(
        componentId: 'third',
        deviceId: 'thirdDevice',
        kind: DeviceKind.coil,
        designation: '-K33',
        position: const Vec2(300, 100),
      );
      final larger = src.copyWith(
        components: [...src.components, extra.component],
        pages: [
          src.pages.first.copyWith(
            devices: [...src.pages.first.devices, extra.device],
          ),
          src.pages.last,
        ],
      );
      final captured = BlockDefinition.capture(
        larger,
        larger.pages.first,
        {'d1', 'd2', 'thirdDevice'},
        name: d.name,
        variant: d.variant,
        parameters: d.parameters,
        familyId: d.familyId,
        variantId: d.variantId,
      );
      e.edit([DefineBlock(captured, basedOn: d.revisionId)]);
      e.execute([
        UpdateBlock([a.id]),
      ]);
      expect(page().devices.map((v) => v.position), const [
        Vec2(440, 300),
        Vec2(500, 300),
        Vec2(600, 300),
      ]);
      e.execute([
        MoveDevices('t', {
          for (final v in page().devices) v.id: v.position + const Vec2(20, 40),
        }),
      ]);
      expect(instance().transform.origin, const Vec2(420, 340));
      e.execute([
        UpdateSheet(
          moveSchematicSelection(page(), {
            for (final v in page().devices) v.id: v.position,
          }, quarterTurns: 1),
        ),
      ]);
      expect(instance().transform.rotation, 90);
      e.execute([MirrorDevices('t', page().devices.map((v) => v.id))]);
      expect(instance().transform.mirrored, isTrue);
      final pose = instance().transform;
      expect(page().devices.last.position, pose.toWorld(const Vec2(200, 0)));
      e.execute([SaveBlock('t', a.id)]);
      expect(
        e.project.latestBlocks[d.variantId]!.source.sheet.devices.last.position,
        const Vec2(300, 100),
      );
    },
  );
}
