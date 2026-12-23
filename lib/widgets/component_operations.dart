// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart' show decimal, editorDialog;

Future<void> confirmComponentRemoval(
  BuildContext context,
  EditorController app,
  Component component,
) {
  final guard = FrameEditGuard(app);
  final resolver = app.resolver;
  final plan = ComponentRemoval(resolver.project, component.id);
  final name = resolver.fullDesignation(component);
  final rows = plan.impact.toList();
  String? error;
  return showDialog<void>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, change) => editorDialog(
                context,
                title: l10n.deleteWholeComponent,
                saveLabel: l10n.deleteWholeComponent,
                error: plan.blocker?.message ?? error,
                save:
                    plan.blocker != null
                        ? null
                        : () {
                          if (!guard.current) {
                            change(() => error = FrameEditGuard.staleMessage);
                          } else if (app.executeEdit([
                            plan.command,
                          ], () => l10n.componentRemoved)) {
                            Navigator.pop(context);
                          } else {
                            change(() => error = app.status);
                          }
                        },
                children: [
                  Text(l10n.removeComponentQuestion(name)),
                  if (component.designationProtected)
                    Text(l10n.protectedDesignationNotice(name)),
                  Text(
                    l10n.removedFunctionCount(
                      component.electrical?.functions.length ?? 0,
                    ),
                  ),
                  if (resolver.articles[component.articleId]
                      case final article?)
                    Text(l10n.removedArticleAssignment(article.name)),
                  for (final row in rows)
                    Text(
                      l10n.removeSheetImpact(
                        fullPageDesignation(row.sheet),
                        row.images,
                        row.wires,
                      ),
                    ),
                  for (final layout in plan.layouts)
                    Text(l10n.removeLayoutImpact(layout.name)),
                ],
              ),
        ),
  );
}

Future<void> showFunctionTransfer(
  BuildContext context,
  EditorController app,
  Component source, {
  String? functionId,
}) {
  final guard = FrameEditGuard(app);
  final resolver = app.resolver;
  final model = source.electrical!;
  final options = [
    for (final c in guard.project.components)
      if (c.id != source.id &&
          c.kind == ComponentKind.physical &&
          c.usage == ComponentUsage.installed &&
          c.terminal == null &&
          c.electrical != null)
        c,
  ];
  ComponentFunction? function = model.functionById(functionId ?? '');
  Component? target;
  final terminals = <String, String>{};
  String? error;
  return showDialog<void>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, change) => editorDialog(
                context,
                title: l10n.transferFunction,
                saveLabel: l10n.transferFunction,
                error: error,
                save:
                    target == null ||
                            function == null ||
                            terminals.length != function!.terminalIds.length
                        ? null
                        : () {
                          if (!guard.current) {
                            change(() => error = FrameEditGuard.staleMessage);
                            return;
                          }
                          final command = TransferFunction(
                            guard.project.id,
                            guard.project.revision,
                            source.id,
                            functionId: function!.id,
                            targetId: target!.id,
                            terminals: terminals,
                          );
                          if (app.executeEdit([
                            command,
                          ], () => l10n.functionTransferred)) {
                            Navigator.pop(context);
                          } else {
                            change(() => error = app.status);
                          }
                        },
                children: [
                  Text(resolver.fullDesignation(source)),
                  if (source.designationProtected)
                    Text(
                      l10n.protectedDesignationNotice(
                        resolver.fullDesignation(source),
                      ),
                    ),
                  Text(l10n.transferFunctionHint),
                  DropdownButtonFormField<ComponentFunction>(
                    isExpanded: true,
                    initialValue: function,
                    decoration: InputDecoration(
                      labelText: l10n.electricalFunction,
                    ),
                    items: [
                      for (final f in model.functions)
                        DropdownMenuItem(
                          value: f,
                          child: Text(
                            '${f.name} · ${f.id}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged:
                        (value) => change(() {
                          function = value;
                          terminals.clear();
                          error = null;
                        }),
                  ),
                  DropdownButtonFormField<Component>(
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.transferTarget),
                    items: [
                      for (final c in options)
                        DropdownMenuItem(
                          value: c,
                          child: Text(
                            '${resolver.fullDesignation(c)} · ${c.id}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged:
                        (value) => change(() {
                          target = value;
                          terminals.clear();
                          error = null;
                        }),
                  ),
                  if (target?.designationProtected == true)
                    Text(
                      l10n.protectedDesignationNotice(
                        resolver.fullDesignation(target!),
                      ),
                    ),
                  if (target != null)
                    for (final id in function?.terminalIds ?? <String>[])
                      DropdownButtonFormField<String>(
                        key: ValueKey((function?.id, target?.id, id)),
                        isExpanded: true,
                        initialValue: terminals[id],
                        decoration: InputDecoration(
                          labelText: l10n.transferTerminal(
                            model.terminalById(id)!.designation,
                          ),
                        ),
                        items: [
                          for (final t in target!.electrical!.terminals)
                            DropdownMenuItem(
                              value: t.id,
                              child: Text(
                                '${t.designation} · ${t.id}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged:
                            (value) => change(() {
                              terminals[id] = value!;
                              error = null;
                            }),
                      ),
                ],
              ),
        ),
  );
}

Future<T?> chooseInventoryItem<T extends Object>(
  BuildContext context,
  String title,
  List<T> items,
  Widget Function(T) label,
) => showDialog<T>(
  context: context,
  builder:
      (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 480,
          height: 320,
          child: ListView.builder(
            itemCount: items.length,
            itemBuilder:
                (context, index) => ListTile(
                  title: label(items[index]),
                  onTap: () => Navigator.pop(context, items[index]),
                ),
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

String occurrenceAddress(ProjectResolver resolver, DeviceOccurrence item) => [
  fullPageDesignation(item.sheet),
  item.sheet.name,
  if (resolver.occurrenceZone(item) case final address?) address.label,
].join(' · ');

Future<void> navigateToComponent(
  BuildContext context,
  EditorController app,
  String id,
) async {
  final guard = FrameEditGuard(app);
  final resolver = app.resolver;
  final model = resolver.components[id]?.electrical;
  final targets = PrintedDocument(app.project).sheet(app.sheet).navigation(id);
  if (targets.isEmpty) return;
  final selected =
      targets.singleOrNull ??
      await chooseInventoryItem(
        context,
        l10n.chooseSchematicOccurrence,
        targets,
        (item) {
          final d = item.device;
          return Text(
            [
              model?.functionById(d.functionId)?.name ?? d.functionId,
              occurrenceAddress(resolver, item),
              if (!resolver.project.analyses(item.sheet)) l10n.onlyDrafts,
              d.mode == OccurrenceMode.wiring
                  ? l10n.wiringOccurrence
                  : l10n.referenceOccurrenceNoWires,
              '(${decimal(d.position.x)}, ${decimal(d.position.y)})',
            ].join(' · '),
            key: ValueKey('target-${d.id}'),
          );
        },
      );
  if (selected != null && context.mounted && guard.check(context)) {
    app.navigateToDevice(selected.sheet.id, selected.device.id);
  }
}

Future<void> navigateToMounting(
  BuildContext context,
  EditorController app,
  ComponentRow row,
) async {
  final guard = FrameEditGuard(app);
  final views = row.mountingSheetIds;
  final id =
      views.length == 1
          ? views.single
          : await chooseInventoryItem(context, l10n.chooseMountingView, views, (
            id,
          ) {
            final sheet = guard.project.sheetById(id)!;
            return Text('${fullPageDesignation(sheet)} · ${sheet.name}');
          });
  if (id == null || !context.mounted || !guard.check(context)) return;
  if (ModalRoute.of(context) is DialogRoute) Navigator.pop(context);
  app.setSheet(id);
  app.select({row.placementId!});
}
