// SPDX-License-Identifier: GPL-3.0-or-later
import 'print_text.dart';

part 'report_metrics.g.dart';

int notoAdvance(int code, bool bold) {
  final pair = _advances[code ~/ 64]?[code % 64] ?? -1;
  if (pair < 0) return 1000;
  return bold ? pair % 4096 : pair ~/ 4096;
}

double frameTextWidth(String text, double size, bool bold) {
  // FreeType scales a 26.6 font size and rounds each glyph advance to 16.16.
  final scale = ((size * 64).floor() * 65536 + 500) ~/ 1000;
  var width = 0;
  for (final code in printBases(text).runes) {
    width += (notoAdvance(code, bold) * scale + 32) ~/ 64;
  }
  return width / 65536;
}

double frameTextAscent(double size, {double height = 1.2}) =>
    size * height * _ascent / (_ascent - _descent);
