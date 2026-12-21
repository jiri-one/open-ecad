// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:http/http.dart' as http;

import 'assistant_preview.dart';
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
    this.reviewInstanceId,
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
  final String? reviewInstanceId;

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

class AssistantService {
  AssistantService({http.Client? httpClient}) : _httpClient = httpClient;

  final http.Client? _httpClient;
  static const maxPromptLength = 4000;
  static const maxCommands = AssistantActions.maxCommands;
  static const _summaryBytes = 4 * 1024;
  static const _pageBytes = AssistantPreview.maxBytes;

  static final _preview = RegExp(
    r'^\s*(?:(?:pros[ií]m|please)\s+)?(?:(try|zkus)|(?:read|[cč]ti)\s+preview_actions)(?=\s|$)',
    caseSensitive: false,
  );
  static AssistantPreview? parsePreview(String prompt) {
    final match = _preview.firstMatch(prompt);
    return match == null
        ? null
        : AssistantPreview(prompt, match.end, useSelection: match[1] != null);
  }

  AssistantProposal propose(
    String prompt, {
    required EcadProject project,
    required String sheetId,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
  }) =>
      proposeSteps(
        prompt,
        project: project,
        sheetId: sheetId,
        selectedDeviceIds: selectedDeviceIds,
        insertionPoint: insertionPoint,
      ).last!;

  Iterable<AssistantProposal?> proposeSteps(
    String prompt, {
    required EcadProject project,
    required String sheetId,
    Set<String> selectedDeviceIds = const {},
    Vec2? insertionPoint,
  }) sync* {
    final preview = parsePreview(prompt);
    if (preview != null) {
      final data = preview.run(project, sheetId, selectedDeviceIds);
      yield AssistantProposal(
        commands: const [],
        baseRevision: project.revision,
        supported: data['valid'] == true,
        code: data['code'] as String?,
        message: jsonEncode(data),
      );
      return;
    }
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
        yield _unsupported(
          project,
          Msg.requestSizeLimit.render,
          code: 'limit_exceeded',
        );
        return;
      }
    } else if (request.isEmpty || prompt.length > maxPromptLength) {
      yield _unsupported(project, () => l10n.enterACommandOf1To4);
      return;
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
        final argument = request.substring(firstWord.length).trimLeft();
        if (rawRead && argument.isNotEmpty) {
          final separator = argument.indexOf(RegExp(r'\s'));
          final name =
              separator < 0 ? argument : argument.substring(0, separator);
          final args =
              separator < 0
                  ? const <String, Object>{}
                  : decodeEcadJson(argument.substring(separator));
          final tools = ProjectReadTools(project, maxPageBytes: _pageBytes);
          for (final page in tools.callSteps(name, args)) {
            yield page == null
                ? null
                : AssistantProposal(
                  commands: const [],
                  baseRevision: project.revision,
                  message: jsonEncode(page),
                );
          }
          return;
        }
        yield AssistantProposal(
          commands: const [],
          baseRevision: project.revision,
          renderMessage: _read(verb, argument, project, selectedDeviceIds),
        );
      } on LocalizedFormatException catch (error) {
        yield _unsupported(
          project,
          () => error.message,
          code: 'invalid_schema',
        );
      } on FormatException {
        yield _unsupported(
          project,
          Msg.invalidJson.render,
          code: 'invalid_json',
        );
      } on EcadException catch (error) {
        final text = error.text;
        yield _unsupported(project, () {
          final message = text.render();
          return utf8.encode(message).length <= _pageBytes
              ? message
              : Msg.resultSizeLimit.render();
        }, code: error.code);
      }
      return;
    }
    yield _edit(
      request,
      project: project,
      sheetId: sheetId,
      selectedDeviceIds: selectedDeviceIds,
      insertionPoint: insertionPoint,
    );
  }

  AssistantProposal _edit(
    String request, {
    required EcadProject project,
    required String sheetId,
    required Set<String> selectedDeviceIds,
    Vec2? insertionPoint,
  }) {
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
          () => l10n.localRenamingWorksOnTheSelectedDevice,
        );
      }
      final match = RegExp(
        r'\b(?:na|to)\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(request);
      if (match == null) {
        return _unsupported(project, () => l10n.tryRenameSelectionToKm2);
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
        return _unsupported(project, () => l10n.choose1To20Copies);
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
          RegExp(r'into (?:the )?wire').hasMatch(normalized)) {
        return _unsupported(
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
        if (kind == null) return _unsupported(project, _help);
        final designation =
            _designationPattern.firstMatch(request)?.group(0)?.toUpperCase();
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

  static LocalizedText _read(
    String command,
    String argument,
    EcadProject project,
    Set<String> selected,
  ) {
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
        () => l10n.enterACommandOf1To4,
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
        () => l10n.theModelReturnedNoUsableProposal(_errorText(error)),
        source: AssistantSource.ollama,
      );
    }
  }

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
      final plan = ActionPlan.build(
        AssistantActions.decodeBatch(actions),
        project: project,
        sheetId: sheetId,
        selectedDeviceIds: selectedDeviceIds,
        insertionPoint: insertionPoint,
        placement: const EditorPlacement(),
      );
      final labels = <LocalizedText>[
        for (final op in plan.operations)
          if (plan.standalone == null)
            () => switch (op) {
              'set_harness' ||
              'set_harness_branch' ||
              'delete_harness' => Msg.harnesses.render(),
              'add_nailboard' => Msg.nailboard.render(),
              'set_cable_cores' => l10n.cableSchedule,
              'mark_cable' => l10n.cableMark,
              'set_duct' => l10n.ductEdit,
              'delete_duct' => l10n.ductDelete,
              'set_cabinet_wiring' => Msg.cabinetWiring.render(),
              'connect' => l10n.connectTerminals,
              'insert_device' || 'insert_project_symbol' => l10n.insertDevice,
              'replace_selected_symbol' => l10n.symbolReplaced,
              'insert_into_wire' => l10n.insertIntoWireLabel,
              'insert_block' => l10n.blockPlace,
              'update_block' => l10n.blockRefresh,
              'save_block' => l10n.blockSaveBack,
              'detach_block' => l10n.blockDetach,
              'motor_branch' => l10n.motorBranch,
              'rename_selected' => l10n.renameDevice,
              'duplicate_selected' => l10n.duplicateSelection,
              'delete_selected' => l10n.deleteSelection,
              'refresh_line_view' => l10n.lineRefresh,
              'set_report_template' => l10n.reportTemplateEdit,
              'set_wiring_priority' => l10n.lineWiringPriority,
              _ => l10n.assistantCommand,
            },
      ];
      final proposal = AssistantProposal(
        label: label,
        message: message,
        labels: labels,
        netChanges: plan.netChanges,
        commands: plan.commands,
        baseRevision: project.revision,
        action:
            plan.standalone == null
                ? AssistantAction.none
                : AssistantAction.values.byName(plan.standalone!),
        source: source,
      );
      proposal.preview(project);
      return proposal;
    } on Object catch (error) {
      return _unsupported(
        project,
        () => _errorText(error),
        source: source,
        code: error is EcadException ? error.code : null,
        reviewInstanceId: error is BlockTextConflict ? error.instanceId : null,
      );
    }
  }

  static AssistantProposal _unsupported(
    EcadProject project,
    LocalizedText message, {
    AssistantSource source = AssistantSource.localParser,
    String? code,
    String? reviewInstanceId,
  }) => AssistantProposal(
    code: code,
    reviewInstanceId: reviewInstanceId,
    renderMessage: message,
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
    caseSensitive: false,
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

  static String _normalize(String value) =>
      foldForSearch(value).replaceAll('×', 'x');
}

class EditorPlacement extends ActionPlacement {
  const EditorPlacement();

  @override
  List<EcadCommand> place(
    EcadProject project,
    Sheet sheet,
    Sheet source,
    Vec2? position,
    Vec2? cursor,
  ) {
    final delta =
        position ??
        SchematicOccupancy(
          sheet,
          ProjectResolver(project),
        ).freePosition(source, cursor: cursor);
    if (delta == null) throw LocalizedFormatException(() => noSpaceMessage);
    return insertSchematicObjects(source, delta);
  }

  @override
  ({InsertIntoWire command, Sheet sheet}) insertIntoWire(
    ProjectResolver resolver,
    Sheet sheet,
    Device device,
    WireEndpoint from,
    WireEndpoint to,
    Vec2? position,
  ) => SchematicOccupancy(
    sheet,
    resolver,
  ).insertIntoWire(device, from, to, position: position);

  @override
  List<EcadCommand> duplicate(
    EcadProject project,
    Sheet sheet,
    Set<String> ids,
  ) => duplicateSchematicSelection(project, sheet, ids);
}
