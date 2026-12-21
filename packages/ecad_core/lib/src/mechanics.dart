// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'model.dart';

const mountingTolerance = 1e-8;

enum MountingProjection {
  front,
  rear,
  drilling,
  rearDrilling;

  bool get mirrored => this == rear || this == rearDrilling;
  bool get holesOnly => this == drilling || this == rearDrilling;
  CoreText get label => switch (this) {
    front => Msg.viewFront,
    rear => Msg.viewRear,
    drilling => Msg.viewDrill,
    rearDrilling => Msg.viewRearDrill,
  };
}

final class MountingOpening {
  const MountingOpening({
    required this.id,
    required this.centerMm,
    required this.widthMm,
    this.heightMm,
    this.ownerId,
    this.clearanceMm,
  });

  final String id;
  final Vec2 centerMm;
  final double widthMm;
  final double? heightMm, clearanceMm;
  final String? ownerId;
  bool get round => heightMm == null;

  MountingOpening remap(String newId, String? owner) => MountingOpening(
    id: newId,
    centerMm: centerMm,
    widthMm: widthMm,
    heightMm: heightMm,
    clearanceMm: clearanceMm,
    ownerId: owner,
  );
  Map<String, Object> toJson() => {
    'id': id,
    'centerMm': centerMm.toJson(),
    'widthMm': widthMm,
    if (heightMm != null) 'heightMm': heightMm!,
    if (ownerId != null) 'ownerId': ownerId!,
    if (clearanceMm != null) 'clearanceMm': clearanceMm!,
  };
  factory MountingOpening.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaMachining,
      allowed: const {
        'id',
        'centerMm',
        'widthMm',
        'heightMm',
        'ownerId',
        'clearanceMm',
      },
    );
    return MountingOpening(
      id: jsonString(map, 'id', max: 128),
      centerMm: Vec2.fromJson(map['centerMm']),
      widthMm: jsonNumber(map, 'widthMm'),
      heightMm:
          map.containsKey('heightMm') ? jsonNumber(map, 'heightMm') : null,
      ownerId:
          map.containsKey('ownerId')
              ? jsonString(map, 'ownerId', max: 128)
              : null,
      clearanceMm:
          map.containsKey('clearanceMm')
              ? jsonNumber(map, 'clearanceMm')
              : null,
    );
  }
}

final class Busbar {
  const Busbar({
    required this.id,
    required this.conductor,
    required this.startMm,
    required this.lengthMm,
    required this.widthMm,
    this.thicknessMm,
    this.clearanceMm,
    this.lossWatts,
    this.axis = RailAxis.horizontal,
    this.materialComponentId,
  });
  final String id, conductor;
  final Vec2 startMm;
  final RailAxis axis;
  final double lengthMm, widthMm;
  final double? thicknessMm, clearanceMm, lossWatts;
  final String? materialComponentId;
  bool get vertical => axis == RailAxis.vertical;
  Vec2 get endMm =>
      startMm + (vertical ? Vec2(0, lengthMm) : Vec2(lengthMm, 0));
  RectUnits get bounds => RectUnits(
    x: startMm.x - (vertical ? widthMm / 2 : 0),
    y: startMm.y - (vertical ? 0 : widthMm / 2),
    width: vertical ? widthMm : lengthMm,
    height: vertical ? lengthMm : widthMm,
  );
  RectUnits get envelope => expandedMm(bounds, clearanceMm ?? 0);
  Busbar copyWith({
    String? id,
    Vec2? startMm,
    Object? materialComponentId = unchanged,
  }) => Busbar(
    id: id ?? this.id,
    conductor: conductor,
    startMm: startMm ?? this.startMm,
    axis: axis,
    lengthMm: lengthMm,
    widthMm: widthMm,
    thicknessMm: thicknessMm,
    clearanceMm: clearanceMm,
    lossWatts: lossWatts,
    materialComponentId:
        identical(materialComponentId, unchanged)
            ? this.materialComponentId
            : materialComponentId as String?,
  );
  Map<String, Object> toJson() => {
    'id': id,
    'conductor': conductor,
    'axis': axis.name,
    'startMm': startMm.toJson(),
    'lengthMm': lengthMm,
    'widthMm': widthMm,
    if (thicknessMm != null) 'thicknessMm': thicknessMm!,
    if (clearanceMm != null) 'clearanceMm': clearanceMm!,
    if (lossWatts != null) 'lossWatts': lossWatts!,
    if (materialComponentId != null)
      'materialComponentId': materialComponentId!,
  };
  factory Busbar.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaBusbar,
      allowed: const {
        'id',
        'conductor',
        'axis',
        'startMm',
        'lengthMm',
        'widthMm',
        'thicknessMm',
        'clearanceMm',
        'lossWatts',
        'materialComponentId',
      },
    );
    return Busbar(
      id: jsonString(map, 'id', max: 128),
      conductor: jsonString(map, 'conductor', max: 200),
      startMm: Vec2.fromJson(map['startMm']),
      axis: jsonEnum(map, 'axis', RailAxis.values),
      lengthMm: jsonNumber(map, 'lengthMm'),
      widthMm: jsonNumber(map, 'widthMm'),
      thicknessMm:
          map.containsKey('thicknessMm')
              ? jsonNumber(map, 'thicknessMm')
              : null,
      clearanceMm:
          map.containsKey('clearanceMm')
              ? jsonNumber(map, 'clearanceMm')
              : null,
      lossWatts:
          map.containsKey('lossWatts') ? jsonNumber(map, 'lossWatts') : null,
      materialComponentId:
          map.containsKey('materialComponentId')
              ? jsonString(map, 'materialComponentId', max: 128)
              : null,
    );
  }
}

enum MeasureAxis { horizontal, vertical, aligned }

final class MountingMeasure {
  const MountingMeasure({
    required this.id,
    required this.fromMm,
    required this.toMm,
    this.axis = MeasureAxis.aligned,
    required this.offsetMm,
  });
  final String id;
  final Vec2 fromMm, toMm;
  final MeasureAxis axis;
  final double offsetMm;
  Vec2 get span => switch (axis) {
    MeasureAxis.horizontal => Vec2(toMm.x - fromMm.x, 0),
    MeasureAxis.vertical => Vec2(0, toMm.y - fromMm.y),
    MeasureAxis.aligned => toMm - fromMm,
  };
  double get lengthMm => span.length;
  Vec2 get lineStart {
    final normal = switch (axis) {
      MeasureAxis.horizontal => const Vec2(0, 1),
      MeasureAxis.vertical => const Vec2(1, 0),
      MeasureAxis.aligned => Vec2(-span.y, span.x) / lengthMm,
    };
    return fromMm + normal * offsetMm;
  }

  Vec2 get lineEnd => lineStart + span;
  List<({String kind, Vec2 a, Vec2 b})> strokes(double unitsPerMm, int lane) {
    final v = span / lengthMm;
    final shift = Vec2(-v.y, v.x) * (lane * 24 / unitsPerMm);
    final tick = Vec2(v.x + v.y, v.y - v.x) * (3 / unitsPerMm);
    final a = lineStart + shift, b = lineEnd + shift;
    return [
      (kind: 'measure-line', a: a, b: b),
      if (fromMm != a) (kind: 'measure-extension', a: fromMm, b: a),
      if (toMm != b) (kind: 'measure-extension', a: toMm, b: b),
      for (final point in [a, b])
        (kind: 'measure-tick', a: point - tick, b: point + tick),
    ];
  }

  MountingMeasure remap(String newId) => MountingMeasure(
    id: newId,
    fromMm: fromMm,
    toMm: toMm,
    axis: axis,
    offsetMm: offsetMm,
  );
  Map<String, Object> toJson() => {
    'id': id,
    'fromMm': fromMm.toJson(),
    'toMm': toMm.toJson(),
    'axis': axis.name,
    'offsetMm': offsetMm,
  };
  factory MountingMeasure.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaMeasure,
      allowed: const {'id', 'fromMm', 'toMm', 'axis', 'offsetMm'},
    );
    return MountingMeasure(
      id: jsonString(map, 'id', max: 128),
      fromMm: Vec2.fromJson(map['fromMm']),
      toMm: Vec2.fromJson(map['toMm']),
      axis: jsonEnum(map, 'axis', MeasureAxis.values),
      offsetMm: jsonNumber(map, 'offsetMm'),
    );
  }
}

RectUnits expandedMm(RectUnits r, double d) => RectUnits(
  x: r.x - d,
  y: r.y - d,
  width: r.width + 2 * d,
  height: r.height + 2 * d,
);

typedef MountingAnchor = ({Vec2 origin, double rotation});

final class DrillingPoint {
  DrillingPoint(
    this.opening,
    this.centerMm,
    this.widthMm,
    this.heightMm,
    this.fromBottomMm,
  );
  final MountingOpening opening;
  final Vec2 centerMm;
  final double widthMm, heightMm, fromBottomMm;
  String get id => opening.id;
  bool get round => opening.round;
  double get gap => opening.clearanceMm ?? 0;
  RectUnits get bounds => RectUnits(
    x: centerMm.x - widthMm / 2,
    y: centerMm.y - heightMm / 2,
    width: widthMm,
    height: heightMm,
  );
  RectUnits get envelope => expandedMm(bounds, gap);
  MountingOpening onSurface() => MountingOpening(
    id: id,
    centerMm: centerMm,
    widthMm: widthMm,
    heightMm: round ? null : heightMm,
    clearanceMm: opening.clearanceMm,
  );

  bool hits(RectUnits box, {double clearance = 0, bool includeGap = true}) {
    final d = math.max(includeGap ? gap : 0.0, clearance);
    if (!round) {
      final r = expandedMm(bounds, d);
      return r.x < box.x + box.width - mountingTolerance &&
          r.x + r.width > box.x + mountingTolerance &&
          r.y < box.y + box.height - mountingTolerance &&
          r.y + r.height > box.y + mountingTolerance;
    }
    final nearest = Vec2(
      centerMm.x.clamp(box.x, box.x + box.width).toDouble(),
      centerMm.y.clamp(box.y, box.y + box.height).toDouble(),
    );
    return nearest.distanceTo(centerMm) < widthMm / 2 + d - mountingTolerance;
  }

  bool obstructedBy(RectUnits body, RectUnits envelope) =>
      hits(body) || hits(envelope, includeGap: false);

  bool overlaps(DrillingPoint other) {
    if (round && other.round)
      return centerMm.distanceTo(other.centerMm) <
          (widthMm + other.widthMm) / 2 +
              math.max(gap, other.gap) -
              mountingTolerance;
    return round
        ? hits(other.bounds, clearance: other.gap)
        : other.hits(bounds, clearance: gap);
  }
}

final class MountingGeometry {
  MountingGeometry(this.layout);
  final MountingLayout layout;
  late final anchors = <String, MountingAnchor>{
    for (final p in layout.placements)
      p.id: (origin: p.centerMm, rotation: p.rotation),
    for (final r in layout.rails)
      r.id: (origin: r.startMm, rotation: r.vertical ? 90.0 : 0.0),
    for (final b in layout.busbars)
      b.id: (origin: b.startMm, rotation: b.vertical ? 90.0 : 0.0),
  };
  DrillingPoint? resolve(MountingOpening hole) {
    final owner = hole.ownerId == null ? null : anchors[hole.ownerId];
    if (hole.ownerId != null && owner == null) return null;
    return at(hole, owner);
  }

  DrillingPoint at(MountingOpening hole, MountingAnchor? owner) {
    final center =
        owner == null
            ? hole.centerMm
            : owner.origin + hole.centerMm.rotated(owner.rotation);
    final swap = owner != null && owner.rotation % 180 != 0;
    final height = hole.heightMm ?? hole.widthMm;
    return DrillingPoint(
      hole,
      center,
      swap ? height : hole.widthMm,
      swap ? hole.widthMm : height,
      layout.heightMm - center.y,
    );
  }

  List<MountingOpening> withoutOwner(String ownerId, {required bool keep}) => [
    for (final h in layout.openings)
      if (h.ownerId != ownerId) h else if (keep) resolve(h)!.onSurface(),
  ];

  late final holes = List<DrillingPoint>.unmodifiable(
    layout.openings.map(resolve).whereType<DrillingPoint>(),
  );
}
