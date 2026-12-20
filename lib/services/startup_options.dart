// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';

class StartupOptions {
  const StartupOptions({this.projectPath, this.error});
  final String? projectPath;
  final String? error;
  bool get explicitRequest => projectPath != null || error != null;

  factory StartupOptions.parse(List<String> args, {bool isWeb = false}) {
    if (args.isEmpty) return const StartupOptions();
    if (isWeb) {
      return StartupOptions(error: l10n.projectIsUnavailableOnTheWeb);
    }
    final String path;
    if (args.length == 2 && args.first == '--project') {
      path = args.last;
    } else if (args.length == 1 && args.first.startsWith('--project=')) {
      path = args.first.substring('--project='.length);
    } else {
      return StartupOptions(error: l10n.expectedArgumentProjectPathOecad);
    }
    if (path.trim().isEmpty ||
        path.startsWith('--') ||
        path.contains('\u0000')) {
      return StartupOptions(error: l10n.theProjectArgumentRequiresAFilePath);
    }
    return StartupOptions(projectPath: path);
  }
}
