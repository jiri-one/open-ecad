// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'project_storage_native.dart'
    if (dart.library.js_interop) 'project_storage_browser.dart'
    as platform;

export 'project_storage_native.dart'
    if (dart.library.js_interop) 'project_storage_browser.dart'
    show WorkingCopyGuard;

abstract class ProjectStorage {
  Future<void> write(
    String id,
    String source, {
    required String? expectedToken,
    Uint8List? bytes,
  });
  Future<String?> read(String id);
  Future<String?> readHeader(String id);
  Future<List<String>> list();
  Future<void> remove(String id, {required String? expectedToken});
}

ProjectStorage createProjectStorage() => platform.createProjectStorage();

class ProjectStorageConflict implements Exception {
  const ProjectStorageConflict(this.id);
  final String id;

  @override
  String toString() => l10n.projectChangedInAnotherWindowContinueIn;
}

void validateProjectStorageId(String id) {
  if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id) || id == 'index') {
    throw LocalizedFormatException(() => l10n.invalidProjectIdentifier);
  }
}

const projectStorageHeaderEnd = ',"project":';

String projectStorageHeader(String source) {
  final end = source.indexOf('\n');
  if (end >= 0) {
    final firstLine = source.substring(0, end);
    if (firstLine.endsWith(projectStorageHeaderEnd)) return firstLine;
  }
  return source;
}

Map<String, dynamic> projectStorageMetadata(String source) {
  var header = projectStorageHeader(source);
  if (header.endsWith(projectStorageHeaderEnd)) {
    header =
        '${header.substring(0, header.length - projectStorageHeaderEnd.length)}}';
  }
  final record = jsonDecode(header);
  if (record is! Map<String, dynamic>) {
    throw LocalizedFormatException(() => l10n.localProjectIsDamaged);
  }
  return record;
}

String? projectStorageToken(String? source) {
  if (source == null) return null;
  final token = projectStorageMetadata(source)['storageToken'];
  if (token != null && (token is! String || token.isEmpty)) {
    throw LocalizedFormatException(() => l10n.invalidLocalProjectVersion);
  }
  return token as String?;
}
