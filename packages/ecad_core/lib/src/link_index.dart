// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'bom.dart';
import 'commands.dart';
import 'model.dart';
import 'resolver.dart';
import 'terminal_strips.dart';

typedef ConnectorPin =
    ({ComponentFunction function, ComponentTerminal terminal});

final class Connector {
  Connector._(this.component, this.kind, List<ConnectorPin> pins)
    : pins = List.unmodifiable(pins);
  final Component component;
  final DeviceKind kind;
  final List<ConnectorPin> pins;
  String get id => component.id;
  late final _byName = {
    for (final p in pins) referenceKey(p.terminal.designation): p,
  };
  ConnectorPin? pin(String name) => _byName[referenceKey(name)];

  static Connector? of(Component c) {
    final model = c.electrical;
    if (c.terminal != null || model == null || model.functions.isEmpty)
      return null;
    final kind = model.functions.first.symbolKind;
    if (kind != DeviceKind.plugM &&
        kind != DeviceKind.plugF &&
        kind != DeviceKind.plugPair)
      return null;
    final pins = <ConnectorPin>[];
    final used = <String>{};
    for (final f in model.functions) {
      if (f.symbolKind != kind || f.terminalIds.length != 1) return null;
      final t = model.terminalById(f.terminalIds.single);
      if (t == null || !used.add(t.id)) return null;
      pins.add((function: f, terminal: t));
    }
    return Connector._(c, kind!, pins);
  }

  UpdateComponent insertPin(ElectricalModel seed, {String? designation}) {
    final model = component.electrical!;
    if (seed.terminals.length != 1 ||
        seed.functions.length != 1 ||
        seed.functions.single.symbolKind != kind ||
        seed.functions.single.terminalIds.singleOrNull !=
            seed.terminals.single.id) {
      throw const EcadException(
        Msg.invalidConnector,
        code: 'invalid_connector',
      );
    }
    final label =
        designation ??
        ElectricalModel.nextTerminalDesignation(
          model.terminals.map((t) => t.designation),
        );
    final prefix = RegExp(r'^[^0-9]*');
    String group(String name) => prefix.firstMatch(name)![0]!.toLowerCase();
    final family = group(label);
    int? first, previous;
    for (final (i, pin) in pins.indexed) {
      final name = pin.terminal.designation;
      if (group(name) != family) continue;
      first ??= i;
      if (naturalCompare(name, label) < 0 &&
          (previous == null ||
              naturalCompare(pins[previous].terminal.designation, name) < 0))
        previous = i;
    }
    final at = previous == null ? first ?? pins.length : previous + 1;
    return UpdateComponent(
      component.copyWith(
        electrical: model.copyWith(
          terminals: [
            ...model.terminals,
            seed.terminals.single.copyWith(designation: label),
          ],
          functions:
              model.functions.toList()..insert(at, seed.functions.single),
        ),
      ),
    );
  }

  UpdateComponent _arranged(List<ConnectorPin> order) => UpdateComponent(
    component.copyWith(
      electrical: component.electrical!.copyWith(
        functions: [for (final p in order) p.function],
      ),
    ),
  );
  UpdateComponent sorted() => _arranged(
    pins.toList()..sort(
      (a, b) => naturalCompare(a.terminal.designation, b.terminal.designation),
    ),
  );
  UpdateComponent moveBefore(String terminalId, String? beforeId) {
    final order = pins.toList();
    final index = order.indexWhere((p) => p.terminal.id == terminalId);
    if (index < 0)
      throw const EcadException(
        Msg.invalidConnector,
        code: 'invalid_connector',
      );
    if (terminalId == beforeId) return _arranged(order);
    final moved = order.removeAt(index);
    final at =
        beforeId == null
            ? order.length
            : order.indexWhere((p) => p.terminal.id == beforeId);
    if (at < 0)
      throw const EcadException(
        Msg.invalidConnector,
        code: 'invalid_connector',
      );
    order.insert(at, moved);
    return _arranged(order);
  }
}

typedef BridgeChain =
    ({
      String stripId,
      int number,
      List<BridgeEnd> ends,
      List<TerminalBridge> bridges,
    });
typedef PinMismatch = ({String componentId, String name});

final class LinkIndex {
  static final _cache = Expando<LinkIndex>();
  factory LinkIndex(EcadProject project) =>
      _cache[project] ??= LinkIndex._(project);
  LinkIndex._(this.project) : resolver = ProjectResolver(project) {
    final links = project.electricalLinks;
    for (final bridge in links.bridges) {
      final a = _body(bridge.a), b = _body(bridge.b);
      if (a.id == b.id || a.terminal!.stripId != b.terminal!.stripId) {
        throw const EcadException(
          Msg.invalidBridgeEnds,
          code: 'invalid_bridge_ends',
        );
      }
      for (final end in [bridge.a, bridge.b]) {
        final list = _incident[end] ??= [];
        if (list.any((edge) => edge.other(end) == bridge.other(end)))
          throw const EcadException(
            Msg.repeatedBridge,
            code: 'duplicate_bridge',
          );
        if (list.length == 2)
          throw const EcadException(
            Msg.branchingBridge,
            code: 'branching_bridge',
          );
        list.add(bridge);
      }
      _join(bridge.a.terminalId, bridge.b.terminalId);
    }
    final seen = <BridgeEnd>{};
    for (final start in _incident.keys) {
      if (_incident[start]!.length != 1 || seen.contains(start)) continue;
      final ends = <BridgeEnd>[];
      final edges = <TerminalBridge>[];
      final bodies = <String>{};
      var current = start;
      while (seen.add(current)) {
        if (!bodies.add(current.componentId))
          throw const EcadException(
            Msg.invalidBridgeEnds,
            code: 'invalid_bridge_ends',
          );
        ends.add(current);
        final next =
            _incident[current]!
                .where((edge) => !seen.contains(edge.other(current)))
                .firstOrNull;
        if (next == null) break;
        edges.add(next);
        current = next.other(current)!;
      }
      _paths.add((
        ends: List.unmodifiable(ends),
        bridges: List.unmodifiable(edges),
      ));
    }
    if (seen.length != _incident.length)
      throw const EcadException(Msg.bridgeCycle, code: 'bridge_cycle');
    for (final pair in links.pairs) {
      final a = connectors[pair.plugId], b = connectors[pair.socketId];
      if (a == null ||
          b == null ||
          a.kind != DeviceKind.plugM ||
          b.kind != DeviceKind.plugF ||
          _peers.containsKey(a.id) ||
          _peers.containsKey(b.id)) {
        throw const EcadException(
          Msg.invalidConnector,
          code: 'invalid_connector',
        );
      }
      _peers[a.id] = b;
      _peers[b.id] = a;
      for (final pin in a.pins) {
        _ends[pin.terminal.id] = BridgeEnd(a.id, pin.terminal.id);
        final mate = b.pin(pin.terminal.designation);
        if (mate == null) {
          _missing.add((componentId: a.id, name: pin.terminal.designation));
        } else {
          _join(pin.terminal.id, mate.terminal.id);
        }
      }
      for (final pin in b.pins) {
        _ends[pin.terminal.id] = BridgeEnd(b.id, pin.terminal.id);
        if (a.pin(pin.terminal.designation) == null)
          _missing.add((componentId: b.id, name: pin.terminal.designation));
      }
    }
  }

  final EcadProject project;
  final ProjectResolver resolver;
  final _incident = <BridgeEnd, List<TerminalBridge>>{};
  final _paths = <({List<BridgeEnd> ends, List<TerminalBridge> bridges})>[];
  final _peers = <String, Connector>{};
  final _missing = <PinMismatch>[];
  late final contacts = ContactGraph._(_ends);
  final _ends = <String, BridgeEnd>{};
  Iterable<String> get terminals => _ends.keys;
  BridgeEnd end(String terminalId) => _ends[terminalId]!;

  final _address = <BridgeEnd, String>{};
  late final Map<String, Connector> connectors = Map.unmodifiable({
    for (final c in project.components)
      if (Connector.of(c) case final connector?) c.id: connector,
  });

  Component _body(BridgeEnd end) {
    final c = resolver.components[end.componentId];
    final f =
        c?.electrical?.functions
            .where((f) => f.terminalIds.singleOrNull == end.terminalId)
            .firstOrNull;
    if (c == null ||
        c.terminal == null ||
        f == null ||
        c.electrical!.terminalById(end.terminalId) == null) {
      throw const EcadException(
        Msg.invalidBridgeEnds,
        code: 'invalid_bridge_ends',
      );
    }
    _ends[end.terminalId] = end;
    _address[end] = resolver.fullDesignation(c, functionId: f.id);
    return c;
  }

  void _join(String a, String b) {
    (contacts._joined[a] ??= {}).add(b);
    (contacts._joined[b] ??= {}).add(a);
  }

  String address(BridgeEnd end) =>
      _address[end] ??
      (throw const EcadException(
        Msg.invalidBridgeEnds,
        code: 'invalid_bridge_ends',
      ));
  Connector? counterpart(String id) => _peers[id];
  List<PinMismatch> get missing => List.unmodifiable(_missing);

  bool sameConnection(LinkIndex other, String componentId, String terminalId) {
    if (counterpart(componentId)?.id != other.counterpart(componentId)?.id ||
        !contacts.sameAt(other.contacts, terminalId))
      return false;
    final end = BridgeEnd(componentId, terminalId);
    final edges = _incident[end] ?? const <TerminalBridge>[];
    final after = other._incident[end] ?? const <TerminalBridge>[];
    return edges.length == after.length &&
        edges.every(
          (edge) => after.any(
            (b) => b.kind == edge.kind && b.other(end) == edge.other(end),
          ),
        );
  }

  late final List<BridgeChain> chains = _number();
  List<BridgeChain> _number() {
    if (_paths.isEmpty) return const [];
    final strips = TerminalStripIndex(project);
    final order = <String, int>{};
    for (final s in strips.layouts) {
      for (final tier in s.levels) {
        order[tier.node.id] = order.length;
      }
    }
    final paths =
        _paths.map((path) {
            final rank = path.ends
                .map((e) => order[e.terminalId]!)
                .reduce((a, b) => a < b ? a : b);
            return (rank: rank, path: path);
          }).toList()
          ..sort((a, b) => a.rank.compareTo(b.rank));
    final counts = <String, int>{};
    final result = <BridgeChain>[];
    for (final entry in paths) {
      final path = entry.path;
      final first = path.ends.first, last = path.ends.last;
      final stripId = resolver.components[first.componentId]!.terminal!.stripId;
      final reverse = order[first.terminalId]! > order[last.terminalId]!;
      result.add((
        stripId: stripId,
        number: counts.update(stripId, (i) => i + 1, ifAbsent: () => 1),
        ends:
            reverse
                ? List<BridgeEnd>.unmodifiable(path.ends.reversed)
                : path.ends,
        bridges:
            reverse
                ? List<TerminalBridge>.unmodifiable(path.bridges.reversed)
                : path.bridges,
      ));
    }
    return List.unmodifiable(result);
  }
}

final class ContactGraph {
  ContactGraph._(this._ends);
  final Map<String, BridgeEnd> _ends;
  static final empty = ContactGraph._(const {});
  final _joined = <String, Set<String>>{};
  Iterable<String> get terminals => _joined.keys;
  Iterable<String> neighbors(String id) sync* {
    yield* _joined[id] ?? const <String>{};
  }

  bool joins(String a, String b) => _joined[a]?.contains(b) ?? false;
  bool keeps(ContactGraph other, String id, String peer) =>
      joins(id, peer) &&
      _ends[id] == other._ends[id] &&
      _ends[peer] == other._ends[peer];

  bool sameAt(ContactGraph other, String id) {
    if (identical(this, other)) return true;
    final a = _joined[id], b = other._joined[id];
    if (a == null || b == null) return a == b;
    return a.length == b.length &&
        a.every((peer) => other.keeps(this, id, peer));
  }

  ContactGraph retainedIn(ContactGraph other) {
    final retained = ContactGraph._(_ends);
    for (final id in terminals) {
      for (final peer in neighbors(id)) {
        if (other.keeps(this, id, peer))
          (retained._joined[id] ??= {}).add(peer);
      }
    }
    return retained;
  }

  Map<String, String> groups(Map<String, String> wires, Iterable<String> ids) {
    final roots = <String, String>{};
    String root(String id) {
      var next = id;
      while (roots[next] != null && roots[next] != next) {
        next = roots[next]!;
      }
      while (id != next) {
        final parent = roots[id]!;
        roots[id] = next;
        id = parent;
      }
      return next;
    }

    for (final id in ids) {
      if (_joined[id] case final peers?) {
        final group = root(wires[id] ?? id);
        for (final peer in peers) {
          final other = root(wires[peer] ?? peer);
          if (group != other) roots[other] = group;
        }
      }
    }
    return {for (final net in roots.keys) net: root(net)};
  }
}
