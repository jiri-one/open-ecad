// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' show min;

Iterable<void> sortInSteps<T>(List<T> rows, Comparator<T> compare) sync* {
  const size = 64;
  if (rows.length <= size) {
    rows.sort(compare);
    return;
  }
  for (var start = 0; start < rows.length; start += size) {
    final end = min(start + size, rows.length);
    rows.setRange(start, end, rows.sublist(start, end)..sort(compare));
    yield null;
  }
  var source = rows, target = rows.toList(growable: false);
  for (var width = size; width < rows.length; width *= 2) {
    for (var start = 0; start < rows.length; start += 2 * width) {
      final mid = min(start + width, rows.length);
      final end = min(mid + width, rows.length);
      var left = start, right = mid;
      for (var i = start; i < end; i++) {
        target[i] =
            right == end ||
                    left < mid && compare(source[left], source[right]) <= 0
                ? source[left++]
                : source[right++];
        if ((i + 1) % size == 0) yield null;
      }
    }
    (source, target) = (target, source);
  }
  if (!identical(source, rows)) rows.setAll(0, source);
}
