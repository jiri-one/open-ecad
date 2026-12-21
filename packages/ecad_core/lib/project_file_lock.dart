// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'src/model.dart';

const _retry = Duration(milliseconds: 50);
const _timeout = Duration(seconds: 5);
final _active = <String>{};

Directory? _lockDirectory() {
  Uri? root(String name) {
    final path = Platform.environment[name];
    if (path == null || path.isEmpty) return null;
    final folder = Directory(path);
    return folder.isAbsolute ? folder.uri : null;
  }

  final base = switch (Platform.operatingSystem) {
    'windows' => root('LOCALAPPDATA'),
    'macos' => root('HOME')?.resolve('Library/Caches/'),
    _ =>
      root('XDG_RUNTIME_DIR') ??
          root('XDG_CACHE_HOME') ??
          root('HOME')?.resolve('.cache/'),
  };
  return base == null
      ? null
      : Directory.fromUri(base.resolve('open-ecad/locks/'));
}

bool _contended(FileSystemException error, bool opened) {
  final code = error.osError?.errorCode;
  if (Platform.isWindows) return code == 32 || code == 33;
  // POSIX reports EAGAIN or EACCES for contention, but EACCES on open means no access.
  return opened && (code == 13 || code == (Platform.isMacOS ? 35 : 11));
}

Future<void> withProjectFileLock(
  File canonicalTarget,
  Future<void> Function() commit,
) {
  final path = canonicalTarget.absolute.path;
  final normalized =
      Platform.isWindows ? path.replaceAll('\\', '/').toLowerCase() : path;
  final key = sha256.convert(utf8.encode(normalized)).toString();
  final expired = Completer<void>();
  final deadline = Timer(_timeout, () {
    expired.completeError(
      const EcadException(Msg.fileLockTimeout, code: 'file_lock_timeout'),
    );
  });
  return Future.any([
    expired.future,
    _write(key, deadline, commit).whenComplete(deadline.cancel),
  ]);
}

Future<RandomAccessFile?> _openLock(String key, Timer deadline) async {
  final folder = _lockDirectory();
  if (folder == null) return null;
  final file = File.fromUri(folder.uri.resolve('$key.lock'));
  RandomAccessFile? handle;
  try {
    await folder.create(recursive: true);
    while (deadline.isActive) {
      try {
        handle ??= await file.open(mode: FileMode.append);
        await handle.lock(FileLock.exclusive);
        break;
      } on FileSystemException catch (error) {
        if (!_contended(error, handle != null)) rethrow;
        await Future<void>.delayed(_retry);
      }
    }
  } on Object catch (error) {
    // Both writers still verify the destination when locking is unavailable.
    if (error is! FileSystemException && error is! UnsupportedError) rethrow;
  }
  return handle;
}

Future<void> _write(
  String key,
  Timer deadline,
  Future<void> Function() commit,
) async {
  // POSIX locks belong to the process, so local saves also need to wait.
  while (!_active.add(key)) {
    await Future<void>.delayed(_retry);
    if (!deadline.isActive) return;
  }
  RandomAccessFile? lock;
  try {
    lock = await _openLock(key, deadline);
    // A slow filesystem may finish opening the lock after the caller has timed out.
    if (!deadline.isActive) return;
    deadline.cancel();
    await commit();
  } finally {
    try {
      await lock?.close();
    } on FileSystemException {
      // A cleanup error cannot undo a committed save.
    } finally {
      _active.remove(key);
    }
  }
}
