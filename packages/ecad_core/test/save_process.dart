// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';

String longestProjectName() {
  final pair = Platform.isWindows ? '\u{1D7D8}' : 'λ';
  return '${pair * 124}z.oecad';
}

Future<Process> pauseAtRename(
  Directory folder,
  File target,
  String executable,
) async {
  final package =
      Directory('packages/ecad_core').existsSync()
          ? Directory('packages/ecad_core').absolute
          : Directory.current;
  final commands = File('${folder.path}/paused.json');
  await commands.writeAsString(jsonEncode([const RenameProject('Paused')]));
  final relative = target.path.split(Platform.pathSeparator).last;
  final output = Platform.isWindows ? './$relative' : './alias.oecad';
  if (!Platform.isWindows) {
    Link('${folder.path}/alias.oecad').createSync(relative);
  }
  final process = await Process.start(
    executable,
    [
      '--packages=${Directory.current.path}/.dart_tool/package_config.json',
      '${package.path}/test/paused_cli.dart',
      'apply',
      relative,
      commands.path,
      output,
    ],
    workingDirectory: folder.path,
    environment: {
      for (final name in [
        'XDG_RUNTIME_DIR',
        'XDG_CACHE_HOME',
        'HOME',
        'LOCALAPPDATA',
      ])
        name: '${folder.path}/other-user',
    },
  );
  try {
    final ready = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 45));
    if (ready != 'ready') throw StateError(ready);
    return process;
  } on Object {
    process.kill();
    throw StateError(await process.stderr.transform(utf8.decoder).join());
  }
}

Future<void> finishRename(Process process) async {
  process.stdin.add([1]);
  await process.stdin.close();
  final errors = process.stderr.transform(utf8.decoder).join();
  if (await process.exitCode != 0) throw StateError(await errors);
}

Future<void> waitForBothWriters(Directory folder) async {
  int staged() =>
      folder
          .listSync()
          .whereType<Directory>()
          .where(
            (d) => d.path
                .split(Platform.pathSeparator)
                .last
                .startsWith('.open-ecad-'),
          )
          .length;
  final clock = Stopwatch()..start();
  while (staged() < 2 && clock.elapsed < const Duration(seconds: 3)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  await Future<void>.delayed(const Duration(milliseconds: 120));
  if (staged() != 2) throw StateError('Expected two staged files');
}
