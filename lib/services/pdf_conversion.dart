// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';

class PdfConversion {
  const PdfConversion(
    this.projectJson, {
    this.warningMessages = const [],
    this.generatedPageNames = const {},
  });
  final Set<int> generatedPageNames;
  final String projectJson;
  final List<LocalizedText> warningMessages;
  List<String> get warnings => [for (final render in warningMessages) render()];
}

LocalizedText pdfWarning(String code, int count) => () {
  if (code == 'fontSubstitution') {
    return l10n.notoSansReplacesAFontFromThe;
  }
  final message = switch (code) {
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
  return '$message ($count)';
};

LocalizedText? sheetTypeImportNote(Object? summary) {
  if (summary is! Map || summary['classified'] is! Map) return null;
  final classified = (summary['classified'] as Map).values
      .whereType<int>()
      .fold<int>(0, (total, count) => total + count);
  final unclassified = summary['unclassified'];
  if (classified == 0 || unclassified is! int) return null;
  return () => l10n.inferredSheetTypes(
    classified,
    classified + unclassified,
    SheetType.multiLine.label.toLowerCase(),
  );
}
