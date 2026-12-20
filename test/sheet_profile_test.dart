// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_storage_web.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'page_navigation_test.dart' show mount, sheetRow;

void main() {
  testWidgets(
    'a custom type can be assigned, removed and restored from the sheet menu',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final factory = ProjectPersistence.storageFactory;
      ProjectPersistence.storageFactory = PreferencesProjectStorage.new;
      addTearDown(() => ProjectPersistence.storageFactory = factory);
      final app = (await mount(tester)).active;
      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      Future<void> open() async {
        await tester.tap(
          sheetRow('1 · First page'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tap(find.text(l10n.editSheetProfile));
      }

      await open();
      await tap(find.byType(DropdownButtonFormField<String>));
      await tap(find.text(l10n.sheetProfileNew).last);
      await tester.enterText(find.byType(TextFormField), 'Draft');
      await tap(find.text(l10n.sheetProfileAnalysis));
      await tap(find.text(l10n.save));
      expect(app.project.typeLabel(app.sheet), 'Draft');
      expect(app.project.analyses(app.sheet), isFalse);
      expect(app.undoHistory.single.label, l10n.sheetProfileChanged);
      final id = app.sheet.profileId;
      await open();
      await tap(find.text(l10n.sheetProfileRemove));
      await tap(find.text(l10n.save));
      expect(app.project.sheetProfiles, isEmpty);
      expect(app.project.analyses(app.sheet), isTrue);
      app.undo();
      await tester.pumpAndSettle();
      expect(app.sheet.profileId, id);
      expect(app.project.typeLabel(app.sheet), 'Draft');
      expect(app.sheet.type, SheetType.multiLine);
    },
  );
}
