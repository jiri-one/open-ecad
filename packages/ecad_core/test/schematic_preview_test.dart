// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-analysis/tests/it/design_crate/routing.rs: frames, crossings,
// explicit directions, facing poles and off-grid placement.
// openecraft-api/src/builtin/drawing/tests.rs: manual and automatic routes.
// openecraft-canvas/src/editor/tests.rs: arrow and drag parity.
// See THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'autoconnect_test.dart' show a, b, sheet, project;
import 'corner_insertion_test.dart' show connected;
import 'obstacle_routing_test.dart'
    show c, d, row, horizontal, vertical, barrier;
import 'support.dart';
import 'wire_insertion_test.dart' show failsWith;

List<EcadCommand> _place(Device device) => [
  AddComponent(syntheticComponent(device)),
  AddDevice('sheet', device),
];

void _sameRoutes(SchematicPreview preview, Sheet committed) {
  final wires = AutoConnect.wires(committed);
  expect(preview.routes, hasLength(wires.length));
  for (final wire in wires) {
    final planned = preview.routes.keys.singleWhere((w) => w.id == wire.id);
    expect(planned.joins(wire.from, wire.to), isTrue);
    expect(planned.waypoints, wire.waypoints);
    expect(
      preview.routes[planned]!.points,
      SheetRouting(committed).route(wire).points,
    );
  }
}

void main() {
  for (final shared in [true, false]) {
    test('a replacement path needs a common terminal, shared $shared', () {
      final before = project(sheet(row(y: 240, end: 480)));
      final device = block('tap', const Vec2(300, 240), PortSide.left).copyWith(
        symbol: PortBlockSpec(
          width: 20,
          height: 20,
          ports: [
            for (final side in [PortSide.left, PortSide.right, PortSide.top])
              BlockPort(
                id: side.name,
                side: side,
                fraction: .5,
                terminalId: shared ? 'through' : side.name,
              ),
          ],
        ),
      );
      final local = MovePreview.place(before.pages.single, device);
      final full = SchematicPreview(before, 'sheet', _place(device));
      expect(local.removed.single.joins(a, b), isTrue);
      expect(local.added, hasLength(2));
      expect(local.problem, isNull);
      expect(local.unverified, isFalse);
      expect(full.problem?.code, shared ? null : 'net_split');
      expect(
        PreviewNets(before).accepts(local, placement: device),
        full.state == PreviewState.proposed,
      );
      final engine = ProjectEngine(before);
      if (shared) {
        full.commit(engine);
        expect(engine.project.revision, before.revision + 1);
        expect(AutoConnect.wires(engine.project.pages.single), hasLength(2));
        expect(connected(engine.project, a, b), isTrue);
      } else {
        expect(() => full.commit(engine), failsWith('net_split'));
        expect(engine.canUndo, isFalse);
      }
    });
  }

  test(
    'local placement reaches a distant free pin and preserves an unrelated route',
    () {
      final run = Wire(id: 'remote', from: c, to: d);
      final source = sheet(
        [
          block('a', const Vec2(100, 203.5), PortSide.right),
          block('c', const Vec2(100, 2000), PortSide.right),
          block('d', const Vec2(500, 2000), PortSide.left),
        ],
        wires: [run],
      ).copyWith(width: 22000, height: 3000);
      final part = block('b', const Vec2(20000, 203.5), PortSide.left);
      final local = MovePreview.place(source, part);
      final full = SchematicPreview(project(source), 'sheet', _place(part));
      expect(local.problem, isNull);
      expect(local.unverified, isFalse);
      expect(local.isReused(run.id), isTrue);
      expect(local.added.single.joins(a, b), isTrue);
      expect(local.added.single.id, full.added.single.id);
      expect(local.removed, isEmpty);
      expect(local.routes.length, full.routes.length);
      for (final entry in local.routes.entries) {
        final match = full.routes.keys.singleWhere((w) => w.id == entry.key.id);
        expect(entry.value.points, full.routes[match]!.points);
      }
    },
  );

  test(
    'an off-grid placement across a framed sheet keeps a crossing separate',
    () {
      final source = sheet(
        [
          block('a', const Vec2(100, 200.5), PortSide.right),
          block('c', const Vec2(300, 100), PortSide.bottom),
          block('d', const Vec2(300, 400), PortSide.top),
        ],
        wires: [vertical],
      ).copyWith(showFrame: true);
      final before = EcadProject.fromJson(
        jsonDecode(jsonEncode(project(source))),
      );
      final page = before.pages.single;
      final engine = ProjectEngine(before);
      final raw = block('b', const Vec2(500, 200.6), PortSide.left);
      final position = PinSnap(page, grid: 10).snapPlacement(raw);
      final commands = _place(raw.copyWith(position: position));
      final preview = SchematicPreview(before, page.id, commands);
      expect(preview.state, PreviewState.proposed);
      final addition = preview.added.single;
      expect(addition.isAutomatic, isTrue);
      expect(addition.joins(a, b), isTrue);
      expect(preview.routes[addition]!.points, const [
        Vec2(110, 200.5),
        Vec2(490, 200.5),
      ]);
      expect(preview.removed, isEmpty);
      expect(page.showFrame, isTrue);
      expect(page.deviceById('b'), isNull);
      expect(engine.project.revision, before.revision);
      expect(engine.canUndo, isFalse);
      commands.clear();
      preview.commit(engine);
      final result = engine.project;
      _sameRoutes(preview, result.pages.single);
      expect(result.pages.single.wires.single.id, vertical.id);
      expect(connected(result, a, b), isTrue);
      expect(connected(result, c, d), isTrue);
      expect(connected(result, a, c), isFalse);
      final opened = EcadProject.fromJson(jsonDecode(jsonEncode(result)));
      _sameRoutes(preview, opened.pages.single);
      expect(engine.undoHistory, hasLength(1));
      expect(engine.undo(), isTrue);
      expect(engine.project.pages.single, same(page));
      expect(engine.redo(), isTrue);
      _sameRoutes(preview, engine.project.pages.single);
    },
  );

  test(
    'an explicit route occupies both facing ports without an automatic duplicate',
    () {
      final before = project(sheet([row().first]));
      final preview = SchematicPreview(before, 'sheet', [
        ..._place(row().last),
        AddWire('sheet', horizontal),
      ]);
      expect(preview.added.single.isAutomatic, isFalse);
      final engine = ProjectEngine(before);
      preview.commit(engine);
      final page = engine.project.pages.single;
      expect(AutoConnect.automaticWires(page), isEmpty);
      expect(page.wires.single.id, horizontal.id);
      _sameRoutes(preview, page);
    },
  );

  for (final (kind, poles) in [(DeviceKind.main3, 3), (DeviceKind.main4, 4)]) {
    test('each of $poles opposing poles gets one derived edge', () {
      Device part(String id, double y) =>
          syntheticDevice(id: id, kind: kind, position: Vec2(300, y));
      final before = project(sheet([part('upper', 100)]));
      final commands = _place(part('lower', 400));
      final preview = SchematicPreview(before, 'sheet', commands);
      expect(preview.added, hasLength(poles));
      expect(preview.added.map((w) => w.from).toSet(), hasLength(poles));
      expect(preview.added.map((w) => w.to).toSet(), hasLength(poles));
      final engine = ProjectEngine(before);
      preview.commit(engine);
      final page = engine.project.pages.single;
      _sameRoutes(preview, page);
      for (final copy in [page, page.copyWith()]) {
        expect(copy.wires, isEmpty);
        expect(AutoConnect.automaticWires(copy), hasLength(poles));
        for (final wire in AutoConnect.automaticWires(copy)) {
          final path = SheetRouting(copy).route(wire).points;
          expect(path.first.x, path.last.x);
          expect(path.first.y, lessThan(path.last.y));
        }
      }
    });
  }

  test(
    'a nudge cannot merge two existing nets even when both old edges survive',
    () {
      final base = terminalProject(const {
        'a': Vec2(200, 100),
        'b': Vec2(200, 200),
        'c': Vec2(210, 400),
        'd': Vec2(210, 500),
      });
      final engine = ProjectEngine(base);
      final page = base.pages.single;
      final drag = MovePreview(page, const {
        'c': Vec2(200, 400),
        'd': Vec2(200, 500),
      });
      expect(PreviewNets(base).accepts(drag), isFalse);
      final preview =
          SchematicPreview.nudge(base, page.id, {
            'c',
            'd',
          }, const Vec2(-10, 0))!;
      expect(preview.state, PreviewState.rejected);
      expect(preview.problem!.code, 'net_merge');
      expect(preview.added.single.id, drag.added.single.id);
      expect(preview.removed, isEmpty);
      expect(
        preview.routes[preview.added.single]!.points,
        drag.routes[drag.added.single]!.points,
      );
      expect(() => preview.commit(engine), failsWith('net_merge'));
      expect(() => engine.execute(preview.commands), failsWith('net_merge'));
      expect(engine.project, same(base));
      expect(engine.canUndo, isFalse);
      expect(AutoConnect.wires(page), hasLength(2));
    },
  );

  test('a rejected nudge shows the old and new wire together', () {
    final before = project(
      sheet([
        block('a', const Vec2(100, 100), PortSide.bottom),
        block('b', const Vec2(100, 300), PortSide.top),
        block('c', const Vec2(300, 300), PortSide.top),
      ]),
    );
    final preview =
        SchematicPreview.nudge(before, 'sheet', {'a'}, const Vec2(200, 0))!;
    expect(preview.state, PreviewState.rejected);
    expect(preview.problem!.code, 'net_split');
    expect(preview.removed.single.joins(a, b), isTrue);
    expect(preview.added.single.joins(a, c), isTrue);
  });

  test('a common nudge keeps the route, endpoints and one undo step', () {
    final base = project(sheet(row(), wires: [horizontal]));
    final engine = ProjectEngine(base);
    final preview =
        SchematicPreview.nudge(base, 'sheet', {'a', 'b'}, const Vec2(0, 10))!;
    expect(preview.state, PreviewState.proposed);
    expect(preview.added, isEmpty);
    expect(preview.removed, isEmpty);
    final drag = MovePreview(base.pages.single, const {
      'a': Vec2(100, 210),
      'b': Vec2(500, 210),
    });
    expect(
      preview.routes.values.single.points,
      drag.routes.values.single.points,
    );
    preview.commit(engine);
    _sameRoutes(preview, engine.project.pages.single);
    expect(engine.undoHistory, hasLength(1));
    expect(() => preview.commit(engine), failsWith('stale_revision'));
    expect(engine.undo(), isTrue);
    expect(engine.canUndo, isFalse);
    expect(() => preview.commit(engine), failsWith('stale_revision'));
    expect(engine.canRedo, isTrue);
  });

  test('a different snapshot, stale selection or zero nudge makes no edit', () {
    final base = project(sheet(row()));
    final engine = ProjectEngine(base.copyWith());
    final preview =
        SchematicPreview.nudge(base, 'sheet', {'a', 'b'}, const Vec2(0, 10))!;
    expect(() => preview.commit(engine), failsWith('stale_preview'));
    expect(
      SchematicPreview.nudge(base, 'sheet', {'a', 'gone'}, const Vec2(0, 10)),
      isNull,
    );
    expect(SchematicPreview.nudge(base, 'sheet', {'a'}, Vec2.zero), isNull);
    expect(engine.canUndo, isFalse);
  });

  test('a prepared wire insertion previews the exact replacement sections', () {
    final base = project(sheet(row(), wires: [horizontal]));
    final device = syntheticDevice(
      id: 'f',
      kind: DeviceKind.fuse,
      position: const Vec2(300, 200),
      rotation: 270,
    );
    final preview = SchematicPreview(base, 'sheet', [
      AddComponent(syntheticComponent(device)),
      InsertIntoWire('sheet', from: a, to: b, device: device),
    ]);
    expect(preview.state, PreviewState.proposed);
    expect(preview.removed.single.id, horizontal.id);
    expect(preview.added, hasLength(2));
    final engine = ProjectEngine(base);
    preview.commit(engine);
    _sameRoutes(preview, engine.project.pages.single);
    expect(connected(engine.project, a, b), isFalse);
  });

  test('an enlarged search budget cannot approve an unsavable detour', () {
    final base = project(
      sheet(
        [...row(end: 200000), barrier('wall', const Vec2(260, 350))],
        wires: [horizontal],
      ),
    );
    final engine = ProjectEngine(base);
    for (final limit in [1200, 100000]) {
      final preview =
          SchematicPreview.nudge(
            base,
            'sheet',
            {'wall'},
            const Vec2(0, -150),
            routeLimit: limit,
          )!;
      expect(
        preview.state,
        limit == 1200 ? PreviewState.unverified : PreviewState.rejected,
      );
      if (limit == 100000) {
        expect(preview.problem!.code, 'no_route');
        expect(preview.routes.values.single.points, isEmpty);
      }
      expect(() => preview.commit(engine), failsWith('no_route'));
      expect(engine.project, same(base));
      expect(engine.canUndo, isFalse);
    }
  });

  test('a truncated preview retries the route before committing', () {
    final source = sheet(
      [...row(), barrier('wall', const Vec2(300, 350))],
      wires: [horizontal],
    );
    final before = project(source);
    final preview =
        SchematicPreview.nudge(
          before,
          source.id,
          {'wall'},
          const Vec2(0, -150),
          routeLimit: 0,
        )!;
    expect(preview.state, PreviewState.unverified);
    expect(preview.problem, isNull);
    expect(preview.routes.values.single.unverified, isTrue);
    final engine = ProjectEngine(before);
    preview.commit(engine);
    final route = SheetRouting(engine.project.pages.single).route(horizontal);
    expect(route.unverified, isFalse);
    expect(route.conflict, isNull);
    expect(route.points.length, greaterThan(2));
  });

  test('a missed anchor on full verification leaves the original intact', () {
    final anchored = horizontal.copyWith(waypoints: const [Vec2(300, 200)]);
    final source = sheet(
      [...row(), barrier('wall', const Vec2(300, 350))],
      wires: [anchored],
    );
    final before = project(source);
    final engine = ProjectEngine(before);
    for (final limit in [0, 1200]) {
      final preview =
          SchematicPreview.nudge(
            before,
            source.id,
            {'wall'},
            const Vec2(0, -150),
            routeLimit: limit,
          )!;
      expect(
        preview.state,
        limit == 0 ? PreviewState.unverified : PreviewState.rejected,
      );
      expect(() => preview.commit(engine), failsWith('no_route'));
      expect(engine.project, same(before));
      expect(engine.canUndo, isFalse);
    }
  });

  test('a rejected command without a candidate exposes no phantom edges', () {
    final before = project(sheet(row()));
    final preview = SchematicPreview(before, 'sheet', [
      AddDevice('sheet', row().first),
    ]);
    expect(preview.state, PreviewState.rejected);
    expect(preview.problem!.code, 'duplicate_id');
    expect(preview.routes, isEmpty);
    expect(preview.added, isEmpty);
    expect(preview.removed, isEmpty);
  });
}
