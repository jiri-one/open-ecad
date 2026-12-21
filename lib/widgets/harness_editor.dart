// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'article_details.dart' show chooseArticle;

Future<void> showHarnessEditor(
  BuildContext context,
  EditorController app, {
  WireHarness? previous,
}) => showDialog<void>(
  context: context,
  builder: (_) => _Editor(app, app.project, previous),
);

class _Editor extends StatefulWidget {
  const _Editor(this.app, this.source, this.previous);
  final EditorController app;
  final EcadProject source;
  final WireHarness? previous;

  @override
  State<_Editor> createState() => _EditorState();
}

typedef _Choice = ({WireNumberTarget target, String label, String search});

class _EditorState extends State<_Editor> {
  late final index = HarnessIndex(widget.source);
  late final resolver = index.resolver;
  late final sheet = widget.app.sheet;
  late final selectedIds = widget.app.selectedIds.toSet();
  late String name = widget.previous?.name ?? '';
  late WireHarness? draft = widget.previous;
  final _draftBranches = <String, HarnessBranch>{};
  final _draftWires = <WireNumberTarget, HarnessWire>{};
  final choices = <_Choice>[];
  final selected = <WireNumberTarget>{};
  final minimum = <WireNumberTarget, String>{};
  final stale = <HarnessWire>[];
  List<_Choice> visible = [];
  String query = '';
  bool branches = false,
      ready = false,
      saving = false,
      board = false,
      release = false;
  String? error;

  bool get current => identical(widget.app.project, widget.source);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Iterable<void> _prepare() sync* {
    yield* index.prepare();
    final unavailable = <WireNumberTarget>{};
    for (final h in widget.source.harnesses) {
      for (final w in h.wires) {
        final target = index.resolve(w);
        if (h == widget.previous) {
          if (target == null) {
            stale.add(w);
          } else {
            selected.add(target);
            if (w.minimumMm != 0) minimum[target] = '${w.minimumMm}';
          }
        } else if (target != null) {
          unavailable.add(target);
        }
      }
      yield null;
    }
    for (final target in index.targets) {
      yield null;
      if (!HarnessIndex.assignable(target) || unavailable.contains(target)) {
        continue;
      }
      final wire = target.firstWireId;
      final label = [
        if (index.assignments.wires.bindingFor(wire) case final binding?)
          binding.number,
        '${resolver.addresses.endpoint(target.path.from!)} → ${resolver.addresses.endpoint(target.path.to!)}',
        if (index.coreOf(target) case final owner?)
          '${resolver.fullDesignation(owner.cable)} / ${owner.core.name}',
        target.sheets.map(fullPageDesignation).join(', '),
      ].join('   ·   ');
      choices.add((target: target, label: label, search: foldForSearch(label)));
    }
    if (widget.previous == null) _useSelection();
    visible = choices;
    ready = true;
  }

  Future<void> _load() async {
    final timer = Stopwatch()..start();
    try {
      for (final _ in _prepare()) {
        if (timer.elapsedMicroseconds < 3500) continue;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!mounted) return;
        if (!current) {
          error = Msg.harnessInvalidated.render();
          break;
        }
        timer.reset();
      }
    } on EcadException catch (e) {
      error = e.message;
    }
    if (mounted) setState(() {});
  }

  void _useSelection() {
    final fromCanvas = selectedIds.expand(index.targetsFor).toSet();
    selected.addAll(choices.map((e) => e.target).where(fromCanvas.contains));
  }

  WireHarness? _rememberDraft() {
    final current = draft;
    if (current == null) return null;
    final visible = <String>{};
    for (final wire in current.wires) {
      visible.add(wire.wireId);
      if (index.resolve(wire) case final target?) _draftWires[target] = wire;
    }
    for (final b in current.branches) {
      final previous = _draftBranches[b.ownerId];
      // A shared branch can still have terminations on temporarily hidden pins.
      final parts = b.parts.toList();
      if (previous != null) {
        for (final (i, p) in previous.parts.indexed) {
          if (p.wireId != null && !visible.contains(p.wireId)) {
            parts.insert(i.clamp(0, parts.length), p);
          }
        }
      }
      _draftBranches[b.ownerId] = b.copyWith(parts: parts);
    }
    return current.copyWith(
      wires: _draftWires.values,
      branches: _draftBranches.values,
    );
  }

  WireHarness _value() {
    if (selected.isEmpty) throw const EcadException(Msg.harnessEmptySelection);
    if (stale.isNotEmpty && !release) {
      throw const EcadException(Msg.harnessReleaseStale);
    }
    final previous = _rememberDraft();
    final ordered = {..._draftWires.keys.where(selected.contains), ...selected};
    final h = index.select(name, ordered.map(index.idOf), previous: previous);
    return h.copyWith(
      wires: [
        for (final w in h.wires)
          HarnessWire(w.connection, minimumMm: _required(index.resolve(w)!)),
      ],
    );
  }

  int _required(WireNumberTarget target) {
    final text = minimum[target]?.trim() ?? '';
    if (text.isEmpty) return 0;
    final value = int.tryParse(text, radix: 10);
    if (value == null || value < 0 || value > WireHarness.maxLengthMm) {
      throw const EcadException(Msg.harnessMinimumError);
    }
    return value;
  }

  void _tab(bool next) {
    if (branches == next) return;
    setState(() {
      error = null;
      try {
        if (next) draft = _value();
        branches = next;
      } on EcadException catch (e) {
        error = e.message;
      }
    });
  }

  Future<void> _delete() async {
    final h = widget.previous!;
    if (widget.source.pages.any((s) => s.harnessId == h.id)) {
      setState(() => error = Msg.harnessRemoveBoard.render());
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: Text(Msg.harnessRemove.render()),
            content: Text(Msg.harnessRemoveConfirm(h.name).render()),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n.labelDelete),
              ),
            ],
          ),
    );
    if (yes == true && mounted) await _save(remove: true);
  }

  Future<void> _save({bool remove = false}) async {
    if (!current) {
      setState(() => error = Msg.harnessInvalidated.render());
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final h = remove ? widget.previous! : _value();
      final drawing = board && !remove ? index.nailboard(h, sheet) : null;
      final edits = await prepareCableEdit(widget.source, [
        if (remove)
          DeleteHarness(h.id)
        else if (widget.previous == null)
          AddHarness(h)
        else
          UpdateHarness(h),
        if (drawing != null) drawing,
      ], cancelled: () => !mounted || !current);
      if (!mounted) return;
      if (!current) throw const EcadException(Msg.harnessInvalidated);
      final applied = widget.app.confirmBlockEdit(
        edits,
        () => '${Msg.harness.render()} · ${h.name}',
        expectedRevision: widget.source.revision,
      );
      if (applied) {
        if (drawing != null) widget.app.setSheet(drawing.sheet.id);
        Navigator.pop(context);
      } else {
        error = widget.app.status;
      }
    } on EcadException catch (e) {
      if (mounted) {
        error = current ? e.message : Msg.harnessInvalidated.render();
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _wires() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(Msg.harnessHint.render()),
      if (stale.isNotEmpty)
        CheckboxListTile(
          value: release,
          onChanged: (v) => setState(() => release = v!),
          title: Text(Msg.harnessReleaseStale.render()),
          subtitle: Text(
            stale.map((w) => w.wireId).join(', '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      Row(
        children: [
          Expanded(
            child: TextFormField(
              initialValue: query,
              decoration: InputDecoration(
                labelText: l10n.search,
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged:
                  (s) => setState(() {
                    query = s;
                    final key = foldForSearch(s.trim());
                    visible =
                        key.isEmpty
                            ? choices
                            : choices
                                .where((c) => c.search.contains(key))
                                .toList();
                  }),
            ),
          ),
          if (selectedIds.isNotEmpty)
            TextButton(
              onPressed: () => setState(_useSelection),
              child: Text(Msg.harnessSelected.render()),
            ),
        ],
      ),
      Text(Msg.harnessSelectedCount(selected.length).render()),
      Expanded(
        child:
            visible.isEmpty
                ? Center(child: Text(l10n.cableNoMatch))
                : ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, i) {
                    final option = visible[i];
                    final t = option.target;
                    final checked = selected.contains(t);
                    return Row(
                      key: ValueKey(('member', index.idOf(t))),
                      children: [
                        Expanded(
                          child: CheckboxListTile(
                            controlAffinity: ListTileControlAffinity.leading,
                            value: checked,
                            title: Text(option.label),
                            onChanged:
                                (value) => setState(() {
                                  if (value == true) {
                                    selected.add(t);
                                  } else {
                                    selected.remove(t);
                                  }
                                }),
                          ),
                        ),
                        if (checked)
                          SizedBox(
                            width: 198,
                            child: TextFormField(
                              initialValue: minimum[t],
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: Msg.harnessMin.render(),
                              ),
                              onChanged: (v) => minimum[t] = v,
                            ),
                          ),
                      ],
                    );
                  },
                ),
      ),
    ],
  );

  void _replace(int i, HarnessBranch next) {
    final rows = draft!.branches.toList()..[i] = next;
    draft = draft!.copyWith(branches: rows);
  }

  Widget _part(int i, HarnessPartKind kind, {HarnessPin? pin}) {
    final b = draft!.branches[i];
    final id = pin?.wire.wireId;
    bool matches(HarnessPart part) => part.kind == kind && part.wireId == id;
    final part = b.parts.where(matches).firstOrNull;
    final article = resolver.articles[part?.articleId];
    void update(HarnessPart? value) {
      final latest = draft!.branches[i];
      _replace(
        i,
        latest.copyWith(
          parts: [
            ...latest.parts.where((p) => !matches(p)),
            if (value != null) value,
          ],
        ),
      );
    }

    return Row(
      key: ValueKey((b.id, kind, id)),
      children: [
        Expanded(
          child: ListTile(
            dense: true,
            title: Text(
              [kind.label.render(), if (pin != null) pin.address].join(' · '),
            ),
            leading: const Icon(Icons.search, size: 18),
            subtitle:
                article == null
                    ? null
                    : Text(
                      [
                        article.name,
                        article.partNumber,
                      ].whereType<String>().join(' · '),
                    ),
            onTap: () async {
              final choice = await chooseArticle(
                context,
                widget.source,
                kind.unit,
              );
              if (choice != null && mounted) {
                setState(
                  () => update(
                    HarnessPart(
                      kind,
                      choice.id,
                      wireId: id,
                      count: part?.count ?? 1,
                    ),
                  ),
                );
              }
            },
          ),
        ),
        if (part != null) ...[
          if (kind == HarnessPartKind.fixing)
            SizedBox(
              width: 90,
              child: TextFormField(
                initialValue: '${part.count}',
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: l10n.quantity),
                onChanged:
                    (v) => update(
                      HarnessPart(
                        kind,
                        part.articleId,
                        count: int.tryParse(v.trim(), radix: 10) ?? 0,
                      ),
                    ),
              ),
            ),
          IconButton(
            onPressed: () => setState(() => update(null)),
            tooltip: l10n.clearSelection,
            icon: const Icon(Icons.clear),
          ),
        ],
      ],
    );
  }

  Widget _branches() {
    return ListView.builder(
      itemCount: draft!.branches.length,
      itemBuilder: (context, i) {
        final h = draft!;
        final b = h.branches[i];
        final view = index.topology(h);
        final pins = view.ends;
        final route = view.routeLength(b);
        final automatic = route != null && b.useRoute;
        return Column(
          key: ValueKey(b.id),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(),
            Text(pins[b]!.map((p) => p.address).join(', ')),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    initialValue: b.name,
                    decoration: InputDecoration(
                      labelText: Msg.harnessBranch.render(),
                    ),
                    onChanged:
                        (v) => _replace(
                          i,
                          draft!.branches[i].copyWith(name: v.trim()),
                        ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: ValueKey((b.id, automatic)),
                    enabled: !automatic,
                    initialValue: '${view.lengthOf(b)}',
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: Msg.harnessLength.render(),
                    ),
                    onChanged:
                        (v) => _replace(
                          i,
                          draft!.branches[i].copyWith(
                            lengthMm: int.tryParse(v.trim(), radix: 10) ?? 0,
                          ),
                        ),
                  ),
                ),
              ],
            ),
            if (route != null)
              CheckboxListTile(
                dense: true,
                title: Text(Msg.harnessUseRoute.render()),
                subtitle: Text(Msg.harnessRouteLength(route).render()),
                value: b.useRoute,
                onChanged:
                    (v) => setState(() {
                      _replace(i, draft!.branches[i].copyWith(useRoute: v));
                    }),
              ),
            ExpansionTile(
              title: Text(Msg.harnessParts.render()),
              children: [
                for (final kind in [
                  HarnessPartKind.tube,
                  HarnessPartKind.braid,
                  HarnessPartKind.fixing,
                ])
                  _part(i, kind),
                for (final p in pins[b]!)
                  _part(i, HarnessPartKind.termination, pin: p),
              ],
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      (widget.previous == null ? Msg.newHarness : Msg.harness).render(),
    ),
    content: SizedBox(
      width: 770,
      height: 520,
      child: AbsorbPointer(
        absorbing: saving,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error case final message?)
              Text(
                message,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (!ready && error == null || saving)
              const LinearProgressIndicator(),
            if (ready) ...[
              TextFormField(
                autofocus: widget.previous == null,
                initialValue: name,
                decoration: InputDecoration(labelText: l10n.designation),
                onChanged: (v) => name = v,
              ),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: Text(l10n.wires),
                    selected: !branches,
                    onSelected: (_) => _tab(false),
                  ),
                  ChoiceChip(
                    label: Text(Msg.harnessBranchTab.render()),
                    selected: branches,
                    onSelected: (_) => _tab(true),
                  ),
                ],
              ),
              Expanded(child: branches ? _branches() : _wires()),
              CheckboxListTile(
                value: board,
                title: Text(Msg.addNailboard.render()),
                onChanged: (v) => setState(() => board = v!),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      if (widget.previous != null)
        TextButton(
          onPressed: saving ? null : _delete,
          child: Text(Msg.harnessRemove.render()),
        ),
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
