// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/workspace_controller.dart';
import '../l10n/language.dart';
import '../services/project_persistence.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart' show editorDialog;
import 'property_mapping.dart';

Future<void> saveTemplateDialog(
  BuildContext context,
  EditorController doc, {
  Sheet? sheet,
}) {
  final guard = FrameEditGuard(doc, sheetId: sheet?.id);
  var name = sheet?.name ?? doc.project.name;
  String? error;
  var busy = false;
  return showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title:
                    sheet == null
                        ? l10n.saveProjectTemplate
                        : l10n.saveSheetTemplate,
                children: [
                  TextFormField(
                    autofocus: true,
                    initialValue: name,
                    decoration: InputDecoration(labelText: l10n.templateName),
                    onChanged: (v) => name = v,
                  ),
                  if (sheet == null)
                    Text(
                      l10n.templateSaveHelp(ProjectTemplates.exampleParameter),
                    ),
                  if (busy) const LinearProgressIndicator(),
                ],
                error: error,
                save: () async {
                  if (busy) return;
                  if (!guard.current) {
                    refresh(() => error = FrameEditGuard.staleMessage);
                    return;
                  }
                  refresh(() => busy = true);
                  try {
                    if (sheet != null) {
                      if (!doc.saveSheetTemplate(sheet.id, name)) {
                        error = doc.status;
                        return;
                      }
                    } else {
                      await doc.persistence.saveTemplate(guard.project, name);
                      if (guard.current) {
                        doc.reportLocalized(() => l10n.projectTemplateSaved);
                      }
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                  } on Exception catch (e) {
                    error = errorText(e);
                  } finally {
                    if (ctx.mounted) refresh(() => busy = false);
                  }
                },
              ),
        ),
  );
}

Future<void> sheetTemplatesDialog(
  BuildContext context,
  EditorController doc,
  WorkspaceController? workspace,
) {
  final guard = FrameEditGuard(doc);
  final builtins = SheetTemplates.builtins(doc.project.documentLanguage);
  final saved = doc.project.sheetTemplates;
  String? error;
  return showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder: (ctx, refresh) {
            Future<void> apply(
              SheetTemplate template, {
              bool delete = false,
            }) async {
              if (!guard.current) {
                refresh(() => error = FrameEditGuard.staleMessage);
                return;
              }
              var mapping = const <String, String>{};
              if (!delete) {
                final transfer = PropertyTransfer(
                  template.content.propertyBook,
                  guard.project.propertyBook,
                  sameDocument: true,
                );
                if (transfer.requiresMapping) {
                  final choice = await mapProperties(ctx, transfer);
                  if (!ctx.mounted || choice == null) return;
                  if (!guard.current) {
                    refresh(() => error = FrameEditGuard.staleMessage);
                    return;
                  }
                  mapping = choice;
                }
              }
              final ok =
                  delete
                      ? doc.deleteSheetTemplate(template.id)
                      : doc.insertSheetTemplate(
                        template,
                        propertyMapping: mapping,
                      );
              if (!ok) {
                refresh(() => error = doc.status);
                return;
              }
              if (!delete) workspace?.openSheet(doc, doc.activeSheetId);
              Navigator.pop(ctx);
            }

            return AlertDialog(
              title: Text(l10n.sheetTemplates),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: saved.length + builtins.length,
                        itemBuilder: (_, i) {
                          final own = i < saved.length;
                          final template =
                              own ? saved[i] : builtins[i - saved.length];
                          return ListTile(
                            title: Text(template.name),
                            subtitle: Text(template.sheet.type.label),
                            leading: const Icon(Icons.note_add_outlined),
                            onTap: () => apply(template),
                            trailing:
                                own
                                    ? IconButton(
                                      tooltip: l10n.deleteSavedTemplate,
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed:
                                          () => apply(template, delete: true),
                                    )
                                    : null,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.close),
                ),
              ],
            );
          },
        ),
  );
}

Future<void> projectTemplatesDialog(
  BuildContext context,
  WorkspaceController workspace,
) async {
  final store = workspace.persistence;
  final builtins = ProjectTemplates.builtins(
    workspace.activeOrNull?.project.documentLanguage ?? Languages.current,
  );
  var saved = <SavedProjectSummary>[];
  final unreadable = <String>[];
  String? error;
  try {
    saved = await store.listTemplates(onUnreadable: unreadable.add);
  } on Exception catch (e) {
    error = errorText(e);
  }
  if (!context.mounted) return;
  var busy = false;
  await showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder: (ctx, refresh) {
            Future<void> act(
              SavedProjectSummary summary, {
              bool delete = false,
            }) async {
              if (busy) return;
              try {
                if (delete) {
                  final confirmed = await showDialog<bool>(
                    context: ctx,
                    builder:
                        (confirm) => AlertDialog(
                          title: Text(l10n.confirmDeleteTemplate),
                          content: Text(summary.name),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(confirm),
                              child: Text(l10n.cancel),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(confirm, true),
                              child: Text(l10n.deleteSavedTemplate),
                            ),
                          ],
                        ),
                  );
                  if (confirmed != true) return;
                  if (!ctx.mounted) return;
                  refresh(() => busy = true);
                  await store.deleteTemplate(summary);
                  saved.remove(summary);
                  if (ctx.mounted) {
                    workspace.reportLocalized(
                      () => l10n.projectTemplateDeleted,
                    );
                  }
                } else {
                  refresh(() => busy = true);
                  final template = await store.loadTemplate(summary);
                  if (!ctx.mounted) return;
                  refresh(() => busy = false);
                  await _startProject(ctx, workspace, template);
                }
              } on Exception catch (e) {
                error = errorText(e);
              } finally {
                if (ctx.mounted) refresh(() => busy = false);
              }
            }

            final own = saved.map((s) => s.name.toLowerCase()).toSet();
            final available = builtins.where(
              (t) => !own.contains(t.name.toLowerCase()),
            );
            return AlertDialog(
              title: Text(l10n.projectTemplates),
              content: SizedBox(
                width: 480,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    if (busy) const LinearProgressIndicator(),
                    if (available.isNotEmpty) Text(l10n.templateBuiltins),
                    for (final template in available)
                      ListTile(
                        enabled: !busy,
                        leading: const Icon(Icons.folder_copy_outlined),
                        title: Text(template.name),
                        onTap: () => _startProject(ctx, workspace, template),
                      ),
                    if (saved.isNotEmpty || unreadable.isNotEmpty)
                      Text(l10n.savedTemplates),
                    for (final summary in saved)
                      ListTile(
                        enabled: !busy,
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(summary.name),
                        onTap: () => act(summary),
                        trailing: IconButton(
                          tooltip: l10n.deleteSavedTemplate,
                          icon: const Icon(Icons.delete_outline),
                          onPressed:
                              busy ? null : () => act(summary, delete: true),
                        ),
                      ),
                    for (final id in unreadable)
                      ListTile(
                        leading: const Icon(Icons.warning_amber),
                        title: Text(l10n.unreadableTemplate),
                        subtitle: SelectableText(id),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.close),
                ),
              ],
            );
          },
        ),
  );
}

Future<void> _startProject(
  BuildContext context,
  WorkspaceController workspace,
  EcadProject template,
) async {
  var name = template.name;
  final parameters = ProjectTemplates.parameters(template);
  final values = <String, String>{};
  String? error;
  final created = await showDialog<bool>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: template.name,
                error: error,
                children: [
                  TextFormField(
                    autofocus: true,
                    initialValue: name,
                    decoration: InputDecoration(labelText: l10n.projectName),
                    onChanged: (v) => name = v,
                  ),
                  for (final key in parameters)
                    TextFormField(
                      decoration: InputDecoration(
                        labelText:
                            ProjectTemplates.ratings[key]?.render() ?? key,
                      ),
                      onChanged: (v) => values[key] = v,
                    ),
                ],
                saveLabel: l10n.createFromTemplate,
                save: () {
                  try {
                    workspace.createFromTemplate(template, name, values);
                    Navigator.pop(ctx, true);
                  } on EcadException catch (e) {
                    refresh(() => error = e.message);
                  }
                },
              ),
        ),
  );
  if (created == true && context.mounted) Navigator.pop(context);
}
