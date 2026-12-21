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

ClipboardPlacement _paste(
  EcadProject project,
  SchematicFragment fragment, {
  bool sameDocument = true,
}) => fragment.prepare(
  project: project,
  target: project.pages.last,
  sessionId: sameDocument ? 'session' : 'different',
  instanceId: 'instance',
  generation: 0,
);

Map<String, int> _purchases(EcadProject project) => {
  for (final row in buildBom(project).articles)
    if ({'part_plate', 'part_box'}.contains(row.articleId))
      row.articleId!: row.toPurchase.knownBaseUnits,
};

EcadProject _otherFaces(String support, {bool reverse = false}) {
  final p = _sisters(support, reverse: reverse);
  final empty = p.mountingLayouts.last;
  return p.copyWith(
    components: [
      ...p.components,
      const Component(
        id: 'remoteBox',
        designation: '-E3',
        articleId: 'part_box',
      ),
      const Component(
        id: 'remotePlate',
        designation: '-P3',
        articleId: 'part_plate',
      ),
      const Component(
        id: 'sidePlate',
        designation: '-P4',
        articleId: 'part_plate',
      ),
    ],
    mountingLayouts: [
      p.mountingLayouts.first,
      empty.copyWith(
        id: 'remote',
        name: 'Remote',
        enclosureComponentId: 'remoteBox',
        surfaceComponentId: 'remotePlate',
      ),
      empty.copyWith(
        id: 'sister',
        name: 'Sister',
        surfaceComponentId: 'sidePlate',
      ),
      empty,
    ],
  );
}

Matcher _endConflict(bool reverse) => throwsA(
  isA<EcadException>()
      .having((e) => e.code, 'code', 'mounting_cable_conflict')
      .having(
        (e) => e.text.render('cs'),
        'cs',
        contains(reverse ? 'Konec kabelu -W1' : 'Začátek kabelu -W1'),
      )
      .having(
        (e) => e.text.render('en'),
        'en',
        contains(reverse ? 'end of cable -W1' : 'start of cable -W1'),
      ),
);

void main() {
  test('mounting paste preserves the chosen component property mapping', () {
    PropertyBook fields(String id) => PropertyBook(
      specs: [
        PropertySpec(
          id: id,
          key: 'finish',
          name: 'Finish',
          scope: PropertyScope.component,
          type: CustomType.text,
        ),
      ],
    );
    final base = mechanicsProject();
    final source = base.copyWith(
      propertyBook: fields('surface'),
      components: [
        for (final c in base.components)
          if (c.id == 'one')
            c.copyWith(properties: PropertyBag({'surface': 'painted'}))
          else
            c,
      ],
    );
    final target = cabinetProject(
      rails: [],
      placements: [],
    ).copyWith(propertyBook: fields('coating'));
    final fragment = SchematicFragment.decode(
      _capture(source, {'first'}).encode(),
    );
    final copy = fragment.prepare(
      project: target,
      target: target.pages.first,
      sessionId: 'target',
      instanceId: 'instance',
      generation: 0,
      propertyMapping: {'surface': 'coating'},
    );
    final engine = ProjectEngine(target)..execute(copy.commandsAt(Vec2.zero));
    final result = engine.project;
    final id = result.mountingLayouts.single.placements.single.componentId;
    expect(result.componentById(id)!.properties.values, {'coating': 'painted'});
    expect(result.propertyBook.specs.keys, ['coating']);
  });

  for (final support in ['remoteBox', 'remotePlate', 'sidePlate']) {
    test(
      'a cable to $support keeps its identity locally and its role across projects',
      () {
        for (final reverse in [false, true]) {
          final source = _otherFaces(support, reverse: reverse);
          requireValidProject(source);
          final fragment = SchematicFragment.decode(
            _capture(source, {'first'}).encode(),
          );
          final base = mechanicsProject();
          final layout = base.mountingLayouts.single.copyWith(
            placements: [],
            rails: [],
            openings: [],
            measures: [],
            busbars: [],
          );
          final other = base.copyWith(id: 'other', mountingLayouts: [layout]);
          for (final target in [source, other]) {
            final local = identical(source, target);
            final placement = _paste(target, fragment, sameDocument: local);
            final engine = ProjectEngine(target)
              ..execute(placement.commandsAt(Vec2.zero));
            final after = engine.project;
            requireValidProject(after);
            final added = after.components.where(
              (c) => target.componentById(c.id) == null,
            );
            expect(
              added.where((c) => c.kind == ComponentKind.physical),
              hasLength(1),
            );
            final cable = added.singleWhere((c) => c.cable != null).cable!;
            final end = reverse ? cable.to : cable.from;
            expect(
              end.componentId,
              local
                  ? support
                  : support == 'remoteBox'
                  ? 'box'
                  : 'plate',
            );
            expect(_purchases(after), _purchases(target));
            engine.undo();
            expect(engine.project.sameContent(target), isTrue);
            engine.redo();
            expect(engine.project.sameContent(after), isTrue);
          }
          final incomplete = other.copyWith(
            mountingLayouts: [
              support == 'remoteBox'
                  ? layout.copyWith(enclosureComponentId: null)
                  : layout.copyWith(surfaceComponentId: null),
            ],
          );
          final engine = ProjectEngine(incomplete);
          expect(
            () => _paste(engine.project, fragment, sameDocument: false),
            _endConflict(reverse),
          );
          expect(engine.project, same(incomplete));
        }
      },
    );
  }

  test('a removed remote plate never becomes a copied cable target', () {
    final p = _otherFaces('remotePlate');
    final fragment = _capture(p, {'first'});
    final target = p.copyWith(
      mountingLayouts: [
        for (final face in p.mountingLayouts)
          if (face.id != 'remote') face,
      ],
    );
    requireValidProject(target);
    expect(() => _paste(target, fragment), _endConflict(false));
  });

  test('a clipboard support must be a cable endpoint', () {
    final p = _otherFaces('sidePlate');
    final encoded = _capture(p, {'first'}).encode();
    final changed = encoded.replaceFirst(
      '"cableSurfaces":["sidePlate"]',
      '"cableSurfaces":["gland"]',
    );
    expect(() => SchematicFragment.decode(changed), throwsFormatException);
  });

  test('two distinct plates cannot collapse onto one cable target', () {
    final p = _otherFaces('remotePlate');
    final source = p.copyWith(
      components: [
        for (final c in p.components)
          if (c.id == 'cable')
            c.copyWith(
              cable: const CableSpec(
                type: 'Control',
                coreCount: 3,
                from: CableEnd(componentId: 'remotePlate'),
                to: CableEnd(componentId: 'sidePlate'),
              ),
            )
          else
            c,
      ],
    );
    requireValidProject(source);
    final fragment = _capture(source, {'first'});
    final engine = ProjectEngine(mechanicsProject());
    expect(
      () => _paste(engine.project, fragment, sameDocument: false),
      _endConflict(true),
    );
  });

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
    expect(() => _paste(source, fragment), _endConflict(false));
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
    expect(() => _paste(engine.project, f), _endConflict(false));
    expect(engine.project, same(target));
  });
}
