// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'cable_fixture.dart';

Matcher _fails(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('sheet transfer allocates cable and device names independently', () {
    final source = cableDelivery();
    final template = SheetTemplates.capture(
      source,
      source.pages.single,
      'Circuit',
    );
    final selection = SchematicSelection(template.content, Vec2.zero);
    for (final blockDevice in [false, true]) {
      for (final blockCable in [false, true]) {
        final target = EcadProject(
          id: 'target',
          name: 'Target',
          pages: [Sheet(id: 'empty', name: 'Empty', number: '1')],
          components: [
            if (blockDevice)
              const Component(id: 'existing', designation: '-W1'),
            if (blockCable)
              const Component(
                id: 'existing-cable',
                kind: ComponentKind.material,
                designation: 'w1',
                quantity: Quantity.millimetres(null),
                cable: CableSpec(type: 'Round', coreCount: 3),
              ),
          ],
        );
        final result =
            selection
                .prepareCopy(
                  target,
                  target.pages.single,
                  sameDocument: false,
                  wholeSheet: true,
                )
                .preview;
        requireValidProject(result);
        final copy = result.components.singleWhere((c) => c.cable != null);
        expect(copy.designation, blockCable ? '-W2' : '-W1');
        final device = result.componentById(copy.cable!.from.componentId!)!;
        expect(device.designation, blockDevice ? '-W2' : '-W1');
      }
    }
  });

  test('a cable does not reserve a device number', () {
    final p = cableProject();
    final device = p.components.first.copyWith(
      reference: ComponentReference(localDesignation: 'W1'),
      designation: null,
    );
    final project = p.copyWith(components: [device, ...p.components.skip(1)]);
    requireValidProject(project);
    final plan = DeviceNumbering(project).preview(componentIds: [device.id]);
    expect(plan.command.assignments.single.localDesignation, 'W1');
    expect(plan.changes, isEmpty);
  });

  test('a cable in a supply chain remaps its own references on paste', () {
    final p = cableDelivery();
    requireValidProject(p);
    final sheet = p.pages.single;
    final template = SheetTemplates.capture(p, sheet, 'Circuit');
    requireValidProject(template.content);
    final selection = SchematicSelection.capture(p, sheet, {'W1'});
    expect(
      selection.data.components.map((c) => c.id),
      unorderedEquals(['component_W1', 'run', 'gland']),
    );
    expect(
      selection.data.articles.map((a) => a.id),
      unorderedEquals(['device', 'flex', 'seal']),
    );
    final target = cableProject().copyWith(id: 'other');
    for (final source in [
      selection,
      SchematicSelection(template.content, Vec2.zero),
    ]) {
      final result =
          source
              .prepareCopy(target, target.pages.single, sameDocument: false)
              .preview;
      requireValidProject(result);
      final copy = result.components.singleWhere((c) => c.cable != null);
      expect(copy.id, isNot('run'));
      final device = result.components.singleWhere(
        (c) => c.procurement.includedInComponentId == copy.id,
      );
      expect(device.id, isNot('component_W1'));
      expect(copy.cable!.from.componentId, device.id);
      final gland = result.components.singleWhere((c) => c.canBeCableGland);
      expect(gland.id, isNot('gland'));
      expect(copy.cable!.from.glandComponentId, gland.id);
      expect(copy.cable!.to.externalTarget, 'Bench');
    }
  });

  test(
    'a cable and device can share a name without sharing material or a rename',
    () {
      final original = cableProject();
      final engine = ProjectEngine(original);
      final device = original.components.first;
      final old = ProjectQueries(original);
      final route = old.physicalConnections().items.single;
      final quoted = csvCellText('-W1 [2]');
      expect(
        old.components(designation: quoted).items.single.componentId,
        testCable.id,
      );
      final hit =
          PropertySearch(
            quoted,
          ).preview(ProjectResolver(original), 'en').matches.single;
      expect(hit.property.component!.id, testCable.id);
      expect(hit.property.endpoint, isNull);
      expect(
        old.components(designation: '-w1').items.single.componentId,
        device.id,
      );
      expect(
        old.components(designation: '-w1 [2]').items.single.componentId,
        testCable.id,
      );
      expect(
        old
            .components(designation: '-w1', cable: false)
            .items
            .single
            .componentId,
        device.id,
      );

      final change = ArticleAssignment(
        original,
        componentId: testCable.id,
        articleId: 'round',
        draft: testCable.copyWith(designation: '-W8'),
      );
      engine.execute([change.command(original)]);
      expect(engine.undoHistory, hasLength(1));
      expect(engine.project.components.first, same(device));
      final next = old.updated(engine.project);
      expect(next.components(cable: true).items.single.articleId, 'round');
      expect(old.components(cable: true).items.single.articleId, 'flex');
      expect(next.physicalConnections().items.single, route);
      expect(() => change.command(engine.project), _fails('stale_revision'));
      final renamed = engine.project;
      engine.undo();
      expect(engine.project.sameContent(original), isTrue);
      engine.redo();
      expect(engine.project.sameContent(renamed), isTrue);

      engine.execute([UpdateComponent(device.copyWith(designation: '-W8'))]);
      final renamedBoth = ProjectQueries(engine.project);
      expect(
        renamedBoth.components(designation: '-W8').items.single.componentId,
        device.id,
      );
      expect(
        renamedBoth.components(designation: '-W8 [2]').items.single.componentId,
        testCable.id,
      );
      expect(engine.project.componentById('run')!.cable, testCable.cable);
      expect(engine.project.componentById('run')!.articleId, 'round');
      expect(engine.project.componentById(device.id)!.articleId, 'device');
      expect(
        ProjectQueries(engine.project).physicalConnections().items.single,
        route,
      );
    },
  );

  test(
    'ordering pools lengths of independent cables before rounding packs',
    () {
      final p = cableProject();
      final engine = ProjectEngine(p);
      final material = p
          .articleById('flex')!
          .copyWith(
            packSize: const Quantity.millimetres(5000),
            unitPrice: ArticlePrice(amount: '2.40', currency: 'EUR'),
          );
      final second = testCable.copyWith(
        id: 'extension',
        designation: '-W2',
        quantity: const Quantity.millimetres(2500),
        cable: const CableSpec(type: 'Flexible', coreCount: 4),
      );
      engine.execute([UpdateArticle(material), AddComponent(second)]);
      final order = buildBom(
        engine.project,
      ).purchase.lines.singleWhere((line) => line.row.articleId == 'flex');
      expect(
        order.row.purchaseComponentIds,
        unorderedEquals(['run', 'extension']),
      );
      expect(order.row.toPurchase.knownBaseUnits, 4875);
      expect(order.row.orderBaseUnits, 5000);
      expect(order.row.surplusBaseUnits, 125);
      expect(order.knownCost, '12.00');
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
    },
  );

  test('a cable contributes its length once, an existing gland one piece', () {
    final p = cableProject(withCable: false);
    final engine = ProjectEngine(p);
    engine.execute([const AddComponent(testCable)]);
    final bom = buildBom(engine.project);
    BomArticleRow row(String id) =>
        bom.articles.singleWhere((r) => r.articleId == id);
    expect(row('flex').toPurchase.knownBaseUnits, 2375);
    expect(row('seal').toPurchase.knownBaseUnits, 1);
    expect(row('device').toPurchase.knownBaseUnits, 2);
    expect(row('seal').componentIds, ['gland']);
    final resolver = ProjectResolver(engine.project);
    expect(resolver.componentInUse('gland'), isTrue);
    expect(resolver.componentInUse('run'), isFalse);
    engine.execute([
      UpdateComponent(
        testCable.copyWith(quantity: const Quantity.millimetres(null)),
      ),
    ]);
    final uncertain = buildBom(
      engine.project,
    ).articles.singleWhere((r) => r.articleId == 'flex');
    expect(uncertain.toPurchase.unknownComponentIds, {'run'});
    engine.execute([const DeleteComponent('run')]);
    expect(engine.project.sameContent(p), isTrue);
    expect(ProjectResolver(engine.project).componentInUse('gland'), isFalse);
    engine.undo();
    expect(
      engine.project.componentById('run')!.cable!.from.glandComponentId,
      'gland',
    );
  });

  test(
    'every nested change survives replay, snapshots, undo and the project file',
    () {
      final p = cableProject(withCable: false);
      final engine = ProjectEngine(p), replay = ProjectEngine(p);
      final spec = testCable.cable!;
      for (final command in [
        const AddComponent(testCable),
        for (final value in [
          spec.copyWith(type: 'Round'),
          spec.copyWith(coreCount: 8),
          spec.copyWith(from: const CableEnd(componentId: 'component_W1')),
          spec.copyWith(to: const CableEnd(componentId: 'component_B2')),
          spec.copyWith(to: const CableEnd(externalTarget: 'Hall')),
          spec.copyWith(to: const CableEnd()),
        ])
          UpdateComponent(testCable.copyWith(cable: value)),
      ]) {
        final before = engine.project;
        engine.execute([command]);
        replay.execute([EcadCommand.fromJson(jsonDecode(jsonEncode(command)))]);
        final after = engine.project;
        expect(after.revision, before.revision + 1);
        expect(after.sameContent(before), isFalse);
        final read = EcadProject.fromJson(jsonDecode(jsonEncode(after)));
        requireValidProject(read);
        expect(read.sameContent(after), isTrue);
        expect(jsonEncode(replay.project), jsonEncode(read));
        engine.undo();
        expect(engine.project.sameContent(before), isTrue);
        engine.redo();
        expect(engine.project.sameContent(after), isTrue);
        replay.undo();
        replay.redo();
      }
      final last = engine.project;
      engine.execute([
        UpdateComponent(
          Component.fromJson(
            testCable
                .copyWith(cable: last.componentById('run')!.cable)
                .toJson(),
          ),
        ),
      ]);
      expect(engine.project, same(last));
    },
  );

  test(
    'renames in one batch validate the final names and preserve both IDs',
    () {
      final p = cableProject();
      final second = testCable.copyWith(
        id: 'other',
        designation: '-W2',
        cable: const CableSpec(type: 'Round', coreCount: 3),
      );
      final engine = ProjectEngine(p)..execute([AddComponent(second)]);
      final a = engine.project;
      engine.execute([
        UpdateComponent(testCable.copyWith(designation: '-W2')),
        UpdateComponent(second.copyWith(designation: '-W1')),
      ]);
      expect(engine.project.componentById('other')!.cable!.coreCount, 3);
      expect(engine.project.componentById('run')!.cable!.coreCount, 4);
      engine.undo();
      expect(engine.project.sameContent(a), isTrue);
      for (final name in ['-W2', '-w2', 'w2']) {
        expect(
          () => engine.execute([
            UpdateComponent(testCable.copyWith(designation: name)),
          ]),
          _fails('duplicate_cable_designation'),
        );
      }
      expect(engine.canRedo, isTrue);
      final branch = StructureContext(locationPath: ['Lab']);
      engine.execute([
        AddComponent(
          second.copyWith(
            id: 'location',
            designation: null,
            reference: ComponentReference(
              context: branch,
              localDesignation: 'W2',
            ),
          ),
        ),
      ]);
      expect(
        ProjectQueries(engine.project).components(cable: true).items,
        hasLength(3),
      );
    },
  );

  test(
    'invalid cable drafts, wrong units and dangling ends roll back the batch',
    () {
      final p = cableProject();
      final engine = ProjectEngine(p);
      final spec = testCable.cable!;
      for (final (cmd, code) in <(EcadCommand, String)>[
        for (final name in [null, '', '  ', 'W 2', '-', '--W2'])
          (
            UpdateComponent(testCable.copyWith(designation: name)),
            'invalid_cable_designation',
          ),
        (
          UpdateComponent(testCable.copyWith(cable: spec.copyWith(type: ' '))),
          'invalid_cable_type',
        ),
        (
          UpdateComponent(
            testCable.copyWith(cable: spec.copyWith(coreCount: 0)),
          ),
          'invalid_core_count',
        ),
        (
          UpdateComponent(testCable.copyWith(usage: ComponentUsage.spare)),
          'invalid_cable_material',
        ),
        (
          UpdateComponent(testCable.copyWith(articleId: 'device')),
          'unit_mismatch',
        ),
        (
          UpdateComponent(testCable.copyWith(articleId: 'missing')),
          'missing_article',
        ),
        for (final id in ['missing', 'run', 'gland'])
          (
            UpdateComponent(
              testCable.copyWith(
                cable: spec.copyWith(to: CableEnd(componentId: id)),
              ),
            ),
            'invalid_cable_target',
          ),
        for (final id in ['missing', 'component_W1', 'run'])
          (
            UpdateComponent(
              testCable.copyWith(
                cable: spec.copyWith(to: CableEnd(glandComponentId: id)),
              ),
            ),
            'invalid_cable_gland',
          ),
        (
          UpdateComponent(
            testCable.copyWith(
              cable: spec.copyWith(
                to: const CableEnd(
                  componentId: 'component_B2',
                  externalTarget: 'Bench',
                ),
              ),
            ),
          ),
          'invalid_cable_end',
        ),
        (const DeleteComponent('gland'), 'invalid_cable_gland'),
        (
          UpdateComponent(
            p
                .componentById('gland')!
                .copyWith(quantity: const Quantity.pieces(2)),
          ),
          'invalid_cable_gland',
        ),
      ]) {
        expect(
          () => engine.execute([
            UpdateComponent(
              p.components.first.copyWith(description: 'Changed'),
            ),
            cmd,
          ]),
          _fails(code),
        );
        expect(engine.project, same(p));
        expect(engine.canUndo, isFalse);
      }
      engine.execute([
        const DeleteComponent('gland'),
        UpdateComponent(
          testCable.copyWith(cable: spec.copyWith(from: const CableEnd())),
        ),
      ]);
      expect(engine.project.componentById('gland'), isNull);
      engine.undo();
      expect(engine.project.sameContent(p), isTrue);
    },
  );

  test(
    'extra keys and non-integer counts are rejected at the input boundary',
    () {
      for (final bad in <Object>[1.25, '4', true, -1]) {
        expect(
          () => CableSpec.fromJson({
            ...testCable.cable!.toJson(),
            'coreCount': bad,
          }),
          _fails('invalid_schema'),
        );
      }
      expect(
        () => CableEnd.fromJson({'designation': '-W1'}),
        _fails('invalid_schema'),
      );
    },
  );
}
