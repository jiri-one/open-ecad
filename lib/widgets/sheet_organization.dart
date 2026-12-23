// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/workspace_controller.dart';
import '../l10n/language.dart';
import 'project_menu.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart' show editorDialog;

Future<void> _arrangementDialog(
  BuildContext context,
  EditorController doc, {
  required String title,
  required List<Widget> Function(StateSetter) fields,
  required ArrangeSheets Function(SheetOrganizer) build,
  required String Function() label,
  String? saveLabel,
}) {
  final guard = FrameEditGuard(doc);
  String? error;
  return showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: title,
                error: error,
                children: fields(refresh),
                saveLabel: saveLabel,
                save: () {
                  if (!guard.current) {
                    refresh(() => error = FrameEditGuard.staleMessage);
                    return;
                  }
                  try {
                    final command = build(SheetOrganizer(doc.project));
                    if (!command.changes(doc.project) ||
                        doc.arrangeSheets((_) => command, label)) {
                      Navigator.pop(ctx);
                    } else {
                      refresh(() => error = doc.status);
                    }
                  } on EcadException catch (e) {
                    refresh(() => error = e.message);
                  }
                },
              ),
        ),
  );
}

Future<void> editSection(
  BuildContext context,
  EditorController doc, {
  String parent = '',
  SheetSection? section,
}) async {
  final initial =
      section ??
      SheetSection(
        id: newId('section'),
        number: SheetOrganizer(doc.project).tree.nextSectionNumber(parent),
        parentId: parent,
        name: '',
      );
  var number = initial.number, name = initial.name;
  await _arrangementDialog(
    context,
    doc,
    title: section == null ? l10n.newSheetSection : l10n.sectionProperties,
    fields:
        (_) => [
          TextFormField(
            initialValue: number,
            decoration: InputDecoration(labelText: l10n.sectionNumber),
            onChanged: (v) => number = v,
          ),
          TextFormField(
            initialValue: name,
            decoration: InputDecoration(labelText: l10n.sectionName),
            onChanged: (v) => name = v,
          ),
        ],
    build:
        (o) => o.setSection(
          initial.copyWith(number: number.trim(), name: name.trim()),
        ),
    label: () => l10n.sectionChanged,
  );
}

Future<void> editSheetNumbering(
  BuildContext context,
  EditorController doc,
) async {
  var start = '1', step = '1';
  var perStructure = false, subpages = true, sections = false, renumber = false;
  var separator = doc.project.pageSeparator;
  await _arrangementDialog(
    context,
    doc,
    title: l10n.sheetNumbers,
    fields:
        (refresh) => [
          DropdownButtonFormField<String>(
            initialValue: separator,
            decoration: InputDecoration(labelText: l10n.sheetSeparator),
            items: [
              for (final s in ['.', '-', '_', ''])
                DropdownMenuItem(
                  value: s,
                  child: Text(s.isEmpty ? l10n.sheetNoSeparator : s),
                ),
            ],
            onChanged: (v) => refresh(() => separator = v!),
          ),
          CheckboxListTile(
            value: renumber,
            onChanged: (v) => refresh(() => renumber = v!),
            title: Text(l10n.renumberNow),
          ),
          if (renumber) ...[
            TextFormField(
              initialValue: start,
              decoration: InputDecoration(labelText: l10n.sheetStart),
              onChanged: (v) => start = v,
            ),
            TextFormField(
              initialValue: step,
              decoration: InputDecoration(labelText: l10n.sheetStep),
              onChanged: (v) => step = v,
            ),
            CheckboxListTile(
              value: perStructure,
              onChanged: (v) => refresh(() => perStructure = v!),
              title: Text(l10n.sheetPerStructure),
            ),
            CheckboxListTile(
              value: subpages,
              onChanged: (v) => refresh(() => subpages = v!),
              title: Text(l10n.sheetSubpageSuffix),
            ),
            CheckboxListTile(
              value: sections,
              onChanged: (v) => refresh(() => sections = v!),
              title: Text(l10n.alsoRenumberSections),
            ),
          ],
        ],
    build:
        (o) =>
            renumber
                ? o.renumber(
                  start: int.tryParse(start) ?? 0,
                  step: int.tryParse(step) ?? 0,
                  subpages: subpages,
                  perStructure: perStructure,
                  sections: sections,
                  separator: separator,
                )
                : o.setSeparator(separator),
    label:
        () => renumber ? l10n.sheetNumbersChanged : l10n.sheetSeparatorChanged,
  );
}

String sectionTitle(SectionTree tree, SheetSection section) =>
    '${tree.fullNumber(section.id)}  ${section.name}'.trim();

Future<void> removeSectionDialog(
  BuildContext context,
  EditorController doc,
  SheetSection section,
) => _arrangementDialog(
  context,
  doc,
  title: l10n.removeSection,
  saveLabel: l10n.removeSection,
  fields: (_) => [Text(l10n.promoteContents)],
  build: (o) => o.deleteSection(section.id),
  label: () => l10n.sectionRemoved,
);

Future<void> moveSectionDialog(
  BuildContext context,
  EditorController doc,
  SheetSection section,
) {
  final tree = SheetOrganizer(doc.project).tree;
  final excluded = {section.id};
  for (final item in tree.ordered) {
    if (excluded.contains(item.parentId)) excluded.add(item.id);
  }
  var parent = section.parentId;
  final siblings = tree.children[parent]!;
  final index = siblings.indexWhere((s) => s.id == section.id);
  var before = index + 1 < siblings.length ? siblings[index + 1].id : '';
  DropdownMenuItem<String> option(SheetSection item) => DropdownMenuItem(
    value: item.id,
    child: Text(sectionTitle(tree, item), overflow: TextOverflow.ellipsis),
  );
  return _arrangementDialog(
    context,
    doc,
    title: l10n.moveSection,
    fields:
        (refresh) => [
          DropdownButtonFormField<String>(
            initialValue: parent,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.sectionParent),
            items: [
              DropdownMenuItem(value: '', child: Text(l10n.rootSheets)),
              for (final s in tree.ordered)
                if (!excluded.contains(s.id)) option(s),
            ],
            onChanged:
                (id) => refresh(() {
                  if (id != parent) before = '';
                  parent = id!;
                }),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey(parent),
            initialValue: before,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.moveSheetBefore),
            items: [
              for (final s in tree.children[parent] ?? const <SheetSection>[])
                if (s.id != section.id) option(s),
              DropdownMenuItem(value: '', child: Text(l10n.endOfSections)),
            ],
            onChanged: (id) => before = id!,
          ),
        ],
    build:
        (o) => o.moveSection(
          section.id,
          parent,
          before: before.isEmpty ? null : before,
        ),
    label: () => l10n.sheetSectionMoved,
  );
}

Future<void> chooseSection(
  BuildContext context,
  EditorController doc, {
  required Sheet sheet,
}) async {
  final guard = FrameEditGuard(doc);
  final tree = SheetOrganizer(doc.project).tree;
  final choices = ['', for (final s in tree.ordered) s.id];
  final target = await showDialog<String>(
    context: context,
    builder:
        (ctx) => AlertDialog(
          title: Text(l10n.moveToSection),
          content: SizedBox(
            width: 420,
            height: 340,
            child: ListView.builder(
              itemCount: choices.length,
              itemBuilder: (context, index) {
                final id = choices[index];
                return ListTile(
                  title: Text(
                    id.isEmpty
                        ? l10n.rootSheets
                        : sectionTitle(tree, tree.byId[id]!),
                  ),
                  onTap: () => Navigator.pop(ctx, id),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.cancel),
            ),
          ],
        ),
  );
  if (target == null || !context.mounted || !guard.check(context)) return;
  doc.moveSheet(sheet.id, sectionId: target);
}

typedef _Drag = ({EcadProject project, String id, bool section});

class DocumentSheets extends StatelessWidget {
  static const indent = 14.0;
  static const handleWidth = 18.0;
  const DocumentSheets({
    super.key,
    required this.doc,
    this.workspace,
    required this.pages,
    required this.row,
    required this.filtered,
  });
  final EditorController doc;
  final WorkspaceController? workspace;
  final List<Sheet> pages;
  final Widget Function(Sheet) row;
  final bool filtered;
  bool get _canReorder => !filtered && !doc.readOnly;

  Widget _drop({
    required Widget child,
    required String parent,
    String? before,
    bool sectionsOnly = false,
  }) {
    if (!_canReorder) return child;
    return DragTarget<_Drag>(
      onWillAcceptWithDetails: (event) {
        final data = event.data;
        if (!identical(data.project, doc.project) ||
            data.id == before ||
            data.id == parent) {
          return false;
        }
        return before == null || data.section == sectionsOnly;
      },
      onAcceptWithDetails: (event) {
        final data = event.data;
        if (!identical(data.project, doc.project)) return;
        if (data.section) {
          doc.arrangeSheets(
            (o) => o.moveSection(data.id, parent, before: before),
            () => l10n.sheetSectionMoved,
          );
        } else {
          doc.moveSheet(data.id, sectionId: parent, before: before);
        }
      },
      builder:
          (context, candidates, _) => ColoredBox(
            color:
                candidates.isEmpty
                    ? Colors.transparent
                    : Theme.of(context).colorScheme.primaryContainer,
            child: child,
          ),
    );
  }

  Widget _handle(String id, String title, {bool section = false}) =>
      Draggable<_Drag>(
        data: (project: doc.project, id: id, section: section),
        feedback: Material(
          elevation: 4,
          child: Padding(padding: const EdgeInsets.all(8), child: Text(title)),
        ),
        child: Tooltip(
          message: l10n.dragSheetRow,
          child: const MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Icon(Icons.drag_indicator, size: handleWidth),
          ),
        ),
      );

  Widget _section(
    BuildContext context,
    SectionTree tree,
    SheetSection? section,
  ) {
    final id = section?.id ?? '';
    final title =
        section == null ? l10n.rootSheets : sectionTitle(tree, section);
    return _drop(
      parent: id,
      child: Row(
        children: [
          if (_canReorder && section != null) _handle(id, title, section: true),
          const Icon(Icons.folder_outlined, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.labelLarge,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ProjectMenuButton<String>(
            controller: doc,
            workspace: workspace,
            target: id,
            enabled: !doc.readOnly,
            tooltip: title,
            icon: const Icon(Icons.more_vert, size: 16),
            itemBuilder:
                (_) => [
                  PopupMenuItem(value: 'add', child: Text(l10n.addToSection)),
                  PopupMenuItem(
                    value: 'new',
                    child: Text(l10n.newSheetSection),
                  ),
                  if (section != null) ...[
                    PopupMenuItem(
                      value: 'edit',
                      child: Text(l10n.sectionProperties),
                    ),
                    PopupMenuItem(value: 'move', child: Text(l10n.moveSection)),
                    PopupMenuItem(
                      value: 'remove',
                      child: Text(l10n.removeSection),
                    ),
                  ],
                ],
            onSelected: (action) {
              switch (action) {
                case 'add':
                  doc.addSheet(sectionId: id);
                case 'new':
                  editSection(context, doc, parent: id);
                case 'edit':
                  editSection(context, doc, section: section);
                case 'move':
                  moveSectionDialog(context, doc, section!);
                case 'remove':
                  removeSectionDialog(context, doc, section!);
              }
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tree = SheetOrganizer(doc.project).tree;
    final groups = <String, List<Sheet>>{};
    final visible = <String>{};
    for (final page in pages) {
      (groups[page.sectionId] ??= []).add(page);
      var id = page.sectionId;
      while (id.isNotEmpty && visible.add(id)) {
        id = tree.byId[id]!.parentId;
      }
    }
    final rows = <({Sheet? sheet, SheetSection? section, int depth})>[];
    void add(String id, int depth) {
      if (tree.ordered.isNotEmpty) {
        rows.add((sheet: null, section: tree.byId[id], depth: depth));
      }
      for (final page in groups[id] ?? const <Sheet>[]) {
        rows.add((sheet: page, section: null, depth: depth));
      }
      for (final section in tree.children[id] ?? const <SheetSection>[]) {
        if (!filtered || visible.contains(section.id)) {
          add(section.id, depth + 1);
        }
      }
    }

    add('', 0);
    return SliverList.builder(
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final (:sheet, :section, :depth) = rows[i];
        return Padding(
          padding: EdgeInsets.only(left: depth * indent),
          child:
              sheet == null
                  ? Column(
                    children: [
                      if (section != null && _canReorder)
                        _drop(
                          parent: section.parentId,
                          before: section.id,
                          sectionsOnly: true,
                          child: const SizedBox(
                            height: 10,
                            width: double.infinity,
                          ),
                        ),
                      _section(context, tree, section),
                    ],
                  )
                  : _drop(
                    parent: sheet.sectionId,
                    before: sheet.id,
                    child: Row(
                      children: [
                        if (_canReorder && !sheet.locked)
                          _handle(sheet.id, fullPageDesignation(sheet)),
                        Expanded(child: row(sheet)),
                      ],
                    ),
                  ),
        );
      },
    );
  }
}
