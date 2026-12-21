// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'model.dart';

enum BridgeKind { plugIn, saddle, wire, busbar }

final class BridgeEnd {
  const BridgeEnd(this.componentId, this.terminalId);
  final String componentId, terminalId;

  Map<String, Object> toJson() => {
    'componentId': componentId,
    'terminalId': terminalId,
  };
  factory BridgeEnd.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaBridgeEnd,
      allowed: const {'componentId', 'terminalId'},
    );
    return BridgeEnd(
      jsonString(map, 'componentId', max: 128),
      jsonString(map, 'terminalId', max: 128),
    );
  }
  @override
  bool operator ==(Object other) =>
      other is BridgeEnd &&
      componentId == other.componentId &&
      terminalId == other.terminalId;
  @override
  int get hashCode => Object.hash(componentId, terminalId);
}

final class TerminalBridge {
  const TerminalBridge(this.a, this.b, {this.kind = BridgeKind.plugIn});
  final BridgeEnd a, b;
  final BridgeKind kind;
  BridgeEnd? other(BridgeEnd end) =>
      a == end
          ? b
          : b == end
          ? a
          : null;
  bool touches(String id) => a.componentId == id || b.componentId == id;
  Map<String, Object> toJson() => {
    'a': a.toJson(),
    'b': b.toJson(),
    'kind': kind.name,
  };
  factory TerminalBridge.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaTerminalBridge,
      allowed: const {'a', 'b', 'kind'},
    );
    return TerminalBridge(
      BridgeEnd.fromJson(map['a']),
      BridgeEnd.fromJson(map['b']),
      kind: jsonEnum(map, 'kind', BridgeKind.values),
    );
  }
}

final class ConnectorPair {
  const ConnectorPair(this.plugId, this.socketId);
  final String plugId, socketId;
  String? other(String id) =>
      id == plugId
          ? socketId
          : id == socketId
          ? plugId
          : null;
  Map<String, Object> toJson() => {'plugId': plugId, 'socketId': socketId};
  factory ConnectorPair.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaConnectorPair,
      allowed: const {'plugId', 'socketId'},
    );
    return ConnectorPair(
      jsonString(map, 'plugId', max: 128),
      jsonString(map, 'socketId', max: 128),
    );
  }
}

final class ElectricalLinks {
  const ElectricalLinks.empty() : bridges = const [], pairs = const [];
  ElectricalLinks({
    Iterable<TerminalBridge> bridges = const [],
    Iterable<ConnectorPair> pairs = const [],
  }) : bridges = List.unmodifiable(bridges),
       pairs = List.unmodifiable(pairs);
  final List<TerminalBridge> bridges;
  final List<ConnectorPair> pairs;
  bool get isEmpty => bridges.isEmpty && pairs.isEmpty;

  ElectricalLinks plus(ElectricalLinks other) =>
      other.isEmpty
          ? this
          : ElectricalLinks(
            bridges: [...bridges, ...other.bridges],
            pairs: [...pairs, ...other.pairs],
          );

  ElectricalLinks selected(
    Iterable<Component> components, {
    Set<String>? terminals,
  }) {
    if (isEmpty) return this;
    final ids =
        components.where((c) => !c.auxiliaryOnly).map((c) => c.id).toSet();
    return ElectricalLinks(
      bridges: bridges.where(
        (b) =>
            ids.contains(b.a.componentId) &&
            ids.contains(b.b.componentId) &&
            (terminals == null ||
                terminals.contains(b.a.terminalId) &&
                    terminals.contains(b.b.terminalId)),
      ),
      pairs: pairs.where(
        (p) => ids.contains(p.plugId) && ids.contains(p.socketId),
      ),
    );
  }

  ElectricalLinks remap(
    Map<String, String> components,
    Map<String, String> terminals,
  ) {
    BridgeEnd copy(BridgeEnd end) =>
        BridgeEnd(components[end.componentId]!, terminals[end.terminalId]!);
    return ElectricalLinks(
      bridges: [
        for (final b in bridges)
          TerminalBridge(copy(b.a), copy(b.b), kind: b.kind),
      ],
      pairs: [
        for (final p in pairs)
          ConnectorPair(components[p.plugId]!, components[p.socketId]!),
      ],
    );
  }

  Map<String, Object> toJson({JsonRecords records = encodeRecords}) => {
    if (bridges.isNotEmpty) 'bridges': records(bridges, (b) => b.toJson()),
    if (pairs.isNotEmpty) 'pairs': records(pairs, (p) => p.toJson()),
  };
  factory ElectricalLinks.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaElectricalLinks,
      allowed: const {'bridges', 'pairs'},
    );
    return ElectricalLinks(
      bridges: jsonList(
        map,
        'bridges',
        max: ProjectLimits.maxTerminals,
        optional: true,
      ).map(TerminalBridge.fromJson),
      pairs: jsonList(
        map,
        'pairs',
        max: ProjectLimits.maxComponents ~/ 2,
        optional: true,
      ).map(ConnectorPair.fromJson),
    );
  }
}
