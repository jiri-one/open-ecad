// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'model.dart';

enum StructureAspect {
  function('='),
  location('+'),
  product('-');

  const StructureAspect(this.sign);
  final String sign;

  String label(List<String> path) =>
      path.isEmpty ? '' : '$sign${path.join(sign)}';
}

bool structurePathStartsWith(List<String> path, List<String> prefix) =>
    prefix.length <= path.length &&
    prefix.indexed.every((v) => path[v.$1] == v.$2);

StructureContext replaceStructurePrefix(
  StructureContext context,
  StructureAspect aspect,
  List<String> prefix,
  List<String> replacement,
) {
  final paths = context.paths;
  final path = paths[aspect.index];
  if (!structurePathStartsWith(path, prefix)) return context;
  paths[aspect.index] = [...replacement, ...path.skip(prefix.length)];
  return StructureContext(
    functionPath: paths[0],
    locationPath: paths[1],
    productPath: paths[2],
  );
}

class StructureContext {
  StructureContext({
    List<String> functionPath = const [],
    List<String> locationPath = const [],
    List<String> productPath = const [],
  }) : functionPath = List.unmodifiable(functionPath),
       locationPath = List.unmodifiable(locationPath),
       productPath = List.unmodifiable(productPath);
  const StructureContext.empty()
    : functionPath = const [],
      locationPath = const [],
      productPath = const [];
  final List<String> functionPath, locationPath, productPath;
  bool get isEmpty =>
      functionPath.isEmpty && locationPath.isEmpty && productPath.isEmpty;
  String get prefix =>
      '${StructureAspect.function.label(functionPath)}'
      '${StructureAspect.location.label(locationPath)}'
      '${StructureAspect.product.label(productPath)}';
  List<List<String>> get paths => [functionPath, locationPath, productPath];
  String get key =>
      jsonEncode(paths.map((p) => p.map(referenceKey).toList()).toList());
  Map<String, Object?> toJson() => {
    'functionPath': functionPath,
    'locationPath': locationPath,
    'productPath': productPath,
  };
  factory StructureContext.fromJson(Object? value) {
    if (value == null) return const StructureContext.empty();
    final map = jsonObject(
      value,
      Msg.schemaStructureContext,
      allowed: const {'functionPath', 'locationPath', 'productPath'},
    );
    List<String> path(String name) =>
        jsonList(
          map,
          name,
          max: 16,
          optional: true,
        ).map((v) => jsonString({'v': v}, 'v', max: 64)).toList();
    return StructureContext(
      functionPath: path('functionPath'),
      locationPath: path('locationPath'),
      productPath: path('productPath'),
    );
  }
  @override
  bool operator ==(Object other) =>
      other is StructureContext &&
      jsonEncode(toJson()) == jsonEncode(other.toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

class StructureArea {
  const StructureArea({
    required this.id,
    required this.start,
    required this.end,
    required this.structure,
  });
  static const limit = 128;
  final String id;
  final Vec2 start, end;
  final StructureContext structure;

  bool get valid =>
      [
        start.x,
        start.y,
        end.x,
        end.y,
      ].every((v) => v.isFinite && v.abs() <= ProjectLimits.maxCoordinate) &&
      start.x < end.x &&
      start.y < end.y &&
      validStructure(structure);
  bool contains(Vec2 p) =>
      p.x >= start.x && p.x <= end.x && p.y >= start.y && p.y <= end.y;
  bool encloses(StructureArea other) =>
      contains(other.start) &&
      contains(other.end) &&
      (start != other.start || end != other.end);

  StructureArea copyWith({String? id, StructureContext? structure}) =>
      StructureArea(
        id: id ?? this.id,
        start: start,
        end: end,
        structure: structure ?? this.structure,
      );
  Map<String, Object?> toJson() => {
    'id': id,
    'start': start.toJson(),
    'end': end.toJson(),
    'structure': structure.toJson(),
  };
  factory StructureArea.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.invalidStructureArea,
      allowed: const {'id', 'start', 'end', 'structure'},
    );
    return StructureArea(
      id: jsonString(map, 'id', max: 128),
      start: Vec2.fromJson(map['start']),
      end: Vec2.fromJson(map['end']),
      structure: StructureContext.fromJson(map['structure']),
    );
  }
}

class ComponentReference {
  ComponentReference({
    this.context = const StructureContext.empty(),
    required String localDesignation,
    Iterable<StructureAspect>? manual,
  }) : manual = Set.unmodifiable(
         manual ??
             StructureAspect.values.where(
               (a) => context.paths[a.index].isNotEmpty,
             ),
       ),
       localDesignation = localDesignation.trim().replaceFirst(
         RegExp(r'^-'),
         '',
       );
  final StructureContext context;
  final String localDesignation;
  final Set<StructureAspect> manual;
  ComponentReference copyWith({
    StructureContext? context,
    String? localDesignation,
  }) => ComponentReference(
    context: context ?? this.context,
    localDesignation: localDesignation ?? this.localDesignation,
    manual: manual,
  );
  String get full => '${context.prefix}-$localDesignation';
  String get key => jsonEncode([context.key, designationKey(localDesignation)]);
  String relativeTo(StructureContext context) =>
      this.context == context ? '-$localDesignation' : full;
  Map<String, Object?> toJson() => {
    'context': context.toJson(),
    'localDesignation': localDesignation,
    'manual': [
      for (final a in StructureAspect.values)
        if (manual.contains(a)) a.name,
    ],
  };
  factory ComponentReference.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaComponentReference,
      allowed: const {'context', 'localDesignation', 'manual'},
    );
    return ComponentReference(
      context: StructureContext.fromJson(map['context']),
      manual:
          map.containsKey('manual')
              ? jsonList(map, 'manual', max: 3).map(
                (v) =>
                    jsonEnum({'aspect': v}, 'aspect', StructureAspect.values),
              )
              : null,
      localDesignation: jsonString(map, 'localDesignation', max: 64),
    );
  }
}

class TerminalStrip {
  const TerminalStrip({required this.id, required this.reference});
  final String id;
  final ComponentReference reference;
  TerminalStrip copyWith({ComponentReference? reference}) =>
      TerminalStrip(id: id, reference: reference ?? this.reference);
  Map<String, Object?> toJson() => {'id': id, 'reference': reference.toJson()};
  factory TerminalStrip.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaTerminalStrip,
      allowed: const {'id', 'reference'},
    );
    return TerminalStrip(
      id: jsonString(map, 'id', max: 128),
      reference: ComponentReference.fromJson(map['reference']),
    );
  }
}

class TerminalAssignment {
  static const maxLevel = 9;
  static const maxInstalledReserves = 1000;

  TerminalAssignment({
    required this.stripId,
    required this.number,
    this.order,
    this.installedReserve = false,
    Map<String, String> connectionPoints = const {
      'top': '1',
      'bottom': '2',
      'left': '3',
      'right': '4',
    },
  }) : connectionPoints = Map.unmodifiable(connectionPoints);
  final String stripId, number;
  final int? order;
  final bool installedReserve;
  String key(int level) => level == 1 ? number : '$number@$level';
  final Map<String, String> connectionPoints;
  TerminalAssignment copyWith({
    String? stripId,
    String? number,
    Object? order = unchanged,
    bool? installedReserve,
    Map<String, String>? connectionPoints,
  }) => TerminalAssignment(
    stripId: stripId ?? this.stripId,
    number: number ?? this.number,
    order:
        identical(order, unchanged)
            ? (stripId == null || stripId == this.stripId ? this.order : null)
            : order as int?,
    installedReserve: installedReserve ?? this.installedReserve,
    connectionPoints: connectionPoints ?? this.connectionPoints,
  );
  Map<String, Object?> toJson() => {
    'stripId': stripId,
    'number': number,
    if (order != null) 'order': order,
    if (installedReserve) 'installedReserve': true,
    'connectionPoints': connectionPoints,
  };
  factory TerminalAssignment.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaTerminalAssignment,
      allowed: const {
        'stripId',
        'number',
        'connectionPoints',
        'order',
        'installedReserve',
      },
    );
    return TerminalAssignment(
      stripId: jsonString(map, 'stripId', max: 128),
      number: jsonString(map, 'number', max: 64),
      order: map.containsKey('order') ? jsonInteger(map, 'order') : null,
      installedReserve: jsonBool(map, 'installedReserve', fallback: false),
      connectionPoints: jsonStringMap(map['connectionPoints'], 4),
    );
  }
}

String referenceKey(String value) => value.trim().toLowerCase();

// Only the device counter is numeric. Structure paths and terminal labels are literal.
final _paddedCounter = RegExp(r'(^|-)([a-z]*)0+([0-9]+)(?=:|$)');
String designationKey(String value) {
  final key = referenceKey(value);
  final separator = key.indexOf(':');
  return key.replaceFirstMapped(
    _paddedCounter,
    (m) =>
        separator >= 0 && m.start > separator ? m[0]! : '${m[1]}${m[2]}${m[3]}',
  );
}

bool validReferenceSegment(String value) =>
    value.isNotEmpty &&
    value == value.trim() &&
    value.length <= 64 &&
    !RegExp(r'[=+\-:&\r\n\x00-\x1f]').hasMatch(value);
bool validStructure(StructureContext value) =>
    value.paths.every((p) => p.length <= 16 && p.every(validReferenceSegment));
String fullPageDesignation(Sheet sheet, {String? number}) =>
    sheet.structure.isEmpty && sheet.documentCode.isEmpty
        ? number ?? sheet.number
        : '${sheet.structure.prefix}${sheet.documentCode.isEmpty ? '' : '&${sheet.documentCode}'}/${number ?? sheet.number}';
String pageDesignationKey(Sheet sheet) => jsonEncode([
  sheet.structure.key,
  referenceKey(sheet.documentCode),
  referenceKey(sheet.number),
]);

final class DesignationProfile {
  const DesignationProfile.defaults()
    : draftEdition = '',
      overrides = const {},
      aboveMaximum = false;

  DesignationProfile({
    this.draftEdition = '',
    Map<SymbolFunction, String> overrides = const {},
    this.aboveMaximum = false,
  }) : overrides = Map.unmodifiable(overrides) {
    if (draftEdition.length > 80 ||
        draftEdition.contains('\u0000') ||
        overrides.entries.any(
          (e) => !classes.contains(e.key) || !_letters.hasMatch(e.value),
        )) {
      throw _invalid;
    }
  }

  static const version = 1;
  static final _letters = RegExp(r'^[A-Za-z]{1,16}$');
  static final classes = List<SymbolFunction>.unmodifiable(
    SymbolFunction.values.where(
      (f) =>
          f != SymbolFunction.terminal &&
          f != SymbolFunction.continuation &&
          f != SymbolFunction.potential,
    ),
  );
  static const _invalid = EcadException(
    Msg.invalidDesignationProfile,
    code: 'invalid_designation_profile',
  );

  final String draftEdition;
  final Map<SymbolFunction, String> overrides;
  final bool aboveMaximum;

  String prefix(SymbolFunction? deviceClass, String fallback) =>
      overrides[deviceClass] ?? fallback;

  Map<String, Object?> toJson() => {
    'version': version,
    'draftEdition': draftEdition,
    'overrides': {
      for (final entry in overrides.entries) entry.key.name: entry.value,
    },
    'aboveMaximum': aboveMaximum,
  };
  factory DesignationProfile.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaDesignationProfile,
      allowed: const {'version', 'draftEdition', 'overrides', 'aboveMaximum'},
    );
    if (jsonInteger(map, 'version') != version) throw _invalid;
    final overrides = jsonObject(
      map['overrides'],
      Msg.schemaDesignationProfile,
      allowed: classes.map((f) => f.name).toSet(),
    );
    return DesignationProfile(
      draftEdition: jsonString(map, 'draftEdition', max: 80),
      overrides: {
        for (final name in overrides.keys)
          SymbolFunction.values.byName(name): jsonString(
            overrides,
            name,
            max: 16,
          ),
      },
      aboveMaximum: jsonBool(map, 'aboveMaximum'),
    );
  }
}

String nextLocalDesignation(
  EcadProject project,
  StructureContext context,
  String prefix,
) =>
    LocalDesignationSequence(
      project,
    ).take(context, prefix: prefix).localDesignation;

class LocalDesignationSequence {
  LocalDesignationSequence(
    EcadProject project, {
    Set<String> excluding = const {},
    this.start = 1,
    this.step = 1,
    bool cables = false,
    bool? aboveMaximum,
  }) : _aboveMaximum =
           !cables && (aboveMaximum ?? project.designationProfile.aboveMaximum),
       _allNames =
           excluding.isEmpty
               ? null
               : _occupiedFullDesignations(
                 project,
                 excluding: const {},
                 cables: cables,
               ),
       _reservations =
           _occupiedFullDesignations(
             project,
             excluding: excluding,
             cables: cables,
           ).iterator {
    if (start < 1 || start > 1000000 || step < 1 || step > 1000000) {
      throw const EcadException(
        Msg.invalidNumberingStep,
        code: 'invalid_numbering',
      );
    }
  }

  final int start, step;
  final Iterator<String> _reservations;
  final _occupied = <String>{};
  final _incoming = <String>{};
  final bool _aboveMaximum;
  final Iterable<String>? _allNames;
  final _next = <String, BigInt>{};
  static final _numbered = RegExp(r'^(.*-[a-z]+)([0-9]+)$');
  bool _ready = false;

  Iterable<void> prepare() sync* {
    while (_reservations.moveNext()) {
      _occupied.add(_reservations.current);
      yield null;
    }
    if (_aboveMaximum && !_ready) {
      // Released names still count towards the maximum that the user saw.
      final first = BigInt.from(start), stride = BigInt.from(step);
      for (final name in _allNames ?? _occupied) {
        yield null;
        final match = _numbered.firstMatch(name);
        if (match == null) continue;
        final key = match[1]!, value = BigInt.parse(match[2]!);
        if (value >= (_next[key] ?? first)) {
          _next[key] =
              first + ((value - first) ~/ stride + BigInt.one) * stride;
        }
      }
    }
    _ready = true;
  }

  void reserveIncoming(ComponentReference reference, {String? terminalNumber}) {
    _incoming.add(
      designationKey(
        terminalNumber == null
            ? reference.full
            : '${reference.full}:$terminalNumber',
      ),
    );
  }

  ComponentReference take(
    StructureContext context, {
    required String prefix,
    String? preferred,
  }) => ComponentReference(
    context: context,
    manual: const [],
    localDesignation: _take('${context.prefix}-', prefix, preferred),
  );

  String takeTerminal(
    TerminalStrip strip, {
    String? preferred,
    Iterable<int> levels = const [],
    BigInt? after,
  }) => _take(
    '${strip.reference.full}:',
    '',
    preferred,
    levels: levels,
    after: after,
  );

  String _take(
    String scope,
    String prefix,
    String? preferred, {
    Iterable<int> levels = const [],
    BigInt? after,
  }) {
    if (!_ready) {
      for (final _ in prepare()) {}
    }
    final suffixes = [
      for (final level in levels)
        if (level > 1) '@$level',
    ];
    bool claim(String local, {bool incoming = false}) {
      final key = designationKey('$scope$local');
      bool taken(String name) =>
          _occupied.contains(name) || !incoming && _incoming.contains(name);
      if (taken(key) || suffixes.any((s) => taken('$key$s'))) return false;
      _occupied.add(key);
      for (final suffix in suffixes) {
        _occupied.add('$key$suffix');
      }
      return true;
    }

    if (preferred != null && claim(preferred, incoming: true)) return preferred;
    if (after != null) {
      var candidate = after + BigInt.one;
      while (!claim(candidate.toString())) {
        candidate += BigInt.one;
      }
      return candidate.toString();
    }
    final series = referenceKey('$scope$prefix');
    var number = _next[series] ?? BigInt.from(start);
    while (true) {
      final local = '$prefix$number';
      number += BigInt.from(step);
      if (claim(local)) {
        _next[series] = number;
        return local;
      }
    }
  }
}

Iterable<String> _occupiedFullDesignations(
  EcadProject project, {
  required Set<String> excluding,
  required bool cables,
}) sync* {
  final strips = <String, TerminalStrip>{};
  if (!cables) {
    for (final strip in project.terminalStrips) {
      strips[strip.id] = strip;
      yield designationKey(strip.reference.full);
    }
  }
  for (final component in project.components) {
    final isCable = component.cable != null;
    if (isCable != cables || excluding.contains(component.id)) continue;
    if (component.terminal case final terminal?) {
      final base = designationKey(
        '${strips[terminal.stripId]?.reference.full ?? '?'}:${terminal.number}',
      );
      yield base;
      for (final f
          in component.electrical?.functions ?? const <ComponentFunction>[]) {
        if (f.level > 1) yield '$base@${f.level}';
      }
    } else if (component.designation case final designation?) {
      final key = designationKey(designation);
      yield key;
      // A bare literal such as K1 also reserves the root reference -K1.
      if (component.reference == null && validReferenceSegment(key)) {
        yield '-$key';
      }
    }
  }
}

String nextTerminalNumber(EcadProject project, TerminalStrip strip) =>
    LocalDesignationSequence(project).takeTerminal(strip);

class SheetSection {
  const SheetSection({
    required this.id,
    required this.name,
    required this.number,
    this.parentId = '',
  });
  final String id, name, number, parentId;
  SheetSection copyWith({String? name, String? number, String? parentId}) =>
      SheetSection(
        id: id,
        name: name ?? this.name,
        number: number ?? this.number,
        parentId: parentId ?? this.parentId,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'number': number,
    'name': name,
    if (parentId.isNotEmpty) 'parentId': parentId,
  };
  factory SheetSection.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaSheetSection,
      allowed: const {'id', 'number', 'name', 'parentId'},
    );
    return SheetSection(
      id: jsonString(map, 'id', max: 128),
      number: jsonString(map, 'number', max: 16),
      name: jsonString(map, 'name'),
      parentId: jsonString(map, 'parentId', max: 128, fallback: ''),
    );
  }
}

class SectionTree {
  SectionTree(List<SheetSection> sections, this.separator) {
    if (!const {'.', '-', '_', ''}.contains(separator)) {
      throw const EcadException(
        Msg.invalidPageSeparator,
        code: 'invalid_separator',
      );
    }
    if (sections.length > ProjectLimits.maxPages) throw invalid;
    final numbers = <(String, String)>{};
    for (final section in sections) {
      if (!ProjectLimits.identifier.hasMatch(section.id) ||
          byId.containsKey(section.id) ||
          !_number.hasMatch(section.number) ||
          section.name.length > 200 ||
          section.name.contains('\u0000') ||
          !numbers.add((section.parentId, referenceKey(section.number))))
        throw invalid;
      byId[section.id] = section;
      (children[section.parentId] ??= []).add(section);
    }
    void visit(String parent, int depth) {
      for (final section in children[parent] ?? const <SheetSection>[]) {
        if (depth > 16) throw invalid;
        _numbers[section.id] =
            parent.isEmpty
                ? section.number
                : '${fullNumber(parent)}.${section.number}';
        ordered.add(section);
        visit(section.id, depth + 1);
      }
    }

    visit('', 1);
    // Cycles and missing parents both leave sections unreachable from the root.
    if (ordered.length != sections.length) throw invalid;
  }

  static const invalid = EcadException(
    Msg.invalidSheetSection,
    code: 'invalid_section',
  );
  static final _number = RegExp(r'^[1-9a-zA-Z][a-zA-Z0-9]{0,15}$');
  final String separator;
  final byId = <String, SheetSection>{};
  final children = <String, List<SheetSection>>{};
  final ordered = <SheetSection>[];
  final _numbers = <String, String>{'': ''};

  String fullNumber(String id) => _numbers[id] ?? (throw invalid);
  String prefix(String id) => id.isEmpty ? '' : '${fullNumber(id)}$separator';
  String localNumber(Sheet sheet) {
    final head = prefix(sheet.sectionId);
    return sheet.number.startsWith(head)
        ? sheet.number.substring(head.length)
        : sheet.number;
  }

  String familyNumber(Sheet page) =>
      localNumber(page).replaceFirst(RegExp(r'\.[a-zA-Z0-9]+$'), '');

  String nextSectionNumber(String parent) {
    final used = {
      for (final section in children[parent] ?? const <SheetSection>[])
        section.number,
    };
    var i = 1;
    while (used.contains('$i')) {
      i++;
    }
    return '$i';
  }
}

bool samePageScope(Sheet page, Sheet template) =>
    page.sectionId == template.sectionId && _sameDocument(page, template);

Sheet lastInSheetFamily(EcadProject project, Sheet template) {
  final tree = SectionTree(project.sections, project.pageSeparator);
  final parent = tree.familyNumber(template);
  return project.pages.lastWhere(
    (p) => samePageScope(p, template) && tree.familyNumber(p) == parent,
  );
}

String _letters(int index) {
  var value = '';
  while (index > 0) {
    index--;
    value = String.fromCharCode(97 + index % 26) + value;
    index ~/= 26;
  }
  return value;
}

String numberForTemplate(EcadProject project, Sheet page, {SectionTree? tree}) {
  if (page.sectionId.isEmpty) return page.number;
  tree ??= SectionTree(project.sections, project.pageSeparator);
  final prefix = tree.prefix(page.sectionId);
  // A locked sheet keeps its printed number even if its section changes.
  if (page.number.startsWith(prefix) && page.number.length > prefix.length) {
    return page.number;
  }
  return nextPageNumber(project, page);
}

String? _continuationBase(String number) {
  final value = number.trim().toLowerCase();
  final dot = value.lastIndexOf('.');
  if (dot < 0) return null;
  final suffix = value.substring(dot + 1);
  if (!RegExp(r'^[0-9]+$').hasMatch(suffix) ||
      (int.tryParse(suffix) ?? 0) < 2) {
    return null;
  }
  return value.substring(0, dot);
}

bool _sameDocument(Sheet a, Sheet b) =>
    a.structure.key == b.structure.key &&
    referenceKey(a.documentCode) == referenceKey(b.documentCode);

bool isReportContinuation(Sheet report, Sheet sheet) =>
    report.report != null &&
    _sameDocument(report, sheet) &&
    _continuationBase(sheet.number) == report.number.trim().toLowerCase();

String nextPageNumber(
  EcadProject project,
  Sheet template, {
  bool subpage = false,
  String? preferred,
}) {
  final tree = SectionTree(project.sections, project.pageSeparator);
  final section = tree.prefix(template.sectionId);
  final prefix = subpage ? '$section${tree.familyNumber(template)}.' : section;
  final full = {
    for (final p in project.pages) referenceKey(fullPageDesignation(p)),
  };
  final reports = <String>{}, reservedBases = <String>{};
  for (final page in project.pages) {
    if (!_sameDocument(page, template)) continue;
    if (page.report != null) reports.add(page.number.trim().toLowerCase());
    if (template.report != null) {
      if (_continuationBase(page.number) case final base?)
        reservedBases.add(base);
    }
  }
  bool available(String number) =>
      !full.contains(
        referenceKey(fullPageDesignation(template, number: number)),
      ) &&
      !reservedBases.contains(number.trim().toLowerCase()) &&
      !reports.contains(_continuationBase(number));
  if (preferred != null && preferred.isNotEmpty) {
    final number = prefix + preferred;
    if (number.length <= 32 && available(number)) return number;
  }
  final numeric = RegExp(r'^[0-9]+');
  var next = BigInt.one;
  var width = subpage || section.isNotEmpty ? 1 : 2;
  var letters = subpage && project.sections.isNotEmpty;
  for (final page in project.pages) {
    if (!samePageScope(page, template) || !page.number.startsWith(prefix))
      continue;
    final suffix = page.number.substring(prefix.length);
    final digits = numeric.stringMatch(suffix);
    if (digits == null) continue;
    final value = BigInt.parse(digits);
    if (value >= next && value < (BigInt.one << 64) - BigInt.one) {
      next = value + BigInt.one;
      width = digits.length;
    }
  }
  for (var i = 1; ; i++, next += BigInt.one) {
    final number =
        prefix + (letters ? _letters(i) : next.toString().padLeft(width, '0'));
    if (number.length > 32)
      throw const EcadException(Msg.pageNumberTooLong, code: 'limit_exceeded');
    if (available(number)) return number;
    // Once a report reserves this numeric suffix, every larger one is reserved too.
    if (!letters && reports.contains(_continuationBase(number))) {
      letters = true;
      i = 0;
    }
  }
}
