// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-canvas/src/editor/tests.rs: windows, outlines, IDs and large drawings.
// openecraft-core/src/spatial/tests.rs: stacking, hit and snap queries.
// openecraft-design/src/ops/tests.rs: selection references and stable order.
// openecraft-api/src/builtin/tests.rs: connection-preserving stacking.
// See THIRD_PARTY_NOTICES.md.
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/editor/drawing_graphics.dart';
import 'package:open_ecad/editor/schematic_selection.dart';
import 'package:open_ecad/editor/spatial_index.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/wire_strokes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'clipboard_service_test.dart' show capture, prepare;
import 'continuation_fixtures.dart' show continuationProject;
import 'mirror_test.dart' show mountEditor, rightClick, screenPoint;
import 'wiring_fixtures.dart' show wiringScene;

DrawingElement _frame(String id, {bool filled = false, bool notch = false}) =>
    DrawingElement(
      id: id,
      kind: DrawingKind.path,
      position: const Vec2(100, 100),
      width: 100,
      height: 100,
      strokeWidth: 2,
      stroke: '#111111',
      fill: filled ? '#333333' : null,
      path: [
        PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
        for (final p in [
          const Vec2(100, 0),
          if (notch) ...[
            const Vec2(100, 20),
            const Vec2(20, 20),
            const Vec2(20, 100),
          ] else
            const Vec2(100, 100),
          const Vec2(0, 100),
        ])
          PathSegment(verb: PathVerb.lineTo, points: [p]),
        PathSegment(verb: PathVerb.close),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a moving drop shifts the selectable gap on the fixed rail', () {
    final original = wiringScene(rail: true, crossing: true).pages.single;
    final sheet = original.copyWith(
      wires: [original.wires.singleWhere((w) => w.id == 'drop')],
      jumpStyle: JumpStyle.gap,
      jumpWire: JumpWire.horizontal,
    );
    final index = SelectionIndex();
    final strokes = WireJumps.forSheet(sheet);
    final rail = AutoConnect.automaticWires(sheet).single;
    for (final wire in AutoConnect.wires(sheet)) {
      final route = SheetRouting(sheet).route(wire);
      index.addWire(
        wire.id,
        [for (final p in route.points) Offset(p.x, p.y)],
        route.conflict,
        strokes: strokes[wire.id],
      );
    }
    final shift = {
      for (final d in sheet.devices)
        if (d.id == 'b' || d.id == 'd') d.id: d.position + const Vec2(50, 0),
    };
    final preview = MovePreview(sheet, shift);
    expect(preview.isReused(rail.id), isTrue);
    final moved = index.preview(shift, preview, sheet: sheet);
    const old = Offset(400, 300), next = Offset(450, 300);
    expect(moved.hits(old, 0).single.id, rail.id);
    expect(moved.hits(next, 0).single.id, 'drop');
    expect(index.hits(old, 0).single.id, 'drop');
    expect(index.hits(next, 0).single.id, rail.id);
  });

  test(
    'directional windows use the complete outline, empty notches and fill',
    () {
      final index = SelectionIndex();
      for (final element in [
        _frame('border'),
        _frame('filled', filled: true),
        _frame('notched', filled: true, notch: true),
        _frame('hidden', filled: true).copyWith(opacity: 0),
      ]) {
        final visual = DrawingVisual(element);
        addTearDown(visual.dispose);
        index.addGraphic(visual);
      }
      expect(index.window(const Offset(160, 150), const Offset(130, 130)), {
        'filled',
      });
      expect(
        index.window(const Offset(130, 150), const Offset(160, 130)),
        isEmpty,
      );
      expect(index.window(const Offset(150, 145), const Offset(121, 155)), {
        'notched',
        'filled',
      });
      expect(index.window(const Offset(150, 145), const Offset(121.001, 155)), {
        'filled',
      });
      expect(index.window(const Offset(99, 99), const Offset(201, 201)), {
        'border',
        'filled',
        'notched',
      });
      expect(
        index.window(const Offset(99.001, 99), const Offset(201, 201)),
        isEmpty,
      );
      expect(index.window(const Offset(210, 160), const Offset(201, 150)), {
        'border',
        'filled',
      });
      expect(index.hits(const Offset(155, 155), 0).map((t) => t.id), [
        'filled',
      ]);
    },
  );

  test(
    'a rotated text box excludes the empty corner of its axis-aligned bounds',
    () {
      final visual = DrawingVisual(
        DrawingElement(
          id: 'text',
          kind: DrawingKind.text,
          text: 'ABC',
          position: const Vec2(100, 100),
          rotation: 45,
          width: 100,
          height: 10,
        ),
      );
      addTearDown(visual.dispose);
      final index = SelectionIndex()..addGraphic(visual);
      expect(
        index.window(const Offset(160, 115), const Offset(150, 110)),
        isEmpty,
      );
      expect(index.window(const Offset(152, 155), const Offset(145, 150)), {
        'text',
      });
      expect(index.window(const Offset(92, 99), const Offset(171, 178)), {
        'text',
      });
    },
  );

  test(
    'inclusive queries keep exact edge and point contacts on either grid path',
    () {
      final grid = SpatialIndex<String>();
      grid.insert('small', const Rect.fromLTRB(120, 100, 128, 128));
      grid.insert('large', const Rect.fromLTRB(-1000000, -1000000, 128, 128));
      for (final extent in [128.0, 130.0, 1000000.0]) {
        final area = Rect.fromLTRB(128, 128, extent, extent);
        expect(grid.query(area), isEmpty);
        expect(grid.query(area, inclusive: true), {'large', 'small'});
      }
    },
  );

  test('a wire is tested along each leg, including a long middle span', () {
    final index =
        SelectionIndex()..addWire('bend', const [
          Offset(-450, 25),
          Offset(500, 25),
          Offset(500, 270),
        ], null);
    expect(index.window(const Offset(35, 12), const Offset(12, 40)), {'bend'});
    expect(index.window(const Offset(12, 12), const Offset(35, 40)), isEmpty);
    expect(index.window(const Offset(35, 100), const Offset(12, 40)), isEmpty);
    expect(index.window(const Offset(-451, 24), const Offset(501, 271)), {
      'bend',
    });
    expect(index.window(const Offset(35, 18), const Offset(12, 24.325)), {
      'bend',
    });
    expect(
      index.window(const Offset(35, 18), const Offset(12, 24.324)),
      isEmpty,
    );
  });

  test(
    'selection follows all arms, filled dots and separated wire strokes',
    () {
      const tee = ConnectionCorner(
        id: 'tee',
        position: Vec2(50, 50),
        kind: JunctionKind.tee,
      );
      const cross = ConnectionCorner(
        id: 'cross',
        position: Vec2(100, 50),
        kind: JunctionKind.cross,
      );
      final index =
          SelectionIndex()
            ..addCorner(tee, dot: TeeDot.large)
            ..addCorner(cross)
            ..addWire(
              'gap',
              const [Offset(10, 80), Offset(80, 80)],
              null,
              strokes: const [
                [Vec2(10, 80), Vec2(46, 80)],
                [Vec2(54, 80), Vec2(80, 80)],
              ],
            );
      for (final node in [tee, cross]) {
        for (final arm in node.arms) {
          final pin = node.portPosition(arm)!;
          expect(index.hits(Offset(pin.x, pin.y), 0).single.id, node.id);
        }
      }
      expect(index.window(const Offset(54, 46), const Offset(52, 47)), {'tee'});
      expect(index.hits(const Offset(53, 47), 0).single.id, 'tee');
      expect(index.hits(const Offset(50, 41), 0), isEmpty);
      expect(index.hits(const Offset(50, 80), 0), isEmpty);
      expect(index.window(const Offset(52, 79), const Offset(48, 81)), isEmpty);
      expect(index.hits(const Offset(54, 80), 0).single.id, 'gap');
    },
  );

  test('a corner and its wires remain reachable through overlapping fills', () {
    final sheet = wiringScene(withCorner: true).pages.single;
    final corner = sheet.corners.single;
    final index = SelectionIndex()..addCorner(corner);
    for (final wire in AutoConnect.wires(sheet)) {
      final route = SheetRouting(sheet).route(wire);
      index.addWire(
        wire.id,
        route.points.map((p) => Offset(p.x, p.y)).toList(),
        route.conflict,
      );
    }
    for (final id in ['under', 'above']) {
      final visual = DrawingVisual(
        _frame(id, filled: true).copyWith(position: const Vec2(350, 250)),
      );
      addTearDown(visual.dispose);
      index.addGraphic(visual);
    }
    final pin = corner.portPosition('a')!;
    final targets = index.hits(Offset(pin.x, pin.y), 0);
    expect(targets.map((t) => t.kind), [
      SelectionKind.corner,
      SelectionKind.wire,
      SelectionKind.graphic,
      SelectionKind.graphic,
    ]);
    expect(targets.skip(2).map((t) => t.id), ['above', 'under']);
    for (final item in targets) {
      expect(index[item.id], same(item));
      expect(
        index.window(item.bounds.topLeft, item.bounds.bottomRight),
        contains(item.id),
      );
    }
  });

  test('wire copies require both end owners and select the new wire by ID', () {
    final source = continuationProject(sameSheet: 0);
    final partial = prepare(capture(source, {'wire', 'source'}), source);
    expect(partial.preview.pages.single.wires, isEmpty);
    expect(() => capture(source, {'wire'}), throwsFormatException);
    expect(() => capture(source, {'symbol', 'unknown'}), throwsFormatException);
    for (final includeWire in [true, false]) {
      final copy = prepare(
        capture(source, {'symbol', 'source', if (includeWire) 'wire'}),
        source,
      );
      final page = copy.preview.pages.single;
      final wire = page.wires.single;
      expect(wire.id, isNot('wire'));
      expect(copy.selectedIds, {
        page.devices.single.id,
        page.continuations.single.id,
        wire.id,
      });
      expect(wire.from.ownerId, page.devices.single.id);
      expect(wire.to.ownerId, page.continuations.single.id);
      expect(wire.waypoints, source.pages.first.wires.single.waypoints);
    }
  });

  test('mixed deletion is one edit and automatic connections are derived', () {
    final source = continuationProject(sameSheet: 0);
    final app = EditorController(
      initialProject: source,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    app.select({'wire', 'source'});
    app.deleteSelection();
    expect(app.sheet.continuations, isEmpty);
    expect(app.sheet.wires, isEmpty);
    expect(app.selectedIds, isEmpty);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.sheet.wires.single.id, 'wire');
    final derived = EditorController(
      initialProject: wiringScene(withCorner: true),
      autosaveEnabled: false,
    );
    addTearDown(derived.dispose);
    derived.select(AutoConnect.wires(derived.sheet).map((w) => w.id).toSet());
    expect(derived.selectedIds, hasLength(2));
    derived.deleteSelection();
    expect(derived.canUndo, isFalse);
    expect(AutoConnect.wires(derived.sheet), hasLength(2));
  });

  test('a window can delete more wires than the transaction command limit', () {
    final source = continuationProject(
      sameSheet: ProjectLimits.maxCommands + 1,
    );
    final sheet = source.pages.first;
    final app = EditorController(
      initialProject: source.copyWith(
        pages: [
          sheet.copyWith(
            wires: [
              for (final m in sheet.continuations)
                Wire(
                  id: 'wire-${m.id}',
                  from: sheet.wires.single.from,
                  to: ContinuationRef(markerId: m.id),
                ),
            ],
          ),
        ],
      ),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    final ids = app.sheet.wires.map((w) => w.id).toSet();
    app.select(ids);
    app.deleteSelection();
    expect(app.sheet.wires, isEmpty);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.sheet.wires.map((w) => w.id).toSet(), ids);
    app.selectAll();
    app.deleteSelection();
    expect(app.sheet.wires, isEmpty);
    expect(app.sheet.continuations, isEmpty);
    expect(app.sheet.devices, isEmpty);
    expect(app.undoHistory, hasLength(1));
  });

  test('deleting a wire with graphics leaves both end owners intact', () {
    final source = continuationProject(sameSheet: 0);
    final app = EditorController(
      initialProject: source.copyWith(
        pages: [
          source.pages.first.copyWith(graphics: [_frame('border')]),
          ...source.pages.skip(1),
        ],
      ),
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    final original = app.sheet;
    app.select({'wire', 'border'});
    app.deleteSelection();
    expect(app.sheet.devices.single.id, 'symbol');
    expect(app.sheet.continuations.single.id, 'source');
    expect(app.sheet.wires, isEmpty);
    expect(app.sheet.graphics, isEmpty);
    expect(app.selectedIds, isEmpty);
    expect(app.undoHistory, hasLength(1));
    app.undo();
    expect(app.sheet.toJson(), original.toJson());
  });

  testWidgets('menu acts on the selected object behind another fill', (
    tester,
  ) async {
    final source = continuationProject();
    final app = await mountEditor(
      tester,
      source.copyWith(
        pages: [
          source.pages.first.copyWith(
            graphics: [
              _frame('lower', filled: true),
              _frame('upper', filled: true),
            ],
          ),
          ...source.pages.skip(1),
        ],
      ),
    );
    app.select({'lower'});
    await tester.pumpAndSettle();
    final point = screenPoint(tester, app, const Vec2(150, 150));
    await rightClick(tester, point);
    await tester.tap(find.text(l10n.bringToFront));
    await tester.pumpAndSettle();
    expect(app.sheet.graphics.map((g) => g.id), ['upper', 'lower']);
    expect(app.selectedIds, {'lower'});
    expect(app.undoHistory, hasLength(1));
    await rightClick(tester, point);
    await tester.tap(find.text(l10n.sendToBack));
    await tester.pumpAndSettle();
    expect(app.sheet.graphics.map((g) => g.id), ['lower', 'upper']);
    expect(app.undoHistory, hasLength(2));
  });

  test('front and back preserve selected order, wiring and one-step undo', () {
    final source = continuationProject(sameSheet: 2);
    final project = source.copyWith(
      pages: [
        source.pages.first.copyWith(
          graphics: [
            for (final id in ['g1', 'g2', 'g3', 'g4']) _frame(id),
          ],
        ),
        ...source.pages.skip(1),
      ],
    );
    final app = EditorController(
      initialProject: project,
      autosaveEnabled: false,
    );
    addTearDown(app.dispose);
    final wire = app.sheet.wires.single;
    final original = app.resolver.wirePath(app.sheet, wire);
    app.select({'g3', 'same-0', 'g1', 'source'});
    app.restackSelection(true);
    expect(app.sheet.graphics.map((g) => g.id), ['g2', 'g4', 'g1', 'g3']);
    expect(app.sheet.continuations.map((m) => m.id), [
      'same-1',
      'source',
      'same-0',
    ]);
    final revision = app.project.revision;
    app.restackSelection(true);
    expect(app.project.revision, revision);
    expect(app.undoHistory, hasLength(1));
    app.restackSelection(false);
    expect(app.sheet.graphics.map((g) => g.id), ['g1', 'g3', 'g2', 'g4']);
    expect(app.sheet.continuations.map((m) => m.id), [
      'source',
      'same-0',
      'same-1',
    ]);
    expect(app.sheet.wires.single.toJson(), wire.toJson());
    expect(app.resolver.wirePath(app.sheet, app.sheet.wires.single), original);
    app.undo();
    app.undo();
    expect(app.sheet.toJson(), project.pages.first.toJson());
  });

  test('hit, window and snap agree on 50,000 synthetic objects', () {
    final index = SelectionIndex();
    for (var i = 0; i < 50000; i++) {
      final a = Offset((i % 250) * 40.0, (i ~/ 250) * 40.0);
      index.addWire('w$i', [a, a + const Offset(20, 0)], null);
    }
    for (final i in [0, 249, 250, 23167, 49999]) {
      final center = Offset((i % 250) * 40.0 + 10, (i ~/ 250) * 40.0);
      expect(index.hits(center, 3).single.id, 'w$i');
      expect(index.snap(center + const Offset(2, 1), 3), center);
      expect(index.snap(center + const Offset(6, 0), 3), isNull);
      expect(
        index.window(center + const Offset(4, 4), center - const Offset(4, 4)),
        {'w$i'},
      );
    }
  });
}
