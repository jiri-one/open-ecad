// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/painting.dart';
import 'package:pdf/pdf.dart' show TtfParser, PdfFontMetrics;

part 'print_glyph.dart';

const printFeatures = [
  FontFeature.disable('kern'),
  FontFeature.disable('liga'),
  FontFeature.disable('clig'),
];

class ExportFonts {
  ExportFonts._(this.regular, this.bold, this._base, this._strong);

  final TtfParser _base, _strong;
  PdfFontMetrics metrics(int rune, bool bold) {
    final font = bold ? _strong : _base;
    return font.glyphInfoMap[font.charToGlyphIndexMap[rune] ?? 0]!;
  }

  final _outlines = <(bool, int), Path>{};

  bool inkAt(int rune, bool bold, double x, double y) {
    final font = bold ? _strong : _base;
    final index = font.charToGlyphIndexMap[rune] ?? 0;
    final path = _outlines.putIfAbsent((
      bold,
      index,
    ), () => _outline(font, index));
    final box = font.glyphInfoMap[index]!;
    return path.contains(
      Offset(
        (box.left + x * (box.right - box.left)) * font.unitsPerEm,
        (box.bottom - y * (box.bottom - box.top)) * font.unitsPerEm,
      ),
    );
  }

  final ByteData regular, bold;
  static Future<ExportFonts>? _pending;
  static ExportFonts? _loaded;
  static ExportFonts? get loaded => _loaded;

  static Future<ExportFonts> load() => _pending ??= _load();

  static Future<ExportFonts> _load() async {
    try {
      final regular = await rootBundle.load(
        'assets/fonts/NotoSans-Regular.ttf',
      );
      final bold = await rootBundle.load('assets/fonts/NotoSans-SemiBold.ttf');
      // Headless rendering must use the same metrics as the app's bundled font.
      final loader =
          FontLoader('NotoSans')
            ..addFont(Future.value(regular))
            ..addFont(Future.value(bold));
      await loader.load();
      final base = TtfParser(regular);
      if (kIsWeb) await Future<void>.delayed(Duration.zero);
      final fonts = ExportFonts._(regular, bold, base, TtfParser(bold));
      if (kIsWeb) {
        for (final weight in [FontWeight.w400, FontWeight.w600]) {
          await Future<void>.delayed(Duration.zero);
          final painter = TextPainter(
            text: TextSpan(
              text: '0123456789',
              style: TextStyle(
                fontFamily: 'NotoSans',
                fontSize: 10,
                fontWeight: weight,
                fontFeatures: printFeatures,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          painter.dispose();
        }
      }
      return _loaded = fonts;
    } catch (_) {
      _pending = null;
      rethrow;
    }
  }

  String get svgStyle {
    String face(ByteData data, int weight) =>
        '@font-face{font-family:"Noto Sans";font-weight:$weight;'
        'src:url(data:font/ttf;base64,${base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))}) format("truetype");}';
    return '<style>text{font-kerning:none;font-variant-ligatures:none;font-feature-settings:"kern" 0,"liga" 0,"clig" 0;}${face(regular, 400)}${face(bold, 600)}</style>';
  }
}

class PrintRun {
  PrintRun.fallback(this.width, Rect ink) {
    boxes.add(ink);
    runes.add(null);
  }

  PrintRun(String value, bool bold, double size) {
    final fonts = ExportFonts.loaded!;

    for (final rune in value.runes) {
      final info = fonts.metrics(rune, bold);
      if (info.right > info.left && info.bottom > info.top) {
        runes.add(rune);
        boxes.add(
          Rect.fromLTRB(
            width + info.left * size,
            -info.bottom * size,
            width + info.right * size,
            -info.top * size,
          ),
        );
      }
      width += info.advanceWidth * size;
    }
  }

  double width = 0;
  final boxes = <Rect>[];
  final runes = <int?>[];
}
