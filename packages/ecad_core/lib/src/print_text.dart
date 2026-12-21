// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:characters/characters.dart';
import 'package:unorm_dart/unorm_dart.dart' show nfc;

import 'pdf_glyphs.g.dart';

final drawingLineBreak = RegExp(r'\r\n|[\r\n\u2028\u2029]');
final _invalidXmlCharacter = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]',
  unicode: true,
);
final _format = RegExp(
  r'[\p{Cf}\p{Default_Ignorable_Code_Point}]',
  unicode: true,
);
final _variation = RegExp(r'[\ufe00-\ufe0f\u{e0100}-\u{e01ef}]', unicode: true);
final _unsafe = RegExp(
  '${_format.pattern}|${_invalidXmlCharacter.pattern}',
  unicode: true,
);
final printWarnings = RegExp(
  '${_unsafe.pattern}|${unsupportedPdfGlyph.pattern}|'
  r'\p{M}',
  unicode: true,
);

bool _omit(Match match) =>
    _format.hasMatch(match[0]!) &&
    (!_variation.hasMatch(match[0]!) ||
        match.start > 0 &&
            !'\n\r\u2028\u2029'.contains(match.input[match.start - 1]));

String visibleDrawingText(String text) =>
    text.replaceAllMapped(_unsafe, (match) => _omit(match) ? '' : '\ufffd');

class PrintCluster {
  const PrintCluster._(this.source, this.text);
  final String source;
  final String text;
  String get base => String.fromCharCode(text.runes.first);
  bool get composite => text.runes.singleOrNull == null;
}

String _drawingForm(String source) {
  if (source == '\r\n') return '\n';
  if (source.length == 1 && source.codeUnitAt(0) < 0x300) return source;
  final normalized = nfc(source);
  return normalized.runes.singleOrNull != null &&
          !unsupportedPdfGlyph.hasMatch(normalized)
      ? normalized
      : source;
}

Iterable<PrintCluster> printClusters(String text) sync* {
  for (final source in visibleDrawingText(text).characters) {
    final form = _drawingForm(source);
    if (!unsupportedPdfGlyph.hasMatch(form)) {
      yield PrintCluster._(source, form);
      continue;
    }
    // Replacement can turn one grapheme into several line-breaking units.
    final original = source.runes.toList();
    var start = 0;
    for (final part
        in form.replaceAll(unsupportedPdfGlyph, '\ufffd').characters) {
      final end = start + part.runes.length;
      yield PrintCluster._(String.fromCharCodes(original, start, end), part);
      start = end;
    }
  }
}

final _ascii = RegExp(r'^[\x20-\x7e]*$');

String printBases(String text) =>
    _ascii.hasMatch(text)
        ? text
        : printClusters(text).map((c) => c.base).join();

String printedText(String text) =>
    _ascii.hasMatch(text)
        ? text
        : printClusters(text).map((c) => c.text).join();

enum PrintIssue { omitted, invalid, missing, composite }

Iterable<(String, PrintIssue)> printIssues(
  String text, {
  required bool metadata,
}) sync* {
  if (!printWarnings.hasMatch(text)) return;
  for (final match in _unsafe.allMatches(text)) {
    yield (match[0]!, _omit(match) ? PrintIssue.omitted : PrintIssue.invalid);
  }
  if (metadata) return;
  for (final source in visibleDrawingText(text).characters) {
    if (!printWarnings.hasMatch(source)) continue;
    final form = _drawingForm(source);
    if (unsupportedPdfGlyph.hasMatch(form)) {
      yield (source, PrintIssue.missing);
    } else if (form.runes.singleOrNull == null) {
      yield (source, PrintIssue.composite);
    }
  }
}
