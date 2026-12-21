// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/project_file_lock.dart';
import 'package:file_selector/file_selector.dart';

import 'project_file_types.dart';

List<XTypeGroup> get _projectTypes => [
  XTypeGroup(label: l10n.openEcadProject, extensions: ['oecad', 'json']),
];

Future<String?> _pickOpen() async =>
    (await openFile(acceptedTypeGroups: _projectTypes))?.path;

Future<String?> _pickSave(String name, String? currentPath) async =>
    (await getSaveLocation(
      suggestedName:
          currentPath == null
              ? name
              : currentPath.split(Platform.pathSeparator).last,
      initialDirectory:
          currentPath == null ? null : projectFile(currentPath).parent.path,
      acceptedTypeGroups: [
        XTypeGroup(label: l10n.openEcadProject, extensions: ['oecad']),
      ],
    ))?.path;

class PlatformProjectFiles implements ProjectFiles {
  PlatformProjectFiles({
    Future<String?> Function()? selectOpen,
    Future<String?> Function(String, String?)? selectSave,
  }) : _selectOpen = selectOpen ?? _pickOpen,
       _selectSave = selectSave ?? _pickSave;

  final Future<String?> Function() _selectOpen;
  final Future<String?> Function(String, String?) _selectSave;

  @override
  Future<ProjectFileData?> pick() async {
    final path = await _selectOpen();
    return path == null ? null : readPath(path);
  }

  @override
  Future<ProjectFileData> readPath(String path) async {
    final File file;
    try {
      file = projectFile(await projectFile(path).resolveSymbolicLinks());
    } on FileSystemException catch (error) {
      throw FileSystemException(error.message, path, error.osError);
    }
    final (bytes, version) = await _read(file);
    return ProjectFileData(
      bytes,
      origin: DocumentFileHandle(
        path: projectDisplayPath(file),
        version: version,
      ),
      name: file.path.split(Platform.pathSeparator).last,
    );
  }

  @override
  Future<SavedProjectFile?> save(
    Uint8List bytes, {
    required String suggestedName,
    required bool Function() canCommit,
    DocumentFileHandle? target,
    DocumentFileHandle? currentFile,
    Iterable<String> Function()? protectedPaths,
  }) async {
    void checkCurrent() {
      if (!canCommit()) throw const DocumentOperationSuperseded();
    }

    checkCurrent();
    final selected =
        target?.path ?? await _selectSave(suggestedName, currentFile?.path);
    checkCurrent();
    if (selected == null) return null;
    final file = await projectTarget(selected);
    final path = file.path;
    bool samePath(String other) =>
        Platform.isWindows
            ? projectFile(other).path.toLowerCase() == path.toLowerCase()
            : other == path;
    void checkDestination() {
      if ((protectedPaths?.call() ?? const <String>[]).any(samePath)) {
        throw LocalizedStateError(() => l10n.thisFileBelongsToAnOpenProject);
      }
    }

    checkDestination();
    final known =
        target ??
        (currentFile != null && samePath(currentFile.path)
            ? currentFile
            : null);
    final expected = known?.version ?? await _version(file);
    if (known != null && !samePath(known.path)) {
      throw ProjectFileConflict(known.path);
    }
    checkCurrent();
    final directory = await file.parent.createTemp('.open-ecad-');
    try {
      final temporary = projectFile(
        '${directory.path}${Platform.pathSeparator}project.tmp',
      );
      await temporary.writeAsBytes(bytes, flush: true);
      if (!Platform.isWindows) {
        final original = await file.stat();
        if (original.type == FileSystemEntityType.file) {
          // Rename replaces the inode, so the staging file needs its mode first.
          final mode = (original.mode & 0xfff).toRadixString(8);
          final changed = await Process.run('/bin/chmod', [
            mode,
            temporary.path,
          ]);
          if (changed.exitCode != 0) {
            throw FileSystemException(
              l10n.cannotPreserveFilePermissions(changed.stderr),
              path,
            );
          }
        }
      }
      final stat = await temporary.stat();
      final writtenVersion = await computeLocalized(_tokenData, (
        size: stat.size,
        modified: stat.modified.microsecondsSinceEpoch,
        bytes: bytes,
      ));
      await withProjectFileLock(file, () async {
        if (!samePath((await projectTarget(selected)).path) ||
            await _version(file) != expected) {
          throw ProjectFileConflict(path);
        }
        checkCurrent();
        checkDestination();
        // Keep document replacement and the OS commit in the same event-loop turn.
        temporary.renameSync(path);
      });
      return SavedProjectFile(
        origin: DocumentFileHandle(
          path: projectDisplayPath(file),
          version: writtenVersion,
        ),
        name: file.path.split(Platform.pathSeparator).last,
      );
    } finally {
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        // Cleanup must not turn a committed save into an apparent failure.
      }
    }
  }
}

Future<String?> _version(File file) async {
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return null;
  if (type != FileSystemEntityType.file) throw ProjectFileConflict(file.path);
  return (await _read(file)).$2;
}

Future<(Uint8List, String)> _read(File file) =>
    computeLocalized(_readPath, file.path);

(Uint8List, String) _readPath(String path) {
  final file = projectFile(path);
  final before = file.statSync();
  if (before.size > ProjectLimits.maxFileBytes) {
    throw LocalizedFormatException(() => l10n.projectExceedsThe128MibLimit);
  }
  final bytes = file.readAsBytesSync();
  final after = file.statSync();
  if (after.type != FileSystemEntityType.file ||
      before.size != after.size ||
      before.modified != after.modified ||
      before.changed != after.changed ||
      bytes.length != after.size) {
    throw ProjectFileConflict(file.path);
  }
  return (bytes, _token(after, bytes));
}

String _token(FileStat stat, Uint8List bytes) => _tokenData((
  size: stat.size,
  modified: stat.modified.microsecondsSinceEpoch,
  bytes: bytes,
));

String _tokenData(({int size, int modified, Uint8List bytes}) data) =>
    '${data.size}:${data.modified}:${sha256.convert(data.bytes)}';
