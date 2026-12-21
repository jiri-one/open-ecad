// SPDX-License-Identifier: GPL-3.0-or-later
part of 'drawing_frames.dart';

RectMm _borderRect(SizeMm paper, FrameMargins m) => RectMm(
  x: m.left,
  y: m.top,
  width: paper.width - m.left - m.right,
  height: paper.height - m.top - m.bottom,
);

class FrameAddress {
  const FrameAddress(this.column, this.row);
  final int column;
  final String row;
  String get label => '$row$column';
}

class FrameGrid {
  FrameGrid._(RectMm border, ResolvedFrame frame)
    : _x = _Axis(
        border.x,
        border.width,
        frame.template.zones,
        frame.template.zones.columns,
      ),
      _y = _Axis(
        border.y,
        border.height,
        frame.template.zones,
        frame.template.zones.rows,
      ),
      _offset = frame.columnOffset;
  final _Axis _x, _y;
  final int _offset;
  int get columns => _x.count;
  int get rows => _y.count;
  String column(int index) => '${_offset + index + 1}';

  String row(int index) {
    // I and O can be mistaken for 1 and 0 on a printed sheet.
    const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
    var result = '';
    do {
      result = letters[index % letters.length] + result;
      index = index ~/ letters.length - 1;
    } while (index >= 0);
    return result;
  }

  FrameAddress atMm(Vec2 point) =>
      FrameAddress(_offset + _x.index(point.x) + 1, row(_y.index(point.y)));
}

class _Axis {
  _Axis(this.start, this.length, FrameZones zones, int divisions) {
    if (!_positive(length) || divisions < 1)
      _fail(Msg.frameCoordinateZonesAreTooSmall);
    if (zones.pitch == FramePitch.custom) {
      count = divisions;
      step = length / divisions;
    } else {
      step = zones.pitch.mm.toDouble();
      count = (length / step).round().clamp(
        1,
        (FrameLimits.dimensionMm / step).ceil(),
      );
    }
    if (edge(1) - start < zones.fontSizeMm ||
        (count > 2 && step < zones.fontSizeMm)) {
      _fail(Msg.frameCoordinateZonesAreTooSmall);
    }
  }

  final double start, length;
  late final double step;
  late final int count;

  // Sheet conversion can move an exact edge by a few ulps.
  double get _tolerance => length * 1e-14;

  bool contains(double position) =>
      position >= start - _tolerance && position <= start + length + _tolerance;

  // Keep the nominal pitch in the interior and share the remainder between both ends.
  double edge(int i) {
    if (i == 0) return start;
    if (i == count) return start + length;
    return start + length / 2 + (i - count / 2) * step;
  }

  int index(double position) {
    var low = 0, high = count;
    while (low + 1 < high) {
      final mid = (low + high) ~/ 2;
      if (position < edge(mid) - _tolerance) {
        high = mid;
      } else {
        low = mid;
      }
    }
    return low;
  }
}

FrameAddress? frameAddress(
  EcadProject project,
  Sheet sheet,
  Vec2 point, {
  bool clamp = true,
}) {
  final frame = resolveSheetFrame(project, sheet);
  if (frame == null || !frame.zones) return null;
  final border = _borderRect(sheet.paperSizeMm, frame.template.marginsMm);
  final mm = SheetTransform(sheet).toPaperMm(point);
  final grid = FrameGrid._(border, frame);
  if (!clamp && (!grid._x.contains(mm.x) || !grid._y.contains(mm.y))) {
    return null;
  }
  return grid.atMm(mm);
}

// References can target many sheets. Count prefixes once per immutable project.
final _offsets = Expando<Map<String, int>>();

Map<String, int> _columnOffsets(EcadProject project) {
  final result = <String, int>{}, counts = <String, int>{};
  for (final sheet in project.pages) {
    final frame = _resolveFrame(project, sheet);
    if (frame == null || !frame.zones) continue;
    final zones = frame.template.zones;
    final border = _borderRect(sheet.paperSizeMm, frame.template.marginsMm);
    final columns = _Axis(border.x, border.width, zones, zones.columns).count;
    final paths = sheet.structure.paths;
    for (final mode in FrameNumbering.values.skip(1)) {
      final depth = switch (mode) {
        FrameNumbering.project || FrameNumbering.sheet => 0,
        FrameNumbering.function => 1,
        FrameNumbering.location => 2,
        FrameNumbering.product => 3,
      };
      final key = jsonEncode([
        for (final path in paths.take(depth)) path.map(referenceKey).toList(),
      ]);
      final offset = counts[key] ?? 0;
      if (mode == zones.numbering) result[sheet.id] = offset;
      counts[key] = offset + columns;
    }
  }
  return result;
}
