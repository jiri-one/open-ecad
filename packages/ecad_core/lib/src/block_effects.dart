// SPDX-License-Identifier: GPL-3.0-or-later
part of 'engine.dart';

enum BlockTextEffectKind { binding, local, restore, publish }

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
    this.previousRevisionId,
    this.templateId,
  });

  final EcadProject project;
  int get revision => project.revision;
  final BlockTextEffectKind kind;
  final String revisionId, key;
  final String? before, after, sheetId, instanceId, memberId;
  final String? previousRevisionId, templateId, rendered;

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
        final prior = oldLabels[id] ?? oldComponents[id]?.description;
        final text = labels[id] ?? components[id]?.description;
        if (prior != text && text != null) {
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
  const _BlockField(this.definition, this.key, [this.sheet, this.instance]);
  final BlockDefinition definition;
  final String key;
  final String? sheet;
  final BlockInstance? instance;
  String? get member => instance?.ids[key];
  String? get local =>
      instance == null
          ? definition.initialOverrides[key]
          : instance!.textStates[key];
  BlockTextTemplate? get binding => definition.templates[key];
  BlockParameter? get target => definition.targets[key];
  String? get text => local ?? definition.textByKey[key];

  String? get rendered {
    final b = instance;
    if (b == null) return null;
    return local ??
        binding?.render(b.values, b.languageFor(key), definition.numberKeys) ??
        text;
  }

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

typedef _Occurrence = (String, String, String, String);

Iterable<_BlockField?> _occurrences(EcadProject? project) sync* {
  if (project == null || project.blockDefinitions.isEmpty) return;
  final definitions = {
    for (final d in project.blockDefinitions) d.revisionId: d,
  };
  var work = 0;
  for (final page in project.pages) {
    for (final b in page.blocks) {
      final d = definitions[b.revisionId]!;
      for (final key in b.textStates.keys) {
        if (++work % 32 == 0) yield null;
        yield _BlockField(d, key, page.id, b);
      }
      for (final key in d.targets.keys) {
        if (!b.textStates.containsKey(key))
          yield _BlockField(d, key, page.id, b);
      }
    }
  }
}

Iterable<void> _checkBlockEffects(
  EcadProject source,
  EcadProject? candidate,
  void Function(BlockTextEffect) report, {
  String? templateId,
  EcadProject? templateBefore,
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
  }) {
    final field = next ?? old!;
    final occurrence = published ?? field;
    String? description(_BlockField? value) {
      if (target) return value?.target?.key;
      if (kind == BlockTextEffectKind.binding) return value?.binding?.original;
      return value?.text;
    }

    report(
      BlockTextEffect._(
        source,
        kind,
        field.definition.revisionId,
        field.key,
        published?.local ?? description(old),
        description(next),
        rendered: target ? null : next?.rendered,
        sheetId: occurrence.sheet,
        instanceId: occurrence.instance?.id,
        memberId: occurrence.member,
        previousRevisionId: old?.definition.revisionId,
        templateId: templateId,
      ),
    );
  }

  void compare(_BlockField? old, _BlockField? next) {
    if (old?.local != next?.local) {
      require(
        next?.local == null
            ? BlockTextEffectKind.restore
            : BlockTextEffectKind.local,
        old,
        next,
      );
    }
    if (next == null ? old!.binding != null : !next.sameBinding(old)) {
      require(BlockTextEffectKind.binding, old, next);
    }
    if (old?.target?.key != next?.target?.key ||
        old?.target?.type != next?.target?.type) {
      require(BlockTextEffectKind.binding, old, next, target: true);
    }
  }

  final locals = <(String, String, String), List<_BlockField>>{};
  final members = <String, _BlockField>{};
  final originals = <_Occurrence, _BlockField>{};
  _Occurrence identity(_BlockField f) => (
    f.sheet!,
    f.instance!.id,
    f.member!,
    f.key,
  );
  for (final field in _occurrences(before)) {
    if (field == null) {
      yield null;
      continue;
    }
    originals[identity(field)] = field;
    if (field.local != null) {
      final d = field.definition;
      (locals[(d.familyId, d.variantId, field.key)] ??= []).add(field);
      members[field.member!] = field;
    }
  }
  for (final field in _occurrences(candidate)) {
    if (field == null) {
      yield null;
      continue;
    }
    compare(originals.remove(identity(field)), field);
  }
  var work = 0;
  for (final field in originals.values) {
    compare(field, null);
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
    final compared = <String>{};
    for (final d in [next, old].whereType<BlockDefinition>()) {
      for (final key in d.textByKey.keys.followedBy(d.targets.keys)) {
        if (++work % 32 == 0) yield null;
        if (!seen.add(key)) continue;
        final from = old == null ? null : _BlockField(old, key);
        final to = next == null ? null : _BlockField(next, key);
        compare(from, to);
        if (next == null ||
            existing.contains(next) ||
            !next.textByKey.containsKey(key) ||
            (old?.textByKey[key] == next.textByKey[key] &&
                to!.sameBinding(from)))
          continue;
        final affected = locals[(next.familyId, next.variantId, key)];
        if (affected != null) {
          for (final local in affected) {
            if (++work % 32 == 0) yield null;
            compared.add(local.member!);
            require(BlockTextEffectKind.publish, from, to, published: local);
          }
        }
      }
    }
    if (next != null && !existing.contains(next) && members.isNotEmpty) {
      for (final id in next.members) {
        if (++work % 32 == 0) yield null;
        final member = members[id];
        final key = next.key(id);
        if (member == null ||
            compared.contains(id) ||
            !next.textByKey.containsKey(key))
          continue;
        if (next.initialOverrides.containsKey(key) ||
            old?.textByKey[key] == next.textByKey[key])
          continue;
        require(
          BlockTextEffectKind.publish,
          null,
          _BlockField(next, key),
          published: member,
        );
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
