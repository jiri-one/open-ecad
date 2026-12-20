// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:http/http.dart' as http;

import 'ollama_provider.dart';
import 'provider_settings.dart';
import 'schematic_clipboard.dart';
import 'schematic_placement.dart';

enum AssistantAction { none, undo, redo, validate }

enum AssistantSource { localParser, ollama }

class AssistantProposal {
  AssistantProposal({
    String? label,
    String? message,
    LocalizedText? renderMessage,
    List<LocalizedText> labels = const [],
    List<LocalizedText> netChanges = const [],
    required this.commands,
    required this.baseRevision,
    this.action = AssistantAction.none,
    this.source = AssistantSource.localParser,
    this.supported = true,
    this.code,
  }) : renderLabel = _labelFor(label, List.unmodifiable(labels), supported),
       reply = AssistantReply._(
         message == null ? renderMessage : () => message,
         action,
         commands.length,
         List.unmodifiable(netChanges),
       );

  // History can outlive the proposal and its commands.
  static LocalizedText _labelFor(
    String? label,
    List<LocalizedText> labels,
    bool supported,
  ) {
    if (label != null) return () => label;
    if (!supported) return () => l10n.noProposalAvailable;
    return () =>
        labels.isEmpty
            ? l10n.assistantCommand
            : labels.map((render) => render()).toSet().join(' + ');
  }

  final LocalizedText renderLabel;
  final AssistantReply reply;
  String get label => renderLabel();
  String get message => reply.text;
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

// Conversation history must not keep the commands or their project alive.
class AssistantReply {
  const AssistantReply._(
    this._message,
    this._action,
    this._count,
    this._netChanges,
  );

  final LocalizedText? _message;
  final AssistantAction _action;
  final int _count;
  final List<LocalizedText> _netChanges;

  String get text {
    final message = _message?.call();
    final summary =
        message != null && message.trim().isNotEmpty
            ? message
            : switch (_action) {
              AssistantAction.undo => l10n.undoTheLastProjectChange,
              AssistantAction.redo => l10n.redoTheLastUndoneChange,
              AssistantAction.validate =>
                l10n.checkDesignationsAndElectricalConnections,
              AssistantAction.none => l10n
                  .changesReadyReviewThePreviewAndConfirm(_count),
            };
    return [summary, for (final render in _netChanges) render()].join('\n');
  }
}

/// Local commands and optional model output share the same bounded translator
/// and the same core command engine. Neither path directly edits editor state.
class AssistantService {
  AssistantService({http.Client? httpClient}) : _httpClient = httpClient;

  final http.Client? _httpClient;
  static const maxPromptLength = 4000;
  static const maxCommands = AssistantActions.maxCommands;
  static const _summaryBytes = 4 * 1024;
  static const _pageBytes = 16 * 1024;

  AssistantProposal propose(
    String prompt, {
    required EcadProject project,
    required String sheetId,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
  }) {
    final request = prompt.trim().replaceFirst(
      RegExp(r'^(?:pros[ií]m|please)\s+', caseSensitive: false),
      '',
    );
    final firstWord = RegExp(r'^\S+').stringMatch(request) ?? '';
    final verb = _normalize(firstWord);
    final rawRead = verb == 'read' || verb == 'cti';
    if (rawRead) {
      if (prompt.length > ProjectReadTools.maxRequestBytes ||
          utf8.encode(prompt).length > ProjectReadTools.maxRequestBytes) {
        return _localError(
          project,
          Msg.requestSizeLimit.render,
          code: 'limit_exceeded',
        );
      }
    } else if (request.isEmpty || prompt.length > maxPromptLength) {
      return _localError(project, () => l10n.enterACommandOf1To4);
    }
    if (rawRead ||
        const {
          'findings',
          'zavady',
          'connections',
          'spoje',
          'references',
          'odkazy',
        }.contains(verb)) {
      try {
        return AssistantProposal(
          commands: const [],
          baseRevision: project.revision,
          renderMessage: _read(
            verb,
            request.substring(firstWord.length).trimLeft(),
            project,
            selectedDeviceIds,
          ),
        );
      } on LocalizedFormatException catch (error) {
        return _localError(
          project,
          () => error.message,
          code: 'invalid_schema',
        );
      } on FormatException {
        return _localError(
          project,
          Msg.invalidJson.render,
          code: 'invalid_json',
        );
      } on EcadException catch (error) {
        final text = error.text;
        return _localError(project, () {
          final message = text.render();
          return utf8.encode(message).length <= _pageBytes
              ? message
              : Msg.resultSizeLimit.render();
        }, code: error.code);
      }
    }
    final normalized = _normalize(request);
    final actions = <Map<String, Object?>>[];
    // Removing accents from a designation can select a different terminal.
    final connection = RegExp(
      r'^(?:propoj|spoj|connect)\s+(\S+:\S+)\s+(?:(?:a|s|to|and|->)\s+)?(\S+:\S+)$',
      caseSensitive: false,
    ).firstMatch(request);
    final insertion = RegExp(
      r'^(vlo[zž]|p[rř]idej|insert|add)\s+(.+?)\s+(?:do vodi[cč]e|into (?:the )?wire)\s+(?:(?:mezi|between)\s+)?(\S+:\S+)\s+(?:(?:a|s|to|and|->)\s+)?(\S+:\S+)$',
      caseSensitive: false,
    ).firstMatch(request);
    if (insertion != null) {
      final kind = _kindFromText(_normalize('${insertion[1]} ${insertion[2]}'));
      if (kind == null) return _localError(project, _help);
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
        return _localError(
          project,
          () => l10n.localRenamingWorksOnTheSelectedDevice,
        );
      }
      final match = RegExp(
        r'\b(?:na|to)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(prompt);
      if (match == null) {
        return _localError(project, () => l10n.tryRenameSelectionToKm2);
      }
      final designation = match
          .group(1)!
          .trim()
          .replaceAll(RegExp(r'''^["'„“]+|["'„“]+$'''), '');
      actions.add({'op': 'rename_selected', 'designation': designation});
    } else if (RegExp(
      r'^(?:duplicate|copy|duplikuj|zkopiruj|kopiruj)\b',
    ).hasMatch(normalized)) {
      if (_hasOtherScope(normalized)) return _localError(project, _help);
      final match = RegExp(
        r'\b(\d+)\s*(?:x|times|krat)?\b',
      ).firstMatch(normalized);
      final count = match == null ? 1 : int.tryParse(match.group(1)!);
      if (count == null) {
        return _localError(project, () => l10n.choose1To20Copies);
      }
      actions.add({'op': 'duplicate_selected', 'count': count});
    } else if (RegExp(
      r'^(?:delete|remove|smaz|odstran|vymaz)\b',
    ).hasMatch(normalized)) {
      if (_hasOtherScope(normalized)) return _localError(project, _help);
      actions.add({'op': 'delete_selected'});
    } else if (RegExp(
      r'^(?:add|insert|create|build|draw|pridej|vloz|vytvor|navrhni|nakresli)\b',
    ).hasMatch(normalized)) {
      if (normalized.contains('do vodice') ||
          RegExp(r'into (?:the )?wire').hasMatch(normalized)) {
        return _localError(
          project,
          () => l10n.specifyBothEndpointsForExampleInsertFuse,
        );
      }
      final isMotorBranch =
          normalized.contains('motor') &&
          _catalogueKind(normalized) == null &&
          (RegExp(
                r'branch|\bcircuit\b(?![ -]+breaker\b)|feeder|\bvyvod\b|vetev|zapojeni|single.line',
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
        if (kind == null) return _localError(project, _help);
        final designation =
            _designationPattern.firstMatch(normalized)?.group(0)?.toUpperCase();
        actions.add({
          'op': 'insert_device',
          'kind': kind.name,
          if (designation != null) 'designation': designation,
        });
      }
    } else {
      return _localError(project, _help);
    }
    return fromActions(
      actions,
      project: project,
      sheetId: sheetId,
      selectedDeviceIds: selectedDeviceIds,
      insertionPoint: insertionPoint,
    );
  }

  static LocalizedText _read(
    String command,
    String argument,
    EcadProject project,
    Set<String> selected,
  ) {
    if ((command == 'read' || command == 'cti') && argument.isNotEmpty) {
      final separator = argument.indexOf(RegExp(r'\s'));
      final name = separator < 0 ? argument : argument.substring(0, separator);
      final args =
          separator < 0
              ? const <String, Object>{}
              : jsonDecode(argument.substring(separator));
      final tools = ProjectReadTools(project, maxPageBytes: _pageBytes);
      final data = jsonEncode(tools.call(name, args));
      return () => data;
    }

    const limit = 6;
    final lines = <LocalizedText>[];
    final String tool;
    final args = <String, Object>{};
    final int? next;
    if ((command == 'findings' || command == 'zavady') && argument.isEmpty) {
      tool = 'list_findings';
      final page = ProjectQueries(
        project,
      ).findings(window: const QueryWindow(limit: limit));
      next = page.nextOffset;
      final resolver = ProjectResolver(project);
      for (final item in page.items) {
        final component = resolver.components[item.componentId];
        final designation =
            component == null ? '' : resolver.fullDesignation(component);
        final sheet = resolver.sheets[item.sheetId];
        final subject = [
          if (sheet != null) fullPageDesignation(sheet),
          if (component != null)
            designation.isEmpty ? component.id : designation,
          ...[
            item.wireId,
            item.key.markerId,
            item.key.articleId,
            item.key.graphicId,
            item.key.layoutId,
            item.key.relatedId,
          ].nonNulls,
          item.key.code,
        ].where((s) => s.isNotEmpty).join(' · ');
        final text = item.text;
        lines.add(() => '$subject — ${text.render()}');
      }
    } else {
      if ((command == 'connections' || command == 'spoje') &&
          argument.isNotEmpty) {
        tool = 'get_net';
        args['designation'] = argument;
      } else if ((command == 'references' || command == 'odkazy') &&
          argument.isEmpty) {
        if (selected.length != 1) {
          throw LocalizedFormatException(() => l10n.selectOneForReferences);
        }
        tool = 'list_cross_references';
        args['deviceId'] = selected.single;
      } else {
        throw LocalizedFormatException(() => l10n.readCommandUsage);
      }
      final data = ProjectReadTools(
        project,
      ).call(tool, {...args, 'limit': limit});
      next = data['nextOffset'] as int?;
      final items = data['items'] as List<Map<String, Object?>>;
      if (tool == 'get_net' && items.isNotEmpty) {
        // Any member identifies the same net without escaping a long designation.
        args
          ..clear()
          ..['endpoint'] = items.first['endpoint']!;
      }
      for (final item in items) {
        final page = fullPageDesignation(
          project.sheetById(item['sheetId'] as String)!,
        );
        final subject =
            item['designation'] ??
            item['deviceId'] ??
            jsonEncode(item['endpoint']);
        lines.add(() => '${l10n.sheetAddress(page)} · $subject');
      }
    }
    if (lines.isEmpty) return () => l10n.noQueryResults;
    final revision = project.revision;
    return () {
      final visible = lines.map((render) => render()).toList();
      while (true) {
        final offset = visible.length < lines.length ? visible.length : next;
        final page = [...visible];
        if (offset != null) {
          final params = jsonEncode({
            ...args,
            'offset': offset,
            'baseRevision': revision,
          });
          page.add(offset == 0 ? l10n.readFirstPageAsJson : l10n.nextPage);
          page.add('read $tool $params');
        }
        final summary = page.join('\n');
        if (utf8.encode(summary).length <= _summaryBytes || visible.isEmpty) {
          return summary;
        }
        visible.removeLast();
      }
    };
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
        l10n.enterACommandOf1To4,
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
        l10n.theModelReturnedNoUsableProposal(_errorText(error)),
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
      if (actions is! List ||
          actions.isEmpty ||
          actions.length > AssistantActions.maxActions) {
        throw LocalizedFormatException(() => l10n.aProposalMustInclude1To20);
      }
      final sheet = project.pages.firstWhere((page) => page.id == sheetId);
      final builder = _CommandBuilder(
        project,
        sheet,
        selectedDeviceIds,
        insertionPoint,
      );
      AssistantAction action = AssistantAction.none;
      final labels = <LocalizedText>[];
      for (final raw in actions) {
        final fields = AssistantActions.decode(raw);
        final op = fields['op'] as String;
        if (AssistantActions.standalone.contains(op)) {
          if (actions.length != 1) {
            throw LocalizedFormatException(
              () => l10n.enterUndoRedoAndValidationSeparately,
            );
          }
          action = AssistantAction.values.byName(op);
          continue;
        }
        switch (op) {
          case 'connect':
            builder.connect(
              fields['from'] as String,
              fields['to'] as String,
              fields['via'] as List<Vec2>? ?? const [],
            );
            labels.add(() => l10n.connectTerminals);
          case 'insert_device':
          case 'insert_into_wire':
            final intoWire = op == 'insert_into_wire';
            Vec2? position;
            if (fields['x'] case final double x) {
              position = Vec2(x, fields['y'] as double);
              if (!intoWire) position = position.snapped(10);
            }
            builder.insert(
              fields['kind'] as DeviceKind,
              target:
                  intoWire
                      ? (fields['from'] as String, fields['to'] as String)
                      : null,
              designation: fields['designation'] as String?,
              rating: fields['rating'] as String? ?? '',
              description: fields['description'] as String? ?? '',
              position: position,
            );
            labels.add(
              () => intoWire ? l10n.insertIntoWireLabel : l10n.insertDevice,
            );
          case 'motor_branch':
            builder.motorBranch(fields['rating'] as String? ?? '');
            labels.add(() => l10n.motorBranch);
          case 'rename_selected':
            builder.rename(fields['designation'] as String);
            labels.add(() => l10n.renameDevice);
          case 'duplicate_selected':
            builder.duplicate(fields['count'] as int);
            labels.add(() => l10n.duplicateSelection);
          case 'delete_selected':
            builder.delete();
            labels.add(() => l10n.deleteSelection);
          default:
            throw LocalizedFormatException(() => l10n.unsupportedOperation(op));
        }
        if (builder.commands.length > maxCommands) {
          throw LocalizedFormatException(
            () => l10n.proposalExceedsTheLimitOfChanges(maxCommands),
          );
        }
      }
      final proposal = AssistantProposal(
        label: label,
        message: message,
        labels: labels,
        netChanges: builder.netChanges,
        commands: List.unmodifiable(builder.commands),
        baseRevision: project.revision,
        action: action,
        source: source,
      );
      proposal.preview(project);
      return proposal;
    } on Object catch (error) {
      if (source == AssistantSource.localParser) {
        return _localError(
          project,
          () => _errorText(error),
          code: error is EcadException ? error.code : null,
        );
      }
      return _unsupported(
        project,
        _errorText(error),
        source: source,
        code: error is EcadException ? error.code : null,
      );
    }
  }

  static AssistantProposal _localError(
    EcadProject project,
    LocalizedText message, {
    String? code,
  }) => AssistantProposal(
    code: code,
    renderMessage: message,
    commands: const [],
    baseRevision: project.revision,
    supported: false,
  );

  static AssistantProposal _unsupported(
    EcadProject project,
    String message, {
    AssistantSource source = AssistantSource.localParser,
    String? code,
  }) => AssistantProposal(
    code: code,
    message: message,
    commands: const [],
    baseRevision: project.revision,
    supported: false,
    source: source,
  );

  static String _errorText(Object error) {
    if (error is EcadException) return error.message;
    final message =
        error is LocalizedFormatException
            ? error.message
            : error.toString().replaceFirst(
              RegExp(r'^(?:FormatException|Bad state):\s*'),
              '',
            );
    return message.length > 500 ? '${message.substring(0, 500)}…' : message;
  }

  static String _help() => l10n.theLocalParserDoesNotRecogniseThis;

  static bool _hasOtherScope(String text) =>
      RegExp(r'\b(?:project|projekt|sheet|list)[a-z0-9]*\b').hasMatch(text);

  static const _threePole =
      r'(?:three.?(?:pole|phase)|3.?(?:pol|phase|faz)|tripol|trifaz|\b3p\b)';

  // B16, C16 and D16 usually describe a breaker curve and rating.
  static final _designationPattern = RegExp(
    r'\b(?:qf|qs|km|pe|fu|sb|ta|tv|pa|pv|[mxkhlqsauftprv])\d+(?:[.:_-]\d+)*\b$',
  );

  static final _symbols = {
    for (final d in SymbolCatalog.definitions)
      for (final lang in Languages.supported)
        _normalize(d.labelFor(lang)): d.kind,
    for (final d in SymbolCatalog.definitions) d.kind.key: d.kind,
  };

  static DeviceKind? _catalogueKind(String text) {
    final name = text
        .replaceFirst(RegExp(r'^\S+\s+(?:(?:a|an|symbol|znacku)\s+)?'), '')
        .replaceFirst(RegExp(r'[.!]$'), '')
        .replaceAll(RegExp(r'\s+'), ' ');
    final bare = name.replaceFirst(_designationPattern, '').trimRight();
    return _symbols[name] ??
        _symbols[bare] ??
        _symbols[bare.replaceAll(RegExp(r'u\b'), 'a')];
  }

  static DeviceKind? _kindFromText(String text) {
    final exact = _catalogueKind(text);
    if (exact != null) return exact;
    if (RegExp(
      r'rcbo|chranic s (?:jisticem|nadproudovou ochranou)',
    ).hasMatch(text)) {
      if (text.contains('3p+n')) return DeviceKind.rcbo3n;
      if (text.contains('4p')) return DeviceKind.rcbo4;
      if (text.contains('2p')) return DeviceKind.rcbo2;
      return DeviceKind.rcbo1n;
    }
    if (RegExp(r'proudov\w* chranic|\brcd\b').hasMatch(text)) {
      return RegExp(r'ctyrpol|trifaz|4p').hasMatch(text)
          ? DeviceKind.rcd4
          : DeviceKind.rcd2;
    }
    for (final entry
        in <DeviceKind, String>{
          DeviceKind.coilMotorOperator:
              r'\bmotor[ -](?:drive|operator|actuator) (?:for|of) (?:an? |the )?(?:circuit[ -])?breaker\b',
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
  final netChanges = <LocalizedText>[];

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
    throw LocalizedFormatException(
      () => l10n.couldNotGenerateAUniqueDesignation,
    );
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
    if (delta == null) throw LocalizedFormatException(() => noSpaceMessage);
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
          Msg.oppositePorts,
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
    final from = resolver.endpointByDesignation(sheet.id, target.$1),
        to = resolver.endpointByDesignation(sheet.id, target.$2);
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
    final name = resolver.fullDesignation(
      resolver.components[device.componentId]!,
    );
    netChanges.add(
      () => l10n.insertIntoWireAt(
        target.$1,
        target.$2,
        name,
        localDecimal(point.x.toString()),
        localDecimal(point.y.toString()),
      ),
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
          throw LocalizedFormatException(
            () => l10n.enterTheTerminalDesignationAsX97,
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

  static String Function() _describeNet(
    ConnectivityIndex index,
    ProjectResolver resolver,
    ElectricalNode node,
  ) {
    final names = <({String value, bool corner})>{};
    for (final member in index.net(node)) {
      if (member.linkId case final id?) {
        names.add((
          value: resolver.project.continuationLinkById(id)!.label,
          corner: false,
        ));
      } else if (member.componentId case final id?) {
        final component = resolver.components[id]!;
        final terminal =
            component.electrical!.terminalById(member.terminalId!)!;
        names.add((
          value:
              '${resolver.fullDesignation(component)}:${terminal.designation}',
          corner: false,
        ));
      } else {
        names.add((value: member.cornerId!, corner: true));
      }
      if (names.length == 6) break;
    }
    return () => [
      for (final name in names.take(5))
        name.corner ? l10n.corner(name.value) : name.value,
      if (names.length > 5) '…',
    ].join(', ');
  }

  void connect(String from, String to, List<Vec2> via) {
    final current = _snapshot;
    final resolver = ProjectResolver(current);
    final a = resolver.endpointByDesignation(sheet.id, from);
    final b = resolver.endpointByDesignation(sheet.id, to);
    final index = ConnectivityIndex.build(current);
    final first = index.portNodes[a]!, second = index.portNodes[b]!;
    final left = _describeNet(index, resolver, first);
    if (index.connected(first, second)) {
      netChanges.add(() => l10n.bothTerminalsAlreadyBelongToNet(left()));
    } else {
      final right = _describeNet(index, resolver, second);
      netChanges.add(() => l10n.netsAndWillBeJoined(left(), right()));
    }
    final command = Connect(sheet.id, from: a, to: b, via: via);
    commands.add(command);
    wires.add(command.wire);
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
      throw LocalizedFormatException(() => l10n.selectADeviceInTheDrawingFirst);
    }
    if (selection.length != selectedIds.length) {
      throw LocalizedFormatException(() => l10n.theSelectionIsOutOfDateSelect);
    }
    return selection;
  }

  void rename(String designation) {
    final selected = _selection;
    if (selected.length != 1) {
      throw LocalizedFormatException(() => l10n.selectExactlyOneDeviceToRename);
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
        throw LocalizedFormatException(
          () => l10n.copiesExceedTheLimitOfChangesReduce(
            AssistantService.maxCommands,
          ),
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
