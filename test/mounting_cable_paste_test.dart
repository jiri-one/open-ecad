// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/schematic_clipboard.dart';

import '../packages/ecad_core/test/cabinet_fixture.dart';
import '../packages/ecad_core/test/mechanics_fixture.dart';

EcadProject _sisters(String support, {bool reverse = false}) {
  final base = mechanicsProject();
  final source = base.mountingLayouts.single.copyWith(
    placements: [benchItem, looseItem.copyWith(centerMm: const Vec2(245, 145))],
  );
  final destination = source.copyWith(
    id: 'side',
    name: 'Side',
    surfaceComponentId: 'secondPlate',
    placements: [],
    rails: [],
    openings: [],
    measures: [],
    busbars: [],
  );
  final fixed = CableEnd(componentId: support);
  const local = CableEnd(componentId: 'one', glandComponentId: 'gland');
  final parts = [
    for (final c in base.components)
      if (c.id == 'one')
        c.copyWith(
          procurement: const Procurement(
            source: ProcurementSource.included,
            includedInComponentId: 'cable',
          ),
        )
      else
        c,
    const Component(
      id: 'secondPlate',
      designation: '-P2',
      articleId: 'part_plate',
    ),
    const Component(
      id: 'gland',
      designation: '-G1',
      kind: ComponentKind.material,
    ),
    Component(
      id: 'cable',
      designation: '-W1',
      kind: ComponentKind.material,
      quantity: const Quantity.millimetres(700),
      cable: CableSpec(
        type: 'Control',
        coreCount: 3,
        from: reverse ? local : fixed,
        to: reverse ? fixed : local,
      ),
    ),
  ]..shuffle(Random(reverse ? 94 : 19));
  return base.copyWith(
    components: parts,
    mountingLayouts: [source, destination],
    pages: [
      base.pages.first,
      base.pages.last.copyWith(
        mountingView: base.pages.last.mountingView!.copyWith(
          layoutId: destination.id,
          projection: MountingProjection.rear,
        ),
      ),
    ],
  );
}

SchematicFragment _capture(EcadProject project, Set<String> ids) =>
    SchematicFragment.capture(
      project: project,
      sheet: project.pages.first,
      selectedIds: ids,
      sessionId: 'session',
      instanceId: 'instance',
      generation: 0,
    );

ClipboardPlacement _paste(EcadProject project, SchematicFragment fragment) =>
    fragment.prepare(
      project: project,
      target: project.pages.last,
      sessionId: 'session',
      instanceId: 'instance',
      generation: 0,
    );

Map<String, int> _purchases(EcadProject project) => {
  for (final row in buildBom(project).articles)
    if ({'part_plate', 'part_box'}.contains(row.articleId))
      row.articleId!: row.toPurchase.knownBaseUnits,
};

void main() {
  for (final support in ['box', 'plate']) {
    test(
      'all mechanical selections reuse the target $support on either cable end',
      () {
        for (final reverse in [false, true]) {
          final source = _sisters(support, reverse: reverse);
          requireValidProject(source);
          final purchases = _purchases(source);
          expect(purchases, {'part_box': 1, 'part_plate': 2});
          const ids = ['first', 'pin', 'second', 'upper', 'span', 'bar'];
          for (var mask = 0; mask < 1 << ids.length; mask++) {
            final selected = {
              for (final (i, id) in ids.indexed)
                if (mask & (1 << i) != 0) id,
            };
            final fragment = _capture(source, selected);
            final placement = _paste(source, fragment);
            final engine = ProjectEngine(source)
              ..execute(placement.commandsAt(Vec2.zero));
            final after = engine.project;
            requireValidProject(after);
            expect(_purchases(after), purchases, reason: selected.toString());
            final destination = after.mountingLayouts.last;
            expect(destination.enclosureComponentId, 'box');
            expect(destination.surfaceComponentId, 'secondPlate');
            final added = after.components.where(
              (c) => source.componentById(c.id) == null,
            );
            final cables = added.where((c) => c.cable != null);
            final carries =
                selected.isEmpty ||
                selected.contains('first') ||
                selected.contains('pin');
            expect(cables.length, carries ? 1 : 0);
            if (!carries) continue;
            final cable = cables.single;
            final part = added.singleWhere(
              (c) => c.procurement.includedInComponentId == cable.id,
            );
            final run = cable.cable!;
            final fixed = reverse ? run.to : run.from,
                local = reverse ? run.from : run.to;
            expect(
              fixed.componentId,
              support == 'plate' ? 'secondPlate' : 'box',
            );
            expect(local.componentId, part.id);
            expect(local.glandComponentId, isNot('gland'));
            expect(
              after.componentById(local.glandComponentId!)!.canBeCableGland,
              isTrue,
            );
            final item = destination.placements.singleWhere(
              (p) => p.componentId == part.id,
            );
            expect(
              destination.openings.any((o) => o.ownerId == item.id),
              isTrue,
            );
            engine.undo();
            expect(engine.project.sameContent(source), isTrue);
            engine.redo();
            expect(engine.project.sameContent(after), isTrue);
          }
        }
      },
    );
  }
  test('one source support cannot become two different cable targets', () {
    final p = _sisters('box');
    final source = p.copyWith(
      mountingLayouts: [
        p.mountingLayouts.first.copyWith(surfaceComponentId: 'box'),
        p.mountingLayouts.last,
      ],
    );
    requireValidProject(source);
    final fragment = _capture(source, {'first'});
    expect(
      () => _paste(source, fragment),
      throwsA(
        isA<EcadException>().having(
          (e) => e.code,
          'code',
          'mounting_cable_conflict',
        ),
      ),
    );
  });

  test('a cable with no matching plate cannot start a paste', () {
    final p = _sisters('plate');
    final f = _capture(p, {'first'});
    final target = p.copyWith(
      mountingLayouts: [
        p.mountingLayouts.first,
        p.mountingLayouts.last.copyWith(surfaceComponentId: null),
      ],
    );
    requireValidProject(target);
    final engine = ProjectEngine(target);
    expect(
      () => _paste(engine.project, f),
      throwsA(
        isA<EcadException>().having(
          (e) => e.code,
          'code',
          'mounting_cable_conflict',
        ),
      ),
    );
    expect(engine.project, same(target));
  });
}
