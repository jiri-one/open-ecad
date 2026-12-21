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
    this.minHeightMm,
    this.maxHeightMm,
    this.railType,
  });
  final MountingMargins clearanceMm;
  final double frontMm;
  final double? lossWatts;
  final bool heatSensitive;
  final CableEntry? entry;
  final double? minHeightMm, maxHeightMm;
  final String? railType;

  bool get requiresHeight => minHeightMm != null || maxHeightMm != null;
  bool get validHeight =>
      (minHeightMm == null ||
          minHeightMm! >= 0 && minHeightMm! <= ProjectLimits.maxCoordinate) &&
      (maxHeightMm == null ||
          maxHeightMm! >= (minHeightMm ?? 0) &&
              maxHeightMm! <= ProjectLimits.maxCoordinate);
  bool get validType => validRailType(railType);
  bool accepts(DinRail rail) =>
      railType == null ||
      railType!.trim().toLowerCase() == rail.profileType?.trim().toLowerCase();

  bool get valid =>
      validHeight &&
      validType &&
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
      entry == null &&
      !requiresHeight &&
      railType == null;

  Map<String, Object> toJson() => {
    if (!clearanceMm.isEmpty) 'clearanceMm': clearanceMm.toJson(),
    if (frontMm != 0) 'frontMm': frontMm,
    if (lossWatts != null) 'lossWatts': lossWatts!,
    if (heatSensitive) 'heatSensitive': true,
    if (entry != null) 'entry': entry!.name,
    if (minHeightMm != null) 'minHeightMm': minHeightMm!,
    if (maxHeightMm != null) 'maxHeightMm': maxHeightMm!,
    if (railType != null) 'railType': railType!,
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
        'minHeightMm',
        'maxHeightMm',
        'railType',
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
      minHeightMm:
          map.containsKey('minHeightMm')
              ? jsonNumber(map, 'minHeightMm')
              : null,
      maxHeightMm:
          map.containsKey('maxHeightMm')
              ? jsonNumber(map, 'maxHeightMm')
              : null,
      railType:
          map.containsKey('railType') ? jsonString(map, 'railType') : null,
      entry:
          map.containsKey('entry')
              ? jsonEnum(map, 'entry', CableEntry.values)
              : null,
    );
  }
}

bool validRailType(String? name) =>
    name == null ||
    name.trim().isNotEmpty && name.length <= 200 && !name.contains('\u0000');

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
    this.profileType,
  });
  final String id, name;
  final Vec2 startMm;
  final RailAxis axis;
  final double lengthMm, widthMm, reserveStartMm, reserveEndMm;
  final double? depthMm;
  final String? materialComponentId, profileType;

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

  DinRail copyWith({
    String? id,
    Vec2? startMm,
    Object? materialComponentId = unchanged,
    Object? profileType = unchanged,
  }) => DinRail(
    id: id ?? this.id,
    name: name,
    axis: axis,
    profileType:
        identical(profileType, unchanged)
            ? this.profileType
            : profileType as String?,
    startMm: startMm ?? this.startMm,
    lengthMm: lengthMm,
    widthMm: widthMm,
    depthMm: depthMm,
    reserveStartMm: reserveStartMm,
    reserveEndMm: reserveEndMm,
    materialComponentId:
        identical(materialComponentId, unchanged)
            ? this.materialComponentId
            : materialComponentId as String?,
  );

  DinRail remap(String newId, Map<String, String> components) => copyWith(
    id: newId,
    materialComponentId:
        materialComponentId == null ? null : components[materialComponentId]!,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'axis': axis.name,
    if (profileType != null) 'profileType': profileType!,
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
        'profileType',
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
      profileType:
          map.containsKey('profileType')
              ? jsonString(map, 'profileType')
              : null,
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

enum DoorHinge { none, left, right }

final class CabinetWiring {
  const CabinetWiring({
    this.reserveMm = 0,
    this.hinge = DoorHinge.none,
    this.loopMm = 200,
  });
  final double reserveMm, loopMm;
  final DoorHinge hinge;

  Map<String, Object> toJson() => {
    'reserveMm': reserveMm,
    'hinge': hinge.name,
    'loopMm': loopMm,
  };
  factory CabinetWiring.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.cabinetWiring,
      allowed: const {'reserveMm', 'hinge', 'loopMm'},
    );
    return CabinetWiring(
      reserveMm: jsonNumber(map, 'reserveMm'),
      hinge: jsonEnum(map, 'hinge', DoorHinge.values),
      loopMm: jsonNumber(map, 'loopMm'),
    );
  }
}

final class CableDuct {
  const CableDuct({
    required this.id,
    required this.name,
    required this.materialComponentId,
    required this.startMm,
    required this.lengthMm,
    this.axis = RailAxis.horizontal,
    this.limitPercent = 50,
  });
  final String id, name, materialComponentId;
  final Vec2 startMm;
  final double lengthMm, limitPercent;
  final RailAxis axis;
  bool get vertical => axis == RailAxis.vertical;

  CableDuct remap(String id, String stock) => CableDuct(
    id: id,
    name: name,
    materialComponentId: stock,
    startMm: startMm,
    lengthMm: lengthMm,
    axis: axis,
    limitPercent: limitPercent,
  );
  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'materialComponentId': materialComponentId,
    'startMm': startMm.toJson(),
    'lengthMm': lengthMm,
    'axis': axis.name,
    'limitPercent': limitPercent,
  };
  factory CableDuct.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.cableDuct,
      allowed: const {
        'id',
        'name',
        'materialComponentId',
        'startMm',
        'lengthMm',
        'axis',
        'limitPercent',
      },
    );
    return CableDuct(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name', max: 200),
      materialComponentId: jsonString(map, 'materialComponentId', max: 128),
      startMm: Vec2.fromJson(map['startMm']),
      lengthMm: jsonNumber(map, 'lengthMm'),
      axis: jsonEnum(map, 'axis', RailAxis.values),
      limitPercent: jsonNumber(map, 'limitPercent', fallback: 50),
    );
  }
}

final class InstalledDuct {
  const InstalledDuct(this.duct, this.article);
  final CableDuct duct;
  final Article article;
  double get widthMm => article.dimensionsMm!.width!;
  double get depthMm => article.dimensionsMm!.depth!;
  double get areaMm2 => article.ductAreaMm2!;
  RectUnits get bounds => RectUnits(
    x: duct.startMm.x - (duct.vertical ? widthMm / 2 : 0),
    y: duct.startMm.y - (duct.vertical ? 0 : widthMm / 2),
    width: duct.vertical ? widthMm : duct.lengthMm,
    height: duct.vertical ? duct.lengthMm : widthMm,
  );
}
