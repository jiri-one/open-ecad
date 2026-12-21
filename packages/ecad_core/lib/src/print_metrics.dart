// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'model.dart';
import 'print_geometry.dart';
import 'print_text.dart';

part 'report_metrics.g.dart';

final _data = ByteData.sublistView(base64Decode(_fontData));

int _glyph(int code, bool bold) {
  final block = _blocks[code ~/ 64];
  if (block == null) return -1;
  return block + 20 * (code % 64) + (bold ? 10 : 0);
}

int _scale(double size) => ((size * 64).floor() * 65536 + 500) ~/ 1000;

int _advance(int glyph, int scale) {
  // FreeType scales a 26.6 font size and rounds each advance to 16.16.
  final width = glyph < 0 ? -1 : _data.getInt16(glyph);
  return ((width < 0 ? 1000 : width) * scale + 32) ~/ 64;
}

LayoutRect _bounds(int glyph) => LayoutRect.fromLTRB(
  _data.getInt16(glyph + 2) / 1000,
  _data.getInt16(glyph + 4) / 1000,
  _data.getInt16(glyph + 6) / 1000,
  _data.getInt16(glyph + 8) / 1000,
);

Vec2? _anchor(int start, int end, int code) {
  var lo = 0, hi = (end - start) ~/ 8;
  while (lo < hi) {
    final mid = (lo + hi) ~/ 2;
    final p = start + mid * 8;
    final key = _data.getUint32(p);
    if (key == code) {
      return Vec2(_data.getInt16(p + 4) / 1000, _data.getInt16(p + 6) / 1000);
    }
    if (code < key) {
      hi = mid;
    } else {
      lo = mid + 1;
    }
  }
  return null;
}

Vec2? _attachment(int base, int mark, bool bold, {required bool stacking}) {
  for (final (start, middle, end) in _attachments[(bold, stacking)]!) {
    final from = _anchor(start, middle, mark);
    if (from == null) continue;
    final to = _anchor(middle, end, base);
    if (to != null) return to - from;
  }
  return null;
}

Iterable<({int code, Vec2 offset})> printMarks(
  PrintCluster cluster,
  bool bold,
) sync* {
  final codes = cluster.text.runes;
  final base = codes.first;
  var bounds = _bounds(_glyph(base, bold));
  int? previous;
  var last = Vec2.zero;
  for (final code in codes.skip(1)) {
    final box = _bounds(_glyph(code, bold));
    Vec2? offset;
    if (previous != null) {
      final anchor = _attachment(previous, code, bold, stacking: true);
      if (anchor != null) offset = last + anchor;
    }
    offset ??= _attachment(base, code, bold, stacking: false);
    // Different typefaces have no common anchors. Keep marks clear of the ink.
    offset ??= Vec2(
      bounds.center.x - box.center.x,
      box.top >= 0
          ? bounds.bottom + .04 - box.top
          : box.bottom <= 0
          ? bounds.top - .04 - box.bottom
          : bounds.center.y - box.center.y,
    );
    yield (code: code, offset: offset);
    bounds = bounds.expandToInclude(box.shift(offset));
    previous = code;
    last = offset;
  }
}

double frameTextWidth(String text, double size, bool bold) {
  final scale = _scale(size);
  var width = 0;
  for (final code in printBases(text).runes) {
    width += _advance(_glyph(code, bold), scale);
  }
  return width / 65536;
}

double frameTextAscent(double size, {double height = 1.2}) =>
    size * height * _ascent / (_ascent - _descent);

final class PrintedRun {
  PrintedRun(this.source, this.size, this.bold);

  final String source;
  final double size;
  final bool bold;
  double get glyphSize => (size * 64).floor() / 64;
  late final _layout = _position();
  double get width => _layout.width;
  LayoutRect get ink => _layout.ink;
  Iterable<LayoutRect> get glyphBoxes sync* {
    for (final (:cluster, :x) in clusters) {
      final box = _bounds(_glyph(cluster.base.runes.first, bold));
      if (!box.isEmpty) yield _place(box, x);
      if (cluster.composite) {
        for (final mark in printMarks(cluster, bold)) {
          final ink = _bounds(_glyph(mark.code, bold));
          if (!ink.isEmpty) yield _place(ink.shift(mark.offset), x);
        }
      }
    }
  }

  LayoutRect _place(LayoutRect box, double x) => LayoutRect.fromLTRB(
    x + box.left * glyphSize,
    box.top * glyphSize,
    x + box.right * glyphSize,
    box.bottom * glyphSize,
  );

  double get requiredWidth => math.max(width, ink.width);
  List<({PrintCluster cluster, double x})> get clusters => _layout.clusters;

  ({
    double width,
    LayoutRect ink,
    List<({PrintCluster cluster, double x})> clusters,
  })
  _position() {
    final scale = _scale(size);
    final positioned = <({PrintCluster cluster, double x})>[];
    var advance = 0;
    LayoutRect? ink;
    void include(LayoutRect box, double x) {
      if (box.isEmpty) return;
      final actual = _place(box, x);
      ink = ink?.expandToInclude(actual) ?? actual;
    }

    for (final cluster in printClusters(source)) {
      if (cluster.base == '\n') continue;
      final glyph = _glyph(cluster.base.runes.first, bold);
      final x = advance / 65536;
      positioned.add((cluster: cluster, x: x));
      include(_bounds(glyph), x);
      if (cluster.composite) {
        for (final mark in printMarks(cluster, bold)) {
          include(_bounds(_glyph(mark.code, bold)).shift(mark.offset), x);
        }
      }
      advance += _advance(glyph, scale);
    }
    return (
      width: advance / 65536,
      ink: ink ?? LayoutRect.zero,
      clusters: List<({PrintCluster cluster, double x})>.unmodifiable(
        positioned,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PrintedRun &&
      source == other.source &&
      size == other.size &&
      bold == other.bold;
  @override
  int get hashCode => Object.hash(source, size, bold);
}
