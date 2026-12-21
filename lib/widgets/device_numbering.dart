// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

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
  List<NumberingCandidate> rows = const [];
  DeviceNumberingPreview? preview;
  int generation = 0;
  bool applying = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    failure = null;
    preview = null;
    unawaited(_run());
  }

  void _change(VoidCallback edit) {
    if (applying) return;
    setState(() {
      edit();
      _refresh();
    });
  }

  Iterable<void> _calculate() sync* {
    yield* numbering.prepare();
    rows = currentSheet ? here : numbering.candidates;
    for (final result in numbering.previewSteps(
      sheetId: currentSheet ? widget.guard.sheetId : null,
      componentIds:
          skipped.isEmpty
              ? null
              : rows
                  .map((row) => row.device.componentId)
                  .where((id) => !skipped.contains(id)),
      start: int.tryParse(start.trim(), radix: 10) ?? 0,
      step: int.tryParse(step.trim(), radix: 10) ?? 0,
    )) {
      if (result != null) {
        preview = result;
        return;
      }
      yield null;
    }
  }

  Future<void> _run({DeviceNumberingPreview? apply}) async {
    final ticket = ++generation;
    final guard = widget.guard;
    bool active() =>
        mounted &&
        ticket == generation &&
        (ModalRoute.of(context)?.isCurrent ?? false);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    if (!active()) return;
    try {
      final clock = Stopwatch()..start();
      var count = 0;
      for (final _ in apply?.prepareEdit() ?? _calculate()) {
        if (++count < 1024 && clock.elapsedMicroseconds < 3000) continue;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!active()) return;
        count = 0;
        clock.reset();
      }
      if (!guard.current) {
        failure = l10n.numberingOutdated;
      } else if (apply != null) {
        if (guard.app.executeEdit(
          [apply.command],
          () => l10n.devicesRenumbered,
          expectedRevision: apply.command.baseRevision,
        )) {
          if (mounted) Navigator.pop(context);
          return;
        }
        failure = guard.app.status;
      }
    } on EcadException catch (e) {
      failure = e.message;
    }
    setState(() => applying = false);
  }

  void _apply(DeviceNumberingPreview proposal) {
    if (applying || !identical(preview, proposal)) return;
    setState(() => applying = true);
    unawaited(_run(apply: proposal));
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
          onChanged: applying ? null : (v) => _change(() => currentSheet = v!),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                initialValue: start,
                enabled: !applying,
                decoration: InputDecoration(labelText: l10n.sheetStart),
                keyboardType: TextInputType.number,
                onChanged: (v) => _change(() => start = v),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: TextFormField(
                initialValue: step,
                enabled: !applying,
                decoration: InputDecoration(labelText: l10n.sheetStep),
                keyboardType: TextInputType.number,
                onChanged: (v) => _change(() => step = v),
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
          applying
              ? null
              : (value) => _change(() {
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
    final visible = rows;
    final error = failure;
    final busy = applying || (preview == null && error == null);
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
                    if (!busy && visible.isEmpty)
                      SliverToBoxAdapter(child: Text(l10n.noNumberedDevices)),
                    SliverList.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, index) {
                        final row = visible[index];
                        return _choice(row, changes[row.device.componentId]);
                      },
                    ),
                  ],
                ),
              ),
              const Divider(),
              if (busy)
                const LinearProgressIndicator()
              else if (error != null)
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
                          busy ||
                                  proposal == null ||
                                  changes.isEmpty ||
                                  error != null
                              ? null
                              : () => _apply(proposal),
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
