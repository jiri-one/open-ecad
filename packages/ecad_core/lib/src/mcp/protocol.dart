// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../model.dart';
import '../read_tools.dart';
import 'broker.dart';
import 'schemas.dart';

const _version = '2026-07-28';
const _handshakeVersion = '2025-11-25';
const _versions = [_version, _handshakeVersion];
const _ns = 'io.modelcontextprotocol/';
const _server = {'name': 'open-ecad', 'version': '0.1.0'};
const _capabilities = {'tools': <String, Object>{}};

Json rpcError(
  Object? id,
  int number,
  String code,
  CoreText message, [
  Json? data,
]) => {
  'jsonrpc': '2.0',
  'id': id,
  'error': {
    'code': number,
    'message': message.render(),
    'data': {'code': code, ...?data},
  },
};

Uint8List encodeMessage(Json response) {
  final bytes = utf8.encode('${jsonEncode(response)}\n');
  if (bytes.length <= 1024 * 1024) return bytes;
  return utf8.encode(
    '${jsonEncode(rpcError(response['id'], -32603, 'limit_exceeded', Msg.responseSizeLimit))}\n',
  );
}

bool _clientInfo(Object? value) =>
    value is Json && value['name'] is String && value['version'] is String;

class McpProtocol {
  McpProtocol(this.queries)
    : _broker =
          queries == null
              ? McpBroker(Platform.environment['OPEN_ECAD_PAIR_CODE'])
              : null;

  final ProjectReadTools? queries;
  final McpBroker? _broker;
  String? _client;
  bool _initialized = false;

  Future<Json> handle(Json request) async {
    final id = request['id'];
    try {
      final method = request['method'];
      final params = jsonObject(
        request.containsKey('params')
            ? request['params']
            : const <String, Object>{},
        Msg.schemaParams,
      );
      final meta =
          params.containsKey('_meta')
              ? jsonObject(params['_meta'], Msg.schemaMetadata)
              : const <String, Object>{};
      final version = meta['${_ns}protocolVersion'];
      final modern =
          method == 'server/discover' ||
          meta.containsKey('${_ns}protocolVersion') ||
          meta.containsKey('${_ns}clientCapabilities');
      if (modern) {
        if (version is! String ||
            meta['${_ns}clientCapabilities'] is! Json ||
            meta.containsKey('${_ns}clientInfo') &&
                !_clientInfo(meta['${_ns}clientInfo'])) {
          throw const EcadException(
            Msg.invalidMcpMetadata,
            code: 'invalid_schema',
          );
        }
        if (version != _version) {
          return rpcError(
            id,
            -32022,
            'unsupported_protocol_version',
            Msg.unsupportedProtocolVersion,
            {'supported': _versions, 'requested': version},
          );
        }
      } else if (!_initialized && method != 'initialize' && method != 'ping') {
        throw const EcadException(
          Msg.mcpInitializeFirst,
          code: 'invalid_schema',
        );
      }
      final info = meta['${_ns}clientInfo'];
      final source = modern && info is Json ? info['name'] as String : _client;
      void fields(Set<String> names) =>
          jsonObject(params, Msg.schemaParams, allowed: {'_meta', ...names});
      final Json result;
      switch (method) {
        case 'initialize' when !modern:
          fields({'protocolVersion', 'capabilities', 'clientInfo'});
          if (_initialized ||
              params['protocolVersion'] is! String ||
              params['capabilities'] is! Json ||
              !_clientInfo(params['clientInfo'])) {
            throw const EcadException(
              Msg.invalidInitialization,
              code: 'invalid_schema',
            );
          }
          _initialized = true;
          _client = (params['clientInfo'] as Json)['name'] as String;
          await _broker?.pair(_client);
          result = {
            'protocolVersion': _handshakeVersion,
            'capabilities': _capabilities,
            'serverInfo': _server,
          };
        case 'server/discover':
          fields({});
          result = {
            'supportedVersions': _versions,
            'capabilities': _capabilities,
          };
        case 'ping' when !modern:
          fields({});
          result = {};
        case 'tools/list':
          fields({});
          await _broker?.pair(source);
          result = {
            'tools': [
              for (final t in tools.values) t.toJson(editor: _broker != null),
              if (_broker != null)
                for (final t in liveTools.values) t.toJson(),
            ],
          };
        case 'tools/call':
          fields({'name', 'arguments'});
          final name = jsonString(params, 'name', max: 128);
          if (!tools.containsKey(name) &&
              (_broker == null || !liveTools.containsKey(name))) {
            return rpcError(id, -32602, 'unknown_tool', Msg.unknownTool(name));
          }
          final arguments =
              params.containsKey('arguments')
                  ? jsonObject(params['arguments'], Msg.schemaArguments)
                  : <String, Object?>{};
          result = await _call(name, arguments, source);
        default:
          return rpcError(id, -32601, 'unknown_method', Msg.methodNotFound);
      }
      return {
        'jsonrpc': '2.0',
        'id': id,
        'result': {
          if (modern) ...{
            'resultType': 'complete',
            '_meta': {'${_ns}serverInfo': _server},
            if (method == 'server/discover' || method == 'tools/list') ...{
              'ttlMs': 0,
              'cacheScope': 'public',
            },
          },
          ...result,
        },
      };
    } on EcadException catch (error) {
      return rpcError(id, -32602, error.code, error.text);
    }
  }

  Future<Json> _call(String name, Json arguments, String? source) async {
    Json data;
    var failed = false;
    final snapshot = queries;
    if (snapshot == null) {
      data = await _broker!.call(name, arguments, source);
      failed = data.containsKey('code');
    } else {
      try {
        data = snapshot.call(name, arguments);
      } on EcadException catch (error) {
        failed = true;
        data = snapshot.failure(name, error);
      }
    }
    return {
      'content': [
        {'type': 'text', 'text': jsonEncode(data)},
      ],
      'structuredContent': data,
      'isError': failed,
    };
  }
}
