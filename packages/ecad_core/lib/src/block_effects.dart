// SPDX-License-Identifier: GPL-3.0-or-later
part of 'engine.dart';

enum BlockTextEffectKind { binding, local, restore, publish, output }

final class BlockTextEffect {
  BlockTextEffect._(
    this.project,
    this.kind,
    this.revisionId,
    this.key,
    this.before,
    this.after, {
    this.sheetId,
    this.instanceId,
    this.memberId,
    this.rendered,
    this.previousRendered,
    this.printedField,
    this.previousRevisionId,
    this.templateId,
  });

  final EcadProject project;
  int get revision => project.revision;
  final BlockTextEffectKind kind;
  final String revisionId, key;
  final String? before, after, sheetId, instanceId, memberId;
  final String? previousRevisionId, templateId, previousRendered, rendered;
  final PrintedFieldId? printedField;

  BlockTextEffect _forProject(EcadProject source) => BlockTextEffect._(
    source,
    kind,
    revisionId,
    key,
    before,
    after,
    sheetId: sheetId,
    instanceId: instanceId,
    memberId: memberId,
    rendered: rendered,
    previousRendered: previousRendered,
    printedField: printedField,
    previousRevisionId: previousRevisionId,
    templateId: templateId,
  );

  BlockTextApproval confirm() => BlockTextApproval._(this);
}

final class BlockTextApproval {
  BlockTextApproval._(this._effect);
  final BlockTextEffect _effect;
}

typedef BlockTextConfirmation = BlockTextApproval Function(BlockTextEffect);

void _requireApproval(BlockTextEffect effect, BlockTextConfirmation? confirm) {
  if (confirm == null) {
    throw EcadException(
      Msg.blockEditorRequired(effect.memberId ?? effect.key),
      code: 'block_editor_required',
    );
  }
  if (!identical(confirm(effect)._effect, effect)) throw staleBlock;
}

// Plain drawing edits do not carry the block metadata that a refresh supplies.
Iterable<EcadProject?> _recordTextEdits(
  EcadProject source,
  EcadProject draft,
) sync* {
  final edits = <Sheet, Sheet>{};
  var work = 0;
  late final oldComponents = ProjectResolver(source).components;
  late final components = ProjectResolver(draft).components;
  final pages = {for (final p in source.pages) p.id: p};
  for (final page in draft.pages) {
    if (page.blocks.isEmpty) continue;
    final original = pages[page.id];
    if (original == null || original.blocks.isEmpty) continue;
    final previous = {for (final b in original.blocks) b.id: b};
    final changes = <BlockInstance, BlockInstance>{};
    final oldLabels = <String, String>{}, labels = <String, String>{};
    for (final (sheet, map) in [(original, oldLabels), (page, labels)]) {
      for (final g in sheet.graphics) {
        if (g.kind == DrawingKind.text) map[g.id] = g.text;
        if (++work % 64 == 0) yield null;
      }
    }
    for (final b in page.blocks) {
      final old = previous[b.id];
      if (old == null ||
          old.revisionId != b.revisionId ||
          !sameJson(old.values, b.values))
        continue;
      Map<String, String?>? states;
      for (final field in b.textStates.entries) {
        if (++work % 32 == 0) yield null;
        final key = field.key, id = b.ids[key];
        if (id == null ||
            old.ids[key] != id ||
            old.languageFor(key) != b.languageFor(key) ||
            old.textStates[key] != field.value)
          continue;
        final text = labels[id] ?? components[id]?.description;
        if (text == null) continue;
        final prior =
            oldLabels[id] ??
            oldComponents[id]?.description ??
            old.effectiveText(source.blockRevision(old.revisionId), key);
        if (prior != text) {
          (states ??= {...b.textStates})[key] = text;
        }
      }
      if (states != null) changes[b] = b.copyWith(textStates: states);
    }
    if (changes.isNotEmpty) {
      edits[page] = page.copyWith(
        blocks: [for (final b in page.blocks) changes[b] ?? b],
      );
    }
  }
  yield edits.isEmpty
      ? draft
      : draft.copyWith(pages: [for (final p in draft.pages) edits[p] ?? p]);
}

final class _BlockField {
  _BlockField(this.definition, this.key, {this.inputs});
  final BlockDefinition definition;
  final String key;
  final _FieldInputs? inputs;
  String? get sheet => inputs?.printed.sheet.id;
  BlockInstance? get instance => inputs?.instance;
  bool get present => inputs?.present ?? false;
  String? get member => instance?.ids[key];
  String? get local =>
      instance == null
          ? definition.initialOverrides[key]
          : instance!.textStates[key];
  BlockTextTemplate? get binding =>
      instance == null || present ? definition.templates[key] : null;
  BlockParameter? get target => definition.targets[key];
  String? get text => local ?? definition.textByKey[key];
  late final outputs = <PrintedFieldId, PrintedField>{
    if (inputs case final value?)
      for (final field in value.fields()) field.id: field,
  };
  late final primary =
      outputs.values
          .where(
            (field) =>
                field.kind == PrintedFieldKind.graphic ||
                field.kind == PrintedFieldKind.description,
          )
          .firstOrNull;

  bool sameBinding(_BlockField? prior) {
    final t = binding, previous = prior?.binding;
    if (t == null || previous == null) return t == previous;
    if (definition.variantId != prior!.definition.variantId ||
        definition.familyId != prior.definition.familyId ||
        !sameJson(t.parameters, previous.parameters) ||
        !sameJson(t.literals, previous.literals))
      return false;
    return t.parameters.every(
      (k) => definition.parameterTypes[k] == prior.definition.parameterTypes[k],
    );
  }
}

typedef _Occurrence = (String, String);

final class _FieldInputs {
  _FieldInputs(
    this.printed,
    this.instance,
    this.keys,
    this.label,
    this.devices,
    this.mounted,
  );
  final SchematicPrint printed;
  final BlockInstance instance;
  final Map<String, String> keys;
  final DrawingElement? label;
  final List<Device> devices;
  final List<PrintedField> mounted;

  bool get present => label != null || devices.isNotEmpty || mounted.isNotEmpty;

  bool unchanged(_FieldInputs other, bool sameDevices) {
    if (printed.sheet.id != other.printed.sheet.id ||
        !identical(label, other.label) ||
        devices.length != other.devices.length ||
        mounted.length != other.mounted.length)
      return false;
    for (final (i, field) in mounted.indexed) {
      final next = other.mounted[i];
      if (field.id != next.id || field.text != next.text) return false;
    }
    if (label case final g?) {
      if (!printed.sameGraphicInputs(g, other.printed)) return false;
    }
    if (devices.isEmpty) return true;
    if (!sameDevices) return false;
    return identical(
          printed.resolver.project.drawingKey,
          other.printed.resolver.project.drawingKey,
        ) ||
        !devices.any(printed.hasCustomCaption) &&
            !other.devices.any(other.printed.hasCustomCaption);
  }

  Iterable<PrintedField> fields() sync* {
    if (label case final g?) {
      if (printed.graphic(g) case final field?) yield field;
    }
    for (final device in devices) {
      yield* printed.device(device);
    }
    yield* mounted;
  }
}

final class _BlockPrintIndex {
  static final _cache = Expando<_BlockPrintIndex>();
  final fields = <_Occurrence, _BlockField>{};

  static Iterable<void> prepare(EcadProject? project) sync* {
    if (project == null ||
        project.blockDefinitions.isEmpty ||
        _cache[project] != null)
      return;
    final result = _BlockPrintIndex();
    final document = PrintedDocument(project);
    final definitions = {
      for (final d in project.blockDefinitions) d.revisionId: d,
    };
    var work = 0;
    final mounted = <String, List<PrintedField>>{};
    for (final page in project.pages) {
      if (page.blocks.isEmpty) continue;
      final printed = document.sheet(page).fields;
      final labels = <String, DrawingElement>{};
      final devices = <String, List<Device>>{};
      for (final g in page.graphics) {
        if (g.kind == DrawingKind.text) labels[g.id] = g;
        if (++work % 64 == 0) yield null;
      }
      for (final d in page.devices) {
        (devices[d.componentId] ??= []).add(d);
        if (++work % 64 == 0) yield null;
      }
      for (final b in page.blocks) {
        final d = definitions[b.revisionId]!;
        final keys = <String, String>{};
        for (final e in b.ids.entries) {
          keys[e.value] = e.key;
          if (++work % 64 == 0) yield null;
        }
        for (final key in d.textByKey.keys.followedBy(d.targets.keys)) {
          final id = b.ids[key]!;
          result.fields[(b.id, key)] = _BlockField(
            d,
            key,
            inputs: _FieldInputs(
              printed,
              b,
              keys,
              labels[id],
              devices[id] ?? const [],
              mounted[id] ??= [],
            ),
          );
          if (++work % 32 == 0) yield null;
        }
      }
    }
    for (final page in project.pages) {
      final view = page.mountingView;
      if (view == null) continue;
      final printed = document.sheet(page).fields;
      final layout = printed.resolver.layouts[view.layoutId];
      if (layout == null) continue;
      for (final p in layout.placements) {
        if (++work % 64 == 0) yield null;
        final fields = mounted[p.componentId];
        if (fields == null) continue;
        if (printed.mounting(p) case final field?) fields.add(field);
      }
    }
    _cache[project] = result;
  }

  static Map<_Occurrence, _BlockField> of(EcadProject? project) =>
      project == null ? const {} : _cache[project]?.fields ?? const {};
}

Iterable<void> _checkBlockEffects(
  EcadProject source,
  EcadProject? candidate,
  void Function(BlockTextEffect) report, {
  String? templateId,
  EcadProject? templateBefore,
  CaptionChanges? captions,
  SchematicDelta? local,
}) sync* {
  final before = templateId == null ? source : templateBefore;
  if (templateId == null) {
    final originals = {for (final t in source.sheetTemplates) t.id: t};
    for (final t in candidate!.sheetTemplates) {
      final old = originals.remove(t.id);
      if (!identical(old, t) &&
          (old == null || !old.content.sameContent(t.content))) {
        yield* _checkBlockEffects(
          source,
          t.content,
          report,
          templateId: t.id,
          templateBefore: old?.content,
        );
      }
    }
    for (final old in originals.values) {
      yield* _checkBlockEffects(
        source,
        null,
        report,
        templateId: old.id,
        templateBefore: old.content,
      );
    }
  }
  if ((candidate?.blockDefinitions.isEmpty ?? true) &&
      (before?.blockDefinitions.isEmpty ?? true))
    return;

  void require(
    BlockTextEffectKind kind,
    _BlockField? old,
    _BlockField? next, {
    _BlockField? published,
    bool target = false,
    PrintedFieldId? output,
  }) {
    final field = next ?? old!;
    final occurrence = published ?? field;
    final identity =
        target ? null : output ?? next?.primary?.id ?? old?.primary?.id;
    final prior = old?.outputs[identity], current = next?.outputs[identity];
    final member = current?.memberId ?? prior?.memberId ?? occurrence.member;
    String? description(_BlockField? value) {
      if (target) return value?.target?.key;
      if (kind == BlockTextEffectKind.output)
        return value?.outputs[identity]?.text;
      if (kind == BlockTextEffectKind.binding) return value?.binding?.original;
      return value?.text;
    }

    report(
      BlockTextEffect._(
        source,
        kind,
        field.definition.revisionId,
        occurrence.inputs?.keys[member] ?? occurrence.key,
        published?.local ?? description(old),
        description(next),
        rendered: current?.text,
        previousRendered: prior?.text,
        printedField: identity,
        sheetId: identity?.mounting?.sheetId ?? occurrence.sheet,
        instanceId: occurrence.instance?.id,
        memberId: member,
        previousRevisionId:
            published?.definition.revisionId ?? old?.definition.revisionId,
        templateId: templateId,
      ),
    );
  }

  void compare(_BlockField? old, _BlockField? next) {
    final local = old?.local != next?.local;
    final binding =
        next == null ? old!.binding != null : !next.sameBinding(old);
    if (local) {
      require(
        next?.local == null
            ? BlockTextEffectKind.restore
            : BlockTextEffectKind.local,
        old,
        next,
      );
    }
    if (binding) require(BlockTextEffectKind.binding, old, next);
    final primary = next?.primary?.id ?? old?.primary?.id;
    var reported = local || binding;
    for (final id in {...?old?.outputs.keys, ...?next?.outputs.keys}) {
      if (id == primary && (local || binding)) continue;
      if (old?.outputs[id]?.text != next?.outputs[id]?.text) {
        require(BlockTextEffectKind.output, old, next, output: id);
        reported = true;
      }
    }
    if (!reported && (old?.present ?? false) != (next?.present ?? false)) {
      require(BlockTextEffectKind.output, old, next);
    }
    if (old?.target?.key != next?.target?.key ||
        old?.target?.type != next?.target?.type) {
      require(BlockTextEffectKind.binding, old, next, target: true);
    }
  }

  yield* _BlockPrintIndex.prepare(before);
  yield* _BlockPrintIndex.prepare(candidate);
  final originals = _BlockPrintIndex.of(before);
  final updated = _BlockPrintIndex.of(candidate);
  late final sameDevices =
      before != null &&
      candidate != null &&
      SchematicPrint.sameDeviceInputs(before, candidate);
  final affected = <Sheet, bool>{};
  final localOnly =
      local != null &&
      identical(
        local.before.referenceSettings,
        local.after.referenceSettings,
      ) &&
      identical(local.before.components, local.after.components);
  late final touched = {
    for (final page in [...local!.previous, ...local.changed])
      for (final d in page.devices) d.componentId,
  };
  bool readsChanges(Sheet page) {
    if (captions != null) return captions.onUnchangedSheet(page).isNotEmpty;
    if (!localOnly || !sameDevices || page.continuations.isNotEmpty)
      return true;
    return page.devices.any((d) => touched.contains(d.componentId));
  }

  var work = 0;
  for (final entry in updated.entries) {
    if (++work % 16 == 0) yield null;
    final old = originals[entry.key], field = entry.value;
    final page = field.inputs!.printed.sheet;
    // A changed caption can displace other fields on the same page.
    if (old != null &&
        identical(old.inputs!.printed.sheet, page) &&
        old.inputs!.mounted.isEmpty &&
        field.inputs!.mounted.isEmpty &&
        !affected.putIfAbsent(page, () => readsChanges(page)))
      continue;
    if (old != null &&
        identical(old.definition, field.definition) &&
        old.member == field.member &&
        old.local == field.local &&
        old.inputs!.unchanged(field.inputs!, sameDevices))
      continue;
    if (old != null &&
        (old.sheet != field.sheet || old.member != field.member)) {
      compare(old, null);
      compare(null, field);
    } else {
      compare(old, field);
    }
  }
  for (final entry in originals.entries) {
    if (!updated.containsKey(entry.key)) compare(entry.value, null);
    if (++work % 32 == 0) yield null;
  }

  final prior = before?.latestBlocks ?? const <String, BlockDefinition>{};
  final active = candidate?.latestBlocks ?? const <String, BlockDefinition>{};
  final originalsById = {
    for (final d in before?.blockDefinitions ?? const <BlockDefinition>[])
      d.revisionId: d,
  };
  final existing = <BlockDefinition>{}, remaining = <BlockDefinition>{};
  for (final d in candidate?.blockDefinitions ?? const <BlockDefinition>[]) {
    final old = originalsById[d.revisionId];
    if (old != null && old.same(d)) {
      existing.add(d);
      remaining.add(old);
    }
    if (++work % 32 == 0) yield null;
  }
  Iterable<void> definition(BlockDefinition? old, BlockDefinition? next) sync* {
    if (identical(old, next)) return;
    final seen = <String>{};
    for (final d in [next, old].whereType<BlockDefinition>()) {
      for (final key in d.textByKey.keys.followedBy(d.targets.keys)) {
        if (++work % 32 == 0) yield null;
        if (!seen.add(key)) continue;
        final from = old == null ? null : _BlockField(old, key);
        final to = next == null ? null : _BlockField(next, key);
        compare(from, to);
        if (next == null || existing.contains(next)) continue;
        final origin = next.textOrigins[key];
        if (origin == null || origin.projectId != before?.id) continue;
        final local = originals[(origin.instanceId, origin.key)];
        if (local == null ||
            !local.present ||
            local.local == null ||
            local.sheet != origin.sheetId ||
            local.member != origin.memberId ||
            local.definition.revisionId != origin.revisionId ||
            local.local != to!.text) {
          continue;
        }
        require(BlockTextEffectKind.publish, from, to, published: local);
      }
    }
  }

  for (final d in candidate?.blockDefinitions ?? const <BlockDefinition>[]) {
    final old = prior[d.variantId];
    if (existing.contains(d) &&
        (active[d.variantId] != d || d.revisionId == old?.revisionId))
      continue;
    yield* definition(old?.familyId == d.familyId ? old : null, d);
  }
  for (final d in originalsById.values) {
    if (remaining.contains(d)) continue;
    final next = active[d.variantId];
    if (prior[d.variantId] == d && next?.familyId == d.familyId) continue;
    yield* definition(d, null);
  }
}
