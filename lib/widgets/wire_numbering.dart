// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import '../services/wire_hover_info.dart';
import 'frame_settings_draft.dart';

Future<void> showWireNumbering(
  BuildContext context,
  EditorController app,
  PhysicalConnection selected,
) {
  final guard = FrameEditGuard(app, sheetId: app.activeSheetId);
  return showDialog<void>(
    context: context,
    builder: (_) => _WireNumbers(guard, selected),
  );
}

class _WireNumbers extends StatefulWidget {
  const _WireNumbers(this.guard, this.selected);
  final FrameEditGuard guard;
  final PhysicalConnection selected;

  @override
  State<_WireNumbers> createState() => _WireNumbersState();
}

class _WireNumbersState extends State<_WireNumbers> {
  late final numbering = WireNumbering(widget.guard.project);
  late final resolver = ProjectResolver(widget.guard.project);
  final fixed = <String, String>{};
  String start = '1', step = '1', prefix = '', digits = '1', reserved = '';
  String? failure;
  List<WireNumberTarget> targets = const [];
  List<WireNumberAssignment>? rows;
  int generation = 0;
  late final selectedIndex = numbering.targets.indexWhere(
    (t) => t.path.steps.any(
      (step) => step.wire.id == widget.selected.steps.first.wire.id,
    ),
  );

  @override
  void initState() {
    super.initState();
    unawaited(_refresh(++generation));
  }

  void _edit(VoidCallback change) {
    setState(() {
      change();
      failure = null;
      rows = null;
    });
    unawaited(_refresh(++generation));
  }

  Iterable<void> _calculate() sync* {
    yield* numbering.prepare();
    targets = numbering.targets;
    int integer(String value) => int.tryParse(value.trim(), radix: 10) ?? 0;
    for (final plan in numbering.previewSteps(
      start: integer(start),
      step: integer(step),
      prefix: prefix,
      digits: integer(digits),
      reserved:
          reserved.trim().isEmpty
              ? const []
              : reserved.split(',').map((s) => s.trim()).toList(),
      fixed: [
        for (final entry in fixed.entries)
          (wireId: entry.key, number: entry.value),
      ],
    )) {
      if (plan != null) {
        rows = plan.rowsFor(widget.guard.app.project);
        return;
      }
      yield null;
    }
  }

  Future<void> _refresh(int ticket) async {
    bool active() => mounted && ticket == generation && widget.guard.current;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (!active()) return;
    final clock = Stopwatch()..start();
    try {
      for (final _ in _calculate()) {
        if (clock.elapsedMicroseconds < 4000) continue;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!active()) return;
        clock.reset();
      }
    } on EcadException catch (e) {
      failure = e.message;
    }
    setState(() {});
  }

  Widget _controls() {
    Widget field(
      String label,
      String value,
      ValueChanged<String> update, {
      bool numeric = true,
    }) => TextFormField(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      onChanged: (v) => _edit(() => update(v)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.wireNumberHint),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final input in [
              field(
                l10n.wireNumberPrefix,
                prefix,
                (v) => prefix = v,
                numeric: false,
              ),
              field(l10n.sheetStart, start, (v) => start = v),
              field(l10n.sheetStep, step, (v) => step = v),
              field(l10n.wireNumberDigits, digits, (v) => digits = v),
            ])
              SizedBox(width: 145, child: input),
          ],
        ),
        const SizedBox(height: 8),
        field(
          l10n.wireNumberReserved,
          reserved,
          (v) => reserved = v,
          numeric: false,
        ),
        const Divider(height: 24),
      ],
    );
  }

  Widget _row(BuildContext context, int index) {
    // Pin the inspected connection without changing the order of the series.
    final i =
        index > selectedIndex
            ? index
            : index == 0
            ? selectedIndex
            : index - 1;
    final target = targets[i];
    final id = target.firstWireId;
    final path = target.path;
    final row = rows?[i];
    String label(Sheet sheet, WireEndpoint endpoint) =>
        describeWireHoverEndpoint(
          resolver: resolver,
          sheet: sheet,
          endpoint: endpoint,
        ).label;
    final title =
        path.closed
            ? l10n.closedWireLoop
            : [
              label(target.parts.first.sheet, path.from!),
              label(target.parts.last.sheet, path.to!),
            ].join(' → ');
    final location = [
      fullPageDesignation(target.sheet),
      if (target.address case final address?) address.label,
      for (final sheet in target.sheets)
        if (sheet != target.sheet) fullPageDesignation(sheet),
    ].join(' · ');
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (row != null)
          Text(row.number, style: Theme.of(context).textTheme.titleMedium),
        Tooltip(message: id, child: Text(title)),
        Text(location, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
    final input = TextFormField(
      key: ValueKey(('wire-fixed', id)),
      initialValue: fixed[id] ?? '',
      decoration: InputDecoration(
        labelText: l10n.wireNumberFixed,
        hintText: l10n.wireNumberAutomatic,
        floatingLabelBehavior: FloatingLabelBehavior.always,
      ),
      onChanged:
          (value) => _edit(() {
            if (value.isEmpty) {
              fixed.remove(id);
            } else {
              fixed[id] = value;
            }
          }),
    );
    return ColoredBox(
      color:
          i == selectedIndex
              ? Theme.of(context).colorScheme.secondaryContainer
              : Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: LayoutBuilder(
          builder:
              (_, constraints) =>
                  constraints.maxWidth < 380
                      ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [info, const SizedBox(height: 8), input],
                      )
                      : Row(
                        children: [
                          Expanded(child: info),
                          const SizedBox(width: 12),
                          SizedBox(width: 160, child: input),
                        ],
                      ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(16),
    child: SizedBox(
      width: 700,
      height: 600,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.wireNumberPreview,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListenableBuilder(
                listenable: widget.guard.app,
                builder: (context, _) {
                  if (!widget.guard.current) {
                    return Text(l10n.numberingOutdated);
                  }
                  return Column(
                    children: [
                      Expanded(
                        child: CustomScrollView(
                          slivers: [
                            SliverToBoxAdapter(child: _controls()),
                            SliverList.builder(
                              itemCount: targets.length,
                              itemBuilder: _row,
                            ),
                          ],
                        ),
                      ),
                      if (failure case final message?)
                        Text(
                          message,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        )
                      else if (rows == null)
                        const LinearProgressIndicator(),
                    ],
                  );
                },
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.close),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
