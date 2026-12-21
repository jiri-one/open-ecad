// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'model.dart';
import 'resolver.dart';

typedef PotentialSource =
    ({
      String netId,
      String sheetId,
      String markerId,
      String linkId,
      String name,
      String scope,
      bool protective,
    });

typedef NetPotential =
    ({PotentialSource source, PotentialSource? conflict, int distance});

extension PotentialSourceData on PotentialSource {
  Map<String, Object> toJson() => {
    'netId': netId,
    'sheetId': sheetId,
    'markerId': markerId,
    'linkId': linkId,
    'name': name,
    'scope': scope,
    'protective': protective,
  };
}

extension PotentialData on NetPotential {
  String? get name => conflict == null ? source.name : null;

  Map<String, Object> toJson() => {
    if (name case final label?) 'name': label,
    'source': source.toJson(),
    'distance': distance,
    if (conflict case final other?) 'conflict': other.toJson(),
  };
}

final class PotentialIndex {
  static final _cache = Expando<PotentialIndex>();

  factory PotentialIndex(EcadProject project) =>
      _cache[project] ??= PotentialIndex._(project);

  PotentialIndex._(this._project) {
    final sheets = _project.pages.where(_project.analyses);
    if (!sheets.any(
      (s) => s.continuations.any((m) => m.glyph != ContinuationGlyph.arrow),
    )) {
      return;
    }

    final attached = <String>{
      for (final wire in _index.wires) ...[
        if (wire.from case ContinuationRef(:final markerId)) markerId,
        if (wire.to case ContinuationRef(:final markerId)) markerId,
      ],
    };
    final layer = <String, NetPotential>{};
    for (final sheet in sheets) {
      for (final marker in sheet.continuations) {
        // Another marker on the same link may be wired while this one is loose.
        if (marker.glyph == ContinuationGlyph.arrow ||
            !attached.contains(marker.id)) {
          continue;
        }
        final link = _index.resolver.links[marker.linkId]!;
        final net = _index.netId(ElectricalNode.link(link.id))!;
        final source = (
          netId: net,
          sheetId: sheet.id,
          markerId: marker.id,
          linkId: link.id,
          name: link.label.trim(),
          scope: link.scope,
          protective:
              marker.glyph == ContinuationGlyph.earth ||
              const {'pe', 'pen'}.contains(link.key.$2),
        );
        _sources[marker.id] = source;
        _offer(layer, net, source, 0);
      }
    }
    if (layer.isEmpty) return;
    _propagate(layer, _passages(sheets));
  }

  final EcadProject _project;
  late final _index = ConnectivityIndex.build(_project);
  final _byNet = <String, NetPotential>{};
  final _sources = <String, PotentialSource>{};

  PotentialSource? sourceAt(String markerId) => _sources[markerId];

  NetPotential? forNet(String netId) => _byNet[netId];

  NetPotential? at(WireEndpoint endpoint) =>
      _byNet.isEmpty ? null : _byNet[_index.netId(_index.portNodes[endpoint])];

  NetPotential? ofWire(Wire wire) => at(wire.from);

  Map<String, Set<String>> _passages(Iterable<Sheet> sheets) {
    final neighbors = <String, Set<String>>{};
    for (final sheet in sheets) {
      for (final device in sheet.devices) {
        final kind = device.kind;
        if (kind == null || device.mode != OccurrenceMode.wiring) continue;
        String? net(PortDefinition port) => _index.netId(
          _index.portNodes[TerminalRef(deviceId: device.id, portId: port.id)],
        );
        for (final (a, b) in definitionFor(kind).potentialPairs) {
          final first = net(a), second = net(b);
          if (first == null || second == null || first == second) continue;
          (neighbors[first] ??= {}).add(second);
          (neighbors[second] ??= {}).add(first);
        }
      }
    }
    return neighbors;
  }

  void _propagate(
    Map<String, NetPotential> layer,
    Map<String, Set<String>> neighbors,
  ) {
    while (layer.isNotEmpty) {
      // Settle all equal-distance proposals before any one can travel farther.
      _byNet.addAll(layer);
      final next = <String, NetPotential>{};
      for (final MapEntry(key: net, value: value) in layer.entries) {
        if (value.conflict != null || value.source.protective) continue;
        for (final other in neighbors[net] ?? const <String>{}) {
          if (!_byNet.containsKey(other)) {
            _offer(next, other, value.source, value.distance + 1);
          }
        }
      }
      layer = next;
    }
  }

  static int _compare(PotentialSource a, PotentialSource b) {
    // A rename must not move a finding to the other marker.
    if (a.protective != b.protective) return a.protective ? -1 : 1;
    return a.markerId.compareTo(b.markerId);
  }

  static void _offer(
    Map<String, NetPotential> layer,
    String net,
    PotentialSource source,
    int distance,
  ) {
    final current = layer[net];
    if (current == null) {
      layer[net] = (source: source, conflict: null, distance: distance);
      return;
    }
    // Two distinct names prove a conflict even on a net with many sources.
    final candidates = [
      current.source,
      if (current.conflict case final other?) other,
      source,
    ]..sort(_compare);
    final first = candidates.first;
    final second =
        candidates
            .where((c) => c.name.toLowerCase() != first.name.toLowerCase())
            .firstOrNull;
    layer[net] = (source: first, conflict: second, distance: distance);
  }

  Iterable<
    ({String sheetId, String? markerId, String? wireId, NetPotential potential})
  >
  get conflicts sync* {
    final passed = <String, NetPotential>{};
    for (final MapEntry(key: id, value: p) in _byNet.entries) {
      if (p.conflict == null) continue;
      if (p.distance == 0) {
        yield (
          sheetId: p.source.sheetId,
          markerId: p.source.markerId,
          wireId: null,
          potential: p,
        );
      } else {
        passed[id] = p;
      }
    }
    if (passed.isEmpty) return;
    // A conflict between poles must point to the affected wire.
    final anchors = <String, ({String sheetId, String wireId})>{};
    for (final sheet in _project.pages.where(_project.analyses)) {
      for (final wire in _index.resolver.wires(sheet)) {
        final id = _index.netId(_index.portNodes[wire.from])!;
        if (!passed.containsKey(id)) continue;
        final previous = anchors[id];
        if (previous == null || wire.id.compareTo(previous.wireId) < 0) {
          anchors[id] = (sheetId: sheet.id, wireId: wire.id);
        }
      }
    }
    for (final MapEntry(key: id, value: anchor) in anchors.entries) {
      yield (
        sheetId: anchor.sheetId,
        markerId: null,
        wireId: anchor.wireId,
        potential: passed[id]!,
      );
    }
  }
}
