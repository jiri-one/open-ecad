// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../services/keyboard_shortcuts.dart';
import '../widgets/occurrence_dialog.dart' show electricalSheet;
import 'command_palette.dart';
import 'controller.dart';
import 'workspace_controller.dart';

class CommandCatalog {
  CommandCatalog(this.context, this.workspace, this.shortcuts);

  final BuildContext context;
  final WorkspaceController workspace;
  final KeyboardShortcuts shortcuts;
  final commands = <PaletteCommand>[];

  EditorController get app => workspace.active;
  Sheet get sheet => app.sheet;

  String? get busy => app.ioBusy ? l10n.commandBusy : null;
  String? get editable =>
      busy ??
      (app.readOnly
          ? l10n.commandReadOnly
          : app.showingProposal
          ? l10n.commandPreview
          : null);
  String? get openSheet =>
      workspace.activeTab == null ? l10n.openASheetFromTheProjectTree : null;
  String? get writableSheet =>
      openSheet ?? editable ?? (sheet.locked ? l10n.commandLocked : null);
  String? get drawing =>
      writableSheet ??
      (sheet.document != null ||
              sheet.report != null ||
              sheet.harnessId != null ||
              (sheet.type == SheetType.cabinetLayout &&
                  (sheet.mountingView != null || sheet.graphics.isEmpty))
          ? l10n.commandDrawing
          : null);
  String? get electrical =>
      writableSheet ??
      (!electricalSheet(sheet) || sheet.document != null
          ? l10n.openAnElectricalSheetFirst
          : null);
  String? get mounting =>
      writableSheet ??
      (app.activeLayout == null ? l10n.configureAMountingViewOnACabinet : null);
  String? get report =>
      openSheet ?? (sheet.report == null ? l10n.commandReport : null);

  void add(
    String menu,
    String title,
    VoidCallback run, {
    String? item,
    String? reason,
    IconData icon = Icons.arrow_forward,
    EditorCommand? key,
    String keywords = '',
  }) {
    commands.add(
      PaletteCommand(
        menu,
        title,
        run,
        item: item,
        reason: reason,
        icon: icon,
        shortcut: key == null ? '' : shortcuts.labelFor(key),
        keywords: key == null ? keywords : '$keywords ${key.label}',
      ),
    );
  }
}
