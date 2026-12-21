// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../l10n/language.dart';

Future<Map<String, String>?> mapProperties(
  BuildContext context,
  PropertyTransfer transfer,
) {
  final choices = {
    for (final s in transfer.conflicts) s.id: '',
    for (final layer in transfer.layerConflicts) transfer.layerKey(layer): '',
  };
  String layerLabel(DrawingLayer layer) => [
    layer.name,
    '${l10n.layerVisible} ${layer.visible ? "✓" : "×"}',
    '${l10n.layerPrint} ${layer.printable ? "✓" : "×"}',
    '${l10n.layerLocked} ${layer.locked ? "✓" : "×"}',
  ].join(' · ');
  String? error;
  return showDialog(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, set) => AlertDialog(
                title: Text(l10n.propertyMap),
                content: SizedBox(
                  width: 500,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final s in transfer.conflicts)
                          DropdownButtonFormField<String>(
                            decoration: InputDecoration(
                              labelText: '${s.name} · ${s.key}',
                            ),
                            initialValue: '',
                            isExpanded: true,
                            itemHeight: null,
                            items: [
                              DropdownMenuItem(
                                value: '',
                                child: Text(l10n.propertyMapNew),
                              ),
                              for (final other in transfer.alternatives(s))
                                DropdownMenuItem(
                                  value: other.id,
                                  child: Text('${other.name} · ${other.key}'),
                                ),
                            ],
                            onChanged: (v) => choices[s.id] = v ?? '',
                          ),
                        for (final layer in transfer.layerConflicts) ...[
                          Text(l10n.captionLayerConflict(layerLabel(layer))),
                          if (transfer.destinationLayer(layer)
                              case final destination?)
                            Text(
                              l10n.captionLayerTarget(layerLabel(destination)),
                            ),
                          DropdownButtonFormField<String>(
                            initialValue: '',
                            isExpanded: true,
                            itemHeight: null,
                            items: [
                              DropdownMenuItem(
                                value: '',
                                child: Text(l10n.captionNewLayer),
                              ),
                              for (final other in transfer.layerChoices(layer))
                                DropdownMenuItem(
                                  value: other.id,
                                  child: Text(layerLabel(other)),
                                ),
                            ],
                            onChanged:
                                (v) =>
                                    choices[transfer.layerKey(layer)] = v ?? '',
                          ),
                        ],
                        if (error != null)
                          Text(
                            error!,
                            style: TextStyle(
                              color: Theme.of(ctx).colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(l10n.cancel),
                  ),
                  FilledButton(
                    onPressed: () {
                      try {
                        transfer.resolve(choices);
                        Navigator.pop(ctx, choices);
                      } on EcadException catch (e) {
                        set(() => error = e.message);
                      }
                    },
                    child: Text(l10n.apply),
                  ),
                ],
              ),
        ),
  );
}
