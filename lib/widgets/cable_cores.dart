// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';

Future<void> showCableCores(
  BuildContext context,
  EditorController app,
  String id, {
  bool across = false,
}) async {
  final guard = FrameEditGuard(app);
  final project = guard.project;
  final cable = project.componentById(id);
  if (cable?.cable == null) {
    app.reportLocalized(() => l10n.cableDraftExpired);
    return;
  }
  final line = across ? app.selectedGraphics.singleOrNull : null;
  if (across && line?.geometry?.shape != DrawingShape.line) {
    app.reportLocalized(() => l10n.cableMarkHint);
    return;
  }
  final sheet = app.sheet;
  await showDialog<void>(
    context: context,
    builder: (_) => _CoreTable(guard, cable!, sheet, line),
  );
}

class _CoreTable extends StatefulWidget {
  const _CoreTable(this.guard, this.cable, this.sheet, this.line);
  final FrameEditGuard guard;
  EditorController get app => guard.app;
  EcadProject get project => guard.project;
  final Component cable;
  final Sheet sheet;
  final DrawingElement? line;
  @override
  State<_CoreTable> createState() => _CoreTableState();
}

class _CoreTableState extends State<_CoreTable> {
  late final assignments = CableAssignments(widget.project);
  late final resolver = ProjectResolver(widget.project);
  late final spec = widget.cable.cable!;
  late ShieldTermination? shield = spec.shield?.termination;
  late final rows = spec.editableRows();
  final titles = <WireNumberTarget, String>{};
  CableEdit? mark;
  String? failure;
  bool ready = false;
  bool get current => widget.guard.current;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Iterable<void> _steps() sync* {
    yield* assignments.wires.prepare();
    yield* assignments.prepare();
    yield* resolver.prepareAddresses();
    for (final t in assignments.wires.targets) {
      yield null;
      if (!CableAssignments.assignable(t)) continue;
      final owner = assignments.owner(t.firstWireId);
      if (owner != null && owner.cable.id != widget.cable.id) continue;
      final from = resolver.addresses.endpoint(t.path.from!);
      final to = resolver.addresses.endpoint(t.path.to!);
      final sheets = t.sheets.map(fullPageDesignation).join(', ');
      titles[t] = [
        if (assignments.wires.bindingFor(t.firstWireId) case final binding?)
          binding.number,
        '$from → $to',
        sheets,
      ].join(' · ');
    }
    if (widget.line case final g?) {
      yield* SheetRouting(widget.sheet).prepareRoutes();
      mark = assignments.across(widget.cable.id, widget.sheet.id, g.id);
      rows.setAll(0, mark!.cable.cable!.rows);
    }
    ready = true;
  }

  Future<void> _load() async {
    final timer = Stopwatch()..start();
    try {
      for (final _ in _steps()) {
        if (timer.elapsedMicroseconds < 4000) continue;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!mounted) return;
        if (!current) {
          failure = l10n.cableDraftExpired;
          break;
        }
        timer.reset();
      }
    } on EcadException catch (e) {
      failure = e.message;
    }
    if (mounted) setState(() {});
  }

  WireNumberTarget? _target(CableCore row) =>
      row.connection == null
          ? null
          : assignments.wires.targetFor(row.connection!.wireId);

  Future<void> _choose(int i) async {
    final used = {
      for (final row in rows)
        if (row != rows[i]) _target(row),
    };
    var query = '';
    final chosen = await showDialog<WireNumberTarget>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder: (context, refresh) {
              final options = [
                for (final entry in titles.entries)
                  if (!used.contains(entry.key) &&
                      (query.isEmpty ||
                          foldForSearch(
                            '${entry.value} ${entry.key.firstWireId}',
                          ).contains(query)))
                    entry,
              ];
              return AlertDialog(
                title: Text(l10n.coreChoose),
                content: SizedBox(
                  width: 560,
                  height: 380,
                  child: Column(
                    children: [
                      TextField(
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: l10n.search,
                          prefixIcon: const Icon(Icons.search),
                        ),
                        onChanged:
                            (v) =>
                                refresh(() => query = foldForSearch(v.trim())),
                      ),
                      Expanded(
                        child:
                            options.isEmpty
                                ? Center(child: Text(l10n.coreNoMatch))
                                : ListView.builder(
                                  itemCount: options.length,
                                  itemBuilder: (context, index) {
                                    final option = options[index];
                                    return ListTile(
                                      key: ValueKey((
                                        'core-target',
                                        option.key.firstWireId,
                                      )),
                                      title: Text(option.value),
                                      subtitle: Text(option.key.firstWireId),
                                      onTap:
                                          () => Navigator.pop(
                                            context,
                                            option.key,
                                          ),
                                    );
                                  },
                                ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.cancel),
                  ),
                ],
              );
            },
          ),
    );
    if (mounted && chosen != null) {
      setState(
        () =>
            rows[i] = rows[i].assign(
              assignments.connection(chosen.firstWireId),
            ),
      );
    }
  }

  bool saving = false;
  Future<void> _save() async {
    if (saving) return;
    if (!current) {
      setState(() => failure = l10n.cableDraftExpired);
      return;
    }
    try {
      final edit = assignments.preview(widget.cable.id, rows, shield: shield);
      setState(() => saving = true);
      final commands = await prepareCableEdit(widget.project, [
        ...edit.commandsFor(widget.app.project),
        if (mark?.mark case final command?) command,
      ], cancelled: () => !mounted || !current);
      if (!mounted) return;
      final ok = widget.app.confirmBlockEdit(
        commands,
        () => l10n.cableSchedule,
        expectedRevision: edit.baseRevision,
      );
      if (ok) {
        Navigator.pop(context);
      } else {
        setState(() => failure = widget.app.status);
      }
    } on EcadException catch (e) {
      if (mounted) {
        setState(() => failure = current ? e.message : l10n.cableDraftExpired);
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _row(int i) {
    final row = rows[i];
    final target = _target(row);
    Widget move(int delta) => IconButton(
      tooltip: delta < 0 ? l10n.coreMoveUp : l10n.coreMoveDown,
      icon: Icon(
        delta < 0 ? Icons.arrow_upward : Icons.arrow_downward,
        size: 18,
      ),
      onPressed:
          i + delta < 0 || i + delta >= rows.length
              ? null
              : () => setState(() => rows.insert(i + delta, rows.removeAt(i))),
    );
    return Row(
      key: ValueKey(row.id),
      children: [
        SizedBox(
          width: 96,
          child: TextFormField(
            key: ValueKey(('core-name', i)),
            initialValue: row.name,
            decoration: InputDecoration(labelText: Msg.cableCore.render()),
            onChanged: (v) => rows[i] = rows[i].rename(v),
          ),
        ),
        Expanded(
          child: ListTile(
            key: ValueKey(('core-wire', i)),
            title: Text(titles[target] ?? l10n.coreFree),
            subtitle:
                target == null
                    ? null
                    : Text(
                      target.firstWireId,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
            onTap: () => _choose(i),
          ),
        ),
        IconButton(
          tooltip: l10n.coreRelease,
          onPressed:
              target == null
                  ? null
                  : () => setState(() => rows[i] = rows[i].assign(null)),
          icon: const Icon(Icons.link_off),
        ),
        move(-1),
        move(1),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      '${l10n.cableSchedule} · ${resolver.fullDesignation(widget.cable)}',
    ),
    content: SizedBox(
      width: 740,
      height: 460,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (failure case final error?)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (!ready && failure == null) const LinearProgressIndicator(),
          if (ready) ...[
            DropdownButtonFormField<int>(
              initialValue: shield?.index ?? -1,
              decoration: InputDecoration(labelText: Msg.cableShield.render()),
              items: [
                DropdownMenuItem(
                  value: -1,
                  child: Text(Msg.shieldNone.render()),
                ),
                for (final side in ShieldTermination.values)
                  DropdownMenuItem(
                    value: side.index,
                    child: Text(side.label.render()),
                  ),
              ],
              onChanged:
                  (value) => setState(
                    () =>
                        shield =
                            value == null || value < 0
                                ? null
                                : ShieldTermination.values[value],
                  ),
            ),
            const SizedBox(height: 12),
            Text(
              [
                '${Msg.cableUsed.render()} ${rows.where((r) => r.connection != null).length} / ${rows.length}',
                if (mark != null)
                  '${l10n.cableCrossings} ${mark!.crossings.length}',
                l10n.coreWire,
              ].join(' · '),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) => _row(i),
              ),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.cancel),
      ),
      FilledButton(
        onPressed: ready && !saving ? _save : null,
        child: Text(l10n.save),
      ),
    ],
  );
}

Future<Map<String, String>?> chooseCableTargets(
  BuildContext context,
  EcadProject fragment,
  EcadProject destination,
) async {
  final incoming = fragment.components.where((c) => c.cable != null).toList();
  final candidates =
      destination.components.where((c) => c.cable != null).toList();
  if (incoming.isEmpty || candidates.isEmpty) return const {};
  final source = ProjectResolver(fragment);
  final target = ProjectResolver(destination);
  final chosen = <String, String>{};
  return showDialog<Map<String, String>>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, refresh) => AlertDialog(
                title: Text(l10n.cablePasteTitle),
                content: SizedBox(
                  width: 510,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(l10n.cablePasteHint),
                        for (final c in incoming)
                          DropdownButtonFormField<String>(
                            key: ValueKey(('cable-destination', c.id)),
                            isExpanded: true,
                            initialValue: chosen[c.id] ?? '',
                            decoration: InputDecoration(
                              labelText: source.fullDesignation(c),
                            ),
                            items: [
                              DropdownMenuItem(
                                value: '',
                                child: Text(l10n.cablePasteNew),
                              ),
                              for (final item in candidates)
                                if (!chosen.containsValue(item.id) ||
                                    chosen[c.id] == item.id)
                                  DropdownMenuItem(
                                    value: item.id,
                                    child: Text(
                                      '${target.fullDesignation(item)} · ${item.cable!.type} · ${Msg.cableUsed.render()} ${item.cable!.rows.where((r) => r.connection != null).length} / ${item.cable!.coreCount}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                            ],
                            onChanged:
                                (v) => refresh(() {
                                  if (v == null || v.isEmpty) {
                                    chosen.remove(c.id);
                                  } else {
                                    chosen[c.id] = v;
                                  }
                                }),
                          ),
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
                    onPressed: () => Navigator.pop(context, chosen),
                    child: Text(l10n.apply),
                  ),
                ],
              ),
        ),
  );
}
