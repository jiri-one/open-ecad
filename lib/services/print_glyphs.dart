// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:typed_data';
import 'dart:ui' show Offset, Path, Rect;

import 'package:pdf/pdf.dart' show TtfParser;

class PrintGlyphs {
  PrintGlyphs(ByteData data) : font = TtfParser(data);

  final TtfParser font;
  ByteData get _data => font.bytes;
  final _paths = <int, String>{};
  final _marks = <int, Path>{};

  Rect bounds(int glyph) {
    final box = font.glyphInfoMap[glyph]!;
    return Rect.fromLTRB(box.left, -box.bottom, box.right, -box.top);
  }

  // Paragraph exposes a single box for a whole cluster. The relative positions
  // inside it come from the bundled typeface's mark attachment anchors.
  Offset? attachment(int base, int mark, {required bool stacking}) {
    final gpos = font.tableOffsets['GPOS'];
    if (gpos == null) return null;
    final u16 = _data.getUint16;
    final list = gpos + u16(gpos + 8);
    for (var i = 0; i < u16(list); i++) {
      final lookup = list + u16(list + 2 + i * 2);
      if (u16(lookup) != (stacking ? 6 : 4)) continue;
      for (var j = 0; j < u16(lookup + 4); j++) {
        final table = lookup + u16(lookup + 6 + j * 2);
        final m = _coverage(table + u16(table + 2), mark);
        if (m < 0) continue;
        final b = _coverage(table + u16(table + 4), base);
        if (b < 0) continue;
        final marks = table + u16(table + 8);
        final bases = table + u16(table + 10);
        final record = marks + 2 + m * 4;
        final anchor = u16(bases + 2 + 2 * (b * u16(table + 6) + u16(record)));
        if (anchor == 0) continue;
        Offset point(int p) => Offset(
          _data.getInt16(p + 2).toDouble(),
          -_data.getInt16(p + 4).toDouble(),
        );
        return (point(bases + anchor) - point(marks + u16(record + 2))) /
            font.unitsPerEm.toDouble();
      }
    }
    return null;
  }

  int _coverage(int table, int glyph) {
    final u16 = _data.getUint16;
    final ranges = u16(table) == 2;
    var low = 0, high = u16(table + 2);
    while (low < high) {
      final mid = (low + high) ~/ 2;
      final p = table + 4 + mid * (ranges ? 6 : 2);
      final start = u16(p);
      if (glyph < start) {
        high = mid;
      } else if (glyph > (ranges ? u16(p + 2) : start)) {
        low = mid + 1;
      } else {
        return ranges ? u16(p + 4) + glyph - start : mid;
      }
    }
    return -1;
  }

  String path(int glyph) => _paths.putIfAbsent(glyph, () {
    final result = StringBuffer();
    _outline(result, null, glyph, 0, 0);
    return result.toString();
  });

  Path markPath(int glyph) => _marks.putIfAbsent(glyph, () {
    final result = Path();
    _outline(null, result, glyph, 0, 0);
    return result;
  });

  void _outline(StringBuffer? out, Path? path, int glyph, int dx, int dy) {
    if (font.glyphSizes[glyph] == 0) return;
    var pos = font.tableOffsets['glyf']! + font.glyphOffsets[glyph];
    final contours = _data.getInt16(pos);
    pos += 10;
    int word() {
      pos += 2;
      return _data.getUint16(pos - 2);
    }

    int signed() {
      pos += 2;
      return _data.getInt16(pos - 2);
    }

    if (contours < 0) {
      int flags;
      do {
        flags = word();
        final child = word();
        // The bundled symbol subsets only contain translated components.
        assert(flags & 0xca == 2);
        int delta() => flags.isOdd ? signed() : _data.getInt8(pos++);
        _outline(out, path, child, dx + delta(), dy + delta());
      } while (flags & 32 != 0);
      return;
    }
    if (contours == 0) return;
    final ends = List.generate(contours, (_) => word());
    final instructions = word();
    pos += instructions;
    final flags = <int>[];
    while (flags.length <= ends.last) {
      final flag = _data.getUint8(pos++);
      final count = flag & 8 == 0 ? 1 : 1 + _data.getUint8(pos++);
      for (var i = 0; i < count; i++) {
        flags.add(flag);
      }
    }
    List<int> coordinates(int origin, int short, int positive) {
      var value = origin;
      return [
        for (final flag in flags)
          value +=
              flag & short != 0
                  ? _data.getUint8(pos++) * (flag & positive == 0 ? -1 : 1)
                  : flag & positive != 0
                  ? 0
                  : signed(),
      ];
    }

    final x = coordinates(dx, 2, 16);
    final y = coordinates(dy, 4, 32);
    Offset point(int i) => Offset(x[i].toDouble(), y[i].toDouble());
    Offset midpoint(int i, int j) => (point(i) + point(j)) / 2;
    String coords(Offset p) => '${p.dx} ${p.dy}';
    void curve(int control, Offset end) {
      final c = point(control);
      out?.write('Q${coords(c)} ${coords(end)}');
      path?.quadraticBezierTo(c.dx, c.dy, end.dx, end.dy);
    }

    var first = 0;
    for (final end in ends) {
      // Adjacent off-curve points imply a midpoint on the quadratic curve.
      final start =
          flags[first].isOdd
              ? point(first)
              : flags[end].isOdd
              ? point(end)
              : midpoint(first, end);
      out?.write('M${coords(start)}');
      path?.moveTo(start.dx, start.dy);
      var control = -1;
      for (var i = flags[first].isOdd ? first + 1 : first; i <= end; i++) {
        if (flags[i].isOdd) {
          if (control < 0) {
            out?.write('L${coords(point(i))}');
            path?.lineTo(x[i].toDouble(), y[i].toDouble());
          } else {
            curve(control, point(i));
          }
          control = -1;
        } else {
          if (control >= 0) {
            curve(control, midpoint(control, i));
          }
          control = i;
        }
      }
      if (control >= 0) curve(control, start);
      out?.write('Z');
      path?.close();
      first = end + 1;
    }
  }
}
