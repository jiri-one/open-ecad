// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart' show editorDialog;

Future<void> showDesignationProfile(
  BuildContext context,
  EditorController app, {
  VoidCallback? onSaved,
}) {
  final guard = FrameEditGuard(app);
  final profile = guard.project.designationProfile;
  final overrides = {...profile.overrides};
  var edition = profile.draftEdition, above = profile.aboveMaximum;
  final defaults = <SymbolFunction, Set<String>>{};
  for (final definition in SymbolCatalog.definitions) {
    (defaults[definition.function] ??= {}).add(definition.prefix);
  }
  String? failure;
  return showDialog<void>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, change) => editorDialog(
                context,
                title: l10n.designationProfile,
                error: failure,
                save: () {
                  if (!guard.current) {
                    change(() => failure = FrameEditGuard.staleMessage);
                    return;
                  }
                  try {
                    final next = DesignationProfile(
                      draftEdition: edition.trim(),
                      overrides: overrides,
                      aboveMaximum: above,
                    );
                    if (app.executeEdit(
                      [SetDesignationProfile(next)],
                      () => l10n.designationProfileSaved,
                      expectedRevision: guard.project.revision,
                    )) {
                      Navigator.pop(context);
                      onSaved?.call();
                    } else {
                      change(() => failure = app.status);
                    }
                  } on EcadException catch (e) {
                    change(() => failure = e.message);
                  }
                },
                children: [
                  Text(
                    l10n.designationProfileDraft(DesignationProfile.version),
                  ),
                  TextFormField(
                    initialValue: edition,
                    maxLength: 80,
                    decoration: InputDecoration(
                      labelText: l10n.designationEdition,
                    ),
                    onChanged: (v) => edition = v,
                  ),
                  CheckboxListTile(
                    title: Text(l10n.designationAboveMaximum),
                    value: above,
                    onChanged: (v) => change(() => above = v!),
                  ),
                  Text(l10n.designationDefaultLetters),
                  SizedBox(
                    height: 270,
                    child: ListView.builder(
                      itemCount: DesignationProfile.classes.length,
                      itemBuilder: (context, index) {
                        final item = DesignationProfile.classes[index];
                        return Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: TextFormField(
                            key: ValueKey('prefix-${item.name}'),
                            initialValue: overrides[item] ?? '',
                            decoration: InputDecoration(
                              labelText: item.text.render(),
                              hintText: defaults[item]?.join(', '),
                            ),
                            onChanged: (v) {
                              if (v.trim().isEmpty) {
                                overrides.remove(item);
                              } else {
                                overrides[item] = v.trim();
                              }
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
        ),
  );
}

Future<void> showDeviceNumbering(BuildContext context, EditorController app) {
  final guard = FrameEditGuard(app, sheetId: app.activeSheetId);
  return showDialog<void>(
    context: context,
    builder: (_) => _NumberingDialog(guard),
  );
}

class _NumberingDialog extends StatefulWidget {
  const _NumberingDialog(this.guard);
  final FrameEditGuard guard;
  @override
  State<_NumberingDialog> createState() => _NumberingDialogState();
}

class _NumberingDialogState extends State<_NumberingDialog> {
  late FrameEditGuard guard = widget.guard;
  late DeviceNumbering numbering = DeviceNumbering(guard.project);
  List<NumberingCandidate>? here;
  bool currentSheet = false;
  late final skipped = <String>{
    for (final row in numbering.selectable)
      if (row.device.mode == OccurrenceMode.reference) row.device.componentId,
  };
  bool convertProfile = false;
  late bool aboveMaximum = numbering.project.designationProfile.aboveMaximum;
  String start = '1', step = '1';
  String? failure;
  List<NumberingCandidate> rows = const [];
  DeviceNumberingPreview? preview;
  int generation = 0;
  bool applying = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    failure = null;
    preview = null;
    unawaited(_run());
  }

  void _change(VoidCallback edit) {
    if (applying) return;
    setState(() {
      edit();
      _refresh();
    });
  }

  void _editProfile() {
    if (!guard.current) {
      setState(() => failure = l10n.numberingOutdated);
      return;
    }
    showDesignationProfile(
      context,
      guard.app,
      onSaved: () {
        if (!mounted) return;
        _change(() {
          final previous = guard.project.designationProfile;
          guard = FrameEditGuard(guard.app, sheetId: guard.sheetId);
          numbering = DeviceNumbering(guard.project);
          here = null;
          final profile = guard.project.designationProfile;
          if (previous.aboveMaximum != profile.aboveMaximum) {
            aboveMaximum = profile.aboveMaximum;
          }
          if (profile.overrides.isEmpty) convertProfile = false;
        });
      },
    );
  }

  Iterable<void> _calculate() sync* {
    yield* numbering.prepare();
    rows =
        currentSheet
            ? here ??=
                numbering.selectable
                    .where((r) => r.sheet.id == guard.sheetId)
                    .toList()
            : numbering.selectable;
    for (final result in numbering.previewSteps(
      sheetId: currentSheet ? guard.sheetId : null,
      componentIds: rows
          .map((row) => row.device.componentId)
          .where((id) => !skipped.contains(id)),
      convertProfile: convertProfile,
      aboveMaximum: aboveMaximum,
      start: int.tryParse(start.trim(), radix: 10) ?? 0,
      step: int.tryParse(step.trim(), radix: 10) ?? 0,
    )) {
      if (result != null) {
        preview = result;
        return;
      }
      yield null;
    }
  }

  Future<void> _run({DeviceNumberingPreview? apply}) async {
    final ticket = ++generation;
    final guard = this.guard;
    bool active() =>
        mounted &&
        ticket == generation &&
        (ModalRoute.of(context)?.isCurrent ?? false);
    await Future<void>.delayed(const Duration(milliseconds: 1));
    if (!active()) return;
    try {
      final clock = Stopwatch()..start();
      var count = 0;
      for (final _ in apply?.prepareEdit() ?? _calculate()) {
        if (++count < 1024 && clock.elapsedMicroseconds < 3000) continue;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!active()) return;
        count = 0;
        clock.reset();
      }
      if (!guard.current) {
        failure = l10n.numberingOutdated;
      } else if (apply != null) {
        if (guard.app.executeEdit(
          [apply.command],
          () => l10n.devicesRenumbered,
          expectedRevision: apply.command.baseRevision,
        )) {
          if (mounted) Navigator.pop(context);
          return;
        }
        failure = guard.app.status;
      }
    } on EcadException catch (e) {
      failure = e.message;
    }
    setState(() => applying = false);
  }

  void _apply(DeviceNumberingPreview proposal) {
    if (applying || !identical(preview, proposal)) return;
    setState(() => applying = true);
    unawaited(_run(apply: proposal));
  }

  Widget _controls(bool busy) {
    final sheet = numbering.project.sheetById(guard.sheetId!)!;
    final overrides = numbering.project.designationProfile.overrides;
    return Column(
      children: [
        Row(
          children: [
            Expanded(flex: 2, child: Text(l10n.deviceNumberingHint)),
            Flexible(
              child: TextButton.icon(
                onPressed:
                    busy || guard.app.readOnly || guard.app.showingProposal
                        ? null
                        : _editProfile,
                icon: const Icon(Icons.settings_outlined, size: 18),
                label: Text(l10n.designationProfile),
              ),
            ),
          ],
        ),
        if (overrides.isNotEmpty)
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(l10n.convertDesignationProfile),
            subtitle: Text(
              overrides.entries
                  .map((e) => '${e.key.text.render()} → ${e.value}')
                  .join(' · '),
            ),
            value: convertProfile,
            onChanged:
                applying ? null : (v) => _change(() => convertProfile = v!),
          ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.designationAboveMaximum),
          value: aboveMaximum,
          onChanged: applying ? null : (v) => _change(() => aboveMaximum = v!),
        ),
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.onlyCurrentSheet),
          subtitle: Text(fullPageDesignation(sheet)),
          value: currentSheet,
          onChanged: applying ? null : (v) => _change(() => currentSheet = v!),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                initialValue: start,
                enabled: !applying,
                decoration: InputDecoration(labelText: l10n.sheetStart),
                keyboardType: TextInputType.number,
                onChanged: (v) => _change(() => start = v),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: TextFormField(
                initialValue: step,
                enabled: !applying,
                decoration: InputDecoration(labelText: l10n.sheetStep),
                keyboardType: TextInputType.number,
                onChanged: (v) => _change(() => step = v),
              ),
            ),
          ],
        ),
        const Divider(height: 24),
      ],
    );
  }

  Widget _choice(NumberingCandidate row, ComponentReference? next) {
    final id = row.device.componentId;
    final before = row.reference.full;
    final sheet = fullPageDesignation(row.sheet);
    return CheckboxListTile(
      key: ValueKey(id),
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(next == null ? before : '$before → ${next.full}'),
      subtitle: Text(
        [
          sheet,
          if (row.address != null) row.address!.label,
          if (row.device.mode == OccurrenceMode.reference)
            l10n.numberingReferenceMain,
        ].join(' · '),
      ),
      value: !skipped.contains(id),
      onChanged:
          applying
              ? null
              : (value) => _change(() {
                if (value!) {
                  skipped.remove(id);
                } else {
                  skipped.add(id);
                }
              }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = rows;
    final error = failure;
    final numbersOnly =
        !convertProfile &&
        numbering.project.designationProfile.overrides.isNotEmpty;
    final busy = applying || (preview == null && error == null);
    final proposal = preview;
    final changes = proposal?.changes ?? const <String, ComponentReference>{};
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 640,
        height: 610,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.renumberDevices, style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: _controls(busy)),
                    if (!busy && visible.isEmpty)
                      SliverToBoxAdapter(child: Text(l10n.noNumberedDevices)),
                    SliverList.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, index) {
                        final row = visible[index];
                        return _choice(row, changes[row.device.componentId]);
                      },
                    ),
                  ],
                ),
              ),
              const Divider(),
              if (busy)
                const LinearProgressIndicator()
              else if (error != null)
                Text(error, style: TextStyle(color: theme.colorScheme.error))
              else
                Text(
                  changes.isEmpty
                      ? l10n.noChanges
                      : [
                        if (numbersOnly) l10n.numberingOnlyNumbers,
                        l10n.changesOneHistoryStep(changes.length),
                      ].join(' · '),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l10n.cancel),
                    ),
                    FilledButton(
                      onPressed:
                          busy ||
                                  proposal == null ||
                                  changes.isEmpty ||
                                  error != null
                              ? null
                              : () => _apply(proposal),
                      child: Text(l10n.applyChanges),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
