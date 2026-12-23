// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../l10n/language.dart';
import '../services/schematic_annotations.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart';
import 'linked_blocks.dart' show describeBlockEffect;

part 'caption_editor.dart';

String _scope(PropertyScope value) => switch (value) {
  PropertyScope.article => l10n.articleLabel,
  PropertyScope.component => l10n.component,
  PropertyScope.occurrence => l10n.occurrence,
};
String _type(CustomType value) => switch (value) {
  CustomType.text => l10n.propertyTypeText,
  CustomType.integer => l10n.propertyTypeInt,
  CustomType.boolean => l10n.propertyTypeBool,
  CustomType.quantity => l10n.propertyTypeDecimal,
};
String _access(PropertyAccess access) => switch (access) {
  PropertyAccess.private => l10n.propertyPrivate,
  PropertyAccess.read => l10n.propertyRead,
  PropertyAccess.propose => l10n.propertyPropose,
};
String _display(PropertyReading reading) {
  final text = reading.display(Languages.current);
  return text == null
      ? l10n.propertyNotSet
      : text.isEmpty
      ? l10n.propertyEmpty
      : text;
}

String _source(PropertyReading reading) =>
    reading.source != null
        ? _scope(reading.source!.scope)
        : reading.value == null
        ? l10n.propertyNotSet
        : l10n.propertyDefault;

Widget _pick<T>(
  String label,
  T selected,
  Iterable<T> options,
  String Function(T) describe,
  ValueChanged<T> update,
) => DropdownButtonFormField<T>(
  key: ValueKey((label, selected)),
  initialValue: selected,
  isExpanded: true,
  itemHeight: null,
  menuMaxHeight: 380,
  decoration: InputDecoration(labelText: label),
  items: [
    for (final option in options)
      DropdownMenuItem(value: option, child: Text(describe(option))),
  ],
  onChanged: (v) {
    if (v != null) update(v);
  },
);

class _Inputs {
  final _fields = <TextEditingController>[];
  TextEditingController input([String? value]) {
    final field = TextEditingController(text: value);
    _fields.add(field);
    return field;
  }

  Future<T?> dialog<T>(
    BuildContext context,
    String title,
    List<Widget> Function(StateSetter) build,
    T Function() submit, {
    String? saveLabel,
  }) async {
    String? error;
    final result = await showDialog<T>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, set) => editorDialog(
                  ctx,
                  title: title,
                  error: error,
                  children: build(set),
                  saveLabel: saveLabel,
                  save: () {
                    try {
                      Navigator.pop(ctx, submit());
                    } on EcadException catch (e) {
                      set(() => error = e.message);
                    } on FormatException {
                      set(() => error = Msg.propertyInvalid.render());
                    }
                  },
                ),
          ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      for (final f in _fields) {
        f.dispose();
      }
    });
    return result;
  }
}

Widget _valueInput(CustomType type, TextEditingController input) {
  if (type != CustomType.boolean) return formField(l10n.propertyValue, input);
  final yes = Msg.propertyTrue.render(), no = Msg.propertyFalse.render();
  if (input.text != yes && input.text != no) input.text = no;
  return _pick(
    l10n.propertyValue,
    input.text,
    [yes, no],
    (v) => v,
    (v) => input.text = v,
  );
}

Future<PropertyBook?> _definition(
  BuildContext context,
  PropertyBook book, [
  PropertySpec? original,
]) {
  final inputs = _Inputs();
  final key = inputs.input(original?.key), name = inputs.input(original?.name);
  final id = original?.id ?? newId('property');
  var type = original?.type ?? CustomType.text;
  var scope = original?.scope ?? PropertyScope.component;
  var access = original?.access ?? PropertyAccess.private;
  var local = original?.local ?? false;
  var unit = original?.unit ?? DisplayUnit.V;
  var precision = original?.precision ?? 0;
  var useDefault = original?.defaultValue != null;
  final initial = inputs.input(
    useDefault
        ? original!.display(original.defaultValue!, Languages.current)
        : '',
  );
  PropertySpec spec() => PropertySpec(
    id: id,
    key: key.text.trim(),
    name: name.text.trim(),
    scope: scope,
    type: type,
    access: access,
    local: scope == PropertyScope.component && local,
    unit: type == CustomType.quantity ? unit : null,
    precision: type == CustomType.quantity ? precision : 0,
  );
  return inputs.dialog(
    context,
    original?.name ?? l10n.propertyNew,
    (set) => [
      formField(l10n.propertyTechnicalKey, key),
      formField(l10n.propertyDisplayName, name),
      _pick(
        l10n.propertyScope,
        scope,
        PropertyScope.values,
        _scope,
        (v) => set(() {
          scope = v;
          if (v != PropertyScope.component &&
              access == PropertyAccess.propose) {
            access = PropertyAccess.private;
          }
        }),
      ),
      _pick(
        l10n.propertyDataType,
        type,
        CustomType.values,
        _type,
        (v) => set(() {
          type = v;
          initial.clear();
        }),
      ),
      if (type == CustomType.quantity) ...[
        _pick(
          l10n.propertyUnit,
          unit,
          DisplayUnit.values,
          (v) => v.name,
          (v) => set(() => unit = v),
        ),
        _pick(
          l10n.propertyPrecision,
          precision,
          [0, 1, 2, 3],
          (v) => '$v',
          (v) => set(() => precision = v),
        ),
      ],
      CheckboxListTile(
        value: useDefault,
        title: Text(l10n.propertyDefault),
        onChanged: (v) => set(() => useDefault = v!),
      ),
      if (useDefault) _valueInput(type, initial),
      if (scope == PropertyScope.component) ...[
        CheckboxListTile(
          value: local,
          title: Text(l10n.propertyAllowLocal),
          onChanged: (v) => set(() => local = v!),
        ),
        Text(l10n.propertySourceHint),
      ],
      _pick(
        l10n.propertyVisibility,
        access,
        PropertyAccess.values.where(
          (v) =>
              scope == PropertyScope.component || v != PropertyAccess.propose,
        ),
        _access,
        (v) => set(() => access = v),
      ),
      if (original != null) SelectableText(original.id),
    ],
    () {
      final s = spec();
      return book.withSpec(
        useDefault
            ? PropertySpec.fromJson({
              ...s.toJson(),
              'default': encodePropertyValue(s.parse(initial.text)),
            })
            : s,
      );
    },
  );
}

typedef _TargetRow = ({String label, PropertyTarget target});
Iterable<_TargetRow> _objects(
  ProjectResolver resolver,
  PropertyScope scope,
) sync* {
  final project = resolver.project;
  switch (scope) {
    case PropertyScope.component:
      for (final c in project.components) {
        yield (
          label: '${resolver.fullDesignation(c)} · ${c.description} · ${c.id}',
          target: PropertyTarget(scope, c.id),
        );
      }
    case PropertyScope.article:
      for (final a in project.articles) {
        yield (
          label: '${a.name} · ${a.id}',
          target: PropertyTarget(scope, a.id),
        );
      }
    case PropertyScope.occurrence:
      for (final s in project.pages) {
        final page = fullPageDesignation(s);
        for (final d in s.devices) {
          yield (
            label:
                '$page · ${resolver.fullDesignation(resolver.components[d.componentId]!)} · ${d.id}',
            target: PropertyTarget(scope, d.id, sheetId: s.id),
          );
        }
      }
  }
}

enum PropertyPanel {
  definitions,
  valuesTab,
  captions;

  String get label => switch (this) {
    definitions => l10n.propertyDefinitions,
    valuesTab => l10n.propertyValues,
    captions => l10n.captionSchemes,
  };
}

Future<void> showCustomProperties(
  BuildContext context,
  EditorController app, {
  PropertyPanel panel = PropertyPanel.definitions,
  bool newCaption = false,
}) {
  final guard = FrameEditGuard(app);
  return showDialog<void>(
    context: context,
    builder: (_) => _PropertyEditor(guard, panel, newCaption),
  );
}

class _PropertyEditor extends StatefulWidget {
  const _PropertyEditor(this.guard, this.panel, this.newCaption);
  final FrameEditGuard guard;
  final PropertyPanel panel;
  final bool newCaption;
  EditorController get app => guard.app;
  @override
  State<_PropertyEditor> createState() => _PropertyEditorState();
}

class _PropertyEditorState extends State<_PropertyEditor> {
  late FrameEditGuard guard = widget.guard;
  EcadProject get project => guard.project;
  PropertyBook get book => project.propertyBook;
  late PropertyTable table = PropertyTable(ProjectResolver(project));
  late PropertyPanel panel = widget.panel;
  String? selected;
  PropertyScope? owner;
  String? error;
  String filter = '';
  final search = TextEditingController();
  (PropertyTable, PropertyScope, String?, String)? _query;
  var _matches = <_TargetRow>[];

  @override
  void initState() {
    super.initState();
    if (widget.newCaption) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && guard.check(context)) _caption();
      });
    }
  }

  List<_TargetRow> _rows(PropertyScope scope, [String? id]) {
    final query = (table, scope, id, filter);
    if (_query != query) {
      _query = query;
      _matches = <_TargetRow>[];
      _scan(query);
    }
    return _matches;
  }

  Future<void> _scan(
    (PropertyTable, PropertyScope, String?, String) query,
  ) async {
    final (source, scope, id, text) = query;
    if (!guard.current) return;
    final rows = _matches;
    final timer = Stopwatch()..start();
    var deferred = false;
    for (final r in _objects(source.resolver, scope)) {
      if (text.isEmpty ||
          foldForSearch(r.label).contains(text) ||
          id != null &&
              foldForSearch(
                _display(source.read(id, r.target)),
              ).contains(text)) {
        rows.add(r);
      }
      if (timer.elapsedMilliseconds >= 4) {
        if (deferred) setState(() {});
        deferred = true;
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted ||
            !guard.current ||
            _query != query ||
            !identical(rows, _matches)) {
          return;
        }
        timer.reset();
      }
    }
    if (deferred && guard.current && _query == query) setState(() {});
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  int _previewRequest = 0;

  Future<void> _commit(
    List<PropertyEdit> changes, {
    bool preview = false,
  }) async {
    try {
      final initial = guard;
      final request = ++_previewRequest;
      bool current() =>
          mounted &&
          _previewRequest == request &&
          identical(guard, initial) &&
          initial.current;
      if (!current()) throw const EcadException(Msg.schematicPreviewChanged);
      final trial =
          preview || project.blockDefinitions.isNotEmpty
              ? previewPropertyEdit(project, changes)
              : null;
      final effects = trial?.effects ?? const <BlockTextEffect>[];
      if (preview || effects.isNotEmpty) {
        final next = trial!.result;
        if (identical(next, project)) return;
        Iterable<String?> rows() sync* {
          yield* effects.map(describeBlockEffect);
          if (!preview) return;
          final after = PropertyTable(ProjectResolver(next));
          final readers = CaptionChanges(project, next, changes);
          for (final (i, page) in project.pages.indexed) {
            final edited = next.pages[i];
            if (identical(page, edited) &&
                readers.onUnchangedSheet(page).isEmpty) {
              continue;
            }
            final layout = SchematicLayout(after.resolver, edited);
            for (final warning in layout.captionWarnings) {
              yield warning.render();
            }
            yield null;
          }
          for (final change in changes.whereType<WriteProperty>()) {
            final a = table.read(change.propertyId, change.target),
                b = after.read(change.propertyId, change.target);
            yield '${change.target.objectId} · ${a.spec.name}\n${_display(a)} (${_source(a)}) → ${_display(b)} (${_source(b)})';
          }
          for (final change in changes.whereType<SetCaptionOverride>()) {
            yield '${fullPageDesignation(table.resolver.sheets[change.sheetId]!)} · ${change.deviceId}';
          }
          for (final o in affectedCaptions(project, next.propertyBook)) {
            final d = o.device;
            final name = table.resolver.fullDesignation(
              table.resolver.components[d.componentId]!,
            );
            yield '${fullPageDesignation(o.sheet)} · $name · ${d.id}';
          }
        }

        final items = await collectPropertyPreview(rows(), current: current);
        if (!mounted || request != _previewRequest) return;
        if (items == null || !current()) {
          setState(() => error = l10n.commandTargetChanged);
          return;
        }
        final confirmed = await showDialog<bool>(
          context: context,
          builder:
              (ctx) => AlertDialog(
                title: Text(
                  !preview
                      ? l10n.blockReview
                      : changes.first is WriteProperty
                      ? l10n.propertyImport
                      : l10n.captionAffected,
                ),
                content: SizedBox(
                  width: 560,
                  height: 340,
                  child: ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (_, i) => ListTile(title: Text(items[i])),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(l10n.cancel),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: Text(l10n.applyChanges),
                  ),
                ],
              ),
        );
        if (!mounted || confirmed != true || request != _previewRequest) return;
      }
      if (!current()) {
        setState(() => error = FrameEditGuard.staleMessage);
        return;
      }
      final apply =
          effects.isEmpty
              ? widget.app.executeEdit
              : widget.app.confirmBlockEdit;
      if (!apply(
        changes,
        () => l10n.propertySaved,
        expectedRevision: project.revision,
      )) {
        setState(() => error = widget.app.status);
        return;
      }
      setState(() {
        guard = FrameEditGuard(widget.app);
        table = PropertyTable(ProjectResolver(project));
        error = null;
        _query = null;
      });
    } on EcadException catch (e) {
      if (mounted) setState(() => error = e.message);
    }
  }

  Future<void> _edit([PropertySpec? spec]) async {
    _previewRequest++;
    final updated = await _definition(context, book, spec);
    if (!mounted || updated == null) return;
    selected = spec?.id ?? updated.specs.values.last.id;
    owner = null;
    await _commit([SetPropertyBook(updated)]);
  }

  Future<void> _write(_TargetRow row, PropertyReading value) async {
    final inputs = _Inputs(), spec = value.spec;
    final text = inputs.input(value.display(Languages.current));
    final change = await inputs.dialog(
      context,
      l10n.propertyEdit,
      (set) => [
        Text(row.label),
        Text('${spec.name} · ${_type(spec.type)} · ${_source(value)}'),
        _valueInput(spec.type, text),
        Text(l10n.propertySourceHint),
      ],
      () => table.write(spec.id, row.target, spec.parse(text.text)),
    );
    if (mounted && change != null) await _commit([change]);
  }

  Future<void> _import() async {
    _previewRequest++;
    final inputs = _Inputs(), field = inputs.input();
    final changes = await inputs.dialog(
      context,
      l10n.propertyImport,
      (_) => [
        Text(l10n.propertyImportHint),
        TextField(
          controller: field,
          minLines: 4,
          maxLines: 10,
          maxLength: 1048576,
        ),
      ],
      () => table.importJson(field.text),
      saveLabel: l10n.captionPreview,
    );
    if (mounted && changes != null) await _commit(changes, preview: true);
  }

  Widget _definitions() => Column(
    children: [
      Wrap(
        children: [
          TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(l10n.propertyNew),
            onPressed: _edit,
          ),
          TextButton.icon(
            icon: const Icon(Icons.file_upload_outlined),
            label: Text(l10n.propertyImport),
            onPressed: book.specs.isEmpty ? null : _import,
          ),
        ],
      ),
      Expanded(
        child: ListView.builder(
          itemCount: book.specs.length,
          itemBuilder: (_, i) {
            final spec = book.specs.values.elementAt(i);
            return ListTile(
              title: Text('${spec.name} · ${spec.key}'),
              subtitle: Text(
                [
                  '${_scope(spec.scope)} · ${_type(spec.type)}',
                  if (spec.unit != null) spec.unit!.name,
                  _access(spec.access),
                ].join(' · '),
              ),
              onTap: () => _edit(spec),
              trailing: IconButton(
                tooltip: l10n.propertyDelete,
                icon: const Icon(Icons.delete_outline),
                onPressed: () {
                  try {
                    _commit([SetPropertyBook(book.withoutSpec(spec.id))]);
                  } on EcadException catch (e) {
                    setState(() => error = e.message);
                  }
                },
              ),
            );
          },
        ),
      ),
    ],
  );

  Widget _search() => TextField(
    controller: search,
    decoration: InputDecoration(
      labelText: l10n.propertyFilter,
      prefixIcon: const Icon(Icons.search),
    ),
    onChanged: (v) => setState(() => filter = foldForSearch(v)),
  );

  Widget _values() {
    if (book.specs.isEmpty) {
      return Center(child: Text(l10n.propertyNoDefinition));
    }
    final spec = book.specs[selected] ?? book.specs.values.first;
    final scope = owner != null && spec.allows(owner!) ? owner! : spec.scope;
    final visible = _rows(scope, spec.id);
    return Column(
      children: [
        _pick(
          l10n.customProperties,
          spec.id,
          book.specs.keys,
          (id) => book.specs[id]!.name,
          (id) => setState(() {
            selected = id;
            owner = null;
          }),
        ),
        _pick(
          l10n.propertyOwner,
          scope,
          PropertyScope.values.where(spec.allows),
          _scope,
          (v) => setState(() => owner = v),
        ),
        _search(),
        Expanded(
          child: ListView.builder(
            itemCount: visible.length,
            itemBuilder: (_, i) {
              final row = visible[i];
              final value = table.read(spec.id, row.target);
              return ListTile(
                title: Text(row.label),
                subtitle: Text('${_display(value)} · ${_source(value)}'),
                onTap: () => _write(row, value),
                trailing:
                    value.source?.key != row.target.key
                        ? null
                        : IconButton(
                          icon: const Icon(Icons.restart_alt),
                          tooltip: l10n.propertyReset,
                          onPressed:
                              () => _commit([
                                table.write(spec.id, row.target, null),
                              ]),
                        ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _caption({
    CaptionScheme? scheme,
    DeviceOccurrence? occurrence,
  }) async {
    _previewRequest++;
    final change = await _editCaption(
      context,
      project,
      scheme: scheme,
      occurrence: occurrence,
    );
    if (mounted && change != null) await _commit([change], preview: true);
  }

  Widget _captions() {
    final rows = _rows(PropertyScope.occurrence);
    final schemes = book.schemes.values.toList();
    return Column(
      children: [
        TextButton.icon(
          icon: const Icon(Icons.add),
          onPressed: () => _caption(),
          label: Text(l10n.captionNew),
        ),
        _search(),
        Expanded(
          child: ListView.builder(
            itemCount: schemes.length + rows.length + 1,
            itemBuilder: (_, index) {
              if (index < schemes.length) {
                final s = schemes[index];
                return ListTile(
                  title: Text(s.name),
                  subtitle: Text(_kind(s.kind)),
                  onTap: () => _caption(scheme: s),
                  trailing: IconButton(
                    tooltip: l10n.captionRemove,
                    icon: const Icon(Icons.delete_outline),
                    onPressed:
                        () => _commit([
                          SetPropertyBook(book.withScheme(s.id, null)),
                        ], preview: true),
                  ),
                );
              }
              if (index == schemes.length) {
                return ListTile(title: Text(l10n.captionLocal));
              }
              final row = rows[index - schemes.length - 1];
              final page = table.resolver.sheets[row.target.sheetId!]!;
              final device = page.deviceById(row.target.objectId)!;
              return ListTile(
                title: Text(row.label),
                subtitle: Text(
                  device.captionOverride == null
                      ? book.schemes[device.captionKind]?.name ??
                          l10n.captionUseDefault
                      : l10n.captionLocal,
                ),
                onTap:
                    () => _caption(occurrence: (sheet: page, device: device)),
                trailing:
                    device.captionOverride == null
                        ? null
                        : IconButton(
                          icon: const Icon(Icons.restart_alt),
                          tooltip: l10n.captionUseDefault,
                          onPressed:
                              () => _commit([
                                SetCaptionOverride(page.id, device.id, null),
                              ]),
                        ),
              );
            },
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.customProperties),
    content: SizedBox(
      width: 650,
      height: 520,
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final tab in PropertyPanel.values)
                ChoiceChip(
                  label: Text(tab.label),
                  selected: panel == tab,
                  onSelected:
                      (_) => setState(() {
                        _previewRequest++;
                        panel = tab;
                        _query = null;
                        error = null;
                        filter = '';
                        search.clear();
                      }),
                ),
            ],
          ),
          Expanded(
            child: switch (panel) {
              PropertyPanel.definitions => _definitions(),
              PropertyPanel.valuesTab => _values(),
              PropertyPanel.captions => _captions(),
            },
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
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
}
