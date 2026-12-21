// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../app/theme.dart';
import '../editor/schematic_canvas.dart';
import '../l10n/language.dart';
import 'inventory.dart';
import 'symbol_search.dart';

class ReplaceSymbolButton extends StatelessWidget {
  const ReplaceSymbolButton({
    super.key,
    required this.controller,
    required this.devices,
    this.beforeOpen,
  });

  final EditorController controller;
  final List<Device> devices;
  final bool Function()? beforeOpen;

  @override
  Widget build(BuildContext context) {
    final ids = devices.map((d) => d.id).toList();
    final choices = symbolReplacements(
      controller.sheet,
      ids,
      project: controller.project,
    );
    if (choices.isEmpty) return const SizedBox.shrink();
    return OutlinedButton(
      onPressed: () {
        if (beforeOpen?.call() == false) return;
        _chooseReplacement(context, controller, ids, choices);
      },
      child: Text(l10n.replaceSymbols),
    );
  }
}

Future<void> _chooseReplacement(
  BuildContext context,
  EditorController app,
  List<String> ids,
  List<SymbolDefinition> choices,
) {
  final project = app.project;
  final sheetId = app.activeSheetId;
  final selection = app.selectedIds.toSet();
  var query = '';
  SymbolDefinition? target;
  var changeFunction = false;
  SymbolReplacementPreview? preview;
  LocalizedText? error;
  void prepare() {
    preview = null;
    error = null;
    if (target == null) return;
    try {
      preview = SymbolReplacementPreview(
        project,
        sheetId,
        ids,
        target!.kind,
        snapshot: target!.snapshot,
        changeFunction: changeFunction,
      );
    } on EcadException catch (e) {
      error = () => e.message;
    }
  }

  return showDocumentEditorDialog(
    context,
    app,
    (generation) => StatefulBuilder(
      builder: (context, setState) {
        final matches = searchSymbols(choices, query).toList();
        void apply() {
          if (!app.isDocumentCurrent(generation) ||
              !identical(app.project, project) ||
              app.activeSheetId != sheetId ||
              !setEquals(app.selectedIds, selection)) {
            setState(() => error = () => l10n.replacementStale);
            return;
          }
          final ok = app.executeEdit(
            preview!.commands,
            () => l10n.symbolReplaced,
            expectedRevision: project.revision,
          );
          if (ok) {
            Navigator.pop(context);
          } else {
            setState(() => error = app.statusText);
          }
        }

        return AlertDialog(
          title: Text(l10n.chooseReplacement),
          content: SizedBox(
            width: 510,
            height: 470,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.preserveSymbolPins),
                const SizedBox(height: 12),
                TextField(
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: l10n.findSymbol,
                    prefixIcon: const Icon(Icons.search),
                  ),
                  onChanged:
                      (value) => setState(() {
                        query = value;
                        target = null;
                        changeFunction = false;
                        prepare();
                      }),
                ),
                Expanded(
                  child:
                      matches.isEmpty
                          ? Center(child: Text(l10n.noMatchingSymbol))
                          : ListView.builder(
                            key: ValueKey(query),
                            itemCount: matches.length,
                            itemBuilder: (context, index) {
                              final d = matches[index];
                              return ListTile(
                                key:
                                    d.snapshot == null
                                        ? ValueKey(d.kind)
                                        : ValueKey(d.key),
                                leading: SymbolPreview(
                                  kind: d.kind,
                                  snapshot: d.snapshot,
                                  palette: EcadColors.of(context).canvasPalette,
                                  size: 36,
                                ),
                                title: Text(d.label),
                                subtitle: Text(
                                  '${d.function.text.render()} · ${l10n.connectionPointCount(d.ports.length)}',
                                ),
                                selected: target == d,
                                trailing:
                                    target == d
                                        ? const Icon(Icons.check)
                                        : null,
                                onTap:
                                    () => setState(() {
                                      target = d;
                                      prepare();
                                    }),
                              );
                            },
                          ),
                ),
                if (target != null) ...[
                  CheckboxListTile(
                    dense: true,
                    value: changeFunction,
                    title: Text(l10n.changeFunctionType),
                    onChanged:
                        (v) => setState(() {
                          changeFunction = v!;
                          prepare();
                        }),
                  ),
                  if (changeFunction) Text(l10n.functionTypeHint),
                  if (preview case final plan?) ...[
                    Text(l10n.previewPinMapping),
                    Flexible(
                      child: ListView.builder(
                        itemCount: plan.mappings.length,
                        itemBuilder: (context, index) {
                          final item = plan.mappings[index], d = item.device;
                          final model =
                              project.componentById(d.componentId)!.electrical!;
                          final symbol = d.symbol as BuiltinSymbolSpec;
                          final function = model.functionById(d.functionId)!;
                          return Text(
                            [
                              fullPageDesignation(item.sheet),
                              d.id,
                              '${d.symbolDrawing.label} → ${target!.label}',
                              if (plan.functionChanges[d.functionId]
                                  case final next?)
                                l10n.functionTypePreview(
                                  function.name == next.name
                                      ? function.name
                                      : '${function.name} → ${next.name}',
                                  function.functionKind?.text.render() ??
                                      l10n.genericBlock,
                                  next.functionKind!.text.render(),
                                ),
                              for (final e in item.ports.entries)
                                '${e.key} → ${e.value} (${model.terminalById(symbol.bindings[e.key]!)!.designation})',
                            ].join(' · '),
                          );
                        },
                      ),
                    ),
                  ],
                ],
                if (error case final message?)
                  Text(
                    message(),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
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
            FilledButton(
              onPressed: preview == null ? null : apply,
              child: Text(l10n.replaceSelected),
            ),
          ],
        );
      },
    ),
  );
}
