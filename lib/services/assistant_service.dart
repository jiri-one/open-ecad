// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:http/http.dart' as http;

import 'ollama_provider.dart';
import 'provider_settings.dart';
import 'schematic_clipboard.dart';
import 'schematic_placement.dart';

enum AssistantAction { none, undo, redo, validate }

enum AssistantSource { localParser, ollama }

/// A proposed transaction. The live editor remains unchanged until it applies
/// these commands with [baseRevision] as the expected revision.
class AssistantProposal {
  const AssistantProposal({
    required this.label,
    required this.message,
    required this.commands,
    required this.baseRevision,
    this.action = AssistantAction.none,
    this.source = AssistantSource.localParser,
    this.supported = true,
    this.code,
  });

  final String label;
  final String message;
  final List<EcadCommand> commands;
  final int baseRevision;
  final AssistantAction action;
  final AssistantSource source;
  final bool supported;
  final String? code;

  bool get canApply => supported && commands.isNotEmpty;

  EcadProject preview(EcadProject project) {
    if (!canApply) return project;
    final engine = ProjectEngine(project);
    engine.execute(
      commands,
      label: label,
      expectedRevision: baseRevision,
      validateCandidate:
          (candidate) => checkSchematicPlacement(project, candidate, commands),
    );
    return engine.project;
  }
}

/// Local commands and optional model output share the same bounded translator
/// and the same core command engine. Neither path directly edits editor state.
class AssistantService {
  AssistantService({http.Client? httpClient}) : _httpClient = httpClient;

  final http.Client? _httpClient;
  static const maxPromptLength = 4000;
  static const maxCommands = 100;

  AssistantProposal propose(
    String prompt, {
    required EcadProject project,
    required String sheetId,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
  }) {
    if (prompt.trim().isEmpty || prompt.length > maxPromptLength) {
      return _unsupported(project, 'Napište příkaz o délce 1 až 4 000 znaků.');
    }
    final request = prompt.trim().replaceFirst(
      RegExp(r'^(?:pros[ií]m|please)\s+', caseSensitive: false),
      '',
    );
    final normalized = _normalize(request);
    final actions = <Map<String, Object?>>[];
    // Removing accents from a designation can select a different terminal.
    final connection = RegExp(
      r'^(?:propoj|spoj|connect)\s+(\S+:\S+)\s+(?:(?:a|s|to|->)\s+)?(\S+:\S+)$',
      caseSensitive: false,
    ).firstMatch(request);
    final insertion = RegExp(
      r'^(vlo[zž]|p[rř]idej|insert)\s+(.+?)\s+(?:do vodi[cč]e|into wire)\s+(?:mezi\s+)?(\S+:\S+)\s+(?:(?:a|s|to|->)\s+)?(\S+:\S+)$',
      caseSensitive: false,
    ).firstMatch(request);
    if (insertion != null) {
      final kind = _kindFromText(_normalize('${insertion[1]} ${insertion[2]}'));
      if (kind == null) return _unsupported(project, _help);
      actions.add({
        'op': 'insert_into_wire',
        'kind': kind.name,
        'from': insertion[3],
        'to': insertion[4],
      });
    } else if (connection != null) {
      actions.add({
        'op': 'connect',
        'from': connection[1],
        'to': connection[2],
      });
    } else if (RegExp(
      r'^(?:undo|zpet|vrat (?:posledni )?zmenu)[.!]?$',
    ).hasMatch(normalized)) {
      actions.add({'op': 'undo'});
    } else if (RegExp(
      r'^(?:redo|znovu|opakuj (?:posledni )?zmenu)[.!]?$',
    ).hasMatch(normalized)) {
      actions.add({'op': 'redo'});
    } else if (RegExp(
      r'^(?:validate|check|zkontroluj|over|validuj)\b',
    ).hasMatch(normalized)) {
      actions.add({'op': 'validate'});
    } else if (RegExp(r'^(?:rename|prejmenuj|oznac)\b').hasMatch(normalized)) {
      if (_hasOtherScope(normalized.split(RegExp(r'\b(?:na|to)\b')).first)) {
        return _unsupported(
          project,
          'Lokální přejmenování pracuje s vybraným přístrojem. Použijte „Přejmenuj výběr na KM2“.',
        );
      }
      final match = RegExp(
        r'\b(?:na|to)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(prompt);
      if (match == null) {
        return _unsupported(
          project,
          'Použijte například „Přejmenuj výběr na KM2“.',
        );
      }
      final designation = match
          .group(1)!
          .trim()
          .replaceAll(RegExp(r'''^["'„“]+|["'„“]+$'''), '');
      actions.add({'op': 'rename_selected', 'designation': designation});
    } else if (RegExp(
      r'^(?:duplicate|copy|duplikuj|zkopiruj|kopiruj)\b',
    ).hasMatch(normalized)) {
      if (_hasOtherScope(normalized)) return _unsupported(project, _help);
      final match = RegExp(
        r'\b(\d+)\s*(?:x|times|krat)?\b',
      ).firstMatch(normalized);
      final count = match == null ? 1 : int.tryParse(match.group(1)!);
      if (count == null) {
        return _unsupported(project, 'Počet kopií musí být 1 až 20.');
      }
      actions.add({'op': 'duplicate_selected', 'count': count});
    } else if (RegExp(
      r'^(?:delete|remove|smaz|odstran|vymaz)\b',
    ).hasMatch(normalized)) {
      if (_hasOtherScope(normalized)) return _unsupported(project, _help);
      actions.add({'op': 'delete_selected'});
    } else if (RegExp(
      r'^(?:add|insert|create|build|draw|pridej|vloz|vytvor|navrhni|nakresli)\b',
    ).hasMatch(normalized)) {
      if (normalized.contains('do vodice') ||
          normalized.contains('into wire')) {
        return _unsupported(
          project,
          'Zadejte oba konce vodiče, například „Vlož pojistku do vodiče mezi -Q1:2 a -K1:1“.',
        );
      }
      final isMotorBranch =
          normalized.contains('motor') &&
          (RegExp(
                r'branch|circuit|\bvyvod\b|vetev|zapojeni|single.line',
              ).hasMatch(normalized) ||
              (RegExp(r'breaker|jistic').hasMatch(normalized) &&
                  RegExp(r'contactor|stykac').hasMatch(normalized)));
      if (isMotorBranch) {
        final rating = RegExp(
          r'\b(\d+(?:[.,]\d+)?)\s*kw\b',
        ).firstMatch(normalized);
        actions.add({
          'op': 'motor_branch',
          if (rating != null) 'rating': '${rating.group(1)} kW',
        });
      } else {
        final kind = _kindFromText(normalized);
        if (kind == null) return _unsupported(project, _help);
        final designation =
            _designationPattern.firstMatch(normalized)?.group(0)?.toUpperCase();
        actions.add({
          'op': 'insert_device',
          'kind': kind.name,
          if (designation != null) 'designation': designation,
        });
      }
    } else {
      return _unsupported(project, _help);
    }
    return fromActions(
      actions,
      project: project,
      sheetId: sheetId,
      selectedDeviceIds: selectedDeviceIds,
      insertionPoint: insertionPoint,
    );
  }

  Future<AssistantProposal> proposeWithOllama(
    String prompt, {
    required EcadProject project,
    required String sheetId,
    required AiProviderSettings settings,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
  }) async {
    if (prompt.trim().isEmpty || prompt.length > maxPromptLength) {
      return _unsupported(
        project,
        'Napište příkaz o délce 1 až 4 000 znaků.',
        source: AssistantSource.ollama,
      );
    }
    try {
      final sheet = project.pages.firstWhere((page) => page.id == sheetId);
      final result = await OllamaProvider(client: _httpClient).propose(
        prompt: prompt,
        settings: settings,
        sheet: sheet,
        project: project,
        selectedDeviceIds: selectedDeviceIds,
      );
      return fromActions(
        result.actions,
        project: project,
        sheetId: sheetId,
        selectedDeviceIds: selectedDeviceIds,
        insertionPoint: insertionPoint,
        source: AssistantSource.ollama,
        label: result.label,
        message: result.message,
      );
    } on Object catch (error) {
      return _unsupported(
        project,
        'Model neposkytl použitelný návrh: ${_errorText(error)}',
        source: AssistantSource.ollama,
      );
    }
  }

  /// Translates a small allowlist of JSON operations, then dry-runs the entire
  /// transaction on an isolated engine. Unknown operations and fields fail.
  AssistantProposal fromActions(
    Object? actions, {
    required EcadProject project,
    required String sheetId,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
    AssistantSource source = AssistantSource.localParser,
    String? label,
    String? message,
  }) {
    try {
      if (actions is! List || actions.isEmpty || actions.length > 20) {
        throw const FormatException('Návrh musí obsahovat 1 až 20 operací.');
      }
      final sheet = project.pages.firstWhere((page) => page.id == sheetId);
      final builder = _CommandBuilder(
        project,
        sheet,
        selectedDeviceIds,
        insertionPoint,
      );
      AssistantAction action = AssistantAction.none;
      final labels = <String>[];
      for (final raw in actions) {
        if (raw is! Map<String, dynamic>) {
          throw const FormatException('Operace musí být objekt JSON.');
        }
        final op = _string(raw, 'op', maxLength: 40);
        switch (op) {
          case 'connect':
            _fields(raw, {'op', 'from', 'to', 'via'});
            final via = raw.containsKey('via') ? raw['via'] : const [];
            if (via is! List || via.length > ProjectLimits.maxWaypoints) {
              throw const FormatException(
                'Lomové body zadejte jako seznam bodů x, y.',
              );
            }
            builder.connect(
              _string(raw, 'from', maxLength: 512),
              _string(raw, 'to', maxLength: 512),
              [for (final point in via) _point(point)],
            );
            labels.add('Propojit vývody');
          case 'insert_device':
          case 'insert_into_wire':
            final intoWire = op == 'insert_into_wire';
            _fields(raw, {
              if (intoWire) ...{'from', 'to'},
              'op',
              'kind',
              'designation',
              'x',
              'y',
              'rating',
              'description',
            });
            final kindName = _string(raw, 'kind', maxLength: 30);
            final kind = DeviceKind.values.where(
              (kind) => kind.name == kindName,
            );
            if (kind.isEmpty) {
              throw const FormatException('Neznámý typ přístroje.');
            }
            Vec2? position;
            if (raw.containsKey('x') || raw.containsKey('y')) {
              position = Vec2(_coordinate(raw['x']), _coordinate(raw['y']));
              if (!intoWire) position = position.snapped(10);
            }
            builder.insert(
              kind.first,
              target:
                  intoWire
                      ? (
                        _string(raw, 'from', maxLength: 512),
                        _string(raw, 'to', maxLength: 512),
                      )
                      : null,
              designation: _optionalString(raw, 'designation', maxLength: 32),
              rating:
                  _optionalString(
                    raw,
                    'rating',
                    maxLength: 80,
                    allowEmpty: true,
                  ) ??
                  '',
              description:
                  _optionalString(
                    raw,
                    'description',
                    maxLength: 500,
                    allowEmpty: true,
                  ) ??
                  '',
              position: position,
            );
            labels.add(intoWire ? 'Vložit do vodiče' : 'Vložit přístroj');
          case 'motor_branch':
            _fields(raw, {'op', 'rating'});
            builder.motorBranch(
              _optionalString(raw, 'rating', maxLength: 80, allowEmpty: true) ??
                  '',
            );
            labels.add('Motorový vývod');
          case 'rename_selected':
            _fields(raw, {'op', 'designation'});
            builder.rename(_string(raw, 'designation', maxLength: 32));
            labels.add('Přejmenovat přístroj');
          case 'duplicate_selected':
            _fields(raw, {'op', 'count'});
            final count = raw['count'] ?? 1;
            if (count is! int || count < 1 || count > 20) {
              throw const FormatException('Počet kopií musí být 1 až 20.');
            }
            builder.duplicate(count);
            labels.add('Duplikovat výběr');
          case 'delete_selected':
            _fields(raw, {'op'});
            builder.delete();
            labels.add('Odstranit výběr');
          case 'undo':
          case 'redo':
          case 'validate':
            _fields(raw, {'op'});
            if (actions.length != 1) {
              throw const FormatException(
                'Zpět, znovu a kontrolu zadávejte samostatně.',
              );
            }
            action = AssistantAction.values.byName(op);
          default:
            throw FormatException('Nepodporovaná operace: $op.');
        }
        if (builder.commands.length > maxCommands) {
          throw const FormatException(
            'Návrh překračuje limit $maxCommands změn.',
          );
        }
      }
      final defaultMessage = switch (action) {
        AssistantAction.undo => 'Vrátit poslední změnu projektu.',
        AssistantAction.redo => 'Znovu provést poslední vrácenou změnu.',
        AssistantAction.validate =>
          'Spustit kontrolu označení a elektrických spojení.',
        AssistantAction.none =>
          '${builder.commands.length} změn je připraveno. Prohlédněte náhled a potvrďte použití.',
      };
      final proposal = AssistantProposal(
        label:
            label ??
            (labels.isEmpty ? 'Příkaz asistenta' : labels.toSet().join(' + ')),
        message: [
          message == null || message.trim().isEmpty ? defaultMessage : message,
          ...builder.netChanges,
        ].join('\n'),
        commands: List.unmodifiable(builder.commands),
        baseRevision: project.revision,
        action: action,
        source: source,
      );
      proposal.preview(project);
      return proposal;
    } on Object catch (error) {
      return _unsupported(
        project,
        _errorText(error),
        source: source,
        code: error is EcadException ? error.code : null,
      );
    }
  }

  static AssistantProposal _unsupported(
    EcadProject project,
    String message, {
    AssistantSource source = AssistantSource.localParser,
    String? code,
  }) => AssistantProposal(
    code: code,
    label: 'Návrh není k dispozici',
    message: message,
    commands: const [],
    baseRevision: project.revision,
    supported: false,
    source: source,
  );

  static String _errorText(Object error) {
    if (error is EcadException) return error.message;
    final message = error.toString().replaceFirst(
      RegExp(r'^(?:FormatException|Bad state):\s*'),
      '',
    );
    return message.length > 500 ? '${message.substring(0, 500)}…' : message;
  }

  static const _help =
      'Lokální parser tento příkaz neumí. Zkuste „Přidej jistič QF2“, '
      '„Vytvoř motorový vývod“, „Duplikuj výběr 3×“, '
      '„Přejmenuj výběr na KM2“, „Smaž výběr“ nebo „Zkontroluj projekt“. '
      'Volnější zadání vyžaduje připojený model Ollama.';

  static bool _hasOtherScope(String text) =>
      RegExp(r'\b(?:project|projekt|sheet|list)[a-z0-9]*\b').hasMatch(text);

  static const _threePole =
      r'(?:three.?(?:pole|phase)|3.?(?:pol|phase|faz)|tripol|trifaz|\b3p\b)';

  // B16, C16 and D16 usually describe a breaker curve and rating.
  static final _designationPattern = RegExp(
    r'\b(?:qf|qs|km|pe|fu|sb|ta|tv|pa|pv|[mxkhlqsauftprv])\d+(?:[.:_-]\d+)*\b$',
  );

  static final _symbols = {
    for (final d in SymbolCatalog.definitions) _normalize(d.label): d.kind,
    for (final d in SymbolCatalog.definitions) d.kind.key: d.kind,
  };

  static DeviceKind? _kindFromText(String text) {
    final name = text
        .replaceFirst(RegExp(r'^\S+\s+(?:(?:a|an|symbol|znacku)\s+)?'), '')
        .replaceFirst(RegExp(r'[.!]$'), '')
        .replaceAll(RegExp(r'\s+'), ' ');
    final bare = name.replaceFirst(_designationPattern, '').trimRight();
    final exact =
        _symbols[name] ??
        _symbols[bare] ??
        _symbols[bare.replaceAll(RegExp(r'u\b'), 'a')];
    if (exact != null) return exact;

    if (RegExp(r'rcbo|chranic s jisticem').hasMatch(name)) {
      if (name.contains('3p+n')) return DeviceKind.rcbo3n;
      if (name.contains('4p')) return DeviceKind.rcbo4;
      if (name.contains('2p')) return DeviceKind.rcbo2;
      return DeviceKind.rcbo1n;
    }
    if (RegExp(r'proudov\w* chranic|\brcd\b').hasMatch(name)) {
      return RegExp(r'ctyrpol|trifaz|4p').hasMatch(name)
          ? DeviceKind.rcd4
          : DeviceKind.rcd2;
    }
    for (final entry
        in <DeviceKind, String>{
          DeviceKind.mps3: r'motorov\w* spoustec|motor starter',
          DeviceKind.contactChangeover:
              r'prepinac[iy] kontakt|change.?over|\bspdt\b',
          DeviceKind.pushbuttonNc:
              r'(?:tlacitk|push.?button).*(?:rozpinac|\bnc\b|normally.closed)|(?:rozpinac|\bnc\b|normally.closed).*(?:tlacitk|push.?button)',
          DeviceKind.pushbuttonNo: r'push.?button|tlacitk',
          DeviceKind.contactor: r'contactor|stykac',
          DeviceKind.termPe: r'svork\w* pe|ochrann\w* svork',
          DeviceKind.led: r'\bled\b',
          DeviceKind.diode: r'diod',
          DeviceKind.res: r'rezistor|resistor|odpor\b',
          DeviceKind.contactNc:
              r'normally.closed|\bnc\b|break.contact|rozpinac',
          DeviceKind.contactNo: r'normally.open|no.contact|kontakt',
          DeviceKind.threePoleBreaker:
              '^(?=.*$_threePole)(?=.*(?:breaker|jistic))',
          DeviceKind.threePoleDisconnector:
              '^(?=.*$_threePole)(?=.*(?:disconnector|isolator|odpojovac|odpinac))',
          DeviceKind.breaker: r'breaker|jistic',
          DeviceKind.swdisc1: r'odpinac',
          DeviceKind.disconnector: r'disconnector|isolator|odpojovac',
          DeviceKind.fuse: r'fuse|pojistk',
          DeviceKind.currentTransformer:
              r'current.transformer|transformator.proudu|proudov\w* transformator|\bct\b',
          DeviceKind.transformer: r'transformer|transformator|trafo',
          DeviceKind.ammeter: r'ammeter|ampermetr',
          DeviceKind.voltmeter: r'voltmeter|voltmetr',
          DeviceKind.terminal: r'terminal|svork',
          DeviceKind.supply: r'supply|source|napajeni|privod|zdroj',
          DeviceKind.earth: r'earth|ground|uzemneni',
          DeviceKind.coil: r'coil|civk',
          DeviceKind.lamp: r'lamp|light|kontrolk|svetl',
          DeviceKind.motor: r'motor',
        }.entries) {
      if (RegExp(entry.value).hasMatch(text)) return entry.key;
    }
    return null;
  }

  static String _normalize(String value) {
    var result = value.toLowerCase().replaceAll('×', 'x');
    const accented = 'áčďéěíňóřšťúůýž';
    const plain = 'acdeeinorstuuyz';
    for (var i = 0; i < accented.length; i++) {
      result = result.replaceAll(accented[i], plain[i]);
    }
    return result;
  }

  static void _fields(Map<String, dynamic> value, Set<String> allowed) {
    if (value.keys.any((key) => !allowed.contains(key))) {
      throw const FormatException('Operace obsahuje nepovolené položky.');
    }
  }

  static String _string(
    Map<String, dynamic> value,
    String key, {
    required int maxLength,
  }) {
    final result = value[key];
    if (result is! String ||
        result.trim().isEmpty ||
        result.length > maxLength ||
        result.contains(RegExp(r'[\x00-\x1f]'))) {
      throw FormatException('Neplatná hodnota $key.');
    }
    return result.trim();
  }

  static String? _optionalString(
    Map<String, dynamic> value,
    String key, {
    required int maxLength,
    bool allowEmpty = false,
  }) {
    if (!value.containsKey(key)) return null;
    if (allowEmpty && value[key] == '') return '';
    return _string(value, key, maxLength: maxLength);
  }

  static Vec2 _point(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('U každého lomového bodu uveďte x a y.');
    }
    _fields(value, {'x', 'y'});
    return Vec2(_coordinate(value['x']), _coordinate(value['y']));
  }

  static double _coordinate(Object? value) {
    if (value is! num || !value.isFinite || value.abs() > 10000) {
      throw const FormatException(
        'Souřadnice musí být konečné číslo v rozsahu ±10 000.',
      );
    }
    return value.toDouble();
  }
}

class _CommandBuilder {
  _CommandBuilder(
    EcadProject project,
    this.sheet,
    this.selectedIds,
    this.insertionPoint,
  ) : _project = project,
      _strips = [...project.terminalStrips],
      devices = [...sheet.devices],
      wires = [...sheet.wires],
      _components = [...project.components],
      _reservedDesignations = {
        ...project.components.map(
          (component) => _designationKey(component.designation ?? ''),
        ),
        ...project.continuationLinks.map((link) => _designationKey(link.label)),
      };

  final Sheet sheet;
  final EcadProject _project;
  final List<TerminalStrip> _strips;
  EcadProject get _snapshot => _project.copyWith(
    components: _components,
    terminalStrips: _strips,
    continuationLinks: _links.values.toList(),
    pages: [
      for (final page in _project.pages)
        if (page.id == sheet.id)
          sheet.copyWith(
            devices: devices,
            wires: wires,
            continuations: [
              ...sheet.continuations,
              ...commands.whereType<AddContinuationMarker>().map(
                (c) => c.marker,
              ),
            ],
          )
        else
          page,
    ],
  );

  TerminalStrip _stripForInsertion({String? localDesignation}) {
    final existing =
        _strips
            .where(
              (s) =>
                  s.reference.context.key == sheet.structure.key &&
                  (localDesignation == null ||
                      referenceKey(s.reference.localDesignation) ==
                          referenceKey(localDesignation)),
            )
            .firstOrNull;
    if (existing != null) return existing;
    final strip = TerminalStrip(
      id: newId('strip'),
      reference: ComponentReference(
        context: sheet.structure,
        localDesignation:
            localDesignation ??
            nextLocalDesignation(_snapshot, sheet.structure, 'X'),
      ),
    );
    _strips.add(strip);
    commands.add(AddTerminalStrip(strip));
    return strip;
  }

  String _terminalNumber(TerminalStrip strip) =>
      nextTerminalNumber(_snapshot, strip);

  final Set<String> selectedIds;
  final Vec2? insertionPoint;
  final List<Device> devices;
  final List<Wire> wires;
  final List<Component> _components;
  final Set<String> _reservedDesignations;
  late final _links = {
    for (final link in _project.continuationLinks)
      link.label.trim().toLowerCase(): link,
  };
  final List<EcadCommand> commands = [];
  final netChanges = <String>[];

  static String _designationKey(String label) =>
      label.trim().toUpperCase().replaceFirst(RegExp(r'^-+'), '');

  // Reservations only grow within a proposal.
  final Map<String, int> _nextNumbers = {};

  String _designation(String prefix) {
    final key = _designationKey(prefix);
    for (var number = _nextNumbers[key] ?? 1; number < 100000; number++) {
      final candidate = '$prefix$number';
      if (!_reservedDesignations.contains(_designationKey(candidate))) {
        _nextNumbers[key] = number + 1;
        return candidate;
      }
    }
    throw const FormatException('Nelze vygenerovat jedinečné označení.');
  }

  void _place({
    List<Device> symbols = const [],
    List<ContinuationMarker> markers = const [],
    List<Wire> connections = const [],
    Vec2? position,
  }) {
    final source = Sheet(
      id: sheet.id,
      number: sheet.number,
      name: sheet.name,
      devices: symbols,
      continuations: markers,
      wires: connections,
    );
    late final current = _snapshot;
    final delta =
        position ??
        SchematicOccupancy(
          current.sheetById(sheet.id)!,
          ProjectResolver(current),
        ).freePosition(source, cursor: insertionPoint);
    if (delta == null) throw const FormatException(noSpaceMessage);
    final added = insertSchematicObjects(source, delta);
    commands.addAll(added);
    devices.addAll(added.whereType<AddDevice>().map((c) => c.device));
    wires.addAll(added.whereType<AddWire>().map((c) => c.wire));
  }

  ContinuationMarker _marker(
    SymbolDefinition definition,
    Vec2 position, {
    String? designation,
    bool reuseLink = false,
  }) {
    var label = designation ?? definition.defaultLabel;
    if (!reuseLink &&
        designation == null &&
        _reservedDesignations.contains(_designationKey(label))) {
      label = _designation('$label.');
    }
    final key = label.trim().toLowerCase();
    var link = reuseLink ? _links[key] : null;
    if (link == null) {
      link = ContinuationLink(id: newId('link'), label: label);
      _links[key] = link;
      commands.add(AddContinuationLink(link));
      _reservedDesignations.add(_designationKey(label));
    }
    return ContinuationMarker(
      id: newId('marker'),
      linkId: link.id,
      position: position,
      glyph: definition.glyph,
      direction:
          definition.ports.single.direction!.y > 0
              ? PortSide.bottom
              : PortSide.top,
    );
  }

  void insert(
    DeviceKind kind, {
    String? designation,
    String rating = '',
    String description = '',
    Vec2? position,
    (String, String)? target,
  }) {
    final definition = definitionFor(kind);
    if (definition.isLogical) {
      if (target != null) {
        throw const EcadException(
          'Do vodiče lze vložit jen přístroj se dvěma protilehlými vývody.',
          code: 'invalid_wire_insertion',
        );
      }
      _place(
        markers: [_marker(definition, Vec2.zero, designation: designation)],
        position: position,
      );
      return;
    }
    final device = _device(
      kind,
      Vec2.zero,
      designation: designation,
      rating: rating,
      description: description,
    );
    if (target == null) {
      _place(symbols: [device], position: position);
      return;
    }
    final resolver = ProjectResolver(_snapshot);
    final current = resolver.sheets[sheet.id]!;
    final from = _endpoint(resolver, target.$1),
        to = _endpoint(resolver, target.$2);
    final placement = SchematicOccupancy(
      current,
      resolver,
    ).insertIntoWire(device, from, to, position: position);
    commands.add(placement.command);
    devices.add(placement.command.device);
    wires
      ..clear()
      ..addAll(placement.sheet.wires);
    final point = placement.command.device.position;
    netChanges.add(
      'Do vodiče ${target.$1} – ${target.$2} se vloží ${resolver.fullDesignation(resolver.components[device.componentId]!)} v bodě (${point.x}, ${point.y}).',
    );
  }

  Device _device(
    DeviceKind kind,
    Vec2 position, {
    String? designation,
    String rating = '',
    String description = '',
  }) {
    final definition = definitionFor(kind);
    TerminalStrip? strip;
    String? terminalNumber;
    if (definition.isTerminal) {
      if (designation != null) {
        final match = RegExp(r'^-?([^:]+):([^:]+)$').firstMatch(designation);
        if (match == null ||
            !validReferenceSegment(match.group(1)!) ||
            !validReferenceSegment(match.group(2)!)) {
          throw const FormatException(
            'Označení svorky zadejte jako X9:7 v aktuální struktuře.',
          );
        }
        strip = _stripForInsertion(localDesignation: match.group(1)!);
        terminalNumber = match.group(2)!;
      } else {
        strip = _stripForInsertion();
      }
    }
    final seed =
        strip == null
            ? createBuiltinComponent(
              componentId: newId('component'),
              deviceId: newId('device'),
              kind: kind,
              designation:
                  designation ??
                  nextLocalDesignation(
                    _snapshot,
                    sheet.structure,
                    SymbolCatalog.definitionFor(kind).prefix,
                  ),
              position: position,
              description: [
                description,
                rating,
              ].where((s) => s.isNotEmpty).join(' · '),
            )
            : createTerminalComponent(
              kind: kind,
              componentId: newId('component'),
              deviceId: newId('device'),
              stripId: strip.id,
              number: terminalNumber ?? _terminalNumber(strip),
              position: position,
              description: description,
            );
    final component =
        strip != null
            ? seed.component
            : seed.component.copyWith(
              designation: null,
              reference: ComponentReference(
                context: sheet.structure,
                localDesignation: seed.component.designation!,
              ),
            );
    _components.add(component);
    commands.add(AddComponent(component));
    _reservedDesignations.add(_designationKey(component.designation ?? ''));
    return seed.device;
  }

  void connect(String from, String to, List<Vec2> via) {
    final current = _snapshot;
    final resolver = ProjectResolver(current);
    final a = _endpoint(resolver, from);
    final b = _endpoint(resolver, to);
    final index = ConnectivityIndex.build(current);
    final first = index.portNodes[a]!, second = index.portNodes[b]!;
    String describe(ElectricalNode node) {
      final names = <String>{};
      for (final member in index.net(node)) {
        if (member.linkId case final id?) {
          names.add(current.continuationLinkById(id)!.label);
        } else if (member.componentId case final id?) {
          final component = resolver.components[id]!;
          final terminal =
              component.electrical!.terminalById(member.terminalId!)!;
          names.add(
            '${resolver.fullDesignation(component)}:${terminal.designation}',
          );
        } else {
          names.add('roh ${member.cornerId}');
        }
        if (names.length == 6) break;
      }
      return names.length > 5
          ? '${names.take(5).join(', ')}, …'
          : names.join(', ');
    }

    netChanges.add(
      index.connected(first, second)
          ? 'Oba vývody už patří do sítě ${describe(first)}.'
          : 'Spojí se sítě [${describe(first)}] a [${describe(second)}].',
    );
    final command = Connect(sheet.id, from: a, to: b, via: via);
    commands.add(command);
    wires.add(command.wire);
  }

  WireEndpoint _endpoint(ProjectResolver resolver, String text) {
    final key = _designationKey(text);
    final matches = <WireEndpoint>{};
    for (final device in devices) {
      if (device.mode != OccurrenceMode.wiring) continue;
      final component = resolver.components[device.componentId]!;
      final names = {
        resolver.fullDesignation(component),
        resolver.relativeDesignation(component, sheet.structure),
      };
      for (final port in resolver.ports(device)) {
        if (names.any(
          (name) => [
            port.label,
            port.ref.portId,
          ].any((pin) => _designationKey('$name:$pin') == key),
        )) {
          matches.add(port.ref);
        }
      }
    }
    for (final marker in resolver.sheets[sheet.id]!.continuations) {
      final link = resolver.project.continuationLinkById(marker.linkId)!;
      if (_designationKey(link.label) == key) {
        matches.add(ContinuationRef(markerId: marker.id));
      }
    }
    if (matches.isEmpty) {
      throw EcadException(
        'Vývod „$text“ na listu neexistuje.',
        code: 'invalid_port',
      );
    }
    if (matches.length != 1) {
      throw EcadException(
        'Vývod „$text“ není jednoznačný. Upřesněte označení a vývod.',
        code: 'ambiguous_port',
      );
    }
    return matches.single;
  }

  void motorBranch(String rating) {
    final breaker = _device(DeviceKind.threePoleBreaker, const Vec2(0, 120));
    final contactor = _device(DeviceKind.main3, const Vec2(0, 250));
    final motor = _device(
      DeviceKind.motor,
      const Vec2(10, 390),
      rating: rating,
    );
    final markers = <ContinuationMarker>[];
    final connections = <Wire>[];
    void connect(
      WireEndpoint from,
      WireEndpoint to, {
      List<Vec2> waypoints = const [],
    }) {
      connections.add(
        Wire(id: newId('wire'), from: from, to: to, waypoints: waypoints),
      );
    }

    TerminalRef pin(Device device, String port) =>
        TerminalRef(deviceId: device.id, portId: port);

    // At equal heights the phase labels would cross adjacent wires.
    for (final (kind, y, input, output, phase) in const [
      (DeviceKind.potL1, -30, '1', '2', 'u1'),
      (DeviceKind.potL2, 10, '3', '4', 'v1'),
      (DeviceKind.potL3, 50, '5', '6', 'w1'),
    ]) {
      final supply = _marker(
        definitionFor(kind),
        Vec2(worldPortPosition(breaker, input).x, y.toDouble()),
        reuseLink: true,
      );
      markers.add(supply);
      connect(ContinuationRef(markerId: supply.id), pin(breaker, input));
      connect(pin(breaker, output), pin(contactor, input));
      connect(pin(contactor, output), pin(motor, phase));
    }
    final earth = _marker(
      definitionFor(DeviceKind.earth),
      const Vec2(60, 340),
      reuseLink: true,
    );
    final motorPe = worldPortPosition(motor, 'pe');
    connect(
      pin(motor, 'pe'),
      ContinuationRef(markerId: earth.id),
      waypoints: [Vec2(motorPe.x, 320), Vec2(earth.position.x, 320)],
    );
    _place(
      symbols: [breaker, contactor, motor],
      markers: [...markers, earth],
      connections: connections,
    );
  }

  List<Device> get _selection {
    final selection =
        devices.where((device) => selectedIds.contains(device.id)).toList();
    if (selection.isEmpty) {
      throw const FormatException('Nejprve vyberte přístroj na výkresu.');
    }
    if (selection.length != selectedIds.length) {
      throw const FormatException(
        'Výběr již není aktuální. Vyberte přístroje znovu.',
      );
    }
    return selection;
  }

  void rename(String designation) {
    final selected = _selection;
    if (selected.length != 1) {
      throw const FormatException(
        'Pro přejmenování vyberte právě jeden přístroj.',
      );
    }
    final old = _components.firstWhere(
      (c) => c.id == selected.single.componentId,
    );
    final updated = old.copyWith(
      designation:
          old.reference == null && old.terminal == null
              ? designation
              : old.legacyDesignation,
      reference:
          old.reference == null
              ? null
              : ComponentReference(
                context: old.reference!.context,
                localDesignation: designation,
              ),
      terminal: old.terminal?.copyWith(number: designation),
    );
    commands.add(UpdateComponent(updated));
    _components[_components.indexOf(old)] = updated;
    _reservedDesignations.add(_designationKey(designation));
  }

  void delete() {
    final ids = _selection.map((device) => device.id).toSet();
    commands.add(DeleteDevices(sheet.id, ids));
    devices.removeWhere((device) => ids.contains(device.id));
    wires.removeWhere(
      (wire) =>
          ids.contains(wire.from.ownerId) || ids.contains(wire.to.ownerId),
    );
  }

  void duplicate(int count) {
    final ids = _selection.map((d) => d.id).toSet();
    for (var i = 0; i < count; i++) {
      final current = _snapshot;
      final copy = duplicateSchematicSelection(
        current,
        current.sheetById(sheet.id)!,
        ids,
      );
      if (commands.length + copy.length > AssistantService.maxCommands) {
        throw const FormatException(
          'Kopie překračují limit ${AssistantService.maxCommands} změn. Snižte počet kopií nebo výběr.',
        );
      }
      commands.addAll(copy);
      for (final command in copy) {
        switch (command) {
          case AddDevice():
            devices.add(command.device);
          case AddComponent():
            _components.add(command.component);
            _reservedDesignations.add(
              _designationKey(command.component.designation ?? ''),
            );
          case AddTerminalStrip():
            _strips.add(command.strip);
          case AddWire():
            wires.add(command.wire);
          default:
            break;
        }
      }
    }
  }
}
