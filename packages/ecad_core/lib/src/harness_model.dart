// SPDX-License-Identifier: GPL-3.0-or-later
part of 'model.dart';

enum HarnessPartKind {
  tube(Msg.harnessTube, QuantityUnit.metre),
  braid(Msg.harnessBraid, QuantityUnit.metre),
  fixing(Msg.harnessFixing, QuantityUnit.piece),
  termination(Msg.harnessTermination, QuantityUnit.piece);

  const HarnessPartKind(this.label, this.unit);
  final CoreText label;
  final QuantityUnit unit;
}

final class HarnessPart {
  const HarnessPart(this.kind, this.articleId, {this.wireId, this.count = 1});
  final HarnessPartKind kind;
  final String articleId;
  final String? wireId;
  final int count;
  Quantity quantity(int lengthMm) =>
      kind.unit == QuantityUnit.metre
          ? Quantity.millimetres(lengthMm)
          : Quantity.pieces(count);
  Map<String, Object> toJson() => {
    'kind': kind.name,
    'articleId': articleId,
    if (wireId != null) 'wireId': wireId!,
    if (count != 1) 'count': count,
  };
  factory HarnessPart.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.harnessParts,
      allowed: const {'kind', 'articleId', 'wireId', 'count'},
    );
    return HarnessPart(
      jsonEnum(map, 'kind', HarnessPartKind.values),
      jsonString(map, 'articleId', max: 128),
      wireId:
          map.containsKey('wireId')
              ? jsonString(map, 'wireId', max: 1024)
              : null,
      count: jsonInteger(map, 'count', max: 10000, fallback: 1),
    );
  }
}

final class HarnessWire {
  const HarnessWire(this.connection, {this.minimumMm = 0});
  final CoreConnection connection;
  final int minimumMm;
  String get wireId => connection.wireId;
  Iterable<WireEndpoint> get ends => [connection.from, connection.to];
  Map<String, Object> toJson() => {
    'connection': connection.toJson(),
    if (minimumMm != 0) 'minimumMm': minimumMm,
  };
  factory HarnessWire.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.harness,
      allowed: const {'connection', 'minimumMm'},
    );
    return HarnessWire(
      CoreConnection.fromJson(map['connection']),
      minimumMm: jsonInteger(
        map,
        'minimumMm',
        max: WireHarness.maxLengthMm,
        fallback: 0,
      ),
    );
  }
}

final class HarnessBranch {
  HarnessBranch({
    required this.id,
    required this.ownerId,
    required this.name,
    required this.lengthMm,
    this.useRoute = true,
    Iterable<HarnessPart> parts = const [],
  }) : parts = List.unmodifiable(parts);
  final String id, ownerId, name;
  final int lengthMm;
  final bool useRoute;
  final List<HarnessPart> parts;

  HarnessBranch copyWith({
    String? name,
    int? lengthMm,
    bool? useRoute,
    Iterable<HarnessPart>? parts,
  }) => HarnessBranch(
    id: id,
    ownerId: ownerId,
    name: name ?? this.name,
    lengthMm: lengthMm ?? this.lengthMm,
    useRoute: useRoute ?? this.useRoute,
    parts: parts ?? this.parts,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'ownerId': ownerId,
    'name': name,
    'lengthMm': lengthMm,
    if (!useRoute) 'useRoute': false,
    if (parts.isNotEmpty) 'parts': [for (final part in parts) part.toJson()],
  };
  factory HarnessBranch.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.harnessBranch,
      allowed: const {'id', 'ownerId', 'name', 'lengthMm', 'useRoute', 'parts'},
    );
    return HarnessBranch(
      id: jsonString(map, 'id', max: 128),
      ownerId: jsonString(map, 'ownerId', max: 128),
      name: jsonString(map, 'name', max: 64),
      lengthMm: jsonInteger(map, 'lengthMm', max: WireHarness.maxLengthMm),
      useRoute: jsonBool(map, 'useRoute', fallback: true),
      parts: jsonList(
        map,
        'parts',
        max: WireHarness.maxWires + 3,
        optional: true,
      ).map(HarnessPart.fromJson),
    );
  }
}

final class WireHarness {
  WireHarness({
    required this.id,
    required this.name,
    required Iterable<HarnessWire> wires,
    required Iterable<HarnessBranch> branches,
  }) : wires = List.unmodifiable(wires),
       branches = List.unmodifiable(branches);
  static const maxWires = 256, maxBranches = 64, maxLengthMm = 1000000;
  final String id, name;
  final List<HarnessWire> wires;
  final List<HarnessBranch> branches;
  Iterable<String> get ids sync* {
    yield id;
    for (final branch in branches) yield branch.id;
  }

  WireHarness copyWith({
    String? name,
    Iterable<HarnessWire>? wires,
    Iterable<HarnessBranch>? branches,
  }) => WireHarness(
    id: id,
    name: name ?? this.name,
    wires: wires ?? this.wires,
    branches: branches ?? this.branches,
  );

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'wires': [for (final w in wires) w.toJson()],
    'branches': [for (final b in branches) b.toJson()],
  };
  factory WireHarness.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.harness,
      allowed: const {'id', 'name', 'wires', 'branches'},
    );
    return WireHarness(
      id: jsonString(map, 'id', max: 128),
      name: jsonString(map, 'name', max: 64),
      wires: jsonList(map, 'wires', max: maxWires).map(HarnessWire.fromJson),
      branches: jsonList(
        map,
        'branches',
        max: maxBranches,
      ).map(HarnessBranch.fromJson),
    );
  }
}
