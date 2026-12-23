// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/workspace_controller.dart';
import 'sheet_settings.dart';
import 'property_mapping.dart';
import 'sheet_profile.dart';
import 'sheet_document_files.dart';
import 'templates.dart';
import 'sheet_organization.dart';
import 'frame_settings.dart';
import 'frame_settings_draft.dart';
import 'cable_cores.dart';

class ProjectMenuButton extends StatefulWidget {
  const ProjectMenuButton({
    super.key,
    required this.controller,
    required this.tooltip,
    required this.itemBuilder,
    required this.onSelected,
    this.sheetId,
    this.child,
  });

  final EditorController controller;
  final String? sheetId;
  final String tooltip;
  final PopupMenuItemBuilder<String> itemBuilder;
  final ValueChanged<String> onSelected;
  final Widget? child;

  @override
  State<ProjectMenuButton> createState() => _ProjectMenuButtonState();
}

class _ProjectMenuButtonState extends State<ProjectMenuButton> {
  // Opening the menu can rebuild its button before onSelected runs.
  FrameEditGuard? _guard;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
    tooltip: widget.tooltip,
    onOpened:
        () =>
            _guard = FrameEditGuard(widget.controller, sheetId: widget.sheetId),
    onCanceled: () => _guard = null,
    onSelected: (action) {
      final guard = _guard;
      _guard = null;
      if (guard != null &&
          guard.app == widget.controller &&
          guard.sheetId == widget.sheetId &&
          guard.current) {
        widget.onSelected(action);
      }
    },
    itemBuilder: widget.itemBuilder,
    icon: widget.child == null ? const Icon(Icons.more_vert, size: 16) : null,
    child: widget.child,
  );
}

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

  List<PopupMenuEntry<String>> _items() {
    final navigation = <PopupMenuEntry<String>>[
      PopupMenuItem(value: 'open', child: Text(l10n.openSheet)),
      if (workspace != null)
        PopupMenuItem(value: 'newTab', child: Text(l10n.openInNewTab)),
      if (workspace?.tabs.contains(
            SheetTab(controller.documentSessionId, sheet.id),
          ) ==
          true)
        PopupMenuItem(value: 'closeTab', child: Text(l10n.closeTabLabel)),
    ];
    if (controller.readOnly) return navigation;
    return [
      ...navigation,
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'rename',
        enabled: !sheet.locked,
        child: Text(l10n.renameSheet),
      ),
      PopupMenuItem(value: 'duplicate', child: Text(l10n.duplicateSheet)),
      if (workspace != null && workspace!.documents.length > 1)
        PopupMenuItem(
          value: 'copyToProject',
          enabled:
              sheet.type != SheetType.cabinetLayout &&
              sheet.harnessId == null &&
              workspace!.documents.any((d) => d != controller && !d.readOnly),
          child: Text(l10n.copySheetToProject),
        ),
      PopupMenuItem(
        value: 'profile',
        enabled: !sheet.locked,
        child: Text(l10n.editSheetProfile),
      ),
      if (sheet.document != null) ...[
        PopupMenuItem(
          value: 'replaceDocument',
          enabled: !sheet.locked,
          child: Text(l10n.replaceSheetDocument),
        ),
        PopupMenuItem(
          value: 'saveDocument',
          child: Text(l10n.saveSheetDocument),
        ),
      ],
      if (sheet.harnessId == null)
        PopupMenuItem(value: 'template', child: Text(l10n.saveSheetTemplate)),
      PopupMenuItem(
        value: 'subpage',
        enabled: sheet.report == null && sheet.harnessId == null,
        child: Text(l10n.addSubsheet),
      ),
      PopupMenuItem(
        value: 'move',
        enabled: !sheet.locked && controller.project.pages.length > 1,
        child: Text(l10n.moveSheet),
      ),
      if (controller.project.sections.isNotEmpty)
        PopupMenuItem(
          value: 'section',
          enabled: !sheet.locked,
          child: Text(l10n.moveToSection),
        ),
      PopupMenuItem(
        value: 'lock',
        child: Text(sheet.locked ? l10n.unlockSheet : l10n.sheetLocked),
      ),
      PopupMenuItem(
        value: 'settings',
        enabled: !sheet.locked,
        child: Text(l10n.numberPaperAndProperties),
      ),
      PopupMenuItem(
        value: 'frame',
        enabled: !sheet.locked,
        child: Text(l10n.sheetFrameAndFieldsLabel),
      ),
      PopupMenuItem(
        value: 'delete',
        enabled: !sheet.locked && controller.project.pages.length > 1,
        child: Text(l10n.deleteSheet),
      ),
      const PopupMenuDivider(),
      if (sheet.harnessId == null)
        for (final type in SheetType.values.where(
          (t) => t != SheetType.nailboard,
        ))
          CheckedPopupMenuItem(
            value: type.name,
            checked: sheet.type == type,
            enabled: !sheet.locked && sheet.document == null,
            child: Text(type.label),
          ),
    ];
  }

  void _select(BuildContext context, String action) {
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
    if (action == 'lock') {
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

  @override
  Widget build(BuildContext context) {
    if (child == null) {
      return ProjectMenuButton(
        controller: controller,
        sheetId: sheet.id,
        tooltip: tooltip ?? l10n.sheetOptions(fullPageDesignation(sheet)),
        onSelected: (action) => _select(context, action),
        itemBuilder: (_) => _items(),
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
          items: _items(),
        );
        if (action != null && context.mounted && guard.current) {
          _select(context, action);
        }
      },
      child: child,
    );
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
  if (before != null && guard.current) {
    doc.moveSheet(sheet.id, before: before.isEmpty ? null : before);
  }
}
