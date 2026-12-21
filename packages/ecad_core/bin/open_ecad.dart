// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/project_file_lock.dart';
import 'package:ecad_core/src/mcp/server.dart';

String get _usage => Msg.cliUsage(Languages.supported.join('|')).render();

Future<void> main(List<String> arguments) async {
  final env = Platform.environment;
  Languages.current = Languages.resolve(
    [
      env['LC_ALL'],
      env['LC_MESSAGES'],
      env['LANG'],
      Platform.localeName,
    ].whereType<String>().firstWhere((v) => v.isNotEmpty, orElse: () => 'en'),
  );
  final args = arguments.toList();
  void fail(EcadException error) {
    stderr.writeln(
      args.contains('--json')
          ? _terminalJson(jsonEncode(error.toJson()))
          : _plain('${error.code}: ${error.message}'),
    );
    exitCode = 2;
  }

  try {
    final index = args.indexOf('--lang');
    if (index >= 0) {
      if (index + 1 >= args.length ||
          !Languages.supported.contains(args[index + 1]) ||
          args.lastIndexOf('--lang') != index) {
        _usageError();
      }
      Languages.current = args[index + 1];
      args.removeRange(index, index + 2);
    }
    exitCode = await _run(args);
  } on EcadException catch (error) {
    if (error.code == 'invalid_usage' && !args.contains('--json')) {
      stderr.write(_usage);
      exitCode = 2;
      return;
    }
    fail(error);
  } on FormatException {
    fail(const EcadException(Msg.invalidJson, code: 'invalid_json'));
  } on FileSystemException catch (error) {
    final path = error.path;
    fail(
      EcadException(
        path == null ? Msg.fileError : Msg.fileErrorAt(path),
        code: 'file_error',
      ),
    );
  } on ProcessException {
    fail(const EcadException(Msg.fileError, code: 'file_error'));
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
      if (args.isEmpty) {
        await serveMcp(null);
        return 0;
      }
      if (args.length != 1 || args.single == '-') _usageError();
      await serveMcp(() async {
        if (await FileSystemEntity.type(projectFile(args.single).path) !=
            FileSystemEntityType.file) {
          throw EcadException(Msg.fileErrorAt(args.single), code: 'file_error');
        }
        return EcadProject.fromJson(await _readJson(args.single));
      });
      return 0;
    case 'sample':
      if (args.length > 1) _usageError();
      await _writeJson(
        DemoProject.create().toJson(),
        output: await _saveTarget(args.singleOrNull ?? '-'),
      );
      return 0;
    case 'validate':
      final jsonOutput = args.remove('--json');
      if (args.length != 1) _usageError();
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
              'scope': Msg.validationScope.render(),
              'diagnostics': diagnostics.map((d) => d.toJson()).toList(),
            }),
          ),
        );
      } else {
        stdout.writeln(
          _plain(
            Msg.projectSummary(
              project.name,
              project.pages.length,
              project.revision,
            ).render(),
          ),
        );
        for (final diagnostic in diagnostics) {
          stdout.writeln(
            _plain(
              '${switch (diagnostic.severity) {
                DiagnosticSeverity.info => Msg.info,
                DiagnosticSeverity.warning => Msg.warning,
                DiagnosticSeverity.error => Msg.error,
              }.render()}: ${diagnostic.message}',
            ),
          );
        }
        stdout.writeln(Msg.validationSummary(errors).render());
      }
      return errors == 0 ? 0 : 1;
    case 'report':
      final csv = args.remove('--csv');
      final bySheet = args.length == 3 && args[1] == '--sheet';
      if (!bySheet && args.length != 2) _usageError();
      final kind = bySheet ? null : BomReportKind.parseWiringReport(args.last);
      final project = EcadProject.fromJson(await _readJson(args.first));
      final ReportTable table =
          kind == null
              ? buildReport(
                project,
                project.sheetById(args.last) ?? (throw missingSheet(args.last)),
                forCsv: csv,
              )
              : buildWiringTable(project, kind);
      if (csv) {
        final output = reportCsv(table.columns, table.rows);
        stdout.add(
          utf8.encode(
            stdout.hasTerminal
                ? output.replaceAllMapped(
                  RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]'),
                  (match) => _plain(match[0]!),
                )
                : output,
          ),
        );
        return 0;
      }
      await _writeJson({
        'documentId': project.id,
        'revision': project.revision,
        ...table.header,
        'rows': table.rows.map((row) => row.toJson()).toList(),
      });
      return 0;
    case 'references':
      if (args.length != 2) _usageError();
      final project = EcadProject.fromJson(await _readJson(args.first));
      requireValidProject(project);
      await _writeJson({
        'revision': project.revision,
        'items': ProjectQueries(project).referenceRows(args.last).toList(),
      });
      return 0;
    case 'terminal-strips':
      if (args.length != 1) _usageError();
      final project = EcadProject.fromJson(await _readJson(args.single));
      requireValidProject(project);
      final index = TerminalStripIndex(project);
      final links = LinkReport(project);
      await _writeJson({
        'revision': project.revision,
        'bridges': links.bridges().toList(),
        'connectorPins': links.pins().toList(),
        'strips': [
          for (final row in index.layouts)
            {...row.summary, 'rows': row.rows.toList()},
        ],
      });
      return 0;
    case 'single-line':
      if (args.length != 1 &&
          !(args.length == 3 &&
              const {'--preview', '--diff', '--refresh'}.contains(args[1]))) {
        _usageError();
      }
      final project = EcadProject.fromJson(await _readJson(args.first));
      requireValidProject(project);
      final views = SingleLineIndex(project);
      final operation = args.elementAtOrNull(1);
      final comparison =
          operation == '--diff' || operation == '--refresh'
              ? views.compare(args.last)
              : null;
      final view = switch (operation) {
        '--preview' => views.preview(args.last),
        '--refresh' => comparison!.preview(),
        _ => null,
      };
      await _writeJson({
        'revision': project.revision,
        'wiringPriority': project.wiringPriority.name,
        'hasWiringOverlap': views.hasWiringOverlap,
        'views': views.rows,
        'differences': comparison?.differences ?? views.differences,
        if (comparison != null) ...{
          'sheetId': comparison.sheet.id,
          'lineSourceId': comparison.source.id,
          'canRefresh': comparison.canRefresh,
          'refreshCount': comparison.count,
          'issues': comparison.issues,
          if (comparison.problem case final e?) 'problem': e.toJson(),
        },
        if (view != null) ...{
          if (comparison == null) 'issues': view.issues,
          'transaction': {
            'expectedRevision': project.revision,
            'label': view.label.render(),
            'commands': view.commands,
          },
        },
      });
      return 0;
    case 'apply':
      int? expectedRevision;
      final expectedIndex = args.indexOf('--expected-revision');
      if (expectedIndex >= 0) {
        if (expectedIndex + 1 >= args.length) _usageError();
        expectedRevision = int.tryParse(args[expectedIndex + 1]);
        if (expectedRevision == null ||
            expectedRevision < 0 ||
            expectedRevision > ProjectLimits.maxRevision) {
          throw const EcadException(
            Msg.expectedRevisionMustBeANonnegativeInteger,
            code: 'invalid_command',
          );
        }
        args.removeRange(expectedIndex, expectedIndex + 2);
      }
      if (args.length < 2 ||
          args.length > 3 ||
          args.take(2).where((path) => path == '-').length > 1) {
        _usageError();
      }
      final (project, output) = await _applyInput(
        args.first,
        args.elementAtOrNull(2) ?? '-',
      );
      final payload = await _readJson(args[1]);
      String label = Msg.cliTransaction.render();
      Object? commandData = payload;
      if (payload is Map) {
        final envelope = jsonObject(
          payload,
          Msg.schemaTransaction,
          allowed: const {'commands', 'expectedRevision', 'label'},
        );
        commandData = envelope['commands'];
        label = jsonString(envelope, 'label', fallback: label, max: 200);
        if (envelope.containsKey('expectedRevision')) {
          final declaredRevision = jsonInteger(envelope, 'expectedRevision');
          if (expectedRevision != null &&
              expectedRevision != declaredRevision) {
            throw const EcadException(
              Msg.revisionArgumentConflictsWithTheTransactionEnvelope,
              code: 'stale_revision',
            );
          }
          expectedRevision = declaredRevision;
        }
      }
      final commands = decodeCommands(commandData);
      if (expectedRevision == null &&
          commands.any(
            (command) => switch (command) {
              BlockOperation() ||
              DefineBlock() ||
              LinkBlock() ||
              DetachBlock() ||
              DeleteBlock() ||
              InstallSymbol() ||
              MoveSymbol() ||
              MoveSymbolLibrary() ||
              RemoveSymbol() ||
              ReplaceSymbols() => true,
              AddDevice(:final device) ||
              UpdateDevice(:final device) => device.snapshot != null,
              UpdateDevices(:final devices) => devices.any(
                (d) => d.snapshot != null,
              ),
              AddSheet(:final sheet) || UpdateSheet(:final sheet) =>
                sheet.blocks.isNotEmpty ||
                    sheet.devices.any((d) => d.snapshot != null) ||
                    project.sheetById(sheet.id)?.blocks.isNotEmpty == true,
              AddSheetTemplate(:final template) =>
                template.content.blockDefinitions.isNotEmpty ||
                    template.content.customSymbols.isNotEmpty,
              _ => false,
            },
          )) {
        throw const EcadException(
          Msg.libraryRevisionRequired,
          code: 'missing_revision',
        );
      }
      final engine = ProjectEngine(project);
      engine.execute(
        commands,
        label: label,
        expectedRevision: expectedRevision,
      );
      await _writeJson(engine.project.toJson(), output: output);
      return 0;
    default:
      _usageError();
  }
}

Never _usageError() =>
    throw const EcadException(Msg.invalidUsage, code: 'invalid_usage');

Future<Object?> _readJson(String path) async =>
    decodeEcadJson(utf8.decode(await _readBytes(path)));

Future<Uint8List> _readBytes(String path) async {
  const tooLarge = EcadException(
    Msg.inputExceedsThe128MibFileLimit,
    code: 'limit_exceeded',
  );
  final file = path == '-' ? null : projectFile(path);
  if (file != null && await file.length() > ProjectLimits.maxFileBytes) {
    throw tooLarge;
  }
  final input = BytesBuilder(copy: false);
  final stream = file?.openRead() ?? stdin;
  await for (final chunk in stream) {
    if (input.length + chunk.length > ProjectLimits.maxFileBytes) {
      throw tooLarge;
    }
    input.add(chunk);
  }
  return input.takeBytes();
}

typedef _Output = ({String path, File file, Digest? digest});

Future<Uint8List?> _existing(File file) async {
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return null;
  if (type != FileSystemEntityType.file)
    throw FileSystemException(Msg.fileError.render(), file.path);
  return _readBytes(file.path);
}

Future<_Output?> _saveTarget(
  String path, {
  Map<String, Uint8List>? snapshots,
}) async {
  if (path == '-') return null;
  final file = await projectTarget(path);
  final bytes = await _existing(file);
  if (bytes != null) snapshots?[file.path] = bytes;
  return (
    path: path,
    file: file,
    digest: bytes == null ? null : sha256.convert(bytes),
  );
}

Future<(EcadProject, _Output?)> _applyInput(
  String input,
  String destination,
) async {
  // Reuse the exact bytes that supplied the fingerprint when reading in place.
  final snapshots = <String, Uint8List>{};
  final output = await _saveTarget(destination, snapshots: snapshots);
  final source = input == '-' ? input : (await projectTarget(input)).path;
  final bytes = snapshots[source] ?? await _readBytes(source);
  return (EcadProject.fromJson(decodeEcadJson(utf8.decode(bytes))), output);
}

Future<void> _requireUnchanged(_Output output) async {
  const conflict = EcadException(Msg.cliFileConflict, code: 'file_conflict');
  try {
    final before = output.file.statSync();
    final current = (await _saveTarget(output.path))!;
    // An external writer can replace the file while the checksum is computed.
    final after = output.file.statSync();
    if (current.digest != output.digest ||
        current.file.path != output.file.path ||
        before.type != after.type ||
        before.size != after.size ||
        before.modified != after.modified ||
        before.changed != after.changed ||
        (current.digest != null &&
            projectFile(
                  projectFile(output.path).resolveSymbolicLinksSync(),
                ).path !=
                output.file.path)) {
      throw conflict;
    }
  } on FileSystemException {
    throw conflict;
  } on EcadException {
    throw conflict;
  }
}

Future<void> _writeJson(Object? data, {_Output? output}) async {
  final json = jsonEncode(data);
  // Large drawings remain within the same input byte budget when saved.
  final encoded = utf8.encode(
    '${output == null ? _terminalJson(json) : json}\n',
  );
  if (encoded.length > ProjectLimits.maxFileBytes) {
    throw const EcadException(
      Msg.outputExceedsThe128MibFileLimit,
      code: 'limit_exceeded',
    );
  }
  if (output == null) {
    stdout.add(encoded);
    return;
  }
  final destination = output.file;
  final original = await destination.stat();
  await withStagedProjectFile(
    destination,
    prepare: (temporary) async {
      await temporary.writeAsBytes(encoded, flush: true);
      if (!Platform.isWindows && original.type == FileSystemEntityType.file) {
        final changed = await Process.run('/bin/chmod', [
          (original.mode & 0xfff).toRadixString(8),
          temporary.path,
        ]);
        if (changed.exitCode != 0) {
          throw FileSystemException(
            Msg.cannotPreserveFilePermissions.render(),
            output.path,
          );
        }
      }
    },
    commit: (temporary) async {
      await _requireUnchanged(output);
      temporary.renameSync(destination.path);
    },
  );
}
