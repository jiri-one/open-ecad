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

typedef PrintedGlyph = ({int code, double xEm, PdfTtfFont? fallback});
typedef _PrintedText =
    ({
      String source,
      double size,
      double? outlineWidth,
      List<PrintedGlyph> glyphs,
    });

class PositionedPdfFont extends pw.TtfFont {
  PositionedPdfFont(super.data);
  final _runs = <_PrintedText>[];

  // The SVG intermediary both trims spaces and ignores per-character x values.
  String register(
    String source,
    double size,
    List<PrintedGlyph> glyphs,
    double? outlineWidth,
  ) {
    final id = _runs.length;
    _runs.add((
      source: source,
      size: size,
      glyphs: glyphs,
      outlineWidth: outlineWidth,
    ));
    return id.toString();
  }

  void endPage() => _runs.clear();

  @override
  PdfFont buildFont(PdfDocument pdfDocument) =>
      _PositionedFont(pdfDocument, data, _runs);
}

class _PositionedFont extends PdfTtfFont {
  _PositionedFont(super.document, super.bytes, this.runs);
  final List<_PrintedText> runs;

  @override
  PdfFontMetrics stringMetrics(String s, {double letterSpacing = 0}) =>
      runs[int.parse(s)].glyphs.isEmpty
          ? PdfFontMetrics.zero
          : PdfFontMetrics.append(
            runs[int.parse(s)].glyphs.map(
              (g) => (g.fallback ?? this).glyphMetrics(g.code),
            ),
            letterSpacing: letterSpacing,
          );

  @override
  void putText(PdfStream stream, String text) {
    final run = runs[int.parse(text)];
    // Readers infer spaces between spans. Keep even font changes inside one span.
    final hex =
        run.source.codeUnits
            .map((n) => n.toRadixString(16).padLeft(4, '0'))
            .join();
    stream.putString(']TJ /Span << /ActualText <feff$hex> >> BDC [');
    if (run.outlineWidth case final width?) {
      // MuPDF inserts breaks at displaced glyphs and repeats matching suffixes.
      final count = run.source.runes.length;
      final scale = 100 * (width > 0 ? width : run.size) / (run.size * count);
      stream.putString(']TJ 3 Tr ${scale.toStringAsFixed(6)} Tz [');
      super.putText(
        stream,
        (run.source.endsWith('\ufffc') ? '\ufffd' : '\ufffc') * count,
      );
      stream.putString(']TJ 100 Tz 0 Tr EMC [');
      return;
    }
    var cursor = 0;
    PdfTtfFont font = this;
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isEmpty) return;
      if (font == this) {
        super.putText(stream, buffer.toString());
      } else {
        font.putText(stream, buffer.toString());
      }
      buffer.clear();
    }

    int advance(int code) =>
        (1000 * font.glyphMetrics(code).advanceWidth).toInt();
    for (final glyph in run.glyphs) {
      final next = glyph.fallback ?? this;
      if (next != font) {
        flush();
        font = next;
        stream.putString(
          ']TJ ${font.name} ${run.size.toStringAsFixed(6)} Tf [',
        );
      }
      // PDF advances by the truncated widths in the font's W array, in 1/1000 em.
      final x = (1000 * glyph.xEm).round();
      if (x != cursor) {
        flush();
        stream.putString(' ${cursor - x} ');
      }
      buffer.writeCharCode(glyph.code);
      cursor = x + advance(glyph.code);
    }
    flush();
    stream.putString(']TJ EMC [');
  }
}
