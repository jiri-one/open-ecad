// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

const _a = TerminalRef(deviceId: 'a', portId: 'bottom');
const _b = TerminalRef(deviceId: 'b', portId: 'top');
const _c = TerminalRef(deviceId: 'c', portId: 'top');

typedef _Issue = (String, String?, Object?);

(int, int, int) _counts(EcadProject before, EcadProject after, String code) {
  final delta = ProjectFindings(after).changesSince(ProjectFindings(before));
  int count(List<ProjectFinding> items) =>
      items.where((f) => f.key.code == code).length;
  return (
    count(delta.introduced),
    count(delta.resolved),
    count(delta.persisting),
  );
}

EcadProject _repeated() {
  final base = terminalProject(const {'a': Vec2(100, 100)});
  final first = base.pages.single.devices.single;
  return base.copyWith(
    pages: [
      base.pages.single,
      for (final id in ['b', 'c'])
        Sheet(
          id: 'sheet_$id',
          name: id,
          number: id,
          devices: [first.copyWith(id: id)],
        ),
    ],
  );
}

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
    expect(issue.key.relatedId, isNull);
    final replacement = ProjectEngine(engine.project)..execute([
      MoveDevices('sheet', const {
        'block': Vec2(200, 400),
        'c': Vec2(220, 200),
      }),
    ]);
    final replaced = ProjectFindings(replacement.project).changesSince(moved);
    expect(replaced.introduced, isEmpty);
    expect(replaced.resolved, isEmpty);
    expect(
      replaced.persisting.singleWhere((f) => f.key.code == 'no_route').key,
      issue.key,
    );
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

  test('parallel connections with missing ends are local to a sheet', () {
    Sheet sheet(String id, int count) => Sheet(
      id: id,
      name: id,
      number: id,
      wires: [
        for (var i = 0; i < count; i++) Wire(id: '$id-$i', from: _a, to: _b),
      ],
    );
    final before = EcadProject(
      id: 'p',
      name: 'Parallel',
      pages: [sheet('left', 2), sheet('right', 1)],
    );
    final after = before.copyWith(pages: [sheet('left', 1), sheet('right', 2)]);
    const code = 'duplicate_connection';
    expect(_counts(before, after, code), (1, 1, 0));
    final delta = ProjectFindings(after).changesSince(ProjectFindings(before));
    ProjectFinding duplicate(List<ProjectFinding> findings) =>
        findings.singleWhere((f) => f.key.code == code);
    expect(duplicate(delta.introduced).key.sheetId, 'right');
    expect(duplicate(delta.resolved).key.sheetId, 'left');
  });

  test('main function conflicts belong to the component', () {
    final base = _repeated();
    final pages = [
      for (final page in base.pages)
        page.copyWith(
          devices: [page.devices.single.copyWith(isMainFunction: true)],
        ),
    ];
    final before = base.copyWith(pages: pages);
    final after = base.copyWith(pages: pages.reversed.toList());
    const code = 'duplicate_main_function';
    expect(_counts(before, after, code), (0, 0, 2));
    expect(_counts(before, base.copyWith(pages: pages.sublist(1)), code), (
      0,
      1,
      1,
    ));
    final delta = ProjectFindings(after).changesSince(ProjectFindings(before));
    expect(
      delta.persisting.where((f) => f.key.code == code).map((f) => f.deviceId),
      unorderedEquals(['a', 'b']),
    );
  });

  test('designation and page conflicts follow groups through reordering', () {
    EcadProject snapshot(List<String> labels) => EcadProject(
      id: 'p',
      name: 'Groups',
      components: [
        for (final (i, label) in labels.indexed)
          Component(id: 'c$i', designation: '-$label'),
      ],
      pages: [
        for (final (i, label) in labels.indexed)
          Sheet(id: 's$i', name: 'S', number: label),
      ],
    );
    final before = snapshot(['A', 'a', 'A', 'B', 'b', 'C']);
    final reversed = before.copyWith(
      components: before.components.reversed.toList(),
      pages: before.pages.reversed.toList(),
    );
    final exchanged = snapshot(['A', 'a', 'D', 'B', 'b', 'd']);
    for (final code in ['duplicate_designation', 'duplicate_sheet_number']) {
      expect(_counts(before, reversed, code), (0, 0, 3));
      expect(_counts(before, exchanged, code), (1, 1, 2));
    }
  });

  test('repairing an endpoint leaves invalid wire geometry unchanged', () {
    final wire = Wire(
      id: 'wire',
      from: _a,
      to: _c,
      waypoints: const [Vec2(0, ProjectLimits.maxCoordinate + 1)],
    );
    final before = terminalProject(
      const {'a': Vec2(100, 100), 'b': Vec2(300, 300)},
      wires: [wire],
    );
    final after = before.copyWith(
      pages: [
        before.pages.single.copyWith(wires: [wire.copyWith(to: _b)]),
      ],
    );
    expect(_counts(before, after, 'missing_device'), (0, 1, 0));
    expect(_counts(before, after, 'invalid_geometry'), (0, 0, 1));
  });

  test(
    'a skipped wiring check neither removes nor introduces port warnings',
    () {
      final valid = terminalProject(const {'a': Vec2(100, 100)});
      final invalid = valid.copyWith(
        pages: [valid.pages.single.copyWith(width: -1)],
      );
      expect(_counts(valid, invalid, 'unconnected_port'), (0, 0, 0));
      expect(_counts(invalid, valid, 'unconnected_port'), (0, 0, 0));
      expect(_counts(valid, invalid, 'invalid_geometry'), (1, 0, 0));
      expect(_counts(invalid, valid, 'invalid_geometry'), (0, 1, 0));
      expect(_counts(valid, invalid, 'unassigned_article'), (0, 0, 1));
      final checked = ProjectFindings(valid);
      final skipped = ProjectFindings(invalid);
      final filtered = ProjectFindings(
        invalid,
        diagnostics: validateProject(
          invalid,
        ).where((d) => d.severity == DiagnosticSeverity.warning),
      );
      expect(filtered.connectivity, ConnectivityCheck.skipped);
      expect(checked.connectivity, ConnectivityCheck.completed);
      expect(skipped.connectivity, ConnectivityCheck.skipped);
      expect(filtered.changesSince(checked).resolved, isEmpty);
      final bothSkipped = skipped.changesSince(skipped);
      expect(bothSkipped.beforeConnectivity, ConnectivityCheck.skipped);
      expect(bothSkipped.afterConnectivity, ConnectivityCheck.skipped);
      expect(bothSkipped.uncompared, isEmpty);
      expect(checked.changesSince(checked).uncompared, isEmpty);
    },
  );

  test(
    'only warnings from the skipped pass are set aside in either direction',
    () {
      final base = terminalProject(
        const {'a': Vec2(100, 100), 'b': Vec2(300, 300), 'c': Vec2(500, 300)},
        wires: [
          Wire(id: 'w1', from: _a, to: _b, waypoints: const [Vec2(100, 100)]),
          Wire(id: 'w2', from: _b, to: _a),
        ],
      );
      final other = Sheet(
        id: 'other',
        name: 'Other',
        number: '2',
        devices: [base.pages.single.devices.last.copyWith(id: 'copy')],
        continuations: const [
          ContinuationMarker(
            id: 'arrow',
            linkId: 'link',
            position: Vec2(200, 300),
          ),
        ],
      );
      final project = base.copyWith(
        pages: [...base.pages, other],
        continuationLinks: const [ContinuationLink(id: 'link', label: 'L')],
      );
      final checked = ProjectFindings(project);
      final skipped = ProjectFindings(
        project.copyWith(pages: [...base.pages, other.copyWith(width: -1)]),
      );
      for (final (before, after) in [(checked, skipped), (skipped, checked)]) {
        final delta = after.changesSince(before);
        expect(delta.beforeConnectivity, before.connectivity);
        expect(delta.afterConnectivity, after.connectivity);
        expect(
          delta.uncompared.map((f) => f.key.code),
          unorderedEquals([
            'no_route',
            'wire_waypoints_bypassed',
            'repeated_wiring_terminal',
            'unconnected_port',
            'unconnected_continuation',
            'orphan_continuation',
          ]),
        );
        expect(delta.uncompared.clear, throwsUnsupportedError);
        expect(
          delta.persisting.map((f) => f.key.code),
          contains('duplicate_connection'),
        );
        expect(
          [...delta.introduced, ...delta.resolved].map((f) => f.key.code),
          ['invalid_geometry'],
        );
      }
    },
  );

  test(
    'deleting the first of three wiring occurrences preserves one duplicate',
    () {
      const code = 'repeated_wiring_terminal';
      final initial = _repeated();
      final engine = ProjectEngine(initial)..execute([
        DeleteDevices('sheet', {'a'}),
      ]);
      final deleted = engine.project;
      expect(_counts(initial, deleted, code), (0, 1, 1));
      expect(engine.undo(), isTrue);
      final restored = engine.project;
      expect(_counts(deleted, restored, code), (1, 0, 1));
      expect(engine.redo(), isTrue);
      expect(_counts(restored, engine.project, code), (0, 1, 1));
    },
  );

  test(
    'deleting the first of three parallel wires preserves one duplicate',
    () {
      const code = 'duplicate_connection';
      final initial = terminalProject(
        const {'a': Vec2(100, 100), 'b': Vec2(300, 300)},
        wires: [
          Wire(id: 'w1', from: _a, to: _b),
          Wire(id: 'w2', from: _b, to: _a),
          Wire(id: 'w3', from: _a, to: _b),
        ],
      );
      final engine = ProjectEngine(initial)
        ..execute([const DeleteWire('sheet', 'w1')]);
      final deleted = engine.project;
      expect(_counts(initial, deleted, code), (0, 1, 1));
      expect(engine.undo(), isTrue);
      expect(_counts(deleted, engine.project, code), (1, 0, 1));
    },
  );

  test(
    'obstacle order changes the reported point but keeps the route issue',
    () {
      final initial = terminalProject(
        const {
          'a': Vec2(100, 100),
          'b': Vec2(300, 300),
          'left': Vec2(150, 200),
          'right': Vec2(220, 200),
        },
        wires: [
          Wire(
            id: 'w',
            from: _a,
            to: _b,
            waypoints: const [Vec2(100, 200), Vec2(300, 200)],
          ),
        ],
      );
      final sheet = initial.pages.single;
      final reversed = initial.copyWith(
        pages: [sheet.copyWith(devices: sheet.devices.reversed.toList())],
      );
      expect(_counts(initial, reversed, 'no_route'), (0, 0, 1));
      final change = ProjectFindings(
        reversed,
      ).changesSince(ProjectFindings(initial));
      expect(
        change.persisting.singleWhere((f) => f.key.code == 'no_route').position,
        const Vec2(220, 200),
      );
    },
  );

  test('invalid corners on one sheet have independent identities', () {
    EcadProject snapshot(Set<String> invalid) => EcadProject(
      id: 'p',
      name: 'Corners',
      pages: [
        Sheet(
          id: 's',
          name: 'S',
          number: '1',
          corners: [
            for (final id in ['a', 'b', 'c'])
              ConnectionCorner(
                id: id,
                position:
                    invalid.contains(id)
                        ? const Vec2(0, ProjectLimits.maxCoordinate + 1)
                        : const Vec2(100, 100),
              ),
          ],
        ),
      ],
    );
    final both = snapshot({'a', 'b'});
    final remaining = snapshot({'b'});
    final exchanged = snapshot({'b', 'c'});
    final delta = ProjectFindings(
      remaining,
    ).changesSince(ProjectFindings(both));
    expect(delta.resolved.single.key.relatedId, 'a');
    expect(delta.persisting.single.key.relatedId, 'b');
    expect(_counts(both, exchanged, 'invalid_geometry'), (1, 1, 1));
  });

  test(
    'every endpoint error follows the faulty reference across repairs and reversal',
    () {
      final random = Random(257);
      final base = terminalProject(const {'a': Vec2(100, 100)});
      final sheet = base.pages.single;
      final device = sheet.devices.single;
      ProjectFindings snapshot(WireEndpoint a, WireEndpoint b) {
        final project = base.copyWith(
          pages: [
            sheet.copyWith(
              devices: [
                device,
                for (final id in ['ref1', 'ref2'])
                  device.copyWith(id: id, mode: OccurrenceMode.reference),
              ],
              wires: [Wire(id: 'wire', from: a, to: b)],
            ),
          ],
        );
        return ProjectFindings(
          project,
          diagnostics: validateProject(project)..shuffle(random),
        );
      }

      const cases = <String, (WireEndpoint, WireEndpoint)>{
        'missing_device': (_b, _c),
        'invalid_port': (
          TerminalRef(deviceId: 'a', portId: 'bad1'),
          TerminalRef(deviceId: 'a', portId: 'bad2'),
        ),
        'reference_endpoint': (
          TerminalRef(deviceId: 'ref1', portId: 'top'),
          TerminalRef(deviceId: 'ref2', portId: 'top'),
        ),
        'invalid_corner_endpoint': (
          CornerRef(cornerId: 'corner', portId: 'a'),
          CornerRef(cornerId: 'corner', portId: 'b'),
        ),
        'missing_marker': (
          ContinuationRef(markerId: 'm1'),
          ContinuationRef(markerId: 'm2'),
        ),
      };
      for (final MapEntry(key: code, value: (a, b)) in cases.entries) {
        final both = snapshot(a, b);
        expect(snapshot(b, a).changesSince(both).introduced, isEmpty);
        for (final (fixed, left) in [(a, b), (b, a)]) {
          final next =
              random.nextBool() ? snapshot(_a, left) : snapshot(left, _a);
          final delta = next.changesSince(both);
          expect(delta.introduced, isEmpty);
          expect(delta.resolved.single.key.endpoint, fixed);
          final pending = delta.persisting.singleWhere(
            (f) => f.key.code == code,
          );
          expect(
            (pending.key.wireId, pending.key.endpoint, pending.key.ends),
            ('wire', left, null),
          );
        }
      }
    },
  );

  test(
    'random deletions leave the excess count independent of sheet and wire order',
    () {
      final random = Random(683);
      final source = _repeated();
      final wires = terminalProject(const {
        'a': Vec2(100, 100),
        'b': Vec2(300, 300),
      });
      for (var trial = 0; trial < 30; trial++) {
        final pages = source.pages.toList()..shuffle(random);
        final engine = ProjectEngine(source)
          ..execute([ReorderSheets(pages.map((s) => s.id).toList())]);
        const repeated = 'repeated_wiring_terminal';
        expect(_counts(source, engine.project, repeated), (0, 0, 2));
        final page = pages[random.nextInt(pages.length)];
        engine.execute([
          DeleteDevices(page.id, {page.devices.single.id}),
        ]);
        expect(_counts(source, engine.project, repeated), (0, 1, 1));

        final size = 2 + random.nextInt(8);
        final parallel = [
          for (var i = 0; i < size; i++)
            if (random.nextBool())
              Wire(id: 'w$i', from: _a, to: _b)
            else
              Wire(id: 'w$i', from: _b, to: _a),
        ]..shuffle(random);
        final before = wires.copyWith(
          pages: [wires.pages.single.copyWith(wires: parallel)],
        );
        final batch = ProjectEngine(before);
        final removed = 1 + random.nextInt(size - 1);
        batch.execute([
          for (final w in parallel.take(removed)) DeleteWire('sheet', w.id),
        ]);
        expect(_counts(before, batch.project, 'duplicate_connection'), (
          0,
          removed,
          size - removed - 1,
        ));
      }
    },
  );

  test('shuffled corner repairs agree with a scan of out-of-range points', () {
    final random = Random(912);
    final base = terminalProject(const {});
    final ids = ['a', 'b', 'c', 'd'];
    ProjectFindings snapshot(Set<String> bad) {
      final project = base.copyWith(
        pages: [
          base.pages.single.copyWith(
            width: 0,
            corners: [
              for (final id in ids)
                ConnectionCorner(
                  id: id,
                  position: Vec2(
                    random.nextDouble(),
                    bad.contains(id) ? -ProjectLimits.maxCoordinate - 1 : 100,
                  ),
                ),
            ]..shuffle(random),
          ),
        ],
      );
      return ProjectFindings(
        project,
        diagnostics: validateProject(project)..shuffle(random),
      );
    }

    for (var i = 0; i < 40; i++) {
      ids.shuffle(random);
      final before = {ids.first, ids.last};
      final after = {ids.first, if (random.nextBool()) ids[1]};
      final change = snapshot(after).changesSince(snapshot(before));
      expect(
        change.introduced.map((f) => f.key.relatedId),
        unorderedEquals(after.difference(before)),
      );
      expect(
        change.resolved.map((f) => f.key.relatedId),
        unorderedEquals(before.difference(after)),
      );
      expect(
        change.persisting.map((f) => f.key.relatedId),
        unorderedEquals([null, ids.first]),
      );
    }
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

  test('duplicate sheet and component IDs retain all local conflicts', () {
    final before = EcadProject(
      id: 'p',
      name: 'Conflicts',
      frameTemplates: [FrameTemplates.builtin, FrameTemplates.builtin],
      pages: [
        for (final name in ['a', 'b'])
          Sheet(
            id: 's',
            name: name,
            number: name,
            corners: [
              ConnectionCorner(
                id: 'corner-$name',
                position: const Vec2(0, ProjectLimits.maxCoordinate + 1),
              ),
            ],
          ),
      ],
      components: [
        for (final label in ['a', 'b'])
          Component(
            id: 'component',
            designation: '-$label',
            electrical: ElectricalModel(
              terminals: [
                for (var i = 0; i < 2; i++)
                  ComponentTerminal(id: '$label$i', designation: label),
              ],
            ),
          ),
      ],
    );
    final after = before.copyWith(
      pages: before.pages.reversed.toList(),
      components: before.components.reversed.toList(),
    );
    final delta = ProjectFindings(after).changesSince(ProjectFindings(before));
    expect(delta.introduced, isEmpty);
    expect(delta.resolved, isEmpty);
    Iterable<FindingKey> keys(String code) =>
        delta.persisting.map((f) => f.key).where((k) => k.code == code);
    expect(
      keys('duplicate_id').map((k) => k.duplicateValue ?? k.relatedId),
      unorderedEquals(['s', 'component', FrameTemplates.builtinId]),
    );
    expect(
      keys('duplicate_terminal_designation').map((k) => k.duplicateValue),
      unorderedEquals(['a', 'b']),
    );
    expect(
      keys('invalid_geometry').map((k) => k.relatedId),
      unorderedEquals(['corner-a', 'corner-b']),
    );
  });

  test('changing a repeated value replaces only its own conflict', () {
    EcadProject snapshot(String repeated) {
      final labels = ['A', 'B', 'C', 'a', repeated];
      return EcadProject(
        id: 'p',
        name: 'Conflicts',
        pages: [
          Sheet(
            id: 's',
            name: 'S',
            number: '1',
            corners: [
              for (final label in labels)
                ConnectionCorner(id: label.toLowerCase(), position: Vec2.zero),
            ],
          ),
        ],
        continuationLinks: [
          for (final (i, label) in labels.indexed)
            ContinuationLink(id: 'l$i', label: label),
        ],
        terminalStrips: [
          for (final (i, label) in labels.indexed)
            TerminalStrip(
              id: 'strip$i',
              reference: ComponentReference(localDesignation: label),
            ),
        ],
        components: [
          Component(
            id: 'component',
            designation: '-K1',
            electrical: ElectricalModel(
              terminals: [
                for (final (i, label) in labels.indexed)
                  ComponentTerminal(id: 't$i', designation: label),
              ],
            ),
          ),
        ],
      );
    }

    final before = snapshot('b');
    final after = snapshot('c');
    for (final code in [
      'duplicate_id',
      'duplicate_link_label',
      'duplicate_designation',
      'duplicate_terminal_designation',
    ]) {
      expect(_counts(before, after, code), (1, 1, 1), reason: code);
    }
  });

  test(
    'wire errors use the same local occurrence as validation when IDs collide',
    () {
      final base = terminalProject(const {'a': Vec2(100, 100)});
      final page = base.pages.single;
      final device = page.devices.single;
      final invalid = base.copyWith(
        pages: [
          page.copyWith(
            devices: [device, device.copyWith(mode: OccurrenceMode.reference)],
            wires: [
              Wire(id: 'wire', from: _a, to: _b),
              Wire(id: 'wire', from: _c, to: _c),
            ],
          ),
        ],
      );
      final items = ProjectFindings(invalid).items;
      FindingKey key(String code) =>
          items.singleWhere((f) => f.key.code == code).key;
      expect(key('reference_endpoint').endpoint, _a);
      final ends = key('same_endpoint').ends!;
      expect((ends.$1.ref, ends.$2.ref), (_c, _c));
    },
  );

  test(
    'random broken references, absent sheets and reused IDs agree with a raw scan',
    () {
      final random = Random(541);
      const peers = <WireEndpoint>[
        _b,
        _c,
        ContinuationRef(markerId: 'absent'),
        CornerRef(cornerId: 'absent', portId: 'a'),
        CornerRef(cornerId: 'a', portId: 'bottom'),
      ];
      Wire wire() {
        final peer = peers[random.nextInt(peers.length)];
        final reverse = random.nextBool();
        return Wire(
          id: 'w${random.nextInt(6)}',
          from: reverse ? peer : _a,
          to: reverse ? _a : peer,
          waypoints: [
            if (random.nextBool())
              const Vec2(0, -ProjectLimits.maxCoordinate - 1),
          ],
        );
      }

      EcadProject snapshot() => EcadProject(
        id: 'p',
        name: 'Broken references',
        pages: [
          for (var i = 0; i < 4; i++)
            if (random.nextBool())
              Sheet(
                id: 's$i',
                name: 'S',
                number: '$i',
                wires: List.generate(1 + random.nextInt(6), (_) => wire()),
              ),
        ]..shuffle(random),
      );

      List<_Issue> scan(EcadProject project) {
        final issues = <_Issue>[];
        if (project.pages.isEmpty) {
          issues.add(('invalid_page_count', null, null));
        }
        final seen = <String>{};
        for (final page in project.pages) {
          final peers = <WireEndpoint>{};
          for (final w in page.wires) {
            if (!seen.add(w.id)) issues.add(('duplicate_id', null, w.id));
            if (w.waypoints.isNotEmpty) {
              issues.add(('invalid_geometry', w.id, null));
            }
            final peer = w.from == _a ? w.to : w.from;
            if (!peers.add(peer)) {
              issues.add(('duplicate_connection', page.id, peer));
            }
            for (final ref in [w.from, w.to]) {
              final code = switch (ref) {
                TerminalRef() => 'missing_device',
                ContinuationRef() => 'missing_marker',
                CornerRef() => 'invalid_corner_endpoint',
              };
              issues.add((code, w.id, ref));
            }
          }
        }
        return issues;
      }

      _Issue key(ProjectFinding f) {
        final k = f.key;
        if (k.code == 'duplicate_connection') {
          final (a, b) = k.ends!;
          return (k.code, k.sheetId, a.ref == _a ? b.ref : a.ref);
        }
        return (k.code, k.wireId, k.endpoint ?? k.duplicateValue);
      }

      ProjectFindings findings(EcadProject p) =>
          ProjectFindings(p, diagnostics: validateProject(p)..shuffle(random));
      var before = snapshot();
      for (var i = 0; i < 80; i++) {
        final after = snapshot();
        final remaining = scan(before);
        final common = <_Issue>[], added = <_Issue>[];
        for (final issue in scan(after)) {
          (remaining.remove(issue) ? common : added).add(issue);
        }
        final delta = findings(after).changesSince(findings(before));
        expect(delta.introduced.map(key), unorderedEquals(added));
        expect(delta.resolved.map(key), unorderedEquals(remaining));
        expect(delta.persisting.map(key), unorderedEquals(common));
        expect(delta.beforeConnectivity, ConnectivityCheck.skipped);
        expect(delta.afterConnectivity, ConnectivityCheck.skipped);
        expect(delta.uncompared, isEmpty);
        before = after;
      }
    },
  );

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
