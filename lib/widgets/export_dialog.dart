// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../editor/layout_diagnostics.dart';
import '../l10n/language.dart';
import '../services/document_layout.dart';
import '../services/export_fonts.dart';
import '../services/export_options.dart';
import 'sheet_organization.dart' show sectionTitle;

Future<void> showExportDialog(
  BuildContext context,
  EditorController app, {
  required bool pdf,
}) async {
  if (app.ioBusy) return;
  final source = app.project;
  if (ExportFonts.loaded == null) await ExportFonts.load();
  if (!context.mounted || !identical(source, app.project)) return;
  final navigator = Navigator.of(context, rootNavigator: true);
  if (!navigator.mounted) return;
  final sheet = app.sheet;
  var cancelled = false;
  final route = DialogRoute<ExportOptions>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    builder:
        (_) => ExportDialog(
          project: source,
          current: sheet,
          pdf: pdf,
          cancelled: () => cancelled || !identical(app.project, source),
        ),
  );
  void checkSource() {
    if (identical(app.project, source) || cancelled) return;
    cancelled = true;
    if (route.isActive) navigator.removeRoute(route);
  }

  app.addListener(checkSource);
  final ExportOptions? options;
  try {
    options = await navigator.push(route);
  } finally {
    cancelled = true;
    app.removeListener(checkSource);
  }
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
    this.cancelled,
  });
  final EcadProject project;
  final Sheet current;
  final bool pdf;
  final bool Function()? cancelled;

  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  late var _sections = _sectionGroups(widget.project);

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
  String? failure;
  ExportPreview? preview;
  int _request = 0;
  bool _building = true;

  @override
  void initState() {
    super.initState();
    if (widget.cancelled == null) {
      _building = false;
      _prepare();
      return;
    }
    // Give the first frame and input a turn before laying out the choices.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Timer(const Duration(milliseconds: 16), () {
        if (!mounted || widget.cancelled?.call() == true) return;
        setState(() => _building = false);
        _prepare();
      });
    });
  }

  @override
  void didUpdateWidget(ExportDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.project, oldWidget.project) ||
        widget.current.id != oldWidget.current.id ||
        widget.pdf != oldWidget.pdf) {
      _sections = _sectionGroups(widget.project);
      scope = widget.pdf ? _Scope.all : _Scope.current;
      selected.clear();
      range.clear();
      error = null;
      _prepare();
    }
  }

  void _change(VoidCallback update) {
    setState(() {
      update();
      _prepare();
    });
  }

  void _prepare() {
    final request = ++_request;
    failure = null;
    preview = null;
    final ids = switch (scope) {
      _Scope.all => null,
      _Scope.current => {widget.current.id},
      _Scope.selection => Set<String>.unmodifiable(selected),
    };
    if (ids != null && ids.isEmpty) return;
    final options = ExportOptions(
      sheetIds: ids,
      mode: mode,
      minimumWidthMm: width,
    );
    unawaited(_finish(request, options));
  }

  Future<void> _finish(int request, ExportOptions options) async {
    bool cancelled() =>
        !mounted || request != _request || widget.cancelled?.call() == true;
    try {
      final result = await ExportPreview.prepare(
        widget.project,
        options,
        cancelled: cancelled,
      );
      if (!cancelled()) setState(() => preview = result);
    } catch (e) {
      if (!cancelled()) {
        setState(() => failure = l10n.exportFailed(errorText(e)));
      }
    }
  }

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
          (_) => _change(() {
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
    _change(() {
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
    final ready = preview;
    final warnings = ready?.warnings ?? const <String>[];
    final pending =
        ready == null &&
        failure == null &&
        (scope != _Scope.selection || selected.isNotEmpty);
    final cancel = TextButton(
      onPressed: () => Navigator.pop(context),
      child: Text(l10n.cancel),
    );
    final confirm = FilledButton(
      onPressed: ready == null ? null : () => Navigator.pop(context, ready),
      child: Text(l10n.exportConfirm),
    );
    if (_building) {
      return Dialog(
        elevation: 0,
        child: SizedBox(
          width: 508,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Row(
              children: [
                Expanded(child: Text(l10n.checkingProject)),
                cancel,
                const SizedBox(width: 8),
                confirm,
              ],
            ),
          ),
        ),
      );
    }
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
                for (final mm in ExportOptions.minimumWidthsMm)
                  mm: l10n.exportWidthMm(localDecimal(mm.toStringAsFixed(2))),
              }, (value) => width = value),
            ],
          ),
        ),
      ),
      actions: [
        if (pending)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 8),
              Text(l10n.checkingProject),
            ],
          ),
        if (failure case final message?) Text(message),
        if (warnings.isNotEmpty)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              LayoutDiagnostics(warnings),
              Text('${l10n.layoutWarnings} (${warnings.length})'),
            ],
          ),
        cancel,
        confirm,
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
        if (next != null) _change(() => change(next));
      },
    ),
  );
}
