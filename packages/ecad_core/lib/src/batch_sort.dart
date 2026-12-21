// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

Iterable<Null> sortInBatches<T>(List<T> items, Comparator<T> compare) sync* {
  const size = 192;
  if (items.length <= size) {
    items.sort(compare);
    return;
  }
  for (var start = 0; start < items.length; start += size) {
    final end = math.min(start + size, items.length);
    final run = items.sublist(start, end)..sort(compare);
    items.setRange(start, end, run);
    yield null;
  }
  var source = items, target = items.toList();
  for (var width = size; width < items.length; width *= 2) {
    for (var start = 0; start < items.length; start += 2 * width) {
      final mid = math.min(start + width, items.length);
      final end = math.min(mid + width, items.length);
      var left = start, right = mid;
      for (var i = start; i < end; i++) {
        target[i] =
            right == end ||
                    left < mid && compare(source[left], source[right]) <= 0
                ? source[left++]
                : source[right++];
        if (i % 256 == 255) yield null;
      }
    }
    (source, target) = (target, source);
  }
  if (!identical(source, items)) items.setAll(0, source);
}
