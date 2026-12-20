import 'dart:async';
import 'package:ecad_core/ecad_core.dart';

import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/services/project_storage_web.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  Languages.current = 'cs';
  ProjectPersistence.storageFactory = PreferencesProjectStorage.new;
  await testMain();
}
