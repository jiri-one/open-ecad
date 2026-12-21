// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:math' as math;

import 'cable_assignments.dart';
import 'commands.dart';
import 'model.dart';
import 'printed_text.dart';
import 'resolver.dart';
import 'wire_numbering.dart';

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

  Iterable<void> prepare() sync* {
    yield* assignments.wires.prepare();
    yield* assignments.prepare();
    yield* resolver.prepareAddresses();
  }

  static bool assignable(WireNumberTarget target) =>
      CableAssignments.assignable(target) &&
      target.path.from!.ownerId != target.path.to!.ownerId;

  WireNumberTarget? resolve(HarnessWire wire) {
    final target = assignments.wires.targetFor(wire.wireId);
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
      final link = assignments.connection(id);
      final target = assignments.wires.targetFor(id)!;
      if (!assignable(target)) throw invalidHarness;
      selected[target] = prior[target] ?? HarnessWire(link);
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
          'lengthMm': b.lengthMm,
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
              'lengthMm': b.lengthMm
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

typedef HarnessPin = ({HarnessWire wire, WireEndpoint end, String address});
typedef HarnessRun =
    ({HarnessWire wire, CoreOwner? core, String from, String to, int lengthMm});

final class HarnessTopology {
  HarnessTopology._(HarnessIndex index, this.harness) {
    final owners = _byOwner;
    final pins = {for (final b in harness.branches) b: <HarnessPin>[]};
    final routes = <HarnessRun>[];
    final unresolved = <HarnessWire>[];
    for (final w in harness.wires) {
      if (index.resolve(w) == null) {
        unresolved.add(w);
        continue;
      }
      String pin(WireEndpoint ref) {
        final address = index.resolver.addresses.endpoint(ref)!;
        pins[owners[ref.ownerId]]!.add((wire: w, end: ref, address: address));
        return address;
      }

      final a = w.connection.from, b = w.connection.to;
      routes.add((
        wire: w,
        core: index.assignments.owner(w.wireId),
        from: pin(a),
        to: pin(b),
        lengthMm: owners[a.ownerId]!.lengthMm + owners[b.ownerId]!.lengthMm,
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
  late final int lengthMm = harness.branches.fold(0, (n, b) => n + b.lengthMm);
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
      minimum = math.max(minimum, pin.wire.minimumMm - opposite.lengthMm);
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
    if (required <= b.lengthMm) return null;
    return (
      code: 'short_harness_branch',
      text: Msg.shortHarnessBranch(b.name, harness.name, b.lengthMm, required),
    );
  }
}
