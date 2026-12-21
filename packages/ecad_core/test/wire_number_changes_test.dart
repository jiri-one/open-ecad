// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'junction_scene.dart' as junction;
import 'support.dart';

ProjectEngine _number(EcadProject project, {List<FixedWireNumber>? fixed}) {
  final numbers = WireNumbering(project);
  return ProjectEngine(project)..execute([
    numbers
        .preview(
          fixed:
              fixed ??
              [(wireId: numbers.targets.first.firstWireId, number: 'A')],
        )
        .command,
  ]);
}

WireNumberReview _review(ProjectEngine engine, List<EcadCommand> commands) {
  final original = engine.project;
  try {
    engine.execute(commands);
  } on WireNumberReview catch (e) {
    expect(engine.project, same(original));
    return e;
  }
  fail('Expected review');
}

void main() {
  test(
    'reversing a wire and moving bends preserve the identity, fixed value and offset',
    () {
      final p = junction.scene(crossing: false);
      final engine = _number(p);
      engine.execute([const MoveWireNumber('rail', Vec2(6, -8))]);
      final old = engine.project.wireNumbers!.bindings.single;
      final wire = p.pages.single.wires.single;
      engine.execute([
        UpdateWire(
          'diagram',
          wire.copyWith(
            from: wire.to,
            to: wire.from,
            waypoints: const [Vec2(260, 240)],
          ),
        ),
      ]);
      final b = engine.project.wireNumbers!.bindings.single;
      expect((b.id, b.number, b.fixed), (old.id, 'A', true));
      expect(b.offsets['rail'], const Vec2(6, -8));
      engine.undo();
      expect(engine.project.wireNumbers!.bindings.single, same(old));
    },
  );

  for (final manual in [true, false]) {
    for (final y in [190.0, 250.0, 310.0]) {
      test(
        'a cut retains a fixed number on one unambiguous half ($manual, $y)',
        () {
          const a = TerminalRef(deviceId: 'a', portId: 'bottom'),
              b = TerminalRef(deviceId: 'b', portId: 'top');
          final p = terminalProject(
            const {'a': Vec2(200, 100), 'b': Vec2(200, 400)},
            wires: [if (manual) Wire(id: 'w', from: a, to: b)],
          );
          final engine = _number(p);
          final original = engine.project;
          final clamp = createTerminalComponent(
            componentId: 'clamp',
            deviceId: 'x',
            stripId: 'strip',
            number: '3',
            position: Vec2(200, y),
          );
          final commands = [
            AddComponent(clamp.component),
            InsertIntoWire('sheet', from: a, to: b, device: clamp.device),
          ];
          if (y == 250) {
            final review = _review(engine, commands);
            expect(review.changes.single.kind, WireNumberChangeKind.split);
            engine.execute(commands, wireApproval: review.approve([1]));
            expect(
              WireNumbering(
                engine.project,
              ).bindingFor(review.changes.single.targets[1].firstWireId)!.fixed,
              isTrue,
            );
          } else {
            final review = _review(engine, commands);
            expect(
              review.changes.single.kind,
              WireNumberChangeKind.reconnected,
            );
            engine.execute(commands, wireApproval: review.approve([0]));
          }
          final records = engine.project.wireNumbers!.bindings;
          expect(records.map((r) => r.number), unorderedEquals(['A', '1']));
          final keep = records.singleWhere((r) => r.fixed);
          expect(keep.id, original.wireNumbers!.bindings.single.id);
          if (y != 250) expect([keep.from, keep.to], contains(y < 250 ? b : a));
          engine.undo();
          expect(engine.project.sameContent(original), isTrue);
          engine.redo();
          expect(engine.project.wireNumbers!.bindings, hasLength(2));
        },
      );
    }
  }

  for (final identical in [true, false]) {
    test(
      'deleting a feed-through joins the two derived paths, equal numbers=$identical',
      () {
        final p = terminalProject(const {
          'a': Vec2(200, 100),
          'b': Vec2(200, 250),
          'c': Vec2(200, 400),
        });
        final paths = WireNumbering(p).targets;
        final engine = _number(
          p,
          fixed: [
            (wireId: paths.first.firstWireId, number: 'A'),
            (wireId: paths.last.firstWireId, number: identical ? 'A' : 'B'),
          ],
        );
        final before = engine.project;
        final commands = [
          DeleteDevices('sheet', {'b'}),
        ];
        final pending = _review(engine, commands);
        final effect = pending.changes.single;
        expect(effect.kind, WireNumberChangeKind.merged);
        expect(effect.previous, before.wireNumbers!.bindings);
        engine.execute(commands, wireApproval: pending.approve([1]));
        final numbers = engine.project.wireNumbers!;
        expect(
          identical ? numbers.pendingReservations : numbers.series.reserved,
          ['A'],
        );
        final kept = engine.project.wireNumbers!.bindings.single;
        expect((kept.number, kept.fixed), (identical ? 'A' : 'B', true));
        expect(engine.project.pages.single.wires, isEmpty);
        engine.undo();
        expect(engine.project.sameContent(before), isTrue);
      },
    );
  }

  test('a merge accounts for every issued ID and releases only on request', () {
    final p = terminalProject(const {
      'a': Vec2(200, 100),
      'b': Vec2(200, 250),
      'c': Vec2(200, 400),
    });
    final paths = WireNumbering(p).targets;
    for (final fixed in [false, true]) {
      for (final release in [false, true]) {
        final engine = _number(
          p,
          fixed: [if (fixed) (wireId: paths.last.firstWireId, number: 'FIX77')],
        );
        final before = engine.project;
        final commands = [
          DeleteDevices('sheet', {'b'}),
        ];
        final pending = _review(engine, commands);
        final change = pending.changes.single;
        expect(change.previous, before.wireNumbers!.bindings);
        expect(change.alternatives, hasLength(fixed ? 1 : 2));
        if (fixed) expect(change.alternatives.single.number, 'FIX77');
        final dropped = change.unselected(0).single;
        final chosen = change.alternatives.first;
        expect(
          () => pending.approve([0], release: {chosen.id}),
          throwsA(isA<EcadException>()),
        );
        engine.execute(
          commands,
          wireApproval: pending.approve(
            [0],
            release: {if (release) dropped.id},
          ),
        );
        final next = engine.project.wireNumbers!;
        expect(next.bindings.single.id, chosen.id);
        expect(next.series.reserved, [if (!release) dropped.number]);
        engine.undo();
        expect(engine.project.sameContent(before), isTrue);
        engine.redo();
        expect(engine.project.wireNumbers!.toJson(), next.toJson());
      }
    }
  });

  test(
    'reconnecting a terminal needs a fresh review even for a retained wire ID',
    () {
      final p = DemoProject.create();
      final engine = _number(p);
      final sheet = p.pages.first;
      final wire = sheet.wires.single;
      const pin = TerminalRef(deviceId: 'dev_coil', portId: 'a2');
      final commands = [UpdateWire(sheet.id, wire.copyWith(to: pin))];
      final pending = _review(engine, commands);
      expect(pending.changes.single.kind, WireNumberChangeKind.reconnected);
      engine.execute(commands, wireApproval: pending.approve([0]));
      expect(WireNumbering(engine.project).bindingFor(wire.id)!.number, 'A');
      engine.undo();
      expect(
        () => engine.execute(commands, wireApproval: pending.approve([0])),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'stale_preview'),
        ),
      );
    },
  );

  test(
    'deletion can reserve the printed value and undo returns the binding',
    () {
      final p = DemoProject.create();
      final engine = _number(p);
      final before = engine.project;
      engine.execute([const DeleteWire('sheet_control', 'wire_coil')]);
      expect(engine.project.wireNumbers!.bindings.first.number, 'A');
      expect(
        engine.project.wireNumbers!.bindings.first.wireId,
        startsWith('@auto:'),
      );
      engine.undo();
      final commands = [
        DeleteWiring('sheet_control', markerIds: {'marker_a'}),
      ];
      final review = _review(engine, commands);
      expect(review.changes.single.kind, WireNumberChangeKind.removed);
      engine.execute(commands, wireApproval: review.approve([0]));
      expect(engine.project.wireNumbers!.series.reserved, ['A']);
      expect(engine.project.wireNumbers!.bindings.single.number, '1');
      engine.undo();
      expect(engine.project.sameContent(before), isTrue);
      engine.execute(
        commands,
        wireApproval: _review(engine, commands).approve([1]),
      );
      expect(engine.project.wireNumbers!.series.reserved, isEmpty);
    },
  );

  test(
    'joining two explicitly paired paths asks which fixed label to keep',
    () {
      final p = DemoProject.create();
      final engine = _number(
        p,
        fixed: [
          (wireId: 'wire_coil', number: 'A'),
          (wireId: 'wire_contact', number: 'B'),
        ],
      );
      final commands = <EcadCommand>[
        UpdateContinuationLink(
          p.continuationLinks.first.copyWith(mode: ContinuationMode.pairs),
        ),
        for (final page in p.pages.take(2))
          UpdateContinuationMarker(
            page.id,
            page.continuations
                .firstWhere((m) => m.linkId == 'link_signal')
                .copyWith(pairGroup: 'pair'),
          ),
      ];
      final review = _review(engine, commands);
      expect(review.changes.single.kind, WireNumberChangeKind.merged);
      final old = review.changes.single.previous.last;
      engine.execute(commands, wireApproval: review.approve([1]));
      final b = engine.project.wireNumbers!.bindings.single;
      expect((b.number, b.id), (old.number, old.id));
      for (final id in ['wire_coil', 'wire_contact']) {
        expect(WireNumbering(engine.project).bindingFor(id), same(b));
      }
    },
  );

  test('editing a property never reorders the numbers', () {
    final p = junction.scene();
    final engine = _number(p);
    final previous = engine.project.wireNumbers!.bindings;
    engine.execute([
      UpdateWire(
        'diagram',
        p.pages.single.wires.first.copyWith(colorCode: 'BN'),
      ),
    ]);
    expect(
      engine.project.wireNumbers!.bindings.map((v) => v.number),
      previous.map((v) => v.number),
    );
  });
}
