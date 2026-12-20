// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as raster;

import 'file_download.dart';

typedef FrameFileReader = Future<String?> Function();
typedef FrameFileWriter =
    Future<String?> Function(
      String source,
      String name,
      bool Function() canCommit,
    );

class FrameTemplateFiles {
  const FrameTemplateFiles({
    this.read = _read,
    this.write = _write,
    this.readLogo = _readLogo,
  });

  final Future<Uint8List?> Function() readLogo;

  final FrameFileReader read;
  final FrameFileWriter write;
  static const maxBytes = 1024 * 1024;
  static XTypeGroup get fileType => XTypeGroup(
    label: l10n.openEcadFrameTemplate,
    extensions: ['oecadframe'],
    mimeTypes: ['application/json'],
  );

  static Future<Uint8List?> _readLogo() async {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: l10n.frameLogoType,
          extensions: ['png'],
          mimeTypes: ['image/png'],
        ),
      ],
    );
    if (file == null) return null;
    if (await file.length() > FrameLimits.logoBytes) {
      throw FormatException(l10n.frameLogoInvalid);
    }
    return file.readAsBytes();
  }

  static void _checkLogo(FrameLogo? logo) {
    if (logo == null) return;
    try {
      if (raster.decodePng(logo.bytes, frame: 0) != null) {
        return;
      }
    } on Object {
      throw FormatException(l10n.frameLogoInvalid);
    }
    throw FormatException(l10n.frameLogoInvalid);
  }

  Future<FrameLogo?> importLogo(
    RectMm box, {
    required bool Function() canCommit,
  }) async {
    final data = await readLogo();
    _check(canCommit);
    if (data == null) return null;
    if (data.length > FrameLimits.logoBytes) {
      throw FormatException(l10n.frameLogoInvalid);
    }
    try {
      final logo = FrameLogo(rectMm: box, imageData: base64Encode(data));
      _checkLogo(logo);
      return logo;
    } on EcadException {
      throw FormatException(l10n.frameLogoInvalid);
    }
  }

  Future<FrameTemplate?> importTemplate({
    required bool Function() canCommit,
  }) async {
    final source = await read();
    _check(canCommit);
    if (source == null) return null;
    if (utf8.encode(source).length > maxBytes) {
      throw FormatException(l10n.templateExceeds1Mib);
    }
    final template = FrameTemplateCodec.decode(source);
    _checkLogo(template.titleBlock.logo);
    return template.copyWith(id: newId('frame'));
  }

  Future<String?> exportTemplate(
    FrameTemplate template, {
    required bool Function() canCommit,
  }) async {
    final source = FrameTemplateCodec.encode(template);
    _check(canCommit);
    final name = template.name.replaceAll(
      RegExp(r'[^\p{L}\p{N}_-]+', unicode: true),
      '_',
    );
    return write(
      source,
      '${name.isEmpty ? l10n.frameFile : name}.oecadframe',
      canCommit,
    );
  }

  static void _check(bool Function() canCommit) {
    if (!canCommit()) {
      throw FormatException(l10n.projectChangedReopenSettings);
    }
  }

  static Future<String?> _read() async {
    final file = await openFile(acceptedTypeGroups: [fileType]);
    if (file == null) return null;
    if (await file.length() > maxBytes) {
      throw FormatException(l10n.templateExceeds1Mib);
    }
    return file.readAsString();
  }

  static Future<String?> _write(
    String source,
    String name,
    bool Function() canCommit,
  ) async {
    final bytes = Uint8List.fromList(utf8.encode(source));
    if (kIsWeb) {
      _check(canCommit);
      return saveFileBytes(
        bytes,
        fileName: name,
        mimeType: 'application/json',
        extension: 'oecadframe',
      );
    }
    final location = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: [fileType],
    );
    _check(canCommit);
    if (location == null) return null;
    await XFile.fromData(
      bytes,
      mimeType: 'application/json',
      name: name,
    ).saveTo(location.path);
    return location.path;
  }
}
