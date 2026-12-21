// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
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
  late final index = SingleLineIndex(widget.guard.project);
  late final source = index.project.sheetById(widget.guard.sheetId!)!;
  final viewport = SchematicViewportController();
  SingleLinePreview? preview;
  String? failure;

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

  void _preview() {
    if (!_current()) return;
    setState(() {
      failure = null;
      try {
        preview = index.preview(source.id);
      } on EcadException catch (e) {
        failure = e.message;
      }
    });
  }

  void _apply(SingleLinePreview view) {
    if (!_current()) return;
    final app = widget.guard.app;
    if (!app.executeEdit(
      view.commands,
      () => view.label.render(),
      expectedRevision: view.source.revision,
    )) {
      setState(() => failure = app.status);
      return;
    }
    app.setSheet(view.sheet.id);
    Navigator.pop(context);
  }

  Widget _issue(LineViewIssue issue) => ListTile(
    dense: true,
    leading: const Icon(Icons.warning_amber),
    title: Text(issue.text.render()),
    onTap: () => _jump(issue.sheetId, issue.deviceId),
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
      Text(
        l10n.lineSummary(
          '${fullPageDesignation(view.sheet)} · ${view.sheet.name}',
          view.sheet.devices.length,
          view.sheet.graphics.length,
        ),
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
    ],
  );

  @override
  Widget build(BuildContext context) {
    final view = preview;
    final theme = Theme.of(context);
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
              Text(
                l10n.lineSourceSheet(
                  '${fullPageDesignation(source)} · ${source.name}',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                index.project.analyses(source)
                    ? l10n.lineExplanation
                    : Msg.lineNotAnalysed.render(),
              ),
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
                  if (view == null)
                    FilledButton(
                      onPressed:
                          index.project.analyses(source) ? _preview : null,
                      child: Text(
                        source.type == SheetType.singleLine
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
                      child: Text(l10n.lineCreateView),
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
