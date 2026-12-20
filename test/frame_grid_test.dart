// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-model/src/frame/tests.rs and
// crates/openecraft-core/src/render/tests.rs. See THIRD_PARTY_NOTICES.md.

import 'dart:io';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/export_fonts.dart';
import 'package:open_ecad/services/project_export.dart';
import 'package:open_ecad/services/schematic_annotations.dart';
import 'frame_template_editor_test.dart' show openEditor, click;
import 'localization_test.dart' show pdfText;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ExportFonts.load);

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
        pages: [
          sheet,
          other.copyWith(frame: const FrameChoice.inherit(zones: false)),
        ],
      );
      expect(
        ProjectResolver(off).crossReferences(seed.device),
        '14 · 160.0/120.0',
      );
    },
  );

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
