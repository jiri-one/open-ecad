// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:typed_data';

import '../model.dart';

Never disconnected() =>
    throw const EcadException(Msg.mcpUnavailable, code: 'disconnected');

abstract interface class LocalPeer {
  int get pid;
  Stream<Uint8List> get bytes;
  Future<void> send(Uint8List data);
  void close();
}

abstract interface class LocalListener {
  Future<LocalPeer> accept();
  Future<void> close();
}
