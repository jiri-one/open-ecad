// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:http/http.dart' as http;

import '../l10n/language.dart';
import 'provider_settings.dart';

class OllamaActionResult {
  const OllamaActionResult({required this.actions, this.label, this.message});
  final Object? actions;
  final String? label;
  final String? message;
}

/// No request occurs until [propose] is invoked by an explicit user action.
/// The endpoint may be a local Ollama server or an explicitly configured host.
class OllamaProvider {
  OllamaProvider({http.Client? client}) : _client = client;
  final http.Client? _client;
  static const timeout = Duration(seconds: 45);
  static const maxResponseBytes = 64 * 1024;

  Future<OllamaActionResult> propose({
    required String prompt,
    required AiProviderSettings settings,
    required Sheet sheet,
    EcadProject? project,
    required Set<String> selectedDeviceIds,
  }) async {
    settings.validate();
    if (selectedDeviceIds.length > 200) {
      throw LocalizedFormatException(() => l10n.ollamaSelectionLimit);
    }
    final language = Languages.current;
    final client = _client ?? http.Client();
    try {
      final contextDevices =
          sheet.devices
              .where((device) => selectedDeviceIds.contains(device.id))
              .toList();
      for (final device in sheet.devices) {
        if (contextDevices.length >= 200) break;
        if (!selectedDeviceIds.contains(device.id)) contextDevices.add(device);
      }
      final request =
          http.Request('POST', settings.chatUri)
            ..headers['Content-Type'] = 'application/json'
            ..body = jsonEncode({
              'model': settings.model,
              'stream': false,
              'format': _schema,
              'options': {'temperature': 0.1},
              'messages': [
                {'role': 'system', 'content': _instructions(language)},
                {
                  'role': 'user',
                  'content': jsonEncode({
                    'request': prompt,
                    'symbols': {
                      for (final d in SymbolCatalog.definitions)
                        d.kind.name: d.labelFor(language),
                    },
                    'sheet': {'id': sheet.id, 'name': sheet.name},
                    'selection': selectedDeviceIds.toList(),
                    'components': [
                      for (final id
                          in contextDevices.map((d) => d.componentId).toSet())
                        if (project?.componentById(id) case final c?)
                          c
                              .copyWith(
                                note: '',
                                properties: const PropertyBag.empty(),
                              )
                              .toJson(),
                    ],
                    'devices':
                        contextDevices
                            .map(
                              (device) =>
                                  device
                                      .copyWith(
                                        properties: const PropertyBag.empty(),
                                        captionOverride: null,
                                      )
                                      .toJson(),
                            )
                            .toList(),
                    'deviceContextTruncated':
                        contextDevices.length < sheet.devices.length,
                  }),
                },
              ],
            });
      final response = await _send(client, request).timeout(timeout);
      final json = jsonDecode(response);
      final envelope = json is Map<String, dynamic> ? json['message'] : null;
      if (envelope is! Map<String, dynamic>) {
        throw LocalizedFormatException(() => l10n.ollamaInvalidResponse);
      }
      final content = envelope['content'];
      if (content is! String) {
        throw LocalizedFormatException(() => l10n.ollamaMissingProposal);
      }
      final proposal = decodeEcadJson(content);
      if (proposal is! Map<String, dynamic> ||
          proposal['actions'] is! List ||
          (proposal['actions'] as List).any(
            (a) => a is! Map || !_allowed.contains(a['op']),
          ) ||
          proposal.keys.any(
            (key) => !{'label', 'message', 'actions'}.contains(key),
          )) {
        throw LocalizedFormatException(() => l10n.ollamaInvalidProposal);
      }
      final label = _boundedText(proposal['label'], 80);
      final message = _boundedText(proposal['message'], 500);
      if ((proposal['actions'] as List).isEmpty) {
        throw LocalizedFormatException(() => message ?? l10n.ollamaNoChanges);
      }
      return OllamaActionResult(
        actions: proposal['actions'],
        label: label,
        message: message,
      );
    } on TimeoutException {
      throw LocalizedFormatException(() => l10n.ollamaTimeout);
    } on http.ClientException {
      throw LocalizedFormatException(() => l10n.ollamaConnectionFailed);
    } on LocalizedFormatException {
      rethrow;
    } on FormatException {
      throw LocalizedFormatException(() => l10n.ollamaInvalidResponse);
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<String> _send(http.Client client, http.Request request) async {
    final response = await client.send(request);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.listen((_) {}).cancel();
      final status = response.statusCode;
      throw LocalizedFormatException(() => l10n.ollamaHttpError(status));
    }
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > maxResponseBytes) {
        throw LocalizedFormatException(() => l10n.ollamaResponseLimit);
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  static String? _boundedText(Object? value, int maxLength) {
    if (value == null) return null;
    if (value is! String ||
        value.length > maxLength ||
        !validDocumentText(value)) {
      throw LocalizedFormatException(() => l10n.ollamaInvalidText);
    }
    return value;
  }

  static String _instructions(String language) =>
      '''You assist with an electrical CAD prototype. Return only JSON matching the schema.
Plan only changes explicitly requested by the user. Use only the listed operations.
Selection operations refer to the supplied selected IDs. Never invent a selection.
Use motor_branch to feed a motor from shared L1, L2 and L3 potentials through a breaker and contactor, with shared PE.
Choose insert_device kind from symbols, a map from kind to its localised name. Earth, potentials and interruption points create continuation markers. Rename changes the shared component. Duplicate creates a new physical component. Omit coordinates for automatic placement.
Use insert_device with kind terminal for one feed-through terminal.
For an explicit terminal designation, use the local strip and number, e.g. X9:7.
Strip membership alone does not connect terminals electrically.
End clamps, end plates, bridges and multiple isolated levels in one terminal are unsupported.
Never simulate them with terminal symbols or merge isolated connections.
No engineering calculations, code, shell commands, external tools or file operations are available.
If unsupported or ambiguous, return actions: [] and explain why.
Write a concise label and message describing the actual proposal. Use language code $language for both.''';

  static const _allowed = {
    'insert_device',
    'motor_branch',
    'rename_selected',
    'duplicate_selected',
    'delete_selected',
    'undo',
    'redo',
    'validate',
  };

  static final _schema = {
    'type': 'object',
    'additionalProperties': false,
    'properties': {
      'label': {'type': 'string', 'maxLength': 80},
      'message': {'type': 'string', 'maxLength': 500},
      'actions': {
        'type': 'array',
        'maxItems': AssistantActions.maxActions,
        'items': {
          'anyOf': [
            for (final name in _allowed) AssistantActions.schemas[name]!,
          ],
        },
      },
    },
    'required': ['label', 'message', 'actions'],
  };
}
