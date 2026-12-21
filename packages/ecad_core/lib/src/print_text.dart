// SPDX-License-Identifier: GPL-3.0-or-later
import 'pdf_glyphs.g.dart';

final _invalidXmlCharacter = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]',
  unicode: true,
);
final _format = RegExp(
  r'[\p{Cf}\p{Default_Ignorable_Code_Point}]',
  unicode: true,
);
final _variation = RegExp(r'[\ufe00-\ufe0f\u{e0100}-\u{e01ef}]', unicode: true);
final printWarnings = RegExp(
  '${_format.pattern}|${unsupportedPdfGlyph.pattern}',
  unicode: true,
);

bool omitPrintCharacter(Match match) =>
    _format.hasMatch(match[0]!) &&
    (!_variation.hasMatch(match[0]!) ||
        match.start > 0 && !'\n\r'.contains(match.input[match.start - 1]));

String visibleDrawingText(String text) => text
    .replaceAll(_invalidXmlCharacter, '\ufffd')
    .replaceAllMapped(
      _format,
      (match) => omitPrintCharacter(match) ? '' : '\ufffd',
    );

String printedText(String text) =>
    visibleDrawingText(text).replaceAll(unsupportedPdfGlyph, '\ufffd');
