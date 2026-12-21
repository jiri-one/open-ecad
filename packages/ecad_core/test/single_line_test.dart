// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'single_line_fixture.dart';
import 'wire_insertion_test.dart' show failsWith;

void main() {
  test('unknown port names never infer phase order from the function', () {
    final p = feederViews(multi: false);
    final s = p.pages.single, q = s.devices.first;
    final block = q.symbol as PortBlockSpec;
    final ports = [
      for (final (i, port) in block.ports.indexed)
        if (i < 2)
          port.copyWith(id: 'user$i', terminalId: block.ports[1 - i].terminalId)
        else
          port,
    ];
    final custom = q.copyWith(
      symbol: block.copyWith(ports: ports),
      manualPorts: ManualPorts(ports.map((p) => p.id)),
    );
    final project = p.copyWith(
      pages: [
        s.copyWith(devices: [custom, ...s.devices.skip(1)]),
      ],
    );
    requireValidProject(project);
    final preview = SingleLineIndex(project).preview(s.id);
    expect(preview.issues.single.code, 'ambiguous_mapping');
    expect(preview.issues.single.deviceId, q.id);
    expect(preview.sheet.devices.map((d) => d.componentId), ['K1', 'M1']);
  });

  test('the conflicting occurrence stays reachable after a sheet reorder', () {
    final p = feederViews();
    final m = p.pages.last, s = p.pages.first;
    final q = m.devices.first;
    final other = Sheet(
      id: 'extra',
      name: 'Extra',
      number: '3',
      devices: [
        q.copyWith(
          id: 'wrong',
          symbol: BuiltinSymbolSpec(
            kind: DeviceKind.fuse3,
            bindings: (q.symbol as BuiltinSymbolSpec).bindings,
          ),
        ),
      ],
    );
    for (final pages in [
      [s, m, other],
      [other, m, s],
    ]) {
      final project = p.copyWith(pages: pages);
      requireValidProject(project);
      final row = SingleLineIndex(
        project,
      ).rows.singleWhere((r) => r.device.componentId == q.componentId);
      expect(row.status, LineViewStatus.mismatch);
      expect(row.single!.device.id, 's_Q1');
      expect(row.multi!.device.id, 'wrong');
    }
  });

  for (final single in [true, false]) {
    test(
      'a connection via a remote sheet returns to the local ${single ? "single" : "multi"}-line feeder',
      () {
        final project = feederViews(single: single, multi: !single);
        final source = project.pages.single;
        final count = single ? 1 : 3;
        final links = <ContinuationLink>[];
        final local = <ContinuationMarker>[], remote = <ContinuationMarker>[];
        final ends = <Wire>[], returns = <Wire>[];
        for (final (i, wire) in source.wires.take(count).indexed) {
          ContinuationRef end(String id, PortSide direction, double y) {
            final link = '${id}_$i';
            links.add(ContinuationLink(id: link, label: link));
            final marker = ContinuationMarker(
              id: 'local_$link',
              linkId: link,
              position: Vec2(170 + 25.0 * i, y),
              direction: direction,
              manualOnly: true,
            );
            local.add(marker);
            remote.add(
              marker.copyWith(
                id: 'remote_$link',
                direction:
                    direction == PortSide.top ? PortSide.bottom : PortSide.top,
              ),
            );
            return ContinuationRef(markerId: marker.id);
          }

          ends.add(wire.copyWith(to: end('a', PortSide.top, 195)));
          ends.add(
            Wire(
              id: 'end_$i',
              from: end('b', PortSide.bottom, 230),
              to: wire.to,
            ),
          );
          returns.add(
            Wire(
              id: 'return_$i',
              from: ContinuationRef(markerId: 'remote_a_$i'),
              to: ContinuationRef(markerId: 'remote_b_$i'),
            ),
          );
        }
        final p = project.copyWith(
          continuationLinks: links,
          pages: [
            source.copyWith(
              wires: [...ends, ...source.wires.skip(count)],
              continuations: local,
            ),
            Sheet(
              id: 'remote',
              name: 'Return',
              number: '3',
              type: source.type,
              wires: returns,
              continuations: remote,
            ),
          ],
        );
        requireValidProject(p);
        final iterator = SingleLineIndex.prepare(p).iterator;
        expect(iterator.moveNext(), isTrue);
        expect(iterator.current, isNull);
        SingleLineIndex? result;
        while (iterator.moveNext()) {
          result = iterator.current;
        }
        final view = result!.preview(source.id);
        expect(view.sheet.devices, hasLength(3));
        expect(view.sheet.graphics, hasLength(single ? 6 : 2));
        expect(view.issues, isEmpty);
        expect(view.result.pages.last, same(p.pages.last));
        final linked = LineComparison.prepare(view.result, view.sheet.id).last!;
        expect(linked.differences, isEmpty);
        final cut = view.result.copyWith(
          pages: [
            ...view.result.pages.take(2),
            view.result.pages.last.copyWith(wires: []),
          ],
        );
        final diff = LineComparison.prepare(cut, view.sheet.id).last!;
        expect(diff.count, single ? 3 : 1);
        expect(
          diff.differences.map((d) => d.code),
          everyElement('connector_removed'),
        );
        final commands = decodeCommands(
          jsonDecode(jsonEncode(diff.preview().commands)),
        );
        final intact = ProjectEngine(view.result);
        expect(() => intact.execute(commands), failsWith('stale_projection'));
        expect(intact.project, same(view.result));
        expect(intact.undoHistory, isEmpty);
      },
    );
  }

  test('preview can pause between devices and between graphic routes', () {
    final base = feederViews(multi: false);
    final source = base.pages.single;
    int drawingSteps(Sheet sheet) {
      // Stop before candidate validation can contribute unrelated steps.
      final project = base.copyWith(
        pages: [sheet],
        revision: ProjectLimits.maxRevision,
      );
      requireValidProject(project);
      final steps = SingleLineIndex(project).previewSteps(sheet.id);
      var count = 0;
      expect(() {
        for (final step in steps) {
          expect(step, isNull);
          count++;
        }
      }, failsWith('limit_exceeded'));
      return count;
    }

    final disconnected = drawingSteps(source.copyWith(wires: const []));
    expect(disconnected, greaterThanOrEqualTo(source.devices.length));
    final routes = SingleLineIndex(base).preview(source.id).sheet.graphics;
    expect(routes, hasLength(6));
    expect(
      drawingSteps(source),
      greaterThanOrEqualTo(disconnected + routes.length),
    );
  });

  test('a sliced preview reuses only the exact source and sheet order', () {
    final base = feederViews(multi: false);
    final source = base.pages.single;
    final tail = Sheet(id: 'tail', name: 'Tail', number: '5');
    final project = base.copyWith(pages: [source, tail]);
    final index = SingleLineIndex(project);
    final steps = index.previewSteps(source.id).iterator;
    expect(steps.moveNext(), isTrue);
    expect(steps.current, isNull);
    final trial = ProjectEngine(project);
    late SingleLinePreview preview;
    while (steps.moveNext()) {
      if (steps.current case final ready?) preview = ready;
    }
    expect(trial.project, same(project));
    preview.apply(trial);
    expect(trial.project, same(preview.result));
    expect(trial.project.pages.last, same(tail));
    final append = ProjectEngine(project)..execute([preview.commands.first]);
    expect(append.project.pages.last.id, preview.sheet.id);
    final different = ProjectEngine(project.copyWith(name: 'Different'))
      ..execute(preview.commands);
    expect(different.project.name, 'Different');
    expect(different.project.pages.last, same(tail));
  });

  test('stacked points expand by physical pole without joining phases', () {
    final p = feederViews();
    requireValidProject(p);
    final views = SingleLineIndex(p);
    expect(
      views.rows.map((v) => v.status),
      everyElement(LineViewStatus.paired),
    );
    expect(views.conductors.map((c) => (c.from.label, c.to.label)), [
      ('2', '1'),
      ('4', '3'),
      ('6', '5'),
      ('2', 'U1'),
      ('4', 'V1'),
      ('6', 'W1'),
    ]);
    expect(views.differences, isEmpty);
    final m = p.pages.last;
    final changed = p.copyWith(
      pages: [
        p.pages.first,
        m.copyWith(wires: m.wires.where((w) => w.id != 'm_0_1_2').toList()),
      ],
    );
    final diff = SingleLineIndex(changed).differences.single;
    expect(diff.code, 'missing_multi');
    expect(diff.text.render('en'), contains('-Q1:6'));
    expect(diff.text.render('cs'), contains('-K1:5'));
  });
  test('pole count diagnostics follow stable sheet, device and port IDs', () {
    final p = feederViews(multi: false);
    final source = p.pages.single;
    final k = source.devices[1];
    final block = k.symbol as PortBlockSpec;
    final wire = source.wires.first;
    const local = ContinuationMarker(
      id: 'a',
      linkId: 'poles',
      position: Vec2(200, 220),
      direction: PortSide.top,
      manualOnly: true,
    );
    final remote = local.copyWith(id: 'b', direction: PortSide.bottom);
    final a = source.copyWith(
      devices: [source.devices.first],
      continuations: [local],
      wires: [wire.copyWith(to: const ContinuationRef(markerId: 'a'))],
    );
    final b = Sheet(
      id: 'remote',
      number: '3',
      name: 'K',
      type: source.type,
      devices: [
        k.copyWith(
          manualPorts: const ManualPorts.none(),
          symbol: block.copyWith(ports: [...block.ports]..removeAt(2)),
        ),
        source.devices.last,
      ],
      continuations: [remote],
      wires: [
        wire.copyWith(id: 'other', from: const ContinuationRef(markerId: 'b')),
        source.wires.last,
      ],
    );
    final project = p.copyWith(
      pages: [a, b],
      continuationLinks: [ContinuationLink(id: 'poles', label: 'P')],
    );
    requireValidProject(project);
    final linked = SingleLineIndex(project).preview(a.id).result;
    final view = linked.pages.singleWhere((s) => s.lineSourceId == a.id);
    final reference = SingleLineIndex(linked).differences.single;
    expect(reference.code, 'pole_count');
    expect(reference.sheetId, b.id);
    expect(reference.deviceId, k.id);
    for (final pages in [
      [a, b, view],
      [view, b, a],
    ]) {
      final reordered = linked.copyWith(pages: pages);
      expect(
        SingleLineIndex(reordered).differences.single.toJson(),
        reference.toJson(),
      );
      final diff = LineComparison.prepare(reordered, view.id).last!;
      expect(
        diff.issues.singleWhere((i) => i.code == 'pole_count').toJson(),
        reference.toJson(),
      );
    }
  });

  test('incompatible points do not imply even a partial set of phases', () {
    final p = feederViews(multi: false);
    final s = p.pages.single, d = s.devices[1];
    final block = d.symbol as PortBlockSpec;
    final next = d.copyWith(
      manualPorts: const ManualPorts.none(),
      symbol: PortBlockSpec(
        width: 32,
        height: 28,
        ports: [...block.ports]..removeAt(2),
      ),
    );
    final changed = p.copyWith(
      pages: [
        s.copyWith(devices: [s.devices.first, next, s.devices.last]),
      ],
    );
    requireValidProject(changed);
    final views = SingleLineIndex(changed);
    expect(views.differences.single.code, 'pole_count');
    expect(
      views.conductors.map((c) => c.from.ref.deviceId),
      everyElement('s_K1'),
    );
    expect(
      views.preview('s').issues.map((i) => i.code),
      contains('ambiguous_mapping'),
    );
  });

  test(
    'a custom stacked symbol compares by terminal and needs a known type to project',
    () {
      final p = feederViews();
      final q = p.components.first;
      final model = q.electrical!;
      final custom = q.copyWith(
        electrical: ElectricalModel(
          terminals: model.terminals,
          functions: [
            ComponentFunction(
              id: model.functions.single.id,
              name: 'Feeder',
              terminalIds: model.functions.single.terminalIds,
            ),
          ],
        ),
      );
      final both = p.copyWith(components: [custom, ...p.components.skip(1)]);
      requireValidProject(both);
      final index = SingleLineIndex(both);
      expect(index.rows.first.status, LineViewStatus.paired);
      expect(index.differences, isEmpty);
      final one = both.copyWith(pages: [both.pages.first]);
      final view = SingleLineIndex(one).preview('s');
      expect(view.issues.single.code, 'ambiguous_mapping');
      expect(view.issues.single.deviceId, 's_Q1');
      expect(view.sheet.devices.map((d) => d.componentId), ['K1', 'M1']);
      expect(view.sheet.graphics, hasLength(3));
    },
  );

  test('a new sheet fills the gap without replacing an existing drawing', () {
    final p = feederViews();
    final m = p.pages.last;
    final s = p.pages.first;
    final partial = s.copyWith(
      devices: s.devices.skip(1).toList(),
      wires: [s.wires.last],
    );
    final project = p.copyWith(pages: [m, partial]);
    final view = SingleLineIndex(project).preview('m');
    expect(view.sheet.devices.single.componentId, 'Q1');
    expect(view.sheet.graphics, isEmpty);
    expect(view.result.pages.map((p) => p.id), ['m', view.sheet.id, 's']);
    expect(view.result.pages.last, same(partial));
    expect(view.result.components, p.components);
    final engine = ProjectEngine(project);
    view.apply(engine);
    expect(engine.undoHistory, hasLength(1));
    engine.undo();
    expect(engine.project.sameContent(project), isTrue);
  });

  test('automatic phases compare and project like explicit conductors', () {
    final p = feederViews();
    final m = p.pages.last;
    final automatic = m.copyWith(
      devices: [
        for (final d in m.devices)
          d.copyWith(manualPorts: const ManualPorts.none()),
      ],
      wires: m.wires.skip(3).toList(),
    );
    final project = p.copyWith(pages: [p.pages.first, automatic]);
    requireValidProject(project);
    expect(ProjectResolver(project).wires(automatic), hasLength(6));
    expect(WiringReports(project).connections, isEmpty);
    final preferred = project.copyWith(
      wiringPriority: WiringPriority.multiLine,
    );
    expect(
      WiringReports(preferred).connections.where((r) => r.automatic),
      hasLength(3),
    );
    expect(SingleLineIndex(project).differences, isEmpty);
    final multi = project.copyWith(pages: [automatic]);
    expect(SingleLineIndex(multi).preview('m').sheet.graphics, hasLength(2));
  });

  for (final single in [true, false]) {
    test(
      'a reference view of a ${single ? "single" : "multi"}-line feeder adds no physical wires or devices',
      () {
        final p = feederViews(single: single, multi: !single);
        final source = p.pages.single;
        final engine = ProjectEngine(p);
        final index = SingleLineIndex(p);
        expect(
          index.rows.map((e) => e.status),
          everyElement(
            single ? LineViewStatus.planned : LineViewStatus.multiOnly,
          ),
        );
        final preview = index.preview(source.id);
        expect(engine.project, same(p));
        expect(preview.issues, isEmpty);
        expect(
          preview.sheet.type,
          single ? SheetType.multiLine : SheetType.singleLine,
        );
        expect(preview.sheet.devices, hasLength(3));
        expect(preview.sheet.graphics, hasLength(single ? 6 : 2));
        expect(preview.sheet.wires, isEmpty);
        expect(
          preview.sheet.devices.map((d) => d.mode),
          everyElement(OccurrenceMode.reference),
        );
        if (single) {
          expect(preview.sheet.devices.map((d) => d.kind), [
            DeviceKind.threePoleBreaker,
            DeviceKind.main3,
            DeviceKind.motor,
          ]);
        }
        preview.apply(engine);
        final after = engine.project;
        expect(after.sameContent(preview.result), isTrue);
        expect(buildBom(after).components, hasLength(3));
        expect(
          ConnectivityIndex.build(after).portNodes,
          ConnectivityIndex.build(p).portNodes,
        );
        expect(
          ConnectivityIndex.build(after).wires,
          ConnectivityIndex.build(p).wires,
        );
        expect(after.pages.first, same(source));
        expect(
          SingleLineIndex(after).rows.map((r) => r.status),
          everyElement(LineViewStatus.paired),
        );
        expect(SingleLineIndex(after).differences, isEmpty);
        expect(
          () => SingleLineIndex(after).preview(source.id),
          failsWith('no_projection'),
        );
        expect(engine.undoHistory, hasLength(1));
        expect(engine.undoLabel, contains(preview.sheet.number));
        engine.undo();
        expect(engine.project.sameContent(p), isTrue);
        engine.redo();
        expect(engine.project.sameContent(after), isTrue);
        final saved = EcadProject.fromJson(jsonDecode(jsonEncode(after)));
        expect(saved.sameContent(after), isTrue);
        final replay = ProjectEngine(p)..execute([
          for (final command in preview.commands)
            EcadCommand.fromJson(jsonDecode(jsonEncode(command))),
        ]);
        expect(replay.project.sameContent(after), isTrue);
      },
    );
  }
  test(
    'every supported feeder symbol can be shown both ways with the same physical bindings',
    () {
      for (final kind in [
        for (final k in DeviceKind.values)
          if (const {
                SymbolFunction.breaker,
                SymbolFunction.rcbo,
                SymbolFunction.rcd,
                SymbolFunction.disconnector,
                SymbolFunction.motorProtection,
                SymbolFunction.fuse,
                SymbolFunction.overload,
                SymbolFunction.mainContact,
              }.contains(k.function) &&
              definitionFor(k).poles != null)
            k,
        DeviceKind.motor,
        DeviceKind.transformer,
      ]) {
        final part = createBuiltinComponent(
          componentId: 'piece',
          deviceId: 'placed',
          kind: kind,
          designation: '-Q1',
          position: const Vec2(200, 190),
        );
        final p = EcadProject(
          id: 'p',
          name: 'test',
          components: [part.component],
          pages: [
            Sheet(
              id: 'source',
              name: 'Multi',
              number: '1',
              devices: [part.device],
            ),
          ],
        );
        final view = SingleLineIndex(p).preview('source').sheet;
        final block = view.devices.single;
        final project = p.copyWith(
          pages: [
            view.copyWith(
              devices: [block.copyWith(mode: OccurrenceMode.wiring)],
            ),
          ],
        );
        final restored =
            SingleLineIndex(project).preview(view.id).sheet.devices.single;
        expect(
          restored.symbol.toJson(),
          part.device.symbol.toJson(),
          reason: kind.name,
        );
        final ports = (block.symbol as PortBlockSpec).ports;
        expect(ports.map((p) => p.location).toSet(), hasLength(2));
        if (kind == DeviceKind.motor) expect(ports.last.side, PortSide.right);
      }
    },
  );

  test(
    'branches share one overview point and incomplete or crossed phases are reported',
    () {
      final branched = feederViews(single: false, branch: true);
      final preview = SingleLineIndex(branched).preview('m');
      expect(preview.sheet.devices, hasLength(4));
      expect(preview.sheet.graphics, hasLength(3));
      expect(preview.issues, isEmpty);
      final partial = SingleLineIndex(
        feederViews(single: false, phases: 2),
      ).preview('m');
      expect(partial.sheet.graphics, isEmpty);
      expect(partial.issues.map((v) => v.code), contains('incomplete_bundle'));
      final p = feederViews(single: false);
      final sheet = p.pages.single;
      final wires = sheet.wires;
      final changed = p.copyWith(
        pages: [
          sheet.copyWith(
            wires: [
              wires[0].copyWith(to: wires[1].to),
              wires[1].copyWith(to: wires[0].to),
              ...wires.skip(2),
            ],
          ),
        ],
      );
      final crossed = SingleLineIndex(changed).preview('m');
      expect(crossed.sheet.graphics, hasLength(1));
      expect(crossed.issues, isNotEmpty);
    },
  );

  test(
    'a projected auxiliary stays secondary and shares one description without synchronizing copies',
    () {
      final p = feederViews(multi: false);
      final k = p.components[1];
      final coil = createBuiltinComponent(
        componentId: 'K1',
        deviceId: 'coil',
        kind: DeviceKind.coil,
        designation: '-K1',
        position: const Vec2(710, 180),
      );
      final shared = k.copyWith(
        electrical: ElectricalModel(
          terminals: [
            ...k.electrical!.terminals,
            ...coil.component.electrical!.terminals,
          ],
          functions: [
            ...k.electrical!.functions,
            ...coil.component.electrical!.functions,
          ],
        ),
      );
      final project = p.copyWith(
        components: [p.components.first, shared, p.components.last],
        pages: [
          p.pages.first,
          Sheet(
            id: 'coil_sheet',
            name: 'Coil',
            number: '5',
            devices: [coil.device.copyWith(isMainFunction: true)],
          ),
        ],
      );
      final engine = ProjectEngine(project);
      final preview = SingleLineIndex(project).preview('s');
      preview.apply(engine);
      final projected = preview.sheet.devices.singleWhere(
        (d) => d.componentId == 'K1',
      );
      expect(projected.isMainFunction, isFalse);
      expect(preview.sheet.devices, hasLength(3));
      final resolver = ProjectResolver(engine.project);
      expect(resolver.mainOccurrence('K1')!.device.id, 'coil');
      expect(resolver.otherOccurrences(projected).map((o) => o.device.id), [
        'coil',
        's_K1',
      ]);
      final edit = UpdateComponent(shared.copyWith(description: 'Drive'));
      engine.execute([edit]);
      final after = engine.project;
      for (final page in after.pages) {
        final item = page.devices.singleWhere((d) => d.componentId == 'K1');
        expect(after.componentById(item.componentId)!.description, 'Drive');
      }
      engine.execute([edit]);
      expect(engine.project, same(after));
      expect(engine.undoHistory, hasLength(2));
      engine.undo();
      expect(engine.project.componentById('K1')!.description, 'Pump');
    },
  );

  test(
    'drafts stay out of comparison and a new view cannot be based on a stale or locked sheet',
    () {
      final p = feederViews();
      final s = p.pages.first;
      final draft = p.copyWith(
        sheetProfiles: [
          const SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ],
        pages: [s, p.pages.last.copyWith(profileId: 'draft')],
      );
      final index = SingleLineIndex(draft);
      expect(
        index.rows.map((v) => v.status),
        everyElement(LineViewStatus.planned),
      );
      expect(index.differences, isEmpty);
      expect(() => index.preview('m'), failsWith('not_analysed'));
      final preview = index.preview('s');
      final engine = ProjectEngine(draft)
        ..execute([const SetSheetLocked('s', true)]);
      final locked = engine.project;
      expect(() => preview.apply(engine), failsWith('stale_revision'));
      expect(
        () => SingleLineIndex(locked).preview('s'),
        failsWith('locked_sheet'),
      );
      expect(() => index.preview('unknown'), failsWith('missing_sheet'));
      expect(engine.undoHistory, hasLength(1));
      expect(engine.project, same(locked));
    },
  );

  test(
    'same physical functions reveal changed symbols and reversed terminal assignments',
    () {
      final p = feederViews();
      final m = p.pages.last;
      final q = m.devices.first;
      final bindings = (q.symbol as BuiltinSymbolSpec).bindings;
      final pins = bindings.keys.toList();
      for (final symbol in [
        BuiltinSymbolSpec(kind: DeviceKind.fuse3, bindings: bindings),
        BuiltinSymbolSpec(
          kind: DeviceKind.threePoleBreaker,
          bindings: {
            ...bindings,
            pins[0]: bindings[pins[1]]!,
            pins[1]: bindings[pins[0]]!,
          },
        ),
      ]) {
        final changed = p.copyWith(
          pages: [
            p.pages.first,
            m.copyWith(
              devices: [q.copyWith(symbol: symbol), ...m.devices.skip(1)],
            ),
          ],
        );
        requireValidProject(changed);
        final views = SingleLineIndex(changed);
        expect(views.rows.first.status, LineViewStatus.mismatch);
      }
    },
  );
}
