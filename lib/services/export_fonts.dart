// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart' show TtfParser;

class ExportFonts {
  ExportFonts._(this.regular, this.bold, this.symbols);
  final ByteData regular, bold;
  final Map<String, ByteData> symbols;
  static const svgFamily = 'Noto Sans';
  static const fallback = ['EcadSymbols', 'EcadMath', 'EcadSigns'];
  late final symbolFamily = {
    for (final entry in symbols.entries)
      for (final glyph in TtfParser(entry.value).charToGlyphIndexMap.entries)
        if (glyph.key != 32 && glyph.value != 0) glyph.key: entry.key,
  };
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
      final symbols = {
        for (final family in fallback)
          family: await rootBundle.load('assets/fonts/$family.ttf'),
      };
      // Headless rendering must use the same metrics as the app's bundled fonts.
      await Future.wait([
        (FontLoader('NotoSans')
              ..addFont(Future.value(regular))
              ..addFont(Future.value(bold)))
            .load(),
        for (final entry in symbols.entries)
          (FontLoader(entry.key)..addFont(Future.value(entry.value))).load(),
      ]);
      return _loaded = ExportFonts._(regular, bold, symbols);
    } catch (_) {
      _pending = null;
      rethrow;
    }
  }

  String get svgStyle {
    String face(String name, ByteData data, int weight) =>
        '@font-face{font-family:"$name";font-weight:$weight;'
        'src:url(data:font/ttf;base64,${base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))}) format("truetype");}';
    return [
      '<style>',
      face(svgFamily, regular, 400),
      face(svgFamily, bold, 600),
      for (final entry in symbols.entries) face(entry.key, entry.value, 400),
      'text{font-family:"$svgFamily",${fallback.join(',')}}',
      '</style>',
    ].join();
  }
}
