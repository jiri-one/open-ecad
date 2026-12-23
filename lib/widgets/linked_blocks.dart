// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import 'dialog_section.dart';
import 'frame_settings_draft.dart';
import '../l10n/language.dart';
import 'project_menu.dart';
import '../services/block_review.dart';
import '../services/library_files.dart';
import 'inventory.dart';

String describeBlockEffect(BlockTextEffect effect) {
  final kind = switch (effect.kind) {
    BlockTextEffectKind.restore => l10n.blockRestoreText,
    BlockTextEffectKind.binding => l10n.blockBindingChange,
    BlockTextEffectKind.local => l10n.blockLocalText,
    BlockTextEffectKind.publish => l10n.blockPublishText,
    BlockTextEffectKind.output => l10n.blockPrintedText,
  };
  String value(String? s) => s == null ? '—' : '“$s”';
  return [
    kind,
    if (effect.printedField case final field?) ...[
      switch (field.kind) {
        PrintedFieldKind.graphic => l10n.textTool,
        PrintedFieldKind.designation => l10n.designation,
        PrintedFieldKind.description => l10n.descriptionLabel,
        PrintedFieldKind.subtitle => l10n.blockDeviceSubtitle,
        PrintedFieldKind.address => l10n.blockDeviceAddress,
        PrintedFieldKind.number => l10n.terminalNumber,
        PrintedFieldKind.wireNumber => l10n.wireNumberSearch,
        PrintedFieldKind.caption =>
          '${l10n.captionField} ${field.captionNumber}',
        PrintedFieldKind.pin => l10n.symbolPinLabel,
      },
      if (field.portId case final id?) id,
      if (field.mounting case final location?) ...[
        location.sheetId,
        location.placementId,
      ],
    ],
    if (effect.instanceId case final id?) id,
    effect.memberId ?? effect.key,
    '${value(effect.before)} → ${value(effect.after)}',
    if (effect.kind != BlockTextEffectKind.output &&
        effect.previousRendered != effect.rendered)
      '${l10n.blockPrintedText} · ${value(effect.previousRendered)} → ${value(effect.rendered)}'
    else if (effect.rendered case final text? when text != effect.after)
      text,
  ].join(' · ');
}

BlockEditReview reviewDrawingChanges(
  BuildContext context,
  EditorController app,
) => (effects, apply) {
  if (!context.mounted) return;
  showDocumentEditorDialog(
    context,
    app,
    (guard) => Builder(
      builder:
          (context) => AlertDialog(
            title: Text(l10n.blockReview),
            content: SizedBox(
              width: 520,
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: effects.length,
                itemBuilder: (_, i) => Text(describeBlockEffect(effects[i])),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.pop(context);
                  if (guard.check(context)) apply();
                },
                child: Text(l10n.apply),
              ),
            ],
          ),
    ),
  );
};

enum BlockAction {
  edit,
  template,
  refresh;

  String get label => switch (this) {
    edit => l10n.editBlockDefinition,
    template => l10n.blockTemplateEditor,
    refresh => l10n.blockRefreshAll,
  };
}

String blockTitle(BlockDefinition d) => '${d.name} · ${d.variant}';

Map<String, List<({Sheet sheet, BlockInstance instance})>> blockUpdates(
  EcadProject project,
) {
  final updates = <String, List<({Sheet sheet, BlockInstance instance})>>{};
  final latest = project.latestBlocks;
  final outdated = {
    for (final d in project.blockDefinitions)
      if (latest[d.variantId] != d) d.revisionId: d.variantId,
  };
  if (outdated.isEmpty) return updates;
  for (final sheet in project.pages) {
    for (final instance in sheet.blocks) {
      if (outdated[instance.revisionId] case final id?) {
        (updates[id] ??= []).add((sheet: sheet, instance: instance));
      }
    }
  }
  return updates;
}

Future<void> showLinkedBlocks(
  BuildContext context,
  EditorController app, {
  String? reviewInstanceId,
  bool capture = false,
  (BlockAction, BlockDefinition)? action,
}) {
  final sheet = app.sheet;
  return showDocumentEditorDialog(
    context,
    app,
    (guard) => _Blocks(guard, sheet, reviewInstanceId, capture, action),
  );
}

class _Blocks extends StatefulWidget {
  const _Blocks(
    this.guard,
    this.page,
    this.reviewInstanceId,
    this.capture,
    this.action,
  );
  final (BlockAction, BlockDefinition)? action;
  final bool capture;
  final String? reviewInstanceId;
  final Sheet page;
  final FrameEditGuard guard;
  Set<String> get selection => guard.selection;
  @override
  State<_Blocks> createState() => _BlocksState();
}

String _type(BlockValue kind) => switch (kind) {
  BlockValue.text => l10n.blockValueText,
  BlockValue.number => l10n.blockValueNumber,
  BlockValue.boolean => l10n.blockValueBoolean,
  BlockValue.article => l10n.blockValueArticle,
  BlockValue.terminalSignal => l10n.blockValueSignal,
};

class _Parameter {
  _Parameter(this.key, [BlockParameter? param])
    : type = param?.type ?? BlockValue.text,
      required = param?.required ?? false,
      target = param?.target,
      raw = param?.initial;
  String key;
  BlockValue type;
  bool required;
  String? target;
  Object? raw;
  BlockParameter build() => BlockParameter(
    key.trim(),
    type,
    required: required,
    target: target,
    initial: type == BlockValue.article && raw == '' ? null : _parse(type, raw),
  );
}

Object? _parse(BlockValue type, Object? value) {
  if (value == null) return null;
  if (type == BlockValue.number) {
    return value == '' ? null : blockDecimal(value);
  }
  return value;
}

class _TemplateDraft {
  _TemplateDraft(this.template)
    : literals = template.literals.toList(),
      parameters = template.parameters.toList();
  final BlockTextTemplate template;
  final List<String> literals, parameters;
  BlockTextTemplate build() => BlockTextTemplate(literals, parameters);
  bool get changed =>
      !listEquals(literals, template.literals) ||
      !listEquals(parameters, template.parameters);

  void insert(int index, String key) {
    parameters.insert(index, key);
    literals.insert(index + 1, '');
  }

  void remove(int index) {
    parameters.removeAt(index);
    literals[index] += literals.removeAt(index + 1);
  }
}

class _TemplateEditor extends StatelessWidget {
  const _TemplateEditor({
    required this.id,
    required this.draft,
    required this.changed,
    this.options,
  });
  final String id;
  final _TemplateDraft draft;
  final VoidCallback changed;
  final List<_Parameter>? options;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Wrap(
      key: ValueKey((id, draft.parameters.length)),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 12,
      children: [
        for (final (i, literal) in draft.literals.indexed) ...[
          if (i > 0)
            Chip(
              label: Text('\${${draft.parameters[i - 1]}}'),
              onDeleted:
                  options == null
                      ? null
                      : () {
                        draft.remove(i - 1);
                        changed();
                      },
            ),
          SizedBox(
            width: 210,
            child: TextFormField(
              key: ValueKey(('blockText', id, i)),
              initialValue: literal,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(
                labelText: l10n.blockTemplateSegment('${i + 1}'),
              ),
              onChanged: (text) {
                draft.literals[i] = text;
                if (options == null) changed();
              },
            ),
          ),
          if (options case final choices? when choices.isNotEmpty)
            ProjectMenuButton<String>(
              target: (draft, i),
              key: ValueKey(('blockInsert', id, i)),
              tooltip: l10n.blockInsertParameter,
              icon: const Icon(Icons.add_circle_outline),
              itemBuilder:
                  (_) => [
                    for (final p in choices)
                      if (p.key.trim().isNotEmpty &&
                          p.type != BlockValue.article &&
                          p.type != BlockValue.terminalSignal)
                        PopupMenuItem(
                          value: p.key.trim(),
                          child: Text(p.key.trim()),
                        ),
                  ],
              onSelected: (key) {
                draft.insert(i, key);
                changed();
              },
            ),
        ],
      ],
    ),
  );
}

class _BlocksState extends State<_Blocks> {
  GlobalKey? templateSection;
  late final updates = blockUpdates(project);

  @override
  void initState() {
    super.initState();
    if (widget.action case (final action, final d)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (action == BlockAction.refresh) {
          refresh(d);
        } else {
          if (action == BlockAction.template) {
            templateSection = revealDialogSection();
          }
          start(d: d);
        }
      });
    } else if (widget.capture) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) start();
      });
    } else if (widget.reviewInstanceId case final id?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        attempt(() {
          for (final sheet in project.pages) {
            for (final instance in sheet.blocks) {
              if (instance.id != id) continue;
              check(
                [SaveBlock(sheet.id, id)],
                () => l10n.blockSaveBack,
                info: [
                  blockTitle(project.blockRevision(instance.revisionId)),
                  sheet.number,
                ],
              );
              return;
            }
          }
          throw staleBlock;
        });
      });
    }
  }

  EditorController get app => widget.guard.app;
  EcadProject get project => widget.guard.project;
  Sheet get page => widget.page;
  bool get current => widget.guard.current;
  final parameters = <_Parameter>[];
  final templates = <String, _TemplateDraft>{};
  final pins = <TerminalRef, String>{};
  final inputs = <String, Object?>{};
  final defaults = <String>{};
  final restoreText = <String>{};
  final resets = <String, int>{};
  final remap = <String, String>{};
  SchematicSelection? source;
  BlockDefinition? editing, proposed, imported;
  BlockInstance? instance;
  var name = '', variant = '';
  var newVariant = false;
  LocalizedText? error;
  bool conflict = false;
  LocalizedText? label;
  List<EcadCommand>? pending;
  LinkedPlacement? placement;
  BlockReview? preview;
  bool checking = false;
  int _previewGeneration = 0;
  List<String> details = [];
  Map<String, String> initialOverrides = const {};
  Map<String, BlockTextOrigin> textOrigins = const {};
  Map<String, BlockRendering> initialRenderings = const {};
  String tag(EcadProject data, String id) =>
      ProjectResolver(data).components[id]?.designation ?? id;
  String endpoint(EcadProject data, TerminalRef pin) {
    final d = data.pages.single.deviceById(pin.deviceId)!;
    return '${tag(data, d.componentId)} · ${pin.portId}';
  }

  void attempt(VoidCallback action) {
    if (!current) {
      setState(
        () =>
            error =
                () =>
                    widget.guard.active
                        ? l10n.replacementStale
                        : l10n.commandTargetChanged,
      );
      return;
    }
    try {
      error = null;
      conflict = false;
      action();
    } catch (e) {
      showError(e);
    }
  }

  void showError(Object e) {
    conflict =
        e is EcadException &&
        const {
          'block_conflict',
          'block_pin',
          'block_wiring_changed',
        }.contains(e.code);
    if (mounted) setState(() => error = () => errorText(e));
  }

  void reset() {
    ++_previewGeneration;
    setState(() {
      checking = false;
      error = null;
      if (label != null) {
        pending = null;
        placement = null;
        preview = null;
        label = null;
        details = [];
      } else {
        imported = null;
        source = null;
        editing = null;
        proposed = null;
        instance = null;
      }
    });
  }

  bool get editingValues =>
      instance != null &&
      proposed != null &&
      instance!.revisionId == proposed!.revisionId &&
      proposed!.parameters.isNotEmpty &&
      restoreText.isEmpty &&
      remap.isEmpty;

  void showResult(
    EcadCommand operation,
    List<EcadCommand> commands,
    BlockReview changes,
    List<BlockTextEffect> effects,
    LocalizedText action,
    List<String> info,
  ) {
    if (editingValues &&
        operation is UpdateBlock &&
        operation.instances.length == 1 &&
        operation.instances.single == instance!.id &&
        commands.every((c) => c is UpdateSheet || c is UpdateComponent) &&
        changes.onlyParameterValues(instance!, effects)) {
      apply(commands, action);
      return;
    }
    setState(() {
      preview = changes;
      pending = operation is SaveBlock ? [operation] : commands;
      label = action;
      details = [...info, ...effects.map(describeBlockEffect)];
    });
  }

  void check(
    List<EcadCommand> commands,
    LocalizedText action, {
    List<String> info = const [],
  }) {
    final generation = ++_previewGeneration;
    checking = false;
    final op = commands.single;
    if (op is UpdateBlock &&
        (kIsWeb ||
            op.instances.length > 1 ||
            page.graphics.length > 200 ||
            project.blockDefinitions.any((d) => d.members.length > 200) ||
            project.pages.length > 20 ||
            project.components.length > 200)) {
      checkBatch(op, action, info, generation);
      return;
    }
    final List<EcadCommand> batch;
    try {
      batch = op is BlockOperation ? expandBlock(project, op) : commands;
    } on BlockTextConflict catch (conflict) {
      if (op is! SaveBlock) rethrow;
      confirmTextBinding(op, conflict, action, info);
      return;
    }
    final effects = <BlockTextEffect>[];
    final engine = ProjectEngine(project, prepareIndex: false)..execute(
      batch,
      expectedRevision: project.revision,
      confirmBlockText: (effect) {
        effects.add(effect);
        return effect.confirm();
      },
    );
    showResult(
      op,
      batch,
      BlockReview(project, engine.project),
      effects,
      action,
      info,
    );
  }

  Future<void> checkBatch(
    UpdateBlock op,
    LocalizedText action,
    List<String> info,
    int generation,
  ) async {
    bool active() => mounted && generation == _previewGeneration;
    setState(() => checking = true);
    try {
      final result = await prepareBlockUpdate(
        project,
        op,
        BlockReview.prepare,
        cancelled: () => !active() || !current,
      );
      if (!active()) return;
      attempt(
        () => showResult(
          op,
          result.commands,
          result.changes,
          result.effects,
          action,
          info,
        ),
      );
    } catch (e) {
      if (active()) attempt(() => showError(e));
    } finally {
      if (active()) setState(() => checking = false);
    }
  }

  Future<void> confirmTextBinding(
    SaveBlock op,
    BlockTextConflict conflict,
    LocalizedText action,
    List<String> info,
  ) async {
    final draft = _TemplateDraft(conflict.binding);
    final accepted = await showDialog<bool>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, update) => AlertDialog(
                  title: Text(l10n.blockSaveBack),
                  content: SizedBox(
                    width: 580,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tag(project, conflict.id)),
                          heading(l10n.blockOriginalTemplate),
                          Text(conflict.template),
                          heading(l10n.blockRenderedText),
                          Text(conflict.rendered),
                          heading(l10n.blockEditedText),
                          Text(conflict.edited),
                          const SizedBox(height: 12),
                          Text(l10n.blockLiteralWarning),
                          heading(l10n.blockTemplateEditor),
                          Text(l10n.blockTemplateHint),
                          _TemplateEditor(
                            id: conflict.id,
                            draft: draft,
                            changed: () => update(() {}),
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
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(l10n.blockKeepLiteral),
                    ),
                    FilledButton(
                      autofocus: true,
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(
                        draft.changed
                            ? l10n.blockUseTemplate
                            : l10n.blockKeepBinding,
                      ),
                    ),
                  ],
                ),
          ),
    );
    if (!mounted || accepted == null) return;
    attempt(
      () => check(
        [
          op.confirm(
            accepted ? conflict.keep(draft.literals) : conflict.fixed(),
          ),
        ],
        action,
        info: [
          ...info,
          accepted
              ? '${conflict.edited} → ${draft.build().original}'
              : '${conflict.template} → ${conflict.edited}',
        ],
      ),
    );
  }

  void confirm() => attempt(() {
    if (placement case final insert?) {
      Navigator.pop(context);
      app.beginLinkedBlock(insert);
    } else {
      apply(pending!, label!);
    }
  });

  void apply(List<EcadCommand> commands, LocalizedText action) {
    if (app.confirmBlockEdit(
      commands,
      action,
      expectedRevision: project.revision,
    )) {
      Navigator.pop(context);
    } else {
      setState(() => error = app.statusText);
    }
  }

  void start({BlockDefinition? d, bool variantCopy = false}) {
    attempt(() {
      if (d == null && page.locked) {
        throw lockedSheetError(page);
      }
      final selection =
          d?.source ??
          SchematicSelection.capture(
            project,
            page,
            widget.selection,
            includeSuppliers: true,
            preserveBlocks: false,
          );
      setState(() {
        editing = d;
        source = selection;
        newVariant = variantCopy;
        name = d?.name ?? '';
        variant = variantCopy ? '' : d?.variant ?? 'A';
        final inherited =
            d == null
                ? BlockDefinition.inheritedText(project, page, selection)
                : null;
        final fields = d?.templates ?? inherited!.templates;
        initialOverrides = d?.initialOverrides ?? inherited!.overrides;
        textOrigins = inherited?.origins ?? const {};
        initialRenderings = d?.initialRenderings ?? inherited!.renderings;
        templates.clear();
        for (final e in BlockDefinition.textFields(selection.data).entries) {
          templates[e.key] = _TemplateDraft(
            fields[d?.key(e.key) ?? e.key] ?? BlockTextTemplate([e.value], []),
          );
        }
        parameters
          ..clear()
          ..addAll(
            (d?.parameters ?? inherited!.parameters).map(
              (p) => _Parameter(p.key, p),
            ),
          );
        final existing = {
          if (d != null)
            for (final e in d.pins.entries) e.value: e.key,
        };
        pins.clear();
        for (final e in freeBlockPins(selection.sheet).entries) {
          pins[e.value] = d == null ? e.key : existing[e.value] ?? '';
        }
      });
    });
  }

  void define() => attempt(() {
    final d = editing;
    final exposed = <String, TerminalRef>{};
    for (final e in pins.entries) {
      final key = e.value.trim();
      if (key.isEmpty) continue;
      if (exposed.containsKey(key)) throw invalidBlock;
      exposed[key] = e.key;
    }
    final params = parameters.map((p) => p.build()).toList();
    final fields = {
      for (final e in templates.entries)
        d?.key(e.key) ?? e.key: e.value.build(),
    };
    final keys = d?.keys ?? const <String, String>{};
    final overrides = {
      for (final e in templates.entries)
        if (!e.value.changed)
          if (initialOverrides[d?.key(e.key) ?? e.key] case final value?)
            d?.key(e.key) ?? e.key: value,
    };
    final definition = BlockDefinition(
      familyId: d?.familyId ?? newId('family'),
      variantId: d == null || newVariant ? newId('variant') : d.variantId,
      sourceFamilyId: newVariant ? null : d?.sourceFamilyId,
      sourceVariantId: newVariant ? null : d?.sourceVariantId,
      revisionId: newId('revision'),
      source: BlockDefinition.withText(
        source!,
        fields,
        keys: keys,
      ).forBlock(project, params),
      templates: {
        for (final e in fields.entries)
          if (e.value.parameters.isNotEmpty) e.key: e.value,
      },
      initialRenderings: BlockDefinition.retainedRenderings(
        initialRenderings,
        fields,
        params,
        overrides,
      ),
      initialOverrides: overrides,
      textOrigins: {
        for (final key in overrides.keys)
          if (textOrigins[key] case final origin?) key: origin,
      },
      name: name.trim(),
      variant: variant.trim(),
      keys: keys,
      pins: exposed,
      parameters: params,
    );
    check(
      [DefineBlock(definition, basedOn: newVariant ? null : d?.revisionId)],
      () => l10n.blockDefinitionSaved,
      info: [
        ...summary(definition),
        for (final e in templates.entries)
          if (e.value.changed)
            '${tag(source!.data, e.key)} · ${e.value.template.original} → ${e.value.build().original}',
      ],
    );
  });
  List<String> summary(BlockDefinition d) => [
    blockTitle(d),
    l10n.blockChangesCount('${d.source.objectIds.length}'),
    for (final p in d.parameters)
      '${p.key} · ${_type(p.type)}${p.required ? ' *' : ''}',
    for (final e in d.pins.entries)
      '${e.key} → ${endpoint(d.source.data, e.value)}',
  ];
  void values(BlockDefinition d, [BlockInstance? b]) {
    setState(() {
      proposed = d;
      instance = b;
      remap.clear();
      defaults.clear();
      restoreText.clear();
      resets.clear();
      error = null;
      inputs
        ..clear()
        ..addAll({
          for (final p in d.parameters)
            p.key:
                b?.values[p.key] ??
                (p.type == BlockValue.article ? null : p.initial),
        });
    });
  }

  void simulate() => attempt(() {
    final d = proposed!, b = instance;
    final args = <String, Object>{
      for (final p in d.parameters)
        if (_parse(p.type, inputs[p.key]) case final value?) p.key: value,
    };
    if (b == null) {
      final insert = prepareLinkedBlock(project, page, d, values: args);
      final extras = insert.dependencies;
      final previewProject = project.copyWith(
        components: [...project.components, ...insert.preview.components],
        articles: [
          ...project.articles,
          for (final c in extras.whereType<AddArticles>()) ...c.articles,
        ],
        terminalStrips: [
          ...project.terminalStrips,
          for (final c in extras.whereType<AddTerminalStrip>()) c.strip,
        ],
      );
      final changes = BlockReview(project, previewProject);
      setState(() {
        placement = insert;
        preview = changes;
        label = () => l10n.blockPlace;
        details = [
          ...summary(d),
          for (final c in insert.preview.components)
            '${c.designation ?? ''} · ${c.description}',
        ];
      });
    } else {
      check(
        [
          UpdateBlock(
            [b.id],
            values: args,
            ports: remap,
            restoreText: restoreText,
            defaults: {
              ...defaults,
              for (final p in d.parameters)
                if (p.type == BlockValue.article && inputs[p.key] == null)
                  p.key,
            },
          ),
        ],
        () => l10n.blockRefresh,
        info: summary(d),
      );
    }
  });
  Future<void> file([BlockDefinition? d]) async {
    try {
      if (d == null) {
        final raw = await readLibrary(l10n.blockFile, blockExtension);
        if (raw == null || !mounted) return;
        final incoming = BlockTransferIndex(
          project,
        ).resolve(BlockDefinition.decode(raw));
        attempt(
          () => setState(() {
            imported = incoming;
            name = incoming.name;
          }),
        );
      } else {
        await saveLibrary(blockTitle(d), blockExtension, d.encode());
      }
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              error = () => e is EcadException ? e.message : l10n.libraryFailed,
        );
      }
    }
  }

  void install(
    BlockDefinition incoming,
    BlockDefinition? local, {
    bool copy = false,
  }) => attempt(() {
    if (!copy &&
        project.blockDefinitions.any(
          (d) => d.revisionKey == incoming.revisionKey,
        )) {
      setState(() => error = () => l10n.blockNoChanges);
      return;
    }
    final d =
        copy
            ? incoming.revise(
              name: name.trim(),
              familyId: newId('family'),
              variantId: newId('variant'),
            )
            : BlockTransferIndex(project).resolve(incoming, adopt: local);
    check(
      [DefineBlock(d, basedOn: copy ? null : local?.revisionId)],
      () => l10n.blockDefinitionSaved,
      info: summary(d),
    );
  });
  Widget icon(String text, IconData icon, VoidCallback action) =>
      IconButton(tooltip: text, icon: Icon(icon, size: 19), onPressed: action);
  Widget heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
  Widget pick<T>(
    String text,
    T? value,
    Map<T, String> options,
    void Function(T?) changed,
  ) => DropdownButtonFormField<T>(
    key: ValueKey((text, value, options.length)),
    isExpanded: true,
    initialValue: options.containsKey(value) ? value : null,
    decoration: InputDecoration(labelText: text),
    items: [
      for (final e in options.entries)
        DropdownMenuItem(
          value: e.key,
          child: Text(e.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: changed,
  );
  Widget field(String text, String value, void Function(String) changed) =>
      TextFormField(
        initialValue: value,
        decoration: InputDecoration(labelText: text),
        onChanged: changed,
      );
  Widget input(
    String text,
    BlockValue type,
    Object? value,
    void Function(Object?) changed,
  ) {
    if (type == BlockValue.article) {
      final choosing = proposed != null;
      const useDefault = '*';
      return pick<String>(
        text,
        (value as String?) ?? (choosing ? useDefault : ''),
        {
          if (choosing) useDefault: l10n.blockUseDefault,
          '': l10n.blockUnassigned,
          for (final a in [...project.articles, ...?source?.data.articles])
            a.id: '${a.name} · ${a.partNumber ?? a.id}',
        },
        (v) => changed(v == useDefault ? null : v),
      );
    }
    if (type == BlockValue.boolean) {
      return pick<bool>(text, value as bool?, {
        true: l10n.blockTrue,
        false: l10n.blockFalse,
      }, changed);
    }
    return field(
      text,
      type == BlockValue.number && value != null
          ? localDecimal('$value')
          : value as String? ?? '',
      changed,
    );
  }

  List<Widget> get editor {
    final data = source!.data;
    String key(String id) => editing?.key(id) ?? id;
    return [
      field(l10n.name, name, (s) => name = s),
      field(l10n.blockVariant, variant, (s) => variant = s),
      heading(l10n.blockValues),
      Text(l10n.blockInputs(blockParameterExample)),
      for (final p in parameters)
        Column(
          key: ObjectKey(p),
          children: [
            Row(
              children: [
                Expanded(
                  child: field(l10n.blockParameterKey, p.key, (s) => p.key = s),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: pick<BlockValue>(
                    l10n.blockValues,
                    p.type,
                    {for (final t in BlockValue.values) t: _type(t)},
                    (t) => setState(() {
                      p.type = t!;
                      p.raw = null;
                      p.target = null;
                    }),
                  ),
                ),
                icon(
                  l10n.libraryRemove,
                  Icons.remove_circle_outline,
                  () => setState(() => parameters.remove(p)),
                ),
              ],
            ),
            if (p.type == BlockValue.article ||
                p.type == BlockValue.terminalSignal)
              pick<String>(l10n.blockBinding, p.target, {
                for (final c in data.components)
                  if (p.type == BlockValue.article)
                    key(c.id): tag(data, c.id)
                  else
                    for (final t
                        in c.electrical?.terminals ?? <ComponentTerminal>[])
                      key(t.id): '${tag(data, c.id)} · ${t.designation}',
              }, (v) => p.target = v),
            Row(
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(p.type),
                    child: input(
                      l10n.blockDefault,
                      p.type,
                      p.raw,
                      (v) => p.raw = v,
                    ),
                  ),
                ),
                Checkbox(
                  value: p.required,
                  onChanged: (v) => setState(() => p.required = v!),
                ),
                Text(l10n.blockRequired),
              ],
            ),
          ],
        ),
      TextButton(
        onPressed: () => setState(() => parameters.add(_Parameter(''))),
        child: Text(l10n.blockAddParameter),
      ),
      if (pins.isNotEmpty) ...[
        heading(l10n.blockPinKey),
        Text(l10n.blockPinHelp),
        for (final e in pins.entries)
          field(endpoint(data, e.key), e.value, (v) => pins[e.key] = v),
      ],
      if (templates.isNotEmpty) ...[
        KeyedSubtree(
          key: templateSection,
          child: heading(l10n.blockTemplateEditor),
        ),
        Text(l10n.blockTemplateHint),
        for (final e in templates.entries) ...[
          heading(tag(data, e.key)),
          if (initialOverrides[editing?.key(e.key) ?? e.key] case final local?)
            Text(l10n.blockCapturedOverride(local)),
          _TemplateEditor(
            id: e.key,
            draft: e.value,
            options: parameters,
            changed: () => setState(() {}),
          ),
        ],
      ],
    ];
  }

  List<Widget> settings(BlockDefinition d) {
    final b = instance;
    final old = b == null ? null : project.blockRevision(b.revisionId);
    return [
      heading(blockTitle(d)),
      if (d.parameters.isNotEmpty) heading(l10n.blockValues),
      for (final p in d.parameters) ...[
        if (p.type == BlockValue.article && p.initial is String)
          Text(
            '${l10n.blockDefault} · ${d.source.data.articleById(p.initial! as String)!.name}',
          ),
        Row(
          children: [
            Expanded(
              child: KeyedSubtree(
                key: ValueKey((p.key, resets[p.key] ?? 0)),
                child: input(
                  '${p.key} · ${_type(p.type)}${p.required ? ' *' : ''}',
                  p.type,
                  inputs[p.key] ??
                      (defaults.contains(p.key) ? p.initial : null),
                  (v) {
                    defaults.remove(p.key);
                    inputs[p.key] = v;
                  },
                ),
              ),
            ),
            if (p.type != BlockValue.article)
              icon(
                l10n.blockUseDefault,
                Icons.restore,
                () => setState(() {
                  inputs.remove(p.key);
                  defaults.add(p.key);
                  resets[p.key] = (resets[p.key] ?? 0) + 1;
                }),
              ),
          ],
        ),
      ],
      if (b != null)
        for (final e in b.textStates.entries)
          if (e.value != null && d.textByKey.containsKey(e.key))
            CheckboxListTile(
              key: ValueKey(('restoreText', b.id, e.key)),
              title: Text(l10n.blockRestoreText),
              subtitle: Text(
                '${tag(project, b.ids[e.key]!)} · ${e.value} → ${d.textByKey[e.key]}',
              ),
              value: restoreText.contains(e.key),
              onChanged:
                  (value) => setState(() {
                    if (value == true) {
                      restoreText.add(e.key);
                    } else {
                      restoreText.remove(e.key);
                    }
                  }),
            ),
      if (d.pins.isNotEmpty || old?.pins.isNotEmpty == true) ...[
        heading(l10n.blockPinKey),
        Text(l10n.blockPinHelp),
        if (old != null)
          for (final e in old.pins.entries)
            pick<String>(
              l10n.symbolPinRoute(e.key),
              remap[e.key] ?? '',
              {
                '': '—',
                for (final p in d.pins.entries)
                  p.key: '${p.key} · ${endpoint(d.source.data, p.value)}',
              },
              (v) => setState(() {
                if (v == '') {
                  remap.remove(e.key);
                } else {
                  remap[e.key] = v!;
                }
              }),
            )
        else
          for (final e in d.pins.entries)
            Text('${e.key} · ${endpoint(d.source.data, e.value)}'),
      ],
    ];
  }

  List<Widget> get library => [
    Wrap(
      children: [
        FilledButton.tonal(
          onPressed: widget.selection.isEmpty ? null : () => start(),
          child: Text(l10n.blockCapture),
        ),
        TextButton.icon(
          onPressed: () => file(),
          icon: const Icon(Icons.file_open_outlined),
          label: Text(l10n.libraryLoad),
        ),
      ],
    ),
    Text(
      project.blockDefinitions.isEmpty
          ? l10n.noLinkedBlocks
          : l10n.blockCaptureHelp,
    ),
    for (final d in project.latestBlocks.values) ...group(d),
  ];
  void refresh(BlockDefinition d) => attempt(() {
    final stale = updates[d.variantId]!;
    check(
      [UpdateBlock(stale.map((u) => u.instance.id).toList())],
      () => l10n.blockRefreshAll,
      info: [
        blockTitle(d),
        l10n.blockAffected,
        stale.map((u) => u.sheet.number).toSet().join(', '),
      ],
    );
  });

  List<Widget> group(BlockDefinition d) {
    final uses = project.blockUses(d.variantId).toList();
    final affected = uses.map((u) => u.sheet.number).toSet().join(', ');
    final count =
        project.blockDefinitions
            .where((v) => v.variantId == d.variantId)
            .length;
    return [
      const Divider(),
      heading(blockTitle(d)),
      Text('${l10n.blockRevisionList} · $count'),
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton(
            onPressed: () => values(d),
            child: Text(l10n.blockPlace),
          ),
          TextButton(
            onPressed: () => start(d: d),
            child: Text(l10n.editBlockDefinition),
          ),
          if (updates.containsKey(d.variantId))
            TextButton(
              onPressed: () => refresh(d),
              child: Text(l10n.blockRefreshAll),
            ),
          icon(
            l10n.blockNewVariant,
            Icons.copy,
            () => start(d: d, variantCopy: true),
          ),
          icon(l10n.librarySave, Icons.save_alt, () => file(d)),
          icon(
            l10n.libraryRemove,
            Icons.delete_outline,
            () => attempt(
              () => check(
                [DeleteBlock(d.variantId, detach: uses.isNotEmpty)],
                () => uses.isEmpty ? l10n.libraryRemove : l10n.blockDeleteUsed,
                info: [
                  blockTitle(d),
                  if (uses.isNotEmpty) Msg.blockInUse(affected).render(),
                ],
              ),
            ),
          ),
        ],
      ),
      if (uses.isNotEmpty) heading(l10n.blockInstances),
      for (final u in uses) row(u.sheet, u.instance, d),
    ];
  }

  Widget row(Sheet sheet, BlockInstance b, BlockDefinition d) {
    final old = project.blockRevision(b.revisionId);
    final selection = {
      for (final source in old.source.objectIds) b.ids[old.key(source)]!,
    };
    final selected = widget.selection.intersection(selection).isNotEmpty;
    final extra =
        selected ? widget.selection.difference(selection) : <String>{};
    final tags = [
      for (final c in old.source.data.components)
        tag(project, b.ids[old.key(c.id)]!),
    ];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      selected: selected,
      title: Text('${sheet.number} · ${sheet.name} · ${tags.join(', ')}'),
      subtitle: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(d == old ? l10n.blockCurrent : l10n.blockOutdated),
          icon(
            l10n.blockWhich,
            Icons.center_focus_strong,
            () => attempt(() {
              Navigator.pop(context);
              app.setSheet(sheet.id);
              app.select(selection);
            }),
          ),
          icon(l10n.blockRefresh, Icons.sync, () => values(d, b)),
          if (d == old)
            icon(
              l10n.blockSaveBack,
              Icons.upload_outlined,
              () => attempt(
                () => check(
                  [SaveBlock(sheet.id, b.id, members: extra)],
                  () => l10n.blockSaveBack,
                  info: [
                    blockTitle(d),
                    if (extra.isNotEmpty) l10n.blockSaveMore,
                    ...tags,
                  ],
                ),
              ),
            ),
          icon(
            l10n.blockDetach,
            Icons.link_off,
            () => attempt(
              () => check(
                [DetachBlock(sheet.id, b.id)],
                () => l10n.blockDetach,
                info: [blockTitle(d), sheet.number, ...tags],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> review() {
    final changes = preview!;
    return [
      if (pending?.singleOrNull case DefineBlock(:final definition)) ...[
        heading(l10n.blockDefinitionPreview),
        if (project.blockUses(definition.variantId).isNotEmpty)
          Text(l10n.blockInstanceUpdateHint),
      ] else
        heading(label!()),
      for (final line in details) Text(line),
      if (!changes.changed) Text(l10n.blockNoChanges),
      if (placement != null ||
          pending!.any((c) => c is UpdateSheet || c is LinkBlock)) ...[
        heading(l10n.blockMemberChanges),
        for (final line in changes.drawing) Text(line),
        for (final line in changes.members) Text(line),
      ],
      heading(l10n.blockBom),
      ...materialChangeRows(changes.materials),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (checking) {
      return AlertDialog(
        title: Text(l10n.blockReview),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(l10n.blockUpdating),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              ++_previewGeneration;
              Navigator.pop(context);
            },
            child: Text(l10n.cancel),
          ),
        ],
      );
    }
    final incoming = imported;
    final local = incoming == null ? null : project.blockConflictFor(incoming);
    final reviewing = label != null;
    final first =
        !reviewing && incoming == null && source == null && proposed == null;
    final children =
        reviewing
            ? review()
            : source != null
            ? editor
            : proposed != null
            ? settings(proposed!)
            : incoming != null
            ? <Widget>[
              if (local != null) ...[
                heading(l10n.libraryLocal),
                for (final line in summary(local)) Text(line),
              ],
              heading(l10n.libraryIncoming),
              for (final line in summary(incoming)) Text(line),
              if (local != null)
                field(l10n.libraryNewName, name, (v) => name = v),
            ]
            : library;
    return AlertDialog(
      title: Text(reviewing ? l10n.blockReview : l10n.linkedBlocks),
      content: SizedBox(
        width: 640,
        height: 490,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child:
                  children.length > 40 && (reviewing || first)
                      ? ListView.builder(
                        key: ValueKey((label, first)),
                        itemCount: children.length,
                        itemBuilder: (_, index) => children[index],
                      )
                      : SingleChildScrollView(
                        key: ValueKey((label, source, incoming, proposed)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: children,
                        ),
                      ),
            ),
            if (error case final message?)
              Text(
                message(),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: first ? () => Navigator.pop(context) : reset,
          child: Text(
            first
                ? l10n.close
                : !reviewing && local != null
                ? l10n.symbolKeepLocal
                : l10n.cancel,
          ),
        ),
        if (conflict && error != null && instance != null)
          TextButton(
            onPressed:
                () => attempt(() {
                  final b = instance!;
                  final sheet = project.pages.singleWhere(
                    (s) => s.blocks.contains(b),
                  );
                  check(
                    [DetachBlock(sheet.id, b.id)],
                    () => l10n.blockDetach,
                    info: [blockTitle(proposed!), sheet.number],
                  );
                }),
            child: Text(l10n.blockDetach),
          ),
        if (reviewing)
          FilledButton(
            onPressed: confirm,
            child: Text(placement != null ? l10n.blockPlace : l10n.apply),
          )
        else if (incoming != null) ...[
          if (local != null)
            TextButton(
              onPressed: () => install(incoming, local, copy: true),
              child: Text(l10n.blockImportNew),
            ),
          FilledButton(
            onPressed: () => install(incoming, local),
            child: Text(
              local == null ? l10n.libraryChanges : l10n.symbolUseLibrary,
            ),
          ),
        ] else if (!first)
          FilledButton(
            onPressed: source != null ? define : simulate,
            child: Text(editingValues ? l10n.apply : l10n.libraryChanges),
          ),
      ],
    );
  }
}
