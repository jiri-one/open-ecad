// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'local_peer.dart';

final _uid =
    DynamicLibrary.process().lookupFunction<Uint32 Function(), int Function()>(
      'geteuid',
    )();
final _mkdir = DynamicLibrary.process().lookupFunction<
  Int32 Function(Pointer<Utf8>, Uint32),
  int Function(Pointer<Utf8>, int)
>('mkdir');
final _chmod = DynamicLibrary.process().lookupFunction<
  Int32 Function(Pointer<Utf8>, Uint32),
  int Function(Pointer<Utf8>, int)
>('chmod');

Directory unixChannelDirectory(String name) {
  final runtime = Directory('/run/user/$_uid');
  final base = runtime.existsSync() ? runtime : Directory.systemTemp;
  return Directory('${base.path}/open-ecad-$name');
}

InternetAddress _address(Directory dir) =>
    InternetAddress('${dir.path}/editor.sock', type: InternetAddressType.unix);

class UnixListener implements LocalListener {
  UnixListener._(this.directory, this.server);

  final Directory directory;
  final ServerSocket server;

  static Future<UnixListener> bind(String name) async {
    final dir = unixChannelDirectory(name);
    final address = _address(dir);
    // The directory must be private from creation, even under a permissive umask.
    const ownerOnly = 0x1c0;
    final result = using(
      (arena) => _mkdir(dir.path.toNativeUtf8(allocator: arena), ownerOnly),
    );
    if (result != 0) disconnected();
    final ServerSocket server;
    try {
      server = await ServerSocket.bind(address, 0);
    } catch (_) {
      await dir.delete();
      rethrow;
    }
    final listener = UnixListener._(dir, server);
    const ownerReadWrite = 0x180;
    final permissions = using(
      (arena) => _chmod(
        address.address.toNativeUtf8(allocator: arena),
        ownerReadWrite,
      ),
    );
    if (permissions != 0) {
      await listener.close();
      disconnected();
    }
    return listener;
  }

  @override
  Future<LocalPeer> accept() async => _UnixPeer.checked(await server.first);

  @override
  Future<void> close() async {
    await server.close();
    try {
      await File('${directory.path}/editor.sock').delete();
    } on PathNotFoundException {
      // The runtime may already have unlinked the socket.
    }
    await directory.delete();
  }
}

Future<LocalPeer> connectUnix(String name) async => _UnixPeer.checked(
  await Socket.connect(
    _address(unixChannelDirectory(name)),
    0,
    timeout: const Duration(seconds: 3),
  ),
);

class _UnixPeer implements LocalPeer {
  _UnixPeer(this.socket, this.pid);

  factory _UnixPeer.checked(Socket socket) {
    try {
      const soPeerCred = 17;
      final data = ByteData.sublistView(
        socket.getRawOption(
          RawSocketOption(
            RawSocketOption.levelSocket,
            soPeerCred,
            Uint8List(12),
          ),
        ),
      );
      if (data.getUint32(4, Endian.host) != _uid) {
        disconnected();
      }
      return _UnixPeer(socket, data.getInt32(0, Endian.host));
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  }

  final Socket socket;
  @override
  final int pid;
  @override
  Stream<Uint8List> get bytes => socket;
  @override
  Future<void> send(Uint8List data) async {
    socket.add(data);
    await socket.flush();
  }

  @override
  void close() => socket.destroy();
}
