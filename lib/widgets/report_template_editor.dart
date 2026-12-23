// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import 'project_menu.dart';
import 'frame_dialog.dart';
import 'report_view.dart';

class ReportTemplateEditor extends StatefulWidget {
  const ReportTemplateEditor({
    super.key,
    required this.project,
    required this.sheetId,
    required this.spec,
  });

  final EcadProject project;
  final String sheetId;
  final BomTableSpec spec;

  @override
  State<ReportTemplateEditor> createState() => _ReportTemplateEditorState();
}

class _ColumnDraft {
  _ColumnDraft(ReportColumn column, int weight, this.visible)
    : field = column.field,
      header = column.header,
      width = '${column.width == 0 ? weight : column.width}',
      alignment = column.alignment;

  final ReportField field;
  String header, width;
  ReportAlignment alignment;
  bool visible;
}

class _ReportTemplateEditorState extends State<ReportTemplateEditor> {
  late final defaults = widget.spec.availableFields;
  late final originalColumns = [
    for (final field in widget.spec.defaultFields(widget.project))
      ReportColumn(field),
  ];
  late final sources = [
    for (final item in widget.project.sheetTemplates)
      if (item.sheet.report?.kind == widget.spec.kind)
        (item.name, item.sheet.report!),
    for (final page in widget.project.pages)
      if (page.id != widget.sheetId && page.report?.kind == widget.spec.kind)
        ('${fullPageDesignation(page)} · ${page.name}', page.report!),
  ];
  late List<_ColumnDraft> columns;
  late bool explicitColumns;
  ReportField? filterBy, sortBy, groupBy;
  late String filter;
  late bool descending, pagePerGroup, totals;
  String? error;

  @override
  void initState() {
    super.initState();
    _load(widget.spec.template);
  }

  void _load(ReportTemplate? template) {
    explicitColumns = template?.columns != null;
    final visible = template?.columns ?? originalColumns;
    columns = [
      for (final c in visible) _ColumnDraft(c, defaults[c.field]!, true),
      for (final field in defaults.keys)
        if (!visible.any((c) => c.field == field))
          _ColumnDraft(ReportColumn(field), defaults[field]!, false),
    ];
    filterBy = template?.filterBy;
    filter = template?.filter ?? '';
    groupBy = template?.groupBy;
    sortBy = template?.sortBy;
    descending = template?.descending ?? false;
    pagePerGroup = template?.pagePerGroup ?? false;
    totals = template?.totals ?? false;
    error = null;
  }

  BomTableSpec? _draft() {
    final selected = <ReportColumn>[];
    for (final c in columns.where((v) => v.visible)) {
      final weight = int.tryParse(c.width.trim());
      if (weight == null || weight < 1 || weight > 100) {
        setState(() => error = l10n.reportColumnWidthError);
        return null;
      }
      selected.add(
        ReportColumn(
          c.field,
          header: c.header.trim(),
          alignment: c.alignment,
          width: weight == defaults[c.field] ? 0 : weight,
        ),
      );
    }
    final original = [for (final column in originalColumns) column.toJson()];
    final unchanged = sameJson(
      original,
      selected.map((c) => c.toJson()).toList(),
    );
    final template = ReportTemplate(
      columns: explicitColumns || !unchanged ? selected : null,
      filterBy: filterBy,
      filter: filterBy == null ? '' : filter.trim(),
      sortBy: sortBy,
      descending: sortBy != null && descending,
      groupBy: groupBy,
      pagePerGroup: groupBy != null && pagePerGroup,
      totals: totals,
    );
    if (template.error(widget.spec) case final message?) {
      setState(() => error = message.render());
      return null;
    }
    if (error != null) setState(() => error = null);
    return widget.spec.copyWith(
      template: template.toJson().isEmpty ? null : template,
    );
  }

  void _apply() {
    final result = _draft();
    if (result != null) Navigator.pop(context, result);
  }

  void _preview() {
    final spec = _draft();
    if (spec == null) return;
    final draft = widget.project.copyWith(
      pages: [
        for (final page in widget.project.pages)
          page.id == widget.sheetId ? page.copyWith(report: spec) : page,
      ],
    );
    showDialog<void>(
      context: context,
      builder:
          (context) => Dialog(
            child: SizedBox(
              width: 1080,
              height: 760,
              child: Column(
                children: [
                  Expanded(
                    child: ReportPreview(
                      project: draft,
                      sheetId: widget.sheetId,
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.close),
                  ),
                ],
              ),
            ),
          ),
    );
  }

  Widget _move(int i, int direction) {
    final next = i + direction;
    return IconButton(
      tooltip: direction < 0 ? l10n.reportColumnUp : l10n.reportColumnDown,
      icon: Icon(direction < 0 ? Icons.arrow_upward : Icons.arrow_downward),
      onPressed:
          next < 0 || next >= columns.length
              ? null
              : () => setState(() => columns.insert(next, columns.removeAt(i))),
    );
  }

  Widget _column(int i, _ColumnDraft c) {
    final name = Row(
      children: [
        Checkbox(
          key: ValueKey('report-visible-${c.field.name}'),
          semanticLabel: c.field.labelText.render(),
          value: c.visible,
          onChanged: (v) => setState(() => c.visible = v!),
        ),
        Expanded(child: Text(c.field.labelText.render())),
        _move(i, -1),
        _move(i, 1),
      ],
    );
    final settings = Row(
      children: [
        Expanded(
          child: TextFormField(
            key: ValueKey('report-header-${c.field.name}'),
            initialValue: c.header,
            onChanged: (v) => c.header = v,
            decoration: InputDecoration(
              labelText: l10n.reportColumnHeader,
              hintText: c.field.labelText.render(
                widget.project.documentLanguage,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 90,
          child: TextFormField(
            key: ValueKey('report-width-${c.field.name}'),
            initialValue: c.width,
            keyboardType: TextInputType.number,
            onChanged: (v) => c.width = v,
            decoration: InputDecoration(labelText: l10n.reportColumnWidth),
          ),
        ),
        ProjectMenuButton<ReportAlignment>(
          target: c,
          tooltip: _alignmentName(c.alignment),
          initialValue: c.alignment,
          icon: Icon(_alignmentIcon(c.alignment)),
          itemBuilder:
              (_) => [
                for (final a in ReportAlignment.values)
                  PopupMenuItem(value: a, child: Text(_alignmentName(a))),
              ],
          onSelected: (a) => setState(() => c.alignment = a),
        ),
      ],
    );
    return Padding(
      key: ObjectKey(c),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: LayoutBuilder(
        builder: (_, constraints) {
          if (constraints.maxWidth < 620) {
            return Column(children: [name, if (c.visible) settings]);
          }
          return Row(
            children: [
              Expanded(flex: 4, child: name),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: c.visible ? settings : const SizedBox.shrink(),
              ),
            ],
          );
        },
      ),
    );
  }

  String _alignmentName(ReportAlignment a) => switch (a) {
    ReportAlignment.left => l10n.reportColumnLeft,
    ReportAlignment.center => l10n.reportColumnCenter,
    ReportAlignment.right => l10n.reportColumnRight,
  };
  IconData _alignmentIcon(ReportAlignment a) => switch (a) {
    ReportAlignment.left => Icons.format_align_left,
    ReportAlignment.center => Icons.format_align_center,
    ReportAlignment.right => Icons.format_align_right,
  };

  Widget _field(
    String label,
    ReportField? current,
    ValueChanged<ReportField?> change,
  ) => DropdownButtonFormField<String>(
    key: ValueKey(label),
    isExpanded: true,
    itemHeight: null,
    initialValue: current?.name ?? '',
    decoration: InputDecoration(labelText: label),
    items: [
      DropdownMenuItem(value: '', child: Text(l10n.reportFieldNone)),
      for (final f in defaults.keys)
        DropdownMenuItem(value: f.name, child: Text(f.labelText.render())),
    ],
    onChanged:
        (value) => setState(
          () => change(
            value == null || value.isEmpty
                ? null
                : ReportField.values.byName(value),
          ),
        ),
  );

  Widget _rules() => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      _field(l10n.reportFilterBy, filterBy, (f) => filterBy = f),
      if (filterBy != null) ...[
        const SizedBox(height: 12),
        TextFormField(
          initialValue: filter,
          decoration: InputDecoration(labelText: l10n.reportFilterValue),
          onChanged: (value) => filter = value,
        ),
        Text(l10n.reportFilterHelp),
      ],
      const SizedBox(height: 18),
      _field(l10n.reportSortBy, sortBy, (f) => sortBy = f),
      CheckboxListTile(
        title: Text(l10n.reportSortDescending),
        value: sortBy != null && descending,
        onChanged:
            sortBy == null ? null : (v) => setState(() => descending = v!),
      ),
      const SizedBox(height: 12),
      _field(l10n.reportGroupBy, groupBy, (f) => groupBy = f),
      CheckboxListTile(
        title: Text(l10n.reportNewGroupPage),
        value: groupBy != null && pagePerGroup,
        onChanged:
            groupBy == null ? null : (v) => setState(() => pagePerGroup = v!),
      ),
      CheckboxListTile(
        title: Text(l10n.reportAddTotals),
        subtitle: Text(l10n.reportTotalsHelp),
        value: totals,
        onChanged: (v) => setState(() => totals = v!),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => FrameDialog(
    width: 820,
    title: Msg.reportTemplate.render(),
    error: error,
    onSave: _apply,
    saveLabel: l10n.applyToDraft,
    child: DefaultTabController(
      length: 2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            children: [
              TextButton.icon(
                onPressed: _preview,
                icon: const Icon(Icons.preview_outlined),
                label: Text(l10n.captionPreview),
              ),
              if (sources.isNotEmpty)
                ProjectMenuButton<BomTableSpec>(
                  target: widget.spec,
                  itemBuilder:
                      (_) => [
                        for (final (label, spec) in sources)
                          PopupMenuItem(value: spec, child: Text(label)),
                      ],
                  onSelected:
                      (spec) => setState(
                        () => _load(
                          spec
                              .copyWith(showPrices: widget.spec.showPrices)
                              .template,
                        ),
                      ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(l10n.reportTemplateCopy),
                  ),
                ),
              TextButton(
                onPressed: () => setState(() => _load(null)),
                child: Text(l10n.reportTemplateReset),
              ),
            ],
          ),
          TabBar(
            tabs: [
              Tab(text: l10n.reportTemplateColumns),
              Tab(text: l10n.reportTemplateRules),
            ],
          ),
          Expanded(
            child: TabBarView(
              key: ObjectKey(columns),
              children: [
                ListView(
                  padding: const EdgeInsets.all(12),
                  children: [
                    Text(l10n.reportColumnWidthHelp),
                    const SizedBox(height: 12),
                    for (final (i, c) in columns.indexed) _column(i, c),
                  ],
                ),
                _rules(),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
