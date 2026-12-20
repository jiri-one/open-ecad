// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:convert';
import 'dart:io';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart';

import 'pdf_conversion.dart';

class PdfConversionException extends FormatException {
  PdfConversionException(String path, this.detail)
    : super(switch (RegExp(
        r'^import_pdf_code=(\w+)',
        multiLine: true,
      ).firstMatch(detail)?[1]) {
        'invalidPdf' => l10n.invalidPdf,
        'emptyPdf' => l10n.emptyPdf,
        'encryptedPdf' => l10n.encryptedPdf,
        _ => l10n.pdfConversionFailed,
      }, path);

  final String detail;
}

Future<PdfConversion> convertPdfToProject(
  String path, {
  @visibleForTesting Map<String, String>? environment,
}) async {
  final settings = environment ?? Platform.environment;
  final script = findPdfConverter(
    environment: settings,
    executable: Platform.resolvedExecutable,
    currentDirectory: Directory.current.path,
    development: !kReleaseMode,
  );
  if (script == null) {
    throw FormatException(l10n.pdfConverterIsNotInstalledSeeDocs);
  }
  final root = script.parent.parent;
  final localPython = File(
    '${root.path}/.venv-pdf/${Platform.isWindows ? 'Scripts/python.exe' : 'bin/python'}',
  );
  final python =
      settings['ECAD_PDF_PYTHON'] ??
      (localPython.existsSync()
          ? localPython.path
          : (Platform.isWindows ? 'python' : 'python3'));
  final temporary = await Directory.systemTemp.createTemp('open-ecad-pdf-');
  try {
    final output = File('${temporary.path}/import.oecad');
    final report = File('${temporary.path}/report.json');
    // UTF-8 mode keeps messages readable under legacy Windows code pages;
    // -I alone would ignore PYTHONUTF8.
    final process = await Process.start(python, [
      '-X',
      'utf8',
      '-I',
      script.path,
      path,
      output.path,
      '--report',
      report.path,
    ], runInShell: false);
    final stdoutDone = process.stdout.drain<void>();
    final stderrDone = converterErrorText(process.stderr);
    final exitCode = await process.exitCode.timeout(
      const Duration(minutes: 10),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        throw FormatException(l10n.pdfConversionTimedOut);
      },
    );
    await stdoutDone;
    final error = await stderrDone;
    if (exitCode != 0) {
      throw PdfConversionException(path, error);
    }
    if (!await output.exists() ||
        await output.length() > ProjectLimits.maxFileBytes) {
      throw FormatException(l10n.theConverterDidNotProduceAProject);
    }
    final metadata =
        jsonDecode(await report.readAsString()) as Map<String, dynamic>;
    final warnings =
        (metadata['warnings'] as List<dynamic>).map((dynamic value) {
          final warning = value as Map<String, dynamic>;
          if (warning['code'] == 'fontSubstitution') {
            return l10n.notoSansReplacesAFontFromThe;
          }
          final message = switch (warning['code']) {
            'strokeOnlyText' => l10n.pdfStrokeOnlyText,
            'verticalWriting' => l10n.pdfVerticalWriting,
            'bidiText' => l10n.pdfBidiText,
            'unmappedTextCharacters' => l10n.pdfUnmappedTextCharacters,
            'controlCharacters' => l10n.pdfControlCharacters,
            'nonBmpText' => l10n.pdfNonBmpText,
            'textSplit' => l10n.pdfTextSplit,
            'degenerateText' => l10n.pdfDegenerateText,
            'clipping' => l10n.pdfClipping,
            'transparencyGroups' => l10n.pdfTransparencyGroups,
            'mixedLineCaps' => l10n.pdfMixedLineCaps,
            'dashPhase' => l10n.pdfDashPhase,
            'dashInvalid' => l10n.pdfDashInvalid,
            'dashClamped' => l10n.pdfDashClamped,
            'strokeWidthClamped' => l10n.pdfStrokeWidthClamped,
            'pathSplit' => l10n.pdfPathSplit,
            'pathTooLong' => l10n.pdfPathTooLong,
            'coordinateOutOfRange' => l10n.pdfCoordinateOutOfRange,
            'fillStrokeSplit' => l10n.pdfFillStrokeSplit,
            'unsupportedPaint' => l10n.pdfUnsupportedPaint,
            'shadingResources' => l10n.pdfShadingResources,
            'imageMask' => l10n.pdfImageMask,
            'inlineImage' => l10n.pdfInlineImage,
            'imageUnreadable' => l10n.pdfImageUnreadable,
            'imageTooLarge' => l10n.pdfImageTooLarge,
            'imageSkewed' => l10n.pdfImageSkewed,
            'imageMirrored' => l10n.pdfImageMirrored,
            'imageMaskIgnored' => l10n.pdfImageMaskIgnored,
            'imageOrder' => l10n.pdfImageOrder,
            'layers' => l10n.pdfLayers,
            'pageRotation' => l10n.pdfPageRotation,
            'pymupdfVersion' => l10n.pdfPymupdfVersion,
            'mupdfWarnings' => l10n.pdfMupdfWarnings,
            'unsupportedOperations' => l10n.pdfUnsupportedOperations,
            _ => l10n.pdfWarning,
          };
          return '$message (${warning['count']})';
        }).toList();
    final typeNote = sheetTypeImportNote(metadata['sheetTypes']);
    return PdfConversion(
      await output.readAsString(),
      generatedPageNames:
          (metadata['generatedPageNames'] as List<dynamic>?)
              ?.whereType<int>()
              .toSet() ??
          const {},
      warnings: [...warnings, if (typeNote != null) typeNote],
    );
  } on ProcessException {
    throw FormatException(l10n.pythonIsUnavailableForPdfConversionSee);
  } finally {
    await temporary.delete(recursive: true);
  }
}

/// A configured path is used as given. Otherwise only the application's own
/// directory is trusted, plus the exact working directory of a development
/// run; parents of an unrelated working directory are never searched.
@visibleForTesting
File? findPdfConverter({
  required Map<String, String> environment,
  required String executable,
  required String currentDirectory,
  required bool development,
}) {
  final configured = environment['ECAD_PDF_IMPORTER'];
  if (configured != null) {
    final file = File(configured);
    return file.existsSync() ? file : null;
  }
  for (final directory in [
    File(executable).parent.path,
    if (development) currentDirectory,
  ]) {
    final script = File('$directory/scripts/import_pdf.py');
    if (script.existsSync()) return script;
  }
  return null;
}

/// The converter prints its own error last, after any library warnings, so
/// the tail is kept. Undecodable bytes must not hide that message.
@visibleForTesting
Future<String> converterErrorText(Stream<List<int>> stderr) async {
  const limit = 2000;
  var text = '';
  var truncated = false;
  await for (final chunk in stderr.transform(
    const Utf8Decoder(allowMalformed: true),
  )) {
    text += chunk;
    if (text.length > limit) {
      text = text.substring(text.length - limit);
      truncated = true;
    }
  }
  text = text.trim();
  return truncated ? '…$text' : text;
}
