// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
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

const _extendedPrefix = '\\\\?\\';
const _networkPrefix = '\\\\?\\UNC\\';

File projectFile(String path) =>
    Platform.isWindows
        ? File(windowsProjectPath(File(path).absolute.path))
        : File(path);

String projectDisplayPath(File file) {
  final path = file.path;
  if (!Platform.isWindows) return path;
  if (path.startsWith(_networkPrefix)) {
    return '\\\\' + path.substring(_networkPrefix.length);
  }
  return path.startsWith(_extendedPrefix)
      ? path.substring(_extendedPrefix.length)
      : path;
}

String windowsProjectPath(String absolute) {
  final path = absolute.replaceAll('/', '\\');
  final extended =
      path.startsWith(_extendedPrefix)
          ? path
          : path.startsWith('\\\\')
          ? _networkPrefix + path.substring(2)
          : _extendedPrefix + path;
  final network = extended.toUpperCase().startsWith(_networkPrefix);
  final root = network ? _networkPrefix : _extendedPrefix;
  final depth = network ? 2 : 1;
  final segments = <String>[];
  for (final part in extended.substring(root.length).split('\\')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (segments.length > depth) segments.removeLast();
    } else {
      segments.add(part);
    }
  }
  final normal = root + segments.join('\\');
  return segments.length == depth || path.endsWith('\\')
      ? normal + '\\'
      : normal;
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

String _nameDigest(String name) => sha256.convert(utf8.encode(name)).toString();

String projectLockName(String name, {required bool windows}) {
  final marker = '~$name.lock';
  if ((windows ? marker.length : utf8.encode(marker).length) <= 255) {
    return marker;
  }
  final key = windows || Platform.isMacOS ? name.toLowerCase() : name;
  return '~open-ecad-${_nameDigest(key)}.lock';
}

String _projectLockPath(File target) {
  final path = projectFile(target.path).absolute.path;
  final at = path.lastIndexOf(Platform.pathSeparator) + 1;
  final name = projectLockName(path.substring(at), windows: Platform.isWindows);
  return path.substring(0, at) + name;
}

Future<T> withStagedProjectFile<T>(
  File target, {
  required Future<T> Function(File temporary) prepare,
  required Future<void> Function(File temporary) commit,
}) async {
  final name = target.path.split(Platform.pathSeparator).last;
  final prefix = '.open-ecad-${_nameDigest(name)}-';
  final directory = await target.parent.createTemp(prefix);
  try {
    final temporary = projectFile(
      '${directory.path}${Platform.pathSeparator}project.tmp',
    );
    final result = await prepare(temporary);
    await withProjectFileLock(target, () async {
      await _discardAbandoned(directory, prefix);
      await commit(temporary);
    });
    return result;
  } finally {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Cleanup cannot undo a committed save.
    }
  }
}

Future<void> _discardAbandoned(Directory active, String prefix) async {
  final cutoff = DateTime.now().subtract(const Duration(hours: 1));
  final current = active.path.split(Platform.pathSeparator).last;
  try {
    await for (final entry in active.parent.list(followLinks: false)) {
      if (entry is! Directory) continue;
      final name = entry.path.split(Platform.pathSeparator).last;
      if (name == current ||
          name.length != current.length ||
          !name.startsWith(prefix)) {
        continue;
      }
      try {
        final contents = await entry.list(followLinks: false).take(2).toList();
        if (contents.isEmpty) {
          if (!(await entry.stat()).modified.isBefore(cutoff)) continue;
        } else {
          final file = contents.singleOrNull;
          if (file is! File ||
              !file.path.endsWith('${Platform.pathSeparator}project.tmp') ||
              !(await file.lastModified()).isBefore(cutoff)) {
            continue;
          }
          await file.delete();
        }
        await entry.delete();
      } on FileSystemException {
        // Another writer may already have removed its staging directory.
      }
    }
  } on FileSystemException {
    // Saving can be permitted even without permission to list the directory.
  }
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
