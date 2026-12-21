// SPDX-License-Identifier: GPL-3.0-or-later
part of 'drawing_frames.dart';

typedef PrintedFrameLine =
    ({
      String text,
      double left,
      double top,
      double baseline,
      double fontSize,
      bool bold,
    });

typedef PrintedFrameField = ({List<PrintedFrameLine> lines, bool overflow});

final _lineBreak = RegExp(r'\r\n|[\r\n\u2028\u2029]');

class _TextMetrics {
  const _TextMetrics(this.size, this.bold);
  final double size;
  final bool bold;
  double get height => math.max(1, (size * 1.2).roundToDouble());
  double width(String text) => frameTextWidth(text, size, bold);

  bool fits(List<String> lines, RectMm box) =>
      lines.length * height <= box.height + 1e-6 &&
      lines.every((s) => width(s) <= box.width + 1e-6);

  String ellipsize(String text, double available) {
    final chars = text.characters.toList();
    var low = 0, high = chars.length;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      if (width('${chars.take(mid).join()}…') <= available) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return '${chars.take(low).join()}…';
  }

  List<String> wrap(String text, double available, double availableHeight) {
    final limit = math.max(1, (availableHeight / height).floor()) + 1;
    final result = <String>[];
    for (final paragraph in text.split(_lineBreak)) {
      var line = '';
      for (var word in paragraph
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)) {
        final next = line.isEmpty ? word : '$line $word';
        if (width(next) <= available) {
          line = next;
          continue;
        }
        if (line.isNotEmpty) result.add(line);
        if (result.length >= limit) return result;
        while (word.isNotEmpty && width(word) > available) {
          final chars = word.characters.toList();
          var low = 1, high = chars.length;
          while (low < high) {
            final mid = (low + high + 1) ~/ 2;
            if (width(chars.take(mid).join()) <= available) {
              low = mid;
            } else {
              high = mid - 1;
            }
          }
          result.add(chars.take(low).join());
          if (result.length >= limit) return result;
          word = chars.skip(low).join();
        }
        line = word;
      }
      if (line.isNotEmpty || paragraph.isEmpty) result.add(line);
      if (result.length >= limit) return result;
    }
    return result;
  }
}

final _printedFields = Expando<Map<String, PrintedFrameField>>();

PrintedFrameField _printField(FrameTextSpec field) {
  final cache = _printedFields[field.slot] ??= {};
  if (cache[field.text] case final cached?) return cached;
  final result = _layoutField(field);
  if (cache.length >= 32) cache.remove(cache.keys.first);
  cache[field.text] = result;
  return result;
}

PrintedFrameField _layoutField(FrameTextSpec field) {
  final text = _xmlSafeText(field.text);
  if (text.isEmpty) return (lines: const [], overflow: false);
  final lines = <PrintedFrameLine>[];
  var overflow = false;
  final box = field.rectMm;
  var fontSize = field.fontSizeMm;
  var metrics = _TextMetrics(fontSize, field.bold);
  // Shrink identifiers as a whole before allowing breaks at minimum size.
  var wrapped =
      field.overflow == FrameTextOverflow.shrink
          ? text.split(_lineBreak)
          : metrics.wrap(text, box.width, box.height);
  if (field.overflow == FrameTextOverflow.shrink &&
      !metrics.fits(wrapped, box)) {
    var low = field.minFontSizeMm, high = fontSize;
    for (var i = 0; i < 12 && low < high; i++) {
      final mid = (low + high) / 2;
      final candidate = _TextMetrics(mid, field.bold);
      if (candidate.fits(wrapped, box)) {
        low = mid;
      } else {
        high = mid;
      }
    }
    fontSize = low;
    metrics = _TextMetrics(fontSize, field.bold);
    if (!metrics.fits(wrapped, box)) {
      wrapped = metrics.wrap(text, box.width, box.height);
    }
  }
  if (!metrics.fits(wrapped, box)) {
    overflow = true;
    final capacity = math.max(1, (box.height / metrics.height).floor());
    wrapped = wrapped.take(capacity).toList();
    wrapped[wrapped.length - 1] = metrics.ellipsize(wrapped.last, box.width);
  }
  final top =
      box.y + math.max(0, (box.height - wrapped.length * metrics.height) / 2);
  for (var i = 0; i < wrapped.length; i++) {
    final value = wrapped[i];
    final left =
        box.x +
        switch (field.align) {
          FrameTextAlign.left => 0.0,
          FrameTextAlign.center => (box.width - metrics.width(value)) / 2,
          FrameTextAlign.right => box.width - metrics.width(value),
        };
    final y = top + i * metrics.height;
    lines.add((
      text: value,
      left: left,
      top: y,
      baseline: y + frameTextAscent(fontSize),
      fontSize: fontSize,
      bold: field.bold,
    ));
  }
  return (
    lines: List<PrintedFrameLine>.unmodifiable(lines),
    overflow: overflow,
  );
}

String _xmlSafeText(String text) => String.fromCharCodes(
  text.runes.map(
    (r) =>
        r == 9 ||
                r == 10 ||
                r == 13 ||
                (r >= 32 && r <= 0xd7ff) ||
                (r >= 0xe000 && r <= 0xfffd) ||
                (r >= 0x10000 && r <= 0x10ffff)
            ? r
            : 0xfffd,
  ),
);
