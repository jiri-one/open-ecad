// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

final class CableEnd {
  const CableEnd({
    this.componentId,
    this.externalTarget,
    this.glandComponentId,
  });

  final String? componentId;
  final String? externalTarget;
  final String? glandComponentId;

  bool references(String id) => componentId == id || glandComponentId == id;

  CableEnd remap(Map<String, String> componentIds) => CableEnd(
    componentId: componentId == null ? null : componentIds[componentId]!,
    externalTarget: externalTarget,
    glandComponentId:
        glandComponentId == null ? null : componentIds[glandComponentId]!,
  );

  Map<String, Object> toJson() => {
    if (componentId != null) 'componentId': componentId!,
    if (externalTarget != null) 'externalTarget': externalTarget!,
    if (glandComponentId != null) 'glandComponentId': glandComponentId!,
  };

  factory CableEnd.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaCableEnd,
      allowed: const {'componentId', 'externalTarget', 'glandComponentId'},
    );
    return CableEnd(
      componentId:
          map['componentId'] == null
              ? null
              : jsonString(map, 'componentId', max: 128),
      externalTarget:
          map['externalTarget'] == null
              ? null
              : jsonString(map, 'externalTarget'),
      glandComponentId:
          map['glandComponentId'] == null
              ? null
              : jsonString(map, 'glandComponentId', max: 128),
    );
  }
}

final class CableSpec {
  const CableSpec({
    required this.type,
    required this.coreCount,
    this.from = const CableEnd(),
    this.to = const CableEnd(),
  });

  final String type;
  final int coreCount;
  final CableEnd from;
  final CableEnd to;

  CableSpec remap(Map<String, String> componentIds) =>
      copyWith(from: from.remap(componentIds), to: to.remap(componentIds));

  CableSpec copyWith({
    String? type,
    int? coreCount,
    CableEnd? from,
    CableEnd? to,
  }) => CableSpec(
    type: type ?? this.type,
    coreCount: coreCount ?? this.coreCount,
    from: from ?? this.from,
    to: to ?? this.to,
  );

  Map<String, Object> toJson() => {
    'type': type,
    'coreCount': coreCount,
    'from': from.toJson(),
    'to': to.toJson(),
  };

  factory CableSpec.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaCable,
      allowed: const {'type', 'coreCount', 'from', 'to'},
    );
    return CableSpec(
      type: jsonString(map, 'type'),
      coreCount: jsonInteger(map, 'coreCount'),
      from: CableEnd.fromJson(map['from']),
      to: CableEnd.fromJson(map['to']),
    );
  }
}

extension CableInventory on Component {
  bool get canTerminateCable =>
      usage == ComponentUsage.installed && kind == ComponentKind.physical;

  bool get canBeCableGland =>
      usage == ComponentUsage.installed &&
      kind == ComponentKind.material &&
      quantity.unit == QuantityUnit.piece &&
      quantity.baseUnits == 1;
}
