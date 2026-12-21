// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../l10n/language.dart';
import 'article_details.dart';
import 'frame_settings_draft.dart';
import 'occurrence_dialog.dart';

String _label(FunctionPlacement? placement) => switch (placement) {
  null => l10n.withoutWiringImage,
  FunctionPlacement.missing => l10n.missingDrawing,
  FunctionPlacement.referenceOnly => l10n.onlyReferences,
  FunctionPlacement.draftOnly => l10n.onlyDrafts,
  FunctionPlacement.wired => l10n.wiringOccurrence,
  FunctionPlacement.template => l10n.unusedFunctionTemplate,
};

typedef FunctionRows = Map<FunctionPlacement?, List<FunctionEntry>>;

Future<FunctionRows?> prepareFunctionRows(
  ProjectResolver resolver, {
  required bool includeReserves,
  required bool Function() active,
}) async {
  final rows = <FunctionPlacement?, List<FunctionEntry>>{null: []};
  final clock = Stopwatch()..start();
  var count = 0;
  for (final entry in resolver.unplacedFunctionSteps(
    includeReserves: includeReserves,
  )) {
    if (entry != null) {
      rows[null]!.add(entry);
      if (entry.placement != FunctionPlacement.template) {
        (rows[entry.placement] ??= []).add(entry);
      }
    }
    if (++count < 8192 && clock.elapsedMicroseconds < 2500) continue;
    await Future<void>.delayed(const Duration(milliseconds: 1));
    if (!active()) return null;
    count = 0;
    clock.reset();
  }
  return active() ? rows : null;
}

Future<void> showUnplacedFunctions(
  BuildContext context,
  EditorController app,
) async {
  final guard = FrameEditGuard(app);
  final sheetId = app.activeSheetId;
  final resolver = app.resolver;
  FunctionPlacement? filter;
  var reserves = false;
  final cache = <bool, FunctionRows>{};
  var generation = 0;
  Future<FunctionRows?>? pending;
  final selection = await showDialog<FunctionEntry>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, change) {
            final route = ModalRoute.of(context);
            final request = generation, mode = reserves;
            bool active() =>
                request == generation &&
                context.mounted &&
                route?.isActive == true &&
                guard.current;
            Future<FunctionRows?> load() async {
              final rows = await prepareFunctionRows(
                resolver,
                includeReserves: mode,
                active: active,
              );
              if (rows == null || !active()) return null;
              return cache[mode] = rows;
            }

            final ready = cache[mode];
            return AlertDialog(
              title: Text(l10n.unplacedFunctions),
              content: SizedBox(
                width: 560,
                height: 480,
                child: Column(
                  children: [
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: filter?.name ?? '',
                      items: [
                        for (final f in [
                          null,
                          FunctionPlacement.missing,
                          FunctionPlacement.referenceOnly,
                          FunctionPlacement.draftOnly,
                        ])
                          DropdownMenuItem(
                            value: f?.name ?? '',
                            child: Text(_label(f)),
                          ),
                      ],
                      onChanged:
                          (name) => change(
                            () =>
                                filter =
                                    name == null || name.isEmpty
                                        ? null
                                        : FunctionPlacement.values.byName(name),
                          ),
                    ),
                    CheckboxListTile(
                      value: reserves,
                      title: Text(l10n.showTemplatesAndSpares),
                      onChanged:
                          (v) => change(() {
                            generation++;
                            reserves = v!;
                            pending = null;
                          }),
                    ),
                    Expanded(
                      child: FutureBuilder<FunctionRows?>(
                        key: ValueKey(mode),
                        initialData: ready,
                        future:
                            ready == null && guard.current
                                ? pending ??= load()
                                : null,
                        builder: (context, snapshot) {
                          if (!guard.current) {
                            return Text(FrameEditGuard.staleMessage);
                          }
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          if (snapshot.hasError) {
                            return Text(errorText(snapshot.error!));
                          }
                          if (!snapshot.hasData) {
                            return Text(FrameEditGuard.staleMessage);
                          }
                          final rows =
                              snapshot.data![filter] ?? const <FunctionEntry>[];
                          return rows.isEmpty
                              ? Center(child: Text(l10n.noUnplacedFunctions))
                              : ListView.builder(
                                itemCount: rows.length,
                                itemBuilder: (context, index) {
                                  final row = rows[index];
                                  final c = row.component, f = row.function;
                                  final name =
                                      f?.name ??
                                      definitionFor(row.template!.kind).label;
                                  final pins =
                                      f == null
                                          ? row.template!.terminals
                                          : [
                                            for (final id in f.terminalIds)
                                              c.electrical!
                                                  .terminalById(id)!
                                                  .designation,
                                          ];
                                  return ListTile(
                                    key:
                                        f == null
                                            ? null
                                            : ValueKey('unplaced-${f.id}'),
                                    title: Text(
                                      '${resolver.fullDesignation(c)} · $name',
                                    ),
                                    subtitle: Text(
                                      [
                                        _label(row.placement),
                                        if (row.reserve) l10n.spareUsage,
                                        if (f != null) f.id,
                                        if (pins.isNotEmpty) pins.join(', '),
                                      ].join(' · '),
                                    ),
                                    enabled: !row.reserve,
                                    onTap: () => Navigator.pop(context, row),
                                  );
                                },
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
                  child: Text(l10n.close),
                ),
              ],
            );
          },
        ),
  );
  if (selection == null || !context.mounted) return;
  if (!guard.current || sheetId != app.activeSheetId) {
    app.reportLocalized(() => FrameEditGuard.staleMessage);
    return;
  }
  final component = selection.component;
  if (selection.template != null) {
    await assignArticle(
      context,
      app,
      resolver.articles[component.articleId],
      component: component,
    );
  } else if (!electricalSheet(app.sheet)) {
    app.reportLocalized(() => l10n.openAnElectricalSheetFirst);
  } else {
    await showOccurrenceDialog(
      context,
      app,
      component: component,
      functionId: selection.function!.id,
    );
  }
}
