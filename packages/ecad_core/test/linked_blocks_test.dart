// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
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
  variant: 'A',
  parameters: [
    const BlockParameter('V', BlockValue.number, initial: 24, required: true),
  ],
);
BlockDefinition _change(BlockDefinition d, String description) {
  final data = d.source.data;
  return d.revise(
    source: SchematicSelection(
      data.copyWith(
        components: [
          data.components.first.copyWith(description: description),
          ...data.components.skip(1),
        ],
      ),
      d.source.anchor,
    ),
  );
}

ProjectEngine _setup(BlockDefinition d) {
  final e = ProjectEngine(base);
  e.execute([DefineBlock(d)], expectedRevision: 0);
  e.execute([
    InsertBlock(
      's',
      d.revisionId,
      const SymbolTransform(
        origin: Vec2(400, 200),
        rotation: 90,
        mirrored: true,
      ),
      values: {'V': 12},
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

void main() {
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
          UpdateBlock([a.id], values: {'V': '12'}),
        ]),
        fails('block_parameter'),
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
      e.execute([
        UpdateComponent(
          local.copyWith(reference: null, designation: '-K98', location: 'A'),
        ),
      ]);
      final changed = _change(d, r'Motor ${V}');
      e.execute([DefineBlock(changed, basedOn: d.revisionId)]);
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
      e.execute([
        UpdateComponent(member(a).copyWith(description: 'Changed')),
        UpdateComponent(member(b).copyWith(description: 'Other')),
      ]);
      e.execute([SaveBlock('s', a.id)]);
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
      e.execute([DefineBlock(next, basedOn: d.revisionId)]);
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
    e.execute([
      DefineBlock(_change(d, 'revision'), basedOn: d.revisionId),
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
          const BlockParameter('V', BlockValue.number, initial: 24),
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
      )..execute([DefineBlock(d)]);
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
    'different variants stay independent and the assistant only previews changes',
    () {
      final d = _definition(), e = _setup(d);
      final second = d.revise(variantId: 'alt', variant: 'B');
      e.execute([DefineBlock(second)]);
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
          'values': {'V': 72},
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
      expect(() => _change(d, r'${UNDECLARED}'), fails('block_parameter'));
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
}
