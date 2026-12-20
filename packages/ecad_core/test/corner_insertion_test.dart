// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';
import 'junction_scene.dart' as junction;
import 'support.dart';
import 'replay_test.dart' show replay;

EcadProject fixture({
  bool vertical = false,
  bool bent = false,
  bool reverse = false,
}) {
  Device device(String id, Vec2 position, PortSide side) => Device(
    id: id,
    componentId: 'component_$id',
    functionId: 'function_$id',
    position: position,
    symbol: PortBlockSpec(
      width: 20,
      height: 20,
      ports: [
        BlockPort(
          id: 'p',
          terminalId: 'terminal_${id}_p',
          side: side,
          fraction: .5,
        ),
      ],
    ),
  );
  const a = TerminalRef(deviceId: 'a', portId: 'p');
  const b = TerminalRef(deviceId: 'b', portId: 'p');
  return syntheticProject(
    id: 'project',
    name: 'Corner insertion',
    pages: [
      Sheet(
        id: 'sheet',
        name: 'Wiring',
        number: '1',
        devices: [
          device(
            'a',
            vertical ? const Vec2(200, 100) : const Vec2(100, 200),
            vertical ? PortSide.bottom : PortSide.right,
          ),
          device(
            'b',
            bent || vertical ? const Vec2(200, 300) : const Vec2(300, 200),
            bent || vertical ? PortSide.top : PortSide.left,
          ),
        ],
        wires: [
          Wire(
            id: 'manual',
            from: reverse ? b : a,
            to: reverse ? a : b,
            waypoints: bent ? const [Vec2(200, 200)] : const [],
          ),
        ],
      ),
    ],
  );
}

bool connected(EcadProject project, WireEndpoint a, WireEndpoint b) {
  final sheet = project.pages.single, resolver = ProjectResolver(project);
  return ConnectivityIndex.build(
    project,
  ).connected(resolver.nodeFor(sheet, a)!, resolver.nodeFor(sheet, b)!);
}

void main() {
  test(
    'a tee turns away from an already wired neighbour and refuses two foreign rails',
    () {
      EcadProject withNeighbours(bool both) {
        final s = junction.scene(crossing: false).pages.single;
        final page = s.copyWith(
          devices: s.devices.where((d) => d.id != 'north').toList(),
          corners: [
            const ConnectionCorner(id: 'other', position: Vec2(300, 120)),
            const ConnectionCorner(
              id: 'far',
              position: Vec2(460, 120),
              orientation: CornerOrientation.topRight,
            ),
            if (both) ...const [
              ConnectionCorner(
                id: 'below',
                position: Vec2(300, 400),
                orientation: CornerOrientation.bottomLeft,
              ),
              ConnectionCorner(
                id: 'last',
                position: Vec2(460, 400),
                orientation: CornerOrientation.bottomRight,
              ),
            ],
          ],
          wires: [
            ...s.wires,
            Wire(
              id: 'other-run',
              from: const CornerRef(cornerId: 'other', portId: 'a'),
              to: const CornerRef(cornerId: 'far', portId: 'b'),
            ),
            if (both)
              Wire(
                id: 'below-run',
                from: const CornerRef(cornerId: 'below', portId: 'b'),
                to: const CornerRef(cornerId: 'last', portId: 'a'),
              ),
          ],
        );
        return syntheticProject(id: 'sheet', name: 'Rails', pages: [page]);
      }

      final original = withNeighbours(false);
      final safe =
          JunctionPlacement(original, 'diagram', junction.tee).choices().single;
      expect(safe.corner.direction('branch'), const Vec2(0, 1));
      final after = replay(original, [safe]);
      expect(
        connected(
          after,
          junction.left,
          const CornerRef(cornerId: 'other', portId: 'a'),
        ),
        isFalse,
      );
      for (final both in [false, true]) {
        final engine = ProjectEngine(withNeighbours(both));
        engine.execute([const RenameProject('A')]);
        engine.execute([const RenameProject('B')]);
        engine.undo();
        final before = engine.project;
        final command = JunctionPlacement(
              before,
              'diagram',
              junction.tee.copyWith(orientation: CornerOrientation.bottomRight),
            )
            .choices(align: both)
            .singleWhere((c) => c.targets.containsKey('rail'));
        final preview = SchematicPreview(before, 'diagram', [command]);
        expect(preview.problem?.code, 'invalid_junction');
        expect(
          () => engine.execute([command]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'invalid_junction',
            ),
          ),
        );
        expect(engine.project, same(before));
        expect(engine.undoHistory, hasLength(1));
        expect(engine.redoHistory, hasLength(1));
        expect(engine.redo(), isTrue);
        expect(engine.project.name, 'B');
      }
    },
  );

  test('a shared selection preserves the named open ends of a partial tee', () {
    final initial = junction.scene(crossing: false);
    final original = replay(
      initial,
      JunctionPlacement(initial, 'diagram', junction.tee).choices(),
    );
    final source = original.pages.single;
    final selection = SchematicSelection.capture(original, source, {
      'west',
      'junction',
    });
    final corner = selection.sheet.corners.single;
    expect(corner.kind, JunctionKind.tee);
    expect(corner.manualPorts.ids, contains('branch'));
    expect(corner.manualPorts.ids, hasLength(2));
    final retained = selection.sheet.wires.single.to as CornerRef;
    expect(corner.manualPorts.ids, isNot(contains(retained.portId)));
    final copy = selection.prepareCopy(original, source, sameDocument: true);
    final page = copy.preview.pages.single;
    final node = page.corners.single;
    expect(node.id, isNot(corner.id));
    expect(node.kind, corner.kind);
    expect(node.manualPorts.ids, corner.manualPorts.ids);
    expect(AutoConnect.wires(page), hasLength(1));
    expect(source.corners.single.manualPorts.ids, isEmpty);
    final other = SchematicSelection.capture(original, source, {'north'});
    expect(other.sheet.devices.single.manualPorts.ids, {'port'});
    expect(AutoConnect.wires(other.sheet), isEmpty);
  });

  test('a junction cannot swallow a mandatory waypoint at the cut', () {
    for (final node in [junction.tee, junction.cross]) {
      final original = junction.scene(
        crossing: node.kind == JunctionKind.cross,
        via: [junction.center],
      );
      final command =
          JunctionPlacement(original, 'diagram', node).choices().single;
      final engine = ProjectEngine(original);
      final preview = SchematicPreview(original, 'diagram', [command]);
      expect(preview.problem?.code, 'invalid_junction');
      expect(
        () => engine.execute([command]),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'invalid_junction',
          ),
        ),
      );
      expect(engine.project, same(original));
      expect(engine.canUndo, isFalse);
      expect(engine.project.pages.single.wires.first.waypoints, [
        junction.center,
      ]);
    }
  });

  for (final linked in [false, true]) {
    test(
      'a crossing cannot hide a later change to a neighbouring net ($linked)',
      () {
        final s = junction.scene().pages.single;
        final original = syntheticProject(
          id: 'original',
          name: 'Wiring',
          pages: [
            s.copyWith(
              devices: [
                ...s.devices,
                block('near', const Vec2(120, 600), PortSide.right),
                block('far', Vec2(500, linked ? 600 : 630), PortSide.left),
              ],
            ),
          ],
        );
        final insert =
            JunctionPlacement(original, s.id, junction.cross).choices().single;
        final engine = ProjectEngine(original);
        expect(
          () => engine.execute([
            insert,
            MoveDevices(s.id, {'far': Vec2(500, linked ? 630 : 600)}),
          ]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              linked ? 'stale_wire_cut' : 'net_merge',
            ),
          ),
        );
        expect(engine.project, same(original));
        expect(engine.canUndo, isFalse);
      },
    );
  }

  test(
    'confirmation includes the split wire identities shown in the preview',
    () {
      final source = junction.scene();
      final planned =
          JunctionPlacement(source, 'diagram', junction.cross).choices().single;
      final changed = InsertJunction(
        'diagram',
        junction.cross,
        targets: {...planned.targets, planned.targets.keys.first: 'other'},
        confirmation: planned.confirmation,
      );
      final engine = ProjectEngine(source);
      expect(
        () => engine.execute([changed]),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'stale_wire_cut'),
        ),
      );
      expect(engine.project, same(source));
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'a plain corner command cannot put a conducting crossing on a blank sheet',
    () {
      final blank = syntheticProject(
        id: 'test',
        name: 'Blank',
        pages: [Sheet(id: 'diagram', name: 'Circuit', number: '1')],
      );
      final engine = ProjectEngine(blank);
      final insert = AddConnectionCorner('diagram', junction.cross);
      for (final commands in <List<EcadCommand>>[
        [insert],
        [insert, const RenameProject('After')],
        [
          UpdateSheet(blank.pages.single.copyWith(corners: [junction.cross])),
        ],
      ]) {
        expect(
          () => engine.execute(commands),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'invalid_crossing',
            ),
          ),
        );
        expect(engine.project, same(blank));
        expect(engine.canUndo, isFalse);
      }
    },
  );

  test('changing a tee into a crossing cannot bypass the two target check', () {
    final source = syntheticProject(
      id: 'test',
      name: 'Circuit',
      pages: [
        Sheet(
          id: 'diagram',
          name: 'Circuit',
          number: '1',
          corners: const [junction.tee],
        ),
      ],
    );
    final change = UpdateConnectionCorner('diagram', junction.cross);
    final engine = ProjectEngine(source);
    for (final commands in <List<EcadCommand>>[
      [change],
      [change, const RenameProject('After')],
    ]) {
      expect(
        () => engine.execute(commands),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'invalid_crossing',
          ),
        ),
      );
      expect(engine.project, same(source));
      expect(engine.canUndo, isFalse);
    }
  });

  test('a pasted crossing needs four arms on the new parts', () {
    final source = junction.scene(crossing: false, manualRail: false);
    final sheet = source.pages.single;
    final blank = source.copyWith(pages: [sheet.copyWith(devices: [])]);
    final engine = ProjectEngine(blank);
    expect(
      () => engine.execute([
        UpdateSheet(sheet.copyWith(corners: const [junction.cross])),
      ]),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'invalid_crossing'),
      ),
    );
    expect(engine.project, same(blank));
    expect(engine.canUndo, isFalse);
  });

  test('only an explicit four-arm cut joins both verified crossing wires', () {
    for (final (rail, drop) in [
      (true, true),
      (false, true),
      (true, false),
      (false, false),
    ]) {
      final original = junction.scene(
        manualRail: rail,
        manualDrop: drop,
        via: const [Vec2(190, 240), Vec2(420, 240)],
      );
      expect(connected(original, junction.left, junction.top), isFalse);
      final command =
          JunctionPlacement(
            original,
            'diagram',
            junction.cross,
          ).choices().single;
      expect(command.targets, hasLength(2));
      final result = replay(original, [command]);
      final sheet = result.pages.single;
      expect(AutoConnect.wires(sheet), hasLength(4));
      expect(sheet.wires, hasLength((rail ? 2 : 0) + (drop ? 2 : 0)));
      if (rail) {
        expect(sheet.wires.first.waypoints, [const Vec2(190, 240)]);
        expect(sheet.wires[1].waypoints, [const Vec2(420, 240)]);
      }
      for (final terminal in [junction.right, junction.top, junction.bottom]) {
        expect(connected(result, junction.left, terminal), isTrue);
      }
      final preview = SchematicPreview(original, 'diagram', [command]);
      expect(preview.state, PreviewState.proposed);
      expect(preview.removed, hasLength(2));
      for (final wire in AutoConnect.wires(sheet)) {
        final route = SheetRouting(sheet).route(wire);
        expect(route.conflict, isNull);
        expect(
          route.points,
          preview.routes.entries
              .singleWhere((e) => e.key.id == wire.id)
              .value
              .points,
        );
      }
    }
  });

  test(
    'a tee on crossing wires cuts only the chosen rail and preserves the other net',
    () {
      final original = junction.scene();
      final choices =
          JunctionPlacement(original, 'diagram', junction.tee).choices();
      expect(choices.map((c) => c.targets.keys.single), ['rail', 'drop']);
      for (final command in choices) {
        final result = replay(original, [command]);
        final sheet = result.pages.single;
        expect(connected(result, junction.left, junction.top), isFalse);
        expect(connected(result, junction.top, junction.bottom), isTrue);
        expect(connected(result, junction.left, junction.right), isTrue);
        final other = sheet.wires.singleWhere((w) => w.to is! CornerRef);
        expect(other.id, isNot(command.targets.keys.single));
        expect(SheetRouting(sheet).route(other).conflict, isNull);
      }
    },
  );

  test(
    'a tee cannot capture the automatic wire crossing the selected rail',
    () {
      final original = junction.scene(manualDrop: false);
      final command = JunctionPlacement(
        original,
        'diagram',
        junction.tee,
      ).choices().singleWhere((c) => c.targets.containsKey('rail'));
      final preview = SchematicPreview(original, 'diagram', [command]);
      expect(preview.problem?.code, 'invalid_junction');
      final engine = ProjectEngine(original);
      expect(
        () => preview.commit(engine),
        throwsA(
          isA<EcadException>().having(
            (e) => e.code,
            'code',
            'invalid_junction',
          ),
        ),
      );
      expect(engine.project, same(original));
      expect(engine.canUndo, isFalse);
    },
  );

  test(
    'a missing arm, an implicit crossing or a changed cut cannot alter the project',
    () {
      final original = junction.scene(crossing: false);
      final engine = ProjectEngine(original);
      final wrong = junction.tee.copyWith(
        orientation: CornerOrientation.topRight,
      );
      for (final command in [
        JunctionPlacement(
          original,
          'diagram',
          wrong,
        ).choices(align: false).single,
        JunctionPlacement(original, 'diagram', junction.cross).choices().single,
        AddConnectionCorner('diagram', junction.cross),
      ]) {
        expect(
          () => engine.execute([command]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              isIn(['invalid_junction', 'invalid_crossing']),
            ),
          ),
        );
      }
      expect(engine.canUndo, isFalse);
      expect(engine.project, same(original));
      final source = junction.scene();
      final target =
          JunctionPlacement(source, 'diagram', junction.cross).choices().single;
      final guarded = ProjectEngine(source);
      final branch = replay(source, [target]).pages.single.wires.first;
      for (final edit in [
        DeleteWire('diagram', branch.id),
        UpdateWire(
          'diagram',
          branch.copyWith(waypoints: const [Vec2(170, 240)]),
        ),
        UpdateConnectionCorner(
          'diagram',
          junction.cross.copyWith(orientation: CornerOrientation.topRight),
        ),
      ]) {
        expect(
          () => guarded.execute([target, edit]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'stale_wire_cut',
            ),
          ),
        );
        expect(guarded.project, same(source));
      }
      final changed = ProjectEngine(
        junction.scene(via: const [Vec2(180, 240)]),
      );
      expect(
        () => changed.execute([target]),
        throwsA(
          isA<EcadException>().having((e) => e.code, 'code', 'stale_wire_cut'),
        ),
      );
      guarded.execute([target, const RenameProject('After')]);
      expect(guarded.undoHistory, hasLength(1));
    },
  );

  const a = TerminalRef(deviceId: 'a', portId: 'p');
  const b = TerminalRef(deviceId: 'b', portId: 'p');
  for (final vertical in [false, true]) {
    for (final orientation in CornerOrientation.values) {
      for (final reverse in [false, true]) {
        test(
          'corner breaks an existing ${vertical ? 'vertical' : 'horizontal'} wire: ${orientation.name}, reversed $reverse',
          () {
            final original = fixture(vertical: vertical, reverse: reverse);
            final engine = ProjectEngine(original);
            expect(connected(original, a, b), isTrue);
            const position = Vec2(200, 200);
            final corner = ConnectionCorner(
              id: 'corner',
              position: position,
              orientation: orientation,
            );
            engine.execute([AddConnectionCorner('sheet', corner)]);
            final after = engine.project;
            expect(connected(after, a, b), isFalse);
            expect(after.pages.single.wires, hasLength(1));
            final wire = after.pages.single.wires.single;
            expect(wire.id, 'manual');
            expect(wire.to, isA<CornerRef>());
            final port = wire.to as CornerRef;
            final direction = corner.direction(port.portId)!;
            final expected =
                vertical
                    ? (direction.y > 0 ? b : a)
                    : (direction.x > 0 ? b : a);
            expect(wire.from, expected);
            expect(connected(after, expected, port), isTrue);
            final path = ProjectResolver(
              after,
            ).wirePath(after.pages.single, wire);
            expect(path.last, corner.portPosition(port.portId));
            expect(path, isNot(contains(position)));
            final reopened = EcadProject.fromJson(
              jsonDecode(jsonEncode(after.toJson())),
            );
            expect(connected(reopened, a, b), isFalse);
            engine.undo();
            expect(
              engine.project.pages.single.toJson(),
              original.pages.single.toJson(),
            );
            engine.redo();
            expect(
              engine.project.pages.single.toJson(),
              after.pages.single.toJson(),
            );
          },
        );
      }
    }
  }

  test('a second wire ending at the cut also makes it ambiguous', () {
    final base = fixture();
    const position = Vec2(200, 200);
    final project = base.copyWith(
      continuationLinks: const [
        ContinuationLink(id: 'l1', label: 'L1'),
        ContinuationLink(id: 'l2', label: 'L2'),
      ],
      pages: [
        base.pages.single.copyWith(
          wires: [
            base.pages.single.wires.single.copyWith(
              waypoints: const [position],
            ),
          ],
          continuations: const [
            ContinuationMarker(
              id: 'm1',
              linkId: 'l1',
              position: position,
              direction: PortSide.top,
            ),
            ContinuationMarker(
              id: 'm2',
              linkId: 'l2',
              position: Vec2(200, 100),
              direction: PortSide.bottom,
            ),
          ],
        ),
      ],
    );
    final engine = ProjectEngine(project);
    expect(AutoConnect.wires(project.pages.single), hasLength(2));
    expect(
      () => engine.execute([
        AddConnectionCorner(
          'sheet',
          const ConnectionCorner(id: 'corner', position: position),
        ),
      ]),
      throwsA(
        isA<EcadException>().having((e) => e.code, 'code', 'ambiguous_corner'),
      ),
    );
    expect(engine.project, same(project));
  });

  test('a cut cannot pull an unrelated net onto the free arm', () {
    final base = fixture();
    const marker = ContinuationMarker(
      id: 'other',
      linkId: 'link',
      direction: PortSide.top,
      position: Vec2(200, 300),
    );
    final project = base.copyWith(
      continuationLinks: const [ContinuationLink(id: 'link', label: 'L1')],
      pages: [
        base.pages.single.copyWith(continuations: [marker]),
      ],
    );
    final engine = ProjectEngine(project);
    const corner = ConnectionCorner(id: 'corner', position: Vec2(200, 200));
    final insert = AddConnectionCorner('sheet', corner);
    expect(
      () => engine.execute([insert]),
      throwsA(isA<EcadException>().having((e) => e.code, 'code', 'net_merge')),
    );
    expect(engine.project, same(project));
    const other = ContinuationRef(markerId: 'other');
    engine.execute([
      insert,
      AddWire(
        'sheet',
        Wire(
          id: 'explicit',
          from: const CornerRef(cornerId: 'corner', portId: 'b'),
          to: other,
        ),
      ),
    ]);
    expect(connected(engine.project, b, other), isTrue);
    expect(connected(engine.project, a, b), isFalse);
    engine.undo();
    expect(engine.project.pages.single, same(project.pages.single));
  });

  test('a matching elbow splits into two connections through the corner', () {
    final engine = ProjectEngine(fixture(bent: true));
    engine.execute([
      AddConnectionCorner(
        'sheet',
        const ConnectionCorner(
          id: 'corner',
          position: Vec2(200, 200),
          orientation: CornerOrientation.topRight,
        ),
      ),
    ]);
    final project = engine.project;
    expect(project.pages.single.wires, hasLength(2));
    expect(connected(project, a, b), isTrue);
    expect(
      project.pages.single.wires.every((w) => w.to.ownerId == 'corner'),
      isTrue,
    );
    expect(project.pages.single.wires.map((w) => w.id).toSet(), hasLength(2));
  });

  test('an opposite elbow can intentionally leave both ends disconnected', () {
    final base = fixture(bent: true);
    final engine = ProjectEngine(base);
    engine.execute([
      AddConnectionCorner(
        'sheet',
        const ConnectionCorner(
          id: 'corner',
          position: Vec2(200, 200),
          orientation: CornerOrientation.bottomLeft,
        ),
      ),
    ]);
    expect(engine.project.pages.single.wires, isEmpty);
    expect(connected(engine.project, a, b), isFalse);
    expect(engine.undo(), isTrue);
    expect(connected(engine.project, a, b), isTrue);
  });

  test(
    'a nearby corner leaves the route unchanged and moving onto it cuts it atomically',
    () {
      final original = fixture();
      final engine = ProjectEngine(original);
      const corner = ConnectionCorner(id: 'corner', position: Vec2(200, 210));
      engine.execute([AddConnectionCorner('sheet', corner)]);
      expect(
        engine.project.pages.single.wires.single.toJson(),
        original.pages.single.wires.single.toJson(),
      );
      engine.execute([
        UpdateConnectionCorner(
          'sheet',
          corner.copyWith(position: const Vec2(200, 200)),
        ),
      ]);
      expect(connected(engine.project, a, b), isFalse);
      engine.undo();
      expect(connected(engine.project, a, b), isTrue);
    },
  );

  test('a routed loop cannot keep passing through the inserted corner', () {
    final original = fixture();
    final sheet = original.pages.single;
    final wire = sheet.wires.single.copyWith(
      waypoints: const [
        Vec2(200, 200),
        Vec2(200, 100),
        Vec2(250, 100),
        Vec2(250, 300),
        Vec2(200, 300),
        Vec2(200, 200),
      ],
    );
    final engine = ProjectEngine(
      original.copyWith(
        pages: [
          sheet.copyWith(wires: [wire]),
        ],
      ),
    );
    engine.execute([
      AddConnectionCorner(
        'sheet',
        const ConnectionCorner(
          id: 'corner',
          position: Vec2(200, 200),
          orientation: CornerOrientation.bottomLeft,
        ),
      ),
    ]);
    final result = engine.project.pages.single;
    expect(result.wires, hasLength(1));
    expect(result.wires.single.from, b);
    expect(result.wires.single.waypoints, isEmpty);
    expect(connected(engine.project, a, b), isFalse);
    expect(
      ProjectResolver(engine.project).wirePath(result, result.wires.single),
      [const Vec2(290, 200), const Vec2(210, 200)],
    );
  });

  test(
    'insufficient clearance rejects the whole insertion instead of restoring a through-wire',
    () {
      final original = fixture();
      final engine = ProjectEngine(original);
      expect(
        () => engine.execute([
          AddConnectionCorner(
            'sheet',
            const ConnectionCorner(id: 'corner', position: Vec2(285, 200)),
          ),
        ]),
        throwsA(
          isA<EcadException>().having(
            (error) => error.code,
            'code',
            'corner_clearance',
          ),
        ),
      );
      expect(engine.project, same(original));
      expect(engine.canUndo, isFalse);
      engine.execute([
        AddConnectionCorner(
          'sheet',
          const ConnectionCorner(id: 'corner', position: Vec2(280, 200)),
        ),
      ]);
      expect(connected(engine.project, a, b), isFalse);
    },
  );

  test(
    'a corner just off the wire leaves its geometry and connectivity intact',
    () {
      final original = fixture(bent: true);
      final engine = ProjectEngine(original);
      engine.execute([
        AddConnectionCorner(
          'sheet',
          const ConnectionCorner(id: 'corner', position: Vec2(150, 200.001)),
        ),
      ]);
      expect(
        engine.project.pages.single.wires.single.toJson(),
        original.pages.single.wires.single.toJson(),
      );
      expect(connected(engine.project, a, b), isTrue);
    },
  );

  test(
    'a corner cannot cut two wires on a shared run, even within a batch',
    () {
      final base = fixture().pages.single;
      final sheet = base.copyWith(
        devices: [
          ...base.devices,
          Device(
            id: 'c',
            componentId: 'component_c',
            functionId: 'function_c',
            position: const Vec2(200, 300),
            symbol: PortBlockSpec(
              width: 20,
              height: 20,
              ports: const [
                BlockPort(
                  id: 'p',
                  terminalId: 'terminal_c_p',
                  side: PortSide.top,
                  fraction: .5,
                ),
              ],
            ),
          ),
        ],
        wires: [
          ...base.wires,
          Wire(
            id: 'ac',
            from: a,
            to: const TerminalRef(deviceId: 'c', portId: 'p'),
            waypoints: const [Vec2(200, 200)],
          ),
        ],
      );
      final original = syntheticProject(
        id: 'project',
        name: 'Shared runs',
        pages: [sheet],
      );
      final insert = AddConnectionCorner(
        'sheet',
        const ConnectionCorner(
          id: 'corner',
          position: Vec2(200, 200),
          orientation: CornerOrientation.topRight,
        ),
      );
      for (final batch in [false, true]) {
        final engine = ProjectEngine(
          batch
              ? original.copyWith(pages: [sheet.copyWith(wires: [])])
              : original,
        );
        final before = engine.project;
        expect(
          () => engine.execute([
            if (batch)
              for (final wire in sheet.wires) AddWire('sheet', wire),
            insert,
          ]),
          throwsA(
            isA<EcadException>().having(
              (e) => e.code,
              'code',
              'ambiguous_corner',
            ),
          ),
        );
        expect(engine.project, same(before));
        expect(engine.canUndo, isFalse);
      }
    },
  );

  for (final mode in ['insert', 'move', 'group']) {
    for (final gap in [0.0, 0.005]) {
      test('an arm cannot consume a retained bend: $mode, gap $gap', () {
        final engine = ProjectEngine(fixture(bent: true));
        const original = ConnectionCorner(
          id: 'corner',
          position: Vec2(190, 210),
        );
        if (mode != 'insert') {
          engine.execute([AddConnectionCorner('sheet', original)]);
        }
        final before = engine.project;
        final corner = original.copyWith(position: Vec2(190 - gap, 200));
        expect(
          () => engine.execute([
            if (mode == 'insert')
              AddConnectionCorner('sheet', corner)
            else if (mode == 'move')
              UpdateConnectionCorner('sheet', corner)
            else
              UpdateSheet(before.pages.single.copyWith(corners: [corner])),
          ]),
          throwsA(
            isA<EcadException>().having(
              (error) => error.code,
              'code',
              'corner_clearance',
            ),
          ),
        );
        expect(engine.project, same(before));
      });
    }
  }

  test(
    'a retained bend keeps its geometry when there is a distinct run beyond the arm',
    () {
      for (final gap in [1.0, 10.0, 40.0]) {
        final engine = ProjectEngine(fixture(bent: true));
        final corner = ConnectionCorner(
          id: 'corner',
          position: Vec2(190 - gap, 200),
        );
        engine.execute([AddConnectionCorner('sheet', corner)]);
        final sheet = engine.project.pages.single;
        expect(
          ProjectResolver(engine.project).wirePath(sheet, sheet.wires.single),
          [const Vec2(200, 290), const Vec2(200, 200), Vec2(200 - gap, 200)],
        );
      }
    },
  );
}
