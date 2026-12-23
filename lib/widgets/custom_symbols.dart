// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import 'frame_settings_draft.dart';
import '../app/theme.dart';
import '../editor/schematic_canvas.dart';
import '../l10n/language.dart';
import '../services/library_files.dart';
import 'inventory.dart';

Future<void> showCustomSymbols(
  BuildContext context,
  EditorController app, {
  bool create = false,
  CustomSymbol? definition,
}) {
  return showDocumentEditorDialog(
    context,
    app,
    (guard) => _Symbols(guard, create, definition),
  );
}

class _Symbols extends StatefulWidget {
  const _Symbols(this.guard, this.create, this.definition);
  final bool create;
  final CustomSymbol? definition;
  final FrameEditGuard guard;
  @override
  State<_Symbols> createState() => _SymbolsState();
}

class _SymbolsState extends State<_Symbols> {
  @override
  void initState() {
    super.initState();
    if (widget.create || widget.definition != null) edit(widget.definition);
  }

  EditorController get app => widget.guard.app;
  EcadProject get project => widget.guard.project;
  CustomSymbol? candidate, editing;
  var editor = false;
  var drawing = definitionFor(DeviceKind.coil);
  String name = '', groupName = '';
  late final groups = symbolLibraries(project.customSymbols).entries.toList();
  int scale = 1;
  var ids = <String>[], labels = <String>[];
  final selected = <String>{};
  final mapping = <String, String>{};
  LocalizedText? error;
  bool get current => widget.guard.current;
  void reset() {
    setState(() {
      candidate = null;
      editor = false;
      error = null;
    });
  }

  void chooseDrawing(SymbolDefinition value) {
    drawing = value;
    ids = [for (final p in drawing.ports) p.id];
    labels = [for (final p in drawing.ports) p.label];
  }

  void edit(CustomSymbol? symbol, {bool copy = false}) {
    setState(() {
      editor = true;
      candidate = null;
      error = null;
      editing = copy ? null : symbol;
      copyBuiltin = false;
      chooseDrawing(symbol?.drawing ?? definitionFor(DeviceKind.coil));
      scale = symbol?.scale ?? 1;
      groupName = symbol?.library ?? '';
      name = copy ? '${symbol!.name} 2' : symbol?.name ?? '';
    });
  }

  void compare(CustomSymbol next) {
    final local = project.symbolConflict(next);
    setState(() {
      candidate = next;
      mapping.clear();
      selected
        ..clear()
        ..addAll(
          project
              .symbolUses(key: local?.key ?? next.key, builtin: copySource)
              .map((u) => u.device.id),
        );
      error = null;
    });
  }

  DeviceKind? get copySource =>
      editor && editing == null && copyBuiltin ? drawing.kind : null;
  var copyBuiltin = false;

  void review() {
    if (!current) {
      setState(() => error = () => l10n.commandTargetChanged);
      return;
    }
    try {
      final pins = [
        for (final (i, p) in drawing.ports.indexed)
          PortDefinition(
            id: ids[i].trim(),
            label: labels[i].trim(),
            position: p.position,
            direction: p.direction,
          ),
      ];
      final symbol = CustomSymbol(
        key: editing?.key ?? newId('symbol'),
        name: name.trim(),
        library: groupName.trim(),
        revision: (editing?.revision ?? 0) + 1,
        scale: scale,
        drawing: SymbolDefinition(
          kind: drawing.kind,
          category: drawing.category,
          prefix: drawing.prefix,
          poles: drawing.poles,
          width: drawing.width,
          height: drawing.height,
          graphics: drawing.graphics,
          ports: pins,
        ),
      );
      compare(symbol);
    } on EcadException catch (e) {
      setState(() => error = () => e.message);
    }
  }

  void commit(List<EcadCommand> Function() build) {
    if (!current) {
      setState(() => error = () => l10n.replacementStale);
      return;
    }
    try {
      final commands = build();
      if (commands.isEmpty ||
          app.executeEdit(
            commands,
            () => l10n.projectSymbols,
            expectedRevision: project.revision,
          )) {
        Navigator.pop(context);
      } else {
        setState(() => error = app.statusText);
      }
    } on EcadException catch (e) {
      setState(() => error = () => e.message);
    }
  }

  void place(CustomSymbol s) {
    if (!current) {
      setState(() => error = () => l10n.replacementStale);
      return;
    }
    Navigator.pop(context);
    app.setMode(CanvasMode.place, kind: s.kind, snapshot: s);
  }

  Future<void> file({
    bool save = false,
    MapEntry<String, List<CustomSymbol>>? group,
  }) async {
    try {
      if (save) {
        await saveLibrary(
          group == null || group.key.isEmpty ? project.name : group.key,
          'oecadsymbols',
          CustomSymbol.encode(group?.value ?? groups.expand((g) => g.value)),
        );
        return;
      }
      final source = await readLibrary(l10n.symbolLibraryFile, 'oecadsymbols');
      if (source == null || !mounted) return;
      final symbols = CustomSymbol.decode(source);
      final item =
          symbols.length == 1
              ? symbols.single
              : await showDialog<CustomSymbol>(
                context: context,
                builder:
                    (context) => SimpleDialog(
                      title: Text(l10n.symbolLibraryFile),
                      children: [
                        for (final s in symbols)
                          SimpleDialogOption(
                            onPressed: () => Navigator.pop(context, s),
                            child: Text(summary(s)),
                          ),
                      ],
                    ),
              );
      if (item != null && mounted) compare(item);
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              error = () => e is EcadException ? e.message : l10n.libraryFailed,
        );
      }
    }
  }

  String summary(CustomSymbol s) =>
      '${s.library.isEmpty ? '' : '${s.library} / '}${s.name} · ${l10n.symbolRevision(localDecimal(s.revision.toString()))} · ${s.scale}× · ${s.drawing.label}';
  Widget icon(String text, IconData icon, VoidCallback? action) =>
      IconButton(tooltip: text, icon: Icon(icon, size: 19), onPressed: action);
  Widget preview(SymbolDefinition d) => SymbolPreview(
    kind: d.kind,
    snapshot: d.snapshot,
    palette: EcadColors.of(context).canvasPalette,
    size: 56,
  );

  List<Widget> get library => [
    Wrap(
      children: [
        FilledButton.tonal(
          onPressed: () => edit(null),
          child: Text(l10n.newProjectSymbol),
        ),
        icon(l10n.libraryLoad, Icons.file_open_outlined, () => file()),
        icon(
          l10n.librarySave,
          Icons.save_alt,
          project.customSymbols.isEmpty ? null : () => file(save: true),
        ),
      ],
    ),
    Text(l10n.symbolManageHint),
    for (final (index, group) in groups.indexed) ...[
      if (groups.length > 1 || group.key.isNotEmpty)
        Row(
          children: [
            Expanded(
              child: Text(
                group.key.isEmpty ? l10n.libraryDefault : group.key,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            icon(
              l10n.librarySave,
              Icons.save_alt,
              () => file(save: true, group: group),
            ),
            icon(
              l10n.libraryEarlier,
              Icons.arrow_upward,
              index == 0
                  ? null
                  : () =>
                      commit(() => [MoveSymbolLibrary(group.key, index - 1)]),
            ),
            icon(
              l10n.libraryLater,
              Icons.arrow_downward,
              index + 1 == groups.length
                  ? null
                  : () =>
                      commit(() => [MoveSymbolLibrary(group.key, index + 1)]),
            ),
          ],
        ),
      for (final (i, s) in group.value.indexed)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: preview(s.definition),
          title: Text(summary(s)),
          onTap: () => edit(s),
          subtitle: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton.icon(
                onPressed: () => edit(s),
                icon: const Icon(Icons.edit_outlined, size: 19),
                label: Text(l10n.editProjectSymbol),
              ),
              icon(l10n.symbolPlace, Icons.add, () => place(s)),
              icon(l10n.libraryChanges, Icons.sync, () => compare(s)),
              icon(l10n.symbolFork, Icons.copy, () => edit(s, copy: true)),
              icon(
                l10n.libraryEarlier,
                Icons.arrow_upward,
                i == 0 ? null : () => commit(() => [MoveSymbol(s.key, i - 1)]),
              ),
              icon(
                l10n.libraryLater,
                Icons.arrow_downward,
                i + 1 == group.value.length
                    ? null
                    : () => commit(() => [MoveSymbol(s.key, i + 1)]),
              ),
              icon(l10n.libraryRemove, Icons.delete_outline, () async {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder:
                      (context) => AlertDialog(
                        title: Text(s.name),
                        content: Text(l10n.symbolDeletedHint),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: Text(l10n.cancel),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(l10n.libraryRemove),
                          ),
                        ],
                      ),
                );
                if (confirmed == true && mounted) {
                  commit(() => [RemoveSymbol(s.key)]);
                }
              }),
            ],
          ),
        ),
    ],
  ];

  List<Widget> get fields => [
    TextFormField(
      initialValue: name,
      autofocus: true,
      decoration: InputDecoration(labelText: l10n.name),
      onChanged: (v) => name = v,
    ),
    TextFormField(
      initialValue: groupName,
      decoration: InputDecoration(
        labelText: l10n.libraryName,
        hintText: l10n.libraryDefault,
      ),
      onChanged: (v) => groupName = v,
    ),
    Row(
      children: [
        preview(drawing),
        Expanded(
          child: DropdownButton<DeviceKind>(
            isExpanded: true,
            value: drawing.kind,
            items: [
              for (final d in SymbolCatalog.definitions)
                if (!d.isLogical && d.kind != DeviceKind.terminal)
                  DropdownMenuItem(
                    value: d.kind,
                    child: Text(d.label, overflow: TextOverflow.ellipsis),
                  ),
            ],
            onChanged: (v) => setState(() => chooseDrawing(definitionFor(v!))),
          ),
        ),
      ],
    ),
    Row(
      children: [
        Text(l10n.symbolScale),
        const Spacer(),
        DropdownButton<int>(
          value: scale,
          items: [
            for (var i = 1; i <= 10; i++)
              DropdownMenuItem(value: i, child: Text('$i×')),
          ],
          onChanged: (v) => setState(() => scale = v!),
        ),
      ],
    ),
    for (final (i, p) in drawing.ports.indexed)
      Row(
        key: ValueKey(p),
        children: [
          Expanded(
            child: TextFormField(
              initialValue: ids[i],
              decoration: InputDecoration(labelText: l10n.symbolPinKey),
              onChanged: (v) => ids[i] = v,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextFormField(
              initialValue: labels[i],
              decoration: InputDecoration(labelText: l10n.symbolPinLabel),
              onChanged: (v) => labels[i] = v,
            ),
          ),
        ],
      ),
    if (editing == null)
      CheckboxListTile(
        value: copyBuiltin,
        title: Text(l10n.copyIecUses),
        onChanged: (v) => setState(() => copyBuiltin = v!),
      ),
  ];

  String ports(SymbolDefinition d) =>
      d.ports.map((p) => '${p.id} (${p.label})').join(' · ');
  List<Widget> comparison(CustomSymbol next, CustomSymbol? local) {
    final uses =
        project
            .symbolUses(key: local?.key ?? next.key, builtin: copySource)
            .toList();
    final removed = {
      for (final use in uses)
        if (use.snapshot != null)
          for (final p in use.device.symbolDrawing.ports)
            if (next.definition.portById(p.id) == null) p.id,
    };
    return [
      for (final (label, s) in [
        if (local != null) (l10n.libraryLocal, local),
        (l10n.libraryIncoming, next),
      ])
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: preview(s.definition),
          title: Text('$label · ${summary(s)}'),
          subtitle: Text(ports(s.definition)),
        ),
      if (removed.isNotEmpty) Text(l10n.symbolPinMappingHint),
      for (final id in removed)
        Row(
          children: [
            Expanded(child: Text(l10n.symbolPinRoute(id))),
            DropdownButton<String>(
              value: mapping[id] ?? '',
              items: [
                const DropdownMenuItem(value: '', child: Text('—')),
                for (final p in next.definition.ports)
                  DropdownMenuItem(value: p.id, child: Text(p.id)),
              ],
              onChanged:
                  (v) => setState(() {
                    error = null;
                    if (v == '') {
                      mapping.remove(id);
                    } else {
                      mapping[id] = v!;
                    }
                  }),
            ),
          ],
        ),
      if (uses.isNotEmpty) Text(l10n.symbolUpdateHint),
      for (final u in uses)
        CheckboxListTile(
          value: selected.contains(u.device.id),
          onChanged:
              (v) => setState(() {
                error = null;
                if (v!) {
                  selected.add(u.device.id);
                } else {
                  selected.remove(u.device.id);
                }
              }),
          title: Text(
            '${u.page.number} · ${u.page.name} · ${app.resolver.fullDesignation(project.componentById(u.device.componentId)!)}',
          ),
          subtitle: Text(
            u.snapshot == null
                ? u.device.symbolDrawing.label
                : summary(u.snapshot!),
          ),
          secondary: u.page.locked ? const Icon(Icons.lock) : null,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final next = candidate;
    final local = next == null ? null : project.symbolConflict(next);
    final clash = local != null && !next!.same(local) && editing == null;
    return AlertDialog(
      title: Text(
        next != null
            ? l10n.symbolUpdateTitle
            : editor
            ? l10n.editProjectSymbol
            : l10n.projectSymbols,
      ),
      content: SizedBox(
        width: 610,
        height: 450,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey((editor, next)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children:
                      next != null
                          ? comparison(next, local)
                          : editor
                          ? fields
                          : library,
                ),
              ),
            ),
            if (error case final message?)
              Text(
                message(),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (next != null && editor) {
              setState(() {
                candidate = null;
                error = null;
              });
            } else if (next != null || editor) {
              reset();
            } else {
              Navigator.pop(context);
            }
          },
          child: Text(
            clash
                ? l10n.symbolKeepLocal
                : editor || next != null
                ? l10n.cancel
                : l10n.close,
          ),
        ),
        if (next != null) ...[
          if (clash)
            TextButton(
              onPressed: () => edit(next, copy: true),
              child: Text(l10n.symbolFork),
            ),
          if (!editor && local == null)
            TextButton(
              onPressed: () => place(next),
              child: Text(l10n.symbolPlace),
            ),
          FilledButton(
            onPressed:
                () => commit(
                  () => symbolUpdate(
                    project,
                    next,
                    selected: selected,
                    ports: mapping,
                    copyFrom: copySource,
                    conflict: LibraryConflict.replace,
                  ),
                ),
            child: Text(clash ? l10n.symbolUseLibrary : l10n.apply),
          ),
        ] else if (editor)
          FilledButton(onPressed: review, child: Text(l10n.libraryChanges)),
      ],
    );
  }
}
