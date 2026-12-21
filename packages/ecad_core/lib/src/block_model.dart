// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'autoconnect.dart';
import 'catalog.dart';
import 'graphics.dart';
import 'model.dart';
import 'project_ids.dart';
import 'schematic_selection.dart';
import 'validation.dart';

const invalidBlock = EcadException(
  Msg.invalidLinkedBlock,
  code: 'invalid_block',
);
const staleBlock = EcadException(Msg.blockOutdated, code: 'stale_block');
EcadException blockConflict(String key) =>
    EcadException(Msg.blockLocalConflict(key), code: 'block_conflict');
EcadException blockPinConflict(String key) =>
    EcadException(Msg.blockConnection(key), code: 'block_pin');
EcadException _badValue(String key) =>
    EcadException(Msg.blockParameter(key), code: 'block_parameter');

String _id(Map<String, Object?> m, String field) =>
    jsonString(m, field, max: 128);
bool _valid(String id) => ProjectLimits.identifier.hasMatch(id);
bool _name(String name) =>
    name.trim() == name &&
    name.isNotEmpty &&
    name.length <= 128 &&
    !name.contains('\x00');
const _limit = ProjectLimits.maxTerminalReferences;

enum BlockValue { text, number, boolean, article, terminalSignal }

final class BlockParameter {
  const BlockParameter(
    this.key,
    this.type, {
    this.initial,
    this.required = false,
    this.target,
  });
  final String key;
  final BlockValue type;
  final Object? initial;
  final bool required;
  final String? target;
  bool get binding =>
      type == BlockValue.article || type == BlockValue.terminalSignal;
  void check(Object? value) {
    final ok = switch (type) {
      BlockValue.text || BlockValue.terminalSignal =>
        value is String &&
            value.length <= (type == BlockValue.text ? 8192 : 200) &&
            !value.contains('\x00') &&
            (!required || value.trim().isNotEmpty),
      BlockValue.number =>
        value is num &&
            value.isFinite &&
            value.abs() <= ProjectLimits.maxRevision,
      BlockValue.boolean => value is bool,
      BlockValue.article =>
        value is String && (_valid(value) || !required && value.isEmpty),
    };
    if (!ok) throw _badValue(key);
  }

  Map<String, Object?> toJson() => {
    'key': key,
    'type': type.name,
    'required': required,
    if (initial != null) 'initial': initial,
    if (target != null) 'target': target,
  };
  factory BlockParameter.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidLinkedBlock,
      allowed: const {'key', 'type', 'required', 'initial', 'target'},
    );
    return BlockParameter(
      _id(m, 'key'),
      jsonEnum(m, 'type', BlockValue.values),
      initial: m['initial'],
      required: jsonBool(m, 'required', fallback: false),
      target: m['target'] == null ? null : _id(m, 'target'),
    );
  }
}

final class BlockTextConflict extends EcadException {
  BlockTextConflict(this.id, this.template, this.rendered, this.edited)
    : super(Msg.blockTextConflict(id), code: 'block_text_conflict');
  final String id, template, rendered, edited;
}

String _format(Object? value, String language) => switch (value) {
  num n => Languages.decimal(n.toString(), language),
  bool b => b ? '1' : '0',
  _ => value as String? ?? '',
};

final _token = RegExp(r'\$\{([^{}]*)\}');
final _parameterName = RegExp(r'^[A-Z][A-Z0-9_]{0,63}$');

Map<String, TerminalRef> freeBlockPins(Sheet sheet) {
  final wired = {
    for (final w in AutoConnect.wires(sheet)) ...[w.from, w.to],
  };
  final pins = <String, TerminalRef>{};
  for (final d in sheet.devices) {
    if (d.mode != OccurrenceMode.wiring) continue;
    for (final p in geometryFor(d).ports) {
      final ref = TerminalRef(deviceId: d.id, portId: p.id);
      if (!wired.contains(ref)) pins['P${pins.length + 1}'] = ref;
    }
  }
  return pins;
}

final class BlockDefinition {
  BlockDefinition({
    required this.familyId,
    required this.variantId,
    required this.revisionId,
    String? sourceRevisionId,
    required this.name,
    required this.variant,
    required this.source,
    List<BlockParameter> parameters = const [],
    Map<String, TerminalRef>? pins,
    Map<String, String> keys = const {},
  }) : sourceRevisionId = sourceRevisionId ?? revisionId,
       parameters = List.unmodifiable(parameters),
       pins = Map.unmodifiable(pins ?? freeBlockPins(source.sheet)),
       keys = Map.unmodifiable(keys) {
    final data = source.data;
    if (![
          familyId,
          variantId,
          revisionId,
          this.sourceRevisionId,
        ].every(_valid) ||
        this.sourceRevisionId == familyId ||
        this.sourceRevisionId == variantId ||
        {familyId, variantId, revisionId}.length != 3 ||
        !_name(name) ||
        !_name(variant) ||
        data.pages.length != 1 ||
        data.sheetTemplates.isNotEmpty ||
        data.blockDefinitions.isNotEmpty ||
        data.mountingLayouts.isNotEmpty ||
        source.sheet.blocks.isNotEmpty ||
        source.sheet.document != null ||
        source.objectIds.isEmpty ||
        parameters.length > 128 ||
        !_point(source.anchor))
      throw invalidBlock;
    requireValidProject(data);
    final free = freeBlockPins(source.sheet).values.toSet();
    for (final e in this.pins.entries) {
      if (!_valid(e.key) || !free.remove(e.value)) throw invalidBlock;
    }
    final all = members.toSet();
    if (keys.keys.any((id) => !all.contains(id)) ||
        keys.values.any((id) => !_valid(id)) ||
        all.map(key).toSet().length != all.length)
      throw invalidBlock;
    final bound = <String>{}, seen = <String>{};
    final components = {for (final c in data.components) key(c.id)};
    final terminals = {
      for (final c in data.components)
        for (final t in c.electrical?.terminals ?? <ComponentTerminal>[])
          key(t.id),
    };
    for (final p in parameters) {
      if (!_parameterName.hasMatch(p.key) ||
          !seen.add(p.key) ||
          p.binding != (p.target != null) ||
          p.binding &&
              (!bound.add(p.target!) ||
                  !(p.type == BlockValue.article ? components : terminals)
                      .contains(p.target)))
        throw _badValue(p.key);
      if (p.initial != null) {
        p.check(p.initial);
        if (p.type == BlockValue.article &&
            data.articleById(p.initial! as String) == null)
          throw _badValue(p.key);
      }
    }
    final visible = {
      for (final p in parameters)
        if (!p.binding) p.key,
    };
    for (final text in texts(data)) {
      for (final match in _token.allMatches(text)) {
        if (!visible.contains(match[1])) throw _badValue(match[1]!);
      }
    }
  }

  factory BlockDefinition.capture(
    EcadProject project,
    Sheet page,
    Set<String> ids, {
    required String name,
    required String variant,
    String? familyId,
    String? variantId,
    List<BlockParameter> parameters = const [],
    Map<String, TerminalRef>? pins,
  }) {
    if (page.locked)
      throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
    return BlockDefinition(
      familyId: familyId ?? newId('family'),
      variantId: variantId ?? newId('variant'),
      revisionId: newId('revision'),
      name: name,
      variant: variant,
      source: SchematicSelection.capture(
        project,
        page,
        ids,
        includeSuppliers: true,
        preserveBlocks: false,
      ).forBlock(project, parameters),
      parameters: parameters,
      pins: pins,
    );
  }

  final String familyId, variantId, revisionId, sourceRevisionId, name, variant;
  (String, String, String) get revisionKey => (
    familyId,
    variantId,
    sourceRevisionId,
  );
  (String, String) get nameKey => (name.toLowerCase(), variant.toLowerCase());
  final SchematicSelection source;
  final Map<String, TerminalRef> pins;
  final List<BlockParameter> parameters;
  // A save from an instance has project IDs distinct from the original member keys.
  final Map<String, String> keys;
  String key(String id) => keys[id] ?? id;
  late final _types = _members(source.data);
  Iterable<String> get members => _types.keys;
  static Iterable<String> memberIds(SchematicSelection selection) =>
      _members(selection.data).keys;

  static Iterable<String> texts(EcadProject data) sync* {
    for (final c in data.components) {
      yield c.description;
    }
    for (final g in data.pages.single.graphics) {
      if (g.kind == DrawingKind.text) yield g.text;
    }
  }

  static Set<String> placeholders(EcadProject data) => {
    for (final text in texts(data))
      for (final m in _token.allMatches(text)) m[1]!,
  };
  Map<String, Object> resolve(Map<String, Object> values) {
    final rest = values.keys.toSet();
    final result = <String, Object>{};
    for (final p in parameters) {
      rest.remove(p.key);
      final v = values[p.key] ?? p.initial;
      if (v == null) {
        if (p.required) throw _badValue(p.key);
        continue;
      }
      p.check(v);
      result[p.key] = v;
    }
    if (rest.isNotEmpty) throw _badValue(rest.first);
    return result;
  }

  SchematicSelection render(Map<String, Object> resolved, String language) {
    String fill(String value) => value.replaceAllMapped(
      _token,
      (m) => _format(resolved[m[1]], language),
    );
    final page = source.sheet;
    final data = source.data.copyWith(
      components: [
        for (final c in source.data.components)
          c.copyWith(description: fill(c.description)),
      ],
      pages: [
        page.copyWith(
          graphics: [
            for (final g in page.graphics)
              if (g.kind == DrawingKind.text)
                g.copyWith(text: fill(g.text))
              else
                g,
          ],
        ),
      ],
    );
    return SchematicSelection(data, source.anchor, pairs: source.pairs);
  }

  BlockDefinition revise({
    SchematicSelection? source,
    Map<String, String>? keys,
    Map<String, TerminalRef>? pins,
    List<BlockParameter>? parameters,
    String? familyId,
    String? variantId,
    String? name,
    String? variant,
    String? revisionId,
    String? sourceRevisionId,
  }) => BlockDefinition(
    familyId: familyId ?? this.familyId,
    variantId: variantId ?? this.variantId,
    revisionId: revisionId ?? newId('revision'),
    sourceRevisionId:
        sourceRevisionId ??
        (revisionId == this.revisionId ? this.sourceRevisionId : null),
    name: name ?? this.name,
    variant: variant ?? this.variant,
    source: source ?? this.source,
    pins: pins ?? this.pins,
    keys: keys ?? this.keys,
    parameters: parameters ?? this.parameters,
  );

  Map<String, Object?> toJson() => {
    'familyId': familyId,
    'variantId': variantId,
    'revisionId': revisionId,
    if (sourceRevisionId != revisionId) 'sourceRevisionId': sourceRevisionId,
    'name': name,
    'variant': variant,
    'content': source.data.toJson(),
    'anchor': source.anchor.toJson(),
    'pairs': source.pairs,
    'keys': keys,
    'parameters': parameters.map((v) => v.toJson()).toList(),
    'pins': pins.map((k, v) => MapEntry(k, v.toJson())),
  };
  factory BlockDefinition.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidLinkedBlock,
      allowed: const {
        'familyId',
        'variantId',
        'revisionId',
        'sourceRevisionId',
        'name',
        'variant',
        'content',
        'anchor',
        'pairs',
        'keys',
        'parameters',
        'pins',
      },
    );
    final data = jsonObject(m['content'], Msg.invalidLinkedBlock);
    if (data.containsKey('blockDefinitions') ||
        data.containsKey('sheetTemplates') ||
        jsonList(data, 'pages', max: 1).length != 1)
      throw invalidBlock;
    final project = EcadProject.fromJson(data);
    requireValidProject(project);
    return BlockDefinition(
      familyId: _id(m, 'familyId'),
      variantId: _id(m, 'variantId'),
      revisionId: _id(m, 'revisionId'),
      sourceRevisionId:
          m.containsKey('sourceRevisionId') ? _id(m, 'sourceRevisionId') : null,
      name: jsonString(m, 'name', max: 128),
      variant: _id(m, 'variant'),
      source: SchematicSelection(
        project,
        Vec2.fromJson(m['anchor']),
        pairs: jsonStringMap(m['pairs'], _limit),
      ),
      keys: jsonStringMap(m['keys'], _limit),
      parameters:
          jsonList(
            m,
            'parameters',
            max: 128,
          ).map(BlockParameter.fromJson).toList(),
      pins: jsonObject(m['pins'], Msg.invalidLinkedBlock).map((k, v) {
        final ref = WireEndpoint.fromJson(v);
        if (ref is! TerminalRef) throw invalidBlock;
        return MapEntry(k, ref);
      }),
    );
  }

  bool same(BlockDefinition other) =>
      identical(this, other) ||
      jsonEncode(toJson()) == jsonEncode(other.toJson());

  BlockDefinition get portable => revise(
    revisionId: revisionId,
    source: source.forBlock(source.data, parameters),
  );

  String encode() => jsonEncode({
    'format': 'open-ecad-block',
    'version': 1,
    'definition': portable.toJson(),
  });
  static BlockDefinition decode(String source) {
    if (source.length > ProjectLimits.maxFileBytes) throw invalidPackage;
    final m = jsonObject(
      jsonDecode(source),
      Msg.invalidLinkedBlock,
      allowed: const {'format', 'version', 'definition'},
    );
    if (m['format'] != 'open-ecad-block' || m['version'] != 1)
      throw invalidPackage;
    return BlockDefinition.fromJson(m['definition']);
  }
}

final class BlockTransferIndex {
  BlockTransferIndex(EcadProject project)
    : _installed = {for (final d in project.blockDefinitions) d.revisionKey: d},
      _reserved = {
        ...projectIds(project),
        for (final d in project.blockDefinitions) ...[d.familyId, d.variantId],
        for (final s in project.pages)
          for (final b in s.blocks) ...b.ids.values,
      };

  final Map<(String, String, String), BlockDefinition> _installed;
  final Set<String> _reserved;

  bool contains(BlockDefinition d) => _installed.containsKey(d.revisionKey);

  BlockDefinition resolve(BlockDefinition d) {
    final match = _installed[d.revisionKey];
    final localId =
        match?.revisionId ??
        (_reserved.contains(d.revisionId) ? newId('revision') : d.revisionId);
    final imported =
        localId == d.revisionId
            ? d
            : d.revise(
              revisionId: localId,
              sourceRevisionId: d.sourceRevisionId,
            );
    if (match != null && !match.portable.same(imported.portable))
      throw EcadException(
        Msg.blockNameConflict(d.name),
        code: 'block_name_conflict',
      );
    _reserved.add(localId);
    return imported;
  }
}

bool _point(Vec2 p) =>
    p.x.abs() <= ProjectLimits.maxCoordinate &&
    p.y.abs() <= ProjectLimits.maxCoordinate;
Map<String, Object> blockValues(Object? value) {
  final m = jsonObject(value, Msg.invalidLinkedBlock);
  if (m.length > 128 ||
      m.values.any((v) => v is! String && v is! num && v is! bool))
    throw invalidBlock;
  return m.cast<String, Object>();
}

final class BlockInstance {
  BlockInstance({
    required this.id,
    required this.revisionId,
    required this.transform,
    this.language = 'en',
    required Map<String, String> ids,
    required Map<String, Object> values,
  }) : ids = Map.unmodifiable(ids),
       values = Map.unmodifiable(values) {
    if (!_valid(id) ||
        !_valid(revisionId) ||
        !Languages.supported.contains(language) ||
        !_point(transform.origin) ||
        !const {0, 90, 180, 270}.contains(transform.rotation) ||
        ids.values.any((id) => !_valid(id)) ||
        ids.values.toSet().length != ids.length)
      throw invalidBlock;
  }
  final String id, revisionId, language;
  final SymbolTransform transform;
  final Map<String, String> ids;
  final Map<String, Object> values;
  BlockInstance copyWith({String? revisionId, Map<String, Object>? values}) =>
      BlockInstance(
        id: id,
        revisionId: revisionId ?? this.revisionId,
        transform: transform,
        language: language,
        ids: ids,
        values: values ?? this.values,
      );
  BlockInstance transformed(SymbolTransform delta) => BlockInstance(
    id: id,
    revisionId: revisionId,
    ids: ids,
    values: values,
    language: language,
    transform: SymbolTransform(
      origin: delta.toWorld(transform.origin),
      rotation: delta.angle(transform.rotation),
      mirrored: delta.mirrored != transform.mirrored,
    ),
  );

  String restoreText(
    String id,
    String template,
    String edited,
    Set<String> literalText, {
    Set<String> preserveText = const {},
  }) {
    if (preserveText.contains(id)) {
      if (literalText.contains(id)) throw invalidBlock;
      return template;
    }
    final tokens = _token.allMatches(template).toList();
    if (tokens.isEmpty || literalText.contains(id)) return edited;
    String value(Match m) => _format(values[m[1]], language);
    final rendered = template.replaceAllMapped(_token, value);
    if (rendered == edited) return template;
    Never conflict() => throw BlockTextConflict(id, template, rendered, edited);
    // A literal in either text could otherwise impersonate an edited parameter.
    List<int> positions(String plain) {
      final starts = <int>[];
      var offset = 0;
      for (final m in tokens) {
        final text = value(m);
        if (text.isEmpty) conflict();
        final i = plain.indexOf(text, offset);
        if (i < 0) conflict();
        starts.add(i);
        offset = i + text.length;
      }
      offset = plain.length;
      for (var i = tokens.length - 1; i >= 0; i--) {
        final text = value(tokens[i]);
        if (plain.lastIndexOf(text, offset - text.length) != starts[i])
          conflict();
        offset = starts[i];
      }
      return starts;
    }

    final original = positions(rendered), starts = positions(edited);
    final result = StringBuffer();
    var offset = 0;
    for (final (i, m) in tokens.indexed) {
      final length = value(m).length;
      final start = starts[i], end = start + length;
      // A repeated value in a new note cannot establish continuity of a binding.
      final left = rendered.substring(0, original[i]).toLowerCase();
      final changed = edited.substring(0, start).toLowerCase();
      if (left != changed) {
        bool singleWord(String s) =>
            RegExp(r'^\p{L}+\s+$', unicode: true).hasMatch(s);
        final intact =
            left.trim().isNotEmpty &&
            changed.endsWith(left) &&
            singleWord(changed.substring(0, changed.length - left.length)) &&
            !changed.startsWith(left);
        final renamed =
            singleWord(left) &&
            singleWord(changed) &&
            rendered.substring(original[i] + length) == edited.substring(end);
        if (!intact && !renamed) conflict();
      }
      if (values[m[1]] is num) {
        String adjacent(String s, int index, int step) {
          String at(int j) => j >= 0 && j < s.length ? s[j] : '';
          final c = at(index);
          if (c.isEmpty) return '';
          if (step < 0 && '+-−'.contains(c)) return c;
          if ('0123456789'.contains(c)) return c;
          final next = at(index + step);
          return '.,'.contains(c) &&
                  next.isNotEmpty &&
                  '0123456789'.contains(next)
              ? '$c$next'
              : '';
        }

        if (adjacent(edited, start - 1, -1) !=
                adjacent(rendered, original[i] - 1, -1) ||
            adjacent(edited, end, 1) !=
                adjacent(rendered, original[i] + length, 1))
          conflict();
      }
      result
        ..write(edited.substring(offset, start))
        ..write(m[0]!);
      offset = end;
    }
    return (result..write(edited.substring(offset))).toString();
  }

  Map<String, TerminalRef> interface(BlockDefinition definition) =>
      definition.pins.map(
        (k, ref) => MapEntry(
          k,
          TerminalRef(
            deviceId: ids[definition.key(ref.deviceId)]!,
            portId: ref.portId,
          ),
        ),
      );

  Map<String, Object?> toJson({bool includeTransform = true}) => {
    'id': id,
    'revisionId': revisionId,
    'ids': ids,
    'values': values,
    'language': language,
    if (includeTransform) ...{
      'position': transform.origin.toJson(),
      'rotation': transform.rotation,
      'mirrored': transform.mirrored,
    },
  };
  factory BlockInstance.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidLinkedBlock,
      allowed: const {
        'id',
        'revisionId',
        'ids',
        'values',
        'language',
        'position',
        'rotation',
        'mirrored',
      },
    );
    return BlockInstance(
      id: _id(m, 'id'),
      revisionId: _id(m, 'revisionId'),
      ids: jsonStringMap(m['ids'], _limit),
      values: blockValues(m['values']),
      language: jsonString(m, 'language', max: 16),
      transform: SymbolTransform(
        origin: Vec2.fromJson(m['position']),
        rotation: jsonNumber(m, 'rotation'),
        mirrored: jsonBool(m, 'mirrored'),
      ),
    );
  }
}

extension SheetBlocks on Sheet {
  Iterable<BlockInstance> selectedBlocks(Set<String> selected) sync* {
    if (blocks.isEmpty || selected.isEmpty) return;
    final drawing = {
      for (final d in devices) d.id,
      for (final m in continuations) m.id,
      for (final c in corners) c.id,
      for (final g in graphics) g.id,
    };
    for (final b in blocks) {
      final members = b.ids.values.where(drawing.contains);
      if (members.isNotEmpty && members.every(selected.contains)) yield b;
    }
  }
}

extension ProjectBlocks on EcadProject {
  BlockDefinition blockRevision(String id) =>
      findById(blockDefinitions, id, (d) => d.revisionId) ??
      (throw invalidBlock);
  Map<String, BlockDefinition> get latestBlocks => {
    for (final d in blockDefinitions) d.variantId: d,
  };
  BlockDefinition? blockConflictFor(BlockDefinition incoming) =>
      latestBlocks[incoming.variantId] ??
      latestBlocks.values
          .where((d) => d.nameKey == incoming.nameKey)
          .firstOrNull;
  Iterable<
    ({
      Sheet page,
      BlockInstance instance,
      BlockDefinition definition,
      BlockParameter parameter,
      String? replacement,
    })
  >
  blockArticleUses(Set<String> ids) sync* {
    if (ids.isEmpty || blockDefinitions.isEmpty) return;
    final definitions = {for (final d in blockDefinitions) d.revisionId: d};
    for (final page in pages) {
      for (final instance in page.blocks) {
        final d = definitions[instance.revisionId] ?? (throw invalidBlock);
        for (final p in d.parameters) {
          if (p.type != BlockValue.article ||
              !ids.contains(instance.values[p.key]))
            continue;
          final id = instance.ids[p.target] ?? (throw invalidBlock);
          final next = componentById(id)?.articleId;
          yield (
            page: page,
            instance: instance,
            definition: d,
            parameter: p,
            replacement: next,
          );
        }
      }
    }
  }

  EcadProject resolveDeletedBlockArticles(Set<String> removed) {
    final changes = <BlockInstance, Map<String, Object>>{};
    final affected = <Sheet>{};
    final missing = removed.where((id) => articleById(id) == null).toSet();
    for (final use in blockArticleUses(missing)) {
      final p = use.parameter, value = use.replacement;
      if (value == null && p.required || missing.contains(value)) {
        throw EcadException(
          Msg.blockNeedsArticle(p.key, use.definition.name, use.page.number),
          code: 'block_article_required',
        );
      }
      affected.add(use.page);
      (changes[use.instance] ??= {...use.instance.values})[p.key] = value ?? '';
    }
    if (changes.isEmpty) return this;
    return copyWith(
      pages: [
        for (final page in pages)
          if (!affected.contains(page))
            page
          else
            page.copyWith(
              blocks: [
                for (final b in page.blocks)
                  if (changes[b] case final values?)
                    b.copyWith(values: values)
                  else
                    b,
              ],
            ),
      ],
    );
  }

  Iterable<({Sheet sheet, BlockInstance instance})> blockUses(
    String variantId,
  ) sync* {
    final revisions = {
      for (final b in blockDefinitions)
        if (b.variantId == variantId) b.revisionId,
    };
    for (final page in pages) {
      for (final b in page.blocks) {
        if (revisions.contains(b.revisionId)) yield (sheet: page, instance: b);
      }
    }
  }
}

Map<String, (Type, String?)> _members(EcadProject project) => {
  for (final c in project.components) ...{
    c.id: (Component, null),
    for (final t in c.electrical?.terminals ?? <ComponentTerminal>[])
      t.id: (ComponentTerminal, c.id),
    for (final f in c.electrical?.functions ?? <ComponentFunction>[])
      f.id: (ComponentFunction, c.id),
  },
  for (final link in project.continuationLinks)
    link.id: (ContinuationLink, null),
  for (final s in project.pages) ...{
    for (final d in s.devices) d.id: (Device, s.id),
    for (final w in s.wires) w.id: (Wire, s.id),
    for (final g in s.graphics) g.id: (DrawingElement, s.id),
    for (final m in s.continuations) m.id: (ContinuationMarker, s.id),
    for (final c in s.corners) c.id: (ConnectionCorner, s.id),
  },
};

Iterable<void> validateBlockSteps(EcadProject project) sync* {
  if (project.blockDefinitions.length > ProjectLimits.maxDevices)
    throw invalidBlock;
  if (project.blockDefinitions.isEmpty &&
      project.pages.every((page) => page.blocks.isEmpty))
    return;
  final names = <(String, String)>{};
  final families = <String, String>{};
  final revisions = <String>{};
  final identities = <(String, String, String)>{};
  for (final d in project.blockDefinitions) {
    if (families.putIfAbsent(d.variantId, () => d.familyId) != d.familyId ||
        !revisions.add(d.revisionId) ||
        !identities.add(d.revisionKey))
      throw invalidBlock;
  }
  final allIds = <String>{};
  var count = 0;
  for (final id in projectIds(project)) {
    allIds.add(id);
    if (++count % 128 == 0) yield null;
  }
  final groups = families.values.toSet();
  if (families.keys.any(groups.contains) ||
      groups.any(allIds.contains) ||
      families.keys.any(allIds.contains))
    throw invalidBlock;
  yield null;
  final members = _members(project);
  yield null;
  for (final d in project.latestBlocks.values) {
    if (!names.add(d.nameKey)) throw invalidBlock;
  }
  final index = BlockEditIndex._();
  yield* index._read(project);
  // Local deletion must survive until the next merge or save.
  for (final e in index.slots.entries) {
    if (allIds.contains(e.key) && members[e.key] != e.value) throw invalidBlock;
  }
  for (final page in project.pages) {
    index.checkWires(page);
    yield null;
  }
}

final class BlockEditIndex {
  final slots = <String, (Type, String?)>{};
  final _owner = <String, String>{};
  final _exposed = <TerminalRef>{};

  BlockEditIndex._();

  BlockEditIndex(EcadProject project) {
    for (final _ in _read(project)) {}
  }

  Iterable<void> _read(EcadProject project) sync* {
    if (project.blockDefinitions.isEmpty &&
        project.pages.every((page) => page.blocks.isEmpty))
      return;
    final revisions = {
      for (final d in project.blockDefinitions) d.revisionId: d,
    };
    for (final page in project.pages) {
      if (page.blocks.isEmpty) continue;
      for (final instance in page.blocks) {
        final d = revisions[instance.revisionId] ?? (throw invalidBlock);
        if (instance.ids.length != d._types.length) throw invalidBlock;
        d.resolve(instance.values);
        for (final p in d.parameters) {
          if (p.type != BlockValue.article) continue;
          if (instance.values[p.key] case final String id
              when id.isNotEmpty && project.articleById(id) == null) {
            throw EcadException(
              Msg.blockMissingArticle(d.name, page.number, id, p.key),
              code: 'block_missing_article',
            );
          }
        }
        String actual(String id) =>
            instance.ids[d.key(id)] ?? (throw invalidBlock);
        for (final e in d._types.entries) {
          final value = actual(e.key);
          final (type, parent) = e.value;
          final onSheet = parent == d.source.sheet.id;
          final container =
              onSheet
                  ? page.id
                  : parent == null
                  ? null
                  : actual(parent);
          if (slots.containsKey(value)) throw invalidBlock;
          slots[value] = (type, container);
          if (onSheet) _owner[value] = instance.id;
        }
        _exposed.addAll(instance.interface(d).values);
        yield null;
      }
    }
  }

  void checkEdit(Sheet page) {
    if (slots.isEmpty) return;
    void check(String id, Type type) {
      final slot = slots[id];
      if (slot != null && slot != (type, page.id)) throw invalidBlock;
    }

    for (final d in page.devices) {
      check(d.id, Device);
    }
    for (final c in page.corners) {
      check(c.id, ConnectionCorner);
    }
    for (final m in page.continuations) {
      check(m.id, ContinuationMarker);
    }
    for (final w in page.wires) {
      check(w.id, Wire);
    }
    checkWires(page);
  }

  void checkWires(Sheet page) {
    if (page.blocks.isEmpty) return;
    for (final wire in AutoConnect.wires(page)) {
      final a = _owner[wire.from.ownerId], b = _owner[wire.to.ownerId];
      if (a == b) continue;
      for (final ref in [wire.from, wire.to]) {
        if (_owner.containsKey(ref.ownerId) &&
            (wire.isAutomatic || !_exposed.contains(ref)))
          throw blockPinConflict(ref.ownerId);
      }
    }
  }
}
