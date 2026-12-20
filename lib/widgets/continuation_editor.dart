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
  ContinuationGlyph initialGlyph = ContinuationGlyph.arrow,
  String initialLabel = '',
  bool Function()? isActive,
  ValueChanged<ContinuationTarget>? onNavigate,
}) async {
  if (marker == null && position == null) {
    app.setContinuationTool(
      linkId: initialLinkId,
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
  var glyph = marker?.glyph ?? initialGlyph;
  var side =
      marker?.direction ??
      switch (glyph) {
        ContinuationGlyph.arrow => PortSide.left,
        ContinuationGlyph.earth => PortSide.top,
        ContinuationGlyph.potential => PortSide.bottom,
      };
  var renameLink = false;
  final label = TextEditingController(
    text: snapshot.continuationLinkById(linkId ?? '')?.label ?? initialLabel,
  );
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
                linkId == null
                    ? <ContinuationTarget>[]
                    : index
                        .occurrences(linkId!)
                        .where(
                          (t) =>
                              t.sheet.id != owner.sheetId ||
                              t.marker.id != marker?.id,
                        )
                        .toList();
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
                            : '${snapshot.continuationLinkById(linkId!)!.label} · $linkId',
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
                      label.text =
                          snapshot.continuationLinkById(linkId ?? '')?.label ??
                          '';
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
                            label.text =
                                snapshot.continuationLinkById(linkId!)!.label;
                          }
                        }),
                  ),
                TextField(
                  controller: label,
                  enabled: linkId == null || renameLink,
                  decoration: InputDecoration(labelText: l10n.netDesignation),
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
                  initialValue: side,
                  decoration: InputDecoration(labelText: l10n.portDirection),
                  items: [
                    for (final s in PortSide.values)
                      DropdownMenuItem(value: s, child: Text(sideLabel(s))),
                  ],
                  onChanged: (value) => side = value!,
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
                    double.parse(x.text.replaceAll(',', '.')),
                    double.parse(y.text.replaceAll(',', '.')),
                  );
                  if (!point.x.isFinite || !point.y.isFinite) {
                    throw FormatException(l10n.positionMustBeAFiniteNumber);
                  }
                  final next = ContinuationMarker(
                    id: marker?.id ?? newId('marker'),
                    linkId: linkId ?? newId('link'),
                    position: point,
                    direction: side,
                    glyph: glyph,
                  );
                  final commands = continuationEditCommands(
                    app.project,
                    sheetId: owner.sheetId,
                    marker: next,
                    isNewMarker: marker == null,
                    label: label.text.trim(),
                    createLink: linkId == null,
                    renameLink: renameLink,
                  );
                  if (app.execute(
                    commands,
                    marker == null
                        ? l10n.continuationInserted
                        : l10n.continuationUpdated,
                    expectedRevision: owner.revision,
                  )) {
                    app.select({next.id});
                    app.cancelTool();
                    Navigator.pop(ctx);
                  } else {
                    refresh(() => error = app.status);
                  }
                } catch (e) {
                  refresh(() => error = '$e');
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
    x.dispose();
    y.dispose();
  });
}
