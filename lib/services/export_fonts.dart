// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/painting.dart';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/print_layout.dart' show printMarks;
import 'package:flutter/services.dart';

import 'print_glyphs.dart';

class ExportFonts {
  ExportFonts._(this.regular, this.bold, this.symbols);
  final ByteData regular, bold;
  final Map<String, ByteData> symbols;
  static const svgFamily = 'Noto Sans';
  static const fallback = ['EcadSymbols', 'EcadMath', 'EcadSigns'];
  // Keep the text searchable as the same sequence of characters in every output.
  static const features = [
    FontFeature.disable('kern'),
    FontFeature.disable('liga'),
    FontFeature.disable('calt'),
    FontFeature.disable('clig'),
  ];
  late final normalGlyphs = PrintGlyphs(regular);
  late final boldGlyphs = PrintGlyphs(bold);
  late final symbolGlyphs = symbols.map(
    (name, data) => MapEntry(name, PrintGlyphs(data)),
  );
  late final symbolFamily = {
    for (final entry in symbolGlyphs.entries)
      for (final glyph in entry.value.font.charToGlyphIndexMap.entries)
        if (glyph.key != 32 && glyph.value != 0) glyph.key: entry.key,
  };

  PrintGlyphs face(int code, bool bold) =>
      symbolGlyphs[symbolFamily[code]] ?? (bold ? boldGlyphs : normalGlyphs);

  Iterable<({int code, PrintGlyphs face, int glyph, Offset offset})> marks(
    PrintCluster cluster,
    bool bold,
  ) sync* {
    for (final (:code, :offset) in printMarks(cluster, bold)) {
      final font = face(code, bold);
      yield (
        code: code,
        face: font,
        glyph: font.font.charToGlyphIndexMap[code]!,
        offset: Offset(offset.x, offset.y),
      );
    }
  }

  bool inkAt(int rune, bool bold, double x, double y) {
    final glyphs = face(rune, bold);
    final font = glyphs.font;
    final index = font.charToGlyphIndexMap[rune] ?? 0;
    final path = glyphs.canvasPath(index);
    final box = font.glyphInfoMap[index]!;
    return path.contains(
      Offset(
        (box.left + x * (box.right - box.left)) * font.unitsPerEm,
        (box.bottom - y * (box.bottom - box.top)) * font.unitsPerEm,
      ),
    );
  }

  static final svgTextStyle =
      '<style>text{white-space:pre;font-kerning:none;font-variant-ligatures:none;'
      'font-feature-settings:${features.map((f) => '"${f.feature}" ${f.value}').join(',')}}</style>';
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
      final fonts = ExportFonts._(regular, bold, symbols);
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
                fontFeatures: features,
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
    String face(String name, ByteData data, int weight) =>
        '@font-face{font-family:"$name";font-weight:$weight;'
        'src:url(data:font/ttf;base64,${base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes))}) format("truetype");}';
    return [
      '<style>',
      face(svgFamily, regular, 400),
      face(svgFamily, bold, 600),
      'text{font-family:"$svgFamily"}',
      '</style>',
    ].join();
  }
}
