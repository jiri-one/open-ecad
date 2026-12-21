// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';

Future<void> showDeviceNumbering(BuildContext context, EditorController app) {
  final guard = FrameEditGuard(app, sheetId: app.activeSheetId);
  return showDialog<void>(
    context: context,
    builder: (_) => _NumberingDialog(guard),
  );
}

class _NumberingDialog extends StatefulWidget {
  const _NumberingDialog(this.guard);
  final FrameEditGuard guard;
  @override
  State<_NumberingDialog> createState() => _NumberingDialogState();
}

class _NumberingDialogState extends State<_NumberingDialog> {
  late final numbering = DeviceNumbering(widget.guard.project);
  late final here =
      numbering.candidates
          .where((row) => row.sheet.id == widget.guard.sheetId)
          .toList();
  bool currentSheet = false;
  final skipped = <String>{};
  String start = '1', step = '1';
  String? failure;

  void _apply(RenumberDevices command) {
    final guard = widget.guard;
    if (!guard.current) {
      setState(() => failure = l10n.numberingOutdated);
    } else if (guard.app.executeEdit(
      [command],
      () => l10n.devicesRenumbered,
      expectedRevision: command.baseRevision,
    )) {
      Navigator.pop(context);
    } else {
      setState(() => failure = guard.app.status);
    }
  }

  Widget _controls() {
    final sheet = numbering.project.sheetById(widget.guard.sheetId!)!;
    return Column(
      children: [
        Text(l10n.deviceNumberingHint),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.onlyCurrentSheet),
          subtitle: Text(fullPageDesignation(sheet)),
          value: currentSheet,
          onChanged: (v) => setState(() => currentSheet = v!),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                initialValue: start,
                decoration: InputDecoration(labelText: l10n.sheetStart),
                keyboardType: TextInputType.number,
                onChanged: (v) => setState(() => start = v),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: TextFormField(
                initialValue: step,
                decoration: InputDecoration(labelText: l10n.sheetStep),
                keyboardType: TextInputType.number,
                onChanged: (v) => setState(() => step = v),
              ),
            ),
          ],
        ),
        const Divider(height: 24),
      ],
    );
  }

  Widget _choice(NumberingCandidate row, ComponentReference? next) {
    final id = row.device.componentId;
    final before = row.reference.full;
    final sheet = fullPageDesignation(row.sheet);
    return CheckboxListTile(
      key: ValueKey(id),
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(next == null ? before : '$before → ${next.full}'),
      subtitle: Text(
        row.address == null ? sheet : '$sheet · ${row.address!.label}',
      ),
      value: !skipped.contains(id),
      onChanged:
          (value) => setState(() {
            if (value!) {
              skipped.remove(id);
            } else {
              skipped.add(id);
            }
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = currentSheet ? here : numbering.candidates;
    DeviceNumberingPreview? preview;
    String? error = failure;
    try {
      preview = numbering.preview(
        componentIds: rows
            .map((row) => row.device.componentId)
            .where((id) => !skipped.contains(id)),
        start: int.tryParse(start.trim(), radix: 10) ?? 0,
        step: int.tryParse(step.trim(), radix: 10) ?? 0,
      );
    } on EcadException catch (e) {
      error = e.message;
    }
    final proposal = preview;
    final changes = proposal?.changes ?? const <String, ComponentReference>{};
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 640,
        height: 610,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.renumberDevices, style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: _controls()),
                    if (rows.isEmpty)
                      SliverToBoxAdapter(child: Text(l10n.noNumberedDevices)),
                    SliverList.builder(
                      itemCount: rows.length,
                      itemBuilder: (_, index) {
                        final row = rows[index];
                        return _choice(row, changes[row.device.componentId]);
                      },
                    ),
                  ],
                ),
              ),
              const Divider(),
              if (error != null)
                Text(error, style: TextStyle(color: theme.colorScheme.error))
              else
                Text(
                  changes.isEmpty
                      ? l10n.noChanges
                      : l10n.changesOneHistoryStep(changes.length),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l10n.cancel),
                    ),
                    FilledButton(
                      onPressed:
                          proposal == null || changes.isEmpty || error != null
                              ? null
                              : () => _apply(proposal.command),
                      child: Text(l10n.applyChanges),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
