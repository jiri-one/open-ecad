// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/continuation_context.dart';
import '../app/controller.dart';
import 'continuation_picker.dart';
import 'inventory.dart';
import 'occurrence_dialog.dart';

String continuationLocation(ContinuationTarget target) => l10n.xY(
  decimal(target.marker.position.x),
  decimal(target.marker.position.y),
  target.marker.id,
);

class ContinuationTargetTile extends StatelessWidget {
  const ContinuationTargetTile({super.key, required this.target, this.onTap});
  final ContinuationTarget target;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    key: ValueKey(('continuation-target', target.sheet.id, target.marker.id)),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.subdirectory_arrow_right),
    title: Text('${fullPageDesignation(target.sheet)} · ${target.sheet.name}'),
    subtitle: Text(continuationLocation(target)),
    onTap: onTap,
  );
}

Future<void> editContinuation(
  BuildContext context,
  EditorController app, {
  ContinuationMarker? marker,
  Vec2? position,
  String? initialLinkId,
  String? initialPairGroup,
  ContinuationGlyph initialGlyph = ContinuationGlyph.arrow,
  String initialLabel = '',
  bool Function()? isActive,
  ValueChanged<ContinuationTarget>? onNavigate,
}) async {
  if (marker == null && position == null) {
    app.setContinuationTool(
      linkId: initialLinkId,
      pairGroup: initialPairGroup,
      glyph: initialGlyph,
      label: initialLabel,
    );
    return;
  }
  final owner = ContinuationContext(
    app,
    markerId: marker?.id,
    isActive: isActive,
  );
  final snapshot = app.project;
  final index = ContinuationIndex(snapshot);
  var linkId = marker?.linkId ?? initialLinkId;
  final link = snapshot.continuationLinkById(linkId ?? '');
  final orphan =
      initialPairGroup != null && link?.mode == ContinuationMode.pairs
          ? index
              .occurrences(link!.id)
              .where((target) => target.marker.pairGroup == initialPairGroup)
              .singleOrNull
          : null;
  var glyph = marker?.glyph ?? initialGlyph;
  var draft =
      marker ??
      ContinuationMarker(
        id: newId('marker'),
        linkId: linkId ?? newId('link'),
        pairGroup: orphan?.marker.pairGroup,
        position: position!,
        direction: switch (glyph) {
          ContinuationGlyph.arrow => PortSide.left,
          ContinuationGlyph.earth => PortSide.top,
          ContinuationGlyph.potential => PortSide.bottom,
        },
      );
  var mode = link?.mode ?? ContinuationMode.all;
  final scope = TextEditingController(text: link?.scope ?? '');
  final projectFormat = TextEditingController(
    text: snapshot.continuationFormat,
  );
  final markerFormat = TextEditingController(text: draft.referenceFormat);
  var renameLink = false;
  final label = TextEditingController(text: link?.label ?? initialLabel);
  final x = TextEditingController(
    text: decimal((marker?.position ?? position!).x),
  );
  final y = TextEditingController(
    text: decimal((marker?.position ?? position!).y),
  );
  String? error;
  final target = await showDialog<ContinuationTarget>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder: (ctx, refresh) {
            final peers =
                marker != null && linkId == marker.linkId
                    ? index.counterparts(marker)
                    : linkId == null
                    ? <ContinuationTarget>[]
                    : orphan != null &&
                        linkId == orphan.marker.linkId &&
                        mode == ContinuationMode.pairs
                    ? [orphan]
                    : index.occurrences(linkId!);
            return editorDialog(
              ctx,
              title:
                  marker == null
                      ? l10n.insertContinuation
                      : l10n.editContinuation,
              error: error,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('continuation-link-picker'),
                  icon: const Icon(Icons.search),
                  label: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l10n.continuationNet(
                        linkId == null
                            ? l10n.newIndependentNet
                            : continuationNetTitle(
                              snapshot.continuationLinkById(linkId!)!,
                            ),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  onPressed: () async {
                    final value = await showContinuationLinkPicker(
                      ctx,
                      project: snapshot,
                      currentLinkId: linkId,
                      isCurrent: () => owner.current,
                    );
                    if (!ctx.mounted) return;
                    if (!owner.current) {
                      refresh(
                        () =>
                            error =
                                l10n.theOriginalProjectSheetOrLinkChangedLabel,
                      );
                      return;
                    }
                    if (value == null || value == (linkId ?? '')) return;
                    refresh(() {
                      linkId = value.isEmpty ? null : value;
                      renameLink = false;
                      final selected = snapshot.continuationLinkById(
                        linkId ?? '',
                      );
                      label.text = selected?.label ?? '';
                      scope.text = selected?.scope ?? '';
                      mode = selected?.mode ?? ContinuationMode.all;
                    });
                  },
                ),
                if (marker != null && linkId != marker.linkId)
                  Text(l10n.reconnectingChangesTheElectricalNetOfThis),
                if (linkId != null)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: renameLink,
                    title: Text(l10n.renameSharedNet),
                    subtitle: Text(
                      l10n.thisNameChangeAffectsAllExistingMarkers(
                        index.occurrences(linkId!).length,
                      ),
                    ),
                    onChanged:
                        (value) => refresh(() {
                          renameLink = value!;
                          if (!renameLink) {
                            final selected =
                                snapshot.continuationLinkById(linkId!)!;
                            label.text = selected.label;
                            scope.text = selected.scope;
                          }
                        }),
                  ),
                TextField(
                  controller: label,
                  enabled: linkId == null || renameLink,
                  decoration: InputDecoration(labelText: l10n.netDesignation),
                ),
                TextField(
                  controller: scope,
                  enabled: linkId == null || renameLink,
                  decoration: InputDecoration(
                    labelText: l10n.continuationScope,
                  ),
                ),
                Text(l10n.selectANetExplicitlyEnterAUnique),
                Row(
                  children: [
                    Expanded(child: formField(l10n.xPosition, x)),
                    const SizedBox(width: 12),
                    Expanded(child: formField(l10n.yPosition, y)),
                  ],
                ),
                DropdownButtonFormField<PortSide>(
                  itemHeight: null,
                  initialValue: draft.direction,
                  decoration: InputDecoration(labelText: l10n.portDirection),
                  items: [
                    for (final s in PortSide.values)
                      DropdownMenuItem(value: s, child: Text(sideLabel(s))),
                  ],
                  onChanged:
                      (value) => refresh(() => draft = draft.facing(value!)),
                ),
                DropdownButtonFormField<ContinuationGlyph>(
                  itemHeight: null,
                  initialValue: glyph,
                  decoration: InputDecoration(labelText: l10n.symbolLabel),
                  items: [
                    DropdownMenuItem(
                      value: ContinuationGlyph.arrow,
                      child: Text(l10n.arrow),
                    ),
                    DropdownMenuItem(
                      value: ContinuationGlyph.potential,
                      child: Text(l10n.potential),
                    ),
                    DropdownMenuItem(
                      value: ContinuationGlyph.earth,
                      child: Text(l10n.protectiveEarthContinuation),
                    ),
                  ],
                  onChanged: (value) => glyph = value!,
                ),
                ExpansionTile(
                  key: const ValueKey('continuation-options'),
                  title: Text(l10n.continuationTextSettings),
                  children: [
                    _choice(l10n.continuationMode, mode, {
                      ContinuationMode.all: l10n.continuationAll,
                      ContinuationMode.star: l10n.continuationStar,
                      ContinuationMode.pairs: l10n.continuationPairs,
                      ContinuationMode.chain: l10n.continuationChain,
                    }, (value) => refresh(() => mode = value)),
                    ContinuationStyleFields(
                      markers: [draft],
                      onChanged:
                          ({flow, side, along}) => refresh(() {
                            draft = draft
                                .placeTexts(side: side, along: along)
                                .copyWith(flow: flow);
                          }),
                    ),
                    formField(
                      l10n.continuationProjectFormat,
                      projectFormat,
                      onChanged: (_) => refresh(() {}),
                    ),
                    formField(
                      l10n.continuationMarkerFormat,
                      markerFormat,
                      hint: projectFormat.text,
                    ),
                    Text(l10n.continuationFormatHint),
                    const SelectableText(
                      '{ref} · {page} · {column} · {label} · {device} · {device.short} · {pin}',
                    ),
                  ],
                ),
                Text(
                  l10n.counterparts(peers.length),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (peers.isEmpty)
                  Text(l10n.noCounterpartYetInsertAMarkerElsewhere),
                for (final peer in peers.take(4))
                  ContinuationTargetTile(
                    target: peer,
                    onTap:
                        marker == null ||
                                onNavigate == null ||
                                linkId != marker.linkId
                            ? null
                            : () {
                              if (!owner.current) {
                                refresh(
                                  () =>
                                      error =
                                          l10n.theOriginalProjectSheetOrLinkChangedLabel,
                                );
                              } else {
                                Navigator.pop(ctx, peer);
                              }
                            },
                  ),
                if (peers.length > 4)
                  OutlinedButton.icon(
                    key: const ValueKey('continuation-editor-peers'),
                    icon: const Icon(Icons.search),
                    label: Text(l10n.searchCounterparts(peers.length)),
                    onPressed:
                        marker == null ||
                                onNavigate == null ||
                                linkId != marker.linkId
                            ? null
                            : () async {
                              final peer = await showContinuationTargetPicker(
                                ctx,
                                targets: peers,
                                linkLabels: {
                                  for (final link in snapshot.continuationLinks)
                                    link.id: link.label,
                                },
                                isCurrent: () => owner.current,
                              );
                              if (!ctx.mounted) return;
                              if (!owner.current) {
                                refresh(
                                  () =>
                                      error =
                                          l10n.theOriginalProjectSheetOrLinkChangedLabel,
                                );
                                return;
                              }
                              if (peer != null) Navigator.pop(ctx, peer);
                            },
                  ),
                if (onNavigate != null && marker != null)
                  Text(l10n.clickingACounterpartNavigatesThereWithoutSaving),
              ],
              save: () {
                if (!owner.current) {
                  refresh(
                    () =>
                        error = l10n.theOriginalProjectSheetOrLinkChangedLabel,
                  );
                  return;
                }
                try {
                  final point = Vec2(
                    parseDecimal(x.text),
                    parseDecimal(y.text),
                  );
                  if (!point.x.isFinite || !point.y.isFinite) {
                    throw FormatException(l10n.positionMustBeAFiniteNumber);
                  }
                  final next = draft.copyWith(
                    linkId: linkId ?? newId('link'),
                    position: point,
                    glyph: glyph,
                    referenceFormat: markerFormat.text.trim(),
                  );
                  final commands = [
                    if (projectFormat.text.trim() !=
                        snapshot.continuationFormat)
                      SetContinuationFormat(projectFormat.text.trim()),
                    ...continuationEditCommands(
                      app.project,
                      sheetId: owner.sheetId,
                      marker: next,
                      isNewMarker: marker == null,
                      label: label.text.trim(),
                      scope: scope.text,
                      mode: mode,
                      createLink: linkId == null,
                      renameLink: renameLink,
                    ),
                  ];
                  if (app.executeEdit(
                    commands,
                    marker == null
                        ? () => l10n.continuationInserted
                        : () => l10n.continuationUpdated,
                    expectedRevision: owner.revision,
                  )) {
                    app.select({next.id});
                    app.cancelTool();
                    Navigator.pop(ctx);
                  } else {
                    refresh(() => error = app.status);
                  }
                } catch (e) {
                  refresh(() => error = errorText(e));
                }
              },
            );
          },
        ),
  );
  if (target != null && owner.current) onNavigate?.call(target);
  // Controllers stay alive through the route's closing animation.
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    label.dispose();
    scope.dispose();
    projectFormat.dispose();
    markerFormat.dispose();
    x.dispose();
    y.dispose();
  });
}

Widget _choice<T extends Enum>(
  String title,
  T? current,
  Map<T, String> values,
  ValueChanged<T> change,
) => Padding(
  padding: const EdgeInsets.only(bottom: 12),
  child: DropdownButtonFormField<T>(
    key: ValueKey((title, current)),
    isExpanded: true,
    itemHeight: null,
    initialValue: current,
    decoration: InputDecoration(labelText: title),
    items: [
      for (final e in values.entries)
        DropdownMenuItem(value: e.key, child: Text(e.value)),
    ],
    onChanged: (value) => change(value!),
  ),
);

class ContinuationStyleFields extends StatelessWidget {
  const ContinuationStyleFields({
    super.key,
    required this.markers,
    required this.onChanged,
  });
  final List<ContinuationMarker> markers;
  final void Function({
    ContinuationFlow? flow,
    ContinuationSide? side,
    bool? along,
  })
  onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _choice(
          l10n.continuationFlow,
          markers.map((m) => m.flow).toSet().singleOrNull,
          {
            ContinuationFlow.automatic: l10n.continuationAuto,
            ContinuationFlow.incoming: l10n.continuationIncoming,
            ContinuationFlow.outgoing: l10n.continuationOutgoing,
          },
          (flow) => onChanged(flow: flow),
        ),
        _choice(
          l10n.continuationTextSide,
          markers.map((m) => m.textSide).toSet().singleOrNull,
          {
            ContinuationSide.automatic: l10n.continuationAuto,
            ContinuationSide.above: l10n.continuationAbove,
            ContinuationSide.below: l10n.continuationBelow,
            ContinuationSide.left: l10n.continuationLeft,
            ContinuationSide.right: l10n.continuationRight,
          },
          (side) => onChanged(side: side),
        ),
        if (markers.every((m) => m.vertical))
          CheckboxListTile(
            title: Text(l10n.continuationTurn),
            contentPadding: EdgeInsets.zero,
            value: markers.every(
              (m) => m.nameAngle != 0 && m.referenceAngle != 0,
            ),
            onChanged: (along) => onChanged(along: along),
          ),
        if (markers.any(
          (m) => m.nameAnchor != null || m.referenceAnchor != null,
        ))
          TextButton(
            onPressed:
                () => onChanged(side: ContinuationSide.automatic, along: false),
            child: Text(l10n.continuationReset),
          ),
      ],
    );
  }
}
