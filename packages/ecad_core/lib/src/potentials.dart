// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'link_index.dart';
import 'line_wiring.dart';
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
  String printedName(ConnectionAddresses addresses) =>
      addresses.continuation(linkId) ?? name;

  Map<String, Object> toJson([ConnectionAddresses? addresses]) => {
    'netId': netId,
    'sheetId': sheetId,
    'markerId': markerId,
    'linkId': linkId,
    'name': addresses == null ? name : printedName(addresses),
    'scope': scope,
    'protective': protective,
  };
}

extension PotentialData on NetPotential {
  String? get name => conflict == null ? source.name : null;

  String? printedName(ConnectionAddresses addresses) =>
      conflict == null ? source.printedName(addresses) : null;

  Map<String, Object> toJson([ConnectionAddresses? addresses]) => {
    if (conflict == null)
      'name': addresses == null ? source.name : source.printedName(addresses),
    'source': source.toJson(addresses),
    'distance': distance,
    if (conflict case final other?) 'conflict': other.toJson(addresses),
  };
}

typedef PotentialConflict =
    ({
      String sheetId,
      String? markerId,
      String? wireId,
      NetPotential potential,
    });

void reuseWirePotentials(
  EcadProject before,
  EcadProject after,
  Sheet a,
  Sheet b,
) {
  final index = PotentialIndex._cache[before];
  if (index == null ||
      !identical(before.electricalLinks, after.electricalLinks) ||
      !before.electricalLinks.isEmpty &&
          !identical(before.components, after.components) ||
      !identical(before.continuationLinks, after.continuationLinks) ||
      !identical(before.sheetProfiles, after.sheetProfiles) ||
      a.id != b.id ||
      a.type != b.type ||
      a.profileId != b.profileId) {
    return;
  }

  bool same(List<Object> left, List<Object> right) =>
      left.length == right.length &&
      left.indexed.every((e) => identical(e.$2, right[e.$1]));
  if (!same(a.devices, b.devices) ||
      !same(a.corners, b.corners) ||
      !same(a.continuations, b.continuations) ||
      a.wires.length != b.wires.length) {
    return;
  }
  for (final (i, w) in a.wires.indexed) {
    final other = b.wires[i];
    if (w.id != other.id || !w.joins(other.from, other.to)) return;
  }
  // Wire shape and gauge leave the occupied pins unchanged.
  PotentialIndex._cache[after] ??= index;
}

final class PotentialIndex {
  static final _cache = Expando<PotentialIndex>();
  static final _pages = Expando<_Page>();

  factory PotentialIndex(EcadProject project) =>
      _cache[project] ??= PotentialIndex._(ProjectResolver(project));

  factory PotentialIndex.forEditing(EcadProject project) =>
      project.sheetProfiles.isEmpty
          ? PotentialIndex(project)
          : PotentialIndex._(ProjectResolver(project), includeDrafts: true);

  PotentialIndex._(
    this._resolver, {
    ContactGraph? contacts,
    bool includeDrafts = false,
  }) : _includeDrafts = includeDrafts,
       _temporary = contacts != null,
       _contacts =
           contacts ??
           (_resolver.project.electricalLinks.isEmpty
               ? ContactGraph.empty
               : LinkIndex(_resolver.project).contacts);
  final bool _includeDrafts;
  final bool _temporary;
  bool _includes(Sheet sheet) =>
      _includeDrafts
          ? sheet.type.electrical
          : _resolver.project.analyses(sheet);
  final ContactGraph _contacts;
  final ProjectResolver _resolver;
  late final _hasSources = _resolver.project.pages.any(
    (sheet) =>
        _includes(sheet) &&
        sheet.continuations.any((m) => m.glyph != ContinuationGlyph.arrow),
  );
  final _owners = <String, Sheet>{};
  final _locations = <String, Sheet>{};
  final _shared = <String, Set<Sheet>>{};
  final _seeds = <String>{};
  final _known = <String, _Region>{};
  final _conflicts = <PotentialConflict>[];
  int _nextPage = 0;
  bool _complete = false;

  Iterable<void> _register() sync* {
    if (!_hasSources) return;
    final project = _resolver.project;
    while (_nextPage < project.pages.length) {
      final sheet = project.pages[_nextPage++];
      if (!_includes(sheet)) continue;
      void track(String id) {
        final first = _locations[id];
        if (first == null) {
          _locations[id] = sheet;
        } else if (!identical(first, sheet)) {
          (_shared[id] ??= {}).add(sheet);
        }
      }

      for (final m in sheet.continuations) {
        _owners[m.id] = sheet;
        track(m.linkId);
        if (m.glyph != ContinuationGlyph.arrow) _seeds.add(m.linkId);
      }
      for (final c in sheet.corners) {
        _owners[c.id] = sheet;
        track(c.id);
      }
      for (final d in sheet.devices) {
        if (d.mode != OccurrenceMode.wiring) continue;
        _owners[d.id] = sheet;
        for (final id in boundTerminals(d)) {
          track(id);
        }
      }
      yield null;
    }
  }

  late final _lines = LineWiring(_resolver.project);
  final _localPages = <Sheet, _Page>{};

  // A different sheet can determine which drawing supplies the conductors.
  _Page _page(Sheet sheet) =>
      _lines.changes(sheet)
          ? _localPages[sheet] ??= _Page(_resolver, sheet, _lines)
          : _pages[sheet] ??= _Page(_resolver, sheet, _lines);

  Iterable<_Point> _points(String id) sync* {
    if (_locations[id] case final first?) yield _page(first).points[id]!;
    for (final sheet in _shared[id] ?? const <Sheet>{}) {
      yield _page(sheet).points[id]!;
    }
  }

  _Region _resolve(String id) {
    final known = _known[id];
    if (known != null) return known;
    for (final _ in _prepareRegion(id, wholeProject: false)) {}
    return _known[id]!;
  }

  Iterable<void> _prepareRegion(String id, {required bool wholeProject}) sync* {
    final previous = _points(id).firstOrNull?.last;
    _Region? result;
    if (previous != null) {
      for (final cached in previous.reuse(this)) {
        if (cached != null) {
          result = cached;
          break;
        }
        yield null;
        if (_known.containsKey(id)) return;
      }
    }
    if (result == null) {
      result = _Region(_contacts);
      for (final _ in result.build(this, id, wholeProject: wholeProject)) {
        yield null;
        // A synchronous reader can finish this region between batches.
        if (_known.containsKey(id)) return;
      }
    }
    for (final member in result.ids) {
      _known[member] = result;
    }
    _conflicts.addAll(result.conflicts);
  }

  NetPotential? forNet(String id) {
    if (_known[id] case final cached?) return cached.byNet[id];
    for (final _ in _register()) {}
    if (!_locations.containsKey(id)) return null;
    return _resolve(id).byNet[id];
  }

  String? _member(WireEndpoint endpoint) {
    for (final _ in _register()) {}
    final sheet = _owners[endpoint.ownerId];
    return sheet == null ? null : _page(sheet).ports[endpoint]?.id;
  }

  PotentialSource? sourceAt(String markerId) {
    final id = _member(ContinuationRef(markerId: markerId));
    return id == null ? null : _resolve(id).sources[markerId];
  }

  NetPotential? at(WireEndpoint endpoint) {
    final id = _member(endpoint);
    if (id == null) return null;
    final region = _resolve(id);
    return region.byNet[region.netOf[id]];
  }

  NetPotential? atTerminal(String id) {
    for (final _ in _register()) {}
    if (!_hasSources ||
        !_locations.containsKey(id) && _contacts.neighbors(id).isEmpty)
      return null;
    final region = _resolve(id);
    return region.byNet[region.netOf[id]];
  }

  NetPotential? ofWire(Wire wire) => at(wire.from);

  Iterable<void> prepareConflicts() sync* {
    if (_complete) return;
    yield* _register();
    for (final id in _seeds) {
      if (_known.containsKey(id)) continue;
      yield* _prepareRegion(id, wholeProject: true);
      yield null;
    }
    if (_complete) return;
    _conflicts.sort((a, b) {
      final sheet = a.sheetId.compareTo(b.sheetId);
      return sheet != 0
          ? sheet
          : (a.markerId ?? a.wireId!).compareTo(b.markerId ?? b.wireId!);
    });
    _complete = true;
  }

  Iterable<PotentialConflict> get conflicts sync* {
    for (final _ in prepareConflicts()) {}
    yield* _conflicts;
  }
}

class _Point {
  _Point(this.node, this.sheetId);
  final ElectricalNode node;
  final String sheetId;
  final ends = <WireEndpoint>{};
  final outgoing = <Wire>[];
  final neighbors = <String>{};
  final poles = <String>{};
  final sources = <ContinuationMarker>[];
  _Region? last;
}

class _Page {
  final ports = <WireEndpoint, ElectricalNode>{};
  final points = <String, _Point>{};

  _Page(ProjectResolver resolver, Sheet sheet, LineWiring lines) {
    final wires = <Wire>[];
    ConnectivityIndex.collectSheet(resolver, sheet, ports, wires, lines: lines);
    for (final node in ports.values) {
      points[node.id] ??= _Point(node, sheet.id);
    }
    _Point point(WireEndpoint ref) => points[ports[ref]!.id]!;
    for (final w in wires) {
      final a = point(w.from), b = point(w.to);
      a.outgoing.add(w);
      a.ends.add(w.from);
      b.ends.add(w.to);
      a.neighbors.add(b.node.id);
      b.neighbors.add(a.node.id);
    }
    for (final m in sheet.continuations) {
      if (m.glyph == ContinuationGlyph.arrow) continue;
      final ref = ContinuationRef(markerId: m.id);
      final local = point(ref);
      if (local.ends.contains(ref)) local.sources.add(m);
    }
    for (final device in sheet.devices) {
      final kind = device.kind;
      if (kind == null || device.mode != OccurrenceMode.wiring) continue;
      _Point pin(PortDefinition p) =>
          point(TerminalRef(deviceId: device.id, portId: p.id));
      for (final (a, b) in device.symbolDrawing.potentialPairs) {
        final first = pin(a), second = pin(b);
        first.poles.add(second.node.id);
        second.poles.add(first.node.id);
      }
    }
  }
}

class _Region {
  final ids = <String>{};
  int _pointCount = 0;
  final netOf = <String, String>{};
  final byNet = <String, NetPotential>{};
  final sources = <String, PotentialSource>{};
  final conflicts = <PotentialConflict>[];

  final mixedProtection = <String, (PotentialSource, PotentialSource)>{};
  final ContactGraph contacts;
  _Region(this.contacts);

  Iterable<_Region?> reuse(PotentialIndex index) sync* {
    // A shared terminal or link can acquire or lose a remote occurrence.
    var count = 0;
    for (final id in ids) {
      if (!contacts.sameAt(index._contacts, id)) return;
      for (final point in index._points(id)) {
        if (!identical(point.last, this)) return;
        if (++count % 64 == 0) yield null;
      }
    }
    if (count != _pointCount) return;
    for (final s in sources.values) {
      final link = index._resolver.links[s.linkId];
      if (link?.label.trim() != s.name || link?.scope != s.scope) return;
      if (++count % 64 == 0) yield null;
    }
    yield this;
  }

  Iterable<void> build(
    PotentialIndex index,
    String start, {
    required bool wholeProject,
  }) sync* {
    var work = 0;
    var hasSources = false;
    final pending = [start];
    final points = <_Point>[];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!ids.add(id)) continue;
      if (!identical(contacts, ContactGraph.empty))
        pending.addAll(contacts.neighbors(id));
      for (final p in index._points(id)) {
        points.add(p);
        pending.addAll(p.neighbors);
        pending.addAll(p.poles);
        hasSources |= p.sources.isNotEmpty;
        if (++work % 32 == 0) yield null;
      }
    }
    _pointCount = points.length;
    final resolver = index._resolver;
    if (hasSources) {
      final ConnectivityIndex graph;
      if (wholeProject && points.length >= 64 && !index._includeDrafts) {
        // Full validation and the reports can share the same wiring graph.
        yield* ConnectivityIndex.prepare(resolver.project);
        graph = ConnectivityIndex.build(resolver.project);
      } else {
        graph = ConnectivityIndex.fromWiring(
          resolver,
          {
            for (final p in points)
              for (final end in p.ends) end: p.node,
          },
          [for (final p in points) ...p.outgoing],
        );
      }
      for (final p in points) {
        if (graph.netId(p.node) case final id?) netOf[p.node.id] = id;
        if (++work % 64 == 0) yield null;
      }
      final physical = <String, String>{};
      if (!identical(contacts, ContactGraph.empty)) {
        // Contacts conduct without a pole, but do not merge wiring runs.
        final groups = contacts.groups(netOf, ids);
        for (final id in ids) {
          if (++work % 64 == 0) yield null;
          if (!netOf.containsKey(id) && contacts.neighbors(id).isEmpty)
            continue;
          final wire = netOf[id] ?? id;
          physical[id] = wire;
          netOf[id] = groups[wire] ?? wire;
        }
      }
      final layer = <String, NetPotential>{};
      final neighbors = <String, Set<String>>{};
      for (final p in points) {
        if (++work % 64 == 0) yield null;
        final net = netOf[p.node.id];
        if (net == null) continue;
        for (final peer in p.poles) {
          final other = netOf[peer];
          if (other != null && net != other) (neighbors[net] ??= {}).add(other);
        }
        for (final marker in p.sources) {
          final link = resolver.links[marker.linkId]!;
          final source = (
            netId: physical[p.node.id] ?? net,
            sheetId: p.sheetId,
            markerId: marker.id,
            linkId: link.id,
            name: link.label.trim(),
            scope: link.scope,
            protective:
                marker.glyph == ContinuationGlyph.earth ||
                const {'pe', 'pen'}.contains(link.key.$2),
          );
          sources[marker.id] = source;
          // The preferred name alone cannot distinguish a protective and a regular feed.
          final first = layer[net]?.source;
          if (first != null && first.protective != source.protective)
            mixedProtection[net] = (first, source);
          _offer(layer, net, source, 0);
        }
      }
      yield* _propagate(layer, neighbors);
      yield* _locateConflicts(points);
      for (final entry in physical.entries) {
        if (byNet[netOf[entry.key]] case final value?)
          byNet[entry.value] = value;
      }
    }
    if (index._temporary) return;
    for (final point in points) {
      point.last = this;
    }
  }

  Iterable<void> _locateConflicts(List<_Point> points) sync* {
    var work = 0;
    if (!byNet.values.any((p) => p.conflict != null)) return;
    final anchors = <String, ({String sheetId, String wireId})>{};
    for (final p in points) {
      if (++work % 64 == 0) yield null;
      final id = netOf[p.node.id];
      if (id == null || byNet[id]?.conflict == null) continue;
      for (final wire in p.outgoing) {
        final previous = anchors[id];
        if (previous == null || wire.id.compareTo(previous.wireId) < 0) {
          anchors[id] = (sheetId: p.sheetId, wireId: wire.id);
        }
      }
    }
    for (final MapEntry(key: id, value: anchor) in anchors.entries) {
      final p = byNet[id]!;
      conflicts.add((
        sheetId: p.distance == 0 ? p.source.sheetId : anchor.sheetId,
        markerId: p.distance == 0 ? p.source.markerId : null,
        wireId: p.distance == 0 ? null : anchor.wireId,
        potential: p,
      ));
    }
  }

  Iterable<void> _propagate(
    Map<String, NetPotential> layer,
    Map<String, Set<String>> neighbors,
  ) sync* {
    var work = 0;
    while (layer.isNotEmpty) {
      // Settle all equal-distance proposals before any one can travel farther.
      byNet.addAll(layer);
      final next = <String, NetPotential>{};
      for (final MapEntry(key: net, value: value) in layer.entries) {
        if (++work % 64 == 0) yield null;
        if (value.conflict != null || value.source.protective) continue;
        for (final other in neighbors[net] ?? const <String>{}) {
          if (!byNet.containsKey(other)) {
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
}

final class ContactChecks {
  static final _cache = Expando<ContactChecks>();
  factory ContactChecks(EcadProject project) =>
      _cache[project] ??= ContactChecks._(project);
  ContactChecks._(EcadProject project)
    : index = LinkIndex(project),
      potentials = PotentialIndex(project) {
    if (index.terminals.isEmpty) return;
    final graph = ConnectivityIndex.build(project);
    final wires = <String, String>{};
    for (final id in index.terminals) {
      final end = index.end(id);
      wires[id] =
          graph.netId(ElectricalNode.terminal(end.componentId, id)) ?? id;
    }
    final roots = index.contacts.groups(wires, wires.keys);
    void inspect(String group, String componentId, String id) {
      final model = index.resolver.components[componentId]!.electrical!;
      final t = model.terminalById(id)!;
      final kind =
          model.functions
              .where((f) => f.terminalIds.singleOrNull == id)
              .firstOrNull
              ?.symbolKind;
      if (declaredProtective(kind, t)) _protective.add(group);
      if (kind == DeviceKind.termN) _ordinary.add(group);
    }

    for (final id in wires.keys) {
      final group = roots[wires[id]] ?? wires[id]!;
      _group[id] = group;
      inspect(group, index.end(id).componentId, id);
      final p = potentials.atTerminal(id);
      if (p != null) (p.source.protective ? _protective : _ordinary).add(group);
      final region = potentials._known[id];
      if (region?.mixedProtection[region.netOf[id]] case final pair?) {
        _mixed[group] = pair;
        _protective.add(group);
        _ordinary.add(group);
      }
    }
    final groups = _group.values.toSet();
    for (final node in graph.wiredNodes) {
      if (node.componentId == null || wires.containsKey(node.id)) continue;
      final net = graph.netId(node)!;
      final group = roots[net] ?? net;
      if (groups.contains(group)) inspect(group, node.componentId!, node.id);
    }
  }
  final LinkIndex index;
  final PotentialIndex potentials;
  final _mixed = <String, (PotentialSource, PotentialSource)>{};
  final _group = <String, String>{};
  final _protective = <String>{}, _ordinary = <String>{};
  static bool declaredProtective(DeviceKind? kind, ComponentTerminal terminal) {
    const protection = {'pe', 'pen'};
    return kind == DeviceKind.termPe ||
        protection.contains(referenceKey(terminal.signal)) ||
        protection.contains(referenceKey(terminal.designation));
  }

  bool protective(String id) => _protective.contains(_group[id]);
  CoreText incompatibility(String id) {
    final mixed = _mixed[_group[id]];
    return mixed == null
        ? Msg.linkPotentialConflict
        : _conflict(mixed.$1, mixed.$2);
  }

  bool incompatible(String id) =>
      protective(id) && _ordinary.contains(_group[id]);
}

CoreText _conflict(PotentialSource a, PotentialSource b) {
  CoreText role(PotentialSource s) =>
      s.protective ? Msg.linkProtectiveSource : Msg.linkOrdinarySource;
  return Msg.linkSupplyConflict(
    a.name,
    role(a),
    a.linkId,
    a.markerId,
    b.name,
    role(b),
    b.linkId,
    b.markerId,
  );
}

void requireCompatibleLinks(EcadProject before, EcadProject candidate) {
  if (candidate.electricalLinks.isEmpty) return;
  final next = LinkIndex(candidate).contacts;
  final old =
      before.electricalLinks.isEmpty
          ? ContactGraph.empty
          : LinkIndex(before).contacts;
  final added = {
    for (final id in next.terminals)
      if (next.neighbors(id).any((b) => !old.keeps(next, id, b))) id,
  };
  if (added.isEmpty) return;
  final checks = ContactChecks(candidate);
  final changed = added.map((id) => checks._group[id]!).toSet();
  // Compare supplies after removing former mates and before closing any new contacts.
  final baseline = PotentialIndex._(
    checks.index.resolver,
    contacts: next.retainedIn(old),
  );
  Never reject(CoreText message) =>
      throw EcadException(message, code: 'link_potential_conflict');
  final supplies = <String, PotentialSource>{};
  for (final id in next.terminals) {
    final group = checks._group[id]!;
    if (!changed.contains(group)) continue;
    final after = checks.potentials.atTerminal(id);
    if (after != null && after.conflict != null)
      reject(_conflict(after.source, after.conflict!));
    if (checks._mixed.containsKey(group)) reject(checks.incompatibility(id));
    final prior = baseline.atTerminal(id);
    if (prior == null) continue;
    if (prior.conflict != null)
      reject(_conflict(prior.source, prior.conflict!));
    final source = prior.source;
    final first = supplies.putIfAbsent(group, () => source);
    if (first.protective != source.protective ||
        first.name.toLowerCase() != source.name.toLowerCase())
      reject(_conflict(first, source));
  }
  for (final id in added) {
    if (checks.incompatible(id)) reject(checks.incompatibility(id));
  }
}
