// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'project_menu.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart';
import 'terminal_editor.dart';

Future<void> showTerminalStrips(BuildContext context, EditorController app) =>
    showDialog<void>(context: context, builder: (_) => _StripDialog(app));

class _StripDialog extends StatefulWidget {
  const _StripDialog(this.app);
  final EditorController app;
  @override
  State<_StripDialog> createState() => _StripDialogState();
}

class _StripDialogState extends State<_StripDialog> {
  EditorController get app => widget.app;
  late FrameEditGuard guard;
  late TerminalStripIndex index;
  TerminalStripLayout? row;
  String? failure;

  @override
  void initState() {
    super.initState();
    _load(app.insertionStrip?.id);
  }

  void _load(String? id) {
    guard = FrameEditGuard(app, sheetId: app.activeSheetId);
    index = TerminalStripIndex(guard.project);
    row =
        index.layouts.where((s) => s.strip.id == id).firstOrNull ??
        index.layouts.firstOrNull;
    failure = null;
  }

  bool _ready() {
    if (guard.current &&
        !app.showingProposal &&
        app.activeSheetId == guard.sheetId) {
      return true;
    }
    setState(() => failure = FrameEditGuard.staleMessage);
    return false;
  }

  void _apply(TerminalStripEdit Function() prepare) {
    if (!_ready()) return;
    try {
      final commands = prepare().commandsFor(app.project);
      if (commands.isEmpty) return;
      if (app.executeEdit(
        commands,
        () => l10n.terminalStripSaved,
        expectedRevision: guard.project.revision,
      )) {
        setState(() => _load(row?.strip.id));
      } else {
        setState(() => failure = app.status);
      }
    } catch (error) {
      setState(() => failure = errorText(error));
    }
  }

  Future<void> _strip([TerminalStrip? current]) async {
    if (!_ready()) return;
    final id = await editTerminalStrip(context, app, strip: current);
    if (!mounted || id == null || !app.isDocumentCurrent(guard.generation)) {
      return;
    }
    setState(() => _load(id));
  }

  Future<void> _edit(TerminalBody body) async {
    if (!_ready()) return;
    await editComponent(context, app, component: body.component);
    if (!mounted || !app.isDocumentCurrent(guard.generation)) return;
    setState(
      () => _load(app.project.componentById(body.id)?.terminal?.stripId),
    );
  }

  Future<void> _addReserves(TerminalStripLayout layout) async {
    if (!_ready()) return;
    var count = '1';
    String? articleId;
    String? error;
    final edit = await showDialog<TerminalStripEdit>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, refresh) => editorDialog(
                  context,
                  title: l10n.terminalAddReserves,
                  error: error,
                  children: [
                    Text(layout.designation),
                    Text(l10n.terminalReserveHelp),
                    TextFormField(
                      key: const ValueKey('reserve-count'),
                      initialValue: count,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: l10n.quantity),
                      onChanged: (v) => count = v,
                    ),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: articleId ?? '',
                      decoration: InputDecoration(labelText: l10n.articleLabel),
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(l10n.unassignedArticle),
                        ),
                        for (final article in guard.project.articles)
                          if (article.unit == QuantityUnit.piece)
                            DropdownMenuItem(
                              value: article.id,
                              child: Text(
                                [
                                  article.partNumber,
                                  article.name,
                                ].nonNulls.join(' · '),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                      onChanged: (v) => articleId = optionalText(v!),
                    ),
                  ],
                  save: () {
                    try {
                      final preview = index.addReserves(
                        layout.strip.id,
                        count: int.tryParse(count.trim()) ?? 0,
                        articleId: articleId,
                      );
                      Navigator.pop(context, preview);
                    } catch (e) {
                      refresh(() => error = errorText(e));
                    }
                  },
                ),
          ),
    );
    if (mounted && edit != null) _apply(() => edit);
  }

  Future<void> _renumber(TerminalStripLayout layout) async {
    if (!_ready()) return;
    try {
      final edit = index.renumber(layout.strip.id);
      final changes =
          edit.positions
              .where((c) => index.body(c.componentId).number != c.number)
              .toList();
      if (changes.isEmpty) {
        setState(() => failure = l10n.terminalNumbersUnchanged);
        return;
      }
      final confirm = await showDialog<bool>(
        context: context,
        builder:
            (context) => editorDialog(
              context,
              title: l10n.terminalRenumber,
              children: [
                Text(layout.designation),
                Text(l10n.terminalOrderHint),
                SizedBox(
                  height: 200,
                  child: ListView.builder(
                    itemCount: changes.length,
                    itemBuilder: (_, i) {
                      final c = changes[i];
                      return Text(
                        '${index.body(c.componentId).number} → ${c.number}',
                      );
                    },
                  ),
                ),
              ],
              save: () => Navigator.pop(context, true),
            ),
      );
      if (mounted && confirm == true) _apply(() => edit);
    } catch (error) {
      if (mounted) setState(() => failure = errorText(error));
    }
  }

  Widget _header(TerminalStripLayout? layout) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (layout != null)
        DropdownButtonFormField<String>(
          key: ValueKey(layout.strip.id),
          initialValue: layout.strip.id,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.terminalStripLabel),
          items: [
            for (final s in index.layouts)
              DropdownMenuItem(
                value: s.strip.id,
                child: Text(s.designation, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged:
              (id) => setState(() {
                row = index.layout(id!);
                failure = null;
              }),
        ),
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(l10n.newTerminalStrip),
            onPressed: () => _strip(),
          ),
          if (layout != null) ...[
            TextButton(
              onPressed: () => _strip(layout.strip),
              child: Text(l10n.editTerminalStripDesignation),
            ),
            TextButton(
              key: const ValueKey('add-reserves'),
              onPressed: () => _addReserves(layout),
              child: Text(l10n.terminalAddReserves),
            ),
            TextButton(
              key: const ValueKey('renumber-strip'),
              onPressed: layout.bodies.isEmpty ? null : () => _renumber(layout),
              child: Text(l10n.terminalRenumber),
            ),
          ],
        ],
      ),
      if (layout != null) ...[
        Text(
          l10n.terminalStripStats(
            layout.bodies.length,
            layout.levels.length,
            layout.reserves,
          ),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        Text(
          l10n.terminalBodyWidths(
            decimal(double.parse(layout.knownWidthMm.toStringAsFixed(6))),
            layout.unknownWidths,
          ),
        ),
        if (layout.bodies.isEmpty) Text(l10n.terminalNoBodies),
      ],
    ],
  );

  Widget _contactCounts(TerminalTier tier) {
    final summary = l10n.terminalContactStats(
      tier.occupied,
      tier.contacts.length,
      tier.wireEnds,
    );
    final details = tier.contacts
        .map((c) => l10n.terminalContactCount(c.label, c.wireEnds))
        .join('\n');
    return Tooltip(
      message: details,
      child: TextButton(
        key: ValueKey('terminal-contacts-${tier.function.id}'),
        onPressed:
            () => showDialog<void>(
              context: context,
              builder:
                  (context) => AlertDialog(
                    title: Text(summary),
                    content: SingleChildScrollView(child: Text(details)),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(l10n.close),
                      ),
                    ],
                  ),
            ),
        child: Text(summary),
      ),
    );
  }

  Widget _tier(TerminalBody body, TerminalTier tier) => Padding(
    padding: const EdgeInsets.only(left: 10, bottom: 6),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      children: [
        Text(tier.key, style: Theme.of(context).textTheme.titleSmall),
        DropdownButton<int>(
          key: ValueKey('edit-level-${body.id}-${tier.function.level}'),
          value: tier.function.level,
          items: [
            for (var n = 1; n <= TerminalAssignment.maxLevel; n++)
              if (n == tier.function.level ||
                  !body.levels.any((l) => l.function.level == n))
                DropdownMenuItem(
                  value: n,
                  child: Text(l10n.terminalLevelName(n)),
                ),
          ],
          onChanged:
              (n) => _apply(
                () => index.changeLevel(body.id, tier.function.id, n!),
              ),
        ),
        if (tier.node.signal.isNotEmpty) Text(tier.node.signal),
        if (tier.contacts.isEmpty)
          Text(l10n.terminalNoContacts)
        else
          _contactCounts(tier),
        for (final o in tier.occurrences)
          TextButton(
            onPressed: () {
              if (!_ready()) return;
              Navigator.pop(context);
              app.navigateToDevice(o.sheet.id, o.device.id);
            },
            child: Text(app.resolver.referenceText(o)),
          ),
        IconButton(
          key: ValueKey('place-level-${body.id}-${tier.function.level}'),
          tooltip: l10n.insertOccurrence(tier.key),
          onPressed:
              !app.sheet.type.electrical || app.sheet.locked
                  ? null
                  : () {
                    if (!_ready()) return;
                    if (app.addOccurrence(
                      body.component,
                      functionId: tier.function.id,
                    )) {
                      Navigator.pop(context);
                    } else {
                      setState(() => failure = app.status);
                    }
                  },
          icon: const Icon(Icons.add_location_alt_outlined),
        ),
        if (!tier.inUse && body.levels.length > 1)
          IconButton(
            tooltip: l10n.terminalRemoveLevel,
            icon: const Icon(Icons.remove_circle_outline),
            onPressed:
                () =>
                    _apply(() => index.removeLevel(body.id, tier.function.id)),
          ),
      ],
    ),
  );

  Widget _body(List<TerminalBody> bodies, int i) {
    final body = bodies[i];
    final used = body.levels.map((t) => t.function.level).toSet();
    return Column(
      key: ValueKey(body.id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Text(
              '${i + 1}.  ${body.number}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            IconButton(
              key: ValueKey('earlier-${body.id}'),
              tooltip: l10n.terminalOrderEarlier,
              icon: const Icon(Icons.arrow_upward),
              onPressed:
                  i == 0
                      ? null
                      : () => _apply(
                        () => index.moveBefore(body.id, bodies[i - 1].id),
                      ),
            ),
            IconButton(
              key: ValueKey('later-${body.id}'),
              tooltip: l10n.terminalOrderLater,
              icon: const Icon(Icons.arrow_downward),
              onPressed:
                  i == bodies.length - 1
                      ? null
                      : () => _apply(
                        () => index.moveBefore(
                          body.id,
                          i + 2 < bodies.length ? bodies[i + 2].id : null,
                        ),
                      ),
            ),
            Text(
              [
                body.article?.partNumber,
                body.article?.name ?? l10n.unassignedArticle,
                if (body.widthMm case final w?) l10n.exportWidthMm(decimal(w)),
              ].nonNulls.join(' · '),
            ),
            IconButton(
              tooltip: l10n.terminalEditBody,
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _edit(body),
            ),
            if (used.length < TerminalAssignment.maxLevel)
              ProjectMenuButton<int>(
                controller: app,
                target: body.id,
                key: ValueKey('add-level-${body.id}'),
                tooltip: l10n.terminalAddLevel,
                icon: const Icon(Icons.layers_outlined),
                onSelected:
                    (level) => _apply(() => index.addLevel(body.id, level)),
                itemBuilder:
                    (_) => [
                      for (var n = 1; n <= TerminalAssignment.maxLevel; n++)
                        if (!used.contains(n))
                          PopupMenuItem(
                            value: n,
                            child: Text(l10n.terminalLevelName(n)),
                          ),
                    ],
              ),
            FilterChip(
              key: ValueKey('reserve-${body.id}'),
              label: Text(l10n.terminalInstalledReserve),
              selected: body.assignment.installedReserve,
              onSelected:
                  (value) => _apply(
                    () => index.updateBody(body.id, installedReserve: value),
                  ),
            ),
          ],
        ),
        if (body.assignment.installedReserve &&
            body.levels.any((t) => t.wireEnds != 0))
          Text(
            l10n.terminalReserveWired,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        for (final tier in body.levels) _tier(body, tier),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bodies = row?.bodies ?? const <TerminalBody>[];
    return Dialog(
      child: SizedBox(
        width: 900,
        height: 660,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.terminalStrips,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              if (failure case final message?)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Expanded(
                child: ListView.builder(
                  itemCount: bodies.length + 1,
                  itemBuilder:
                      (_, i) => i == 0 ? _header(row) : _body(bodies, i - 1),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
