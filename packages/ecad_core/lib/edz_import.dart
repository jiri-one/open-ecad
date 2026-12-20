// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

part 'src/edz_package.dart';

final class EdzImportException implements Exception {
  const EdzImportException(this.code);

  final String code;

  @override
  String toString() => 'EdzImportException($code)';
}

final class EdzImporter {
  const EdzImporter({
    this.executable,
    this.timeout = const Duration(seconds: 35),
  });

  final File? executable;
  final Duration timeout;

  static File? findExecutable() {
    final name = Platform.isWindows ? 'oecad-import.exe' : 'oecad-import';
    final bundled = File.fromUri(
      File(Platform.resolvedExecutable).parent.uri.resolve(name),
    );
    if (bundled.existsSync()) return bundled;

    // A project opened from an arbitrary working directory must never supply code.
    final Uri? source;
    try {
      source = Isolate.resolvePackageUriSync(
        Uri.parse('package:ecad_core/edz_import.dart'),
      );
    } on UnsupportedError {
      return null;
    }
    if (source == null || !source.isScheme('file')) return null;
    final target = source.resolve('../../../native/import/target/');
    for (final profile in ['debug', 'release']) {
      final file = File.fromUri(target.resolve('$profile/$name'));
      if (file.existsSync()) return file;
    }
    return null;
  }

  Future<EdzPackage> read(File file) async {
    final binary = executable ?? findExecutable();
    if (binary == null) throw const EdzImportException('unavailable');
    final Process process;
    try {
      process = await Process.start(binary.absolute.path, [
        'edz',
        file.absolute.path,
      ]);
    } on ProcessException {
      throw const EdzImportException('unavailable');
    }
    final bytes = BytesBuilder(copy: false);
    final stdout = process.stdout.forEach((chunk) {
      if (bytes.length + chunk.length > 32 << 20) {
        process.kill(ProcessSignal.sigkill);
        throw const EdzImportException('limit_exceeded');
      }
      bytes.add(chunk);
    });
    try {
      await Future.wait<void>([
        stdout,
        process.stderr.drain<void>(),
        process.exitCode.then<void>((_) {}),
      ]).timeout(timeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      throw const EdzImportException('timeout');
    } on IOException {
      process.kill(ProcessSignal.sigkill);
      throw const EdzImportException('process_failed');
    }
    final status = await process.exitCode;
    final output = bytes.takeBytes();
    return _decodeAsync(output, status);
  }
}

// Keep the process and its streams out of the isolate closure.
Future<EdzPackage> _decodeAsync(Uint8List output, int status) =>
    Isolate.run(() => _decode(output, status));

EdzPackage _decode(Uint8List output, int status) {
  try {
    final json = jsonDecode(utf8.decode(output)) as _Json;
    if (json['version'] != 1) {
      throw const EdzImportException('unsupported_version');
    }
    if (status != 0) {
      throw EdzImportException(json['code'] as String);
    }
    if (json.containsKey('code')) {
      throw const EdzImportException('invalid_response');
    }
    return EdzPackage._(json);
  } on EdzImportException {
    rethrow;
  } catch (_) {
    throw EdzImportException(
      status == 0 ? 'invalid_response' : 'process_failed',
    );
  }
}
