// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:ui' show FontFeature, Offset;

import 'package:ecad_core/ecad_core.dart';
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

  PrintGlyphs _face(int code, bool bold) =>
      symbolGlyphs[symbolFamily[code]] ?? (bold ? boldGlyphs : normalGlyphs);

  Iterable<({int code, PrintGlyphs face, int glyph, Offset offset})> marks(
    PrintCluster cluster,
    bool bold,
  ) sync* {
    final codes = cluster.text.runes;
    final baseFace = _face(codes.first, bold);
    final base = baseFace.font.charToGlyphIndexMap[codes.first]!;
    var bounds = baseFace.bounds(base);
    PrintGlyphs? previousFace;
    var previous = 0;
    var last = Offset.zero;
    for (final code in codes.skip(1)) {
      final font = _face(code, bold);
      final glyph = font.font.charToGlyphIndexMap[code]!;
      final box = font.bounds(glyph);
      Offset? offset;
      if (font == previousFace) {
        final stacked = font.attachment(previous, glyph, stacking: true);
        if (stacked != null) offset = last + stacked;
      }
      if (font == baseFace) {
        offset ??= font.attachment(base, glyph, stacking: false);
      }
      // Different typefaces have no common anchors. Keep marks clear of the ink.
      offset ??= Offset(
        bounds.center.dx - box.center.dx,
        box.top >= 0
            ? bounds.bottom + .04 - box.top
            : box.bottom <= 0
            ? bounds.top - .04 - box.bottom
            : bounds.center.dy - box.center.dy,
      );
      yield (code: code, face: font, glyph: glyph, offset: offset);
      bounds = bounds.expandToInclude(box.shift(offset));
      previousFace = font;
      previous = glyph;
      last = offset;
    }
  }

  static final svgTextStyle =
      '<style>text{font-kerning:none;font-variant-ligatures:none;'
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
      'text{font-family:"$svgFamily"}',
      '</style>',
    ].join();
  }
}
