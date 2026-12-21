// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'linked_blocks.dart' show reviewDrawingChanges;

Widget layerPicker(
  List<DrawingLayer> layers,
  String value,
  ValueChanged<String> changed, {
  bool active = false,
}) => DropdownButtonFormField<String>(
  key: ValueKey((active, value)),
  initialValue: value,
  isExpanded: true,
  decoration: InputDecoration(
    labelText: active ? l10n.activeDrawingLayer : l10n.drawingLayer,
  ),
  items: [
    DropdownMenuItem(value: '', child: Text(l10n.baseDrawingLayer)),
    for (final l in layers)
      if (l.editable)
        DropdownMenuItem(
          value: l.id,
          child: Text(l.name, overflow: TextOverflow.ellipsis),
        ),
  ],
  onChanged: (id) => changed(id!),
);

Widget patternPicker(
  StrokePattern? value,
  ValueChanged<StrokePattern?> changed, {
  required bool allowInherit,
  bool enabled = true,
}) => DropdownButtonFormField<int>(
  initialValue: value?.index ?? -1,
  isExpanded: true,
  decoration: InputDecoration(labelText: l10n.linePattern),
  items: [
    if (allowInherit || value == null)
      DropdownMenuItem(
        value: -1,
        child: Text(allowInherit ? l10n.ownPattern : l10n.customPattern),
      ),
    for (final p in StrokePattern.values)
      DropdownMenuItem(
        value: p.index,
        child: Text(switch (p) {
          StrokePattern.solid => l10n.patternSolid,
          StrokePattern.dashed => l10n.patternDash,
          StrokePattern.dotted => l10n.patternDot,
          StrokePattern.dashDot => l10n.patternDashDot,
        }),
      ),
  ],
  onChanged:
      !enabled
          ? null
          : (i) => changed(i == -1 ? null : StrokePattern.values[i!]),
);

Future<void> showDrawingLayers(
  BuildContext context,
  EditorController controller,
) async {
  final sheet = controller.sheet;
  final prefix = translations(controller.project.documentLanguage).drawingLayer;
  final layers = [...sheet.drawingLayers];
  var active = sheet.activeLayerId;
  final accepted = await showDialog<bool>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, refresh) {
            Future<void> edit([DrawingLayer? old]) async {
              final names = {
                for (final l in layers)
                  if (l != old) l.name.toLowerCase(),
                l10n.baseDrawingLayer.toLowerCase(),
              };
              var serial = 1;
              while (names.contains('$prefix $serial'.toLowerCase())) {
                serial++;
              }
              final layer = await showDialog<DrawingLayer>(
                context: context,
                builder:
                    (_) => _LayerEditor(
                      layer:
                          old ??
                          DrawingLayer(
                            id: newId('layer'),
                            name: '$prefix $serial',
                          ),
                      names: names,
                      creating: old == null,
                    ),
              );
              if (layer == null || !context.mounted) return;
              refresh(() {
                if (old == null) {
                  layers.add(layer);
                  if (layer.editable) active = layer.id;
                } else {
                  layers[layers.indexOf(old)] = layer;
                }
                if (active == layer.id && !layer.editable) active = '';
              });
            }

            return AlertDialog(
              title: Text(l10n.drawingLayers),
              content: SizedBox(
                width: 520,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      layerPicker(
                        layers,
                        active,
                        (id) => refresh(() => active = id),
                        active: true,
                      ),
                      const SizedBox(height: 12),
                      for (final (i, layer) in layers.indexed)
                        Row(
                          children: [
                            Icon(
                              !layer.visible
                                  ? Icons.visibility_off_outlined
                                  : layer.locked
                                  ? Icons.lock_outline
                                  : Icons.layers_outlined,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                layer.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (!layer.printable)
                              const Icon(
                                Icons.print_disabled_outlined,
                                size: 18,
                              ),
                            IconButton(
                              tooltip: l10n.up,
                              onPressed:
                                  i == 0 || layer.locked || layers[i - 1].locked
                                      ? null
                                      : () => refresh(
                                        () => layers.insert(
                                          i - 1,
                                          layers.removeAt(i),
                                        ),
                                      ),
                              icon: const Icon(Icons.arrow_upward),
                            ),
                            IconButton(
                              tooltip: l10n.down,
                              onPressed:
                                  i + 1 == layers.length ||
                                          layer.locked ||
                                          layers[i + 1].locked
                                      ? null
                                      : () => refresh(
                                        () => layers.insert(
                                          i + 1,
                                          layers.removeAt(i),
                                        ),
                                      ),
                              icon: const Icon(Icons.arrow_downward),
                            ),
                            IconButton(
                              tooltip: l10n.editDrawingLayer,
                              onPressed: () => edit(layer),
                              icon: const Icon(Icons.edit_outlined),
                            ),
                            IconButton(
                              tooltip: l10n.removeDrawingLayer,
                              onPressed:
                                  !layer.editable ||
                                          !sheet.canEditLayer(layer.id) &&
                                              sheet.drawingLayer(layer.id) !=
                                                  null
                                      ? null
                                      : () => refresh(() {
                                        layers.removeAt(i);
                                        if (active == layer.id) active = '';
                                      }),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed:
                            layers.length < DrawingLayer.maxLayers
                                ? () => edit()
                                : null,
                        icon: const Icon(Icons.add),
                        label: Text(l10n.newDrawingLayer),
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
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(l10n.apply),
                ),
              ],
            );
          },
        ),
  );
  if (accepted == true && context.mounted) {
    controller.applyDrawingLayers(
      sheet,
      layers,
      active,
      review: reviewDrawingChanges(context, controller),
    );
  }
}

class _LayerEditor extends StatefulWidget {
  const _LayerEditor({
    required this.layer,
    required this.names,
    required this.creating,
  });
  final DrawingLayer layer;
  final Set<String> names;
  final bool creating;
  @override
  State<_LayerEditor> createState() => _LayerEditorState();
}

class _LayerEditorState extends State<_LayerEditor> {
  late final l = widget.layer;
  late String name = l.name,
      colour = l.colour ?? '',
      width = l.lineWidth == null ? '' : localDecimal('${l.lineWidth}');
  late bool visible = l.visible,
      locked = l.locked,
      printable = l.printable,
      bold = l.bold;
  late StrokePattern? pattern = l.pattern;
  bool invalid = false;
  bool get protected => l.locked && locked;

  void save() {
    try {
      final result = DrawingLayer(
        id: l.id,
        name: name.trim(),
        colour: colour.trim().isEmpty ? null : colour.trim(),
        lineWidth: width.trim().isEmpty ? null : parseDecimal(width),
        bold: bold,
        pattern: pattern,
        visible: visible,
        locked: locked,
        printable: printable,
      );
      if (result.valid && !widget.names.contains(result.name.toLowerCase())) {
        Navigator.pop(context, result);
        return;
      }
    } on FormatException {
      setState(() => invalid = true);
      return;
    }
    setState(() => invalid = true);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.creating ? l10n.newDrawingLayer : l10n.editDrawingLayer),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              enabled: !protected,
              autofocus: true,
              initialValue: name,
              decoration: InputDecoration(labelText: l10n.name),
              onChanged: (v) => name = v,
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(l10n.layerLocked),
              value: locked,
              onChanged: (v) => setState(() => locked = v!),
            ),
            for (final (label, value, change)
                in <(String, bool, ValueChanged<bool>)>[
                  (l10n.layerVisible, visible, (v) => visible = v),
                  (l10n.layerPrint, printable, (v) => printable = v),
                  (l10n.bold, bold, (v) => bold = v),
                ])
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(label),
                value: value,
                onChanged: protected ? null : (v) => setState(() => change(v!)),
              ),
            Text(l10n.layerStyleHint),
            const SizedBox(height: 12),
            TextFormField(
              enabled: !protected,
              initialValue: colour,
              decoration: InputDecoration(
                labelText: l10n.colour,
                hintText: '#17212B',
              ),
              onChanged: (v) => colour = v,
            ),
            const SizedBox(height: 12),
            TextFormField(
              enabled: !protected,
              initialValue: width,
              decoration: InputDecoration(labelText: l10n.lineWidth),
              onChanged: (v) => width = v,
            ),
            const SizedBox(height: 12),
            patternPicker(
              pattern,
              (v) => pattern = v,
              allowInherit: true,
              enabled: !protected,
            ),
            if (invalid)
              Text(
                Msg.invalidDrawingLayer.render(),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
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
      FilledButton(onPressed: save, child: Text(l10n.apply)),
    ],
  );
}
