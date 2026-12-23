// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';

Future<void> showPropertySearch(BuildContext context, EditorController app) {
  final guard = FrameEditGuard(app);
  return showDialog<void>(
    context: context,
    builder: (_) => _PropertySearchDialog(guard),
  );
}

String _label(DeviceProperty? key) => switch (key) {
  null => l10n.allProperties,
  DeviceProperty.designation => l10n.designation,
  DeviceProperty.description => l10n.descriptionLabel,
  DeviceProperty.location => l10n.location,
  DeviceProperty.quantity => l10n.quantity,
  DeviceProperty.articleName => l10n.articleName,
  DeviceProperty.manufacturer => l10n.manufacturerLabel,
  DeviceProperty.partNumber => l10n.partNumber,
  DeviceProperty.specification => l10n.specification,
  DeviceProperty.width => l10n.widthMm,
  DeviceProperty.height => l10n.heightMm,
  DeviceProperty.depth => l10n.depthMm,
  DeviceProperty.sheet => l10n.sheetNumber,
  DeviceProperty.rotation => l10n.rotation,
  DeviceProperty.wireNumber => l10n.wireNumberSearch,
};

typedef _SearchRow =
    ({PropertyMatch match, DeviceOccurrence? occurrence, String title});

class _PropertySearchDialog extends StatefulWidget {
  const _PropertySearchDialog(this.guard);
  final FrameEditGuard guard;
  @override
  State<_PropertySearchDialog> createState() => _PropertySearchDialogState();
}

class _PropertySearchDialogState extends State<_PropertySearchDialog> {
  late final resolver = ProjectResolver(widget.guard.project);
  DeviceProperty? key;
  String? wireSheetId;
  String query = '', replacement = '';
  bool caseSensitive = false, wholeWord = false, replacing = false;
  final skip = <String>{};
  PropertyPreview? preview;
  List<_SearchRow> rows = const [];
  int generation = 0, changes = 0;
  String? failure;

  void _change(VoidCallback edit, {bool keepSelection = false}) {
    setState(() {
      edit();
      if (!keepSelection) skip.clear();
      preview = null;
      failure = null;
      changes = 0;
      generation++;
    });
    if (query.isNotEmpty) unawaited(_search(generation));
  }

  Future<void> _search(int ticket) async {
    bool active() => mounted && ticket == generation;
    await Future<void>.delayed(const Duration(milliseconds: 150));
    if (!active()) return;
    final search = PropertySearch(
      query,
      key: key,
      wireSheetId: wireSheetId,
      wholeWord: wholeWord,
      caseSensitive: caseSensitive,
      replacement: replacing ? replacement : null,
    );
    final clock = Stopwatch()..start();
    try {
      for (final step in search.previewSteps(resolver, Languages.current)) {
        if (step != null) {
          final visible = <_SearchRow>[];
          for (final row in _choices(step)) {
            visible.add(row);
            if (clock.elapsedMicroseconds < 4000) continue;
            await Future<void>.delayed(const Duration(milliseconds: 1));
            if (!active()) return;
            clock.reset();
          }
          setState(() {
            preview = step;
            rows = visible;
            changes =
                step.matches
                    .where(
                      (m) =>
                          m.replacement != null &&
                          !skip.contains(m.property.component?.id),
                    )
                    .length;
          });
          return;
        }
        if (clock.elapsedMicroseconds < 4000) continue;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!active()) return;
        clock.reset();
      }
    } on EcadException catch (e) {
      setState(() => failure = e.message);
    }
  }

  bool _current() {
    if (widget.guard.current) return true;
    setState(() => failure = l10n.propertyStale);
    return false;
  }

  void _apply(PropertyPreview proposal) {
    if (proposal != preview || !_current()) return;
    final app = widget.guard.app;
    final edits = proposal.commandsFor(app.project, skip: skip);
    if (edits.isEmpty) return;
    if (app.executeEdit(
      edits,
      () => l10n.propertyReplaced,
      expectedRevision: widget.guard.project.revision,
    )) {
      Navigator.pop(context);
    } else {
      setState(() => failure = app.status);
    }
  }

  Widget _controls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DropdownButtonFormField<DeviceProperty>(
        isExpanded: true,
        itemHeight: null,
        hint: Text(l10n.allProperties),
        items: [
          for (final field in [null, ...DeviceProperty.values])
            DropdownMenuItem(value: field, child: Text(_label(field))),
        ],
        onChanged:
            (field) => _change(() {
              key = field;
              wireSheetId = null;
              replacing = false;
              replacement = '';
            }),
      ),
      if (key == DeviceProperty.wireNumber)
        DropdownButtonFormField<String>(
          isExpanded: true,
          hint: Text(l10n.exportAll),
          items: [
            DropdownMenuItem(child: Text(l10n.exportAll)),
            for (final sheet in resolver.project.pages)
              if (WireNumbering(resolver.project).hasNumbersOnSheet(sheet.id))
                DropdownMenuItem(
                  value: sheet.id,
                  child: Text(fullPageDesignation(sheet)),
                ),
          ],
          onChanged: (id) => _change(() => wireSheetId = id),
        ),
      TextField(
        key: const ValueKey('property-query'),
        autofocus: true,
        decoration: InputDecoration(
          labelText: l10n.search,
          prefixIcon: const Icon(Icons.search),
        ),
        onChanged: (value) => _change(() => query = value),
      ),
      Wrap(
        spacing: 8,
        children: [
          FilterChip(
            label: Text(l10n.propertyCase),
            selected: caseSensitive,
            onSelected: (value) => _change(() => caseSensitive = value),
          ),
          FilterChip(
            label: Text(l10n.propertyWholeWord),
            selected: wholeWord,
            onSelected: (value) => _change(() => wholeWord = value),
          ),
          if (key?.replacementLimit != null)
            FilterChip(
              label: Text(l10n.propertyReplace),
              selected: replacing,
              onSelected:
                  (value) => _change(() {
                    replacing = value;
                    replacement = '';
                  }),
            ),
        ],
      ),
      if (replacing)
        TextField(
          key: const ValueKey('property-replacement'),
          decoration: InputDecoration(
            labelText: l10n.propertyReplacement,
            hintText: l10n.propertyRemoveMatch,
          ),
          onChanged:
              (value) =>
                  _change(() => replacement = value, keepSelection: true),
        ),
      Text(l10n.propertyFindHint),
      const Divider(),
    ],
  );

  Iterable<_SearchRow> _choices(PropertyPreview result) sync* {
    final targets = <(String?, String, String?)>{};
    final titles = <String, int>{};
    for (final match in result.matches) {
      final property = match.property;
      final component = property.component;
      final unplaced = property.unplacedDesignation;
      final occurrence =
          property.occurrence ??
          (component == null || unplaced != null
              ? null
              : resolver.mainOccurrence(component.id));
      final target = (
        occurrence?.sheet.id ?? property.endpointSheet?.id,
        occurrence?.device.id ??
            property.wire?.wireId ??
            property.endpoint?.ownerId ??
            component!.id,
        unplaced,
      );
      if (!targets.add(target)) continue;
      String title;
      if (property.wire case final wire?) {
        title = [
          l10n.wireNumberSearch,
          fullPageDesignation(wire.sheet),
          wire.wireId,
        ].join(' · ');
      } else if (component == null) {
        title = fullPageDesignation(property.endpointSheet!);
      } else {
        final designation =
            unplaced ??
            resolver.fullDesignation(
              component,
              functionId: occurrence?.device.functionId,
            );
        final source = switch (property.source) {
          PropertySource.component => l10n.component,
          PropertySource.article => l10n.articleLabel,
          PropertySource.occurrence => l10n.occurrence,
        };
        title = [
          designation.isEmpty ? component.id : designation,
          _label(property.key),
          source,
          if (property.occurrence case final o?) fullPageDesignation(o.sheet),
          if (unplaced != null) l10n.noOccurrencesLabel,
        ].join(' · ');
      }
      final key = printedTextKey(title);
      var n = titles[key] ?? 1;
      var unique = title;
      while (titles.containsKey(printedTextKey(unique))) {
        unique = '$title [${++n}]';
      }
      titles[key] = n;
      titles[printedTextKey(unique)] = 1;
      yield (match: match, occurrence: occurrence, title: unique);
    }
  }

  Widget _row(_SearchRow row) {
    final match = row.match, occurrence = row.occurrence;
    final title = Text(row.title);
    final property = match.property;
    final component = property.component;
    if (component == null) {
      final sheet = property.endpointSheet!;
      final wire = property.wire;
      return ListTile(
        contentPadding: EdgeInsets.zero,
        title: title,
        subtitle: Text(property.value as String),
        onTap: () {
          if (!_current()) return;
          Navigator.pop(context);
          final app = widget.guard.app;
          if (wire == null) {
            app.navigateToEndpoint(sheet.id, property.endpoint!);
          } else {
            app
              ..setSheet(sheet.id)
              ..select({wire.wireId});
          }
          app.setPanel(SidePanel.properties);
        },
      );
    }
    final value = property.display(Languages.current);
    final after = match.replacement;
    if (after != null) {
      return CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: title,
        subtitle: Text(
          '$value → ${after.isEmpty ? l10n.propertyRemoveMatch : after}',
        ),
        value: !skip.contains(component.id),
        onChanged:
            (include) => setState(() {
              if (include!) {
                if (skip.remove(component.id)) changes++;
              } else {
                if (skip.add(component.id)) changes--;
              }
            }),
      );
    }
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: title,
      subtitle: Text(
        [
          value,
          if (match.lockedSheet case final sheet?)
            '${l10n.propertyLocked} ${lockedSheetError(sheet).message}',
        ].join('\n'),
      ),
      onTap:
          occurrence == null || replacing
              ? null
              : () {
                if (!_current()) return;
                Navigator.pop(context);
                widget.guard.app
                  ..navigateToDevice(occurrence.sheet.id, occurrence.device.id)
                  ..setPanel(SidePanel.properties);
              },
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = preview;
    final error = failure;
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: 640,
        height: 640,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.findProperties, style: theme.textTheme.titleLarge),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(child: _controls()),
                    if (result != null)
                      SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, i) => _row(rows[i]),
                      ),
                  ],
                ),
              ),
              if (error != null)
                Text(error, style: TextStyle(color: theme.colorScheme.error))
              else if (result != null)
                Text(
                  [
                    l10n.propertyHits(rows.length),
                    if (replacing) l10n.changesOneHistoryStep(changes),
                  ].join(' · '),
                )
              else if (query.isNotEmpty)
                const LinearProgressIndicator(),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.close),
                  ),
                  if (replacing)
                    FilledButton(
                      onPressed:
                          error != null || result == null || changes == 0
                              ? null
                              : () => _apply(result),
                      child: Text(l10n.applyChanges),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
