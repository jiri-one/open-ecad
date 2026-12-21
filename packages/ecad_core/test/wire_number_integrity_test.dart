// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'address_scene.dart';
import 'junction_scene.dart' as junction;
import 'numbered_scene.dart';
import 'support.dart';

WireNumberReview _review(ProjectEngine engine, List<EcadCommand> commands) {
  final before = engine.project;
  try {
    engine.execute(commands);
  } on WireNumberReview catch (review) {
    expect(engine.project, same(before));
    return review;
  }
  fail('Expected a wire-number decision');
}

void main() {
  test(
    'printed continuation addresses separate the same shape aliases as wire numbers',
    () {
      final p = DemoProject.create().copyWith(
        continuationLinks: const [
          ContinuationLink(id: 'link_signal', label: 'Đ17'),
          ContinuationLink(id: 'link_earth', label: 'Ð17'),
        ],
      );
      final addresses = ProjectResolver(p).addresses;
      final signal = addresses.continuation('link_signal')!;
      final earth = addresses.continuation('link_earth')!;
      expect(printedTextKey(signal), isNot(printedTextKey(earth)));
      expect(
        addresses
            .occurrences(signal.replaceAll('Đ', 'Ɖ'))
            .map((h) => h.ref.ownerId),
        unorderedEquals(['marker_a', 'marker_b']),
      );
      expect(
        addresses.occurrences(earth.replaceAll('Ð', 'Đ')).single.ref.ownerId,
        'marker_pe',
      );
    },
  );

  test(
    'CSV quoting, shape keys and series find the same segment after reopening',
    () {
      final p = DemoProject.create();
      final engine = ProjectEngine(p)..execute([
        WireNumbering(p)
            .preview(
              scope: WireNumberScope.sheet,
              fixed: [(wireId: 'wire_coil', number: '+Đ 17')],
            )
            .command,
      ]);
      final project = EcadProject.fromJson(
        jsonDecode(jsonEncode(engine.project)),
      );
      final resolver = ProjectResolver(project);
      final tools = ProjectReadTools(project);
      for (final text in [csvCellText('+Đ 17'), '+Ð  017', '+Ɖ 17']) {
        final match = tools.call('get_net', {
          'wireNumber': text,
          'series': 'sheet_control',
        });
        expect((match['wireMatch'] as Map)['wireId'], 'wire_coil');
        expect((match['wireMatch'] as Map)['storedNumber'], '+Đ 17');
        final search = PropertySearch(
          text,
          key: DeviceProperty.wireNumber,
          series: 'sheet_control',
        );
        expect(
          search.preview(resolver, 'en').matches.single.property.wire!.wireId,
          'wire_coil',
        );
        expect(
          PropertySearch(
            text,
            key: DeviceProperty.wireNumber,
            wireSheetId: 'sheet_contact',
          ).preview(resolver, 'en').matches,
          isEmpty,
        );
      }
    },
  );

  test(
    'a reused registry keeps contextual labels bound to the current revision',
    () {
      final p = printedForms('en');
      final engine = ProjectEngine(p)
        ..execute([WireNumbering(p).preview().command]);
      final before = engine.project;
      final original = ProjectResolver(before);
      final tier = original.requireSheet('right');
      final strip = before.terminalStripById('strip_b')!;
      final label = original.addresses.stripLabel(strip);
      final mark = original.requireSheet('page1').wires.single.from;
      final csv = csvCellText(original.addresses.endpoint(mark)!);
      void check() {
        final current = engine.project;
        final now = ProjectResolver(current);
        expect(now.addressesReady, isTrue);
        final tools = ProjectReadTools(current);
        final refs = now.addresses.occurrences('1').toList();
        expect(refs, hasLength(5));
        for (final hit in [
          ...refs,
          ...now.addresses.occurrences(csv),
          ...now.addresses.occurrences(label),
        ]) {
          expect(hit.sheet, same(current.sheetById(hit.sheet.id)));
        }
        expect(now.endpointByDesignation(null, csv, forNet: true), mark);
        expect(
          () => tools.call('get_net', {'designation': '1'}),
          throwsA(isA<AmbiguousPort>()),
        );
        final expected =
            tools.call('get_net', {
              'endpoint': tier.wires.single.to.toJson(),
            })['items'];
        for (final lookup in [
          {'designation': csvCellText(label)},
          {'stripId': strip.id, 'designation': '1'},
          {'designation': '$label:1'},
        ]) {
          expect(tools.call('get_net', lookup)['items'], expected);
        }
      }

      check();
      for (final sheet in [tier, original.requireSheet('page1')]) {
        engine.execute([
          UpdateWire(sheet.id, sheet.wires.single.copyWith(colorCode: 'BN')),
        ]);
        check();
        engine.undo();
        check();
        engine.redo();
        check();
      }
    },
  );

  test(
    'wire edits keep device names and local pin IDs in the current index',
    () {
      for (final p in [
        localPortShadow('cs', pin: 'A1', block: true),
        nameCollision('en', accent: true, block: true),
      ]) {
        final engine = ProjectEngine(p)
          ..execute([WireNumbering(p).preview().command]);
        final original = ProjectResolver(engine.project);
        final names = {
          for (final c in p.components) c.id: original.fullDesignation(c),
        };
        final sheet = p.pages.last;
        final wire = sheet.wires.single;
        final expected = original.addresses.endpoint(wire.to)!;
        void check() {
          final current = engine.project;
          final resolver = ProjectResolver(current);
          expect(resolver.addressesReady, isTrue);
          final copy = ProjectResolver(
            EcadProject.fromJson(jsonDecode(jsonEncode(current))),
          );
          for (final index in [resolver, copy]) {
            final page = index.requireSheet(sheet.id);
            expect(index.addresses.endpoint(wire.to), expected);
            for (final c in index.project.components) {
              final name = index.fullDesignation(c);
              expect(name, names[c.id]);
              final owner =
                  index.addresses.occurrences(csvCellText(name)).first;
              expect(owner.sheet, same(index.requireSheet(owner.sheet.id)));
              expect(
                owner.sheet.deviceById(owner.ref.ownerId)!.componentId,
                c.id,
              );
            }
            if (sheet.id == 'source') {
              final landing =
                  index.project.pages.first.wires.single.to as TerminalRef;
              final label = index.addresses.relativePort(landing, page)!;
              expect(label, '=A-XA:A1');
              expect(index.endpointByDesignation(page.id, label), landing);
              expect(index.endpointByDesignation(page.id, '-XA:A1'), wire.to);
              expect(
                () => index.endpointByDesignation(null, '-XA:A1'),
                throwsA(isA<AmbiguousPort>()),
              );
            } else {
              expect(index.addresses.conflicts, hasLength(2));
            }
          }
        }

        engine.execute([UpdateWire(sheet.id, wire.copyWith(colorCode: 'BN'))]);
        check();
        engine.undo();
        check();
        engine.redo();
        check();
      }
    },
  );

  test(
    'wire-only edits reuse issued names and resolve their current sheets',
    () {
      final p = pairedBook();
      final engine = ProjectEngine(p)
        ..execute([WireNumbering(p).preview().command]);
      final resolver = ProjectResolver(engine.project);
      for (final _ in resolver.prepareDrawing()) {}
      final address =
          resolver.addresses.endpoint(
            const TerminalRef(deviceId: 'd0', portId: 'port'),
          )!;
      final original = resolver.requireSheet('sheet0');
      final old = engine.project.wireNumbers!;
      for (final wire in [
        original.wires.single.copyWith(colorCode: 'BN'),
        original.wires.single.copyWith(
          waypoints: const [Vec2(220, 180), Vec2(340, 180)],
        ),
      ]) {
        engine.execute([UpdateWire(original.id, wire)]);
        final now = ProjectResolver(engine.project);
        final sheet = now.requireSheet(original.id);
        expect(now.addressesReady, isTrue);
        expect(now.addresses.occurrences(address).single.sheet, same(sheet));
        expect(now.continuations.occurrences('pairs').first.sheet, same(sheet));
        final other = p.pages[1].continuations.single;
        expect(now.continuations.counterparts(other).single.sheet, same(sheet));
        expect(
          now.continuations.drawingTargets(other).single.sheet,
          same(sheet),
        );
        expect(
          now.continuations
              .occurrence(sheetId: 'sheet0', markerId: 'm0')!
              .sheet,
          same(sheet),
        );
        expect(engine.project.wireNumbers, same(old));
        expect(
          WireNumbering(
            engine.project,
          ).labelsForSheet('sheet0').single.part.path.steps.single.wire,
          same(wire),
        );
        expect(original.wires.single.colorCode, isNot('BN'));
      }
      final before = engine.project;
      for (final offset in [
        const Vec2(double.nan, 2),
        const Vec2(3, double.infinity),
        Vec2(0, ProjectLimits.maxCoordinate + 1.0),
      ]) {
        expect(
          () => engine.execute([MoveWireNumber('w0', offset)]),
          throwsA(isA<EcadException>()),
        );
        expect(engine.project, same(before));
      }
      engine.execute([const MoveWireNumber('w0', Vec2(5, -3))]);
      final changed = WireNumbering(engine.project);
      expect(changed.bindingFor('w1')!.offsets['w0'], const Vec2(5, -3));
      expect(old.bindings.first.offsets, isEmpty);
      engine.undo();
      expect(WireNumbering(engine.project).bindingFor('w1')!.offsets, isEmpty);
      engine.redo();
      expect(
        WireNumbering(engine.project).bindingFor('w1')!.offsets['w0'],
        const Vec2(5, -3),
      );
    },
  );

  test(
    'every issued path needs approval before it gains a different outer pin',
    () {
      for (final scope in WireNumberScope.values) {
        for (var flags = 0; flags < 16; flags++) {
          final anchor = flags & 1;
          final side = (flags >> 1) & 1;
          final fixed = flags & 4 != 0;
          final locked = flags & 8 != 0;
          final base = pairedBook();
          final p =
              anchor == 0
                  ? base
                  : base.copyWith(
                    pages: [
                      base.pages.first.copyWith(number: '9'),
                      ...base.pages.skip(1),
                    ],
                  );
          final engine = ProjectEngine(p)..execute([
            WireNumbering(p)
                .preview(
                  scope: scope,
                  fixed: [if (fixed) (wireId: 'w$anchor', number: 'PAIR8')],
                )
                .command,
          ]);
          if (locked) engine.execute([const SetSheetLocked('sheet2', true)]);
          final old = engine.project;
          final command = [
            UpdateContinuationMarker(
              'sheet$side',
              p.pages[side].continuations.single.copyWith(pairGroup: 'spare'),
            ),
          ];
          if (locked) {
            expect(
              () => engine.execute(command),
              throwsA(
                isA<EcadException>().having(
                  (e) => e.code,
                  'code',
                  'locked_sheet',
                ),
              ),
            );
            expect(engine.project, same(old));
            continue;
          }
          final review = _review(engine, command);
          expect(
            review.changes.map((c) => c.kind),
            everyElement(
              anyOf(
                WireNumberChangeKind.reconnected,
                WireNumberChangeKind.merged,
              ),
            ),
          );
          engine.execute(
            command,
            wireApproval: review.approve([for (final _ in review.changes) 0]),
          );
          final numbers = WireNumbering(engine.project);
          expect(numbers.bindingFor('w$side'), same(numbers.bindingFor('w2')));
          for (final b in old.wireNumbers!.bindings) {
            final next =
                engine.project.wireNumbers!.bindings
                    .where((n) => n.id == b.id)
                    .firstOrNull;
            if (next == null) {
              expect(
                review.changes.expand((c) => c.previous).map((v) => v.id),
                contains(b.id),
              );
              expect([
                ...engine.project.wireNumbers!.series.reserved,
                ...engine.project.wireNumbers!.pendingReservations,
              ], contains(b.number));
              continue;
            }
            expect(next.number, b.number);
            if ({b.from, b.to}.containsAll({next.from, next.to})) continue;
            expect(
              review.changes.expand((c) => c.previous).map((v) => v.id),
              contains(b.id),
            );
          }
          engine.undo();
          expect(engine.project.sameContent(old), isTrue);
          engine.redo();
          requireValidProject(engine.project);
        }
      }
    },
  );

  test('a fixed number is occupied across all sheets before any transfer', () {
    final p = pairedBook(spareOn: 2);
    expect(
      () => WireNumbering(p).preview(
        scope: WireNumberScope.sheet,
        fixed: [
          (wireId: 'w1', number: 'FIX77'),
          (wireId: 'extraWire', number: 'FIX77'),
        ],
      ),
      throwsA(
        isA<EcadException>().having(
          (e) => e.code,
          'code',
          'wire_number_in_use',
        ),
      ),
    );
  });

  for (final fixed in ['P-1', 'P-7']) {
    test(
      'a supply change checks the remote fixed number $fixed before saving',
      () {
        final pair = pairedBook();
        final p = pair.copyWith(
          components: [pair.components.first, pair.components.last],
          continuationLinks: const [
            ContinuationLink(id: 'common', label: 'SUPPLY'),
          ],
          pages: [
            for (final sheet in [pair.pages.first, pair.pages.last])
              sheet.copyWith(
                continuations: [
                  sheet.continuations.single.copyWith(
                    linkId: 'common',
                    glyph: ContinuationGlyph.arrow,
                    pairGroup: null,
                  ),
                ],
              ),
          ],
        );
        final issue = WireNumbering(p).preview(
          scope: WireNumberScope.potentialKind,
          ranges: const [WireNumberRange(1, 1)],
          fixed: [(wireId: 'w2', number: fixed)],
        );
        final before = (ProjectEngine(p)..execute([issue.command])).project;
        final sheet = before.pages.first;
        final edit = UpdateContinuationMarker(
          sheet.id,
          sheet.continuations.single.copyWith(
            glyph: ContinuationGlyph.potential,
          ),
        );
        expect(before.wireNumbers!.bindings.map((b) => b.number), [
          'U-2',
          fixed,
        ]);
        for (final full in [true, false]) {
          final engine = ProjectEngine(before);
          final changes = [if (full) UpdateSheet(sheet), edit];
          if (fixed == 'P-1') {
            expect(
              () => engine.execute(changes),
              throwsA(
                isA<EcadException>().having(
                  (e) => e.code,
                  'code',
                  'wire_number_in_use',
                ),
              ),
              reason: 'full=$full',
            );
            expect(engine.project, same(before));
            expect(engine.canUndo, isFalse);
          } else {
            engine.execute(changes);
            final saved = EcadProject.fromJson(
              jsonDecode(jsonEncode(engine.project)),
            );
            requireValidProject(saved);
            expect(WireNumbering(saved).bindingFor('w2')!.number, fixed);
            expect(
              saved.pages.first.continuations.single.glyph,
              ContinuationGlyph.potential,
            );
            expect(engine.undo(), isTrue);
            expect(engine.project.sameContent(before), isTrue);
          }
        }
      },
    );
  }

  test('a draft retains its supply group without issuing new labels there', () {
    final pair = pairedBook();
    final source = pair.pages.first;
    final p = pair.copyWith(
      pages: [
        source.copyWith(
          continuations: [
            source.continuations.single.copyWith(
              glyph: ContinuationGlyph.potential,
              pairGroup: null,
            ),
          ],
        ),
        pair.pages.last.copyWith(
          continuations: [
            pair.pages.last.continuations.single.copyWith(
              linkId: 'other',
              pairGroup: null,
            ),
          ],
        ),
      ],
      components:
          pair.components
              .where((c) => c.id != pair.pages[1].devices.single.componentId)
              .toList(),
      continuationLinks: const [
        ContinuationLink(id: 'pairs', label: 'L1'),
        ContinuationLink(id: 'other', label: 'Other'),
      ],
      sheetProfiles: const [
        SheetProfile(
          id: 'draft',
          name: 'Draft',
          base: SheetType.multiLine,
          analysed: false,
        ),
      ],
    );
    final engine = ProjectEngine(p)..execute([
      WireNumbering(p).preview(scope: WireNumberScope.potentialKind).command,
    ]);
    final before = engine.project.wireNumbers!;
    expect(before.bindings.map((b) => b.number), ['P-1', 'U-1']);
    engine.execute([const AssignSheetProfile('sheet0', 'draft')]);
    final saved = EcadProject.fromJson(jsonDecode(jsonEncode(engine.project)));
    requireValidProject(saved);
    expect(saved.wireNumbers!.toJson(), before.toJson());
    final draft = WireNumbering(saved);
    expect(draft.preview().rowsFor(saved).map((r) => r.target.firstWireId), [
      'w2',
    ]);
    expect(draft.labelsForSheet('sheet0').single.binding.number, 'P-1');
    expect(
      PotentialIndex(saved).ofWire(saved.pages.first.wires.single),
      isNull,
    );
    engine.execute([const AssignSheetProfile('sheet0', '')]);
    expect(engine.project.wireNumbers!.toJson(), before.toJson());
  });

  for (final scope in WireNumberScope.values) {
    test('a sheet edit preserves remote labels and respects $scope', () {
      final paired = pairedBook();
      final local = Sheet(
        id: 'local',
        number: '0',
        name: 'Local',
        structure: StructureContext(
          functionPath: scope == WireNumberScope.structure ? ['A'] : [],
        ),
      );
      final project = paired.copyWith(
        pages: [local, ...paired.pages],
        continuationLinks: [
          ...paired.continuationLinks,
          const ContinuationLink(id: 'from', label: 'From'),
          const ContinuationLink(id: 'to', label: 'To'),
        ],
      );
      final engine = ProjectEngine(project)..execute([
        WireNumbering(project).preview(scope: scope, reserved: ['2']).command,
      ]);
      final initial = WireNumbering(engine.project);
      final remote = initial.bindingFor('w0');
      expect(remote, same(initial.bindingFor('w1')));
      for (var n = 0; n < 3; n++) {
        final wire = Wire(
          id: 'added$n',
          from: ContinuationRef(markerId: 'from$n'),
          to: ContinuationRef(markerId: 'to$n'),
        );
        final y = 100.0 + n * 100;
        final before = engine.project;
        final commands = [
          for (final left in [true, false])
            AddContinuationMarker(
              local.id,
              ContinuationMarker(
                id: left ? 'from$n' : 'to$n',
                linkId: left ? 'from' : 'to',
                position: Vec2(left ? 100 : 400, y),
                direction: left ? PortSide.right : PortSide.left,
              ),
            ),
          AddWire(local.id, wire),
        ];
        final full = ProjectEngine(before)
          ..execute([UpdateSheet(before.pages.first), ...commands]);
        engine.execute(commands);
        final actual = WireNumbering(engine.project);
        final expected = WireNumbering(full.project);
        expect(
          engine.project.wireNumbers!.toJson(),
          full.project.wireNumbers!.toJson(),
        );
        expect(actual.bindingFor('w0'), same(remote));
        expect(actual.bindingFor('w1'), same(remote));
        expect(actual.labelsForSheet(local.id), hasLength(n + 1));
        for (final t in expected.targets) {
          expect(
            actual.bindingFor(t.firstWireId)!.toJson(),
            expected.bindingFor(t.firstWireId)!.toJson(),
          );
        }
        final saved = EcadProject.fromJson(
          jsonDecode(jsonEncode(engine.project)),
        );
        requireValidProject(saved);
        expect(engine.undo(), isTrue);
        expect(WireNumbering(engine.project).bindingFor(wire.id), isNull);
        expect(engine.redo(), isTrue);
        expect(
          WireNumbering(engine.project).bindingFor(wire.id)!.toJson(),
          WireNumbering(saved).bindingFor(wire.id)!.toJson(),
        );
        engine.execute([
          UpdateWire(local.id, wire.copyWith(from: wire.to, to: wire.from)),
        ]);
        expect(
          WireNumbering(engine.project).bindingFor(wire.id)!.id,
          actual.bindingFor(wire.id)!.id,
        );
        requireValidProject(
          EcadProject.fromJson(jsonDecode(jsonEncode(engine.project))),
        );
      }
    });
  }

  test('a removed parallel path cannot replace an independent binding', () {
    const a = TerminalRef(deviceId: 'a', portId: 'port');
    const b = TerminalRef(deviceId: 'b', portId: 'port');
    final p = syntheticProject(
      id: 'parallel',
      name: 'Parallel',
      pages: [
        Sheet(
          id: 'sheet',
          number: '1',
          name: 'Parallel conductors',
          devices: [
            block('a', const Vec2(120, 220), PortSide.right),
            block('b', const Vec2(620, 220), PortSide.left),
          ],
          corners: const [
            ConnectionCorner(
              id: 'left',
              position: Vec2(210, 430),
              orientation: CornerOrientation.bottomLeft,
            ),
            ConnectionCorner(
              id: 'right',
              position: Vec2(530, 430),
              orientation: CornerOrientation.bottomRight,
            ),
          ],
          wires: [
            Wire(id: 'straight', from: a, to: b),
            Wire(
              id: 'detour1',
              from: a,
              to: const CornerRef(cornerId: 'left', portId: 'a'),
            ),
            Wire(
              id: 'detour2',
              from: const CornerRef(cornerId: 'left', portId: 'b'),
              to: const CornerRef(cornerId: 'right', portId: 'a'),
            ),
            Wire(
              id: 'detour3',
              from: const CornerRef(cornerId: 'right', portId: 'b'),
              to: b,
            ),
          ],
        ),
      ],
    );
    final e = ProjectEngine(p)..execute([
      WireNumbering(
        p,
      ).preview(fixed: [(wireId: 'straight', number: 'F7')]).command,
    ]);
    final old = WireNumbering(e.project);
    final detour = old.bindingFor('detour1')!;
    const commands = [DeleteWire('sheet', 'straight')];
    final review = _review(e, commands);
    expect(review.changes.single.kind, WireNumberChangeKind.removed);
    expect(
      review.changes.single.previous.single,
      same(old.bindingFor('straight')),
    );
    e.execute(commands, wireApproval: review.approve([0]));
    expect(e.project.wireNumbers!.series.reserved, ['F7']);
    expect(e.project.wireNumbers!.bindings.single.toJson(), detour.toJson());
    e.undo();
    expect(e.project.sameContent(old.project), isTrue);
    e.redo();
    expect(e.project.wireNumbers!.bindings.single.toJson(), detour.toJson());
  });

  test(
    'a new partner requires confirmation even with one fixed and one automatic number',
    () {
      final p = pairedBook();
      final engine = ProjectEngine(p)..execute([
        WireNumbering(p).preview(fixed: [(wireId: 'w1', number: 'F7')]).command,
      ]);
      final original = WireNumbering(engine.project).bindingFor('w1')!;
      final edit = [
        UpdateContinuationMarker(
          'sheet1',
          p.pages[1].continuations.single.copyWith(pairGroup: 'spare'),
        ),
      ];
      final review = _review(engine, edit);
      final decision = review.changes.single;
      expect(decision.kind, WireNumberChangeKind.merged);
      expect(decision.previous, engine.project.wireNumbers!.bindings);
      expect(decision.alternatives.single.id, original.id);
      expect(
        decision.targets.single.sheets.map((s) => s.id),
        unorderedEquals(['sheet1', 'sheet2']),
      );
      engine.execute(edit, wireApproval: review.approve([0]));
      final next = WireNumbering(engine.project);
      expect(next.bindingFor('w1'), same(next.bindingFor('w2')));
      expect(next.bindingFor('w2')!.id, original.id);
      expect(next.bindingFor('w2')!.number, 'F7');
      expect(engine.project.wireNumbers!.series.reserved, ['1']);
      expect(next.bindingFor('w0')!.number, '2');
    },
  );

  test(
    'paired paths occupy every sheet when issuing and validating a series',
    () {
      final p = pairedBook(spareOn: 1);
      final engine = ProjectEngine(p)..execute([
        WireNumbering(p).preview(scope: WireNumberScope.sheet).command,
      ]);
      final index = WireNumbering(engine.project);
      expect(index.bindingFor('w0'), same(index.bindingFor('w1')));
      expect(index.labelsForSheet('sheet1').map((i) => i.binding.number), [
        '1-1',
        '2-1',
      ]);
      final json =
          jsonDecode(jsonEncode(engine.project)) as Map<String, dynamic>;
      requireValidProject(EcadProject.fromJson(json));
      json['wireNumbers']['bindings'][1]['number'] = '01-01';
      expect(
        () => requireValidProject(EcadProject.fromJson(json)),
        throwsA(isA<EcadException>()),
      );
    },
  );

  test(
    'locked wire numbers keep their positions, reservations and visibility',
    () {
      final p = DemoProject.create();
      final engine =
          ProjectEngine(p)
            ..execute([
              WireNumbering(p)
                  .preview(
                    start: 7,
                    reserved: ['7'],
                    ranges: [const WireNumberRange(8, 9)],
                  )
                  .command,
            ])
            ..execute([const MoveWireNumber('wire_coil', Vec2(12, -5))])
            ..execute([SetSheetLocked(p.pages.first.id, true)]);
      final index = WireNumbering(engine.project);
      final old = index.bindingFor('wire_coil')!;
      expect(old.number, '10');
      final locked = throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'locked_sheet'),
      );
      expect(() => index.preview(reserved: []), locked);
      expect(() => index.preview(ranges: []), locked);
      expect(() => engine.execute([const ClearWireNumbers()]), locked);
      expect(
        () => engine.execute([const MoveWireNumber('wire_coil', Vec2.zero)]),
        locked,
      );
      expect(
        () => engine.execute([const SetWireNumberVisibility(false)]),
        locked,
      );
      expect(WireNumbering(engine.project).bindingFor('wire_coil'), same(old));
      expect(engine.project.wireNumbers!.visible, isTrue);
    },
  );

  for (final visible in [true, false]) {
    test(
      'visibility from $visible reports exactly the affected locked sheets',
      () {
        final demo = DemoProject.create();
        final p = demo.copyWith(
          pages: [
            ...demo.pages,
            Sheet(id: 'empty', number: '04', name: 'Spare'),
          ],
        );
        final engine = ProjectEngine(p)
          ..execute([WireNumbering(p).preview().command]);
        if (!visible) engine.execute([const SetWireNumberVisibility(false)]);
        for (final id in ['sheet_control', 'sheet_contact', 'empty']) {
          engine.execute([SetSheetLocked(id, true)]);
        }
        final before = engine.project;
        final history = engine.undoHistory.length;
        expect(WireNumbering(before).visibilityLocked, isTrue);
        final toggle = [SetWireNumberVisibility(!visible)];
        expect(
          () => engine.execute(toggle),
          throwsA(
            isA<EcadException>()
                .having((e) => e.code, 'code', 'locked_sheet')
                .having(
                  (e) => e.message,
                  'message',
                  Msg.lockedSheetPrint('01, 02').render(),
                ),
          ),
        );
        expect(engine.project, same(before));
        expect(engine.undoHistory, hasLength(history));
        engine.execute([const SetSheetLocked('sheet_control', false)]);
        engine.execute([const SetSheetLocked('sheet_contact', false)]);
        final unlocked = engine.project;
        expect(WireNumbering(unlocked).visibilityLocked, isFalse);
        engine.execute(toggle);
        expect(engine.project.wireNumbers!.visible, !visible);
        expect(engine.project.sheetById('empty')!.locked, isTrue);
        expect(engine.undo(), isTrue);
        expect(engine.project.sameContent(unlocked), isTrue);
      },
    );
  }

  test(
    'a local addition skips remote shared reservations and numbers in transit',
    () {
      final shared = terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 300),
        'c': Vec2(200, 500),
      });
      final rail = junction.scene(crossing: false);
      final project = shared.copyWith(
        components: [...shared.components, ...rail.components],
        continuationLinks: const [
          ContinuationLink(id: 'from', label: 'From'),
          ContinuationLink(id: 'to', label: 'To'),
        ],
        pages: [
          ...shared.pages,
          rail.pages.single.copyWith(number: '2'),
          Sheet(id: 'new', name: 'New', number: '3'),
        ],
      );
      final engine = ProjectEngine(project)..execute([
        WireNumbering(project)
            .preview(
              fixed: [
                for (final t in WireNumbering(shared).targets)
                  (wireId: t.firstWireId, number: '1'),
              ],
            )
            .command,
      ]);
      final transfer =
          WireNumberTransfer.capture(engine.project, {'west', 'east'}, 'cut')!;
      engine.execute([
        DeleteDevices('diagram', {'west', 'east'}),
      ], cutNumbers: transfer);
      final edit = [
        DeleteDevices('sheet', {'c'}),
      ];
      final review = _review(engine, edit);
      engine.execute(edit, wireApproval: review.approve([0]));
      final previous = engine.project;
      final add = [
        for (final first in [true, false])
          AddContinuationMarker(
            'new',
            ContinuationMarker(
              id: first ? 'ma' : 'mb',
              linkId: first ? 'from' : 'to',
              position: Vec2(first ? 100 : 400, 200),
              direction: first ? PortSide.right : PortSide.left,
            ),
          ),
        AddWire(
          'new',
          Wire(
            id: 'added',
            from: const ContinuationRef(markerId: 'ma'),
            to: const ContinuationRef(markerId: 'mb'),
          ),
        ),
      ];
      engine.execute(add);
      final full = ProjectEngine(previous)
        ..execute([UpdateSheet(previous.pages.last), ...add]);
      final book = engine.project.wireNumbers!;
      expect(book.toJson(), full.project.wireNumbers!.toJson());
      expect(book.pendingReservations, ['1']);
      expect(book.pendingBindings.single.number, '2');
      for (final number in ['03', 'Α17', '3\u200B']) {
        final damaged = jsonDecode(jsonEncode(engine.project));
        damaged['wireNumbers']['pendingMoves'][0]['bindings'][0]['number'] =
            number;
        expect(
          () => requireValidProject(EcadProject.fromJson(damaged)),
          throwsA(isA<EcadException>()),
        );
      }
      expect(
        WireNumbering(engine.project).occurrences('3').single.wireId,
        'added',
      );
      requireValidProject(
        EcadProject.fromJson(jsonDecode(jsonEncode(engine.project))),
      );
      expect(engine.undo(), isTrue);
      expect(engine.project.sameContent(previous), isTrue);
      expect(engine.redo(), isTrue);
      expect(engine.project.wireNumbers!.toJson(), book.toJson());
    },
  );

  test(
    'reservation becomes permanent when the last shared binding is released',
    () {
      final p = terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 300),
        'c': Vec2(200, 500),
      });
      final engine = ProjectEngine(p)..execute([
        WireNumbering(p)
            .preview(
              fixed: [
                for (final t in WireNumbering(p).targets)
                  (wireId: t.firstWireId, number: 'F7'),
              ],
            )
            .command,
      ]);
      final edit = [
        DeleteDevices('sheet', {'c'}),
      ];
      final review = _review(engine, edit);
      expect(review.changes.single.stillUsed, isTrue);
      engine.execute(edit, wireApproval: review.approve([0]));
      final book = engine.project.wireNumbers!;
      expect(book.bindings.single.number, 'F7');
      expect(book.series.reserved, isEmpty);
      expect(book.pendingReservations, ['F7']);
      final reloaded = ProjectEngine(
        EcadProject.fromJson(jsonDecode(jsonEncode(engine.project))),
      );
      final last = [
        DeleteDevices('sheet', {'a'}),
      ];
      final release = _review(reloaded, last);
      expect(release.changes.single.stillUsed, isFalse);
      reloaded.execute(last, wireApproval: release.approve([1]));
      expect(reloaded.project.wireNumbers!.series.reserved, ['F7']);
      expect(reloaded.project.wireNumbers!.pendingReservations, isEmpty);
      reloaded.undo();
      expect(reloaded.project.sameContent(engine.project), isTrue);
    },
  );

  test(
    'draft filtering affects reports and issuance but preserves existing bindings',
    () {
      final p = DemoProject.create();
      final engine = ProjectEngine(p)..execute([
        WireNumbering(
          p,
        ).preview(fixed: [(wireId: 'wire_coil', number: 'F7')]).command,
      ]);
      final old = WireNumbering(engine.project).bindingFor('wire_coil')!;
      engine.execute([
        const DefineSheetProfile(
          SheetProfile(
            id: 'draft',
            name: 'Draft',
            base: SheetType.multiLine,
            analysed: false,
          ),
        ),
        const AssignSheetProfile('sheet_control', 'draft'),
      ]);
      final draft = WireNumbering(engine.project);
      expect(draft.targetFor('wire_coil'), isNull);
      expect(draft.labelsForSheet('sheet_control').single.binding.number, 'F7');
      final proposal = draft.preview(start: 7, fixed: []);
      expect(
        proposal.rowsFor(engine.project).map((r) => r.target.firstWireId),
        isNot(contains('wire_coil')),
      );
      engine.execute([proposal.command]);
      expect(engine.project.wireNumbers!.series.reserved, isEmpty);
      engine.execute([const AssignSheetProfile('sheet_control', '')]);
      expect(
        WireNumbering(engine.project).bindingFor('wire_coil')!.toJson(),
        old.toJson(),
      );
    },
  );

  test('a placement conflict takes precedence over a number review', () {
    const a = TerminalRef(deviceId: 'a', portId: 'bottom');
    const b = TerminalRef(deviceId: 'b', portId: 'top');
    final p = terminalProject(const {'a': Vec2(200, 100), 'b': Vec2(200, 400)});
    final e = ProjectEngine(p)..execute([WireNumbering(p).preview().command]);
    final clamp = createTerminalComponent(
      componentId: 'middle',
      deviceId: 'x',
      stripId: 'strip',
      number: '3',
      position: const Vec2(200, 250),
    );
    final commands = [
      AddComponent(clamp.component),
      InsertIntoWire('sheet', from: a, to: b, device: clamp.device),
    ];
    var placementChecks = 0;
    final preview = SchematicPreview(
      e.project,
      'sheet',
      commands,
      checkPlacement: (_, _, _) {
        placementChecks++;
        throw const EcadException(Msg.occupied, code: 'symbol_overlap');
      },
    );
    expect(preview.state, PreviewState.rejected);
    expect(preview.problem!.code, 'symbol_overlap');
    expect(preview.added, isNotEmpty);
    expect(placementChecks, 1);
    expect(
      () => preview.commit(e),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'symbol_overlap'),
      ),
    );
    expect(placementChecks, 1);
    expect(e.project.pages.single.devices, hasLength(2));
  });
}
