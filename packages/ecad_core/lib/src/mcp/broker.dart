// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import '../model.dart';
import '../read_tools.dart';
import 'channel.dart';
import 'local_peer.dart';
import 'platform_stub.dart' if (dart.library.io) 'platform.dart';
import 'schemas.dart';

final class McpBroker {
  McpBroker(this._code);

  String? _code;
  LocalPeer? _peer;
  StreamIterator<Json>? _replies;
  bool _disconnected = false;
  String? _source;

  Future<Json> _read() async {
    final replies = _replies!;
    if (!await replies.moveNext().timeout(const Duration(seconds: 7))) {
      throw const FormatException();
    }
    return replies.current;
  }

  Future<void> pair(String? source) async {
    if (_disconnected || _peer != null) return;
    final code = _code?.trim().toUpperCase();
    _code = null;
    if (code == null || !RegExp(r'^[0-9A-F]{32}$').hasMatch(code)) {
      close();
      return;
    }
    try {
      _source = source;
      final peer = _peer = await connect(channelName(code));
      _replies = StreamIterator(frames(peer, 1024 * 1024));
      await sendFrame(peer, {'code': code, 'client': source ?? 'MCP'});
      if ((await _read())['status'] != 'awaiting_confirmation') close();
    } on Object {
      close();
    }
  }

  Future<Json> call(String name, Json args, String? source) async {
    await pair(source);
    // tools/list may omit clientInfo. The editor keeps the approved label.
    _source ??= source;
    if (source != null && source != _source) close();
    if (!_disconnected) {
      try {
        await sendFrame(_peer!, {
          'name': name,
          'arguments': args,
        }, limit: ProjectReadTools.maxRequestBytes);
        return await _read();
      } on EcadException catch (error) {
        return {'code': error.code, 'message': error.message};
      } on Object {
        close();
      }
    }
    return {'code': 'disconnected', 'message': Msg.mcpUnavailable.render()};
  }

  void close() {
    if (_disconnected) return;
    _code = null;
    _disconnected = true;
    _peer?.close();
    unawaited(_replies?.cancel());
  }
}
