// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3, see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/app/workspace.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'capture, review, rotate, place and detach as independent undo steps',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final seed = createBuiltinComponent(
        componentId: 'unit',
        deviceId: 'dev',
        kind: DeviceKind.coil,
        designation: '-K1',
        position: const Vec2(200, 200),
        description: r'${V}',
      );
      final app = EditorController(
        initialProject: EcadProject(
          id: 'p',
          name: 'P',
          components: [seed.component],
          pages: [
            Sheet(id: 's', name: 'S', number: '1', devices: [seed.device]),
          ],
        ),
        autosaveEnabled: false,
      );
      addTearDown(app.dispose);
      await tester.pumpWidget(OpenEcadApp(controller: app));
      await tester.pumpAndSettle();
      app.select({'dev'});
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(Tab, 'Značky'));
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.text(l10n.blockCapture));
      await tester.enterText(find.byType(TextFormField).first, 'Pump');
      await tester.enterText(find.byType(TextFormField).at(3), '24');
      await tap(find.text(l10n.libraryChanges));
      expect(app.project.blockDefinitions, isEmpty);
      await tap(find.text(l10n.apply));
      expect(
        app.project.blockDefinitions.single.parameters.single.initial,
        '24',
      );
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.widgetWithText(FilledButton, l10n.blockPlace));
      await tap(find.text(l10n.libraryChanges));
      expect(find.text(l10n.blockBom), findsOneWidget);
      await tap(find.widgetWithText(FilledButton, l10n.blockPlace));
      expect(app.pastePreview!.link, isNotNull);
      expect(app.sheet.devices, hasLength(1));
      app.rotateSelection();
      app.mirrorSelection();
      expect(
        app.placeClipboard(const Vec2(550, 360)),
        isTrue,
        reason: app.status,
      );
      await tester.pumpAndSettle();
      final link = app.sheet.blocks.single;
      final device = app.sheet.deviceById(link.ids['dev']!)!;
      expect(device.rotation, link.transform.rotation);
      expect(device.mirrored, isTrue);
      expect(app.project.componentById(device.componentId)!.description, '24');
      app.undo();
      expect(app.sheet.blocks, isEmpty);
      app.redo();
      expect(app.sheet.blocks.single.id, link.id);
      await tester.pumpAndSettle();
      await tap(find.byTooltip(l10n.linkedBlocks));
      await tap(find.byTooltip(l10n.blockDetach));
      await tap(find.text(l10n.apply));
      expect(app.sheet.blocks, isEmpty);
      expect(app.sheet.devices, hasLength(2));
      app.undo();
      expect(app.sheet.blocks.single.id, link.id);
    },
  );
}
