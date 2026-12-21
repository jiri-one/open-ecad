// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
// The public constructors only accept uncompressed pixels and re-encode titles.
// ignore: implementation_imports
import 'package:pdf/src/priv.dart'
    show PdfStream, PdfNum, PdfObjectStream, PdfString, PdfStringFormat;

class SheetBookmark extends PdfOutline {
  SheetBookmark(
    super.pdfDocument, {
    required String title,
    required PdfPage dest,
  }) : super(title: title, dest: dest);

  @override
  void prepare() {
    super.prepare();
    // pdf 3.11 replaces both halves of a surrogate pair when given a String.
    final units = title!.codeUnits;
    final bytes = ByteData(2 + 2 * units.length)..setUint16(0, 0xfeff);
    for (final (i, unit) in units.indexed) {
      bytes.setUint16(2 + i * 2, unit);
    }
    params['/Title'] = PdfString(
      bytes.buffer.asUint8List(),
      format: PdfStringFormat.binary,
    );
  }
}

class CompressedPdfImage extends PdfObjectStream implements PdfImage {
  CompressedPdfImage(
    PdfDocument document,
    this.width,
    this.height,
    List<int> data, {
    List<int>? mask,
    bool gray = false,
  }) : super(document, type: '/XObject', isBinary: true) {
    params['/Subtype'] = const PdfName('/Image');
    params['/Width'] = PdfNum(width);
    params['/Height'] = PdfNum(height);
    params['/BitsPerComponent'] = const PdfNum(8);
    params['/ColorSpace'] =
        gray ? const PdfName('/DeviceGray') : const PdfName('/DeviceRGB');
    params['/Filter'] = const PdfName('/FlateDecode');
    if (mask != null) {
      params['/SMask'] =
          CompressedPdfImage(document, width, height, mask, gray: true).ref();
    }
    buf.putBytes(data);
  }

  @override
  final int width;
  @override
  final int height;
  @override
  String get name => '/I$objser';
  @override
  PdfImageOrientation get orientation => PdfImageOrientation.topLeft;
}

typedef PrintedGlyph =
    ({int code, double xEm, double rise, String? actualText});

class PositionedPdfFont extends pw.TtfFont {
  PositionedPdfFont(super.data);
  final _runs = <List<PrintedGlyph>>[];

  // The SVG intermediary both trims spaces and ignores per-character x values.
  String register(List<PrintedGlyph> glyphs) {
    final id = _runs.length;
    _runs.add(glyphs);
    return id.toString();
  }

  void endPage() => _runs.clear();

  @override
  PdfFont buildFont(PdfDocument pdfDocument) =>
      _PositionedFont(pdfDocument, data, _runs);
}

class _PositionedFont extends PdfTtfFont {
  _PositionedFont(super.document, super.bytes, this.runs);
  final List<List<PrintedGlyph>> runs;
  static final _space = RegExp(r'\p{Zs}', unicode: true);

  @override
  PdfFontMetrics stringMetrics(String s, {double letterSpacing = 0}) =>
      super.stringMetrics(
        String.fromCharCodes(runs[int.parse(s)].map((g) => g.code)),
        letterSpacing: letterSpacing,
      );

  @override
  void putText(PdfStream stream, String text) {
    final run = runs[int.parse(text)];
    var cursor = 0, rise = 0.0;
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isNotEmpty) super.putText(stream, buffer.toString());
      buffer.clear();
    }

    int advance(int code) => (1000 * glyphMetrics(code).advanceWidth).toInt();
    late final spaceWidth = advance(32);
    for (final glyph in run) {
      // PDF advances by the truncated widths in the font's W array, in 1/1000 em.
      final x = (1000 * glyph.xEm).round();
      if (glyph.rise != rise) {
        flush();
        rise = glyph.rise;
        stream.putString(']TJ\n${rise.toStringAsFixed(6)} Ts [');
      }
      if (x != cursor) {
        flush();
        stream.putString(' ${cursor - x} ');
      }
      final width = advance(glyph.code);
      final blank =
          glyph.code > 32 && _space.hasMatch(String.fromCharCode(glyph.code));
      final actual =
          glyph.actualText ?? (blank ? String.fromCharCode(glyph.code) : null);
      if (actual != null) {
        // Readers can infer a space or a line break between displaced accents.
        flush();
        final hex =
            actual.codeUnits
                .map((n) => n.toRadixString(16).padLeft(4, '0'))
                .join();
        stream.putString(']TJ /Span << /ActualText <feff$hex> >> BDC ');
        if (blank) {
          // The subsetter needs ASCII space, but a shorter advance suggests an extra space.
          final scale = (100 * width / spaceWidth).toStringAsFixed(6);
          stream.putString('$scale Tz [');
          super.putText(stream, ' ');
          stream.putString(']TJ 100 Tz');
        } else {
          stream.putString('[');
          super.putText(stream, String.fromCharCode(glyph.code));
          stream.putString(']TJ');
        }
        stream.putString('\nEMC [');
      } else {
        buffer.writeCharCode(glyph.code);
      }
      cursor = x + width;
    }
    flush();
    if (rise != 0) stream.putString(']TJ 0 Ts [');
  }
}
