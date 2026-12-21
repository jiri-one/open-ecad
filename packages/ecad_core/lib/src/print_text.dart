// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:characters/characters.dart';
import 'package:unorm_dart/unorm_dart.dart' show nfc;

import 'pdf_glyphs.g.dart';

final drawingLineBreak = RegExp(r'\r\n|[\r\n\u2028\u2029]');
final _invalidXmlCharacter = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]',
  unicode: true,
);
bool validDocumentText(String value) => !_invalidXmlCharacter.hasMatch(value);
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
            !drawingLineBreak.hasMatch(match.input[match.start - 1]));

String printSource(String text) =>
    text.replaceAll(_invalidXmlCharacter, '\ufffd');

String visibleDrawingText(String text) =>
    text.replaceAllMapped(_unsafe, (match) => _omit(match) ? '' : '\ufffd');

class PrintCluster {
  const PrintCluster._(this.source, this.text);
  final String source;
  final String text;
  String get base => String.fromCharCode(text.runes.first);
  bool get composite => text.runes.singleOrNull == null;
}

final _mark = RegExp(r'^\p{M}', unicode: true);

String _drawingForm(String source) {
  if (source == '\t') return ' ';
  if (drawingLineBreak.hasMatch(source)) return '\n';
  if (_mark.hasMatch(source)) return '\ufffd';
  if (source.length == 1 && source.codeUnitAt(0) < 0x300) return source;
  final normalized = nfc(source);
  return normalized.runes.singleOrNull != null &&
          !unsupportedPdfGlyph.hasMatch(normalized)
      ? normalized
      : source;
}

Iterable<PrintCluster> printClusters(String text) sync* {
  if (!_unsafe.hasMatch(text)) {
    yield* _clusters(text);
    return;
  }
  // Wrap at visible cluster boundaries without losing omitted source characters.
  final offsets = <int>[];
  final visible = StringBuffer();
  var start = 0;
  for (final match in _unsafe.allMatches(text)) {
    visible.write(text.substring(start, match.start));
    if (!_omit(match)) visible.write('\ufffd');
    start = match.end;
    offsets.add(visible.length);
    offsets.add(start);
  }
  visible.write(text.substring(start));
  var index = 0, end = 0, shift = 0;
  start = 0;
  for (final cluster in _clusters(visible.toString())) {
    end += cluster.source.length;
    while (index < offsets.length && offsets[index] <= end) {
      shift = offsets[index + 1] - offsets[index];
      index += 2;
    }
    yield PrintCluster._(text.substring(start, end + shift), cluster.text);
    start = end + shift;
  }
}

Iterable<PrintCluster> _clusters(String text) sync* {
  for (final source in text.characters) {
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

String printedGlyphText(String text) =>
    _ascii.hasMatch(text)
        ? text
        : printClusters(text).map((c) => c.text).join();

enum PrintIssue { omitted, invalid, missing, composite, orphan }

Iterable<(String, PrintIssue)?> printIssues(
  String text, {
  required bool metadata,
}) sync* {
  if (!printWarnings.hasMatch(text)) return;
  var remaining = 128;
  final visible = StringBuffer();
  var start = 0;
  for (final match in _unsafe.allMatches(text)) {
    if (--remaining == 0) {
      yield null;
      remaining = 128;
    }
    final omit = _omit(match);
    yield (match[0]!, omit ? PrintIssue.omitted : PrintIssue.invalid);
    if (!metadata) {
      visible.write(text.substring(start, match.start));
      if (!omit) visible.write('\ufffd');
      start = match.end;
    }
  }
  if (metadata) return;
  final checked = <String>{};
  visible.write(text.substring(start));
  for (final source in visible.toString().characters) {
    if (--remaining == 0) {
      yield null;
      remaining = 128;
    }
    if (!printWarnings.hasMatch(source) || !checked.add(source)) continue;
    if (_mark.hasMatch(source)) {
      yield (source, PrintIssue.orphan);
      continue;
    }
    final form = _drawingForm(source);
    if (unsupportedPdfGlyph.hasMatch(form)) {
      yield (source, PrintIssue.missing);
    } else if (form.runes.singleOrNull == null) {
      yield (source, PrintIssue.composite);
    }
  }
}
