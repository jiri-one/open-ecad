// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:file_selector/file_selector.dart';

import '../app/controller.dart';
import '../app/workspace_controller.dart';
import '../l10n/language.dart';
import '../services/file_download.dart';
import 'frame_settings_draft.dart';

Future<void> pickSheetDocument(
  EditorController doc,
  WorkspaceController? workspace, {
  String? replaceId,
}) async {
  final guard = FrameEditGuard(doc, sheetId: replaceId);
  try {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: l10n.documentFiles,
          extensions: SheetDocument.extensions,
        ),
      ],
    );
    if (file == null || !guard.current) return;
    if (await file.length() > SheetDocument.maxBytes) {
      throw SheetDocument.invalid;
    }
    final document = SheetDocument(file.name, await file.readAsBytes());
    if (!guard.current) return;
    if (doc.attachDocument(document, replaceId: replaceId) &&
        replaceId == null) {
      workspace?.openSheet(doc, doc.activeSheetId);
    }
  } on Exception catch (e) {
    if (guard.current) doc.reportLocalized(() => errorText(e));
  }
}

Future<void> saveSheetDocument(
  EditorController doc,
  SheetDocument document,
) async {
  final guard = FrameEditGuard(doc);
  try {
    await saveFileBytes(
      document.bytes,
      fileName: document.name,
      mimeType: 'application/octet-stream',
      extension: document.extension,
    );
  } on Exception catch (e) {
    if (guard.current) doc.reportLocalized(() => errorText(e));
  }
}
