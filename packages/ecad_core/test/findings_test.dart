// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

const _a = TerminalRef(deviceId: 'a', portId: 'bottom');
const _b = TerminalRef(deviceId: 'b', portId: 'top');
const _c = TerminalRef(deviceId: 'c', portId: 'top');

void main() {
  test('renamed and moved terminals survive a change of diagnostic order', () {
    final device = syntheticDevice(
      id: 'relay',
      kind: DeviceKind.contactor,
      position: const Vec2(100, 100),
    );
    final project = syntheticProject(
      id: 'p',
      name: 'Relay',
      pages: [
        Sheet(id: 's', number: '1', name: 'Relay', devices: [device]),
      ],
    );
    final component = project.components.single;
    final electrical = component.electrical!;
    final engine = ProjectEngine(project)..execute([
      MoveDevices('s', const {'relay': Vec2(40, 100)}),
      UpdateComponent(
        component.copyWith(
          designation: '-K2',
          electrical: electrical.copyWith(
            terminals: [
              for (final (i, t) in electrical.terminals.indexed)
                t.copyWith(designation: 'pin-$i'),
            ],
          ),
        ),
      ),
    ]);
    final after = engine.project;
    final delta = ProjectFindings(
      after,
      diagnostics: validateProject(after).reversed,
    ).changesSince(ProjectFindings(project));
    expect(
      (delta.projectId, delta.beforeRevision, delta.afterRevision),
      ('p', 0, 1),
    );
    expect(delta.introduced, isEmpty);
    expect(delta.resolved, isEmpty);
    final ports = delta.persisting.where(
      (item) => item.key.code == 'unconnected_port',
    );
    expect(
      ports.map((p) => p.key.terminalId),
      unorderedEquals(electrical.terminals.map((t) => t.id)),
    );
    expect(ports.map((p) => p.position), everyElement(const Vec2(40, 100)));
    expect(delta.persisting.clear, throwsUnsupportedError);
    expect(
      () => ProjectFindings(
        after.copyWith(id: 'other'),
      ).changesSince(ProjectFindings(project)),
      throwsArgumentError,
    );
  });

  test('moving a conflict keeps the wire, changing either end replaces it', () {
    final wire = Wire(
      id: 'route',
      from: _a,
      to: _b,
      waypoints: const [Vec2(100, 200), Vec2(300, 200)],
    );
    final project = terminalProject(
      const {
        'a': Vec2(100, 100),
        'b': Vec2(300, 300),
        'c': Vec2(500, 300),
        'block': Vec2(150, 200),
      },
      wires: [wire],
    );
    final engine = ProjectEngine(project)..execute([
      MoveDevices('sheet', const {'block': Vec2(220, 200)}),
    ]);
    final moved = ProjectFindings(engine.project);
    final delta = moved.changesSince(ProjectFindings(project));
    expect(delta.introduced, isEmpty);
    expect(delta.resolved, isEmpty);
    final issue = delta.persisting.singleWhere((f) => f.key.code == 'no_route');
    expect((issue.key.wireId, issue.position), ('route', const Vec2(220, 200)));
    expect(issue.key.relatedId, 'block');
    final replacement = ProjectEngine(engine.project)..execute([
      MoveDevices('sheet', const {
        'block': Vec2(200, 400),
        'c': Vec2(220, 200),
      }),
    ]);
    final replaced = ProjectFindings(replacement.project).changesSince(moved);
    expect(replaced.introduced.single.key.relatedId, 'c');
    expect(replaced.resolved.single.key.relatedId, 'block');
    final page = engine.project.pages.single;
    final rewired = engine.project.copyWith(
      pages: [
        page.copyWith(wires: [wire.copyWith(to: _c)]),
      ],
    );
    final change = ProjectFindings(rewired).changesSince(moved);
    expect(
      change.introduced
          .singleWhere((f) => f.key.code == 'no_route')
          .key
          .ends!
          .$2
          .ref,
      _c,
    );
    expect(
      change.resolved
          .singleWhere((f) => f.key.code == 'no_route')
          .key
          .ends!
          .$2
          .ref,
      _b,
    );
    expect(
      change.introduced
          .singleWhere((f) => f.key.code == 'unconnected_port')
          .deviceId,
      'b',
    );
    expect(
      change.resolved
          .singleWhere((f) => f.key.code == 'unconnected_port')
          .deviceId,
      'c',
    );
  });

  test('reordering duplicate occurrences and reversed wires is neutral', () {
    final wire = Wire(id: 'w1', from: _a, to: _b);
    final base = terminalProject(
      const {'a': Vec2(100, 100), 'b': Vec2(300, 300), 'c': Vec2(400, 400)},
      wires: [wire, Wire(id: 'w2', from: _b, to: _a)],
    );
    final sheet = base.pages.single;
    final other = Sheet(
      id: 'other',
      name: 'Other',
      number: '2',
      devices: [sheet.devices.last.copyWith(id: 'another')],
    );
    final before = base.copyWith(pages: [sheet, other]);
    final after = base.copyWith(
      pages: [other, sheet.copyWith(wires: sheet.wires.reversed.toList())],
    );
    final delta = ProjectFindings(after).changesSince(ProjectFindings(before));
    expect(delta.introduced, isEmpty);
    expect(delta.resolved, isEmpty);
    expect(
      delta.persisting.map((f) => f.key.code),
      containsAll([
        'unconnected_port',
        'duplicate_connection',
        'repeated_wiring_terminal',
      ]),
    );
  });

  test('a second collision on the same mounting surface is new', () {
    final layout = MountingLayout(
      id: 'layout',
      name: 'Plate',
      widthMm: 100,
      heightMm: 100,
      placements: [
        for (var i = 0; i < 3; i++)
          MountingPlacement(
            id: 'p$i',
            componentId: 'c$i',
            centerMm: Vec2([20.0, 25.0, 50.0][i], 30),
          ),
      ],
    );
    final project = EcadProject(
      id: 'p',
      name: 'Plate',
      pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
      mountingLayouts: [layout],
      components: [
        for (var i = 0; i < 3; i++)
          Component(
            id: 'c$i',
            designation: '-Q$i',
            mountingSizeOverrideMm: const DimensionsMm(width: 8, height: 8),
          ),
      ],
    );
    final engine = ProjectEngine(project)..execute([
      UpdateMountingLayout(
        layout.copyWith(
          placements: [
            layout.placements.last.copyWith(centerMm: const Vec2(31, 30)),
            ...layout.placements.take(2),
          ],
        ),
      ),
    ]);
    final delta = ProjectFindings(
      engine.project,
    ).changesSince(ProjectFindings(project));
    final key = delta.introduced.single.key;
    expect(
      (key.code, key.layoutId, key.componentId, key.relatedId),
      ('mounting_overlap', 'layout', 'c1', 'c2'),
    );
    expect(delta.resolved, isEmpty);
    expect(
      delta.persisting.where((f) => f.key.code == 'mounting_overlap'),
      hasLength(1),
    );
  });

  test('dense surfaces fail explicitly before exhausting memory', () {
    final count = sqrt(2 * ProjectFindings.maxOverlapPairs).ceil() + 1;
    final project = EcadProject(
      id: 'p',
      name: 'Plate',
      pages: [Sheet(id: 's', name: 'Sheet', number: '1')],
      components: [
        for (var i = 0; i < count; i++)
          Component(
            id: 'c$i',
            designation: '-Q$i',
            mountingSizeOverrideMm: const DimensionsMm(width: 8, height: 8),
          ),
      ],
      mountingLayouts: [
        MountingLayout(
          id: 'plate',
          name: 'Plate',
          widthMm: 20,
          heightMm: 20,
          placements: [
            for (var i = 0; i < count; i++)
              MountingPlacement(
                id: 'b$i',
                componentId: 'c$i',
                centerMm: const Vec2(10, 10),
              ),
          ],
        ),
      ],
    );
    expect(
      () => ProjectFindings(project),
      throwsA(isA<OverlapLimitExceeded>()),
    );
  });

  test('a continuation keeps its identity until it changes link', () {
    const marker = ContinuationMarker(
      id: 'm',
      linkId: 'l',
      position: Vec2(100, 100),
    );
    final project = EcadProject(
      id: 'p',
      name: 'Links',
      continuationLinks: const [
        ContinuationLink(id: 'l', label: 'L'),
        ContinuationLink(id: 'n', label: 'N'),
      ],
      pages: [
        Sheet(id: 's', name: 'S', number: '1', continuations: const [marker]),
      ],
    );
    final engine = ProjectEngine(project)..execute([
      UpdateContinuationMarker(
        's',
        marker.copyWith(position: const Vec2(100, 200)),
      ),
    ]);
    final moved = ProjectFindings(engine.project);
    expect(
      moved.changesSince(ProjectFindings(project)).persisting,
      hasLength(2),
    );
    engine.execute([
      UpdateContinuationMarker('s', marker.copyWith(linkId: 'n')),
    ]);
    final delta = ProjectFindings(engine.project).changesSince(moved);
    expect(delta.persisting, isEmpty);
    expect(delta.introduced.map((f) => f.key.linkId), ['n', 'n']);
    expect(delta.resolved.map((f) => f.key.linkId), ['l', 'l']);
  });

  test('indistinguishable integrity errors retain their count', () {
    final project = terminalProject(const {'a': Vec2(100, 100)});
    final invalid = project.copyWith(id: 'sheet');
    final issue = validateProject(
      invalid,
    ).singleWhere((d) => d.code == 'duplicate_id');
    final single = ProjectFindings(invalid, diagnostics: [issue]);
    final twice = ProjectFindings(invalid, diagnostics: [issue, issue]);
    expect(twice.changesSince(single).introduced, single.items);
    expect(single.changesSince(twice).resolved, single.items);
    expect(single.changesSince(twice).persisting, single.items);
  });

  test(
    'transaction deltas agree with raw assignments and physical terminals',
    () {
      final random = Random(107);
      final engine = ProjectEngine(
        terminalProject(const {
          'a': Vec2(100, 100),
          'b': Vec2(300, 300),
          'c': Vec2(500, 300),
        }).copyWith(
          articles: const [
            Article(
              id: 'part',
              name: 'Part',
              unit: QuantityUnit.piece,
              manufacturer: 'M',
              partNumber: '1',
            ),
          ],
        ),
      );
      Set<(String, String)> issues(EcadProject project) {
        final sheet = project.pages.single;
        final used = {
          for (final w in sheet.wires) ...[w.from.ownerId, w.to.ownerId],
        };
        return {
          for (final c in project.components)
            if (c.articleId == null) ('unassigned_article', c.id),
          for (final d in sheet.devices)
            if (!used.contains(d.id))
              ('unconnected_port', (d.symbol as TerminalSymbolSpec).terminalId),
        };
      }

      Iterable<(String, String)> keys(List<ProjectFinding> findings) => findings
          .map((f) => (f.key.code, f.key.terminalId ?? f.key.componentId!));
      for (var i = 0; i < 80; i++) {
        final old = engine.project;
        final component = old.components[random.nextInt(3)];
        final wire = Wire(id: 'w', from: _a, to: random.nextBool() ? _b : _c);
        final exists = old.pages.single.wires.isNotEmpty;
        switch (random.nextInt(5)) {
          case 0 when engine.canUndo:
            engine.undo();
          case 1 when engine.canRedo:
            engine.redo();
          case 2:
            engine.execute([
              UpdateComponent(
                component.copyWith(
                  articleId: component.articleId == null ? 'part' : null,
                ),
              ),
            ]);
          case 3 when exists:
            engine.execute([const DeleteWire('sheet', 'w')]);
          default:
            engine.execute([
              exists ? UpdateWire('sheet', wire) : AddWire('sheet', wire),
            ]);
        }
        final before = issues(old), after = issues(engine.project);
        final delta = ProjectFindings(
          engine.project,
        ).changesSince(ProjectFindings(old));
        expect(
          keys(delta.introduced),
          unorderedEquals(after.difference(before)),
        );
        expect(keys(delta.resolved), unorderedEquals(before.difference(after)));
        expect(
          keys(delta.persisting),
          unorderedEquals(before.intersection(after)),
        );
      }
    },
  );
}
