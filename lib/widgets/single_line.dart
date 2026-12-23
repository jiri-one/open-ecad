// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/theme.dart';
import '../editor/schematic_canvas.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';

Future<void> showLineViews(BuildContext context, EditorController app) {
  final guard = FrameEditGuard(app, sheetId: app.activeSheetId);
  return showDialog<void>(
    context: context,
    builder: (_) => _LineViewsDialog(guard),
  );
}

class _LineViewsDialog extends StatefulWidget {
  const _LineViewsDialog(this.guard);
  final FrameEditGuard guard;
  @override
  State<_LineViewsDialog> createState() => _LineViewsDialogState();
}

class _LineViewsDialogState extends State<_LineViewsDialog> {
  late final project = widget.guard.project;
  late final active = project.sheetById(widget.guard.sheetId!)!;
  late final linked = active.lineSourceId != null;
  LineComparison? comparison;
  SingleLineIndex? index;
  final viewport = SchematicViewportController();
  SingleLinePreview? preview;
  bool preparing = false;
  String? failure;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    try {
      final result =
          linked ? null : await _read(SingleLineIndex.prepare(project));
      final diff =
          linked
              ? await _read(LineComparison.prepare(project, active.id))
              : null;
      if (!mounted || result == null && diff == null || !_current()) return;
      setState(() {
        index = result;
        comparison = diff;
        failure = diff?.problem?.message;
        if (diff != null && (diff.source.locked || active.locked)) {
          failure =
              lockedSheetError(active.locked ? active : diff.source).message;
        }
      });
    } on EcadException catch (error) {
      if (mounted) setState(() => failure = error.message);
    }
  }

  Future<T?> _read<T>(Iterable<T?> steps) async {
    final clock = Stopwatch()..start();
    for (final result in steps) {
      if (result != null) return result;
      if (clock.elapsedMicroseconds < 3000) continue;
      await Future<void>.delayed(const Duration(milliseconds: 1));
      if (!mounted ||
          ModalRoute.of(context)?.isActive == false ||
          !_current()) {
        return null;
      }
      clock.reset();
    }
    return null;
  }

  @override
  void dispose() {
    viewport.dispose();
    super.dispose();
  }

  bool _current() {
    final guard = widget.guard;
    if (guard.current &&
        guard.app.activeSheetId == guard.sheetId &&
        !guard.app.showingProposal) {
      return true;
    }
    setState(() => failure = Msg.lineStale.render());
    return false;
  }

  void _jump(String sheetId, String deviceId) {
    if (!_current()) return;
    Navigator.pop(context);
    widget.guard.app.navigateToDevice(sheetId, deviceId);
  }

  Future<void> _preview() async {
    if (preparing || !_current()) return;
    setState(() {
      preparing = true;
      failure = null;
    });
    try {
      final result = await _read(
        comparison?.previewSteps() ?? index!.previewSteps(active.id),
      );
      if (!mounted || result == null || !_current()) return;
      setState(() => preview = result);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && preview != null) viewport.focus();
      });
    } on EcadException catch (e) {
      if (mounted) setState(() => failure = e.message);
    } finally {
      if (mounted) setState(() => preparing = false);
    }
  }

  void _apply(SingleLinePreview view) {
    if (!_current()) return;
    final app = widget.guard.app;
    if (!app.executeEdit(
      view.commands,
      view.label.render,
      expectedRevision: view.source.revision,
    )) {
      setState(() => failure = app.status);
      return;
    }
    app.setSheet(view.sheet.id);
    Navigator.pop(context);
  }

  void _setPriority(WiringPriority? priority) {
    if (priority == null || priority == project.wiringPriority || !_current()) {
      return;
    }
    final app = widget.guard.app;
    if (app.executeEdit(
      [SetWiringPriority(priority)],
      () => l10n.linePriorityChanged,
      expectedRevision: project.revision,
    )) {
      Navigator.pop(context);
    } else {
      setState(() => failure = app.status);
    }
  }

  Widget _priority() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(l10n.lineWiringPriority),
      DropdownButton<WiringPriority>(
        key: const ValueKey('wiring-priority'),
        value: project.wiringPriority,
        isExpanded: true,
        onChanged: widget.guard.app.readOnly || preparing ? null : _setPriority,
        items: [
          for (final priority in WiringPriority.values)
            DropdownMenuItem(
              value: priority,
              child: Text(switch (priority) {
                WiringPriority.unset => l10n.linePriorityUnset,
                WiringPriority.singleLine => SheetType.singleLine.label,
                WiringPriority.multiLine => SheetType.multiLine.label,
              }),
            ),
        ],
      ),
      if (project.wiringPriority == WiringPriority.unset)
        Text(Msg.wiringPriorityRequired.render()),
    ],
  );

  Widget _issue(LineViewIssue issue) => ListTile(
    dense: true,
    leading: const Icon(Icons.warning_amber),
    title: Text(issue.text.render()),
    onTap:
        project.sheetById(issue.sheetId)?.deviceById(issue.deviceId) == null
            ? null
            : () => _jump(issue.sheetId, issue.deviceId),
  );

  Widget _row(LineView row) => ListTile(
    title: Text('${row.designation} · ${row.status.label.render()}'),
    subtitle: Wrap(
      children: [
        for (final item in [row.single, row.multi].nonNulls)
          TextButton(
            key: ValueKey('line-view-${item.device.id}'),
            onPressed: () => _jump(item.sheet.id, item.device.id),
            child: Text(
              '${item.sheet.type.label} · ${fullPageDesignation(item.sheet)}',
            ),
          ),
      ],
    ),
  );

  Widget _comparison() {
    final index = this.index;
    if (comparison == null && index == null && failure != null) {
      return const SizedBox.shrink();
    }
    if (preparing) {
      return const Center(child: CircularProgressIndicator());
    }
    if (comparison case final diff?) {
      final count = diff.differences.length;
      if (count == 0 && diff.issues.isEmpty) {
        return diff.problem == null
            ? Center(child: Text(l10n.lineCurrent))
            : const SizedBox.shrink();
      }
      return ListView.builder(
        itemCount: count + diff.issues.length,
        itemBuilder:
            (_, i) => _issue(
              i < count ? diff.differences[i] : diff.issues[i - count],
            ),
      );
    }
    if (index == null) return const Center(child: CircularProgressIndicator());
    final issues = index.differences;
    if (issues.isEmpty && index.rows.isEmpty) {
      return Center(child: Text(l10n.lineNoFunctions));
    }
    return ListView.builder(
      itemCount: issues.length + index.rows.length,
      itemBuilder:
          (_, i) =>
              i < issues.length
                  ? _issue(issues[i])
                  : _row(index.rows[i - issues.length]),
    );
  }

  Widget _drawing(SingleLinePreview view) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              view.refreshed > 0
                  ? l10n.lineRefreshSummary(
                    fullPageDesignation(view.sheet),
                    view.refreshed,
                  )
                  : l10n.lineSummary(
                    '${fullPageDesignation(view.sheet)} · ${view.sheet.name}',
                    view.sheet.devices.length,
                    view.sheet.graphics.length,
                  ),
            ),
          ),
          IconButton(
            tooltip: l10n.zoomOut,
            onPressed: viewport.zoomOut,
            icon: const Icon(Icons.zoom_out),
          ),
          IconButton(
            tooltip: l10n.zoomIn,
            onPressed: viewport.zoomIn,
            icon: const Icon(Icons.zoom_in),
          ),
          IconButton(
            tooltip: l10n.fitSheet,
            onPressed: viewport.fit,
            icon: const Icon(Icons.fit_screen),
          ),
        ],
      ),
      if (view.issues.isNotEmpty)
        Flexible(
          child: ListView.builder(
            itemCount: view.issues.length,
            itemBuilder: (_, i) => _issue(view.issues[i]),
          ),
        ),
      Expanded(
        flex: 4,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.home): viewport.fit,
            const SingleActivator(LogicalKeyboardKey.add): viewport.zoomIn,
            const SingleActivator(LogicalKeyboardKey.equal): viewport.zoomIn,
            const SingleActivator(LogicalKeyboardKey.equal, shift: true):
                viewport.zoomIn,
            const SingleActivator(LogicalKeyboardKey.numpadAdd):
                viewport.zoomIn,
            const SingleActivator(LogicalKeyboardKey.minus): viewport.zoomOut,
            const SingleActivator(LogicalKeyboardKey.numpadSubtract):
                viewport.zoomOut,
            const SingleActivator(LogicalKeyboardKey.arrowLeft):
                () => viewport.panBy(const Offset(-48, 0)),
            const SingleActivator(LogicalKeyboardKey.arrowRight):
                () => viewport.panBy(const Offset(48, 0)),
            const SingleActivator(LogicalKeyboardKey.arrowUp):
                () => viewport.panBy(const Offset(0, -48)),
            const SingleActivator(LogicalKeyboardKey.arrowDown):
                () => viewport.panBy(const Offset(0, 48)),
          },
          child: SchematicCanvas(
            key: const ValueKey('line-view-preview'),
            sheet: view.sheet,
            project: view.result,
            selectedIds: const {},
            mode: CanvasMode.pan,
            showGrid: false,
            readOnly: true,
            palette: EcadColors.of(context).canvasPalette,
            controller: viewport,
            onSelectionChanged: (_) {},
            onMoveDevices: (_) {},
            onPlaceDevice: (_, _) {},
            onConnect: (_, _, _) {},
            onDeleteWire: (_) {},
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final view = preview;
    final theme = Theme.of(context);
    final source = linked ? project.sheetById(active.lineSourceId!) : active;
    return Dialog(
      child: SizedBox(
        width: 860,
        height: 630,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.lineDialogTitle, style: theme.textTheme.titleLarge),
              if (linked)
                Text(
                  l10n.lineCompareSource,
                  style: theme.textTheme.titleMedium,
                ),
              if (source != null)
                Text(
                  l10n.lineSourceSheet(
                    '${fullPageDesignation(source)} · ${source.name}',
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                linked
                    ? l10n.lineRefreshHint
                    : project.analyses(active)
                    ? l10n.lineExplanation
                    : Msg.lineNotAnalysed.render(),
              ),
              if (view == null &&
                  index != null &&
                  (index!.hasWiringOverlap ||
                      project.wiringPriority != WiringPriority.unset))
                _priority(),
              const Divider(),
              Expanded(child: view == null ? _comparison() : _drawing(view)),
              if (failure case final message?)
                Text(message, style: TextStyle(color: theme.colorScheme.error)),
              const SizedBox(height: 8),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.close),
                  ),
                  if (view == null && linked) ...[
                    if (comparison?.canRefresh == true)
                      FilledButton(
                        onPressed: preparing ? null : _preview,
                        child: Text(l10n.linePreviewRefresh),
                      ),
                  ] else if (view == null)
                    FilledButton(
                      onPressed:
                          index != null &&
                                  !preparing &&
                                  project.analyses(active)
                              ? _preview
                              : null,
                      child: Text(
                        active.type == SheetType.singleLine
                            ? l10n.linePreviewMulti
                            : l10n.linePreviewSingle,
                      ),
                    )
                  else ...[
                    TextButton(
                      onPressed:
                          () => setState(() {
                            preview = null;
                            failure = null;
                          }),
                      child: Text(l10n.lineBack),
                    ),
                    FilledButton(
                      onPressed:
                          widget.guard.app.readOnly ? null : () => _apply(view),
                      child: Text(
                        linked ? l10n.lineRefresh : l10n.lineCreateView,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
