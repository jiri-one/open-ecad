// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../model.dart';
import 'protocol.dart';
import '../read_tools.dart';
import 'schemas.dart';

const _queueSize = 8;
// 20,000 component IDs of up to 128 ASCII characters must fit in one selection.
const _numberingRequestBytes = 3 * 1024 * 1024;
const _timeout = Duration(seconds: 10);
typedef _Loader = Future<EcadProject> Function();

Future<void> serveMcp(_Loader? load) async {
  final ready = ReceivePort();
  final worker = await Isolate.spawn(_worker, (
    ready.sendPort,
    load,
    Languages.current,
  ));
  try {
    final commands = await ready.first.timeout(_timeout);
    if (commands is! SendPort) throw commands as Object;
    await _dispatch(commands);
  } on TimeoutException {
    throw const EcadException(Msg.mcpTimeout, code: 'timeout');
  } finally {
    ready.close();
    worker.kill(priority: Isolate.immediate);
  }
}

// A timer on the same isolate cannot interrupt synchronous routing or validation.
Future<void> _worker((SendPort, _Loader?, String) start) async {
  final (ready, load, language) = start;
  Languages.current = language;
  final McpProtocol protocol;
  try {
    protocol = McpProtocol(
      load == null ? null : ProjectReadTools(await load()),
    );
  } on Object catch (error) {
    ready.send(error);
    return;
  }
  final commands = ReceivePort();
  ready.send(commands.sendPort);
  await for (final message in commands) {
    final (reply, request) = message as (SendPort, Json);
    try {
      if (request['method'] == 'tools/call') {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      reply.send(encodeMessage(await protocol.handle(request)));
    } on Object {
      reply.send(
        encodeMessage(
          rpcError(request['id'], -32603, 'internal_error', Msg.requestFailed),
        ),
      );
    }
  }
}

class _Job {
  _Job(this.request);
  final Json request;
  bool cancelled = false;

  Future<void> run(SendPort commands) async {
    if (cancelled) return;
    if (request.containsKey('error')) {
      await _write(encodeMessage(request));
      return;
    }
    final reply = ReceivePort();
    final Uint8List response;
    try {
      commands.send((reply.sendPort, request));
      response = await reply.first.timeout(_timeout) as Uint8List;
    } on TimeoutException {
      await _write(
        encodeMessage(
          rpcError(request['id'], -32603, 'timeout', Msg.requestTimeout),
        ),
      );
      rethrow;
    } finally {
      reply.close();
    }
    await _write(response);
  }

  Future<void> _write(Uint8List bytes) async {
    if (cancelled) return;
    stdout.add(bytes);
    await stdout.flush().timeout(_timeout);
  }
}

Future<void> _dispatch(SendPort commands) async {
  final queue = Queue<_Job>();
  final done = Completer<void>();
  var eof = false;
  late final StreamSubscription<Json> input;

  Future<void> drain() async {
    try {
      while (queue.isNotEmpty) {
        await queue.first.run(commands);
        queue.removeFirst();
        if (input.isPaused) input.resume();
      }
      if (eof && !done.isCompleted) done.complete();
    } on Object catch (error, stack) {
      if (!done.isCompleted) done.completeError(error, stack);
    }
  }

  input = _messages().listen(
    (request) {
      if (!request.containsKey('id')) {
        final params = request['params'];
        if (request['method'] == 'notifications/cancelled' && params is Json) {
          final id = params['requestId'];
          for (final job in queue) {
            if (id != null &&
                job.request['id'] == id &&
                job.request['method'] != 'initialize') {
              job.cancelled = true;
            }
          }
        }
        return;
      }
      queue.add(_Job(request));
      if (queue.length == _queueSize) input.pause();
      if (queue.length == 1) unawaited(drain());
    },
    onDone: () {
      eof = true;
      if (queue.isEmpty && !done.isCompleted) done.complete();
    },
    onError: (Object error, StackTrace stack) {
      if (!done.isCompleted) done.completeError(error, stack);
    },
  );
  try {
    await done.future;
  } finally {
    await input.cancel();
  }
}

Stream<Json> _messages() {
  final buffer = BytesBuilder();
  var oversized = false;
  // A timeout must be able to cancel stdin while the client is idle.
  return stdin.transform(
    StreamTransformer.fromHandlers(
      handleData: (chunk, sink) {
        var start = 0;
        while (start < chunk.length) {
          final newline = chunk.indexOf(10, start);
          final end = newline == -1 ? chunk.length : newline;
          if (!oversized &&
              buffer.length + end - start > _numberingRequestBytes) {
            oversized = true;
            buffer.clear();
            sink.add(
              rpcError(
                null,
                -32600,
                'limit_exceeded',
                Msg.numberingRequestLimit,
              ),
            );
          }
          if (!oversized) buffer.add(chunk.sublist(start, end));
          if (newline != -1) {
            if (!oversized) sink.add(_decode(buffer.takeBytes()));
            oversized = false;
          }
          start = end + 1;
        }
      },
      handleDone: (sink) {
        if (buffer.isNotEmpty) sink.add(_decode(buffer.takeBytes()));
        sink.close();
      },
    ),
  );
}

Json _decode(Uint8List bytes) {
  final large = bytes.length > ProjectReadTools.maxRequestBytes;
  Json tooLarge() =>
      rpcError(null, -32600, 'limit_exceeded', Msg.requestSizeLimit);
  try {
    final Object? value;
    final source = utf8.decode(bytes);
    try {
      value = decodeEcadJson(source);
    } on EcadException {
      final raw = jsonDecode(source);
      final id = raw is Json ? raw['id'] : null;
      return rpcError(
        id is String || id is int ? id : null,
        -32602,
        'invalid_property',
        Msg.propertyInvalid,
      );
    }
    if (large && !_numberingSelection(value, bytes.length)) return tooLarge();
    if (value is Json &&
        value['jsonrpc'] == '2.0' &&
        value['method'] is String &&
        !value.containsKey('result') &&
        !value.containsKey('error') &&
        (!value.containsKey('id') ||
            value['id'] is int ||
            value['id'] is String)) {
      return value;
    }
    return rpcError(null, -32600, 'invalid_request', Msg.invalidRpc);
  } on FormatException {
    if (large) return tooLarge();
    return rpcError(null, -32700, 'invalid_json', Msg.invalidEncodingOrJson);
  }
}

bool _numberingSelection(Object? value, int bytes) {
  if (value case {
    'method': 'tools/call',
    'params': {
      'name': 'preview_device_numbering',
      'arguments': {'componentIds': final List<Object?> ids},
    },
  }) {
    if (ids.length > ProjectLimits.maxComponents) return false;
    if (ids.isNotEmpty) bytes++;
    for (final id in ids) {
      if (id is! String || !ProjectLimits.identifier.hasMatch(id)) return false;
      bytes -= id.length + 3;
    }
    return bytes <= ProjectReadTools.maxRequestBytes;
  }
  return false;
}
