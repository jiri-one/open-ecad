// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Ported from OpenECraft 7161e099a, see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'replay_test.dart' show replay;
import 'support.dart';

const a = TerminalRef(deviceId: 'a', portId: 'bottom');
const b = TerminalRef(deviceId: 'b', portId: 'top');

Matcher failsWith(String code) =>
    throwsA(isA<EcadException>().having((e) => e.code, 'code', code));

void main() {
  test('reshaping preserves each pole despite repeated terminal names', () {
    final wires = [
      for (final (id, from, to) in [('up', 'a', 'f'), ('down', 'f', 'b')])
        Wire(
          id: id,
          from: TerminalRef(deviceId: from, portId: 'out'),
          to: TerminalRef(deviceId: to, portId: 'in'),
        ),
    ];
    final page = Sheet(
      id: 's',
      name: 'Fuses',
      number: '1',
      devices: [
        for (final (index, id) in ['a', 'f', 'b'].indexed)
          syntheticDevice(
            id: id,
            kind: DeviceKind.fuse,
            position: Vec2(200, 100 + 180.0 * index),
          ),
      ],
      wires: wires,
    );
    final base = syntheticProject(id: 'p', name: 'Fuses', pages: [page]);
    final drag = WireSegmentDrag.pick(page, wires.first, const Vec2(200, 190))!;
    final edit = drag.move(const Vec2(40, 0))!;
    expect(edit.preview.problem, isNull);
    final next = replay(base, [UpdateWire(page.id, edit.wire)]);
    expect(next.pages.single.wires.last, same(wires.last));
    expect(
      ProjectFindings(next).changesSince(ProjectFindings(base)).introduced,
      isEmpty,
    );
    for (final project in [base, next, EcadProject.fromJson(next.toJson())]) {
      final query = ProjectQueries(project);
      final poles = query.terminals('component_f').items;
      expect(poles, hasLength(2));
      expect(poles.first.netId, isNot(poles.last.netId));
      for (final wire in wires) {
        final net =
            query
                .terminals('component_${wire.from.ownerId}')
                .items
                .singleWhere(
                  (pin) =>
                      pin.terminalId == 'terminal_${wire.from.ownerId}_out',
                )
                .netId!;
        expect(
          query.netTerminals(net).items.map((pin) => pin.componentId),
          unorderedEquals([
            'component_${wire.from.ownerId}',
            'component_${wire.to.ownerId}',
          ]),
        );
        final lead = query.netWires(net).items.single;
        expect(
          (lead.wireId, lead.from, lead.to),
          (wire.id, wire.from, wire.to),
        );
      }
    }
  });

  test('an automatic edge cannot be dragged before explicit conversion', () {
    final project = terminalProject(const {
      'a': Vec2(200, 100),
      'b': Vec2(200, 300),
    });
    final sheet = project.pages.single;
    final edge = AutoConnect.automaticWires(sheet).single;
    expect(WireSegmentDrag.pick(sheet, edge, const Vec2(200, 200)), isNull);
    expect(WireEdit.straighten(sheet, edge), isNull);
    final manual = replay(project, [
      Connect(sheet.id, from: edge.from, to: edge.to),
    ]);
    final page = manual.pages.single;
    final wire = AutoConnect.wires(page).single;
    expect(wire.isAutomatic, isFalse);
    expect(wire.joins(edge.from, edge.to), isTrue);
    expect(WireSegmentDrag.pick(page, wire, const Vec2(200, 200)), isNotNull);
  });

  test('automatic conversion survives ID collisions and command replay', () {
    final source = terminalProject(const {
      'a': Vec2(200, 100),
      'b': Vec2(200, 120),
    });
    final sheet = source.pages.single;
    final edge = AutoConnect.automaticWires(sheet).single;
    final initial = Connect.fromAutomatic(source, sheet, edge);
    final project = source.copyWith(id: initial.wire.id);
    final selected = Connect.fromAutomatic(project, sheet, edge);
    expect(selected.wire.id, isNot(initial.wire.id));
    expect(
      Connect.fromAutomatic(project, sheet, edge).toJson(),
      selected.toJson(),
    );
    final next = replay(project, [selected]);
    expect(next.pages.single.wires.single.orderedEnds, edge.orderedEnds);
    expect(
      () => Connect.fromAutomatic(next, sheet, edge),
      failsWith('stale_preview'),
    );
    expect(
      () => ProjectEngine(source).execute([
        Connect(
          sheet.id,
          from: edge.from,
          to: edge.to,
          via: const [Vec2(400, 200)],
        ),
      ]),
      failsWith('ambiguous_port'),
    );
  });

  test('a connection keeps ordered via points and stable identity', () {
    final p = terminalProject(const {'a': Vec2(100, 100), 'b': Vec2(300, 300)});
    final via = [const Vec2(100, 180), const Vec2(300, 180)];
    final command = Connect('sheet', from: a, to: b, via: via);
    via.clear();
    final result = replay(p, [command]);
    final sheet = result.pages.single;
    final wire = sheet.wires.single;
    expect(wire.id, command.wire.id);
    expect(wire.waypoints, const [Vec2(100, 180), Vec2(300, 180)]);
    expect(ProjectResolver(result).wirePath(sheet, wire), [
      const Vec2(100, 110),
      ...wire.waypoints,
      const Vec2(300, 290),
    ]);
    final engine = ProjectEngine(result);
    expect(
      () => engine.execute([Connect('sheet', from: b, to: a)]),
      failsWith('duplicate_connection'),
    );
    expect(engine.canUndo, isFalse);
  });

  test('a continuation and a corner are addressed by their port IDs', () {
    const marker = ContinuationMarker(
      id: 'm',
      linkId: 'link',
      position: Vec2(100, 100),
      direction: PortSide.right,
    );
    const corner = ConnectionCorner(
      id: 'c',
      position: Vec2(350, 200),
      orientation: CornerOrientation.topRight,
    );
    final p = EcadProject(
      id: 'p',
      name: 'Wiring',
      continuationLinks: const [ContinuationLink(id: 'link', label: 'L')],
      pages: [
        Sheet(
          id: 's',
          name: 'Sheet',
          number: '1',
          continuations: const [marker],
          corners: const [corner],
        ),
      ],
    );
    final wire = Connect(
      's',
      from: const ContinuationRef(markerId: 'm'),
      to: CornerRef(
        cornerId: 'c',
        portId: corner.arms.firstWhere(
          (id) => corner.direction(id) == const Vec2(-1, 0),
        ),
      ),
    );
    final result = replay(p, [wire]);
    expect(result.pages.single.wires.single.to, wire.wire.to);
    expect(
      ConnectivityIndex.build(result).connected(
        const ElectricalNode.link('link'),
        const ElectricalNode.corner('c'),
      ),
      isTrue,
    );
  });

  test('staggered IEC fuses leave room for both exits', () {
    final p = syntheticProject(
      id: 'p',
      name: 'Fuses',
      pages: [
        Sheet(
          id: 's',
          number: '1',
          name: 'Sheet',
          devices: [
            syntheticDevice(
              id: 'first',
              kind: DeviceKind.fuse,
              position: const Vec2(300, 200),
            ),
            syntheticDevice(
              id: 'last',
              kind: DeviceKind.fuse,
              position: const Vec2(310, 260),
            ),
          ],
        ),
      ],
    );
    final engine = ProjectEngine(p)..execute([
      Connect(
        's',
        from: const TerminalRef(deviceId: 'first', portId: 'out'),
        to: const TerminalRef(deviceId: 'last', portId: 'in'),
      ),
    ]);
    final sheet = engine.project.pages.single;
    final path = ProjectResolver(
      engine.project,
    ).wirePath(sheet, sheet.wires.single);
    expect(path.first, const Vec2(300, 210));
    expect(path.last, const Vec2(310, 250));
    for (final device in sheet.devices) {
      for (var i = 1; i < path.length; i++) {
        expect(WireRouter.body(device).crosses(path[i - 1], path[i]), isFalse);
      }
    }
  });

  test('new routes check both exits and the run between them', () {
    const via = [Vec2(100, 200), Vec2(210, 200), Vec2(300, 200)];
    for (final position in const [
      Vec2(100, 125),
      Vec2(210, 200),
      Vec2(300, 275),
    ]) {
      final p = terminalProject({
        'a': const Vec2(100, 100),
        'b': const Vec2(300, 300),
        'other': position,
      });
      final sheet = p.pages.single;
      final command = Connect('sheet', from: a, to: b, via: via);
      final engine = ProjectEngine(p);
      for (final edit in [
        command,
        UpdateSheet(sheet.copyWith(wires: [command.wire])),
      ]) {
        expect(() => engine.execute([edit]), failsWith('no_route'));
        expect(engine.project, same(p));
      }
    }
  });

  test('a pin cannot turn sideways through a body touching the exit', () {
    final p = terminalProject(const {'a': Vec2(100, 100), 'b': Vec2(105, 120)});
    final engine = ProjectEngine(p);
    expect(
      () => engine.execute([Connect('sheet', from: a, to: b)]),
      failsWith('no_route'),
    );
    expect(engine.canUndo, isFalse);
  });

  test(
    'a blocked existing route remains wired and reports the obstruction',
    () {
      final command = Connect(
        'sheet',
        from: a,
        to: b,
        via: const [Vec2(100, 200), Vec2(200, 200), Vec2(300, 200)],
      );
      final p = terminalProject(
        const {
          'a': Vec2(100, 100),
          'b': Vec2(300, 300),
          'other': Vec2(200, 350),
        },
        wires: [command.wire],
      );
      final engine = ProjectEngine(p)..execute([
        MoveDevices('sheet', const {'other': Vec2(200, 200)}),
      ]);
      final sheet = engine.project.pages.single;
      expect(sheet.wires.single, same(command.wire));
      final index = ConnectivityIndex.build(engine.project);
      expect(index.connected(index.portNodes[a]!, index.portNodes[b]!), isTrue);
      final issue = validateProject(
        engine.project,
      ).singleWhere((d) => d.code == 'no_route');
      expect(issue.wireId, command.wire.id);
      expect(issue.sheetId, sheet.id);
      expect(issue.toJson()['position'], const Vec2(200, 200).toJson());
      expect(issue.text.render('cs'), contains('Posuňte přístroj'));
      expect(issue.severity, DiagnosticSeverity.warning);
      engine.undo();
      expect(
        validateProject(engine.project).where((d) => d.code == 'no_route'),
        isEmpty,
      );
    },
  );

  test(
    'a retained via inside a body is marked even if routing bypasses it',
    () {
      const point = Vec2(100, 100);
      final wire = Wire(id: 'old', from: a, to: b, waypoints: const [point]);
      final project = terminalProject(
        const {'a': point, 'b': Vec2(300, 300)},
        wires: [wire],
      );
      final route = SheetRouting(project.pages.single).route(wire);
      expect(route.points, isNot(contains(point)));
      expect(route.conflict, point);
      final issue = validateProject(
        project,
      ).singleWhere((d) => d.code == 'no_route');
      expect((issue.wireId, issue.position), (wire.id, point));
      expect(wire.waypoints, const [point]);
    },
  );

  test('new via points cannot vanish during route simplification', () {
    final p = terminalProject(const {'a': Vec2(100, 100), 'b': Vec2(300, 300)});
    expect(
      () => ProjectEngine(p).execute([
        Connect('sheet', from: a, to: b, via: const [Vec2(100, 100)]),
      ]),
      failsWith('no_route'),
    );
  });
}
