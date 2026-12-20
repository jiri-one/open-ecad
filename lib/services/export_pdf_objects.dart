// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
// The public constructors only accept uncompressed pixels and re-encode titles.
// ignore: implementation_imports
import 'package:pdf/src/priv.dart'
    show PdfNum, PdfObjectStream, PdfString, PdfStringFormat;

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
