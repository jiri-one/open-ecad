// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../l10n/language.dart';
import 'inventory.dart';
import 'structure_fields.dart';

class StructureAreaEditor extends StatelessWidget {
  const StructureAreaEditor(
    this.sheet,
    this.areas,
    this.onChanged, {
    super.key,
  });
  final Sheet sheet;
  final List<StructureArea> areas;
  final ValueChanged<List<StructureArea>> onChanged;

  Future<void> _edit(BuildContext context, [StructureArea? initial]) async {
    final paths = StructureFieldsController(
      initial?.structure ?? const StructureContext.empty(),
    );
    final fields = [
      for (final v in [
        initial?.start.x ?? 0,
        initial?.start.y ?? 0,
        initial?.end.x ?? sheet.width,
        initial?.end.y ?? sheet.height,
      ])
        TextEditingController(text: decimal(v)),
    ];
    String? error;
    Vec2 corner(int i) => Vec2(
      double.tryParse(fields[i].text.replaceAll(',', '.')) ?? double.nan,
      double.tryParse(fields[i + 1].text.replaceAll(',', '.')) ?? double.nan,
    );
    final result = await showDialog<StructureArea>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, set) => editorDialog(
                  ctx,
                  title: l10n.structureAreas,
                  error: error,
                  children: [
                    Text(l10n.areaCoordinates),
                    for (final i in [0, 2])
                      Row(
                        children: [
                          Expanded(
                            child: formField('X${1 + i ~/ 2}', fields[i]),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: formField('Y${1 + i ~/ 2}', fields[i + 1]),
                          ),
                        ],
                      ),
                    StructureFields(controller: paths),
                  ],
                  save: () {
                    final area = StructureArea(
                      id: initial?.id ?? newId('area'),
                      start: corner(0),
                      end: corner(2),
                      structure: paths.value,
                    );
                    if (!area.valid) {
                      set(
                        () =>
                            error = Msg.invalidStructureArea.render(
                              Languages.current,
                            ),
                      );
                      return;
                    }
                    Navigator.pop(ctx, area);
                  },
                ),
          ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      paths.dispose();
      for (final f in fields) {
        f.dispose();
      }
    });
    if (result == null || !context.mounted) return;
    onChanged([
      for (final a in areas) a == initial ? result : a,
      if (initial == null) result,
    ]);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final a in areas)
        ListTile(
          title: Text(
            a.structure.prefix.isEmpty ? l10n.noStructure : a.structure.prefix,
          ),
          subtitle: Text(
            '${decimal(a.start.x)}, ${decimal(a.start.y)} → ${decimal(a.end.x)}, ${decimal(a.end.y)} · ${a.id}',
          ),
          onTap: () => _edit(context, a),
          trailing: IconButton(
            tooltip: l10n.deleteSelection,
            icon: const Icon(Icons.delete_outline),
            onPressed: () => onChanged([...areas]..remove(a)),
          ),
        ),
      TextButton.icon(
        icon: const Icon(Icons.add_box_outlined),
        label: Text(l10n.addStructureArea),
        onPressed:
            areas.length < StructureArea.limit ? () => _edit(context) : null,
      ),
    ],
  );
}

Future<ApplyStructureSuggestions?> confirmStructure(
  BuildContext context,
  EcadProject project,
  Sheet sheet,
) {
  final choices = <(String, StructureAspect), String>{};
  return showDialog(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder: (ctx, set) {
            final rows =
                structureSuggestions(project, sheet, choices: choices).toList();
            final conflict = rows.any((r) => r.conflict);
            return AlertDialog(
              title: Text(l10n.structureAreas),
              content: SizedBox(
                width: 580,
                height: 390,
                child: ListView.builder(
                  itemCount: rows.length + 1,
                  itemBuilder: (_, index) {
                    if (index == 0) {
                      return Text(
                        rows.isEmpty ? l10n.noStructureTargets : l10n.adoptHint,
                      );
                    }
                    final row = rows[index - 1];
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${row.component.reference!.full} → ${row.conflict ? '?' : row.next.full}',
                            style: Theme.of(ctx).textTheme.titleSmall,
                          ),
                          for (final a in row.aspects)
                            if (a.sources
                                    .map(
                                      (s) => a.aspect.label(
                                        s.structure.paths[a.aspect.index],
                                      ),
                                    )
                                    .toSet()
                                    .length >
                                1)
                              DropdownButton<String>(
                                isExpanded: true,
                                itemHeight: null,
                                hint: Text(
                                  Msg.structureAreaConflict.render(
                                    Languages.current,
                                  ),
                                ),
                                value: choices[(row.component.id, a.aspect)],
                                items: [
                                  for (final s in a.sources)
                                    DropdownMenuItem(
                                      value: s.id,
                                      child: Text(
                                        '${a.aspect.label(s.structure.paths[a.aspect.index])} · ${s.id}',
                                      ),
                                    ),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    set(
                                      () =>
                                          choices[(
                                                row.component.id,
                                                a.aspect,
                                              )] =
                                              v,
                                    );
                                  }
                                },
                              )
                            else
                              Text(
                                '${a.path.isEmpty ? '${a.aspect.sign}∅' : a.aspect.label(a.path)} · ${a.manual
                                    ? l10n.areaManualSource
                                    : a.sources.isEmpty
                                    ? l10n.frameSheetStructure
                                    : a.sources.map((s) => s.id).join(', ')}',
                              ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed:
                      conflict || rows.isEmpty
                          ? null
                          : () => Navigator.pop(
                            ctx,
                            ApplyStructureSuggestions(sheet.id, choices),
                          ),
                  child: Text(l10n.applyAndSaveSheet),
                ),
              ],
            );
          },
        ),
  );
}
