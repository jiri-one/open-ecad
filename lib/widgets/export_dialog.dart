// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../editor/layout_diagnostics.dart';
import '../l10n/language.dart';
import '../services/export_options.dart';
import 'sheet_organization.dart' show sectionTitle;

Future<void> showExportDialog(
  BuildContext context,
  EditorController app, {
  required bool pdf,
}) async {
  if (app.ioBusy) return;
  final source = app.project;
  final options = await showDialog<ExportOptions>(
    context: context,
    builder: (_) => ExportDialog(project: source, current: app.sheet, pdf: pdf),
  );
  if (options != null && context.mounted && identical(source, app.project)) {
    final warnings = await app.exportProject(pdf: pdf, options: options);
    if (context.mounted && warnings.isNotEmpty) {
      await showLayoutWarnings(context, [
        for (final warning in warnings) warning.render(),
      ]);
    }
  }
}

enum _Scope { all, current, selection }

class ExportDialog extends StatefulWidget {
  const ExportDialog({
    super.key,
    required this.project,
    required this.current,
    required this.pdf,
  });
  final EcadProject project;
  final Sheet current;
  final bool pdf;

  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  late final _sections = _sectionGroups(widget.project);

  List<({String title, List<String> ids})> _sectionGroups(EcadProject project) {
    if (project.sections.isEmpty) return const [];
    final tree = SectionTree(project.sections, project.pageSeparator);
    final groups = <String, List<String>>{};
    for (final sheet in project.pages) {
      var id = sheet.sectionId;
      while (id.isNotEmpty) {
        (groups[id] ??= []).add(sheet.id);
        id = tree.byId[id]!.parentId;
      }
    }
    return [
      for (final section in tree.ordered)
        if (groups[section.id] case final ids?)
          (title: sectionTitle(tree, section), ids: ids),
    ];
  }

  late var scope = widget.pdf ? _Scope.all : _Scope.current;
  var mode = PrintMode.colour;
  var width = 0.0;
  final range = TextEditingController();
  var selected = <String>{};
  String? error;

  Widget _check(String title, List<String> ids, {bool section = false}) {
    final all = selected.containsAll(ids);
    final partial = !all && ids.any(selected.contains);
    return CheckboxListTile(
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      value: partial ? null : all,
      tristate: section,
      onChanged:
          (_) => setState(() {
            range.clear();
            error = null;
            if (all) {
              selected.removeAll(ids);
            } else {
              selected.addAll(ids);
            }
          }),
    );
  }

  @override
  void dispose() {
    range.dispose();
    super.dispose();
  }

  void _selectRange(String expression) {
    setState(() {
      error = null;
      selected = {};
      if (expression.trim().isEmpty) return;
      try {
        selected = selectExportSheets(widget.project.pages, expression);
      } on FormatException catch (e) {
        error = e.message;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final sheets = widget.project.pages;
    final ids = switch (scope) {
      _Scope.all => null,
      _Scope.current => {widget.current.id},
      _Scope.selection => selected,
    };
    return AlertDialog(
      title: Text(widget.pdf ? l10n.exportPdf : l10n.exportSvg),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _choice(l10n.exportPickSheets, scope, {
                _Scope.all: l10n.exportAll,
                _Scope.current:
                    '${l10n.exportActive} · ${fullPageDesignation(widget.current)}',
                _Scope.selection: l10n.exportChoose,
              }, (value) => scope = value),
              if (scope == _Scope.selection) ...[
                TextField(
                  controller: range,
                  onChanged: _selectRange,
                  decoration: InputDecoration(
                    labelText: l10n.exportRange,
                    helperText: l10n.exportRangeHelp,
                    helperMaxLines: 3,
                    errorText: error,
                    errorMaxLines: 3,
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 148,
                  child: ListView.builder(
                    primary: false,
                    itemCount: _sections.length + sheets.length,
                    itemBuilder: (_, i) {
                      if (i < _sections.length) {
                        final group = _sections[i];
                        return _check(
                          l10n.exportSection(group.title),
                          group.ids,
                          section: true,
                        );
                      }
                      final sheet = sheets[i - _sections.length];
                      return _check(
                        '${fullPageDesignation(sheet)} · ${sheet.name}',
                        [sheet.id],
                      );
                    },
                  ),
                ),
                Text(l10n.exportCount(selected.length)),
                const SizedBox(height: 16),
              ],
              _choice(l10n.exportPrintMode, mode, {
                PrintMode.colour: l10n.exportColour,
                PrintMode.grayscale: l10n.exportGrayscale,
                PrintMode.monochrome: l10n.exportMono,
              }, (value) => mode = value),
              _choice(l10n.exportMinWidth, width, {
                0.0: l10n.exportOriginalWidth,
                for (final mm in [.18, .25, .35, .50])
                  mm: l10n.exportWidthMm(localDecimal(mm.toStringAsFixed(2))),
              }, (value) => width = value),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed:
              ids != null && ids.isEmpty
                  ? null
                  : () => Navigator.pop(
                    context,
                    ExportOptions(
                      sheetIds: ids,
                      mode: mode,
                      minimumWidthMm: width,
                    ),
                  ),
          child: Text(l10n.exportConfirm),
        ),
      ],
    );
  }

  Widget _choice<T>(
    String label,
    T value,
    Map<T, String> labels,
    ValueChanged<T> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final entry in labels.entries)
          DropdownMenuItem(
            value: entry.key,
            child: Text(entry.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (next) {
        if (next != null) setState(() => change(next));
      },
    ),
  );
}
