// SPDX-License-Identifier: GPL-3.0-or-later
part of 'engine.dart';

enum BlockTextEffectKind { binding, local, publish }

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
  });

  final EcadProject project;
  int get revision => project.revision;
  final BlockTextEffectKind kind;
  final String revisionId, key;
  final String? before, after, sheetId, instanceId, memberId;

  BlockTextApproval confirm() => BlockTextApproval._(this);
}

final class BlockTextApproval {
  BlockTextApproval._(this._effect);
  final BlockTextEffect _effect;
}

typedef BlockTextConfirmation = BlockTextApproval Function(BlockTextEffect);

typedef _LocalField =
    ({
      String sheet,
      String instance,
      String variant,
      String revision,
      String member,
      String key,
      String text,
      String expected,
    });

Iterable<_LocalField?> _localFields(EcadProject project) sync* {
  if (project.blockDefinitions.isEmpty) return;
  final definitions = {
    for (final d in project.blockDefinitions) d.revisionId: d,
  };
  final components = ProjectResolver(project).components;
  var work = 0;
  for (final page in project.pages) {
    if (page.blocks.isEmpty) continue;
    final labels = <String, String>{};
    for (final graphic in page.graphics) {
      if (graphic.kind == DrawingKind.text) labels[graphic.id] = graphic.text;
      if (++work % 64 == 0) yield null;
    }
    for (final b in page.blocks) {
      final d = definitions[b.revisionId]!;
      for (final entry in d.textByKey.entries) {
        if (++work % 32 == 0) yield null;
        final key = entry.key, id = b.ids[key]!;
        final actual = labels[id] ?? components[id]?.description;
        if (actual == null) continue;
        final expected =
            d.templates[key]?.render(b.values, b.language, d.numberKeys) ??
            entry.value;
        if (actual != expected) {
          yield (
            sheet: page.id,
            instance: b.id,
            variant: d.variantId,
            revision: b.revisionId,
            member: id,
            key: key,
            text: actual,
            expected: expected,
          );
        }
      }
    }
  }
}

Iterable<void> _checkBlockEffects(
  EcadProject before,
  EcadProject candidate,
  BlockTextConfirmation? confirm,
  SaveBlock? save, {
  bool templateCopy = false,
}) sync* {
  void require(BlockTextEffect effect) {
    if (confirm == null) {
      throw EcadException(
        Msg.blockEditorRequired(effect.memberId ?? effect.key),
        code: 'block_editor_required',
      );
    }
    if (!identical(confirm(effect)._effect, effect)) throw staleBlock;
  }

  final templates = before.sheetTemplates.toSet();
  for (final template in candidate.sheetTemplates) {
    if (!templates.contains(template)) {
      yield* _checkBlockEffects(
        before,
        template.content,
        confirm,
        null,
        templateCopy: true,
      );
    }
  }
  if (candidate.blockDefinitions.isEmpty) return;
  final locals = <(String, String, String, String), _LocalField>{};
  final byKey = <(String, String), List<_LocalField>>{};
  final byValue = <String, List<_LocalField>>{};
  for (final local in _localFields(before)) {
    if (local == null) {
      yield null;
      continue;
    }
    locals[(local.sheet, local.instance, local.member, local.key)] = local;
    (byKey[(local.variant, local.key)] ??= []).add(local);
    (byValue[local.text] ??= []).add(local);
  }
  for (final local in _localFields(candidate)) {
    if (local == null) {
      yield null;
      continue;
    }
    final original =
        locals[(local.sheet, local.instance, local.member, local.key)];
    if (!templateCopy &&
        original?.text == local.text &&
        original?.variant == local.variant)
      continue;
    require(
      BlockTextEffect._(
        before,
        BlockTextEffectKind.local,
        local.revision,
        local.key,
        original?.text ?? local.expected,
        local.text,
        sheetId: local.sheet,
        instanceId: local.instance,
        memberId: local.member,
      ),
    );
  }
  final active = before.latestBlocks;
  final existing = before.blockDefinitions.toSet();
  var work = 0;
  for (final d in candidate.blockDefinitions) {
    if (!templateCopy && existing.contains(d)) continue;
    // Expansion checked these decisions against this exact instance and rendering.
    final reviewed = <String>{
      if (save != null && save.revisionId == d.revisionId)
        for (final member in save.decisions.keys) d.key(member),
    };
    final prior = templateCopy ? null : active[d.variantId];
    final old = prior?.familyId == d.familyId ? prior : null;
    final types = {for (final p in d.parameters) p.key: p.type};
    final priorTypes = {
      if (old != null)
        for (final p in old.parameters) p.key: p.type,
    };
    for (final p in d.parameters.where((p) => p.binding)) {
      if (old?.parameters.any(
            (v) => v.key == p.key && v.type == p.type && v.target == p.target,
          ) ==
          true)
        continue;
      require(
        BlockTextEffect._(
          before,
          BlockTextEffectKind.binding,
          d.revisionId,
          p.target!,
          null,
          p.key,
        ),
      );
    }
    for (final field in d.textByKey.entries) {
      if (++work % 32 == 0) yield null;
      final key = field.key;
      if (reviewed.contains(key)) continue;
      final base = old?.textByKey[key], text = field.value;
      final previous = old?.templates[key], binding = d.templates[key];
      final seed = d.initialOverrides[key];
      if (seed != null && seed != old?.initialOverrides[key]) {
        require(
          BlockTextEffect._(
            before,
            BlockTextEffectKind.local,
            d.revisionId,
            key,
            text,
            seed,
          ),
        );
      }
      final changed =
          !sameJson(previous?.parameters, binding?.parameters) ||
          (binding != null &&
              previous != null &&
              ((previous.original == binding.original &&
                      !sameJson(previous.literals, binding.literals)) ||
                  binding.parameters.any(
                    (name) => priorTypes[name] != types[name],
                  )));
      if (changed) {
        require(
          BlockTextEffect._(
            before,
            BlockTextEffectKind.binding,
            d.revisionId,
            key,
            base,
            text,
          ),
        );
      }
      if (!changed &&
          base == text &&
          sameJson(previous?.literals, binding?.literals))
        continue;
      final affected = byKey[(d.variantId, key)] ?? byValue[text];
      if (affected == null) continue;
      for (final local in affected) {
        require(
          BlockTextEffect._(
            before,
            BlockTextEffectKind.publish,
            d.revisionId,
            key,
            local.text,
            text,
            sheetId: local.sheet,
            instanceId: local.instance,
            memberId: local.member,
          ),
        );
      }
    }
  }
}
