// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';

const _a = TerminalRef(deviceId: 'a', portId: 'bottom');
const _b = TerminalRef(deviceId: 'b', portId: 'top');
const _c = TerminalRef(deviceId: 'c', portId: 'top');

FindingDelta _expectIncomparable(
  EcadProject before,
  EcadProject after, {
  FindingComparisonFailure reason = FindingComparisonFailure.invalidBoth,
  Iterable<Diagnostic>? beforeSelection,
  Iterable<Diagnostic>? afterSelection,
}) {
  final old = ProjectFindings(before, diagnostics: beforeSelection);
  final current = ProjectFindings(after, diagnostics: afterSelection);
  final delta = current.changesSince(old);
  expect(delta.comparable, isFalse);
  expect(delta.reason, reason);
  expect(
    (delta.projectId, delta.beforeRevision, delta.afterRevision),
    (after.id, before.revision, after.revision),
  );
  expect(delta.introduced, isEmpty);
  expect(delta.resolved, isEmpty);
  expect(delta.persisting, isEmpty);
  final validation = validateProject(after);
  expect(
    delta.structuralErrors,
    orderedEquals(
      validation.where((d) => d.severity == DiagnosticSeverity.error),
    ),
  );
  for (final (side, expected) in [
    (FindingSide.before, validateProject(before)),
    (
      FindingSide.after,
      validation.where((d) => d.severity != DiagnosticSeverity.error),
    ),
  ]) {
    expect(
      delta.uncompared.where((f) => f.side == side).map((f) => f.diagnostic),
      orderedEquals(expected),
    );
  }
  return delta;
}

(int, int, int) _counts(EcadProject before, EcadProject after, String code) {
  final delta = ProjectFindings(after).changesSince(ProjectFindings(before));
  expect(delta.comparable, isTrue);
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
  test('cached sheets track component edits and wiring on other sheets', () {
    final original = _repeated();
    final engine = ProjectEngine(original);
    final first = ProjectFindings(original);
    expect(
      first.items.where((f) => f.key.code == 'repeated_wiring_terminal'),
      hasLength(2),
    );
    final part = original.components.single;
    final terminal = part.terminal!;
    engine.execute([
      UpdateComponent(
        part.copyWith(
          terminal: terminal.copyWith(
            connectionPoints: {...terminal.connectionPoints, 'bottom': '9'},
          ),
        ),
      ),
    ]);
    final updated = engine.project;
    expect(updated.pages.first, same(original.pages.first));
    final after = ProjectFindings(updated);
    expect(
      after.diagnostics
          .firstWhere((d) => d.code == 'unconnected_port')
          .portLabel,
      '9',
    );
    expect(after.changesSince(first).introduced, isEmpty);
    engine.execute([DeleteSheet(original.pages.first.id)]);
    final remaining = ProjectFindings(engine.project);
    expect(
      remaining.items
          .singleWhere((f) => f.key.code == 'unconnected_port')
          .deviceId,
      'b',
    );
    expect(
      remaining.items.where((f) => f.key.code == 'repeated_wiring_terminal'),
      hasLength(1),
    );
  });

  test('findings follow sheet order and stable keys within each sheet', () {
    final demo = DemoProject.create();
    final sheet = demo.pages.first;
    final wire = sheet.wires.single;
    final coil = sheet.devices.single;
    final copies = sheet.copyWith(
      wires: [
        wire,
        wire.copyWith(id: 'copy_b', from: wire.to, to: wire.from),
        wire.copyWith(id: 'copy_a'),
      ],
      devices: [
        coil,
        coil.copyWith(id: 'second', position: const Vec2(400, 310)),
        coil.copyWith(id: 'another', position: const Vec2(600, 310)),
      ],
      continuations: [
        ...sheet.continuations,
        for (final id in ['z', 'a'])
          ContinuationMarker(
            id: id,
            linkId: 'link_signal',
            position: const Vec2(930, 560),
          ),
      ],
    );
    final original = demo.copyWith(pages: [copies, ...demo.pages.skip(1)]);
    final shuffled = original.copyWith(
      pages: [
        copies.copyWith(
          devices: copies.devices.reversed.toList(),
          continuations: copies.continuations.reversed.toList(),
          wires: copies.wires.reversed.toList(),
        ),
        ...demo.pages.skip(1),
      ],
    );
    final before = ProjectFindings(original), after = ProjectFindings(shuffled);
    expect(before.isValid, isTrue);
    expect(
      after.diagnostics.map((d) => d.toJson()),
      before.diagnostics.map((d) => d.toJson()),
    );
    expect(after.items.map((f) => f.key), before.items.map((f) => f.key));
    expect(after.changesSince(before).persisting, after.items);
    final diagnostics = after.diagnostics.where((d) => d.sheetId == sheet.id);
    final findings = after.items.where((f) => f.sheetId == sheet.id);
    expect(diagnostics.map((d) => d.code), findings.map((f) => f.key.code));
    final codes = findings.map((f) => f.key.code).toList();
    expect(codes, [...codes]..sort());
    final queries = ProjectQueries(shuffled);
    final duplicates = queries.findings(code: 'duplicate_connection').items;
    expect(duplicates.map((f) => f.wireId), ['copy_b', 'wire_coil']);
    expect(duplicates.first.key, duplicates.last.key);
    expect(
      queries
          .findings(
            code: 'duplicate_connection',
            window: const QueryWindow(offset: 1, limit: 1),
          )
          .items
          .single,
      duplicates.last,
    );
    expect(
      queries
          .findings(code: 'repeated_wiring_terminal')
          .items
          .map((f) => f.deviceId),
      ['dev_coil', 'second', 'dev_coil', 'second'],
    );
    expect(
      queries
          .findings(code: 'unconnected_port', sheetId: sheet.id)
          .items
          .single
          .deviceId,
      'another',
    );
    expect(
      queries
          .findings(code: 'unconnected_continuation')
          .items
          .map((f) => f.key.markerId),
      ['a', 'marker_pe', 'z'],
    );
    for (final p in [
      original,
      original.copyWith(pages: original.pages.reversed.toList()),
    ]) {
      expect(
        ProjectFindings(
          p,
        ).items.map((f) => f.sheetId).nonNulls.toSet().toList(),
        p.pages.where((s) => s.devices.isNotEmpty).map((s) => s.id),
      );
    }
  });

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
    expect(delta.comparable, isTrue);
    expect(delta.reason, isNull);
    expect(delta.structuralErrors, isEmpty);
    expect(delta.uncompared, isEmpty);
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
    // Routes may detour around bodies, but never past an anchor inside one.
    final project = terminalProject(
      const {
        'a': Vec2(100, 100),
        'b': Vec2(300, 300),
        'c': Vec2(500, 300),
        'block': Vec2(150, 200),
      },
      wires: [
        Wire(id: 'route', from: _a, to: _b, waypoints: const [Vec2(150, 200)]),
      ],
    );
    const anchor = Vec2(220, 200);
    EcadProject edited(Map<String, Vec2> moves, {TerminalRef to = _b}) {
      final sheet = project.pages.single;
      return project.copyWith(
        pages: [
          sheet.copyWith(
            devices: [
              for (final device in sheet.devices)
                device.copyWith(position: moves[device.id] ?? device.position),
            ],
            wires: [
              sheet.wires.single.copyWith(to: to, waypoints: const [anchor]),
            ],
          ),
        ],
      );
    }

    final moved = ProjectFindings(edited(const {'block': anchor}));
    final delta = moved.changesSince(ProjectFindings(project));
    expect(delta.introduced, isEmpty);
    expect(delta.resolved, isEmpty);
    final issue = delta.persisting.singleWhere((f) => f.key.code == 'no_route');
    expect((issue.key.wireId, issue.position), ('route', anchor));
    expect(issue.key.relatedId, isNull);
    final replaced = ProjectFindings(
      edited(const {'block': Vec2(200, 400), 'c': anchor}),
    ).changesSince(moved);
    expect(replaced.introduced, isEmpty);
    expect(replaced.resolved, isEmpty);
    expect(
      replaced.persisting.singleWhere((f) => f.key.code == 'no_route').key,
      issue.key,
    );
    final change = ProjectFindings(
      edited(const {'block': anchor}, to: _c),
    ).changesSince(moved);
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

  test(
    'parallel connections with missing ends on two sheets are incomparable',
    () {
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
      final after = before.copyWith(
        pages: [sheet('left', 1), sheet('right', 2)],
      );
      final delta = _expectIncomparable(before, after);
      expect(
        delta.uncompared.where(
          (f) => f.diagnostic.code == 'duplicate_connection',
        ),
        hasLength(2),
      );
    },
  );

  test('duplicate main functions prevent comparison across sheet orders', () {
    final base = _repeated();
    final pages = [
      for (final page in base.pages)
        page.copyWith(
          devices: [page.devices.single.copyWith(isMainFunction: true)],
        ),
    ];
    final before = base.copyWith(pages: pages);
    final after = base.copyWith(pages: pages.reversed.toList());
    _expectIncomparable(before, after);
    _expectIncomparable(before, base.copyWith(pages: pages.sublist(1)));
  });

  test('duplicate designations and sheet numbers prevent comparison', () {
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
    _expectIncomparable(before, reversed);
    _expectIncomparable(before, exchanged);
  });

  test('a repaired end with an invalid waypoint still prevents comparison', () {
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
    final delta = _expectIncomparable(before, after);
    expect(delta.structuralErrors.single.code, 'invalid_geometry');
    expect(delta.structuralErrors.single.wireId, 'wire');
  });

  test(
    'swapping broken wires with a shared ID across sheets is incomparable',
    () {
      final self = Wire(
        id: 'shared',
        from: _a,
        to: _a,
        waypoints: const [Vec2(0, ProjectLimits.maxCoordinate + 1)],
      );
      final other = Wire(id: self.id, from: _b, to: _a);
      Sheet page(String id, Wire wire) =>
          Sheet(id: id, name: id, number: id, wires: [wire]);
      final before = EcadProject(
        id: 'p',
        name: 'Wires',
        pages: [page('left', self), page('right', other)],
      );
      final after = before.copyWith(
        pages: [page('right', self), page('left', other)],
      );
      for (final (old, next) in [(before, after), (after, before)]) {
        final delta = _expectIncomparable(old, next);
        expect(
          delta.structuralErrors
              .singleWhere((d) => d.code == 'invalid_geometry')
              .sheetId,
          next.pages.first.id,
        );
        expect(
          delta.structuralErrors.where((d) => d.code == 'missing_device'),
          hasLength(4),
        );
      }
    },
  );

  test('adding a missing corner leaves the remaining errors unclassified', () {
    const corner = CornerRef(cornerId: 'corner', portId: 'a');
    const marker = ContinuationRef(markerId: 'absent');
    final page = Sheet(
      id: 's',
      name: 'S',
      number: '1',
      wires: [
        Wire(id: 'w1', from: corner, to: marker),
        Wire(id: 'w2', from: marker, to: corner),
        Wire(id: 'w3', from: corner, to: corner),
      ],
    );
    final before = EcadProject(id: 'p', name: 'References', pages: [page]);
    final after = before.copyWith(
      pages: [
        page.copyWith(
          corners: const [
            ConnectionCorner(id: 'corner', position: Vec2(20, 20)),
          ],
        ),
      ],
    );
    final delta = _expectIncomparable(before, after);
    expect(delta.structuralErrors.map((d) => d.code), [
      'missing_marker',
      'missing_marker',
      'same_endpoint',
    ]);
    expect(
      delta.uncompared.where(
        (f) => f.diagnostic.code == 'duplicate_connection',
      ),
      hasLength(2),
    );
  });

  test('reordering a procurement cycle preserves the raw error', () {
    Component included(String id, String parent) => Component(
      id: id,
      designation: '-$id',
      procurement: Procurement(
        source: ProcurementSource.included,
        includedInComponentId: parent,
      ),
    );
    final before = terminalProject(
      const {},
    ).copyWith(components: [included('a', 'b'), included('b', 'a')]);
    final after = before.copyWith(
      components: before.components.reversed.toList(),
    );
    final delta = _expectIncomparable(before, after);
    expect(delta.structuralErrors.single.code, 'procurement_cycle');
    expect(delta.structuralErrors.single.componentId, 'b');
  });

  test(
    'frame validation can stop before checking for duplicate template IDs',
    () {
      final page = Sheet(id: 's', name: 'S', number: '1');
      final before = EcadProject(
        id: 'p',
        name: 'Frames',
        pages: [page, page.copyWith(number: '2')],
      );
      final frame = FrameTemplates.builtin;
      final after = before.copyWith(
        frameTemplates: [frame.copyWith(name: ''), frame, frame],
      );
      final delta = _expectIncomparable(before, after);
      expect(
        delta.structuralErrors.where((d) => d.code == 'duplicate_id'),
        hasLength(1),
      );
    },
  );

  test('early validation exit leaves all old warnings uncompared', () {
    final valid = terminalProject(const {'a': Vec2(100, 100)});
    final part = valid.components.single;
    final model = part.electrical!;
    final invalid = valid.copyWith(
      revision: 1,
      components: [
        part.copyWith(
          electrical: model.copyWith(
            terminals: List.filled(257, model.terminals.single),
          ),
        ),
      ],
    );
    final delta = _expectIncomparable(
      valid,
      invalid,
      reason: FindingComparisonFailure.invalidAfter,
    );
    expect(delta.structuralErrors.single.code, 'limit_exceeded');
    expect(
      delta.uncompared.map((f) => f.diagnostic.code),
      unorderedEquals(['unassigned_article', 'unconnected_port']),
    );
  });

  test('validation errors survive filtering and are separated by snapshot', () {
    final valid = terminalProject(const {'a': Vec2(100, 100)});
    final invalid = valid.copyWith(
      pages: [valid.pages.single.copyWith(width: -1)],
    );
    final filtered = validateProject(
      invalid,
    ).where((d) => d.severity == DiagnosticSeverity.warning);
    final broken = _expectIncomparable(
      valid,
      invalid,
      reason: FindingComparisonFailure.invalidAfter,
      afterSelection: filtered,
    );
    expect(broken.structuralErrors.single.code, 'invalid_geometry');
    expect(broken.structuralErrors.clear, throwsUnsupportedError);
    expect(broken.uncompared.clear, throwsUnsupportedError);
    final repaired = _expectIncomparable(
      invalid,
      valid,
      reason: FindingComparisonFailure.invalidBefore,
      beforeSelection: filtered,
    );
    expect(repaired.structuralErrors, isEmpty);
    expect(
      repaired.uncompared
          .where((f) => f.diagnostic.severity == DiagnosticSeverity.error)
          .single
          .side,
      FindingSide.before,
    );
    _expectIncomparable(invalid, invalid, afterSelection: const []);
    expect(_counts(valid, valid.copyWith(revision: 1), 'unconnected_port'), (
      0,
      0,
      1,
    ));
  });

  test('a damaged project ID does not prevent returning structural errors', () {
    final valid = terminalProject(const {});
    final invalid = valid.copyWith(id: '');
    final snapshot = ProjectFindings(invalid);
    expect(snapshot.isValid, isFalse);
    expect(snapshot.items, isEmpty);
    expect(snapshot.diagnostics.clear, throwsUnsupportedError);
    final delta = _expectIncomparable(
      valid,
      invalid,
      reason: FindingComparisonFailure.invalidAfter,
    );
    expect(delta.structuralErrors.single.code, 'invalid_id');
    _expectIncomparable(
      invalid,
      valid,
      reason: FindingComparisonFailure.invalidBefore,
    );
  });

  test(
    'all warning types remain uncompared when either snapshot is invalid',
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
      final broken = project.copyWith(
        pages: [...base.pages, other.copyWith(width: -1)],
      );
      final delta = _expectIncomparable(
        project,
        broken,
        reason: FindingComparisonFailure.invalidAfter,
      );
      expect(
        delta.uncompared.map((f) => f.diagnostic.code),
        containsAll([
          'no_route',
          'wire_waypoints_bypassed',
          'repeated_wiring_terminal',
          'unconnected_port',
          'unconnected_continuation',
          'orphan_continuation',
          'unassigned_article',
          'duplicate_connection',
        ]),
      );
      _expectIncomparable(
        broken,
        project,
        reason: FindingComparisonFailure.invalidBefore,
      );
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

  test('obstacle order keeps the route issue at the first blocking body', () {
    final initial = terminalProject(
      const {
        'a': Vec2(100, 100),
        'b': Vec2(300, 300),
        'left': Vec2(150, 200),
        'right': Vec2(220, 200),
      },
      wires: [
        Wire(id: 'w', from: _a, to: _b, waypoints: const [Vec2(220, 200)]),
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
      const Vec2(150, 200),
    );
  });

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

  test('collision enumeration yields before reaching the pair limit', () {
    final project = denseMountingProject();
    final overlaps = validateProject(
      project,
    ).where((d) => d.code == 'mounting_overlap');
    final findings = ProjectFindings(project, diagnostics: overlaps);
    var checkpoints = 0;
    expect(() {
      for (final _ in findings.prepareItems()) {
        checkpoints++;
      }
    }, throwsA(isA<OverlapLimitExceeded>()));
    expect(checkpoints, greaterThan(100));
    expect(() => findings.items, throwsA(isA<OverlapLimitExceeded>()));
  });

  test(
    'collision keys follow both component IDs regardless of sweep order',
    () {
      final source = denseMountingProject();
      final plate = source.mountingLayouts.single;
      final placements = plate.placements.take(40).toList().reversed.toList();
      final project = source.copyWith(
        mountingLayouts: [plate.copyWith(placements: placements)],
      );
      final ids = placements.map((p) => p.componentId).toList()..sort();
      final findings = ProjectFindings(project);
      expect(
        findings.items
            .where((item) => item.key.code == 'mounting_overlap')
            .map((item) => (item.key.componentId, item.key.relatedId)),
        [
          for (final (i, id) in ids.indexed)
            for (final other in ids.skip(i + 1)) (id, other),
        ],
      );
    },
  );

  test('the overlap limit is inclusive and never returns a partial list', () {
    final source = denseMountingProject();
    final plate = source.mountingLayouts.single;
    ProjectFindings count(int touching) {
      // 447 mutually overlapping boxes give 99,681 pairs. The last box touches only one group.
      final placements = [
        for (var i = 0; i < 448; i++)
          plate.placements[i].copyWith(
            centerMm: Vec2(
              i == 447
                  ? 4
                  : i < touching
                  ? 8
                  : 12,
              10,
            ),
          ),
      ];
      final project = source.copyWith(
        mountingLayouts: [plate.copyWith(placements: placements)],
      );
      return ProjectFindings(
        project,
        diagnostics: validateProject(
          project,
        ).where((d) => d.code == 'mounting_overlap'),
      );
    }

    expect(count(319).items.length, ProjectFindings.maxOverlapPairs);
    expect(() => count(320).items, throwsA(isA<OverlapLimitExceeded>()));
  });

  test('dense surfaces fail explicitly before exhausting memory', () {
    final project = denseMountingProject();
    final invalid = project.copyWith(name: '');
    _expectIncomparable(
      project,
      invalid,
      reason: FindingComparisonFailure.invalidAfter,
    );
    _expectIncomparable(
      invalid,
      project,
      reason: FindingComparisonFailure.invalidBefore,
    );
    expect(
      () => ProjectFindings(project).changesSince(ProjectFindings(project)),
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

  test(
    'random valid histories preserve terminal groups across moves, deletion and undo',
    () {
      final random = Random(2719);
      final base = terminalProject(const {
        'a': Vec2(100, 100),
        'b': Vec2(300, 300),
      });
      final source = base.pages.single;
      final initial = base.copyWith(
        pages: [
          for (var i = 0; i < 8; i++)
            source.copyWith(
              id: 's$i',
              number: '$i',
              devices: [source.devices[i % 2].copyWith(id: 'd$i')],
            ),
        ],
      );

      List<(String, String)> scan(EcadProject project) {
        final counts = <String, int>{};
        for (final page in project.pages) {
          for (final device in page.devices) {
            final id = (device.symbol as TerminalSymbolSpec).terminalId;
            counts[id] = (counts[id] ?? 0) + 1;
          }
        }
        return [
          for (final c in project.components) ('unassigned_article', c.id),
          for (final entry in counts.entries) ...[
            ('unconnected_port', entry.key),
            for (var i = 1; i < entry.value; i++)
              ('repeated_wiring_terminal', entry.key),
          ],
        ];
      }

      Iterable<(String, String)> keys(List<ProjectFinding> findings) => findings
          .map((f) => (f.key.code, f.key.terminalId ?? f.key.componentId!));
      ProjectFindings findings(EcadProject project) => ProjectFindings(
        project,
        diagnostics: validateProject(project)..shuffle(random),
      );
      for (var trial = 0; trial < 30; trial++) {
        final engine = ProjectEngine(initial);
        var previous = initial;
        void verify() {
          final current = engine.project;
          final delta = findings(current).changesSince(findings(previous));
          expect(delta.comparable, isTrue);
          expect(delta.uncompared, isEmpty);
          final removed = scan(previous);
          final added = <(String, String)>[], common = <(String, String)>[];
          for (final issue in scan(current)) {
            (removed.remove(issue) ? common : added).add(issue);
          }
          expect(keys(delta.introduced), unorderedEquals(added));
          expect(keys(delta.resolved), unorderedEquals(removed));
          expect(keys(delta.persisting), unorderedEquals(common));
          previous = current;
        }

        final pages = initial.pages.toList()..shuffle(random);
        engine.execute([ReorderSheets(pages.map((s) => s.id).toList())]);
        verify();
        final page = pages[random.nextInt(pages.length)];
        engine.execute([
          MoveDevices(page.id, {
            page.devices.single.id: Vec2(50 + random.nextDouble() * 600, 200),
          }),
        ]);
        verify();
        engine.execute([
          for (final sheet in pages.take(1 + random.nextInt(pages.length)))
            DeleteDevices(sheet.id, {sheet.devices.single.id}),
        ]);
        verify();
        expect(engine.undo(), isTrue);
        verify();
        expect(engine.redo(), isTrue);
        verify();
      }
    },
  );

  test(
    'random broken references, absent sheets and reused IDs are incomparable',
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

      final valid = _repeated().copyWith(id: 'p');
      var before = snapshot();
      for (var i = 0; i < 80; i++) {
        final after = snapshot();
        _expectIncomparable(
          before,
          after,
          beforeSelection: validateProject(before)..shuffle(random),
          afterSelection: validateProject(after)..shuffle(random),
        );
        _expectIncomparable(
          valid,
          after,
          reason: FindingComparisonFailure.invalidAfter,
          afterSelection: const [],
        );
        _expectIncomparable(
          after,
          valid,
          reason: FindingComparisonFailure.invalidBefore,
          beforeSelection: const [],
        );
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
