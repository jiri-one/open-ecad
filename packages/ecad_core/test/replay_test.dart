// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:test/test.dart';

import 'corner_insertion_test.dart' as corners;

EcadProject replay(EcadProject base, List<EcadCommand> commands) {
  final saved = jsonEncode(commands);
  EcadProject run(List<EcadCommand> batch) =>
      (ProjectEngine(base)..execute(batch)).project;
  final preview = run(commands);
  expect(run(commands).toJson(), preview.toJson());
  expect(run(decodeCommands(jsonDecode(saved))).toJson(), preview.toJson());
  expect(jsonEncode(commands), saved);
  return preview;
}

void main() {
  test('creation commands replay with identical objects and nested IDs', () {
    final demo = DemoProject.create();
    final sheet = demo.pages.first;
    final base = EcadProject(
      id: 'project',
      name: 'Test',
      pages: [sheet.copyWith(devices: [], wires: [], continuations: [])],
    );
    replay(base, [
      AddFrameTemplate(FrameTemplates.builtin.copyWith(id: 'other')),
      AddTerminalStrip(
        TerminalStrip(
          id: 'strip',
          reference: ComponentReference(localDesignation: 'X1'),
        ),
      ),
      for (final article in demo.articles) AddArticle(article),
      for (final component in demo.components) AddComponent(component),
      for (final link in demo.continuationLinks) AddContinuationLink(link),
      AddMountingLayout(demo.mountingLayouts.single),
      AddDevice(sheet.id, sheet.devices.single),
      for (final marker in sheet.continuations)
        AddContinuationMarker(sheet.id, marker),
      AddWire(sheet.id, sheet.wires.single),
      AddGraphics(sheet.id, [
        DrawingElement(
          id: 'line',
          kind: DrawingKind.path,
          position: const Vec2(100, 100),
          width: 20,
          height: 0,
          stroke: '#204060',
          path: [
            PathSegment(verb: PathVerb.moveTo, points: [Vec2.zero]),
            PathSegment(verb: PathVerb.lineTo, points: [const Vec2(20, 0)]),
          ],
        ),
      ]),
      for (final other in demo.pages.skip(1)) AddSheet(other),
    ]);
  });

  test('adding or moving a corner onto a bend reserves the second wire ID', () {
    final base = corners.fixture(bent: true);
    final sheet = base.pages.single;
    const corner = ConnectionCorner(
      id: 'corner',
      position: Vec2(200, 200),
      orientation: CornerOrientation.topRight,
    );
    final add = AddConnectionCorner(sheet.id, corner);
    final update = UpdateConnectionCorner(sheet.id, corner);
    final replace = UpdateSheet(sheet.copyWith(corners: [corner]));
    for (final (commands, id) in [
      ([add], add.splitWireId),
      (
        [
          AddConnectionCorner(
            sheet.id,
            corner.copyWith(position: const Vec2(600, 400)),
          ),
          update,
        ],
        update.splitWireId,
      ),
      ([replace], replace.splitWireIds[corner.id]),
    ]) {
      final result = replay(base, commands);
      expect(result.pages.single.wires.map((w) => w.id), ['manual', id]);
    }
  });
}
