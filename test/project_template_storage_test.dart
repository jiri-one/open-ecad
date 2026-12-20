// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_storage_web.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'page_navigation_test.dart' show pagesProject;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'local templates never recover as projects and stale deletion cannot replace a newer template',
    () async {
      final persistence = ProjectPersistence(
        storage: PreferencesProjectStorage(),
      );
      final source = pagesProject('Original');
      await persistence.saveTemplate(source, ' Line ');
      final store = ProjectPersistence(storage: PreferencesProjectStorage());
      final summary = (await store.listTemplates()).single;
      expect(summary.name, 'Line');
      expect((await store.loadTemplate(summary)).id, isNot(source.id));
      expect(await store.listRecoveryIds(), isEmpty);
      expect(await store.loadAutosave(), isNull);
      await expectLater(
        store.loadAutosave(sessionId: summary.sessionId),
        throwsA(isA<ProjectStorageConflict>()),
      );
      await expectLater(
        store.saveTemplate(source, 'line'),
        throwsA(isA<LocalizedFormatException>()),
      );
      await store.saveWorkingCopy(WorkingCopy(source, sessionId: 'document'));
      await store.deleteTemplate(summary);
      await store.saveTemplate(source, 'LINE');
      await expectLater(
        store.deleteTemplate(summary),
        throwsA(isA<ProjectStorageConflict>()),
      );
      await expectLater(
        store.loadTemplate(summary),
        throwsA(isA<ProjectStorageConflict>()),
      );
      expect((await store.listTemplates()).single.name, 'LINE');
      expect(await store.listRecoveryIds(), ['document']);
      expect((await store.loadAutosave())!.project.name, 'Original');
    },
  );
}
