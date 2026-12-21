// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'cable_assignments.dart';
import 'cabinet_routing.dart';
import 'commands.dart';
import 'line_wiring.dart';
import 'model.dart';
import 'printed_text.dart';
import 'resolver.dart';
import 'wire_numbering.dart';
import 'wiring_reports.dart';

const invalidHarness = EcadException(
  Msg.invalidHarness,
  code: 'invalid_harness',
);
const harnessWireTaken = EcadException(
  Msg.harnessWireTaken,
  code: 'harness_wire_taken',
);

final class HarnessIndex {
  factory HarnessIndex(EcadProject project) =>
      _cache[project] ??= HarnessIndex._(project);
  HarnessIndex._(this.project);
  static final _cache = Expando<HarnessIndex>();
  final EcadProject project;
  late final resolver = ProjectResolver(project);
  late final assignments = CableAssignments(project);
  final _topologies = Expando<HarnessTopology>();

  Map<String, CabinetRoute>? _byWire;

  final _groups = <WireNumberTarget, List<WireNumberTarget>>{};
  final _poles = <String, WireNumberTarget>{};
  final _ids = <WireNumberTarget, String>{};
  bool _ready = false;

  Iterable<void> prepareTargets() sync* {
    if (_ready) return;
    yield* assignments.wires.prepare();
    yield* LineWiring.prepare(project);
    final lines = LineWiring(project);
    if (lines.hasGroups) {
      for (final source in assignments.wires.targets) {
        if (_ready) return;
        yield null;
        if (lines.poles(source.path.steps.first.wire.id) == null ||
            _groups.containsKey(source))
          continue;
        final targets = _groups[source] = [];
        for (final path in lines.paths(source.path)) {
          final id = WiringConnection.poleId(
            source.firstWireId,
            resolver.nodeFor(source.sheet, path.from!)!.id,
            resolver.nodeFor(source.sheet, path.to!)!.id,
          );
          final target = source.withPath(path);
          targets.add(target);
          _poles[id] = target;
          _ids[target] = id;
        }
      }
    }
    _ready = true;
  }

  Iterable<WireNumberTarget> get targets sync* {
    if (!_ready) {
      for (final _ in prepareTargets()) {}
    }
    for (final source in assignments.wires.targets) {
      if (_groups[source] case final group?) {
        yield* group;
      } else {
        yield source;
      }
    }
  }

  String idOf(WireNumberTarget target) => _ids[target] ?? target.firstWireId;

  List<WireNumberTarget> targetsFor(String id) {
    if (!_ready) {
      for (final _ in prepareTargets()) {}
    }
    if (_poles[id] case final pole?) return [pole];
    final source = assignments.wires.targetFor(id);
    return source == null ? const [] : _groups[source] ?? [source];
  }

  CoreOwner? coreOf(WireNumberTarget target) {
    final owner = assignments.owner(target.firstWireId);
    if (owner == null ||
        !owner.core.connection!.joins(target.path.from, target.path.to))
      return null;
    return owner;
  }

  Iterable<void> prepare() sync* {
    yield* prepareTargets();
    yield* assignments.prepare();
    yield* resolver.prepareAddresses();
    yield* _prepareRoutes();
  }

  Iterable<void> _prepareRoutes() sync* {
    if (_byWire != null) return;
    final routing = CabinetRouting(project);
    yield* routing.prepare();
    final wires = <String, CabinetRoute>{};
    for (final route in routing.routes.values) {
      if (route.connection.expanded) continue;
      for (final section in route.connection.sections) {
        wires[section.step.wire.id] = route;
        yield null;
      }
    }
    _byWire ??= wires;
  }

  CabinetRoute? _route(HarnessWire wire) {
    if (_byWire == null) {
      for (final _ in _prepareRoutes()) {}
    }
    final route = _byWire![wire.wireId];
    if (route == null ||
        !wire.connection.joins(
          route.connection.from?.ref,
          route.connection.to?.ref,
        )) {
      return null;
    }
    return route;
  }

  static bool assignable(WireNumberTarget target) =>
      CableAssignments.assignable(target) &&
      target.path.from!.ownerId != target.path.to!.ownerId;

  WireNumberTarget? resolve(HarnessWire wire) {
    final target = targetsFor(wire.wireId).singleOrNull;
    if (target == null ||
        !assignable(target) ||
        !wire.connection.joins(target.path.from, target.path.to))
      return null;
    return target;
  }

  HarnessTopology topology(WireHarness h) =>
      _topologies[h] ??= HarnessTopology._(this, h);

  WireHarness select(
    String name,
    Iterable<String> wireIds, {
    WireHarness? previous,
  }) {
    final prior = <WireNumberTarget, HarnessWire>{};
    if (previous != null) {
      for (final wire in previous.wires) {
        if (resolve(wire) case final t?) prior[t] = wire;
      }
    }
    final selected = <WireNumberTarget, HarnessWire>{};
    for (final id in wireIds) {
      final matches = targetsFor(id);
      if (matches.isEmpty && assignments.wires.targetFor(id) == null)
        throw invalidHarness;
      for (final target in matches) {
        if (!assignable(target)) throw invalidHarness;
        final path = target.path;
        selected[target] =
            prior[target] ??
            HarnessWire(
              CoreConnection(_ids[target] ?? id, path.from!, path.to!),
            );
      }
    }
    if (selected.isEmpty || selected.length > WireHarness.maxWires)
      throw invalidHarness;
    final wires = selected.values;
    final owners = {
      for (final w in wires)
        for (final end in w.ends) end.ownerId,
    };
    if (owners.length > WireHarness.maxBranches) {
      throw const EcadException(
        Msg.invalidHarnessBranch,
        code: 'invalid_harness_branch',
      );
    }
    final retained = {
      for (final entry in prior.entries)
        if (selected.containsKey(entry.key)) entry.value.wireId,
    };
    final branches = <HarnessBranch>[];
    for (final b in previous?.branches ?? const <HarnessBranch>[]) {
      if (!owners.remove(b.ownerId)) continue;
      branches.add(
        b.copyWith(
          parts: b.parts.where(
            (p) => p.wireId == null || retained.contains(p.wireId),
          ),
        ),
      );
    }
    final names = {for (final b in branches) printedTextKey(b.name)};
    var n = 1;
    for (final owner in owners) {
      while (names.contains(printedTextKey('B$n'))) {
        n++;
      }
      branches.add(
        HarnessBranch(
          id: newId('branch'),
          ownerId: owner,
          name: 'B${n++}',
          lengthMm: 250,
        ),
      );
    }
    return WireHarness(
      id: previous?.id ?? newId('harness'),
      name: name.trim(),
      wires: wires,
      branches: branches,
    );
  }

  Iterable<Map<String, Object>> read({
    required bool topologyRows,
    String? harnessId,
  }) sync* {
    for (final h in project.harnesses) {
      if (harnessId != null && harnessId != h.id) continue;
      final view = topology(h);
      if (!topologyRows) {
        yield {
          'harnessId': h.id,
          'name': h.name,
          'branches': h.branches.length,
          'assigned': view.runs.length,
          'stale': view.stale.length,
          'branchLengthMm': view.lengthMm,
          'wireLengthMm': view.wireLengthMm,
          'coreLengthMm': view.coreLengthMm,
          if (view.cableLengthMm case final mm?) 'cableLengthMm': mm,
        };
        continue;
      }
      final branches = {for (final b in h.branches) b.ownerId: b.id};
      for (final b in h.branches) {
        yield {
          'harnessId': h.id,
          'type': 'branch',
          'branchId': b.id,
          'ownerId': b.ownerId,
          'name': b.name,
          'lengthMm': view.lengthOf(b),
          'manualLengthMm': b.lengthMm,
          'useRoute': b.useRoute,
          if (view.routeLength(b) case final mm?) 'routeLengthMm': mm,
          'requiredMm': view.requiredMm(b),
          'pins': view.ends[b]!.length,
        };
        for (final part in b.parts) {
          yield {
            'harnessId': h.id,
            'type': 'part',
            'branchId': b.id,
            ...part.toJson(),
            if (part.kind.unit == QuantityUnit.metre)
              'lengthMm': view.lengthOf(b)
            else
              'count': part.count,
          };
        }
      }
      final current = {for (final r in view.runs) r.wire: r};
      for (final w in h.wires) {
        final row = current[w];
        yield {
          'harnessId': h.id,
          'type': 'wire',
          'wireId': w.wireId,
          'minimumMm': w.minimumMm,
          'fromBranchId': branches[w.connection.from.ownerId]!,
          'toBranchId': branches[w.connection.to.ownerId]!,
          'stale': row == null,
          if (row != null) ...{
            'from': row.from,
            'to': row.to,
            'lengthMm': row.lengthMm,
            if (view.routeFor(w) case final route?) ...{
              'routeId': route.wireId,
              'routeLengthMm': route.lengthMm,
            },
            if (row.core case final core?) ...{
              'cableId': core.cable.id,
              'coreId': core.core.id,
              'core': core.core.name,
            },
          },
        };
      }
    }
  }

  AddSheet nailboard(WireHarness h, Sheet source) => AddSheet(
    Sheet(
      id: newId('sheet'),
      number: nextPageNumber(project, source),
      sectionId: source.sectionId,
      structure: source.structure,
      documentCode: source.documentCode,
      type: SheetType.nailboard,
      harnessId: h.id,
      name: defaultSheetName(SheetType.nailboard, project.documentLanguage),
      nameSource: SheetNameSource.sheetType,
    ),
  );
}

typedef HarnessPin =
    ({HarnessWire wire, WireEndpoint end, String address, CoreOwner? core});
typedef HarnessRun =
    ({HarnessWire wire, CoreOwner? core, String from, String to, int lengthMm});

final class HarnessTopology {
  HarnessTopology._(HarnessIndex index, this.harness) {
    final owners = _byOwner;
    final pins = {for (final b in harness.branches) b: <HarnessPin>[]};
    final routes = <HarnessRun>[];
    final unresolved = <HarnessWire>[];
    final active = <(HarnessWire, CoreOwner?)>[];
    for (final w in harness.wires) {
      final target = index.resolve(w);
      if (target == null) {
        unresolved.add(w);
        continue;
      }
      active.add((w, index.coreOf(target)));
      final route = index._route(w);
      if (route != null) _includeRoute(w, route);
    }
    for (final (w, core) in active) {
      String pin(WireEndpoint ref) {
        final address = index.resolver.addresses.endpoint(ref)!;
        pins[owners[ref.ownerId]]!.add((
          wire: w,
          end: ref,
          address: address,
          core: core,
        ));
        return address;
      }

      final a = w.connection.from, b = w.connection.to;
      routes.add((
        wire: w,
        core: core,
        from: pin(a),
        to: pin(b),
        lengthMm: lengthOf(owners[a.ownerId]!) + lengthOf(owners[b.ownerId]!),
      ));
    }
    ends = Map.unmodifiable({
      for (final e in pins.entries)
        e.key: List<HarnessPin>.unmodifiable(e.value),
    });
    runs = List.unmodifiable(routes);
    stale = List.unmodifiable(unresolved);
  }

  final WireHarness harness;
  late final _byOwner = {for (final b in harness.branches) b.ownerId: b};
  late final Map<HarnessBranch, List<HarnessPin>> ends;
  late final List<HarnessRun> runs;
  late final List<HarnessWire> stale;
  final _routes = <HarnessWire, CabinetRoute>{};
  final _measured = <HarnessBranch, int>{};

  void _includeRoute(HarnessWire wire, CabinetRoute route) {
    _routes[wire] = route;
    final a = _byOwner[route.connection.from!.ref.ownerId]!;
    final b = _byOwner[route.connection.to!.ref.ownerId]!;
    // A door hinge fixes the split. A single surface has no physical breakout point.
    final split =
        route.legs.length == 1
            ? route.lengthMm / 2
            : route.legs.first.lengthMm + (route.reserveMm + route.loopMm) / 2;
    final first = math.max(
      1,
      math.min(split.round(), route.lengthMm.ceil() - 1),
    );
    _measured[a] = math.max(_measured[a] ?? 1, first);
    _measured[b] = math.max(_measured[b] ?? 1, route.lengthMm.ceil() - first);
  }

  CabinetRoute? routeFor(HarnessWire wire) => _routes[wire];
  int? routeLength(HarnessBranch b) => _measured[b];
  int lengthOf(HarnessBranch b) =>
      b.useRoute ? routeLength(b) ?? b.lengthMm : b.lengthMm;

  late final int lengthMm = harness.branches.fold(0, (n, b) => n + lengthOf(b));
  late final int coreLengthMm = runs
      .where((r) => r.core != null)
      .fold(0, (n, r) => n + r.lengthMm);
  late final int wireLengthMm = runs
      .where((r) => r.core == null)
      .fold(0, (n, r) => n + r.lengthMm);
  late final cables = {
    for (final r in runs)
      if (r.core case final core?) core.cable.id: core.cable,
  };
  int? get cableLengthMm {
    var total = 0;
    for (final cable in cables.values) {
      final n = cable.quantity.baseUnits;
      if (n == null) return null;
      total += n;
    }
    return total;
  }

  int requiredMm(HarnessBranch branch) {
    var minimum = 0;
    for (final pin in ends[branch]!) {
      final link = pin.wire.connection;
      final other = pin.end == link.from ? link.to : link.from;
      final opposite = _byOwner[other.ownerId]!;
      final required = math.max(
        pin.wire.minimumMm,
        routeFor(pin.wire)?.lengthMm.ceil() ?? 0,
      );
      minimum = math.max(minimum, required - lengthOf(opposite));
    }
    return minimum;
  }

  ({String code, CoreText text})? problem(HarnessBranch b) {
    if (ends[b]!.isEmpty) {
      return (
        code: 'blind_harness_branch',
        text: Msg.blindHarnessBranch(harness.name, b.name),
      );
    }
    final required = requiredMm(b);
    if (required <= lengthOf(b)) return null;
    return (
      code: 'short_harness_branch',
      text: Msg.shortHarnessBranch(b.name, harness.name, lengthOf(b), required),
    );
  }
}
