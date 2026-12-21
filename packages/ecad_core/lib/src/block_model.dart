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
const _maxValue = 8192;
const _maxParameters = 128;

enum BlockValue { text, number, boolean, article, terminalSignal }

final _decimalPattern = RegExp(
  r'^([+-]?)([0-9]*)(?:[.,]([0-9]*))?(?:[eE]([+-]?[0-9]+))?$',
);
final _invalidDecimal = EcadException(
  Msg.blockDecimalInvalid('${ProjectLimits.maxRevision}'),
  code: 'block_decimal',
);

String blockDecimal(Object? input) {
  if (input is! String || input.length > _maxValue) throw _invalidDecimal;
  final match = _decimalPattern.firstMatch(input.trim());
  if (match == null) throw _invalidDecimal;
  final whole = match[2]!, fraction = match[3] ?? '';
  final raw = whole + fraction;
  if (raw.isEmpty) throw _invalidDecimal;
  final start = raw.indexOf(RegExp('[1-9]'));
  if (start < 0) return '0';
  final exponent = int.tryParse(match[4] ?? '0');
  if (exponent == null || exponent.abs() > 9000) throw _invalidDecimal;
  final power = whole.length - start - 1 + exponent;
  var end = raw.length;
  while (raw.codeUnitAt(end - 1) == 48) {
    end--;
  }
  final digits = raw.substring(start, end);
  final limit = ProjectLimits.maxRevision.toString();
  if (power < -324 ||
      power == -324 && digits[0].compareTo('5') < 0 ||
      power >= limit.length ||
      power == limit.length - 1 &&
          digits.padRight(limit.length, '0').compareTo(limit) > 0) {
    throw _invalidDecimal;
  }
  final sign = match[1] == '-' ? '-' : '';
  String bounded(String value) {
    if (value.length > _maxValue) throw _invalidDecimal;
    return value;
  }

  if (power < -6) {
    final tail = digits.length == 1 ? '' : '.${digits.substring(1)}';
    return bounded('$sign${digits[0]}${tail}e$power');
  }
  final point = power + 1;
  if (point <= 0) return bounded('${sign}0.${'0' * -point}$digits');
  if (point >= digits.length) return sign + digits.padRight(point, '0');
  return bounded(
    '$sign${digits.substring(0, point)}.${digits.substring(point)}',
  );
}

final class BlockParameter {
  const BlockParameter(
    this.key,
    this.type, {
    Object? initial,
    this.required = false,
    this.target,
  }) : _initial = initial;
  final String key;
  final BlockValue type;
  final Object? _initial;
  Object? get initial =>
      type == BlockValue.number && _initial != null
          ? blockDecimal(_initial)
          : _initial;
  final bool required;
  final String? target;
  bool get binding =>
      type == BlockValue.article || type == BlockValue.terminalSignal;
  void check(Object? value) {
    final ok = switch (type) {
      BlockValue.text || BlockValue.terminalSignal =>
        value is String &&
            value.length <= (type == BlockValue.text ? _maxValue : 200) &&
            !value.contains('\x00') &&
            (!required || value.trim().isNotEmpty),
      BlockValue.number => value is String && blockDecimal(value) == value,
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
    final type = jsonEnum(m, 'type', BlockValue.values);
    return BlockParameter(
      _id(m, 'key'),
      type,
      initial:
          type == BlockValue.number && m['initial'] != null
              ? blockDecimal(m['initial'])
              : m['initial'],
      required: jsonBool(m, 'required', fallback: false),
      target: m['target'] == null ? null : _id(m, 'target'),
    );
  }
}

final class BlockTextConflict extends EcadException {
  BlockTextConflict._(
    this._project,
    this.sheetId,
    this.instanceId,
    this.id,
    this.binding,
    this.rendered,
    this.edited,
  ) : super(Msg.blockTextConflict(id), code: 'block_text_conflict');

  final EcadProject _project;
  final BlockTextTemplate binding;
  final String sheetId, instanceId, id, rendered, edited;
  String get template => binding.original;

  BlockTextDecision keep([List<String>? literals]) => BlockTextDecision._(
    this,
    literals == null
        ? binding
        : BlockTextTemplate(literals, binding.parameters),
  );
  BlockTextDecision fixed() => BlockTextDecision._(this, null);
}

final class BlockTextDecision {
  BlockTextDecision._(this.conflict, this._binding);
  final BlockTextConflict conflict;
  final BlockTextTemplate? _binding;
}

const _badTemplate = EcadException(
  Msg.blockTemplateTokens,
  code: 'block_template_tokens',
);
final _parameterName = RegExp(r'^[A-Z][A-Z0-9_]{0,63}$');

final class BlockTextTemplate {
  BlockTextTemplate(List<String> literals, List<String> parameters)
    : literals = List.unmodifiable(literals),
      parameters = List.unmodifiable(parameters) {
    if (literals.length != parameters.length + 1 ||
        parameters.any((k) => !_parameterName.hasMatch(k)) ||
        literals.any((v) => v.contains('\x00')) ||
        original.length > ProjectLimits.maxDrawingText)
      throw _badTemplate;
  }

  final List<String> literals, parameters;
  String get original => _compose((key) => '\${$key}');
  String _compose(String Function(String) fill) {
    final result = StringBuffer(literals.first);
    for (final (i, key) in parameters.indexed) {
      result
        ..write(fill(key))
        ..write(literals[i + 1]);
    }
    return result.toString();
  }

  String render(
    Map<String, Object> values,
    String language,
    Set<String> numbers,
  ) => _compose(
    (key) => switch (values[key]) {
      bool b => b ? '1' : '0',
      null => '',
      final v =>
        numbers.contains(key)
            ? Languages.decimal(blockDecimal(v), language)
            : '$v',
    },
  );

  BlockTextTemplate? review(
    EcadProject project,
    String sheet,
    BlockInstance instance,
    String id,
    String key,
    String rendered,
    String edited,
    BlockTextDecision? decision,
  ) {
    if (instance.textStates[key] == null) {
      if (decision != null) throw staleBlock;
      return this;
    }
    if (decision == null) {
      throw BlockTextConflict._(
        project,
        sheet,
        instance.id,
        id,
        this,
        rendered,
        edited,
      );
    }
    final conflict = decision.conflict;
    if (!identical(project, conflict._project) ||
        sheet != conflict.sheetId ||
        conflict.instanceId != instance.id ||
        conflict.id != id ||
        !identical(this, conflict.binding) ||
        rendered != conflict.rendered ||
        edited != conflict.edited)
      throw staleBlock;
    return decision._binding;
  }

  Map<String, Object> toJson() => {
    'literals': literals,
    'parameters': parameters,
  };
  factory BlockTextTemplate.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidLinkedBlock,
      allowed: const {'literals', 'parameters'},
    );
    List<String> list(String key) => [
      for (final item in jsonList(m, key, max: ProjectLimits.maxDrawingText))
        jsonString({'v': item}, 'v', max: ProjectLimits.maxDrawingText),
    ];
    return BlockTextTemplate(list('literals'), list('parameters'));
  }
}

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

String _fieldText(Object? value, [int limit = ProjectLimits.maxDrawingText]) {
  if (value is! String || value.length > limit || value.contains('\x00')) {
    throw invalidBlock;
  }
  return value;
}

String _fieldLanguage(Object? value) {
  final language = _fieldText(value, 16);
  if (!Languages.supported.contains(language)) throw invalidBlock;
  return language;
}

void _checkFieldMap(
  Map<String, String?> fields, {
  int limit = ProjectLimits.maxDrawingText,
}) {
  if (fields.length > _limit) throw invalidBlock;
  for (final entry in fields.entries) {
    if (!_valid(entry.key)) throw invalidBlock;
    if (entry.value case final text?) _fieldText(text, limit);
  }
}

final class BlockRendering {
  BlockRendering(this.language, this.text) {
    _checkFormat();
  }
  final String language;
  final String? text;

  void _checkFormat() {
    _fieldLanguage(language);
    if (text != null) _fieldText(text);
  }

  Map<String, String> toJson() {
    _checkFormat();
    return {'language': language, if (text case final value?) 'text': value};
  }

  factory BlockRendering.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidLinkedBlock,
      allowed: const {'language', 'text'},
    );
    return BlockRendering(
      _fieldLanguage(m['language']),
      m.containsKey('text') ? _fieldText(m['text']) : null,
    );
  }
}

final class BlockTextOrigin {
  BlockTextOrigin._(
    this.projectId,
    this.sheetId,
    this.instanceId,
    this.revisionId,
    this.key,
    this.memberId,
  ) {
    if (![
      projectId,
      sheetId,
      instanceId,
      revisionId,
      key,
      memberId,
    ].every(_valid)) {
      throw invalidBlock;
    }
  }

  final String projectId, sheetId, instanceId, revisionId, key, memberId;

  factory BlockTextOrigin.fromInstance(
    EcadProject project,
    Sheet sheet,
    BlockInstance instance,
    String key,
  ) {
    if (instance.textStates[key] == null) throw invalidBlock;
    return BlockTextOrigin._(
      project.id,
      sheet.id,
      instance.id,
      instance.revisionId,
      key,
      instance.ids[key] ?? (throw invalidBlock),
    );
  }

  Map<String, String> toJson() => {
    'projectId': projectId,
    'sheetId': sheetId,
    'instanceId': instanceId,
    'revisionId': revisionId,
    'key': key,
    'memberId': memberId,
  };

  factory BlockTextOrigin.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidLinkedBlock,
      allowed: const {
        'projectId',
        'sheetId',
        'instanceId',
        'revisionId',
        'key',
        'memberId',
      },
    );
    return BlockTextOrigin._(
      _id(m, 'projectId'),
      _id(m, 'sheetId'),
      _id(m, 'instanceId'),
      _id(m, 'revisionId'),
      _id(m, 'key'),
      _id(m, 'memberId'),
    );
  }
}

final class BlockDefinition {
  BlockDefinition({
    required this.familyId,
    required this.variantId,
    required this.revisionId,
    String? sourceFamilyId,
    String? sourceVariantId,
    String? sourceRevisionId,
    required this.name,
    required this.variant,
    required this.source,
    Map<String, BlockTextTemplate> templates = const {},
    Map<String, String> initialOverrides = const {},
    Map<String, BlockRendering> initialRenderings = const {},
    Map<String, BlockTextOrigin> textOrigins = const {},
    List<BlockParameter> parameters = const [],
    Map<String, TerminalRef>? pins,
    Map<String, String> keys = const {},
  }) : sourceFamilyId = sourceFamilyId ?? familyId,
       sourceVariantId = sourceVariantId ?? variantId,
       sourceRevisionId = sourceRevisionId ?? revisionId,
       templates = Map.unmodifiable(templates),
       initialOverrides = Map.unmodifiable(initialOverrides),
       initialRenderings = Map.unmodifiable(initialRenderings),
       textOrigins = Map.unmodifiable(textOrigins),
       parameters = List.unmodifiable(parameters),
       pins = Map.unmodifiable(pins ?? freeBlockPins(source.sheet)),
       keys = Map.unmodifiable(keys) {
    final data = source.data;
    if (![
          familyId,
          variantId,
          revisionId,
          this.sourceFamilyId,
          this.sourceVariantId,
          this.sourceRevisionId,
        ].every(_valid) ||
        {
              this.sourceFamilyId,
              this.sourceVariantId,
              this.sourceRevisionId,
            }.length !=
            3 ||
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
    final fields = textByKey;
    _checkFormat();
    for (final entry in templates.entries) {
      final template = entry.value;
      if (fields[entry.key] != template.original || template.parameters.isEmpty)
        throw _badTemplate;
      for (final k in template.parameters) {
        if (!visible.contains(k)) throw _badValue(k);
      }
    }
    for (final e in initialRenderings.entries) {
      final t = templates[e.key];
      if (t == null ||
          initialOverrides.containsKey(e.key) != (e.value.text == null)) {
        throw invalidBlock;
      }
      if (e.value.text != null &&
          t.render(defaultValues, e.value.language, numberKeys) !=
              e.value.text) {
        throw invalidBlock;
      }
    }
  }

  late final _componentKeys = {
    for (final c in source.data.components) key(c.id),
  };

  void _checkLocal(String key, String text) {
    if (!textByKey.containsKey(key)) throw invalidBlock;
    _fieldText(
      text,
      _componentKeys.contains(key)
          ? ProjectLimits.maxComponentDescription
          : ProjectLimits.maxDrawingText,
    );
  }

  void _checkFormat() {
    if (parameters.length > _maxParameters ||
        members.length > _limit ||
        initialOverrides.length > _limit ||
        initialRenderings.length > _limit) {
      throw invalidBlock;
    }
    _checkFieldMap(source.pairs, limit: 128);
    _checkFieldMap(keys, limit: 128);
    initialOverrides.forEach(_checkLocal);
    for (final e in textOrigins.entries) {
      final id = e.value.memberId;
      if (!_types.containsKey(id) ||
          key(id) != e.key ||
          !textByKey.containsKey(e.key) ||
          templates.containsKey(e.key) &&
              !initialOverrides.containsKey(e.key)) {
        throw invalidBlock;
      }
    }
    for (final e in initialRenderings.entries) {
      if (e.value.text case final text?) _checkLocal(e.key, text);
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
    List<BlockParameter>? parameters,
    Map<String, BlockTextTemplate>? templates,
    Map<String, TerminalRef>? pins,
  }) {
    if (page.locked)
      throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
    final selection = SchematicSelection.capture(
      project,
      page,
      ids,
      includeSuppliers: true,
      preserveBlocks: false,
    );
    final inherited = inheritedText(project, page, selection);
    final fields = templates ?? inherited.templates;
    final params = parameters ?? inherited.parameters;
    final overrides = {
      for (final e in inherited.overrides.entries)
        if (sameJson(
          fields[e.key]?.toJson(),
          inherited.templates[e.key]?.toJson(),
        ))
          e.key: e.value,
    };
    return BlockDefinition(
      familyId: familyId ?? newId('family'),
      variantId: variantId ?? newId('variant'),
      revisionId: newId('revision'),
      name: name,
      variant: variant,
      source: withText(selection, fields).forBlock(project, params),
      parameters: params,
      templates: {
        for (final e in fields.entries)
          if (e.value.parameters.isNotEmpty) e.key: e.value,
      },
      initialRenderings: retainedRenderings(
        inherited.renderings,
        fields,
        params,
        overrides,
      ),
      initialOverrides: overrides,
      textOrigins: {
        for (final e in inherited.origins.entries)
          if (overrides.containsKey(e.key) || !fields.containsKey(e.key))
            e.key: e.value,
      },
      pins: pins,
    );
  }

  static Map<String, BlockRendering> retainedRenderings(
    Map<String, BlockRendering> current,
    Map<String, BlockTextTemplate> templates,
    List<BlockParameter> parameters,
    Map<String, String> overrides,
  ) {
    if (current.isEmpty) return const {};
    final defaults = {
      for (final p in parameters)
        if (p.initial case final v?) p.key: v,
    };
    final numbers = {
      for (final p in parameters)
        if (p.type == BlockValue.number) p.key,
    };
    return {
      for (final e in current.entries)
        if (templates[e.key] case final t? when t.parameters.isNotEmpty)
          if (overrides.containsKey(e.key))
            e.key: BlockRendering(e.value.language, null)
          else if (e.value.text != null &&
              t.render(defaults, e.value.language, numbers) == e.value.text)
            e.key: e.value,
    };
  }

  static ({
    Map<String, BlockRendering> renderings,
    Map<String, BlockTextOrigin> origins,
    Map<String, BlockTextTemplate> templates,
    List<BlockParameter> parameters,
    Map<String, String> overrides,
  })
  inheritedText(EcadProject project, Sheet page, SchematicSelection selection) {
    final fields = textFields(selection.data);
    final templates = <String, BlockTextTemplate>{};
    final params = <String, BlockParameter>{};
    final overrides = <String, String>{};
    final renderings = <String, BlockRendering>{};
    final origins = <String, BlockTextOrigin>{};
    for (final instance in page.blocks) {
      final definition = project.blockRevision(instance.revisionId);
      for (final e in definition.textByKey.entries) {
        final id = instance.ids[e.key];
        if (id == null) continue;
        final actual = fields[id];
        if (actual == null) continue;
        final binding = definition.templates[e.key];
        final local = instance.textStates[e.key];
        if (local != null) {
          overrides[id] = local;
          origins[id] = BlockTextOrigin.fromInstance(
            project,
            page,
            instance,
            e.key,
          );
        }
        if (binding == null) {
          if (local != null) templates[id] = BlockTextTemplate([e.value], []);
          continue;
        }
        final language = instance.languageFor(e.key);
        renderings[id] = BlockRendering(
          language,
          local == null ? actual : null,
        );
        final t = binding;
        final renamed = <String, String>{};
        for (final key in t.parameters.toSet()) {
          final p = definition.parameters.firstWhere((p) => p.key == key);
          final initial = instance.values[key] ?? p.initial;
          var name = key;
          var suffix = 2;
          while (params.containsKey(name) &&
              (params[name]!.initial != initial ||
                  params[name]!.type != p.type ||
                  params[name]!.required != p.required)) {
            final tail = '_${suffix++}';
            name =
                '${key.substring(0, key.length.clamp(0, 64 - tail.length))}$tail';
          }
          renamed[key] = name;
          params[name] = BlockParameter(
            name,
            p.type,
            initial: initial,
            required: p.required,
          );
        }
        templates[id] = BlockTextTemplate(t.literals, [
          for (final k in t.parameters) renamed[k]!,
        ]);
      }
    }
    return (
      templates: templates,
      parameters: params.values.toList(),
      overrides: overrides,
      renderings: renderings,
      origins: origins,
    );
  }

  final String familyId, variantId, revisionId, name, variant;
  final String sourceFamilyId, sourceVariantId, sourceRevisionId;
  (String, String, String) get revisionKey => (
    sourceFamilyId,
    sourceVariantId,
    sourceRevisionId,
  );
  (String, String) get nameKey => (name.toLowerCase(), variant.toLowerCase());
  final SchematicSelection source;
  final Map<String, BlockTextTemplate> templates;
  final Map<String, String> initialOverrides;
  final Map<String, BlockRendering> initialRenderings;
  final Map<String, BlockTextOrigin> textOrigins;
  late final defaultValues = Map<String, Object>.unmodifiable({
    for (final p in parameters)
      if (p.initial case final v?) p.key: v,
  });

  bool useInitialRendering(String key, Map<String, Object> values) =>
      initialRenderings.containsKey(key) &&
      templates[key]!.parameters.every((k) => values[k] == defaultValues[k]);
  late final textByKey = Map<String, String>.unmodifiable({
    for (final e in textFields(source.data).entries) key(e.key): e.value,
  });
  final Map<String, TerminalRef> pins;
  final List<BlockParameter> parameters;
  // A save from an instance has project IDs distinct from the original member keys.
  final Map<String, String> keys;
  String key(String id) => keys[id] ?? id;
  late final _types = _members(source.data);
  Iterable<String> get members => _types.keys;
  static Iterable<String> memberIds(SchematicSelection selection) =>
      _members(selection.data).keys;

  static Map<String, String> textFields(EcadProject data) => {
    for (final c in data.components) c.id: c.description,
    for (final g in data.pages.single.graphics)
      if (g.kind == DrawingKind.text) g.id: g.text,
  };

  static SchematicSelection withText(
    SchematicSelection source,
    Map<String, BlockTextTemplate> fields, {
    Map<String, String> keys = const {},
    String Function(BlockTextTemplate)? render,
    Map<String, String> overrides = const {},
  }) =>
      _textSteps(
        source,
        fields,
        keys: keys,
        render: render,
        overrides: overrides,
      ).last!;

  static Iterable<SchematicSelection?> _textSteps(
    SchematicSelection source,
    Map<String, BlockTextTemplate> fields, {
    Map<String, String> keys = const {},
    String Function(BlockTextTemplate)? render,
    Map<String, String> overrides = const {},
  }) sync* {
    if (fields.isEmpty && overrides.isEmpty) {
      yield source;
      return;
    }
    String text(String id, String fallback) {
      final key = keys[id] ?? id;
      if (overrides[key] case final text?) return text;
      final binding = fields[key];
      return binding == null
          ? fallback
          : render?.call(binding) ?? binding.original;
    }

    var work = 0;
    final components = <Component>[];
    for (final c in source.data.components) {
      final value = text(c.id, c.description);
      components.add(
        value == c.description ? c : c.copyWith(description: value),
      );
      if (++work % 32 == 0) yield null;
    }
    final graphics = <DrawingElement>[];
    for (final g in source.sheet.graphics) {
      final value = g.kind == DrawingKind.text ? text(g.id, g.text) : g.text;
      graphics.add(value == g.text ? g : g.copyWith(text: value));
      if (++work % 64 == 0) yield null;
    }
    yield SchematicSelection(
      source.data.copyWith(
        components: components,
        pages: [source.sheet.copyWith(graphics: graphics)],
      ),
      source.anchor,
      pairs: source.pairs,
    );
  }

  late final parameterTypes = Map<String, BlockValue>.unmodifiable({
    for (final p in parameters) p.key: p.type,
  });
  late final targets = Map<String, BlockParameter>.unmodifiable({
    for (final p in parameters)
      if (p.binding) p.target!: p,
  });

  late final numberKeys = Set<String>.unmodifiable({
    for (final p in parameters)
      if (p.type == BlockValue.number) p.key,
  });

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
      final resolved = p.type == BlockValue.number ? blockDecimal(v) : v;
      p.check(resolved);
      result[p.key] = resolved;
    }
    if (rest.isNotEmpty) throw _badValue(rest.first);
    return result;
  }

  SchematicSelection render(
    Map<String, Object> values,
    String language, {
    bool initial = true,
  }) => renderSteps(values, language, initial: initial).last!;

  Iterable<SchematicSelection?> renderSteps(
    Map<String, Object> values,
    String language, {
    bool initial = true,
    Map<String, String?> textStates = const {},
    Map<String, String> renderLanguages = const {},
  }) => _textSteps(
    source,
    templates,
    keys: keys,
    overrides:
        initial
            ? {
              for (final e in initialRenderings.entries)
                if (e.value.text != null && useInitialRendering(e.key, values))
                  e.key: e.value.text!,
              ...initialOverrides,
            }
            : {
              for (final e in renderLanguages.entries)
                if (textStates[e.key] == null)
                  if (templates[e.key] case final t?)
                    e.key: t.render(values, e.value, numberKeys),
              for (final e in textStates.entries)
                if (e.value case final text?) e.key: text,
            },
    render: (t) => t.render(values, language, numberKeys),
  );

  BlockDefinition revise({
    Map<String, BlockTextTemplate>? templates,
    Map<String, String>? initialOverrides,
    Map<String, BlockRendering>? initialRenderings,
    Map<String, BlockTextOrigin>? textOrigins,
    SchematicSelection? source,
    Map<String, String>? keys,
    Map<String, TerminalRef>? pins,
    List<BlockParameter>? parameters,
    String? familyId,
    String? variantId,
    String? name,
    String? variant,
    String? revisionId,
    String? sourceFamilyId,
    String? sourceVariantId,
    String? sourceRevisionId,
  }) {
    final continuing =
        (familyId == null || familyId == this.familyId) &&
        (variantId == null || variantId == this.variantId);
    return BlockDefinition(
      familyId: familyId ?? this.familyId,
      variantId: variantId ?? this.variantId,
      revisionId: revisionId ?? newId('revision'),
      sourceFamilyId:
          sourceFamilyId ?? (continuing ? this.sourceFamilyId : null),
      sourceVariantId:
          sourceVariantId ?? (continuing ? this.sourceVariantId : null),
      sourceRevisionId:
          sourceRevisionId ??
          (continuing && revisionId == this.revisionId
              ? this.sourceRevisionId
              : null),
      name: name ?? this.name,
      variant: variant ?? this.variant,
      source: source ?? this.source,
      pins: pins ?? this.pins,
      keys: keys ?? this.keys,
      parameters: parameters ?? this.parameters,
      templates: templates ?? this.templates,
      initialOverrides: initialOverrides ?? this.initialOverrides,
      textOrigins:
          textOrigins ??
          (revisionId == this.revisionId ? this.textOrigins : const {}),
      initialRenderings:
          initialRenderings ??
          retainedRenderings(
            this.initialRenderings,
            templates ?? this.templates,
            parameters ?? this.parameters,
            initialOverrides ?? this.initialOverrides,
          ),
    );
  }

  Map<String, Object?> toJson({bool includeContent = true}) {
    _checkFormat();
    return {
      'familyId': familyId,
      'variantId': variantId,
      'revisionId': revisionId,
      if (sourceFamilyId != familyId) 'sourceFamilyId': sourceFamilyId,
      if (sourceVariantId != variantId) 'sourceVariantId': sourceVariantId,
      if (sourceRevisionId != revisionId) 'sourceRevisionId': sourceRevisionId,
      'name': name,
      'variant': variant,
      'content': includeContent ? source.data.toJson() : null,
      'anchor': source.anchor.toJson(),
      'pairs': source.pairs,
      'keys': keys,
      'templates': templates.map((k, t) => MapEntry(k, t.toJson())),
      if (initialOverrides.isNotEmpty) 'initialOverrides': initialOverrides,
      if (textOrigins.isNotEmpty)
        'textOrigins': textOrigins.map(
          (key, origin) => MapEntry(key, origin.toJson()),
        ),
      if (initialRenderings.isNotEmpty)
        'initialRenderings': initialRenderings.map(
          (k, r) => MapEntry(k, r.toJson()),
        ),
      'parameters': parameters.map((v) => v.toJson()).toList(),
      'pins': pins.map((k, v) => MapEntry(k, v.toJson())),
    };
  }

  factory BlockDefinition.fromJson(Object? value) {
    final m = jsonObject(
      value,
      Msg.invalidLinkedBlock,
      allowed: const {
        'familyId',
        'variantId',
        'revisionId',
        'sourceFamilyId',
        'sourceVariantId',
        'sourceRevisionId',
        'name',
        'variant',
        'content',
        'anchor',
        'pairs',
        'keys',
        'templates',
        'initialOverrides',
        'initialRenderings',
        'textOrigins',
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
      sourceFamilyId:
          m.containsKey('sourceFamilyId') ? _id(m, 'sourceFamilyId') : null,
      sourceVariantId:
          m.containsKey('sourceVariantId') ? _id(m, 'sourceVariantId') : null,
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
      textOrigins: jsonObject(
        m['textOrigins'] ?? const {},
        Msg.invalidLinkedBlock,
      ).map((k, v) => MapEntry(k, BlockTextOrigin.fromJson(v))),
      initialRenderings: jsonObject(
        m['initialRenderings'] ?? const {},
        Msg.invalidLinkedBlock,
      ).map((k, v) => MapEntry(k, BlockRendering.fromJson(v))),
      initialOverrides: jsonObject(
        m['initialOverrides'] ?? const {},
        Msg.invalidLinkedBlock,
      ).map((key, value) => MapEntry(key, _fieldText(value))),
      templates: jsonObject(
        m['templates'],
        Msg.invalidLinkedBlock,
      ).map((k, v) => MapEntry(k, BlockTextTemplate.fromJson(v))),
      parameters:
          jsonList(
            m,
            'parameters',
            max: _maxParameters,
          ).map(BlockParameter.fromJson).toList(),
      pins: jsonObject(m['pins'], Msg.invalidLinkedBlock).map((k, v) {
        final ref = WireEndpoint.fromJson(v);
        if (ref is! TerminalRef) throw invalidBlock;
        return MapEntry(k, ref);
      }),
    );
  }

  bool same(BlockDefinition other) =>
      identical(this, other) || sameJson(toJson(), other.toJson());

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
      } {
    for (final d in project.blockDefinitions) {
      for (final identity in {
        (d.familyId, d.variantId),
        (d.sourceFamilyId, d.sourceVariantId),
      }) {
        (_variants[identity] ??= {})[d.variantId] = d;
      }
    }
  }

  final Map<(String, String, String), BlockDefinition> _installed;
  final _variants = <(String, String), Map<String, BlockDefinition>>{};
  final Set<String> _reserved;

  bool contains(BlockDefinition d) => _installed.containsKey(d.revisionKey);

  static Never _conflict(BlockDefinition d) =>
      throw EcadException(
        Msg.blockNameConflict(d.name),
        code: 'block_name_conflict',
      );

  Map<String, BlockDefinition> targetsFor(
    Iterable<BlockDefinition> incoming, {
    Set<String>? pinned,
  }) {
    final exact = <String, Map<String, BlockDefinition>>{};
    final missing = <String, List<BlockDefinition>>{};
    for (final d in incoming) {
      final installed = _installed[d.revisionKey];
      if (installed != null) {
        (exact[d.variantId] ??= {})[installed.variantId] = match(d, installed);
      } else if (pinned == null || pinned.contains(d.revisionId)) {
        (missing[d.variantId] ??= []).add(d);
      }
    }
    final targets = <String, BlockDefinition>{};
    for (final group in missing.entries) {
      final choices = exact[group.key] ?? <String, BlockDefinition>{};
      if (choices.isEmpty) {
        for (final d in group.value) {
          final source = _variants[(d.sourceFamilyId, d.sourceVariantId)];
          final local = _variants[(d.familyId, d.variantId)];
          choices.addAll(source ?? local ?? const {});
        }
      }
      if (choices.length > 1) _conflict(group.value.first);
      if (choices.isNotEmpty) targets[group.key] = choices.values.single;
    }
    return targets;
  }

  static BlockDefinition _map(
    BlockDefinition d,
    BlockDefinition target,
    String id,
  ) {
    if (id == d.revisionId &&
        target.familyId == d.familyId &&
        target.variantId == d.variantId)
      return d;
    return d.revise(
      familyId: target.familyId,
      variantId: target.variantId,
      revisionId: id,
      sourceFamilyId: d.sourceFamilyId,
      sourceVariantId: d.sourceVariantId,
      sourceRevisionId: d.sourceRevisionId,
      textOrigins: d.textOrigins,
    );
  }

  static BlockDefinition match(
    BlockDefinition incoming,
    BlockDefinition installed,
  ) {
    if (!identical(incoming, installed) &&
        !installed.portable.same(
          _map(incoming, installed, installed.revisionId).portable,
        )) {
      _conflict(incoming);
    }
    return installed;
  }

  BlockDefinition resolve(BlockDefinition d, {BlockDefinition? adopt}) {
    final existing = _installed[d.revisionKey];
    if (existing != null) return match(d, existing);
    final target = adopt ?? targetsFor([d])[d.variantId] ?? d;
    final id =
        _reserved.contains(d.revisionId) ? newId('revision') : d.revisionId;
    _reserved.add(id);
    return _map(d, target, id);
  }
}

bool _point(Vec2 p) =>
    p.x.abs() <= ProjectLimits.maxCoordinate &&
    p.y.abs() <= ProjectLimits.maxCoordinate;
void _checkValues(Map<String, Object?> values) {
  if (values.length > _maxParameters) throw invalidBlock;
  for (final v in values.values) {
    // A JSON number may already have underflowed before the parameter type is known.
    if (v is num) throw _invalidDecimal;
    if (v is! bool) _fieldText(v, _maxValue);
  }
}

Map<String, Object> blockValues(Object? value) {
  final m = jsonObject(value, Msg.invalidLinkedBlock);
  _checkValues(m);
  return m.cast<String, Object>();
}

final class BlockInstance {
  BlockInstance({
    required this.id,
    required this.revisionId,
    required this.transform,
    this.language = 'en',
    required Map<String, String?> textStates,
    Map<String, String> renderLanguages = const {},
    required Map<String, String> ids,
    required Map<String, Object> values,
  }) : ids = Map.unmodifiable(ids),
       textStates = Map.unmodifiable(textStates),
       renderLanguages = Map.unmodifiable(renderLanguages),
       values = Map.unmodifiable(values) {
    _checkFormat();
    if (!_valid(id) ||
        !_valid(revisionId) ||
        !_point(transform.origin) ||
        !const {0, 90, 180, 270}.contains(transform.rotation) ||
        ids.values.any((id) => !_valid(id)) ||
        ids.values.toSet().length != ids.length)
      throw invalidBlock;
  }

  void _checkFormat() {
    _fieldLanguage(language);
    _checkFieldMap(textStates);
    _checkValues(values);
    if (ids.length > _limit || ids.keys.any((k) => !_valid(k)))
      throw invalidBlock;
    for (final e in renderLanguages.entries) {
      if (!textStates.containsKey(e.key)) throw invalidBlock;
      _fieldLanguage(e.value);
    }
  }

  final String id, revisionId, language;
  final SymbolTransform transform;
  final Map<String, String> ids;
  final Map<String, Object> values;
  // Null inherits the template. Even a matching or empty string is a local edit.
  final Map<String, String?> textStates;
  final Map<String, String> renderLanguages;
  String languageFor(String key) => renderLanguages[key] ?? language;

  String effectiveText(BlockDefinition definition, String key) =>
      textStates[key] ??
      definition.templates[key]?.render(
        values,
        languageFor(key),
        definition.numberKeys,
      ) ??
      definition.textByKey[key]!;

  BlockInstance copyWith({
    String? revisionId,
    Map<String, Object>? values,
    Map<String, String?>? textStates,
  }) => BlockInstance(
    id: id,
    revisionId: revisionId ?? this.revisionId,
    transform: transform,
    language: language,
    textStates: textStates ?? this.textStates,
    renderLanguages: renderLanguages,
    ids: ids,
    values: values ?? this.values,
  );
  BlockInstance transformed(SymbolTransform delta) => BlockInstance(
    id: id,
    revisionId: revisionId,
    ids: ids,
    values: values,
    language: language,
    textStates: textStates,
    renderLanguages: renderLanguages,
    transform: SymbolTransform(
      origin: delta.toWorld(transform.origin),
      rotation: delta.angle(transform.rotation),
      mirrored: delta.mirrored != transform.mirrored,
    ),
  );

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

  Map<String, Object?> toJson({bool includeTransform = true}) {
    _checkFormat();
    return {
      'id': id,
      'revisionId': revisionId,
      'ids': ids,
      'values': values,
      'language': language,
      'textStates': textStates,
      if (renderLanguages.isNotEmpty) 'renderLanguages': renderLanguages,
      if (includeTransform) ...{
        'position': transform.origin.toJson(),
        'rotation': transform.rotation,
        'mirrored': transform.mirrored,
      },
    };
  }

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
        'textStates',
        'renderLanguages',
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
      textStates: jsonObject(
        m['textStates'],
        Msg.invalidLinkedBlock,
      ).map((k, v) => MapEntry(k, v == null ? null : _fieldText(v))),
      renderLanguages: jsonObject(
        m['renderLanguages'] ?? const {},
        Msg.invalidLinkedBlock,
      ).map((key, value) => MapEntry(key, _fieldLanguage(value))),
      language: _fieldLanguage(m['language']),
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
  EcadProject normalizeBlockNumbers() {
    if (blockDefinitions.isEmpty) return this;
    final definitions = {for (final d in blockDefinitions) d.revisionId: d};
    final edits = <BlockInstance, BlockInstance>{};
    for (final page in pages) {
      for (final b in page.blocks) {
        final d = definitions[b.revisionId];
        if (d == null) continue;
        final normalized = <String, Object>{};
        for (final key in d.numberKeys) {
          if (b.values[key] case final value?) {
            final parsed = blockDecimal(value);
            if (parsed != value) normalized[key] = parsed;
          }
        }
        if (normalized.isNotEmpty)
          edits[b] = b.copyWith(values: {...b.values, ...normalized});
      }
    }
    if (edits.isEmpty) return this;
    return copyWith(
      pages: [
        for (final s in pages)
          if (s.blocks.any(edits.containsKey))
            s.copyWith(blocks: [for (final b in s.blocks) edits[b] ?? b])
          else
            s,
      ],
    );
  }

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

Map<String, (Type, String?)> _members(EcadProject project) {
  final members = <String, (Type, String?)>{};
  for (final _ in _collectMembers(project, members)) {}
  return members;
}

Iterable<void> _collectMembers(
  EcadProject project,
  Map<String, (Type, String?)> members,
) sync* {
  var count = 0;
  Iterable<void> add<T extends Object>(
    List<T> items,
    String Function(T) id,
    String? owner,
  ) sync* {
    for (final item in items) {
      members[id(item)] = (T, owner);
      if (++count % 128 == 0) yield null;
    }
  }

  for (final c in project.components) {
    members[c.id] = (Component, null);
    if (c.electrical case final e?) {
      for (final t in e.terminals) {
        members[t.id] = (ComponentTerminal, c.id);
      }
      for (final f in e.functions) {
        members[f.id] = (ComponentFunction, c.id);
      }
    }
    if (++count % 32 == 0) yield null;
  }
  yield* add(project.continuationLinks, (v) => v.id, null);
  for (final s in project.pages) {
    yield* add(s.devices, (v) => v.id, s.id);
    yield* add(s.wires, (v) => v.id, s.id);
    yield* add(s.graphics, (v) => v.id, s.id);
    yield* add(s.continuations, (v) => v.id, s.id);
    yield* add(s.corners, (v) => v.id, s.id);
  }
}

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
  final members = <String, (Type, String?)>{};
  yield* _collectMembers(project, members);
  yield null;
  for (final d in project.latestBlocks.values) {
    if (!names.add(d.nameKey)) throw invalidBlock;
  }
  final index = BlockEditIndex._();
  yield* index._read(project);
  // Local deletion must survive until the next merge or save.
  for (final e in index.slots.entries) {
    if (++count % 64 == 0) yield null;
    if (allIds.contains(e.key) && members[e.key] != e.value) throw invalidBlock;
  }
  for (final page in project.pages) {
    if (page.blocks.isNotEmpty) yield* AutoConnect.prepare(page);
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
    var work = 0;
    if (project.blockDefinitions.isEmpty &&
        project.pages.every((page) => page.blocks.isEmpty))
      return;
    final revisions = {
      for (final d in project.blockDefinitions) d.revisionId: d,
    };
    late final components = {for (final c in project.components) c.id: c};
    for (final page in project.pages) {
      if (page.blocks.isEmpty) continue;
      final labels = <String, String>{};
      for (final g in page.graphics) {
        if (g.kind == DrawingKind.text) labels[g.id] = g.text;
        if (++work % 64 == 0) yield null;
      }
      for (final instance in page.blocks) {
        final d = revisions[instance.revisionId] ?? (throw invalidBlock);
        if (instance.ids.length != d._types.length) throw invalidBlock;
        final values = d.resolve(instance.values);
        if (instance.textStates.length != d.textByKey.length)
          throw invalidBlock;
        for (final field in d.textByKey.entries) {
          if (++work % 32 == 0) yield null;
          final key = field.key;
          if (!instance.textStates.containsKey(key)) throw invalidBlock;
          final id = instance.ids[key] ?? (throw invalidBlock);
          final local = instance.textStates[key];
          if (local != null) d._checkLocal(key, local);
          final value = labels[id] ?? components[id]?.description;
          if (value == null) continue;
          final stored = instance.effectiveText(d, key);
          if (value != stored)
            throw EcadException(
              Msg.blockEditorRequired(id),
              code: 'block_editor_required',
            );
        }
        for (final key in d.numberKeys) {
          if (instance.values[key] != values[key]) throw _invalidDecimal;
        }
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
          if (++work % 64 == 0) yield null;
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
