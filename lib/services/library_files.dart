// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:file_selector/file_selector.dart';

import 'file_download.dart';

const blockExtension = 'oecadblock';
const blockParameterExample = r'${VOLTAGE}';

Future<String?> readLibrary(String label, String extension) async {
  final file = await openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        label: label,
        extensions: [extension],
        mimeTypes: ['application/json'],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > ProjectLimits.maxFileBytes) throw invalidPackage;
  return file.readAsString();
}

Future<String?> saveLibrary(String name, String extension, String content) {
  final bytes = Uint8List.fromList(utf8.encode(content));
  if (bytes.length > ProjectLimits.maxFileBytes) throw invalidPackage;
  final stem = name.replaceAll(RegExp(r'[^\p{L}\p{N}_-]+', unicode: true), '_');
  return saveFileBytes(
    bytes,
    fileName: '$stem.$extension',
    mimeType: 'application/json',
    extension: extension,
  );
}
