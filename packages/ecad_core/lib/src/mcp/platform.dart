// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

import 'local_peer.dart';
import 'unix_socket.dart';
import 'windows_pipe.dart';

bool get supported => Platform.isLinux || Platform.isWindows;

Future<LocalListener> listen(String name) async {
  if (Platform.isWindows) return PipeListener.bind(name);
  if (Platform.isLinux) return UnixListener.bind(name);
  disconnected();
}

Future<LocalPeer> connect(String name) async {
  if (Platform.isWindows) return connectPipe(name);
  if (Platform.isLinux) return connectUnix(name);
  disconnected();
}
