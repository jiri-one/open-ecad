// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), under crates/.
// openecraft-canvas/src/key_cursor.rs. See THIRD_PARTY_NOTICES.md.

import 'model.dart';
import 'resolver.dart';

class SheetCoordinates {
  SheetCoordinates(
    Sheet sheet, {
    required this.grid,
    this.base = Vec2.zero,
    double? incrementMm,
  }) : transform = SheetTransform(sheet) {
    increment = stepUnits(incrementMm) ?? grid;
  }

  double? stepUnits(double? millimetres) {
    if (millimetres == null) return null;
    final units = millimetres / transform.mmPerUnit;
    final size = transform.sheetSize;
    if (!units.isFinite ||
        units <= 0 ||
        units > size.x && units > size.y ||
        !(ProjectLimits.maxCoordinate / units).isFinite) {
      return null;
    }
    return units;
  }

  final SheetTransform transform;
  final Vec2 base;
  final double grid;
  late final double increment;

  Vec2 relative(Vec2 point, {bool gridUnits = false}) =>
      gridUnits && grid.isFinite && grid > 0
          ? (point - base) / grid
          : (point - base) * transform.mmPerUnit;

  static String shown(double value, {int decimals = 2}) {
    final fixed = value.toStringAsFixed(decimals);
    final rounded =
        fixed.startsWith('-') && double.parse(fixed) == 0
            ? fixed.substring(1)
            : fixed;
    return Languages.decimal(rounded, Languages.current);
  }

  static final _pair = RegExp(r'^([^\s,;<]+)(\s*[,;<]\s*|\s+)([^\s,;<]+)$');
  static final _decimalPair = RegExp(r'^([^\s;<]+)(\s*[;<]\s*|\s+)([^\s;<]+)$');

  Vec2? parse(String text, {Vec2? last}) {
    var value = text.trim();
    var origin = base;
    if (value.startsWith('@')) {
      if (last == null) return null;
      origin = last;
      value = value.substring(1).trimLeft();
    } else if (value.startsWith('!')) {
      origin = Vec2.zero;
      value = value.substring(1).trimLeft();
    }
    // A lone comma still separates X and Y, including in "3, 5".
    final pair = _pair.firstMatch(value) ?? _decimalPair.firstMatch(value);
    if (pair == null) return null;
    final a = double.tryParse(pair[1]!.replaceAll(',', '.'));
    final b = double.tryParse(pair[3]!.replaceAll(',', '.'));
    if (a == null || b == null || !a.isFinite || !b.isFinite) return null;
    final delta =
        pair[2]!.contains('<') ? Vec2(a, 0).rotated(-(b % 360)) : Vec2(a, b);
    final point = origin + delta / transform.mmPerUnit;
    return point.x.abs() <= ProjectLimits.maxCoordinate &&
            point.y.abs() <= ProjectLimits.maxCoordinate
        ? point
        : null;
  }

  bool contains(Vec2 point) =>
      point.x >= 0 &&
      point.x <= transform.sheetSize.x &&
      point.y >= 0 &&
      point.y <= transform.sheetSize.y;

  Vec2 start({Vec2? pointer, Vec2? last}) {
    final size = transform.sheetSize;
    final seed = pointer ?? last ?? size / 2;
    double axis(double value, double origin, double extent) {
      if (!increment.isFinite || increment <= 0) {
        return value.clamp(0, extent).toDouble();
      }
      final first = (-origin / increment).ceilToDouble();
      final end = ((extent - origin) / increment).floorToDouble();
      if (end < first) return value.clamp(0, extent).toDouble();
      final steps = ((value - origin) / increment).roundToDouble().clamp(
        first,
        end,
      );
      return (origin + steps * increment).clamp(0, extent).toDouble();
    }

    return Vec2(axis(seed.x, base.x, size.x), axis(seed.y, base.y, size.y));
  }

  Vec2 step(Vec2 point, Vec2 direction) {
    if (!increment.isFinite || increment <= 0) return point;
    final next = point + direction * increment;
    final size = transform.sheetSize;
    final bounded = Vec2(
      next.x.clamp(0, size.x).toDouble(),
      next.y.clamp(0, size.y).toDouble(),
    );
    // A partial step at a paper edge would shift every subsequent step.
    return next.distanceSquaredTo(bounded) < 1e-16 ? bounded : point;
  }

  Vec2 jump(Vec2 point, Vec2 direction, Iterable<Vec2> candidates) {
    var best = point;
    var bestScore = double.infinity;
    var inCone = false;
    for (final p in candidates) {
      if (!contains(p)) continue;
      final d = p - point;
      final forward = d.x * direction.x + d.y * direction.y;
      if (forward <= 1e-8) continue;
      final side = (d.y * direction.x - d.x * direction.y).abs();
      final inside = side <= forward;
      if (inCone && !inside) continue;
      final score = forward + 2 * side;
      if (inside != inCone ||
          score < bestScore ||
          score == bestScore &&
              (p.x < best.x || p.x == best.x && p.y < best.y)) {
        best = p;
        bestScore = score;
        inCone = inside;
      }
    }
    return best;
  }
}
