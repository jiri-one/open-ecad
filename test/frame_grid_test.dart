// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-model/src/frame/tests.rs, crates/openecraft-design/src/references/tests.rs and
// crates/openecraft-core/src/render/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/document_layout.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'frame_template_editor_test.dart' show openEditor, click;
import 'localization_test.dart' show pdfText;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

  test(
    'a four-digit column appears in full on both strips, SVG and PDF',
    () async {
      final frame = FrameTemplates.builtin.copyWith(
        zones: const FrameZones(
          columns: 80,
          rows: 4,
          numbering: FrameNumbering.project,
        ),
      );
      final sheets = [
        for (var i = 1; i <= 14; i++)
          Sheet(id: 's$i', number: '$i', name: 'Page $i'),
      ];
      final p = EcadProject(
        id: 'dense',
        name: 'Columns',
        pages: sheets,
        frameTemplates: [frame],
      );
      final address = frameAddress(p, sheets.last, const Vec2(30, 30))!;
      expect(address.label, 'A1041');
      final prepared = layoutDocument(p).pages.last.frame;
      expect(prepared.overflowFieldIds, isEmpty);
      for (final (i, slot) in prepared.source.geometry.zoneLabelSlots.indexed) {
        expect(
          prepared.lines.singleWhere((l) => l.slotIndex == i).text,
          slot.text,
        );
      }
      final export = ProjectExportService();
      expect(
        '>1041</text>'.allMatches(export.svg(p, sheetId: sheets.last.id)),
        hasLength(2),
      );
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        expect(
          await pdfText(await export.pdf(p, sheetId: sheets.last.id), python),
          contains('1041'),
        );
      }
    },
  );

  test(
    'a continuation resolves the target frame and omits the zone when strips are off',
    () async {
      final source = Sheet(
        id: 'from',
        number: '21',
        name: 'Start',
        continuations: const [
          ContinuationMarker(
            id: 'a',
            linkId: 'signal',
            position: Vec2(270, 390),
          ),
        ],
      );
      final target = Sheet(
        id: 'to',
        number: '22',
        name: 'End',
        continuations: const [
          ContinuationMarker(
            id: 'b',
            linkId: 'signal',
            position: Vec2(540, 370),
          ),
        ],
      );
      final export = ProjectExportService();
      for (final zones in [true, false]) {
        final project = EcadProject(
          id: 'ref',
          name: 'Grid',
          pages: [
            source,
            target.copyWith(frame: FrameChoice.inherit(zones: zones)),
          ],
          continuationLinks: const [
            ContinuationLink(id: 'signal', label: 'Line'),
          ],
        );
        final text = zones ? '22 · D5' : '22';
        final ref =
            SchematicLayout(
              ProjectResolver(project),
              source,
            ).markerLabels['a']!;
        expect(ref.references.single.text, text);
        expect(
          export.svg(project, sheetId: source.id),
          contains('>$text</text>'),
        );
        if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
          final printed = await pdfText(
            await export.pdf(project, sheetId: source.id),
            python,
          );
          expect(printed, zones ? contains('D5') : isNot(contains('D5')));
        }
      }
    },
  );

  test(
    'the target strip gives the same device address on screen and in print',
    () async {
      final seed = createBuiltinComponent(
        componentId: 'supply',
        deviceId: 'main',
        kind: DeviceKind.supply,
        designation: '-P1',
        position: const Vec2(300, 200),
      );
      final sheet = Sheet(
        id: 'first',
        number: '13',
        name: 'Power',
        devices: [seed.device],
      );
      final other = Sheet(
        id: 'second',
        number: '14',
        name: 'Control',
        width: 840,
        height: 594,
        devices: [
          seed.device.copyWith(
            id: 'aux',
            position: const Vec2(160, 120),
            mode: OccurrenceMode.reference,
          ),
        ],
      );
      final project = EcadProject(
        id: 'p',
        name: 'Grid',
        pages: [sheet, other],
        components: [seed.component],
        frameTemplates: [
          FrameTemplates.builtin.copyWith(
            zones: const FrameZones(
              pitch: FramePitch.mm40,
              numbering: FrameNumbering.project,
            ),
          ),
        ],
      );
      final resolver = ProjectResolver(project);
      expect(resolver.crossReferences(seed.device), '14 · B12');
      expect(
        layoutDeviceCrossReferences(resolver, seed.device).single.text,
        contains('14 · B12'),
      );
      final export = ProjectExportService();
      expect(export.svg(project, sheetId: sheet.id), contains('14 · B12'));
      if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
        expect(
          await pdfText(await export.pdf(project, sheetId: sheet.id), python),
          contains('B12'),
        );
      }
      final off = project.copyWith(
        documentLanguage: 'cs',
        pages: [
          sheet,
          other.copyWith(frame: const FrameChoice.inherit(zones: false)),
        ],
      );
      final withoutZones = ProjectResolver(off);
      const coordinates = '14 · 160,0/120,0';
      expect(withoutZones.crossReferences(seed.device), coordinates);
      expect(
        layoutDeviceCrossReferences(withoutZones, seed.device).single.text,
        'viz $coordinates',
      );
    },
  );

  test('a function beyond the border keeps its page and no zone', () async {
    final demo = DemoProject.create(language: 'en');
    final source = demo.pages.first;
    final coil = source.devices.single;
    final contact = demo.pages[1].devices.first.copyWith(
      position: const Vec2(5, 250),
    );
    final second = Sheet(
      id: 'outside',
      name: 'Contact',
      number: '14',
      documentCode: 'S',
      structure: StructureContext(locationPath: ['A']),
      devices: [contact],
    );
    final project = demo.copyWith(pages: [source, second]);
    final resolver = ProjectResolver(project);
    final link = layoutDeviceCrossReferences(resolver, coil).single;
    expect(link.target.device.id, contact.id);
    expect(link.text, 'see +A&S/14');
    expect(resolver.crossReferences(coil), '+A&S/14');
    expect(frameAddress(project, second, contact.position), isNotNull);
    final zone = frameAddress(project, source, coil.position)!.label;
    expect(resolver.crossReferences(contact), '01 (M) · $zone');
    final export = ProjectExportService();
    expect(
      export.svg(project, sheetId: source.id),
      contains('>see +A&amp;S/14</text>'),
    );
    if (Platform.environment['ECAD_PDF_PYTHON'] case final python?) {
      final text = await pdfText(
        await export.pdf(project, sheetId: source.id),
        python,
      );
      expect(text, contains('+A&S/14'));
      expect(text, isNot(contains('+A&S/14 ·')));
    }
  });

  testWidgets('the editor saves pitch and numbering independently', (
    tester,
  ) async {
    FrameTemplate? result;
    await openEditor(tester, (v) => result = v);
    Future<void> choose(String key, String label) async {
      final menu = find.byKey(ValueKey(key));
      await Scrollable.ensureVisible(tester.element(menu), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await click(tester, label);
    }

    await choose('frame-pitch', '50 mm');
    await choose('frame-numbering', l10n.frameByProject);
    await click(tester, l10n.applyToDraft);
    expect(result!.zones.pitch, FramePitch.mm50);
    expect(result!.zones.numbering, FrameNumbering.project);
  });
}
