// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui' show Offset;

typedef SheetView = ({String sheetId, Offset center, double zoom, int page});

class ViewHistory {
  static const capacity = 50;
  static const pause = Duration(milliseconds: 800);
  final _back = <SheetView>[], _forward = <SheetView>[];
  Duration? _continuous;

  void clear() {
    _back.clear();
    _forward.clear();
    _continuous = null;
  }

  bool _same(SheetView a, SheetView b) =>
      a.sheetId == b.sheetId &&
      a.page == b.page &&
      (a.center - b.center).distanceSquared < 1e-12 &&
      (a.zoom - b.zoom).abs() < 1e-9;

  void _push(List<SheetView> stack, SheetView view) {
    if (stack.isNotEmpty && _same(stack.last, view)) return;
    if (stack.length == capacity) stack.removeAt(0);
    stack.add(view);
  }

  void record(SheetView view, {Duration? continuous}) {
    final previous = _continuous;
    _continuous = continuous;
    if (previous != null &&
        continuous != null &&
        continuous - previous < pause) {
      return;
    }
    _forward.clear();
    _push(_back, view);
  }

  bool canStep(
    bool forward,
    SheetView? current,
    bool Function(String) exists,
  ) =>
      current != null &&
      (forward ? _forward : _back).reversed.any(
        (item) => exists(item.sheetId) && !_same(item, current),
      );

  SheetView? step(
    bool forward,
    SheetView current,
    bool Function(String) exists,
  ) {
    final stack = forward ? _forward : _back;
    _continuous = null;
    while (stack.isNotEmpty) {
      final target = stack.removeLast();
      if (!exists(target.sheetId) || _same(target, current)) continue;
      _push(forward ? _back : _forward, current);
      return target;
    }
    return null;
  }
}
