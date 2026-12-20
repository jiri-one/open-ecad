// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import '../model.dart';
import 'queries.dart';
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
  String message, [
  Json? data,
]) => {
  'jsonrpc': '2.0',
  'id': id,
  'error': {
    'code': number,
    'message': message,
    'data': {'code': code, ...?data},
  },
};

Uint8List encodeMessage(Json response) {
  final bytes = utf8.encode('${jsonEncode(response)}\n');
  if (bytes.length <= 1024 * 1024) return bytes;
  return utf8.encode(
    '${jsonEncode(rpcError(response['id'], -32603, 'limit_exceeded', 'Response exceeds 1 MiB.'))}\n',
  );
}

bool _clientInfo(Object? value) =>
    value is Json && value['name'] is String && value['version'] is String;

class McpProtocol {
  McpProtocol(this.queries);

  final ProjectQueries queries;
  bool _initialized = false;

  Json handle(Json request) {
    final id = request['id'];
    try {
      final method = request['method'];
      final params = jsonObject(
        request.containsKey('params')
            ? request['params']
            : const <String, Object>{},
        'params',
      );
      final meta =
          params.containsKey('_meta')
              ? jsonObject(params['_meta'], '_meta')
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
            'Invalid MCP request metadata.',
            code: 'invalid_schema',
          );
        }
        if (version != _version) {
          return rpcError(
            id,
            -32022,
            'unsupported_protocol_version',
            'Unsupported protocol version',
            {'supported': _versions, 'requested': version},
          );
        }
      } else if (!_initialized && method != 'initialize' && method != 'ping') {
        throw const EcadException(
          'Provide MCP request metadata or initialize first.',
          code: 'invalid_schema',
        );
      }
      void fields(Set<String> names) =>
          jsonObject(params, 'params', allowed: {'_meta', ...names});
      final Json result;
      switch (method) {
        case 'initialize' when !modern:
          fields({'protocolVersion', 'capabilities', 'clientInfo'});
          if (_initialized ||
              params['protocolVersion'] is! String ||
              params['capabilities'] is! Json ||
              !_clientInfo(params['clientInfo'])) {
            throw const EcadException(
              'Invalid initialization.',
              code: 'invalid_schema',
            );
          }
          _initialized = true;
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
          result = {'tools': tools.values.map((t) => t.toJson()).toList()};
        case 'tools/call':
          fields({'name', 'arguments'});
          final name = jsonString(params, 'name', max: 128);
          final tool = tools[name];
          if (tool == null) {
            return rpcError(id, -32602, 'unknown_tool', 'Unknown tool: $name');
          }
          final arguments =
              params.containsKey('arguments')
                  ? jsonObject(params['arguments'], 'arguments')
                  : <String, Object?>{};
          result = _call(tool, arguments);
        default:
          return rpcError(id, -32601, 'unknown_method', 'Method not found.');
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
      return rpcError(id, -32602, error.code, error.message);
    }
  }

  Json _call(Tool tool, Json arguments) {
    Json data;
    var failed = false;
    try {
      data = queries.call(tool, arguments);
    } on EcadException catch (error) {
      failed = true;
      data = {
        ...queries.identity,
        'code': error.code,
        'message': error.message,
      };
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
