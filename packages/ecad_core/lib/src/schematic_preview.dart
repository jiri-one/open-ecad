// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'catalog.dart';
import 'commands.dart';
import 'engine.dart';
import 'model.dart';
import 'resolver.dart';
import 'schematic_delta.dart';
import 'sheet_routing.dart';
import 'wire_numbering.dart';

enum PreviewState { proposed, rejected, unverified }

typedef PlacementCheck =
    void Function(
      EcadProject before,
      EcadProject after,
      List<EcadCommand> commands,
    );

class SchematicPreview {
  SchematicPreview(
    this._source,
    String sheetId,
    List<EcadCommand> commands, {
    int routeLimit = 1200,
    PlacementCheck? checkPlacement,
  }) : commands = List.unmodifiable(commands),
       _checkPlacement = checkPlacement,
       _before = _source.sheetById(sheetId) ?? (throw missingSheet(sheetId)) {
    Sheet? next;
    EcadException? error;
    try {
      ProjectEngine(_source, prepareIndex: false).execute(
        this.commands,
        validateCandidate: (candidate) {
          // A refused merge or split still needs both sets of edges for display.
          next = candidate.sheetById(sheetId) ?? (throw missingSheet(sheetId));
          checkPlacement?.call(_source, candidate, this.commands);
        },
      );
    } on WireNumberReview catch (review) {
      next = review.candidate.sheetById(sheetId);
    } on EcadException catch (e) {
      error = e;
    }
    final preview = RoutingPreview(limit: routeLimit);
    if (next case final sheet?) {
      final old = {for (final w in AutoConnect.wires(_before)) w.id: w};
      final current = {for (final w in AutoConnect.wires(sheet)) w.id: w};
      added = AutoConnect.difference(current, old);
      removed = AutoConnect.difference(old, current);
      Map<Wire, WireRoute> paths(SheetRouting routing) => {
        for (final wire in current.values) wire: routing.route(wire),
      };
      final trial = paths(preview.forSheet(sheet));
      // A caller's budget can exceed the normal per-wire search limit.
      routes = Map.unmodifiable(
        preview.unverified ? trial : paths(SheetRouting(sheet)),
      );
      if (error == null && !preview.unverified) error = _routeProblem(routes);
    } else {
      added = removed = const {};
      routes = const {};
    }
    problem = error;
    state =
        error?.code == unverifiedRouteCode
            ? PreviewState.unverified
            : error != null
            ? PreviewState.rejected
            : preview.unverified
            ? PreviewState.unverified
            : PreviewState.proposed;
  }

  final EcadProject _source;
  final Sheet _before;
  final PlacementCheck? _checkPlacement;
  final List<EcadCommand> commands;
  late final PreviewState state;
  late final Set<Wire> added, removed;
  late final Map<Wire, WireRoute> routes;
  late final EcadException? problem;

  static SchematicPreview? nudge(
    EcadProject project,
    String sheetId,
    Set<String> selected,
    Vec2 delta, {
    int routeLimit = 1200,
    PlacementCheck? checkPlacement,
  }) {
    final sheet = project.sheetById(sheetId);
    if (sheet == null || selected.isEmpty || delta == Vec2.zero) return null;
    final positions = {
      for (final d in sheet.devices)
        if (selected.contains(d.id)) d.id: d.position + delta,
      for (final m in sheet.continuations)
        if (selected.contains(m.id)) m.id: m.position + delta,
      for (final c in sheet.corners)
        if (selected.contains(c.id)) c.id: c.position + delta,
      for (final g in sheet.graphics)
        if (selected.contains(g.id)) g.id: g.position + delta,
    };
    if (positions.length != selected.length) return null;
    return SchematicPreview(
      project,
      sheetId,
      [UpdateSheet(moveSchematicSelection(sheet, positions, project: project))],
      routeLimit: routeLimit,
      checkPlacement: checkPlacement,
    );
  }

  EcadException? _routeProblem(Map<Wire, WireRoute> paths) {
    late final previous = {for (final w in _before.wires) w.id: w};
    for (final entry in paths.entries) {
      final problem = entry.value.problem;
      if (problem == null) continue;
      final old = previous[entry.key.id];
      if (!canKeepRouteConflict(SheetRouting(_before), old)) {
        return problem;
      }
    }
    return null;
  }

  void commit(
    ProjectEngine engine, {
    String Function()? renderLabel,
    WireNumberApproval? wireApproval,
  }) {
    requireRevision(engine.project, _source.revision);
    if (!identical(_source, engine.project)) {
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    }
    if (problem case final error?) throw error;
    engine.execute(
      commands,
      expectedRevision: _source.revision,
      wireApproval: wireApproval,
      renderLabel: renderLabel,
      validateCandidate: (candidate) {
        _checkPlacement?.call(_source, candidate, commands);
        final sheet = candidate.sheetById(_before.id)!;
        final routing = SheetRouting(sheet);
        final error = _routeProblem({
          for (final wire in sheet.wires) wire: routing.route(wire),
        });
        if (error != null) throw error;
      },
    );
  }
}

class PreviewNets {
  static final _cache = Expando<PreviewNets>();
  factory PreviewNets(EcadProject project) =>
      _cache[project] ??= PreviewNets._(ConnectivityIndex.forEditing(project));

  PreviewNets.forSheet(ProjectResolver resolver, Sheet sheet)
    : this._(SchematicIndex.previewNetwork(resolver, sheet));

  PreviewNets._(this._index) {
    final owners = <ElectricalNode, String>{};
    for (final entry in _index.portNodes.entries) {
      final id = entry.key.ownerId;
      final previous = owners.putIfAbsent(entry.value, () => id);
      if (previous != id) _sharedOwners.addAll([previous, id]);
    }
    for (final wire in _index.wires) {
      final a = _index.portNodes[wire.from], b = _index.portNodes[wire.to];
      if (a == null || b == null) continue;
      (_edges[a] ??= []).add((wire.id, b));
      (_edges[b] ??= []).add((wire.id, a));
    }
  }

  final ConnectivityIndex _index;
  final _sharedOwners = <String>{};
  final _edges = <ElectricalNode, List<(String, ElectricalNode)>>{};

  bool accepts(MovePreview move, {Device? placement}) {
    if (move.insertion case final split?) {
      final pin =
          split.first.from == split.original.from
              ? split.first.to
              : split.first.from;
      return !_sharedOwners.contains(pin.ownerId);
    }
    if (move.removed.isEmpty && move.added.isEmpty) return true;
    final nodes = _index.portNodes;
    final lost = {for (final w in move.removed) w.id};
    final added = <ElectricalNode, List<ElectricalNode>>{};
    void connect(ElectricalNode a, ElectricalNode b) {
      if (a == b) return;
      (added[a] ??= []).add(b);
      (added[b] ??= []).add(a);
    }

    final through = <String, ElectricalNode>{};
    for (final wire in move.added) {
      final a = nodes[wire.from], b = nodes[wire.to];
      if (a != null && b != null) {
        // The only new manual arms in an ordinary move belong to a corner cut.
        if (wire.isAutomatic && !_index.connected(a, b)) return false;
        connect(a, b);
      } else if (placement != null && (a ?? b) != null) {
        final pin = a == null ? wire.from : wire.to;
        if (pin is! TerminalRef || pin.deviceId != placement.id) continue;
        final terminal = terminalIdFor(placement, pin.portId);
        if (terminal == null) continue;
        final other = (a ?? b)!;
        final first = through.putIfAbsent(terminal, () => other);
        if (!_index.connected(first, other)) return false;
        connect(first, other);
      }
    }

    // Only the affected net can provide a second path around a lost edge.
    final representatives = <ElectricalNode, ElectricalNode>{};
    for (final wire in move.removed) {
      if (!wire.isAutomatic) continue;
      final a = nodes[wire.from], b = nodes[wire.to];
      if (a == null || b == null) continue;
      if (!representatives.containsKey(a)) {
        final pending = [a];
        while (pending.isNotEmpty) {
          final current = pending.removeLast();
          if (representatives.containsKey(current)) continue;
          representatives[current] = a;
          for (final (id, other)
              in _edges[current] ?? const <(String, ElectricalNode)>[]) {
            if (!lost.contains(id)) pending.add(other);
          }
          pending.addAll(added[current] ?? const []);
        }
      }
      if (representatives[a] != representatives[b]) return false;
    }
    return true;
  }
}
