// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../services/keyboard_shortcuts.dart';
import '../widgets/frame_settings_draft.dart';
import '../widgets/occurrence_dialog.dart' show electricalSheet;
import '../widgets/project_menu.dart';
import '../widgets/workspace_panels.dart';
import 'command_palette.dart';
import 'controller.dart';
import 'workspace_controller.dart';

class CommandCatalog {
  CommandCatalog(this.context, this.workspace, this.shortcuts)
    : guard = ProjectMenuGuard(context, workspace.activeOrNull, workspace);

  final BuildContext context;
  final WorkspaceController workspace;
  final KeyboardShortcuts shortcuts;
  final commands = <PaletteCommand>[];
  final ProjectMenuGuard guard;

  FrameEditGuard get target => guard.document!;
  EditorController get app => target.app;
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

  String? projectPanelReason() =>
      MediaQuery.sizeOf(context).width < WorkspacePanels.minProjectWidth
          ? l10n.commandWideWindow
          : null;

  String? inspectorReason() =>
      MediaQuery.sizeOf(context).width < WorkspacePanels.minInspectorWidth
          ? l10n.commandWideWindow
          : null;

  void add(
    String menu,
    String title,
    VoidCallback run, {
    String? item,
    String? reason,
    String? Function()? availability,
    IconData icon = Icons.arrow_forward,
    EditorCommand? key,
    String keywords = '',
  }) {
    commands.add(
      PaletteCommand(
        menu,
        title,
        availability == null
            ? run
            : () {
              final message = availability();
              if (message == null) {
                run();
              } else {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text(message)));
              }
            },
        item: item,
        reason: reason ?? availability?.call(),
        icon: icon,
        shortcut: key == null ? '' : shortcuts.labelFor(key),
        keywords: key == null ? keywords : '$keywords ${key.label}',
      ),
    );
  }
}
