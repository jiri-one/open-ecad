// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-analysis/tests/it/model_crate/graphics.rs and
// crates/openecraft-canvas/src/editor/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'support.dart';
import 'transaction_checks_test.dart' show failsWith;

void main() {
  final base = wiredPoles();
  final text = DrawingElement(
    id: 'caption',
    kind: DrawingKind.text,
    position: const Vec2(300, 200),
    width: 100,
    height: 20,
    text: 'Field',
    layerId: 'notes',
  );
  EcadProject withLayer(DrawingLayer layer) => base.copyWith(
    pages: [
      base.pages.single.copyWith(graphics: [text], drawingLayers: [layer]),
    ],
  );

  for (final layer in const [
    DrawingLayer(id: 'notes', name: 'A', locked: true),
    DrawingLayer(id: 'notes', name: 'A', visible: false),
  ]) {
    test(
      'a protected layer rejects every graphics command, visible ${layer.visible}',
      () {
        final project = withLayer(layer);
        final engine = ProjectEngine(project);
        final sheet = project.pages.single;
        final replacement = text.copyWith(layerId: '', text: 'Other');
        for (final command in [
          UpdateGraphic('s', replacement),
          UpdateGraphics('s', [replacement]),
          MoveGraphics('s', {'caption': Vec2.zero}),
          DeleteGraphics('s', {'caption'}),
          AddGraphics('s', [text.copyWith(id: 'another')]),
          UpdateSheet(sheet.copyWith(graphics: [replacement])),
          UpdateSheet(sheet.copyWith(graphics: [])),
          if (layer.locked)
            UpdateSheet(
              sheet.copyWith(
                drawingLayers: const [
                  DrawingLayer(
                    id: 'notes',
                    name: 'A',
                    locked: true,
                    colour: '#008080',
                  ),
                ],
              ),
            ),
        ]) {
          expect(() => engine.execute([command]), failsWith('locked_layer'));
          expect(engine.project, same(project));
          expect(engine.canUndo, isFalse);
        }
        expect(sheet.visibleGraphics(), hasLength(layer.visible ? 1 : 0));
        engine.execute([
          EcadCommand.fromJson(
            UpdateSheet(sheet.copyWith(name: 'Other')).toJson(),
          ),
        ]);
        expect(
          engine.project.pages.single.graphics.single.toJson(),
          text.toJson(),
        );
      },
    );
  }

  test('layer order and styles survive a save without touching the wiring', () {
    const notes = DrawingLayer(
      id: 'notes',
      name: 'Notes',
      colour: '#223344',
      bold: true,
      printable: false,
    );
    const lines = DrawingLayer(
      id: 'lines',
      name: 'Outline',
      pattern: StrokePattern.dashDot,
      lineWidth: 2,
    );
    final sheet = base.pages.single;
    final path = DrawingElement(
      id: 'stroke',
      kind: DrawingKind.path,
      position: Vec2.zero,
      width: 300,
      height: 200,
      layerId: 'lines',
      stroke: '#222222',
      path: [
        PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
        PathSegment(verb: PathVerb.lineTo, points: [const Vec2(300, 200)]),
      ],
    );
    final engine = ProjectEngine(base)..execute([
      UpdateSheet(
        sheet.copyWith(
          graphics: [path, text],
          drawingLayers: [notes, lines],
          activeLayerId: 'notes',
        ),
      ),
    ]);
    final loaded =
        EcadProject.fromJson(
          jsonDecode(jsonEncode(engine.project)),
        ).pages.single;
    expect(loaded.activeLayerId, 'notes');
    final display = loaded.visibleGraphics().toList();
    expect(display.map((g) => g.id), ['caption', 'stroke']);
    expect(display.first.bold, isTrue);
    expect(display.first.fill, '#223344');
    expect(display.last.dash, [10, 4, 1, 4]);
    expect(display.last.strokeWidth, 2);
    expect(loaded.visibleGraphics(printing: true).single.id, 'stroke');
    expect(loaded.graphics.first.strokeWidth, 1);
    expect(
      loaded.wires.map((w) => w.toJson()),
      sheet.wires.map((w) => w.toJson()),
    );
    for (final (i, w) in sheet.wires.indexed) {
      expect(
        SheetRouting(loaded).route(loaded.wires[i]).points,
        SheetRouting(sheet).route(w).points,
      );
    }
    engine.undo();
    expect(engine.project.pages.single, same(sheet));
  });

  test(
    'layer names are unique and the active layer must allow new objects',
    () {
      const notes = DrawingLayer(id: 'notes', name: 'A');
      final project = withLayer(notes);
      final sheet = project.pages.single;
      for (final layers in const <List<DrawingLayer>>[
        [],
        [notes, DrawingLayer(id: 'b', name: ' a ')],
        [DrawingLayer(id: 'notes', name: ' ')],
        [DrawingLayer(id: 'notes', name: 'A', locked: true)],
        [DrawingLayer(id: 'notes', name: 'A', visible: false)],
      ]) {
        expect(
          () => ProjectEngine(project).execute([
            UpdateSheet(
              sheet.copyWith(drawingLayers: layers, activeLayerId: 'notes'),
            ),
          ]),
          throwsA(isA<EcadException>()),
        );
      }
    },
  );
}
