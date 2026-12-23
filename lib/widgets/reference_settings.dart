// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'component_operations.dart' show occurrenceAddress;
import 'dialog_section.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart' show decimal, editorDialog;

enum _Choice { inherit, on, off }

enum ReferenceSection { function, order, images }

List<DeviceOccurrence> functionViews(
  ProjectResolver resolver,
  Device? source,
) =>
    source == null
        ? const []
        : resolver
            .occurrencesOf(source.componentId)
            .where((o) => o.device.functionId == source.functionId)
            .toList();

bool canChoosePreferred(List<DeviceOccurrence> views) =>
    views.length > 1 ||
    views.any((o) => o.device.preferred && !o.device.isMainFunction);

Future<void> showReferenceSettings(
  BuildContext context,
  EditorController app, {
  Device? source,
  ReferenceSection? section,
}) {
  final guard = FrameEditGuard(app);
  final anchor = section == null ? null : revealDialogSection();
  Widget reveal(ReferenceSection part, Widget field) =>
      section == part ? KeyedSubtree(key: anchor, child: field) : field;
  final resolver = app.resolver;
  final settings = guard.project.referenceSettings;
  final component = resolver.components[source?.componentId];
  final model = component?.electrical;
  final function =
      source == null ? null : model?.functionById(source.functionId);
  final views = functionViews(resolver, source);
  final explicit = views.where((o) => o.device.preferred).firstOrNull;
  final initial = explicit?.device.id ?? '';
  var preferred = initial;
  var order = settings.order;
  var first = settings.firstOnly;
  var drafts = settings.includeDrafts;
  var visible = settings.showReferences;
  var images = settings.automaticContactImages;
  var componentText = component?.showReferences;
  var componentImages = component?.automaticContactImages;
  var functionText = function?.showReferences;
  var local = source?.showReferences;
  String? error;

  List<EcadCommand> edits() {
    final commands = <EcadCommand>[];
    if (order != settings.order ||
        first != settings.firstOnly ||
        drafts != settings.includeDrafts ||
        visible != settings.showReferences ||
        images != settings.automaticContactImages) {
      commands.add(
        SetReferenceSettings(
          ReferenceSettings(
            order: order,
            firstOnly: first,
            includeDrafts: drafts,
            showReferences: visible,
            automaticContactImages: images,
          ),
        ),
      );
    }
    if (source == null ||
        component == null ||
        model == null ||
        function == null) {
      return commands;
    }
    if (componentText != component.showReferences ||
        componentImages != component.automaticContactImages ||
        functionText != function.showReferences) {
      commands.add(
        SetReferenceOverrides(
          component.id,
          function.id,
          componentText: componentText,
          functionText: functionText,
          automaticContactImages: componentImages,
        ),
      );
    }
    final reset = preferred != initial && preferred.isEmpty;
    for (final o in views) {
      final d = o.device;
      final clear = reset && d.preferred;
      final update = d.id == source.id && d.showReferences != local;
      if (clear || update) {
        commands.add(
          UpdateDevice(
            o.sheet.id,
            d.copyWith(
              showReferences: update ? local : d.showReferences,
              preferred: clear ? false : d.preferred,
            ),
          ),
        );
      }
    }
    if (preferred != initial && !reset) {
      final target = views.firstWhere((o) => o.device.id == preferred);
      commands.add(SetPreferredOccurrence(target.sheet.id, preferred));
    }
    return commands;
  }

  return showDialog<void>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, change) {
            Widget flag(String title, bool value, ValueChanged<bool> set) =>
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(title),
                  value: value,
                  onChanged: (v) => change(() => set(v!)),
                );
            Widget choice(
              String label,
              bool? value,
              bool inherited,
              ValueChanged<bool?> set,
            ) => DropdownButtonFormField<_Choice>(
              isExpanded: true,
              decoration: InputDecoration(labelText: label),
              initialValue:
                  value == null
                      ? _Choice.inherit
                      : value
                      ? _Choice.on
                      : _Choice.off,
              items: [
                DropdownMenuItem(
                  value: _Choice.inherit,
                  child: Text(
                    l10n.referenceInherited(
                      inherited ? l10n.enabled : l10n.disabled,
                    ),
                  ),
                ),
                DropdownMenuItem(value: _Choice.on, child: Text(l10n.enabled)),
                DropdownMenuItem(
                  value: _Choice.off,
                  child: Text(l10n.disabled),
                ),
              ],
              onChanged:
                  (v) => change(
                    () => set(v == _Choice.inherit ? null : v == _Choice.on),
                  ),
            );
            return editorDialog(
              context,
              title: l10n.referenceSettings,
              error: error,
              save: () {
                if (!guard.current) {
                  change(() => error = FrameEditGuard.staleMessage);
                  return;
                }
                final commands = edits();
                if (commands.isEmpty ||
                    app.executeEdit(
                      commands,
                      () => l10n.referenceSettingsChanged,
                      expectedRevision: guard.project.revision,
                    )) {
                  Navigator.pop(context);
                } else {
                  change(() => error = app.status);
                }
              },
              children: [
                if (source != null &&
                    function != null &&
                    component != null) ...[
                  Text(
                    '${resolver.fullDesignation(component, functionId: function.id)} · ${function.name}',
                  ),
                  if (canChoosePreferred(views)) ...[
                    DropdownButtonFormField<String>(
                      key: const ValueKey('preferred-occurrence'),
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: l10n.preferredOccurrence,
                      ),
                      initialValue: preferred,
                      items: [
                        if (explicit?.device.isMainFunction != true)
                          DropdownMenuItem(
                            value: '',
                            child: Text(l10n.automaticOccurrence),
                          ),
                        for (final o in views)
                          DropdownMenuItem(
                            value: o.device.id,
                            child: Text(
                              '${occurrenceAddress(resolver, o)} · ${decimal(o.device.position.x)}/${decimal(o.device.position.y)} · ${o.device.id}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) => change(() => preferred = v!),
                    ),
                    if (resolver
                            .mainOccurrence(component.id)
                            ?.device
                            .functionId ==
                        function.id)
                      Text(l10n.preferredMainHint),
                  ],
                  choice(
                    l10n.referenceComponent,
                    componentText,
                    visible,
                    (v) => componentText = v,
                  ),
                  reveal(
                    ReferenceSection.function,
                    choice(
                      l10n.referenceFunction,
                      functionText,
                      componentText ?? visible,
                      (v) => functionText = v,
                    ),
                  ),
                  choice(
                    l10n.referenceOccurrence,
                    local,
                    functionText ?? componentText ?? visible,
                    (v) => local = v,
                  ),
                  choice(
                    l10n.imageAtComponent,
                    componentImages,
                    images,
                    (v) => componentImages = v,
                  ),
                  const Divider(),
                ],
                Text(
                  l10n.project,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                reveal(
                  ReferenceSection.order,
                  DropdownButtonFormField<ReferenceOrder>(
                    key: const ValueKey('reference-order'),
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.referenceOrder),
                    initialValue: order,
                    items: [
                      for (final value in ReferenceOrder.values)
                        DropdownMenuItem(
                          value: value,
                          child: Text(switch (value) {
                            ReferenceOrder.drawing =>
                              l10n.referenceOrderDrawing,
                            ReferenceOrder.definition =>
                              l10n.referenceOrderDefinition,
                            ReferenceOrder.number => l10n.referenceOrderNumber,
                          }),
                        ),
                    ],
                    onChanged: (v) => change(() => order = v!),
                  ),
                ),
                flag(l10n.showTextReferences, visible, (v) => visible = v),
                flag(l10n.referenceFirstOnly, first, (v) => first = v),
                flag(l10n.referenceIncludeDrafts, drafts, (v) => drafts = v),
                reveal(
                  ReferenceSection.images,
                  flag(l10n.automaticContactImages, images, (v) => images = v),
                ),
              ],
            );
          },
        ),
  );
}
