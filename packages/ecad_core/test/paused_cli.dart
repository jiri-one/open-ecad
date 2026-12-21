// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import '../bin/open_ecad.dart' as cli;

Future<void> main(List<String> args) => IOOverrides.runZoned(
  () => cli.main(args),
  createFile: (path) {
    final file = Zone.root.run(() => File(path));
    return path.endsWith('${Platform.pathSeparator}project.tmp')
        ? _PausedFile(file)
        : file;
  },
);

class _PausedFile implements File {
  _PausedFile(this.file);
  final File file;

  @override
  String get path => file.path;
  @override
  File get absolute => this;
  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => file.writeAsBytes(bytes, mode: mode, flush: flush);
  @override
  File renameSync(String newPath) {
    stdout.writeln('ready');
    if (stdin.readByteSync() != 1) throw StateError('Save cancelled');
    return file.renameSync(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
