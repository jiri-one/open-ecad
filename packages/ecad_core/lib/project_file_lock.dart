// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

Future<void> _pending = Future.value();

Future<void> withProjectFileLock(File target, Future<void> Function() commit) {
  // POSIX locks belong to the process, so local saves also need a queue.
  final next = _pending.then((_) async {
    // Locking the project itself would leave waiters on the old inode after rename.
    final file = File.fromUri(target.parent.uri.resolve('.open-ecad.lock'));
    final lock = await file.open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.blockingExclusive);
      await commit();
    } finally {
      try {
        await lock.close();
      } on FileSystemException {
        // A cleanup error cannot undo a committed save.
      }
    }
  });
  _pending = next.catchError((Object _) {});
  return next;
}
