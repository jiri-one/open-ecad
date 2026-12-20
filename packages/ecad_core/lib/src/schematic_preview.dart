// SPDX-License-Identifier: GPL-3.0-or-later
import 'autoconnect.dart';
import 'commands.dart';
import 'engine.dart';
import 'model.dart';
import 'sheet_routing.dart';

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
      ProjectEngine(_source).execute(
        this.commands,
        validateCandidate: (candidate) {
          // A refused merge or split still needs both sets of edges for display.
          next = candidate.sheetById(sheetId) ?? (throw missingSheet(sheetId));
          checkPlacement?.call(_source, candidate, this.commands);
        },
      );
    } on EcadException catch (e) {
      error = e;
    }
    final preview = RoutingPreview(limit: routeLimit);
    if (next case final sheet?) {
      final old = {for (final w in AutoConnect.wires(_before)) w.id: w};
      final current = {for (final w in AutoConnect.wires(sheet)) w.id: w};
      added = _difference(current, old);
      removed = _difference(old, current);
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
        error != null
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
      [UpdateSheet(moveSchematicSelection(sheet, positions))],
      routeLimit: routeLimit,
      checkPlacement: checkPlacement,
    );
  }

  static Set<Wire> _difference(Map<String, Wire> a, Map<String, Wire> b) =>
      Set.unmodifiable(
        a.values.where((w) => b[w.id]?.joins(w.from, w.to) != true),
      );

  EcadException? _routeProblem(Map<Wire, WireRoute> paths) {
    late final previous = {for (final w in _before.wires) w.id: w};
    for (final entry in paths.entries) {
      final conflict = entry.value.conflict;
      if (conflict == null) continue;
      final old = previous[entry.key.id];
      if (old == null || SheetRouting(_before).route(old).conflict == null) {
        return noRouteAt(conflict);
      }
    }
    return null;
  }

  void commit(ProjectEngine engine, {String Function()? renderLabel}) {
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
