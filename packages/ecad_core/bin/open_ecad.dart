// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/src/mcp/server.dart';

const _usage = '''Open ECAD — portable project tools

Usage:
  dart run ecad_core:open_ecad mcp project.oecad
  dart run ecad_core:open_ecad sample [output.ecad.json|-]
  dart run ecad_core:open_ecad validate project.ecad.json [--json]
  dart run ecad_core:open_ecad apply project.ecad.json commands.json [output.ecad.json|-]
      [--expected-revision N]

MCP serves one read-only project file over stdio.
For other commands, use - to read one input from stdin or write output to stdout.
Apply accepts a command array or {"commands": [...], "expectedRevision": N, "label": "..."}.
All commands are applied atomically with the same engine as the editor.
Validation checks document integrity, not electrical safety or compliance.
Exit codes: 0 success (warnings allowed), 1 validation errors, 2 invalid input.
''';

Future<void> main(List<String> arguments) async {
  try {
    exitCode = await _run(arguments);
  } on EcadException catch (error) {
    stderr.writeln(_plain('${error.code}: ${error.message}'));
    exitCode = 2;
  } on FormatException catch (error) {
    stderr.writeln(_plain('invalid_json: ${error.message}'));
    exitCode = 2;
  } on FileSystemException catch (error) {
    stderr.writeln(
      _plain(
        'file_error: ${error.message}${error.path == null ? '' : ' (${error.path})'}',
      ),
    );
    exitCode = 2;
  } on ProcessException catch (error) {
    stderr.writeln(_plain('file_error: ${error.message}'));
    exitCode = 2;
  }
}

/// Messages quote names and IDs from untrusted files. Raw control characters
/// could retitle, recolor or clear the terminal, or forge output lines.
String _plain(String text) => text.replaceAllMapped(
  RegExp(r'[\x00-\x1f\x7f-\x9f]'),
  (match) => '\\x${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(2, '0')}',
);

/// JSON escapes C0 controls only; some terminals also act on DEL and C1.
String _terminalJson(String json) => json.replaceAllMapped(
  RegExp(r'[\x7f-\x9f]'),
  (match) => '\\u00${match[0]!.codeUnitAt(0).toRadixString(16)}',
);

Future<int> _run(List<String> arguments) async {
  if (arguments.isEmpty ||
      const {'--help', '-h', 'help'}.contains(arguments.first)) {
    stdout.write(_usage);
    return 0;
  }
  final args = arguments.skip(1).toList();
  switch (arguments.first) {
    case 'mcp':
      if (args.length != 1 || args.single == '-') return _usageError();
      await serveMcp(() async {
        if (await FileSystemEntity.type(args.single) !=
            FileSystemEntityType.file) {
          throw FileSystemException('Expected a project file', args.single);
        }
        return EcadProject.fromJson(await _readJson(args.single));
      });
      return 0;
    case 'sample':
      if (args.length > 1) return _usageError();
      await _writeJson(
        args.isEmpty ? '-' : args.single,
        DemoProject.create().toJson(),
      );
      return 0;
    case 'validate':
      final jsonOutput = args.remove('--json');
      if (args.length != 1) return _usageError();
      final project = EcadProject.fromJson(await _readJson(args.single));
      final diagnostics = validateProject(project);
      final errors =
          diagnostics
              .where((d) => d.severity == DiagnosticSeverity.error)
              .length;
      if (jsonOutput) {
        stdout.writeln(
          _terminalJson(
            const JsonEncoder.withIndent('  ').convert({
              'valid': errors == 0,
              'revision': project.revision,
              'scope':
                  'Document integrity and connectivity; not electrical safety or compliance.',
              'diagnostics': diagnostics.map((d) => d.toJson()).toList(),
            }),
          ),
        );
      } else {
        stdout.writeln(
          _plain(
            '${project.name}: ${project.pages.length} sheets, revision ${project.revision}',
          ),
        );
        for (final diagnostic in diagnostics) {
          stdout.writeln(
            _plain('${diagnostic.severity.name}: ${diagnostic.message}'),
          );
        }
        stdout.writeln(
          '$errors structural errors. Validation does not certify electrical safety or compliance.',
        );
      }
      return errors == 0 ? 0 : 1;
    case 'apply':
      int? expectedRevision;
      final expectedIndex = args.indexOf('--expected-revision');
      if (expectedIndex >= 0) {
        if (expectedIndex + 1 >= args.length) return _usageError();
        expectedRevision = int.tryParse(args[expectedIndex + 1]);
        if (expectedRevision == null ||
            expectedRevision < 0 ||
            expectedRevision > ProjectLimits.maxRevision) {
          throw const EcadException(
            'Expected revision must be a nonnegative integer.',
            code: 'invalid_command',
          );
        }
        args.removeRange(expectedIndex, expectedIndex + 2);
      }
      if (args.length < 2 ||
          args.length > 3 ||
          args.take(2).where((path) => path == '-').length > 1) {
        return _usageError();
      }
      final project = EcadProject.fromJson(await _readJson(args[0]));
      final payload = await _readJson(args[1]);
      String label = 'CLI transaction';
      Object? commandData = payload;
      if (payload is Map) {
        final envelope = jsonObject(
          payload,
          'transaction',
          allowed: const {'commands', 'expectedRevision', 'label'},
        );
        commandData = envelope['commands'];
        label = jsonString(envelope, 'label', fallback: label, max: 200);
        if (envelope.containsKey('expectedRevision')) {
          final declaredRevision = jsonInteger(envelope, 'expectedRevision');
          if (expectedRevision != null &&
              expectedRevision != declaredRevision) {
            throw const EcadException(
              'Revision argument conflicts with the transaction envelope.',
              code: 'stale_revision',
            );
          }
          expectedRevision = declaredRevision;
        }
      }
      final engine = ProjectEngine(project);
      engine.execute(
        decodeCommands(commandData),
        label: label,
        expectedRevision: expectedRevision,
      );
      await _writeJson(
        args.length == 3 ? args[2] : '-',
        engine.project.toJson(),
      );
      return 0;
    default:
      return _usageError();
  }
}

int _usageError() {
  stderr.write(_usage);
  return 2;
}

Future<Object?> _readJson(String path) async {
  const tooLarge = EcadException(
    'Input exceeds the 128 MiB file limit.',
    code: 'limit_exceeded',
  );
  if (path != '-' && await File(path).length() > ProjectLimits.maxFileBytes) {
    throw tooLarge;
  }
  final input = BytesBuilder(copy: false);
  final stream = path == '-' ? stdin : File(path).openRead();
  await for (final chunk in stream) {
    if (input.length + chunk.length > ProjectLimits.maxFileBytes) {
      throw tooLarge;
    }
    input.add(chunk);
  }
  return jsonDecode(utf8.decode(input.takeBytes()));
}

Future<void> _writeJson(String path, Object? data) async {
  final json = jsonEncode(data);
  // Large drawings remain within the same input byte budget when saved.
  final encoded = utf8.encode('${path == '-' ? _terminalJson(json) : json}\n');
  if (encoded.length > ProjectLimits.maxFileBytes) {
    throw const EcadException(
      'Output exceeds the 128 MiB file limit.',
      code: 'limit_exceeded',
    );
  }
  if (path == '-') {
    stdout.add(encoded);
    return;
  }
  final destination = await _saveTarget(path);
  final original = await destination.stat();
  final staging = await destination.parent.createTemp('.open-ecad-');
  try {
    final temporary = File('${staging.path}/project.tmp');
    await temporary.writeAsBytes(encoded, flush: true);
    if (!Platform.isWindows && original.type == FileSystemEntityType.file) {
      final changed = await Process.run('/bin/chmod', [
        (original.mode & 0xfff).toRadixString(8),
        temporary.path,
      ]);
      if (changed.exitCode != 0) {
        throw FileSystemException('Cannot preserve file permissions', path);
      }
    }
    await temporary.rename(destination.path);
  } finally {
    try {
      await staging.delete(recursive: true);
    } on FileSystemException {
      // Cleanup cannot undo a committed save.
    }
  }
}

/// Renaming over a symbolic link would replace the link and leave its target
/// unchanged, so the target is replaced instead, in its own directory.
Future<File> _saveTarget(String path) async {
  final file = File(path).absolute;
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type != FileSystemEntityType.link) return file;
  // Creating a missing target through a dangling link could write anywhere.
  if (!await file.exists()) {
    throw FileSystemException(
      'Output is a symbolic link without an existing target file',
      path,
    );
  }
  return File(await file.resolveSymbolicLinks());
}
