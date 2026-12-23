// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/workspace_controller.dart';
import 'sheet_settings.dart';
import 'menu_command.dart';
import 'property_mapping.dart';
import 'sheet_profile.dart';
import 'sheet_document_files.dart';
import 'templates.dart';
import 'sheet_organization.dart';
import 'frame_settings.dart';
import 'frame_settings_draft.dart';
import 'cable_cores.dart';

class SheetContextMenu extends StatelessWidget {
  const SheetContextMenu({
    super.key,
    required this.controller,
    required this.sheet,
    required this.onRenameSheet,
    this.workspace,
    this.child,
    this.tooltip,
  });

  final EditorController controller;
  final Sheet sheet;
  final WorkspaceController? workspace;
  final VoidCallback onRenameSheet;
  final Widget? child;
  final String? tooltip;

  SheetActions get _actions =>
      SheetActions(controller, sheet, workspace, onRenameSheet);

  @override
  Widget build(BuildContext context) {
    if (child == null) {
      FrameEditGuard? menuGuard;
      return PopupMenuButton<String>(
        onOpened:
            () => menuGuard = FrameEditGuard(controller, sheetId: sheet.id),
        tooltip: tooltip ?? l10n.sheetOptions(fullPageDesignation(sheet)),
        onSelected: (action) {
          if (menuGuard?.current ?? false) _actions.select(context, action);
        },
        itemBuilder: (_) => menuItems(_actions.commands()),
        icon: const Icon(Icons.more_vert, size: 16),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapUp: (details) async {
        final guard = FrameEditGuard(controller, sheetId: sheet.id);
        final overlay =
            Overlay.of(context).context.findRenderObject() as RenderBox;
        final action = await showMenu<String>(
          context: context,
          position: RelativeRect.fromSize(
            overlay.globalToLocal(details.globalPosition) & Size.zero,
            overlay.size,
          ),
          items: menuItems(_actions.commands()),
        );
        if (action != null && context.mounted && guard.current) {
          _actions.select(context, action);
        }
      },
      child: child,
    );
  }
}

class SheetActions {
  const SheetActions(
    this.controller,
    this.sheet,
    this.workspace,
    this.onRenameSheet,
  );
  final EditorController controller;
  final Sheet sheet;
  final WorkspaceController? workspace;
  final VoidCallback onRenameSheet;

  List<MenuCommand<String>> commands({bool includeUnavailable = false}) {
    final tab = SheetTab(controller.documentSessionId, sheet.id);
    final tabOpen = workspace?.tabs.contains(tab) == true;
    final locked = sheet.locked ? l10n.commandLocked : null;
    final only =
        controller.project.pages.length == 1 ? l10n.commandTwoSheets : null;
    final otherProject =
        workspace?.documents.any((d) => d != controller && !d.readOnly) == true;
    final restricted = sheet.harnessId != null;
    final unsupported = l10n.commandSheetType;
    final noDocument =
        sheet.document == null ? l10n.commandMissingDocument : null;
    final noSection =
        controller.project.sections.isEmpty ? l10n.commandNoSection : null;
    return [
      MenuCommand('open', l10n.openSheet),
      if (workspace != null) MenuCommand('newTab', l10n.openInNewTab),
      if (workspace != null)
        MenuCommand(
          'closeTab',
          l10n.closeTabLabel,
          visible: tabOpen,
          reason: tabOpen ? null : l10n.openASheetFromTheProjectTree,
        ),
      if (includeUnavailable || !controller.readOnly) ...[
        MenuCommand('rename', l10n.renameSheet, reason: locked, divider: true),
        MenuCommand('duplicate', l10n.duplicateSheet),
        MenuCommand(
          'copyToProject',
          l10n.copySheetToProject,
          visible: workspace != null && workspace!.documents.length > 1,
          reason:
              sheet.type == SheetType.cabinetLayout || restricted
                  ? unsupported
                  : otherProject
                  ? null
                  : l10n.commandSecondProject,
        ),
        MenuCommand('profile', l10n.editSheetProfile, reason: locked),
        MenuCommand(
          'replaceDocument',
          l10n.replaceSheetDocument,
          visible: noDocument == null,
          reason: locked ?? noDocument,
        ),
        MenuCommand(
          'saveDocument',
          l10n.saveSheetDocument,
          visible: noDocument == null,
          reason: noDocument,
        ),
        MenuCommand(
          'template',
          l10n.saveSheetTemplate,
          visible: !restricted,
          reason: restricted ? unsupported : null,
        ),
        MenuCommand(
          'subpage',
          l10n.addSubsheet,
          reason: sheet.report != null || restricted ? unsupported : null,
        ),
        MenuCommand('move', l10n.moveSheet, reason: locked ?? only),
        MenuCommand(
          'section',
          l10n.moveToSection,
          visible: noSection == null,
          reason: locked ?? noSection,
        ),
        MenuCommand(
          'lock',
          l10n.sheetLocked,
          visible: !sheet.locked,
          reason: locked,
        ),
        MenuCommand(
          'unlock',
          l10n.unlockSheet,
          visible: sheet.locked,
          reason: sheet.locked ? null : l10n.commandUnlocked,
        ),
        MenuCommand('settings', l10n.numberPaperAndProperties, reason: locked),
        MenuCommand('frame', l10n.sheetFrameAndFieldsLabel, reason: locked),
        MenuCommand('delete', l10n.deleteSheet, reason: locked ?? only),
        for (final type in SheetType.values.where(
          (t) => t != SheetType.nailboard,
        ))
          MenuCommand(
            type.name,
            type.label,
            visible: !restricted,
            checked: sheet.type == type,
            divider: type == SheetType.values.first,
            reason:
                locked ??
                (restricted || sheet.document != null ? unsupported : null),
          ),
      ],
    ];
  }

  void select(BuildContext context, String action) {
    if (!context.mounted ||
        controller.project.sheetById(sheet.id) == null ||
        (workspace != null &&
            workspace!.document(controller.documentSessionId) != controller)) {
      return;
    }
    if (action == 'profile') {
      editSheetProfile(context, controller, sheet);
      return;
    }
    if (action == 'replaceDocument') {
      pickSheetDocument(controller, workspace, replaceId: sheet.id);
      return;
    }
    if (action == 'saveDocument') {
      saveSheetDocument(controller, sheet.document!);
      return;
    }
    if (action == 'template') {
      saveTemplateDialog(context, controller, sheet: sheet);
      return;
    }
    if (action == 'section') {
      chooseSection(context, controller, sheet: sheet);
      return;
    }
    if (action == 'move') {
      moveSheetDialog(context, controller, sheet);
      return;
    }
    if (action == 'lock' || action == 'unlock') {
      controller.toggleSheetLock(sheet.id);
      return;
    }
    if (action == 'copyToProject') {
      _chooseProject(context, workspace!);
      return;
    }
    if (action == 'duplicate') {
      if (controller.duplicateSheet(sheetId: sheet.id)) {
        workspace?.openSheet(controller, controller.activeSheetId);
      }
      return;
    }
    if (action == 'closeTab') {
      workspace?.closeTab(SheetTab(controller.documentSessionId, sheet.id));
      return;
    }
    if (workspace == null) {
      controller.setSheet(sheet.id);
    } else {
      workspace!.openSheet(controller, sheet.id, newTab: action == 'newTab');
    }
    switch (action) {
      case 'open':
      case 'newTab':
        return;
      case 'subpage':
        controller.addSheet(type: sheet.type, subpage: true);
      case 'rename':
        onRenameSheet();
      case 'settings':
        editSheetSettings(context, controller);
      case 'frame':
        editFrameSettings(context, controller, sheetId: sheet.id);
      case 'delete':
        confirmDeleteSheet(context, controller);
      default:
        controller.setSheetType(SheetType.values.byName(action));
    }
  }

  Future<void> _chooseProject(
    BuildContext context,
    WorkspaceController owner,
  ) async {
    final source = FrameEditGuard(controller, sheetId: sheet.id);
    final navigation = owner.navigationGeneration;
    final targets = [
      for (final doc in owner.documents)
        if (doc != controller && !doc.readOnly)
          FrameEditGuard(doc, sheetId: doc.activeSheetId),
    ];
    final choice = await showDialog<FrameEditGuard>(
      context: context,
      builder:
          (context) => SimpleDialog(
            title: Text(l10n.copySheetToProject),
            children: [
              for (final t in targets)
                ListTile(
                  enabled: t.app.canReceiveSheet,
                  title: Text(t.project.name),
                  subtitle: Text(
                    [
                      if (t.app.fileName case final name?) name,
                      l10n.insertAfterSheet(
                        fullPageDesignation(t.project.sheetById(t.sheetId!)!),
                      ),
                    ].join(' · '),
                  ),
                  onTap: () => Navigator.pop(context, t),
                ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.cancel),
              ),
            ],
          ),
    );
    if (!context.mounted || choice == null) return;
    final target = choice.app;
    var mapping = const <String, String>{};
    late final captured = SheetTemplates.capture(
      source.project,
      sheet,
      sheet.name,
    );
    if (!source.project.propertyBook.isEmpty) {
      final transfer = PropertyTransfer(
        captured.content.propertyBook,
        choice.project.propertyBook,
      );
      if (transfer.conflicts.isNotEmpty) {
        final selected = await mapProperties(context, transfer);
        if (!context.mounted || selected == null) return;
        mapping = selected;
      }
    }
    var cableTargets = const <String, String>{};
    if (sheet.mountingView == null &&
        choice.project.components.any((c) => c.cable != null) &&
        source.project.components.any((c) => c.cable != null)) {
      final selected = await chooseCableTargets(
        context,
        captured.content,
        choice.project,
      );
      if (!context.mounted || selected == null) return;
      cableTargets = selected;
    }
    if (owner.navigationGeneration != navigation ||
        !source.current ||
        !choice.current ||
        !target.canReceiveSheet ||
        owner.document(source.sessionId) != controller ||
        owner.document(choice.sessionId) != target ||
        target.activeSheetId != choice.sheetId) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(FrameEditGuard.staleMessage)));
      return;
    }
    if (target.copySheetFrom(
      source.project,
      sheet.id,
      cableTargets: cableTargets,
      propertyMapping: mapping,
    )) {
      owner.openSheet(target, target.activeSheetId);
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(target.status)));
    }
  }
}

Future<void> moveSheetDialog(
  BuildContext context,
  EditorController doc,
  Sheet sheet,
) async {
  final guard = FrameEditGuard(doc, sheetId: sheet.id);
  final pages = doc.project.pages.where((item) => item.id != sheet.id).toList();
  final before = await showDialog<String>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text(
            '${l10n.moveSheetBefore} · ${fullPageDesignation(sheet)}',
          ),
          content: SizedBox(
            width: 420,
            height: 340,
            child: ListView.builder(
              itemCount: pages.length + 1,
              itemBuilder: (context, index) {
                final page = pages.elementAtOrNull(index);
                return ListTile(
                  title: Text(
                    page == null
                        ? l10n.endOfSheets
                        : '${fullPageDesignation(page)} · ${page.name}',
                  ),
                  onTap: () => Navigator.pop(context, page?.id ?? ''),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
          ],
        ),
  );
  if (before != null && context.mounted && guard.check(context)) {
    doc.moveSheet(sheet.id, before: before.isEmpty ? null : before);
  }
}
