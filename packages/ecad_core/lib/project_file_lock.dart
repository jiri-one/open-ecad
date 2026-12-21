// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'src/model.dart';

part 'src/project_lock_posix.dart';
part 'src/project_lock_windows.dart';

const _retry = Duration(milliseconds: 50);
const _timeout = Duration(seconds: 5);
const _unavailable = EcadException(
  Msg.fileLockUnavailable,
  code: 'file_lock_unavailable',
);
const _expired = EcadException(Msg.fileLockTimeout, code: 'file_lock_timeout');

File projectFile(String path) =>
    Platform.isWindows
        ? File(windowsProjectPath(File(path).absolute.path))
        : File(path);

String projectDisplayPath(File file) {
  final path = file.path;
  if (!Platform.isWindows) return path;
  const unc = '\\\\?\\UNC\\';
  if (path.startsWith(unc)) return '\\\\' + path.substring(unc.length);
  return path.startsWith('\\\\?\\') ? path.substring(4) : path;
}

String windowsProjectPath(String absolute) {
  const prefix = '\\\\?\\';
  final path = absolute.replaceAll('/', '\\');
  if (path.startsWith(prefix)) return path;
  final normal = Uri.file(
    path,
    windows: true,
  ).normalizePath().toFilePath(windows: true);
  return normal.startsWith('\\\\')
      ? '${prefix}UNC${normal.substring(1)}'
      : '$prefix$normal';
}

Future<File> projectTarget(String path) async {
  final file = projectFile(path).absolute;
  if (await file.exists())
    return projectFile(await file.resolveSymbolicLinks());
  if (await FileSystemEntity.type(file.path, followLinks: false) ==
      FileSystemEntityType.link) {
    throw FileSystemException(
      Msg.outputIsASymbolicLinkWithoutAn.render(),
      path,
    );
  }
  final parent = await file.parent.resolveSymbolicLinks();
  final name = file.path.split(Platform.pathSeparator).last;
  final separator =
      parent.endsWith(Platform.pathSeparator) ? '' : Platform.pathSeparator;
  return projectFile('$parent$separator$name');
}

String _projectLockPath(File target) {
  final path = projectFile(target.path).absolute.path;
  final at = path.lastIndexOf(Platform.pathSeparator) + 1;
  return '${path.substring(0, at)}~${path.substring(at)}.lock';
}

Future<void> withProjectFileLock(
  File canonicalTarget,
  Future<void> Function() commit,
) async {
  final path = _projectLockPath(canonicalTarget);
  final acquiring = _acquire(path);
  final handle = await acquiring.timeout(
    _timeout,
    onTimeout: () {
      // A slow filesystem may still return a handle after the caller has given up.
      unawaited(
        acquiring.then((h) => _release(path, h), onError: (Object _) {}),
      );
      throw _expired;
    },
  );
  try {
    await commit();
  } finally {
    await _release(path, handle);
  }
}

Future<int> _acquire(String path) => Isolate.run(() {
  final clock = Stopwatch()..start();
  while (clock.elapsed < _timeout) {
    try {
      final handle = Platform.isWindows ? _openWindows(path) : _openPosix(path);
      if (handle != null) return handle;
    } on FileSystemException {
      throw _unavailable;
    } on ArgumentError {
      // A platform without the native locking API cannot safely replace a file.
      throw _unavailable;
    }
    sleep(_retry);
  }
  throw _expired;
});

Future<void> _release(String path, int handle) => Isolate.run(() {
  if (Platform.isWindows) {
    _closeWindows(handle);
  } else {
    _closePosix(path, handle);
  }
});
