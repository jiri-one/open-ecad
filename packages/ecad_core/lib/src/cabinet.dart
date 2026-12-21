// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

enum RailAxis { horizontal, vertical }

enum CableEntry { top, bottom, unknown }

class MountingMargins {
  const MountingMargins({
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });
  final double left, top, right, bottom;

  bool get isEmpty => left == 0 && top == 0 && right == 0 && bottom == 0;
  bool get valid => [
    left,
    top,
    right,
    bottom,
  ].every((v) => v >= 0 && v <= ProjectLimits.maxCoordinate);

  MountingMargins rotated(double rotation) => switch (rotation) {
    90 => MountingMargins(left: bottom, top: left, right: top, bottom: right),
    180 => MountingMargins(left: right, top: bottom, right: left, bottom: top),
    270 => MountingMargins(left: top, top: right, right: bottom, bottom: left),
    _ => this,
  };

  RectUnits expand(RectUnits box) => RectUnits(
    x: box.x - left,
    y: box.y - top,
    width: box.width + left + right,
    height: box.height + top + bottom,
  );

  Map<String, Object> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  factory MountingMargins.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaMountingMargins,
      allowed: const {'left', 'top', 'right', 'bottom'},
    );
    return MountingMargins(
      left: jsonNumber(map, 'left', fallback: 0),
      top: jsonNumber(map, 'top', fallback: 0),
      right: jsonNumber(map, 'right', fallback: 0),
      bottom: jsonNumber(map, 'bottom', fallback: 0),
    );
  }
}

class MountingRequirements {
  const MountingRequirements({
    this.clearanceMm = const MountingMargins(),
    this.frontMm = 0,
    this.lossWatts,
    this.heatSensitive = false,
    this.entry,
  });
  final MountingMargins clearanceMm;
  final double frontMm;
  final double? lossWatts;
  final bool heatSensitive;
  final CableEntry? entry;

  bool get valid =>
      clearanceMm.valid &&
      frontMm >= 0 &&
      frontMm <= ProjectLimits.maxCoordinate &&
      (lossWatts == null ||
          lossWatts! >= 0 && lossWatts! <= ProjectLimits.maxCoordinate);

  bool get isEmpty =>
      clearanceMm.isEmpty &&
      frontMm == 0 &&
      lossWatts == null &&
      !heatSensitive &&
      entry == null;

  Map<String, Object> toJson() => {
    if (!clearanceMm.isEmpty) 'clearanceMm': clearanceMm.toJson(),
    if (frontMm != 0) 'frontMm': frontMm,
    if (lossWatts != null) 'lossWatts': lossWatts!,
    if (heatSensitive) 'heatSensitive': true,
    if (entry != null) 'entry': entry!.name,
  };

  factory MountingRequirements.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaMountingRequirements,
      allowed: const {
        'clearanceMm',
        'frontMm',
        'lossWatts',
        'heatSensitive',
        'entry',
      },
    );
    return MountingRequirements(
      clearanceMm:
          map.containsKey('clearanceMm')
              ? MountingMargins.fromJson(map['clearanceMm'])
              : const MountingMargins(),
      frontMm: jsonNumber(map, 'frontMm', fallback: 0),
      lossWatts:
          map.containsKey('lossWatts') ? jsonNumber(map, 'lossWatts') : null,
      heatSensitive: jsonBool(map, 'heatSensitive', fallback: false),
      entry:
          map.containsKey('entry')
              ? jsonEnum(map, 'entry', CableEntry.values)
              : null,
    );
  }
}

class DinRail {
  const DinRail({
    required this.id,
    required this.name,
    required this.startMm,
    required this.lengthMm,
    required this.widthMm,
    this.axis = RailAxis.horizontal,
    this.depthMm,
    this.reserveStartMm = 0,
    this.reserveEndMm = 0,
    this.materialComponentId,
  });
  final String id, name;
  final Vec2 startMm;
  final RailAxis axis;
  final double lengthMm, widthMm, reserveStartMm, reserveEndMm;
  final double? depthMm;
  final String? materialComponentId;

  bool get vertical => axis == RailAxis.vertical;
  Vec2 point(double offset) =>
      startMm + (vertical ? Vec2(0, offset) : Vec2(offset, 0));
  double offsetOf(Vec2 center) =>
      vertical ? center.y - startMm.y : center.x - startMm.x;
  RectUnits segment(double start, double end) =>
      vertical
          ? RectUnits(
            x: startMm.x - widthMm / 2,
            y: startMm.y + start,
            width: widthMm,
            height: end - start,
          )
          : RectUnits(
            x: startMm.x + start,
            y: startMm.y - widthMm / 2,
            width: end - start,
            height: widthMm,
          );

  RectUnits get bounds => segment(0, lengthMm);

  DinRail remap(String newId, Map<String, String> components) => DinRail(
    id: newId,
    name: name,
    axis: axis,
    startMm: startMm,
    lengthMm: lengthMm,
    widthMm: widthMm,
    depthMm: depthMm,
    reserveStartMm: reserveStartMm,
    reserveEndMm: reserveEndMm,
    materialComponentId:
        materialComponentId == null ? null : components[materialComponentId]!,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'axis': axis.name,
    'startMm': startMm.toJson(),
    'lengthMm': lengthMm,
    'widthMm': widthMm,
    if (depthMm != null) 'depthMm': depthMm!,
    'reserveStartMm': reserveStartMm,
    'reserveEndMm': reserveEndMm,
    if (materialComponentId != null)
      'materialComponentId': materialComponentId!,
  };

  factory DinRail.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaDinRail,
      allowed: const {
        'id',
        'name',
        'axis',
        'startMm',
        'lengthMm',
        'widthMm',
        'depthMm',
        'reserveStartMm',
        'reserveEndMm',
        'materialComponentId',
      },
    );
    return DinRail(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name', max: 200),
      axis: jsonEnum(map, 'axis', RailAxis.values),
      startMm: Vec2.fromJson(map['startMm']),
      lengthMm: jsonNumber(map, 'lengthMm'),
      widthMm: jsonNumber(map, 'widthMm'),
      depthMm: map.containsKey('depthMm') ? jsonNumber(map, 'depthMm') : null,
      reserveStartMm: jsonNumber(map, 'reserveStartMm', fallback: 0),
      reserveEndMm: jsonNumber(map, 'reserveEndMm', fallback: 0),
      materialComponentId:
          map.containsKey('materialComponentId')
              ? jsonString(map, 'materialComponentId', max: 128)
              : null,
    );
  }
}

extension CabinetMaterial on Component {
  bool get canBeRailStock =>
      usage == ComponentUsage.installed &&
      kind == ComponentKind.material &&
      quantity.unit == QuantityUnit.metre &&
      cable == null;
  bool get canBeCabinetPart =>
      usage == ComponentUsage.installed &&
      kind == ComponentKind.physical &&
      !auxiliaryOnly;
}
