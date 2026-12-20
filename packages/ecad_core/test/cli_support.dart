// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:io';

// Compiles bin/open_ecad.dart once into a native executable so CLI tests avoid
// recompiling or JIT-warming the program on every process invocation.
class CompiledCli {
  Directory? _directory;
  File? _executable;

  Future<void> compile() async {
    if (_executable != null) return;
    final directory = await Directory.systemTemp.createTemp('ecad_cli_');
    final source = File.fromUri(
      Directory.current.uri.resolve('bin/open_ecad.dart'),
    );
    final executable = File.fromUri(
      directory.uri.resolve(Platform.isWindows ? 'open_ecad.exe' : 'open_ecad'),
    );
    final args = ['compile', 'exe', source.path, '-o', executable.path];
    try {
      final result = await Process.run(Platform.resolvedExecutable, args);
      if (result.exitCode != 0) {
        throw ProcessException(
          Platform.resolvedExecutable,
          args,
          '${result.stdout}${result.stderr}',
          result.exitCode,
        );
      }
      _directory = directory;
      _executable = executable;
    } on Object {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  File get _requireExecutable {
    final executable = _executable;
    if (executable == null) {
      throw StateError('CompiledCli.compile() must complete before running.');
    }
    return executable;
  }

  Future<ProcessResult> run(
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) => Process.run(
    _requireExecutable.path,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
  );

  Future<Process> start(
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) => Process.start(
    _requireExecutable.path,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
  );

  Future<void> dispose() async {
    final directory = _directory;
    _directory = null;
    _executable = null;
    if (directory == null || !directory.existsSync()) return;
    for (var attempt = 0; ; attempt++) {
      try {
        await directory.delete(recursive: true);
        return;
      } on FileSystemException {
        // Windows can briefly keep a newly exited executable mapped.
        if (!Platform.isWindows || attempt >= 5) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 50 * (attempt + 1)));
      }
    }
  }
}
