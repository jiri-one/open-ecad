// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/schematic_annotations.dart';

import '../packages/ecad_core/test/contact_image_fixture.dart';
import 'clipboard_service_test.dart' show capture;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  for (final framed in [false, true]) {
    test(
      'paste uses destination metadata, obstacles and current position (frame $framed)',
      () {
        final source = contactProject(
          image: framed ? const ContactImageSettings() : null,
          sameSheet: true,
        );
        final destination = Sheet(
          id: 'target',
          number: '9.2',
          name: 'Target',
          sectionId: 'g',
          structure: StructureContext(locationPath: ['A']),
          documentCode: 'S',
          showFrame: framed,
          graphics: [
            DrawingElement(
              id: 'existing',
              kind: DrawingKind.text,
              position: const Vec2(490, 395),
              width: 120,
              height: 24,
              text: 'Control',
            ),
          ],
        );
        final project = source.copyWith(
          sections: const [SheetSection(id: 'g', name: 'Control', number: '9')],
          pages: [...source.pages, destination],
        );
        final fragment = capture(project, {
          for (final d in source.pages.single.devices) d.id,
        });
        final copy = fragment.prepare(
          project: project,
          target: destination,
          sessionId: 'session',
          instanceId: 'instance',
          generation: 2,
        );
        final original = copy.previewAt(copy.anchor);
        final position = copy.anchor + const Vec2(100, 150);
        final placed = copy.previewAt(position);
        expect(copy.previewAt(position), same(placed));
        expect(placed.project.pages.first, same(project.pages.first));
        expect(placed.sheet.graphics.single.id, 'existing');
        final engine = ProjectEngine(project)..execute(
          copy.commandsAt(position),
          expectedRevision: project.revision,
        );
        final actual = SchematicLayout(
          ProjectResolver(engine.project),
          engine.project.pages.last,
        );
        final coil =
            placed.incoming.devices.singleWhere((d) => d.isMainFunction).id;
        final links = placed.layout.references[coil]!;
        expect(links, isNotEmpty);
        if (!framed) {
          expect(
            links.map((r) => r.text),
            contains(contains('2 · 250.0/250.0')),
          );
          expect(
            original.layout.references[coil]!.map((r) => r.text),
            contains(contains('2 · 150.0/100.0')),
          );
        } else {
          expect(placed.layout.contactImages[coil], isNotNull);
        }
        for (final device in placed.incoming.devices) {
          final id = device.id;
          Iterable<Object> linksOf(SchematicLayout layout) => [
            for (final r in layout.references[id]!)
              (
                r.target.sheet.id,
                r.target.device.id,
                r.text,
                r.bounds,
                r.contactImage,
              ),
          ];
          expect(linksOf(placed.layout), linksOf(actual));
          expect(placed.layout.texts(id), actual.texts(id));
        }
      },
    );
  }
}
