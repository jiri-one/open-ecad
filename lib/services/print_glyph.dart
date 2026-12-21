// SPDX-License-Identifier: GPL-3.0-or-later
part of 'export_fonts.dart';

// A cover in the counter of O can leave the entire glyph intact.
Path _outline(TtfParser font, int index) {
  final path = Path();
  if (font.glyphSizes[index] == 0) return path;
  final data = ByteData.sublistView(font.readGlyph(index).data);
  final contours = data.getInt16(0);
  var pos = 10;
  int word() {
    pos += 2;
    return data.getUint16(pos - 2);
  }

  int signed() {
    pos += 2;
    return data.getInt16(pos - 2);
  }

  if (contours < 0) {
    // The two bundled faces use translated components only.
    int flags;
    do {
      flags = word();
      final child = word();
      assert(flags & 2 != 0 && flags & 0xC8 == 0);
      int delta() => flags & 1 == 0 ? data.getInt8(pos++) : signed();
      path.addPath(
        _outline(font, child),
        Offset(delta().toDouble(), delta().toDouble()),
      );
    } while (flags & 32 != 0);
    return path;
  }
  if (contours == 0) return path;

  final ends = [for (var i = 0; i < contours; i++) word()];
  final instructions = word();
  pos += instructions;
  final flags = <int>[];
  while (flags.length <= ends.last) {
    final flag = data.getUint8(pos++);
    final repeat = flag & 8 == 0 ? 0 : data.getUint8(pos++);
    for (var n = 0; n <= repeat; n++) {
      flags.add(flag);
    }
  }

  List<double> coordinates(int short, int positive) {
    var value = 0;
    final result = <double>[];
    for (final flag in flags) {
      if (flag & short != 0) {
        final magnitude = data.getUint8(pos++);
        value += flag & positive != 0 ? magnitude : -magnitude;
      } else if (flag & positive == 0) {
        value += signed();
      }
      result.add(value.toDouble());
    }
    return result;
  }

  final x = coordinates(2, 16), y = coordinates(4, 32);
  Offset at(int i) => Offset(x[i], y[i]);
  bool onCurve(int i) => flags[i] & 1 != 0;
  var first = 0;
  for (final end in ends) {
    final start =
        onCurve(first)
            ? at(first)
            : onCurve(end)
            ? at(end)
            : (at(first) + at(end)) / 2;
    path.moveTo(start.dx, start.dy);
    Offset? control;
    for (var i = first; i <= end; i++) {
      final p = at(i);
      if (control != null) {
        // Consecutive control points imply a midpoint on the curve.
        final to = onCurve(i) ? p : (control + p) / 2;
        path.quadraticBezierTo(control.dx, control.dy, to.dx, to.dy);
      } else if (onCurve(i)) {
        path.lineTo(p.dx, p.dy);
      }
      control = onCurve(i) ? null : p;
    }
    if (control != null) {
      path.quadraticBezierTo(control.dx, control.dy, start.dx, start.dy);
    }
    path.close();
    first = end + 1;
  }
  return path;
}
