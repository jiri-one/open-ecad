// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'single_line_fixture.dart';

LineComparison _compare(EcadProject project, String view) =>
    LineComparison.prepare(project, view).last!;

EcadProject _feeder(bool single) {
  final base = feederViews(single: single, multi: !single, branch: true);
  return SingleLineIndex(base).preview(base.pages.single.id).result;
}

typedef _Pair = (ElectricalNode, ElectricalNode);

Iterable<_Pair> _poles(
  ProjectResolver resolver,
  Sheet sheet,
  LineEnds line,
) sync* {
  List<ElectricalNode> terminals(TerminalRef anchor) {
    final device = sheet.deviceById(anchor.deviceId)!;
    return [
      for (final p in resolver.ports(device))
        if (device.pinLabelId(p.ref.portId) == anchor.portId) p.node,
    ];
  }

  final left = terminals(line.from), right = terminals(line.to);
  expect(left.length, right.length);
  expect(left, isNotEmpty);
  for (var i = 0; i < left.length; i++) {
    yield (left[i], right[i]);
  }
}

Set<_Pair> _connected(
  EcadProject project,
  Sheet sheet, {
  Set<String> omit = const {},
}) {
  final resolver = ProjectResolver(project);
  final edges = <ElectricalNode, Set<ElectricalNode>>{};
  for (final line in [
    for (final w in resolver.wires(sheet))
      LineEnds(w.from as TerminalRef, w.to as TerminalRef),
    for (final g in sheet.graphics)
      if (!omit.contains(g.id) && g.lineEnds != null) g.lineEnds!,
  ]) {
    for (final (a, b) in _poles(resolver, sheet, line)) {
      (edges[a] ??= {}).add(b);
      (edges[b] ??= {}).add(a);
    }
  }
  final pairs = <_Pair>{};
  for (final seed in edges.keys) {
    final seen = {seed};
    final pending = [seed];
    while (pending.isNotEmpty) {
      for (final next in edges[pending.removeLast()]!) {
        if (seen.add(next)) {
          pairs.add((seed, next));
          pending.add(next);
        }
      }
    }
  }
  return pairs;
}

LineComparison _check(
  EcadProject project,
  String viewId,
  String sourceId,
  String reason,
) {
  final diff = _compare(project, viewId);
  expect(diff.source.id, sourceId, reason: reason);
  final view = project.sheetById(viewId)!;
  final resolver = ProjectResolver(project);
  final expected = _connected(project, project.sheetById(sourceId)!);
  final conflicts = {
    for (final issue in diff.issues)
      if (issue.code == 'connector_conflict') issue.graphicId!: issue,
  };
  for (final g in view.graphics) {
    final line = g.lineEnds!;
    for (final pair in _poles(resolver, view, line)) {
      if (expected.contains(pair)) continue;
      final issue = conflicts[g.id];
      expect(
        issue?.before?.toJson(),
        line.toJson(),
        reason:
            '$reason, line ${g.id}, ${pair.$1.componentId}–${pair.$2.componentId}',
      );
      expect(issue!.sheetId, view.id, reason: reason);
    }
  }
  // Removing the reported lines must break every indirect path across source nets too.
  expect(
    _connected(
      project,
      view,
      omit: conflicts.keys.toSet(),
    ).difference(expected),
    isEmpty,
    reason: reason,
  );
  return diff;
}

LineComparison _exercise(
  ProjectEngine engine,
  String viewId,
  String sourceId,
  String reason,
) {
  final before = engine.project;
  final original = _connected(before, before.sheetById(viewId)!);
  final expected = _connected(before, before.sheetById(sourceId)!);
  var plan = _check(before, viewId, sourceId, '$reason, reordered');
  if (engine.undoHistory.isNotEmpty) {
    expect(engine.undo(), isTrue);
    _check(engine.project, viewId, sourceId, '$reason, undo reorder');
    expect(engine.redo(), isTrue);
    expect(engine.project.sameContent(before), isTrue);
    plan = _check(engine.project, viewId, sourceId, '$reason, redo reorder');
  }
  if (plan.canRefresh) {
    plan.preview().apply(engine);
    final after = engine.project;
    _check(after, viewId, sourceId, '$reason, refreshed');
    expect(engine.undo(), isTrue);
    expect(engine.project.sameContent(before), isTrue);
    _check(engine.project, viewId, sourceId, '$reason, undo');
    expect(engine.redo(), isTrue);
    expect(engine.project.sameContent(after), isTrue);
    _check(engine.project, viewId, sourceId, '$reason, redo');
  }
  final saved = engine.project;
  final actual = _connected(saved, saved.sheetById(viewId)!);
  expect(
    actual.difference(original).difference(expected),
    isEmpty,
    reason: reason,
  );
  return plan;
}

void main() {
  for (final single in [false, true]) {
    test(
      'source ID, phase ordering and history under generated edits, single=$single',
      () {
        final linked = _feeder(single);
        final source = linked.pages.first;
        final overview = linked.pages.singleWhere(
          (s) => s.lineSourceId == source.id,
        );
        final decoy = Sheet(
          id: 'decoy',
          number: '99',
          name: source.name,
          type: source.type,
        );
        final random = Random(single ? 6867 : 3347);
        final count = single ? 1 : 3;
        var refreshed = 0;
        for (var round = 0; round < 63; round++) {
          final swapped = !single && round % 3 == 0;
          final drop = round % 4;
          final feed = round % 2;
          final local = overview.copyWith(
            devices: [
              ...overview.devices,
              if (round % 3 == 1)
                overview.devices.first.copyWith(
                  id: 'copy_q',
                  position: const Vec2(680, 110),
                ),
            ],
          );
          final changed = source.copyWith(
            name: 'Changed name',
            wires: [
              ...source.wires.take(count),
              if (round.isOdd || (feed == 0 && !swapped))
                ...source.wires.skip(count).take(count),
              for (var phase = 0; phase < count; phase++)
                if (phase != drop)
                  source.wires[2 * count + phase].copyWith(
                    from:
                        source
                            .wires[count * feed +
                                (swapped ? (phase + 1) % count : phase)]
                            .from,
                  ),
            ],
          );
          final project = linked.copyWith(pages: [changed, local, decoy]);
          final engine = ProjectEngine(project);
          final ids = [changed.id, local.id, decoy.id]..shuffle(random);
          engine.execute([ReorderSheets(ids)]);
          final plan = _exercise(
            engine,
            local.id,
            changed.id,
            'round $round, $ids',
          );
          if (plan.canRefresh) refreshed++;
        }
        expect(refreshed, greaterThan(0));
      },
    );

    test(
      'generated rewiring preserves separate source nets through history, single $single',
      () {
        final random = Random(single ? 613 : 887);
        final linked = _feeder(single);
        final source = linked.pages.first, view = linked.pages.last;
        final count = single ? 1 : 3;
        final duplicate = view.devices.first.copyWith(
          id: 'another_q',
          position: const Vec2(700, 100),
        );
        for (var trial = 0; trial < 32; trial++) {
          final local = view.copyWith(
            devices: [
              ...view.devices.take(3),
              view.devices.last.copyWith(position: const Vec2(100, 480)),
              if (trial.isOdd) duplicate,
            ],
          );
          final motor = random.nextInt(3) - 1;
          // The three parallel leads cannot fan out twice at K1 in this layout.
          final first =
              single
                  ? (motor == 1 && trial.isEven || random.nextBool() ? -1 : 1)
                  : random.nextInt(3) - 1;
          final feeds = [first, motor];
          final rewired = source.copyWith(
            wires: [
              ...source.wires.take(count),
              for (final (i, wire) in source.wires.skip(count).indexed)
                if (feeds[i ~/ count] >= 0)
                  wire.copyWith(
                    from:
                        source
                            .wires[feeds[i ~/ count] * count + i % count]
                            .from,
                  ),
            ],
          );
          final ids = [source.id, local.id]..shuffle(random);
          final engine = ProjectEngine(
            linked.copyWith(pages: [rewired, local]),
          );
          engine.execute([ReorderSheets(ids)]);
          final result = _exercise(
            engine,
            local.id,
            source.id,
            'trial $trial, feeds $feeds, order $ids',
          );
          expect(result.problem, isNull);
          final saved = engine.project;
          final actual = _connected(saved, saved.sheetById(local.id)!);
          final expected = _connected(saved, rewired);
          if (trial.isEven) {
            expect(actual, expected);
          } else if (actual.difference(expected).isNotEmpty ||
              expected.difference(actual).isNotEmpty) {
            expect(
              _compare(saved, local.id).issues.map((i) => i.code),
              contains('connector_conflict'),
            );
          }
        }
      },
    );

    test(
      'retained lines between two already protected points, single=$single',
      () {
        final linked = _feeder(single);
        final source = linked.pages.first;
        final view = linked.pages.singleWhere(
          (s) => s.lineSourceId == source.id,
        );
        final local = view.copyWith(
          devices: [
            ...view.devices,
            view.devices[0].copyWith(
              id: 'extra_q',
              position: const Vec2(700, 100),
            ),
            view.devices[1].copyWith(
              id: 'extra_k',
              position: const Vec2(700, 200),
            ),
          ],
        );
        final count = single ? 1 : 3;
        final changed = source.copyWith(
          wires: [
            ...source.wires.take(2 * count),
            for (final (i, w) in source.wires.skip(2 * count).indexed)
              w.copyWith(from: source.wires[count + i].from),
          ],
        );
        for (final pages in [
          [changed, local],
          [local, changed],
        ]) {
          final project = linked.copyWith(pages: pages);
          requireValidProject(project);
          final diff = _check(project, local.id, changed.id, 'both protected');
          final current = _connected(project, local);
          final expected = _connected(project, changed);
          final falsePairs = current.difference(expected);
          expect(
            falsePairs.any(
              (p) => p.$1.componentId == 'Q1' && p.$2.componentId == 'M2',
            ),
            isTrue,
          );
          expect(diff.canRefresh, isFalse);
          final conflicts = diff.issues.where(
            (i) => i.code == 'connector_conflict',
          );
          expect(conflicts, hasLength(single ? 3 : 1));
          for (final issue in conflicts) {
            expect(issue.sheetId, local.id);
            for (final locale in ['cs', 'en']) {
              expect(
                issue.text.render(locale),
                allOf(contains('Q1'), contains('M2')),
              );
            }
          }
        }
      },
    );
  }

  test('order of two pole mismatches when secondary sheets are exchanged', () {
    final base = feederViews(multi: false);
    final original = base.pages.single;
    final [q, k, m] = original.devices;
    final [input, output] = original.wires;

    Device shorten(Device d, int index) {
      final symbol = d.symbol as PortBlockSpec;
      return d.copyWith(
        manualPorts: const ManualPorts.none(),
        symbol: symbol.copyWith(ports: [...symbol.ports]..removeAt(index)),
      );
    }

    ContinuationMarker marker(String id, String link, double x) =>
        ContinuationMarker(
          id: id,
          linkId: link,
          position: Vec2(x, 140),
          direction: PortSide.top,
          manualOnly: true,
        );
    final source = original.copyWith(
      devices: [k],
      wires: [
        input.copyWith(from: const ContinuationRef(markerId: 'local_a')),
        output.copyWith(to: const ContinuationRef(markerId: 'local_b')),
      ],
      continuations: [
        marker('local_a', 'la', 70),
        marker('local_b', 'lb', 120),
      ],
    );
    final a = Sheet(
      id: 'remote_a',
      name: 'Q',
      number: '3',
      type: source.type,
      devices: [shorten(q, 5)],
      continuations: [marker('remote_marker_a', 'la', 70)],
      wires: [
        input.copyWith(
          id: 'remote_wire_a',
          to: const ContinuationRef(markerId: 'remote_marker_a'),
        ),
      ],
    );
    final b = Sheet(
      id: 'remote_b',
      name: 'M',
      number: '4',
      type: source.type,
      devices: [shorten(m, 2)],
      continuations: [marker('remote_marker_b', 'lb', 70)],
      wires: [
        output.copyWith(
          id: 'remote_wire_b',
          from: const ContinuationRef(markerId: 'remote_marker_b'),
        ),
      ],
    );
    final project = base.copyWith(
      pages: [a, b, source],
      continuationLinks: [
        ContinuationLink(id: 'la', label: 'A'),
        ContinuationLink(id: 'lb', label: 'B'),
      ],
    );
    requireValidProject(project);
    final linked = SingleLineIndex(project).preview(source.id).result;
    final view = linked.pages.singleWhere((s) => s.lineSourceId == source.id);
    Iterable<LineViewIssue> warnings(List<Sheet> sheets) => _compare(
      linked.copyWith(pages: sheets),
      view.id,
    ).issues.where((i) => i.code == 'pole_count');
    final first = warnings([a, b, source, view]).toList();
    final second = warnings([b, a, source, view]).toList();
    expect(first, hasLength(2));
    for (final sheets in [
      [a, b, source, view],
      [b, a, source, view],
    ]) {
      final index = SingleLineIndex(linked.copyWith(pages: sheets));
      expect(
        index.differences.map((i) => i.toJson()),
        first.map((i) => i.toJson()),
      );
      expect(
        index.compare(view.id).issues.map((i) => i.toJson()),
        first.map((i) => i.toJson()),
      );
    }
    expect(second.map((i) => i.toJson()), first.map((i) => i.toJson()));
  });
}
