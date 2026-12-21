// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'replay_test.dart' show replay;
import 'single_line_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

EcadProject _linked({bool single = false, bool branch = false}) {
  final p = feederViews(single: single, multi: !single, branch: branch);
  return SingleLineIndex(p).preview(p.pages.first.id).result;
}

LineComparison _compare(EcadProject project) =>
    SingleLineIndex(project).compare(project.pages.last.id);

Set<(ElectricalNode, ElectricalNode)> _connected(
  EcadProject project,
  Sheet sheet,
) {
  final resolver = ProjectResolver(project);
  final links = <ElectricalNode, Set<ElectricalNode>>{};
  List<ElectricalNode> nodes(TerminalRef ref) {
    final device = sheet.deviceById(ref.deviceId)!;
    return [
      for (final p in resolver.ports(device))
        if (device.pinLabelId(p.ref.portId) == ref.portId) p.node,
    ];
  }

  for (final line in [
    for (final wire in sheet.wires)
      LineEnds(wire.from as TerminalRef, wire.to as TerminalRef),
    for (final g in sheet.graphics)
      if (g.lineEnds != null) g.lineEnds!,
  ]) {
    final a = nodes(line.from), b = nodes(line.to);
    expect(a, isNotEmpty);
    expect(a.length, b.length);
    for (final (i, start) in a.indexed) {
      (links[start] ??= {}).add(b[i]);
      (links[b[i]] ??= {}).add(start);
    }
  }
  final pairs = <(ElectricalNode, ElectricalNode)>{};
  for (final start in links.keys) {
    final queue = [start];
    while (queue.isNotEmpty) {
      for (final other in links[queue.removeLast()]!) {
        if (other != start && pairs.add((start, other))) queue.add(other);
      }
    }
  }
  return pairs;
}

void main() {
  for (final single in [false, true]) {
    test(
      'source and both line ends survive JSON and affect content, single $single',
      () {
        final p = _linked(single: single);
        final source = p.pages.first, view = p.pages.last;
        expect(view.lineSourceId, source.id);
        expect(view.wires, isEmpty);
        expect(view.graphics, hasLength(single ? 6 : 2));
        for (final graphic in view.graphics) {
          final ends = graphic.lineEnds!;
          for (final end in [ends.from, ends.to]) {
            final d = view.deviceById(end.deviceId)!;
            expect(
              ProjectResolver(p).port(d, end.portId)!.connectable,
              isFalse,
            );
          }
        }
        final saved = EcadProject.fromJson(jsonDecode(jsonEncode(p)));
        expect(saved.sameContent(p), isTrue);
        final diff = _compare(saved);
        expect(diff.differences, isEmpty);
        expect(diff.issues, isEmpty);
        expect(diff.canRefresh, isFalse);
        expect(diff.preview, failsWith('no_line_changes'));
        final detached = p.copyWith(
          pages: [source, view.copyWith(lineSourceId: null)],
        );
        expect(detached.sameContent(p), isFalse);
        expect(() => _compare(detached), failsWith('unlinked_view'));
        final first = view.graphics.first;
        final ends = first.lineEnds!;
        final changed = view.copyWith(
          graphics: [
            first.copyWith(lineEnds: LineEnds(ends.to, ends.from)),
            ...view.graphics.skip(1),
          ],
        );
        expect(changed.sameDrawingAndMetadata(view), isFalse);
        expect(p.sameContent(p.copyWith(pages: [source, changed])), isFalse);
      },
    );

    test(
      'refresh keeps local layout, labels, styles, other graphics and physical nets, single $single',
      () {
        final p = _linked(single: single);
        final source = p.pages.first, view = p.pages.last;
        final last = view.devices.last;
        final moved = last.copyWith(
          position: const Vec2(500, 500),
          labels: DeviceLabels(caption: const Vec2(60, 40)),
        );
        final note = drawingFromPoints(
          'manual',
          DrawingGeometry(DrawingShape.line, const [
            Vec2(20, 20),
            Vec2(120, 20),
          ]),
        );
        final local = view.copyWith(
          devices: [...view.devices.take(2), moved],
          graphics: [
            for (final g in view.graphics) g.copyWith(stroke: '#AABBCC'),
            note,
          ],
        );
        final before = p.copyWith(pages: [source, local]);
        final engine = ProjectEngine(before);
        final comparison = _compare(before);
        expect(
          comparison.differences.map((d) => d.code),
          everyElement('connector_changed'),
        );
        expect(comparison.count, single ? 3 : 1);
        expect(comparison.canRefresh, isTrue);
        final preview = comparison.preview();
        expect(engine.project, same(before));
        expect(
          replay(before, preview.commands).sameContent(preview.result),
          isTrue,
        );
        preview.apply(engine);
        final after = engine.project;
        expect(after.pages.first, same(source));
        expect(after.pages.last.devices.last, same(moved));
        expect(after.pages.last.graphics.last, same(note));
        expect(after.pages.last.graphics.first, same(local.graphics.first));
        expect(
          after.pages.last.graphics.map((g) => g.id),
          local.graphics.map((g) => g.id),
        );
        expect(
          after.pages.last.graphics
              .where((g) => g.lineEnds != null)
              .map((g) => g.stroke),
          everyElement('#AABBCC'),
        );
        expect(_compare(after).differences, isEmpty);
        expect(
          ConnectivityIndex.build(after).portNodes,
          ConnectivityIndex.build(before).portNodes,
        );
        expect(
          ConnectivityIndex.build(after).wires,
          ConnectivityIndex.build(before).wires,
        );
        expect(buildBom(after).components, hasLength(3));
        expect(engine.undoHistory.single.label, preview.label.render());
        expect(() => preview.apply(engine), failsWith('stale_revision'));
        engine.undo();
        expect(engine.project.sameContent(before), isTrue);
        engine.redo();
        expect(engine.project.sameContent(after), isTrue);
      },
    );
  }

  test(
    'a removed phase, restored bundle and changed peer are distinct edits',
    () {
      final p = _linked();
      final source = p.pages.first, view = p.pages.last;
      final cut = source.copyWith(wires: source.wires.skip(1).toList());
      final broken = p.copyWith(pages: [cut, view]);
      final removal = _compare(broken);
      final removed = removal.differences.single;
      expect(removed.code, 'connector_removed');
      expect(removed.graphicId, view.graphics.first.id);
      expect(removed.text.render('cs'), contains('-Q1'));
      expect(removal.issues.map((x) => x.code), contains('incomplete_bundle'));
      expect(view.graphics, hasLength(2));
      final reduced = removal.preview().sheet;
      expect(reduced.graphics.single, same(view.graphics.last));
      final addition = _compare(p.copyWith(pages: [source, reduced]));
      expect(addition.differences.single.code, 'connector_added');
      expect(addition.differences.single.after!.from.deviceId, 'm_Q1');
      expect(_compare(addition.preview().result).differences, isEmpty);
      final rewired = source.copyWith(
        wires: [
          for (final (i, w) in source.wires.take(3).indexed)
            w.copyWith(to: source.wires[i + 3].to),
        ],
      );
      final change = _compare(p.copyWith(pages: [rewired, reduced]));
      final changed = change.differences.single;
      expect(changed.code, 'connector_changed');
      expect(changed.before!.to.deviceId, view.devices.last.id);
      expect(changed.after!.from.deviceId, 'm_Q1');
      expect(changed.text.render('en'), contains('-K1'));
      expect(changed.text.render('en'), contains('-M1'));
      expect(_compare(change.preview().result).differences, isEmpty);
    },
  );

  test(
    'new and removed source functions never cause automatic placement or deletion',
    () {
      final p = _linked(branch: true);
      final source = p.pages.first, view = p.pages.last;
      final shorter = source.copyWith(
        devices: source.devices.take(3).toList(),
        wires: source.wires.take(6).toList(),
      );
      final removal = _compare(p.copyWith(pages: [shorter, view]));
      expect(removal.differences.map((d) => d.code), [
        'function_removed',
        'connector_removed',
      ]);
      expect(removal.differences.first.componentId, 'M2');
      final withoutBranch = removal.preview().sheet;
      expect(withoutBranch.devices, view.devices);
      final partial = withoutBranch.copyWith(
        devices: withoutBranch.devices.take(3).toList(),
      );
      final added = _compare(p.copyWith(pages: [source, partial]));
      expect(added.differences.map((d) => d.code), [
        'function_added',
        'connector_added',
      ]);
      expect(
        added.differences.first.functionId,
        source.devices.last.functionId,
      );
      expect(added.differences.last.after!.to.deviceId, 'm_M2');
      expect(added.canRefresh, isFalse);
    },
  );

  test('a changed symbol with the same mapping keeps its connections', () {
    final p = _linked();
    final source = p.pages.first, view = p.pages.last;
    final q = source.devices.first;
    final changed = source.copyWith(
      devices: [
        q.copyWith(
          symbol: (q.symbol as BuiltinSymbolSpec).copyWith(
            kind: DeviceKind.fuse3,
          ),
        ),
        ...source.devices.skip(1),
      ],
    );
    final comparison = _compare(p.copyWith(pages: [changed, view]));
    expect(comparison.differences.single.code, 'function_changed');
    expect(comparison.differences.first.deviceId, q.id);
    expect(comparison.canRefresh, isFalse);
    final after =
        _compare(
          p.copyWith(
            pages: [
              changed,
              view.copyWith(graphics: [view.graphics.last]),
            ],
          ),
        ).preview().result;
    expect(after.components, p.components);
    expect(after.pages.last.devices, view.devices);
    expect(after.pages.last.graphics, hasLength(2));
    expect(after.pages.last.graphics.first, same(view.graphics.last));
    expect(after.components[1].electrical!.functions, hasLength(1));
  });

  test('a duplicate reference protects its lines during unrelated edits', () {
    final p = _linked();
    final view = p.pages.last;
    final q = view.devices.first;
    final first = view.graphics.first.copyWith(stroke: '#336699');
    final duplicate = view.copyWith(
      devices: [
        ...view.devices,
        q.copyWith(id: 'another_q', position: const Vec2(540, 100)),
      ],
      graphics: [first, view.graphics.last],
    );
    final project = p.copyWith(pages: [p.pages.first, duplicate]);
    requireValidProject(project);
    final diff = _compare(project);
    expect(diff.issues.single.code, 'ambiguous_mapping');
    expect(diff.differences.map((d) => d.code), ['function_changed']);
    expect(diff.canRefresh, isFalse);
    final cut = p.pages.first.copyWith(
      wires: p.pages.first.wires.take(3).toList(),
    );
    final change = _compare(p.copyWith(pages: [cut, duplicate]));
    expect(change.count, 1);
    final refreshed = change.preview();
    expect(refreshed.sheet.graphics.single, same(first));
    expect(_compare(refreshed.result).canRefresh, isFalse);
  });

  for (final single in [false, true]) {
    test('an ambiguous branch root cannot close a loop, single $single', () {
      final p = _linked(single: single, branch: true);
      final source = p.pages.first, view = p.pages.last;
      final q = view.devices.first;
      final local = view.copyWith(
        devices: [
          ...view.devices,
          q.copyWith(id: 'another_q', position: const Vec2(700, 100)),
        ],
        graphics: [
          for (final g in view.graphics) g.copyWith(stroke: '#336699'),
        ],
      );
      final project = p.copyWith(pages: [source, local]);
      requireValidProject(project);
      final diff = _compare(project);
      expect(diff.issues.single.code, 'ambiguous_mapping');
      expect(diff.differences.map((d) => d.code), ['function_changed']);
      expect(diff.count, 0);
      expect(diff.canRefresh, isFalse);
      expect(diff.preview, failsWith('no_line_changes'));

      final cut = source.copyWith(
        wires:
            source.wires
                .where((w) => w.from.ownerId != source.devices[1].id)
                .toList(),
      );
      final unrelated =
          LineComparison.prepare(
            project.copyWith(pages: [cut, local]),
            local.id,
          ).last!;
      expect(unrelated.count, single ? 3 : 1);
      final refreshed = unrelated.preview();
      expect(
        refreshed.sheet.graphics,
        local.graphics.where((g) => g.lineEnds!.from.deviceId == q.id),
      );
      expect(_compare(refreshed.result).canRefresh, isFalse);
    });
  }

  for (final single in [false, true]) {
    test(
      'a protected feed blocks a new branch at its far end, single $single',
      () {
        final linked = _linked(single: single, branch: true);
        final source = linked.pages.first, view = linked.pages.last;
        final q = view.devices.first;
        final duplicate = q.copyWith(
          id: 'another_q',
          position: const Vec2(700, 100),
        );
        final local = view.copyWith(devices: [...view.devices, duplicate]);
        final count = single ? 1 : 3;
        final rewired = source.copyWith(
          wires: [
            ...source.wires.take(2 * count),
            for (final (i, wire) in source.wires.skip(2 * count).indexed)
              wire.copyWith(from: source.wires[i + count].from),
          ],
        );
        for (final pages in [
          [rewired, local],
          [local, rewired],
        ]) {
          final project = linked.copyWith(pages: pages);
          requireValidProject(project);
          final diff = LineComparison.prepare(project, local.id).last!;
          expect(diff.canRefresh, isFalse);
          expect(diff.count, 0);
          final conflicts = diff.issues.where(
            (i) => i.code == 'connector_conflict',
          );
          expect(conflicts, hasLength(single ? 3 : 1));
          for (final conflict in conflicts) {
            expect(conflict.before!.from.deviceId, q.id);
            expect(conflict.before!.to.deviceId, view.devices.last.id);
            expect(conflict.after!.from.deviceId, source.devices[1].id);
            expect(conflict.after!.to.deviceId, source.devices.last.id);
            for (final locale in ['cs', 'en']) {
              expect(
                conflict.text.render(locale),
                allOf(contains('Q1'), contains('K1'), contains('M2')),
              );
            }
          }
        }
      },
    );

    test(
      'generated rewiring preserves separate source nets through history, single $single',
      () {
        final random = Random(single ? 613 : 887);
        final linked = _linked(single: single, branch: true);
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
          final before = engine.project;
          final expected = _connected(before, before.sheetById(source.id)!);
          final existing = _connected(before, local);
          final diff = LineComparison.prepare(before, local.id).last!;
          expect(diff.problem, isNull, reason: 'feeds $feeds');
          if (diff.canRefresh) {
            diff.preview().apply(engine);
            final after = engine.project;
            expect(engine.undo(), isTrue);
            expect(engine.project.sameContent(before), isTrue);
            expect(engine.redo(), isTrue);
            expect(engine.project.sameContent(after), isTrue);
          }
          final saved = engine.project;
          final actual = _connected(saved, saved.sheetById(local.id)!);
          final reason = 'trial $trial, feeds $feeds, order $ids';
          expect(
            actual.difference(expected).difference(existing),
            isEmpty,
            reason: reason,
          );
          if (trial.isEven) {
            expect(actual, expected, reason: reason);
          } else if (actual.difference(expected).isNotEmpty ||
              expected.difference(actual).isNotEmpty) {
            expect(
              LineComparison.prepare(
                saved,
                local.id,
              ).last!.issues.map((i) => i.code),
              contains('connector_conflict'),
              reason: reason,
            );
          }
        }
      },
    );
  }

  test('a catalogue replacement maps both ends by physical terminals', () {
    final parts = [
      for (final (id, kind, y) in [
        ('T1', DeviceKind.transformer, 100.0),
        ('F1', DeviceKind.fuse2, 300.0),
      ])
        createBuiltinComponent(
          componentId: id,
          deviceId: 'd_$id',
          kind: kind,
          designation: '-$id',
          position: Vec2(200, y),
        ),
    ];
    final source = Sheet(
      id: 'm',
      number: '1',
      name: 'Source',
      devices: [
        for (final item in parts)
          item.device.copyWith(
            manualPorts: ManualPorts(
              geometryFor(item.device).ports.map((p) => p.id),
            ),
          ),
      ],
      wires: [
        for (var i = 0; i < 2; i++)
          Wire(
            id: 'w$i',
            from: TerminalRef(
              deviceId: 'd_T1',
              portId: definitionFor(DeviceKind.transformer).ports[i + 2].id,
            ),
            to: TerminalRef(
              deviceId: 'd_F1',
              portId: definitionFor(DeviceKind.fuse2).ports[i].id,
            ),
          ),
      ],
    );
    final p = EcadProject(
      id: 'p',
      name: 'Project',
      pages: [source],
      components: [for (final item in parts) item.component],
    );
    final linked = SingleLineIndex(p).preview('m').result;
    final changed = replay(linked, [
      ReplaceSymbols('m', ['d_T1'], DeviceKind.fuse2),
    ]);
    final view = changed.pages.last;
    final line = view.graphics.single.copyWith(stroke: '#336699');
    final otherPort = (changed.pages.first.wires.first.from as TerminalRef);
    expect(line.lineEnds!.from.portId, isNot(otherPort.portId));
    expect(_compare(changed).differences.single.code, 'function_changed');
    final moved = view.copyWith(
      graphics: [line],
      devices: [
        view.devices.first,
        view.devices.last.copyWith(position: const Vec2(340, 420)),
      ],
    );
    final diff = _compare(
      changed.copyWith(pages: [changed.pages.first, moved]),
    );
    expect(diff.differences.last.code, 'connector_changed');
    expect(diff.differences.last.after!.from, otherPort);
    expect(diff.differences.last.before!.from, line.lineEnds!.from);
    final result = diff.preview().sheet.graphics.single;
    expect(result.id, line.id);
    expect(result.stroke, line.stroke);
    expect(result.lineEnds!.from, line.lineEnds!.from);

    final compact = view.copyWith(
      lineSourceId: null,
      graphics: [],
      devices: [
        for (final d in view.devices)
          d.copyWith(
            mode: OccurrenceMode.wiring,
            manualPorts: ManualPorts(geometryFor(d).ports.map((p) => p.id)),
          ),
      ],
      wires: [
        Wire(id: 'bundle', from: line.lineEnds!.from, to: line.lineEnds!.to),
      ],
    );
    final reverse =
        SingleLineIndex(
          p.copyWith(pages: [compact]),
        ).preview(compact.id).result;
    final multi = reverse.pages.last;
    final replaced = replay(reverse, [
      ReplaceSymbols(multi.id, [multi.devices.first.id], DeviceKind.fuse2),
      ReplaceSymbols(multi.id, [multi.devices.last.id], DeviceKind.transformer),
    ]);
    final mapped = replaced.pages.last;
    expect(mapped.graphics.map((g) => g.id), multi.graphics.map((g) => g.id));
    for (final g in mapped.graphics) {
      for (final end in [g.lineEnds!.from, g.lineEnds!.to]) {
        expect(
          terminalIdFor(mapped.deviceById(end.deviceId)!, end.portId),
          isNotNull,
        );
      }
    }
    expect(
      _compare(replaced).differences.map((d) => d.code),
      isNot(contains(anyOf('connector_added', 'connector_removed'))),
    );
  });

  test(
    'batch replacement keeps remapped lines when an automatic wire becomes explicit',
    () {
      final parts = [
        for (final (id, kind, position) in [
          ('T1', DeviceKind.transformer, const Vec2(200, 100)),
          ('T2', DeviceKind.transformer, const Vec2(200, 300)),
          ('P1', DeviceKind.wattmeterRec, const Vec2(600, 100)),
        ])
          createBuiltinComponent(
            componentId: id,
            deviceId: 'd_$id',
            kind: kind,
            designation: '-$id',
            position: position,
          ),
      ];
      final ports = definitionFor(DeviceKind.transformer).ports;
      final source = Sheet(
        id: 's',
        name: 'Source',
        number: '1',
        type: SheetType.singleLine,
        devices: [
          for (final d in parts.take(2).map((part) => part.device))
            d.copyWith(
              manualPorts: ManualPorts(ports.map((p) => p.id)),
              symbol: PortBlockSpec(
                width: 32,
                height: 28,
                ports: [
                  for (final (i, p) in ports.indexed)
                    BlockPort(
                      id: p.id,
                      terminalId: terminalIdFor(d, p.id)!,
                      side: i < 2 ? PortSide.top : PortSide.bottom,
                      fraction: .5,
                    ),
                ],
              ),
            ),
        ],
        wires: [
          Wire(
            id: 'bundle',
            from: TerminalRef(deviceId: 'd_T1', portId: ports[2].id),
            to: TerminalRef(deviceId: 'd_T2', portId: ports.first.id),
          ),
        ],
      );
      final p = EcadProject(
        id: 'p',
        name: 'Project',
        pages: [source],
        components: [for (final part in parts) part.component],
        continuationLinks: const [ContinuationLink(id: 'link', label: 'L1')],
      );
      final linked = SingleLineIndex(p).preview(source.id).result;
      final view = linked.pages.last;
      final local = view.copyWith(
        devices: [...view.devices, parts.last.device],
        graphics: [
          for (final g in view.graphics) g.copyWith(stroke: '#336699'),
        ],
        continuations: const [
          ContinuationMarker(
            id: 'marker',
            linkId: 'link',
            position: Vec2(600, 300),
            direction: PortSide.top,
          ),
        ],
      );
      expect(AutoConnect.automaticWires(local), hasLength(1));
      final after = replay(linked.copyWith(pages: [source, local]), [
        ReplaceSymbols(local.id, [
          for (final d in local.devices) d.id,
        ], DeviceKind.fuse2),
      ]);
      final mapped = after.pages.last;
      expect(mapped.wires, hasLength(1));
      expect(AutoConnect.automaticWires(mapped), isEmpty);
      for (final g in mapped.graphics) {
        for (final end in [g.lineEnds!.from, g.lineEnds!.to]) {
          expect(
            terminalIdFor(mapped.deviceById(end.deviceId)!, end.portId),
            isNotNull,
          );
        }
      }
      final diff = _compare(after);
      expect(
        diff.differences.map((d) => d.code),
        isNot(contains(anyOf('connector_added', 'connector_removed'))),
      );
      final refreshed = diff.preview().sheet;
      expect(refreshed.graphics, hasLength(2));
      expect(
        refreshed.graphics.map((g) => g.id),
        local.graphics.map((g) => g.id),
      );
      expect(refreshed.graphics.map((g) => g.stroke), everyElement('#336699'));
      expect(refreshed.wires, mapped.wires);
    },
  );

  test(
    'reordering whole terminal groups retains the mapping and pole order',
    () {
      final p = _linked();
      final view = p.pages.last, q = view.devices.first;
      final block = q.symbol as PortBlockSpec;
      LineComparison reorder(List<BlockPort> ports) => _compare(
        p.copyWith(
          pages: [
            p.pages.first,
            view.copyWith(
              devices: [
                q.copyWith(symbol: block.copyWith(ports: ports)),
                ...view.devices.skip(1),
              ],
            ),
          ],
        ),
      );
      final top = block.ports.take(3), bottom = block.ports.skip(3);
      expect(reorder([...bottom, ...top]).differences, isEmpty);
      final swapped = reorder([...top, ...bottom.toList().reversed]);
      expect(swapped.differences.single.code, 'function_changed');
      expect(swapped.issues.single.code, 'ambiguous_mapping');
      expect(swapped.canRefresh, isFalse);
    },
  );

  test('a split with two possible successors never transfers the style', () {
    final p = _linked(branch: true);
    final source = p.pages.first, view = p.pages.last;
    final old = view.graphics
        .singleWhere((g) => g.lineEnds!.from.deviceId == view.devices[1].id)
        .copyWith(stroke: '#336699');
    final w = source.wires;
    final rewired = source.copyWith(
      wires: [
        for (var i = 0; i < 3; i++) w[i].copyWith(to: w[i + 3].to),
        for (var i = 0; i < 3; i++) w[i + 3].copyWith(to: w[i + 6].to),
      ],
    );
    for (final order in [view.devices, view.devices.reversed.toList()]) {
      final project = p.copyWith(
        pages: [
          rewired,
          view.copyWith(devices: order, graphics: [old]),
        ],
      );
      requireValidProject(project);
      final diff = _compare(project);
      expect(
        diff.differences.map((d) => d.code),
        unorderedEquals([
          'connector_removed',
          'connector_added',
          'connector_added',
        ]),
      );
      final after = diff.preview().sheet;
      expect(after.graphics, hasLength(2));
      for (final g in after.graphics) {
        expect(g.id, isNot(old.id));
        expect(g.stroke, isNot(old.stroke));
      }
    }
  });

  test('a removed connector points to its surviving local occurrence', () {
    final p = _linked();
    final view = p.pages.last;
    final cut = view.copyWith(devices: view.devices.skip(1).toList());
    final diff = _compare(p.copyWith(pages: [p.pages.first, cut]));
    final removed = diff.differences.singleWhere(
      (d) => d.code == 'connector_removed',
    );
    expect(removed.sheetId, view.id);
    expect(removed.deviceId, cut.devices.first.id);
    expect(removed.text.render('cs'), contains('Odstraněná značka'));
    expect(removed.text.render('en'), contains('Deleted symbol'));
    expect(removed.text.render('cs'), contains(view.devices.first.id));
  });

  test('incomplete custom points never infer a pole from an article', () {
    final p = _linked(single: true);
    final source = p.pages.first, view = p.pages.last;
    final q = source.devices.first;
    final block = q.symbol as PortBlockSpec;
    final partial = block.ports.skip(1).toList();
    final broken = source.copyWith(
      devices: [
        q.copyWith(
          symbol: block.copyWith(ports: partial),
          manualPorts: ManualPorts(partial.map((p) => p.id)),
        ),
        ...source.devices.skip(1),
      ],
    );
    final project = p.copyWith(
      pages: [broken, view],
      articles: const [
        Article(
          id: 'part',
          name: 'Breaker 3P',
          specification: '3P',
          unit: QuantityUnit.piece,
        ),
      ],
      components: [
        p.components.first.copyWith(articleId: 'part'),
        ...p.components.skip(1),
      ],
    );
    requireValidProject(project);
    final comparison = _compare(project);
    expect(comparison.issues.single.code, 'ambiguous_mapping');
    expect(comparison.differences.first.code, 'function_changed');
    expect(comparison.canRefresh, isFalse);
    expect(comparison.sheet.graphics, view.graphics);
    final initial = SingleLineIndex(
      project.copyWith(pages: [broken]),
    ).preview(broken.id);
    expect(initial.sheet.devices.map((d) => d.componentId), ['K1', 'M1']);
    expect(initial.issues.single.code, 'ambiguous_mapping');
  });

  test(
    'locks, revisions, document identity and deleted source are respected',
    () {
      final p = _linked();
      final source = p.pages.first, view = p.pages.last.copyWith(graphics: []);
      final before = p.copyWith(pages: [source, view]);
      final preview = _compare(before).preview();
      final commands = decodeCommands(jsonDecode(jsonEncode(preview.commands)));
      expect(commands.single, isA<RefreshLineView>());
      expect(
        () => ProjectEngine(before.copyWith(id: 'other')).execute(commands),
        failsWith('stale_projection'),
      );
      expect(
        () => ProjectEngine(before).execute([...commands, ...commands]),
        failsWith('stale_projection'),
      );
      for (final page in before.pages) {
        final locked = before.copyWith(
          pages: [
            for (final item in before.pages)
              item.copyWith(locked: item == page),
          ],
        );
        expect(
          () => ProjectEngine(locked).execute(commands),
          failsWith('locked_sheet'),
        );
        final engine = ProjectEngine(before)
          ..execute([SetSheetLocked(page.id, true)]);
        final comparison = _compare(engine.project);
        expect(comparison.canRefresh, isFalse);
        expect(comparison.preview, failsWith('locked_sheet'));
        expect(() => preview.apply(engine), failsWith('stale_revision'));
        expect(() => engine.execute(commands), failsWith('stale_revision'));
        expect(engine.undoHistory, hasLength(1));
      }
      expect(
        () => preview.apply(ProjectEngine(before.copyWith(name: 'Other'))),
        failsWith('stale_projection'),
      );
      final engine = ProjectEngine(before)..execute([DeleteSheet(source.id)]);
      expect(engine.project.pages.single.lineSourceId, source.id);
      final warning = validateProject(
        engine.project,
      ).singleWhere((d) => d.code == 'invalid_line_source');
      expect(warning.sheetId, view.id);
      expect(warning.severity, DiagnosticSeverity.warning);
      engine.execute([AddSheet(source.copyWith(id: 'replacement'))]);
      expect(
        () => SingleLineIndex(engine.project).compare(view.id),
        failsWith('invalid_line_source'),
      );
      expect(engine.project.pages.first.graphics, isEmpty);
      engine.undo();
      engine.undo();
      expect(_compare(engine.project).canRefresh, isTrue);
    },
  );

  test(
    'a locked layer protects its derived line even in a decoded command',
    () {
      final p = _linked();
      final view = p.pages.last;
      final source = p.pages.first.copyWith(wires: []);
      final before = p.copyWith(pages: [source, view]);
      final commands = _compare(before).preview().commands;
      final protected = view.copyWith(
        drawingLayers: const [
          DrawingLayer(id: 'fixed', name: 'Fixed', locked: true),
        ],
        graphics: [
          view.graphics.first.copyWith(layerId: 'fixed'),
          view.graphics.last,
        ],
      );
      final project = p.copyWith(pages: [source, protected]);
      final diff = _compare(project);
      expect(diff.canRefresh, isFalse);
      expect(diff.preview, failsWith('locked_layer'));
      final engine = ProjectEngine(project);
      expect(
        () => engine.execute(decodeCommands(jsonDecode(jsonEncode(commands)))),
        failsWith('locked_layer'),
      );
      expect(engine.undoHistory, isEmpty);
      expect(engine.project, same(project));
    },
  );

  test('a line refresh cannot delete a manual path with the same id', () {
    final p = _linked();
    final view = p.pages.last;
    final source = p.pages.first.copyWith(wires: []);
    final commands =
        _compare(p.copyWith(pages: [source, view])).preview().commands;
    final manual = view.copyWith(
      graphics: [
        view.graphics.first.copyWith(lineEnds: null),
        view.graphics.last,
      ],
    );
    final engine = ProjectEngine(p.copyWith(pages: [source, manual]));
    expect(() => engine.execute(commands), failsWith('stale_projection'));
    expect(engine.undoHistory, isEmpty);
    expect(engine.project.pages.last, same(manual));
  });

  test(
    'a serialized refresh will not overwrite edited ends, style or route',
    () {
      final p = _linked();
      final view = p.pages.last, line = view.graphics.first;
      final cut = p.pages.first.copyWith(
        wires: p.pages.first.wires.skip(3).toList(),
      );
      final moved = view.copyWith(
        devices: [
          view.devices.first.copyWith(position: const Vec2(360, 140)),
          ...view.devices.skip(1),
        ],
      );
      for (final (source, local) in [(cut, view), (p.pages.first, moved)]) {
        final before = p.copyWith(pages: [source, local]);
        final tx = _compare(before).preview().commands;
        final commands = decodeCommands(jsonDecode(jsonEncode(tx)));
        final wrongExpectation = jsonDecode(jsonEncode(tx)) as List;
        wrongExpectation.single['before'][0]['stroke'] = '#336699';
        final untouched = ProjectEngine(before);
        expect(
          () => untouched.execute(decodeCommands(wrongExpectation)),
          failsWith('stale_projection'),
        );
        expect(untouched.undoHistory, isEmpty);
        expect(untouched.project, same(before));
        for (final change in [
          line.copyWith(stroke: '#336699'),
          line.copyWith(position: line.position + const Vec2(10, 0)),
          line.copyWith(
            lineEnds: LineEnds(
              line.lineEnds!.from,
              view.graphics.last.lineEnds!.to,
            ),
          ),
        ]) {
          final edited = before.copyWith(
            pages: [
              source,
              local.copyWith(graphics: [change, view.graphics.last]),
            ],
          );
          final engine = ProjectEngine(edited);
          expect(() => engine.execute(commands), failsWith('stale_projection'));
          expect(engine.project, same(edited));
          expect(engine.undoHistory, isEmpty);
        }
      }
    },
  );

  test('a decoded refresh must refer to local reference ports', () {
    final p = _linked();
    final view = p.pages.last.copyWith(graphics: []);
    final project = p.copyWith(pages: [p.pages.first, view]);
    final preview = _compare(project).preview();
    final data = jsonDecode(jsonEncode(preview.commands)) as List;
    data.single['added'][0]['lineEnds']['from']['deviceId'] =
        p.pages.first.devices.first.id;
    final engine = ProjectEngine(project);
    expect(
      () => engine.execute(decodeCommands(data)),
      failsWith('invalid_command'),
    );
    expect(engine.undoHistory, isEmpty);
    expect(engine.project, same(project));
  });

  test('a scoped comparison yields during a scan of hundreds of sheets', () {
    final p = _linked();
    final view = p.pages.last.copyWith(graphics: []);
    final project = p.copyWith(
      pages: [
        p.pages.first,
        for (var i = 0; i < 500; i++)
          Sheet(id: 'extra_$i', number: '${i + 10}', name: 'Extra'),
        view,
      ],
    );
    final steps = LineComparison.prepare(project, view.id);
    final iterator = steps.iterator;
    for (var i = 0; i < 500; i++) {
      expect(iterator.moveNext(), isTrue);
      expect(iterator.current, isNull);
    }
    late LineComparison diff;
    while (iterator.moveNext()) {
      if (iterator.current case final ready?) diff = ready;
    }
    expect(diff.count, 2);
    final call = ProjectReadTools(
      project,
    ).callSteps('list_line_differences', {'sheetId': view.id});
    expect(call.where((step) => step == null).length, greaterThan(500));
    expect(
      diff.previewSteps().where((step) => step == null).length,
      greaterThan(500),
    );
    expect(project.pages.last.graphics, isEmpty);
  });

  for (final detour in [false, true]) {
    test('a dense overview yields during the first route, detour $detour', () {
      final p = _linked();
      final lamp = createBuiltinComponent(
        componentId: 'H1',
        deviceId: 'lamp',
        kind: DeviceKind.lamp,
        designation: '-H1',
        position: Vec2.zero,
      );
      final view = p.pages.last.copyWith(
        width: 9000,
        height: 9000,
        devices: [
          ...p.pages.last.devices,
          for (var y = 0; y < 100; y++)
            for (var x = 0; x < 80; x++)
              lamp.device.copyWith(
                id: 'lamp_${x}_$y',
                mode: OccurrenceMode.reference,
                position:
                    detour && x == 0 && y == 0
                        ? const Vec2(200, 200)
                        : Vec2(1200 + x * 90.0, 40 + y * 80.0),
              ),
        ],
      );
      final project = p.copyWith(
        components: [...p.components, lamp.component],
        pages: [
          p.pages.first,
          for (var i = 0; i < 499; i++)
            Sheet(id: 'page_$i', number: '${i + 10}', name: 'Other'),
          view,
        ],
      );
      requireValidProject(project);
      const web = bool.fromEnvironment('dart.library.js_interop');
      final maxima = <int>[];
      for (var i = 0; i < (web ? 5 : 1); i++) {
        final steps = LineComparison.prepare(project, view.id).iterator;
        final timer = Stopwatch()..start();
        var longest = 0;
        late LineComparison result;
        while (steps.moveNext()) {
          final micros = timer.elapsedMicroseconds;
          if (micros > longest) longest = micros;
          if (steps.current case final ready?) result = ready;
          timer.reset();
        }
        maxima.add(longest);
        expect(
          result.differences.map((d) => d.code),
          detour ? ['connector_changed'] : isEmpty,
        );
        expect(result.problem, isNull);
      }
      if (web) {
        printOnFailure('Longest comparison steps in microseconds: $maxima');
        // Allow one unrelated browser pause in five runs.
        expect(maxima.where((us) => us >= 16667).length, lessThanOrEqualTo(1));
      }
    });
  }

  test(
    'copies remap local ends without duplicating physical devices or losing the source',
    () {
      final p = _linked();
      final view = p.pages.last;
      final copy = view.copyWith(id: 'duplicate', number: '5');
      final after = replay(p, SheetTemplates.copyContents(p, view, copy));
      final duplicate = after.pages.last;
      expect(after.components, p.components);
      expect(duplicate.lineSourceId, view.lineSourceId);
      expect(_compare(after).differences, isEmpty);
      expect(duplicate.devices.first.id, isNot(view.devices.first.id));
      expect(
        duplicate.graphics.first.lineEnds!.from.deviceId,
        duplicate.devices.first.id,
      );
      expect(
        duplicate.graphics.first.lineEnds!.to.deviceId,
        duplicate.devices[1].id,
      );
      expect(duplicate.graphics.first.id, isNot(view.graphics.first.id));
      expect(buildBom(after).components, hasLength(3));
      final selection = SchematicSelection.capture(p, view, {
        view.graphics.first.id,
      });
      expect(selection.sheet.graphics.single.lineEnds, isNull);
      expect(selection.sheet.lineSourceId, isNull);
    },
  );
}
