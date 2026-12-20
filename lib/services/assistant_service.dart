// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'package:ecad_core/ecad_core.dart';
import 'package:http/http.dart' as http;

import 'ollama_provider.dart';
import 'provider_settings.dart';
import 'schematic_annotations.dart';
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
  });

  final String label;
  final String message;
  final List<EcadCommand> commands;
  final int baseRevision;
  final AssistantAction action;
  final AssistantSource source;
  final bool supported;

  bool get canApply => supported && commands.isNotEmpty;

  EcadProject preview(EcadProject project) {
    if (!canApply) return project;
    final engine = ProjectEngine(project);
    engine.execute(
      commands,
      label: label,
      expectedRevision: baseRevision,
      validateCandidate:
          (candidate) => checkSchematicPlacement(project, candidate),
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
    final normalized = _normalize(
      prompt.trim(),
    ).replaceFirst(RegExp(r'^(?:prosim|please)\s+'), '');
    final actions = <Map<String, Object?>>[];
    if (RegExp(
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
          case 'insert_device':
            _fields(raw, {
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
              position = Vec2(
                _coordinate(raw['x']),
                _coordinate(raw['y']),
              ).snapped(10);
            }
            builder.insert(
              kind.first,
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
            labels.add('Vložit přístroj');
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
          throw const FormatException('Návrh překračuje limit 100 změn.');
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
        message:
            message == null || message.trim().isEmpty
                ? defaultMessage
                : message,
        commands: List.unmodifiable(builder.commands),
        baseRevision: project.revision,
        action: action,
        source: source,
      );
      proposal.preview(project);
      return proposal;
    } on Object catch (error) {
      return _unsupported(project, _errorText(error), source: source);
    }
  }

  /// Manual duplication with the assistant's cloning rules: new IDs and
  /// designations, copied internal wires and one offset shared by graphics.
  /// Only the engine's transaction size bounds it, not [maxCommands].
  List<EcadCommand> duplicateCommands({
    required EcadProject project,
    required String sheetId,
    required Set<String> deviceIds,
    required Set<String> graphicIds,
  }) {
    final sheet = project.pages.firstWhere((page) => page.id == sheetId);
    final graphics =
        sheet.graphics
            .where((graphic) => graphicIds.contains(graphic.id))
            .toList();
    final builder = _CommandBuilder(project, sheet, deviceIds, null);
    final offset =
        deviceIds.isEmpty
            ? const Vec2(20, 20)
            : builder.duplicate(
              1,
              limit: ProjectLimits.maxCommands,
              reserved: graphics.isEmpty ? 0 : 1,
            );
    return [
      ...builder.commands,
      if (graphics.isNotEmpty)
        AddGraphics(sheetId, [
          for (final graphic in graphics)
            graphic.copyWith(
              id: newId('graphic'),
              position: graphic.position + offset,
            ),
        ]),
    ];
  }

  static AssistantProposal _unsupported(
    EcadProject project,
    String message, {
    AssistantSource source = AssistantSource.localParser,
  }) => AssistantProposal(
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
  EcadProject get _snapshot =>
      _project.copyWith(components: _components, terminalStrips: _strips);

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
      id: _id('strip'),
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
  static int _idCounter = 0;

  String _id(String kind) =>
      '${kind}_${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';

  static String _designationKey(String label) =>
      label.trim().toUpperCase().replaceFirst(RegExp(r'^-+'), '');

  // Reservations only grow, so a prefix can resume after its last result
  // instead of rescanning every taken number for each copy.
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

  late final _paper = _placementArea();

  Rect _placementArea() {
    final area = frameContentUnits(
      sheet,
      layoutFrameGeometry(
        sheet.paperSizeMm,
        resolveSheetFrame(_project, sheet),
      ),
    );
    return Rect.fromLTRB(
      area.x,
      area.y,
      area.x + area.width,
      area.y + area.height,
    );
  }

  Vec2 _freePosition(Rect footprint) {
    final occupied = _occupiedFootprints();
    bool fits(Vec2 position) {
      final candidate = footprint.translate(position.x, position.y);
      return _paper.expandToInclude(candidate) == _paper &&
          !occupied.any((existing) => existing.overlaps(candidate));
    }

    final cursor = insertionPoint?.snapped(10);
    if (cursor != null && fits(cursor)) {
      return cursor;
    }
    final firstX = ((_paper.left - footprint.left) / 10).ceil() * 10.0;
    final firstY = ((_paper.top - footprint.top) / 10).ceil() * 10.0;
    for (var y = firstY; y + footprint.bottom <= _paper.bottom; y += 10) {
      for (var x = firstX; x + footprint.right <= _paper.right; x += 10) {
        final position = Vec2(x, y);
        if (fits(position)) return position;
      }
    }
    throw const FormatException(
      'Na listu není dost volného místa. Přidejte nový list nebo přesuňte stávající přístroje.',
    );
  }

  // Keep the entire connected branch free, including wire bends.
  List<Rect> _occupiedFootprints() {
    final resolver = ProjectResolver(_snapshot);
    final areas = {
      for (final device in devices)
        device.id: _deviceFootprint(device, resolver),
      for (final marker in [
        ...sheet.continuations,
        ...commands.whereType<AddContinuationMarker>().map((c) => c.marker),
      ])
        marker.id: _markerArea.translate(marker.position.x, marker.position.y),
    };
    final links = <String, List<Wire>>{};
    for (final wire in wires) {
      (links[wire.from.ownerId] ??= []).add(wire);
      (links[wire.to.ownerId] ??= []).add(wire);
    }
    final visited = <String>{};
    final result = <Rect>[];
    for (final entry in areas.entries) {
      if (!visited.add(entry.key)) continue;
      var bounds = entry.value;
      final queue = [entry.key];
      for (var index = 0; index < queue.length; index++) {
        final id = queue[index];
        if (index > 0) bounds = bounds.expandToInclude(areas[id]!);
        for (final wire in links[id] ?? const <Wire>[]) {
          for (final point in wire.waypoints) {
            bounds = bounds.expandToInclude(
              Rect.fromCircle(center: Offset(point.x, point.y), radius: 8),
            );
          }
          final other =
              wire.from.ownerId == id ? wire.to.ownerId : wire.from.ownerId;
          if (areas.containsKey(other) && visited.add(other)) queue.add(other);
        }
      }
      result.add(bounds);
    }
    return result;
  }

  final _captions = SchematicCaptions();

  Rect _deviceFootprint(Device device, ProjectResolver resolver) {
    if (device.symbol is TerminalSymbolSpec) {
      // Leave space for the strip designation and the terminal number.
      return const Rect.fromLTRB(
        -16,
        -25,
        64,
        22,
      ).translate(device.position.x, device.position.y);
    }
    return placementAreas(
      device,
      resolver,
      _captions,
    ).reduce((a, b) => a.expandToInclude(b)).inflate(6);
  }

  static const _markerArea = Rect.fromLTRB(-25, -25, 125, 25);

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
      link = ContinuationLink(id: _id('link'), label: label);
      _links[key] = link;
      commands.add(AddContinuationLink(link));
      _reservedDesignations.add(_designationKey(label));
    }
    final marker = ContinuationMarker(
      id: _id('marker'),
      linkId: link.id,
      position: position,
      glyph: definition.glyph,
      direction:
          definition.ports.single.direction!.y > 0
              ? PortSide.bottom
              : PortSide.top,
    );
    commands.add(AddContinuationMarker(sheet.id, marker));
    return marker;
  }

  Device? insert(
    DeviceKind kind, {
    String? designation,
    String rating = '',
    String description = '',
    Vec2? position,
  }) {
    final definition = definitionFor(kind);
    if (definition.isLogical) {
      _marker(
        definition,
        position ?? _freePosition(_markerArea),
        designation: designation,
      );
      return null;
    }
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
              componentId: _id('component'),
              deviceId: _id('device'),
              kind: kind,
              designation:
                  designation ??
                  nextLocalDesignation(
                    _snapshot,
                    sheet.structure,
                    SymbolCatalog.definitionFor(kind).prefix,
                  ),
              position: position ?? const Vec2(0, 0),
              description: [
                description,
                rating,
              ].where((s) => s.isNotEmpty).join(' · '),
            )
            : createTerminalComponent(
              kind: kind,
              componentId: _id('component'),
              deviceId: _id('device'),
              stripId: strip.id,
              number: terminalNumber ?? _terminalNumber(strip),
              position: position ?? Vec2.zero,
              description: description,
            );
    var device = seed.device;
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
    if (position == null) {
      device = device.copyWith(
        position: _freePosition(
          _deviceFootprint(device, ProjectResolver(_snapshot)),
        ),
      );
    }
    commands.add(AddDevice(sheet.id, device));
    devices.add(device);

    _reservedDesignations.add(_designationKey((component.designation ?? '')));
    return device;
  }

  void motorBranch(String rating) {
    const footprint = Rect.fromLTRB(-50, -65, 185, 460);
    final origin = _freePosition(footprint);
    final breaker =
        insert(
          DeviceKind.threePoleBreaker,
          position: Vec2(origin.x, origin.y + 120),
        )!;
    final contactor =
        insert(DeviceKind.main3, position: Vec2(origin.x, origin.y + 250))!;
    final motor =
        insert(
          DeviceKind.motor,
          position: Vec2(origin.x + 10, origin.y + 390),
          rating: rating,
        )!;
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
        Vec2(worldPortPosition(breaker, input).x, origin.y + y),
        reuseLink: true,
      );
      _connect(ContinuationRef(markerId: supply.id), pin(breaker, input));
      _connect(pin(breaker, output), pin(contactor, input));
      _connect(pin(contactor, output), pin(motor, phase));
    }
    final earth = _marker(
      definitionFor(DeviceKind.earth),
      Vec2(origin.x + 60, origin.y + 340),
      reuseLink: true,
    );
    final motorPe = worldPortPosition(motor, 'pe');
    _connect(
      pin(motor, 'pe'),
      ContinuationRef(markerId: earth.id),
      waypoints: [
        Vec2(motorPe.x, origin.y + 320),
        Vec2(earth.position.x, origin.y + 320),
      ],
    );
  }

  void _connect(
    WireEndpoint from,
    WireEndpoint to, {
    List<Vec2> waypoints = const [],
  }) {
    final wire = Wire(
      id: _id('wire'),
      from: from,
      to: to,
      waypoints: waypoints,
    );
    commands.add(AddWire(sheet.id, wire));
    wires.add(wire);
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

  /// Returns the offset of the first copy. [reserved] commands are added by
  /// the caller within the same [limit].
  Vec2 duplicate(
    int count, {
    int limit = AssistantService.maxCommands,
    int reserved = 0,
  }) {
    final selected = _selection;
    final internalWires =
        wires
            .where(
              (wire) =>
                  selectedIds.contains(wire.from.ownerId) &&
                  selectedIds.contains(wire.to.ownerId),
            )
            .toList();
    if ((selected.length * 2 + internalWires.length) * count +
            commands.length +
            reserved >
        limit) {
      throw FormatException(
        'Kopie překračují limit $limit změn. Snižte počet kopií nebo výběr.',
      );
    }
    final minX = selected.map((device) => device.position.x).reduce(math.min);
    final maxX = selected.map((device) => device.position.x).reduce(math.max);
    final spacing = maxX - minX + 160;
    var dx = 0.0;
    late final double firstOffset;
    for (var copy = 1; copy <= count; copy++) {
      final componentIds = {
        for (final id in selected.map((d) => d.componentId).toSet())
          id: _id('component'),
      };
      final ids = <String, String>{};
      final copies = <Device>[];
      final clones =
          <
            String,
            ({
              Component component,
              Map<String, String> terminals,
              Map<String, String> functions,
            })
          >{};
      for (final device in selected) {
        final id = _id('device');
        ids[device.id] = id;
        final component = _components.firstWhere(
          (c) => c.id == device.componentId,
        );
        final cloned = clones.putIfAbsent(component.id, () {
          final prefix =
              device.kind == null
                  ? 'A'
                  : SymbolCatalog.definitionFor(device.kind!).prefix;
          TerminalStrip? strip;
          if (component.terminal case final terminal?) {
            strip = _strips.where((s) => s.id == terminal.stripId).firstOrNull;
            if (strip?.reference.context != sheet.structure) {
              strip = _stripForInsertion();
            }
          }
          final terminals = {
            for (final t
                in component.electrical?.terminals ?? <ComponentTerminal>[])
              t.id: _id('terminal'),
          };
          final functions = {
            for (final f
                in component.electrical?.functions ?? <ComponentFunction>[])
              f.id: _id('function'),
          };
          final clone = component.copyWith(
            id: componentIds[component.id]!,
            designation: null,
            procurement: component.procurement.copyWith(
              includedInComponentId:
                  componentIds[component.procurement.includedInComponentId] ??
                  component.procurement.includedInComponentId,
            ),
            reference:
                strip == null
                    ? ComponentReference(
                      context: sheet.structure,
                      localDesignation: nextLocalDesignation(
                        _snapshot,
                        sheet.structure,
                        prefix,
                      ),
                    )
                    : null,
            terminal:
                strip == null
                    ? null
                    : component.terminal!.copyWith(
                      stripId: strip.id,
                      number: _terminalNumber(strip),
                    ),
            electrical:
                component.electrical == null
                    ? null
                    : ElectricalModel(
                      terminals: [
                        for (final t in component.electrical!.terminals)
                          t.copyWith(id: terminals[t.id]),
                      ],
                      functions: [
                        for (final f in component.electrical!.functions)
                          f.copyWith(
                            id: functions[f.id],
                            terminalIds:
                                f.terminalIds
                                    .map((t) => terminals[t]!)
                                    .toList(),
                          ),
                      ],
                    ),
          );
          commands.add(AddComponent(clone));
          _components.add(clone);
          _reservedDesignations.add(
            _designationKey(ProjectResolver(_snapshot).fullDesignation(clone)),
          );
          return (component: clone, terminals: terminals, functions: functions);
        });
        final symbol = switch (device.symbol) {
          TerminalSymbolSpec s => s.copyWith(
            terminalId: cloned.terminals[s.terminalId]!,
          ),
          BuiltinSymbolSpec s => BuiltinSymbolSpec(
            kind: s.kind,
            bindings: s.bindings.map(
              (k, v) => MapEntry(k, cloned.terminals[v]!),
            ),
          ),
          PortBlockSpec s => s.copyWith(
            ports: [
              for (final p in s.ports)
                p.copyWith(terminalId: cloned.terminals[p.terminalId]),
            ],
          ),
        };
        copies.add(
          device.copyWith(
            id: id,
            componentId: cloned.component.id,
            functionId: cloned.functions[device.functionId],
            symbol: symbol,
          ),
        );
      }
      final occupied = SchematicOccupancy(
        sheet.copyWith(devices: devices),
        ProjectResolver(_snapshot),
      );
      dx = occupied.freeOffsetToRight(copies, dx + spacing);
      if (copy == 1) firstOffset = dx;
      for (final device in copies) {
        final clone = device.copyWith(position: device.position + Vec2(dx, 0));
        commands.add(AddDevice(sheet.id, clone));
        devices.add(clone);
      }
      for (final wire in internalWires) {
        final clone = Wire(
          id: _id('wire'),
          from: TerminalRef(
            deviceId: ids[wire.from.ownerId]!,
            portId: (wire.from as TerminalRef).portId,
          ),
          to: TerminalRef(
            deviceId: ids[wire.to.ownerId]!,
            portId: (wire.to as TerminalRef).portId,
          ),
          waypoints:
              wire.waypoints
                  .map((point) => Vec2(point.x + dx, point.y))
                  .toList(),
        );
        commands.add(AddWire(sheet.id, clone));
        wires.add(clone);
      }
    }
    return Vec2(firstOffset, 0);
  }
}
