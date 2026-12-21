// SPDX-License-Identifier: GPL-3.0-or-later
import 'article_relations.dart';
import 'autoconnect.dart';
import 'block_transform.dart';
import 'commands.dart';
import 'engine.dart';
import 'graphics.dart';
import 'model.dart';
import 'resolver.dart';
import 'routing.dart';
import 'schematic_selection.dart';

part 'block_update.dart';

final class LinkedPlacement {
  LinkedPlacement._(
    this.preview,
    this._destination,
    this.instance,
    this.dependencies,
    this.wiring,
  );
  final EcadProject preview;
  final EcadProject _destination;
  final BlockInstance instance;
  final List<EcadCommand> dependencies;
  final BlockWiring wiring;
  Sheet get sheet => preview.pages.single;

  EcadProject get destination {
    final bound = {for (final c in preview.components) c.id: c};
    return EcadProject.sheetRevision(
      _destination,
      _destination.revision,
      components: [for (final c in _destination.components) bound[c.id] ?? c],
    );
  }

  List<EcadCommand> commands() {
    if (!wiring.matches(sheet)) throw _wiring;
    return [
      ...dependencies,
      ...insertSchematicObjects(sheet, Vec2.zero, copy: true),
      LinkBlock(sheet.id, instance),
    ];
  }
}

const _wiring = EcadException(
  Msg.blockWiringChanged,
  code: 'block_wiring_changed',
);

LinkedPlacement prepareLinkedBlock(
  EcadProject project,
  Sheet sheet,
  BlockDefinition definition, {
  Map<String, Object> values = const {},
  SymbolTransform? pose,
  BlockInstance? previous,
  String? renderLanguage,
}) =>
    _placementSteps(
      project,
      sheet,
      definition,
      values: values,
      pose: pose,
      previous: previous,
      renderLanguage: renderLanguage,
    ).last!;

Iterable<Null> _collect<T extends Object>(
  Iterable<T?> steps,
  void Function(T) result,
) sync* {
  for (final item in steps) {
    if (item == null) {
      yield null;
    } else {
      result(item);
    }
  }
}

Iterable<LinkedPlacement?> _placementSteps(
  EcadProject project,
  Sheet sheet,
  BlockDefinition definition, {
  Map<String, Object> values = const {},
  SymbolTransform? pose,
  BlockInstance? previous,
  String? renderLanguage,
  Set<String> restoreText = const {},
}) sync* {
  if (sheet.locked)
    throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
  final resolved = definition.resolve(values);
  var work = 0;
  final ids = <String, String>{};
  if (previous != null) {
    for (final source in definition.members) {
      final existing = previous.ids[definition.key(source)];
      if (existing != null) ids[source] = existing;
      if (++work % 64 == 0) yield null;
    }
  }
  final mappedArticles = <String, String>{};
  final language = renderLanguage ?? project.documentLanguage;
  final states = <String, String?>{};
  final languages = <String, String>{};
  for (final key in definition.textByKey.keys) {
    states[key] =
        previous == null
            ? definition.initialOverrides[key]
            : restoreText.contains(key)
            ? null
            : previous.textStates[key];
    if (previous == null && definition.useInitialRendering(key, resolved)) {
      languages[key] = definition.initialRenderings[key]!.language;
    } else if (renderLanguage != null &&
        previous?.renderLanguages[key] != null) {
      languages[key] = previous!.languageFor(key);
    }
    if (++work % 64 == 0) yield null;
  }
  late final SchematicSelection rendered;
  yield* _collect(
    definition.renderSteps(
      resolved,
      language,
      initial: previous == null,
      textStates: states,
      renderLanguages: languages,
    ),
    (value) => rendered = value,
  );
  final bound = {
    for (final p in definition.parameters)
      if (p.type == BlockValue.article && resolved.containsKey(p.key))
        p.target!,
  };
  final sourceComponents = [
    for (final c in rendered.data.components)
      if (bound.contains(definition.key(c.id)))
        c.copyWith(articleId: null)
      else
        c,
  ];
  final needed = ArticleRelations(rendered.data).usedBy(
    sourceComponents,
    extra:
        definition.parameters
            .where(
              (p) => p.type == BlockValue.article && !values.containsKey(p.key),
            )
            .map((p) => p.initial)
            .whereType<String>(),
  );
  final selection =
      bound.isEmpty && needed.length == rendered.data.articles.length
          ? rendered
          : SchematicSelection(
            rendered.data.copyWith(
              components: sourceComponents,
              articles: [
                for (final a in rendered.data.articles)
                  if (needed.contains(a.id)) a,
              ],
            ),
            rendered.anchor,
            pairs: rendered.pairs,
          );
  late final SchematicCopy copy;
  yield* _collect(
    selection.prepareBlockSteps(
      project,
      sheet,
      sameDocument: false,
      memberIds: ids,
      mappedArticles: mappedArticles,
    ),
    (value) => copy = value,
  );
  final mapped = definition.keys.isEmpty ? ids : <String, String>{};
  if (definition.keys.isNotEmpty) {
    for (final e in ids.entries) {
      mapped[definition.key(e.key)] = e.value;
      if (++work % 64 == 0) yield null;
    }
  }
  final articles = <String, String>{}, signals = <String, String>{};
  for (final param in definition.parameters) {
    if (!param.binding || !resolved.containsKey(param.key)) continue;
    final id = mapped[param.target]!;
    final value = resolved[param.key]! as String;
    if (param.type == BlockValue.article) {
      if (value.isEmpty) continue;
      if (!values.containsKey(param.key)) {
        final imported = mappedArticles[value] ?? (throw invalidBlock);
        resolved[param.key] = imported;
        articles[id] = imported;
      } else {
        if (project.articleById(value) == null)
          throw EcadException(
            Msg.blockParameter(param.key),
            code: 'block_parameter',
          );
        articles[id] = value;
      }
    } else {
      signals[id] = value;
    }
  }
  final components = <String, Component>{};
  for (final c in copy.preview.components) {
    components[c.id] =
        signals.isEmpty && !articles.containsKey(c.id)
            ? c
            : c.copyWith(
              articleId: articles[c.id] ?? c.articleId,
              electrical:
                  signals.isEmpty
                      ? c.electrical
                      : c.electrical?.copyWith(
                        terminals: [
                          for (final t in c.electrical!.terminals)
                            t.copyWith(signal: signals[t.id]),
                        ],
                      ),
            );
    if (++work % 32 == 0) yield null;
  }
  final localArticles = ArticleRelations(project).usedBy(components.values);
  final anchor = definition.source.anchor;
  final transform = pose ?? SymbolTransform(origin: anchor);
  final instance = BlockInstance(
    id: previous?.id ?? newId('instance'),
    revisionId: definition.revisionId,
    ids: mapped,
    values: resolved,
    language: language,
    textStates: states,
    renderLanguages: languages,
    transform: transform,
  );
  final original = copy.preview.pages.single;
  for (final _ in AutoConnect.prepare(original)) {
    yield null;
  }
  late final ({Sheet sheet, BlockWiring? wiring}) placed;
  yield* _collect(
    transformBlockSteps(
      original,
      SymbolTransform(
        origin: transform.origin - transform.vector(anchor),
        rotation: transform.rotation,
        mirrored: transform.mirrored,
      ),
      block: BlockWiring(original),
    ),
    (value) => placed = value,
  );
  yield LinkedPlacement._(
    copy.preview.copyWith(
      components: components.values.toList(),
      articles:
          {
            for (final a in copy.preview.articles) a.id: a,
            for (final a in project.articles)
              if (localArticles.contains(a.id)) a.id: a,
          }.values.toList(),
      pages: [placed.sheet],
    ),
    copy.destination,
    instance,
    [
      for (final command in copy.dependencies)
        if (command is AddComponent)
          AddComponent(components[command.component.id]!)
        else
          command,
    ],
    placed.wiring!,
  );
}

List<EcadCommand> expandBlock(EcadProject project, BlockOperation command) {
  switch (command) {
    case InsertBlock():
      final page =
          project.sheetById(command.sheetId) ??
          (throw missingSheet(command.sheetId));
      return prepareLinkedBlock(
        project,
        page,
        project.blockRevision(command.revisionId),
        values: command.values,
        pose: command.transform,
      ).commands();
    case SaveBlock():
      final page =
          project.sheetById(command.sheetId) ??
          (throw missingSheet(command.sheetId));
      final instance =
          findById(page.blocks, command.instanceId, (b) => b.id) ??
          (throw invalidBlock);
      final definition = saveBlockRevision(
        project,
        page,
        instance,
        additional: command.members,
        decisions: command.decisions,
        revisionId: command.revisionId,
      );
      final updated = BlockInstance(
        id: instance.id,
        revisionId: definition.revisionId,
        transform: instance.transform,
        language: instance.language,
        values: instance.values,
        textStates: {
          for (final key in definition.textByKey.keys)
            key:
                definition.templates.containsKey(key)
                    ? instance.textStates[key]
                    : null,
        },
        renderLanguages: {
          for (final e in instance.renderLanguages.entries)
            if (definition.templates.containsKey(e.key)) e.key: e.value,
        },
        ids: {for (final id in definition.members) definition.key(id): id},
      );
      return [
        DefineBlock(definition, basedOn: instance.revisionId),
        DetachBlock(page.id, instance.id),
        LinkBlock(page.id, updated),
      ];
    case UpdateBlock():
      return [
        for (final batch in blockUpdateBatches(project, command)) ...?batch,
      ];
  }
}

Iterable<List<EcadCommand>?> blockUpdateBatches(
  EcadProject project,
  UpdateBlock command,
) sync* {
  if (command.instances.isEmpty ||
      command.instances.length > ProjectLimits.maxCommands ||
      command.instances.toSet().length != command.instances.length)
    throw invalidBlock;
  var count = 0;
  final selected = command.instances.toSet();
  final index = <String, (String, BlockInstance)>{};
  for (final page in project.pages) {
    for (final b in page.blocks) {
      if (selected.contains(b.id)) index[b.id] = (page.id, b);
    }
    yield null;
  }
  final staging = BlockUpdateDraft(project);
  for (final id in command.instances) {
    final (pageId, instance) = index[id] ?? (throw invalidBlock);
    final batch = <EcadCommand>[];
    yield* _refresh(
      batch,
      staging.project,
      staging.sheet(pageId),
      instance,
      command,
    );
    count += batch.length;
    if (count > ProjectLimits.maxCommands) {
      throw const EcadException(
        Msg.aTransactionRequires11000Commands,
        code: 'invalid_command',
      );
    }
    if (id != command.instances.last) staging.append(batch);
    yield batch;
  }
}

BlockDefinition saveBlockRevision(
  EcadProject project,
  Sheet page,
  BlockInstance instance, {
  Set<String> additional = const {},
  Map<String, BlockTextDecision> decisions = const {},
  String? revisionId,
}) {
  final old = project.blockRevision(instance.revisionId);
  if (project.latestBlocks[old.variantId] != old) throw staleBlock;
  if (page.locked)
    throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
  final selected = {
    for (final item in old.source.objectIds) instance.ids[old.key(item)]!,
  }.intersection({
    for (final d in page.devices) d.id,
    for (final m in page.continuations) m.id,
    for (final g in page.graphics) g.id,
    for (final c in page.corners) c.id,
  });
  final captured = SchematicSelection.capture(
    project,
    page,
    {...selected, ...additional},
    includeSuppliers: true,
    preserveBlocks: false,
  );
  final pose = instance.transform;
  final inverse = SymbolTransform(
    rotation: pose.mirrored ? pose.rotation : (-pose.rotation) % 360,
    mirrored: pose.mirrored,
  );
  final unplaced = transformBlock(
    captured.sheet,
    SymbolTransform(
      origin: old.source.anchor - inverse.vector(pose.origin),
      rotation: inverse.rotation,
      mirrored: inverse.mirrored,
    ),
    block: BlockWiring(captured.sheet),
  );
  if (!unplaced.wiring!.matches(unplaced.sheet)) throw _wiring;
  final back = {for (final e in instance.ids.entries) e.value: e.key};
  final original = {for (final id in old.members) old.key(id): id};
  final bindings = {
    for (final p in old.parameters)
      if (p.binding) p.target!,
  };
  final signals = {
    for (final c in old.source.data.components)
      for (final t in c.electrical?.terminals ?? <ComponentTerminal>[])
        if (bindings.contains(old.key(t.id))) old.key(t.id): t.signal,
  };
  final choices = decisions.keys.toSet();
  final templates = <String, BlockTextTemplate>{};
  String reviewText(String id, String edited) {
    final key = back[id];
    final template = old.templates[key];
    if (key == null || template == null) return edited;
    choices.remove(id);
    final rendered = template.render(
      instance.values,
      instance.languageFor(key),
      old.numberKeys,
    );
    final result = template.review(
      project,
      page.id,
      instance,
      id,
      key,
      rendered,
      edited,
      decisions[id],
    );
    if (result == null) return edited;
    templates[key] = result;
    return result.original;
  }

  Component restore(Component c) {
    final id = original[back[c.id]];
    if (id == null) return c;
    final before = old.source.data.componentById(id)!;
    return c.copyWith(
      description: reviewText(c.id, c.description),
      articleId: bindings.contains(back[c.id]) ? before.articleId : c.articleId,
      electrical: c.electrical?.copyWith(
        terminals: [
          for (final t in c.electrical!.terminals)
            t.copyWith(signal: signals[back[t.id]]),
        ],
      ),
      reference: before.reference,
      designation: before.legacyDesignation,
      terminal: c.terminal?.copyWith(number: before.terminal?.number),
    );
  }

  DrawingElement restoreText(DrawingElement g) {
    final id = original[back[g.id]];
    if (id == null || g.kind != DrawingKind.text) return g;
    return g.copyWith(text: reviewText(g.id, g.text));
  }

  final fragment = unplaced.sheet.copyWith(
    graphics: unplaced.sheet.graphics.map(restoreText).toList(),
  );
  final data = captured.data.copyWith(
    pages: [fragment],
    components: captured.data.components.map(restore).toList(),
  );
  if (choices.isNotEmpty) throw invalidBlock;
  final source = SchematicSelection(
    data,
    old.source.anchor,
    pairs: captured.pairs,
  ).forBlock(project, old.parameters, previous: old.source);
  final free = freeBlockPins(fragment).values.toSet();
  final pins = <String, TerminalRef>{
    for (final e in instance.interface(old).entries)
      if (free.remove(e.value)) e.key: e.value,
  };
  var n = 1;
  for (final ref in free) {
    if (back.containsKey(ref.deviceId)) continue;
    while (old.pins.containsKey('P$n')) {
      n++;
    }
    pins['P${n++}'] = ref;
  }
  final fields = BlockDefinition.textFields(source.data);
  final origins = <String, BlockTextOrigin>{};
  for (final owner in page.blocks) {
    for (final e in owner.textStates.entries) {
      final id = owner.ids[e.key]!;
      if (e.value == null || !fields.containsKey(id)) continue;
      final key = back[id] ?? id;
      if (!templates.containsKey(key)) {
        origins[key] = BlockTextOrigin.fromInstance(
          project,
          page,
          owner,
          e.key,
        );
      }
    }
  }
  return old.revise(
    revisionId: revisionId,
    textOrigins: origins,
    source: source,
    templates: templates,
    initialOverrides: const {},
    keys: {
      for (final id in BlockDefinition.memberIds(source))
        if (back.containsKey(id)) id: back[id]!,
    },
    pins: pins,
  );
}
