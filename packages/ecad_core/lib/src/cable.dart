// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

final class CableEnd {
  const CableEnd({
    this.componentId,
    this.externalTarget,
    this.glandComponentId,
    this.glandHole = 1,
  });

  final String? componentId;
  final String? externalTarget;
  final String? glandComponentId;
  final int glandHole;

  bool references(String id) => componentId == id || glandComponentId == id;

  CableEnd remap(Map<String, String> componentIds) => CableEnd(
    componentId: componentId == null ? null : componentIds[componentId]!,
    externalTarget: externalTarget,
    glandComponentId:
        glandComponentId == null ? null : componentIds[glandComponentId]!,
    glandHole: glandHole,
  );

  Map<String, Object> toJson() => {
    if (componentId != null) 'componentId': componentId!,
    if (externalTarget != null) 'externalTarget': externalTarget!,
    if (glandComponentId != null) 'glandComponentId': glandComponentId!,
    if (glandHole != 1) 'glandHole': glandHole,
  };

  factory CableEnd.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaCableEnd,
      allowed: const {
        'componentId',
        'externalTarget',
        'glandComponentId',
        'glandHole',
      },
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
      glandHole: jsonInteger(map, 'glandHole', fallback: 1),
    );
  }
}

enum ShieldTermination {
  open(Msg.shieldOpen),
  from(Msg.shieldFrom),
  to(Msg.shieldTo),
  both(Msg.shieldBoth);

  const ShieldTermination(this.label);
  final CoreText label;
}

final class CableShield {
  const CableShield(this.id, this.termination);
  final String id;
  final ShieldTermination termination;

  Map<String, Object> toJson() => {'id': id, 'termination': termination.name};

  factory CableShield.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.cableShield,
      allowed: const {'id', 'termination'},
    );
    return CableShield(
      jsonString(map, 'id', max: 128),
      jsonEnum(map, 'termination', ShieldTermination.values),
    );
  }
}

final class CoreConnection {
  const CoreConnection(this.wireId, this.from, this.to);
  // Parallel conductors can have the same endpoints. A cut can retain the wire ID.
  final String wireId;
  final WireEndpoint from, to;
  bool joins(WireEndpoint? a, WireEndpoint? b) =>
      a == from && b == to || b == from && a == to;

  Map<String, Object> toJson() => {
    'wireId': wireId,
    'from': from.toJson(),
    'to': to.toJson(),
  };

  factory CoreConnection.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.cableCore,
      allowed: const {'wireId', 'from', 'to'},
    );
    return CoreConnection(
      jsonString(map, 'wireId', max: 1024),
      WireEndpoint.fromJson(map['from']),
      WireEndpoint.fromJson(map['to']),
    );
  }
}

final class CableCore {
  const CableCore(this.id, this.name, [this.connection]);
  final String id, name;
  final CoreConnection? connection;

  CableCore rename(String value) => CableCore(id, value.trim(), connection);
  CableCore assign(CoreConnection? value) => CableCore(id, name, value);

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    if (connection != null) 'connection': connection!.toJson(),
  };

  factory CableCore.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.cableCore,
      allowed: const {'id', 'name', 'connection'},
    );
    return CableCore(
      jsonString(map, 'id', max: 128),
      jsonString(map, 'name', max: 64),
      map['connection'] == null
          ? null
          : CoreConnection.fromJson(map['connection']),
    );
  }
}

final class CableCores {
  CableCores(Iterable<CableCore> rows) : rows = List.unmodifiable(rows);
  final List<CableCore> rows;
}

final class CableSpec {
  const CableSpec({
    required this.type,
    required this.coreCount,
    this.from = const CableEnd(),
    this.to = const CableEnd(),
    this.cores,
    this.shield,
  });

  static const maxCores = 1024;
  final String type;
  final int coreCount;
  final CableEnd from;
  final CableEnd to;
  final CableCores? cores;
  final CableShield? shield;
  List<CableCore> get rows => cores?.rows ?? const [];

  Iterable<String> get ids sync* {
    for (final core in rows) {
      yield core.id;
    }
    if (shield != null) yield shield!.id;
  }

  CableSpec remap(Map<String, String> componentIds) =>
      copyWith(from: from.remap(componentIds), to: to.remap(componentIds));

  List<CableCore> editableRows([int? count]) {
    final size = count ?? coreCount;
    if (size < 1 || size > maxCores)
      throw const EcadException(
        Msg.invalidCoreCount,
        code: 'invalid_core_count',
      );
    if (rows.skip(size).any((row) => row.connection != null))
      throw const EcadException(Msg.cableCapacity, code: 'cable_capacity');
    final names = {for (final row in rows) row.name};
    var number = rows.length + 1;
    final result = rows.take(size).toList();
    while (result.length < size) {
      while (!names.add('$number')) {
        number++;
      }
      result.add(CableCore(newId('core'), '$number'));
      number++;
    }
    return result;
  }

  CableSpec copyWith({
    String? type,
    int? coreCount,
    CableEnd? from,
    CableEnd? to,
    CableCores? cores,
    Object? shield = unchanged,
  }) => CableSpec(
    type: type ?? this.type,
    coreCount: coreCount ?? this.coreCount,
    from: from ?? this.from,
    to: to ?? this.to,
    cores: cores ?? this.cores,
    shield: identical(shield, unchanged) ? this.shield : shield as CableShield?,
  );

  Map<String, Object> toJson() => {
    'type': type,
    'coreCount': coreCount,
    'from': from.toJson(),
    'to': to.toJson(),
    if (cores != null) 'cores': rows.map((r) => r.toJson()).toList(),
    if (shield != null) 'shield': shield!.toJson(),
  };

  factory CableSpec.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaCable,
      allowed: const {'type', 'coreCount', 'from', 'to', 'cores', 'shield'},
    );
    return CableSpec(
      type: jsonString(map, 'type'),
      coreCount: jsonInteger(map, 'coreCount'),
      from: CableEnd.fromJson(map['from']),
      to: CableEnd.fromJson(map['to']),
      cores:
          map.containsKey('cores')
              ? CableCores(
                jsonList(map, 'cores', max: maxCores).map(CableCore.fromJson),
              )
              : null,
      shield:
          map.containsKey('shield')
              ? CableShield.fromJson(map['shield'])
              : null,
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
