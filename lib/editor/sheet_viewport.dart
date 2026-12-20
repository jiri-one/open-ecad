import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'view_history.dart';

double sheetFitScale(Size viewport, Size sheet) {
  if (viewport.isEmpty || sheet.isEmpty) return 1;
  final gutter = math.min(8.0, viewport.shortestSide / 4);
  return math.min(
    (viewport.width - gutter * 2) / sheet.width,
    (viewport.height - gutter * 2) / sheet.height,
  );
}

class SheetViewportController extends TransformationController {
  Size _viewport = Size.zero;
  Size _sheet = Size.zero;
  double _scale = 1;
  bool _layingOut = false;

  bool get layingOut => _layingOut;

  SheetView? capture(String sheetId, {int page = 0}) {
    if (_viewport.isEmpty || _sheet.isEmpty) return null;
    final middle = _viewport.center(Offset.zero);
    return (
      sheetId: sheetId,
      center: _sheet.center(Offset.zero) + (toScene(middle) - middle) / _scale,
      zoom: value.getMaxScaleOnAxis() * _scale,
      page: page,
    );
  }

  void restore(SheetView view) {
    if (_viewport.isEmpty || _sheet.isEmpty) return;
    final ratio = view.zoom / _scale;
    final offset =
        _viewport.center(Offset.zero) * (1 - ratio) +
        (_sheet.center(Offset.zero) - view.center) * view.zoom;
    value =
        Matrix4.identity()
          ..translateByDouble(offset.dx, offset.dy, 0, 1)
          ..scaleByDouble(ratio, ratio, 1, 1);
  }

  double layout(Size viewport, Size sheet) {
    _layingOut = true;
    try {
      if (_sheet != sheet) {
        value = Matrix4.identity();
      }
      if (value.isIdentity()) {
        _scale = sheetFitScale(viewport, sheet);
      } else if (_viewport != viewport) {
        // Keep the same world point at the center after manual navigation.
        final delta =
            (viewport.center(Offset.zero) - _viewport.center(Offset.zero)) *
            (1 - value.getMaxScaleOnAxis());
        final translation = value.getTranslation();
        value =
            value.clone()..setTranslationRaw(
              translation.x + delta.dx,
              translation.y + delta.dy,
              translation.z,
            );
      }
      _viewport = viewport;
      _sheet = sheet;
      return _scale;
    } finally {
      _layingOut = false;
    }
  }
}
