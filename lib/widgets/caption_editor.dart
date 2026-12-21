// SPDX-License-Identifier: GPL-3.0-or-later
part of 'custom_properties.dart';

String _kind(CaptionKind kind) =>
    kind is! DeviceKind
        ? l10n.genericBlock
        : '${definitionFor(kind).labelFor(Languages.current)} · ${kind.key}';

String _captionField(PropertyBook book, String id) {
  if (!id.startsWith('@')) return book.specs[id]!.name;
  return switch (CaptionField.values.byName(id.substring(1))) {
    CaptionField.designation => l10n.designation,
    CaptionField.description => l10n.descriptionLabel,
    CaptionField.location => l10n.location,
    CaptionField.articleName => l10n.articleName,
    CaptionField.manufacturer => l10n.manufacturerLabel,
    CaptionField.partNumber => l10n.partNumber,
    CaptionField.specification => l10n.specification,
    CaptionField.subtitle => l10n.captionSubtitle,
  };
}

Future<CaptionEntry?> _fieldEditor(
  BuildContext context,
  PropertyBook book,
  CaptionEntry entry,
) {
  final inputs = _Inputs();
  final prefix = inputs.input(entry.prefix),
      suffix = inputs.input(entry.suffix);
  final scale = inputs.input(decimal(entry.scale)),
      wrap = inputs.input(entry.wrap.toString());
  final layer = inputs.input(entry.layerId);
  final x = inputs.input(decimal(entry.anchor?.x)),
      y = inputs.input(decimal(entry.anchor?.y));
  var visible = entry.visible, bold = entry.bold, key = entry.field;
  double number(String text) =>
      double.tryParse(text.replaceAll(',', '.')) ?? (throw invalidCaption);
  return inputs.dialog(
    context,
    l10n.captionField,
    (set) => [
      _pick(
        l10n.captionField,
        key,
        [...CaptionEntry.builtins, ...book.specs.keys],
        (id) => _captionField(book, id),
        (v) => set(() => key = v),
      ),
      CheckboxListTile(
        value: visible,
        title: Text(l10n.captionVisible),
        onChanged: (v) => set(() => visible = v!),
      ),
      CheckboxListTile(
        value: bold,
        title: Text(l10n.captionBold),
        onChanged: (v) => set(() => bold = v!),
      ),
      Row(
        children: [
          Expanded(child: formField(l10n.captionPrefix, prefix)),
          const SizedBox(width: 12),
          Expanded(child: formField(l10n.captionSuffix, suffix)),
        ],
      ),
      formField(l10n.captionScale, scale),
      formField(l10n.captionWidth, wrap),
      formField(l10n.captionLayer, layer),
      Text(l10n.captionLocalHint),
      Row(
        children: [
          Expanded(child: formField('X', x)),
          const SizedBox(width: 12),
          Expanded(child: formField('Y', y)),
        ],
      ),
    ],
    () => CaptionEntry(
      key,
      visible: visible,
      bold: bold,
      prefix: prefix.text,
      suffix: suffix.text,
      wrap: int.tryParse(wrap.text) ?? -1,
      scale: number(scale.text),
      layerId: layer.text.trim(),
      anchor:
          x.text.trim().isEmpty && y.text.trim().isEmpty
              ? null
              : Vec2(number(x.text), number(y.text)),
    ),
  );
}

Future<PropertyEdit?> _editCaption(
  BuildContext context,
  EcadProject project, {
  CaptionScheme? scheme,
  DeviceOccurrence? occurrence,
}) {
  final book = project.propertyBook;
  final inputs = _Inputs();
  final name = inputs.input(scheme?.name);
  final kinds = <CaptionKind>{
    if (scheme != null) scheme.kind,
    if (project.pages.firstOrNull?.devices.firstOrNull case final device?)
      device.captionKind,
    for (final d in SymbolCatalog.definitions)
      if (!d.isLogical) d.kind,
    CaptionKind.portBlock,
  };
  var kind =
      scheme?.kind ??
      kinds.where((k) => !book.schemes.containsKey(k)).firstOrNull ??
      kinds.first;
  final initial =
      occurrence != null ? book.layoutFor(occurrence.device) : scheme?.layout;
  final previous =
      occurrence?.device.captionOverride == null
          ? occurrence?.device.labels.caption
          : null;
  var adopted = false;
  final entries =
      initial?.entries.toList() ??
      [
        CaptionEntry('@designation', bold: true),
        CaptionEntry('@subtitle'),
        CaptionEntry('@description'),
      ];
  return inputs.dialog(
    context,
    occurrence == null ? l10n.captionSchemes : l10n.captionLocal,
    (set) {
      Future<void> edit(BuildContext ctx, [int? index]) async {
        final result = await _fieldEditor(
          ctx,
          book,
          index == null
              ? CaptionEntry(book.specs.keys.firstOrNull ?? '@location')
              : entries[index],
        );
        if (ctx.mounted && result != null) {
          set(() {
            if (index == null) {
              entries.add(result);
            } else {
              entries[index] = result;
            }
          });
        }
      }

      void move(int i, int to) =>
          set(() => entries.insert(to, entries.removeAt(i)));
      return [
        if (occurrence == null) ...[
          formField(l10n.name, name),
          _pick(
            l10n.captionDefaultFor,
            kind,
            kinds,
            _kind,
            (v) => set(() => kind = v),
          ),
        ] else
          Text(
            '${fullPageDesignation(occurrence.sheet)} · ${occurrence.device.id}',
          ),
        if (!adopted &&
            previous != null &&
            entries.any((e) => e.visible && e.anchor == null))
          TextButton(
            onPressed:
                () => set(() {
                  adopted = true;
                  final i = entries.indexWhere(
                    (e) => e.visible && e.anchor == null,
                  );
                  entries[i] = CaptionEntry.fromJson({
                    ...entries[i].toJson(),
                    'anchor': previous.toJson(),
                  });
                }),
            child: Text(l10n.captionAdoptPosition),
          ),
        for (final (i, e) in entries.indexed)
          Builder(
            builder:
                (ctx) => ListTile(
                  title: Text(_captionField(book, e.field)),
                  subtitle: Text(
                    [
                      '${e.prefix}…${e.suffix}',
                      if (e.anchor != null)
                        '${decimal(e.anchor!.x)}, ${decimal(e.anchor!.y)}',
                      e.layerId,
                    ].where((s) => s.isNotEmpty).join(' · '),
                  ),
                  leading: Icon(
                    e.visible
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onTap: () => edit(ctx, i),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: l10n.captionEarlier,
                        onPressed: i == 0 ? null : () => move(i, i - 1),
                        icon: const Icon(Icons.arrow_upward),
                      ),
                      IconButton(
                        tooltip: l10n.captionLater,
                        onPressed:
                            i == entries.length - 1
                                ? null
                                : () => move(i, i + 1),
                        icon: const Icon(Icons.arrow_downward),
                      ),
                      IconButton(
                        tooltip: l10n.captionRemoveField,
                        onPressed: () => set(() => entries.removeAt(i)),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                    ],
                  ),
                ),
          ),
        Builder(
          builder:
              (ctx) => TextButton.icon(
                onPressed: entries.length >= 32 ? null : () => edit(ctx),
                icon: const Icon(Icons.add),
                label: Text(l10n.captionAdd),
              ),
        ),
      ];
    },
    () {
      final layout = CaptionLayout(entries);
      if (occurrence != null) {
        return SetCaptionOverride(
          occurrence.sheet.id,
          occurrence.device.id,
          layout,
        );
      }
      final id = scheme?.id ?? newId('caption');
      return SetPropertyBook(
        book.withScheme(
          id,
          CaptionScheme(
            id: id,
            name: name.text.trim(),
            kind: kind,
            layout: layout,
          ),
        ),
      );
    },
    saveLabel: l10n.captionPreview,
  );
}
