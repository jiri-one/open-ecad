// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../model.dart';
import '../read_tools.dart';
import 'live_session.dart';
import 'local_peer.dart';
import 'platform_stub.dart' if (dart.library.io) 'platform.dart' as platform;
import 'schemas.dart';

String channelName(String code) =>
    sha256.convert(utf8.encode(code)).toString().substring(0, 32);

Future<void> sendFrame(
  LocalPeer peer,
  Json value, {
  int limit = 1024 * 1024,
}) async {
  final bytes = utf8.encode('${jsonEncode(value)}\n');
  if (bytes.length > limit + 1) {
    throw const EcadException(Msg.requestSizeLimit, code: 'limit_exceeded');
  }
  await peer.send(bytes).timeout(const Duration(seconds: 5));
}

Stream<Json> frames(LocalPeer peer, int limit, {bool request = false}) async* {
  final buffer = BytesBuilder();
  await for (final bytes in peer.bytes) {
    var start = 0;
    while (start < bytes.length) {
      final newline = bytes.indexOf(10, start);
      final end = newline == -1 ? bytes.length : newline;
      if (buffer.length + end - start > limit) {
        throw const FormatException();
      }
      buffer.add(Uint8List.sublistView(bytes, start, end));
      if (newline >= 0) {
        yield jsonObject(
          (request ? decodeEcadJson : jsonDecode)(
            utf8.decode(buffer.takeBytes()),
          ),
          Msg.schemaArguments,
        );
      }
      start = end + 1;
    }
  }
}

final class McpHost {
  McpHost({required this.createSession, required this.changed});

  static bool get supported => platform.supported;
  final McpSession Function() createSession;
  final void Function() changed;
  LocalListener? _listener;
  Future<void> _cleanup = Future.value();
  LocalPeer? _peer;
  Timer? _timer;
  final _pairingTime = Stopwatch();
  String? _code;
  String? get code => _code;
  String? _client;
  String? get client => _client;
  int? get pid => _peer?.pid;
  McpSession? _session;
  McpSession? get session => _session;
  bool _closed = false;
  bool get closed => _closed;

  Future<void> start() async {
    if (_closed || _timer != null) return;
    _pairingTime.start();
    _timer = Timer(const Duration(minutes: 2), close);
    final random = Random.secure();
    final code =
        List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join().toUpperCase();
    try {
      await (_cleanup = _bind(channelName(code)));
      if (_closed) return;
      _code = code;
      unawaited(_serve(_listener!));
      changed();
    } catch (_) {
      close();
      rethrow;
    }
  }

  Future<void> _bind(String name) async {
    final listener = await platform.listen(name);
    if (_closed) return listener.close();
    _listener = listener;
  }

  Future<void> _stopListening() {
    if (_listener case final listener?) {
      _listener = null;
      _cleanup = listener.close();
    }
    return _cleanup;
  }

  Future<void> _serve(LocalListener listener) async {
    try {
      final peer = await listener.accept();
      if (_closed) {
        peer.close();
        return;
      }
      _peer = peer;
      await _stopListening();
      if (_closed) return;
      await for (final frame in frames(
        peer,
        ProjectReadTools.maxRequestBytes,
        request: true,
      )) {
        if (_closed) return;
        if (_client == null) {
          if (frame['code'] != _code || frame['client'] is! String) return;
          final source = frame['client'] as String;
          _client =
              RegExp(
                        r'^[\p{L}\p{N}._ ()/+-]{1,64}$',
                        unicode: true,
                      ).hasMatch(source) &&
                      source.trim().isNotEmpty
                  ? source
                  : 'MCP';
          _code = null;
          changed();
          await sendFrame(peer, {'status': 'awaiting_confirmation'});
          continue;
        }
        final name = frame['name'];
        final args = frame['arguments'];
        if (name is! String || args is! Json || frame.length != 2) return;
        final session = _session;
        if (session == null) {
          await sendFrame(peer, {
            'status': 'awaiting_confirmation',
            if (name != 'editor_status') ...{
              'code': 'not_paired',
              'message': Msg.mcpConfirm.render(),
            },
          });
          continue;
        }
        final reply = await session.call(name, args);
        if (_closed) return;
        await sendFrame(peer, reply);
      }
    } on Object {
      // Never pass transport exceptions containing local addresses to the client.
    } finally {
      close();
    }
  }

  void confirm() {
    if (_closed || _client == null || _session != null) return;
    if (_pairingTime.elapsed >= const Duration(minutes: 2)) {
      close();
      return;
    }
    _timer?.cancel();
    _session = createSession();
    changed();
  }

  Future<void> close() {
    if (_closed) return _cleanup;
    _closed = true;
    _timer?.cancel();
    _session?.close();
    _session = null;
    _code = null;
    _client = null;
    _peer?.close();
    _stopListening();
    changed();
    return _cleanup;
  }
}
