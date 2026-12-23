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
  PhysicalConnection? selected,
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
  final PhysicalConnection? selected;

  @override
  State<_WireNumbers> createState() => _WireNumbersState();
}

class _WireNumbersState extends State<_WireNumbers> {
  late final numbering = WireNumbering(widget.guard.project);
  late final resolver = ProjectResolver(widget.guard.project);
  final fixed = <String, String>{};
  WireNumberPlan? proposal;
  late final book = widget.guard.project.wireNumbers;
  late final series = book?.series ?? WireNumberSeries();
  late WireNumberScope scope = series.scope;
  late List<WireNumberField> fields = series.fields;
  late String separator = series.separator;
  late String ranges = series.ranges
      .map((r) => '${r.first}–${r.last}')
      .join(', ');
  bool initialized = false;
  String start = '1', step = '1', prefix = '', digits = '1', reserved = '';
  String? failure;
  List<WireNumberTarget> targets = const [];
  List<WireNumberAssignment>? rows;
  int generation = 0;
  late final selectedIndex =
      widget.selected == null
          ? 0
          : targets.indexWhere(
            (t) => t.path.steps.any(
              (step) => step.wire.id == widget.selected!.steps.first.wire.id,
            ),
          );

  @override
  void initState() {
    super.initState();
    start = series.start.toString();
    digits = series.digits.toString();
    prefix = series.prefix;
    step = series.step.toString();
    reserved = series.reserved.join(', ');
    unawaited(_refresh(++generation));
  }

  void _edit(VoidCallback change) {
    setState(() {
      change();
      failure = null;
      rows = null;
      proposal = null;
    });
    unawaited(_refresh(++generation));
  }

  Iterable<void> _calculate() sync* {
    yield* numbering.prepareIssuance();
    targets = numbering.issueTargets.toList();
    if (!initialized) {
      for (final target in targets) {
        final b = numbering.bindingFor(target.firstWireId);
        if (b != null && b.fixed) fixed[target.firstWireId] = b.number;
        yield null;
      }
      initialized = true;
    }
    int integer(String value) => int.tryParse(value.trim(), radix: 10) ?? 0;
    for (final plan in numbering.previewSteps(
      start: integer(start),
      scope: scope,
      fields: fields,
      separator: separator,
      ranges: _ranges(),
      step: integer(step),
      prefix: prefix,
      digits: integer(digits),
      reserved:
          printedIdentifier(reserved).isEmpty ? const [] : reserved.split(','),
      fixed: [
        for (final entry in fixed.entries)
          (
            wireId: numbering.bindingFor(entry.key)?.wireId ?? entry.key,
            number: entry.value,
          ),
      ],
    )) {
      if (plan != null) {
        rows = plan.rowsFor(widget.guard.app.project);
        proposal = plan;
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

  List<WireNumberRange> _ranges() {
    if (ranges.trim().isEmpty) return const [];
    return ranges.split(',').map((s) {
      final match = RegExp(
        r'^\s*([0-9]{1,12})\s*[-–]\s*([0-9]{1,12})\s*$',
      ).firstMatch(s);
      if (match == null) throw invalidWireRange;
      return WireNumberRange(int.parse(match[1]!), int.parse(match[2]!));
    }).toList();
  }

  void _apply(EcadCommand command, LocalizedText label) {
    final guard = widget.guard;
    if (!guard.current) {
      setState(() => failure = l10n.numberingOutdated);
      return;
    }
    if (guard.app.executeEdit(
      [command],
      label,
      expectedRevision: guard.project.revision,
    )) {
      Navigator.pop(context);
    } else {
      setState(() {
        failure = guard.app.status;
      });
    }
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(l10n.wireClearNumbers),
            content: Text(l10n.wireClearWarning),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.wireClearNumbers),
              ),
            ],
          ),
    );
    if (mounted && confirmed == true) {
      _apply(const ClearWireNumbers(), () => l10n.wireClearNumbers);
    }
  }

  static Iterable<List<WireNumberField>> _orders(
    List<WireNumberField> prefix,
  ) sync* {
    if (prefix.contains(WireNumberField.counter)) yield prefix;
    for (final field in WireNumberField.values) {
      if (!prefix.contains(field)) yield* _orders([...prefix, field]);
    }
  }

  static final _formats = _orders([]).toList();
  String _formatName(List<WireNumberField> fields) => fields
      .map(
        (f) => switch (f) {
          WireNumberField.counter => l10n.wireCounterField,
          WireNumberField.group => _scopeName(scope),
          WireNumberField.sheet => l10n.wireSheetField,
          WireNumberField.column => l10n.wireColumnField,
        },
      )
      .join(' · ');
  String _scopeName(WireNumberScope s) => switch (s) {
    WireNumberScope.project => l10n.wireScopeProject,
    WireNumberScope.structure => l10n.wireScopeStructure,
    WireNumberScope.sheet => l10n.wireScopeSheet,
    WireNumberScope.potentialKind => l10n.wireScopePotential,
  };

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
        ExpansionTile(
          title: Text(l10n.wireNumberSettings),
          maintainState: true,
          children: [
            DropdownButtonFormField<WireNumberScope>(
              initialValue: scope,
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.wireScope),
              items: [
                for (final s in WireNumberScope.values)
                  DropdownMenuItem(value: s, child: Text(_scopeName(s))),
              ],
              onChanged: (s) {
                if (s != null && s != scope) {
                  _edit(() {
                    scope = s;
                    fields = WireNumberSeries.defaultFields(s);
                  });
                }
              },
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<int>(
              key: ValueKey(scope),
              initialValue: _formats.indexWhere(
                (f) => f.join() == fields.join(),
              ),
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.wireNumberFields),
              items: [
                for (final (i, format) in _formats.indexed)
                  if (WireNumberSeries.supports(scope, format))
                    DropdownMenuItem(
                      value: i,
                      child: Text(_formatName(format)),
                    ),
              ],
              onChanged: (i) {
                if (i != null) _edit(() => fields = _formats[i]);
              },
            ),
            const SizedBox(height: 8),
            field(
              l10n.wireSeparator,
              separator,
              (v) => separator = v,
              numeric: false,
            ),
            const SizedBox(height: 8),
            field(
              l10n.wireCounterRanges,
              ranges,
              (v) => ranges = v,
              numeric: false,
            ),
            const SizedBox(height: 8),
          ],
        ),
        const Divider(height: 16),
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
    final row = rows?[i];
    final saved = numbering.bindingFor(id);
    final title = _endpoints(resolver, target);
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
          Text(
            saved != null && saved.number != row.number
                ? '${saved.number} → ${row.number}'
                : row.number,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        Tooltip(message: id, child: Text(title)),
        Text(location, style: Theme.of(context).textTheme.bodySmall),
        if (target.locked) const Icon(Icons.lock_outline, size: 16),
      ],
    );
    final input = TextFormField(
      key: ValueKey(('wire-fixed', id)),
      enabled: !target.locked,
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
            ListenableBuilder(
              listenable: widget.guard.app,
              builder:
                  (context, _) => Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (book != null)
                        TextButton(
                          onPressed:
                              widget.guard.current &&
                                      !targets.any(
                                        (t) =>
                                            t.locked &&
                                            numbering.bindingFor(
                                                  t.firstWireId,
                                                ) !=
                                                null,
                                      )
                                  ? _clear
                                  : null,
                          child: Text(l10n.wireClearNumbers),
                        ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(l10n.close),
                      ),
                      FilledButton(
                        onPressed:
                            widget.guard.current && proposal != null
                                ? () => _apply(
                                  proposal!.command,
                                  () => l10n.wireApplyNumbers,
                                )
                                : null,
                        child: Text(l10n.wireApplyNumbers),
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

String _endpoints(ProjectResolver resolver, WireNumberTarget target) {
  final path = target.path;
  if (path.closed) return l10n.closedWireLoop;
  String label(Sheet sheet, WireEndpoint endpoint) =>
      describeWireHoverEndpoint(
        resolver: resolver,
        sheet: sheet,
        endpoint: endpoint,
      ).label;
  return [
    label(target.parts.first.sheet, path.from!),
    label(target.parts.last.sheet, path.to!),
  ].join(' → ');
}

Future<WireNumberApproval?> reviewWireNumbers(
  BuildContext context,
  WireNumberReview review,
) {
  final before = ProjectResolver(review.before);
  final after = ProjectResolver(review.candidate);
  final numbering = WireNumbering(review.before);
  final choices = List<int>.filled(review.changes.length, 0);
  final release = <int>{};
  String route(ProjectResolver resolver, WireNumberTarget t) => [
    fullPageDesignation(t.sheet),
    _endpoints(resolver, t),
    t.firstWireId,
  ].join(' · ');
  String original(WireNumberBinding b) {
    final t = numbering.targetFor(b.wireId);
    return [b.number, if (t != null) route(before, t)].join(' · ');
  }

  return showDialog<WireNumberApproval>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text(l10n.wireNumberChanges),
          content: SizedBox(
            width: 560,
            height: 380,
            child: ListView.separated(
              itemCount: review.changes.length,
              separatorBuilder: (_, _) => const Divider(height: 24),
              itemBuilder: (context, index) {
                final change = review.changes[index];
                final title = switch (change.kind) {
                  WireNumberChangeKind.removed => l10n.wireNumberDeleted,
                  WireNumberChangeKind.reconnected => l10n.wireNumberReconnect,
                  WireNumberChangeKind.split => l10n.wireNumberSplit,
                  WireNumberChangeKind.merged => l10n.wireNumberMerge,
                };
                final alternatives = switch (change.kind) {
                  WireNumberChangeKind.removed => [
                    change.stillUsed
                        ? l10n.wireNumberReserveLater
                        : l10n.wireNumberReserve,
                    l10n.wireNumberRelease,
                  ],
                  WireNumberChangeKind.reconnected => const <String>[],
                  WireNumberChangeKind.split => [
                    for (final t in change.targets) route(after, t),
                  ],
                  WireNumberChangeKind.merged => [
                    for (final b in change.alternatives) original(b),
                  ],
                };
                return StatefulBuilder(
                  builder:
                      (context, update) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            title,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          for (final b in change.previous) Text(original(b)),
                          for (final target in change.targets)
                            Text(route(after, target)),
                          if (alternatives.isNotEmpty)
                            DropdownButtonFormField<int>(
                              initialValue: choices[index],
                              isExpanded: true,
                              items: [
                                for (final (i, label) in alternatives.indexed)
                                  DropdownMenuItem(
                                    value: i,
                                    child: Text(
                                      label,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                if (v == null) return;
                                update(() {
                                  choices[index] = v;
                                  if (change.kind ==
                                      WireNumberChangeKind.merged) {
                                    release.remove(change.alternatives[v].id);
                                  }
                                });
                              },
                            ),
                          if (change.kind == WireNumberChangeKind.merged)
                            for (final b in change.unselected(choices[index]))
                              DropdownButtonFormField<bool>(
                                key: ValueKey(b.id),
                                decoration: InputDecoration(
                                  labelText: original(b),
                                ),
                                initialValue: release.contains(b.id),
                                isExpanded: true,
                                items: [
                                  DropdownMenuItem(
                                    value: false,
                                    child: Text(l10n.wireNumberReserve),
                                  ),
                                  DropdownMenuItem(
                                    value: true,
                                    child: Text(l10n.wireNumberRelease),
                                  ),
                                ],
                                onChanged: (v) {
                                  if (v == true) {
                                    release.add(b.id);
                                  } else {
                                    release.remove(b.id);
                                  }
                                },
                              ),
                        ],
                      ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed:
                  () => Navigator.pop(
                    context,
                    review.approve(choices, release: release),
                  ),
              child: Text(l10n.apply),
            ),
          ],
        ),
  );
}
