// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'single_line.dart';

final class LineComparison {
  LineComparison._(
    this.project,
    this.sheet,
    this.source,
    this.differences,
    this.issues,
    this._command,
    this.problem,
  );

  final EcadProject project;
  final Sheet sheet, source;
  final List<LineViewIssue> differences, issues;
  final RefreshLineView _command;
  int get count => _command.count;
  final EcadException? problem;

  bool get canRefresh =>
      count > 0 && problem == null && !sheet.locked && !source.locked;

  static Iterable<LineComparison?> prepare(
    EcadProject project,
    String sheetId,
  ) sync* {
    final resolver = ProjectResolver(project);
    final sheet = resolver.requireSheet(sheetId);
    final source = project.lineSource(sheet);
    final circuit = _Circuit();
    final related = _Sets<String>();
    // Only shared parts and continuations can take a connection off this page.
    for (final page in project.pages) {
      if (page.type != source.type || !project.analyses(page)) continue;
      for (final d in page.devices) {
        if (d.mode == OccurrenceMode.wiring)
          related.join(page.id, d.componentId);
        yield null;
      }
      for (final m in page.continuations) {
        related.join(page.id, m.linkId);
        yield null;
      }
      yield null;
    }
    final root = related.root(source.id);
    final pages = project.pages.where(
      (p) =>
          p.type == source.type &&
          project.analyses(p) &&
          related.root(p.id) == root,
    );
    for (final _ in circuit.build(resolver, pages, const {})) {
      yield null;
    }
    yield* _compareSheet(resolver, sheet, source, circuit);
  }

  SingleLinePreview preview() => previewSteps().last!;

  Iterable<SingleLinePreview?> previewSteps() sync* {
    if (sheet.locked || source.locked) {
      throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
    }
    if (problem case final failure?) throw failure;
    if (count == 0) {
      throw const EcadException(Msg.lineUnchanged, code: 'no_line_changes');
    }
    final commands = List<EcadCommand>.unmodifiable([_command]);
    for (final _ in prepareLineEdit(project, commands)) {
      yield null;
    }
    final trial = ProjectEngine(project, prepareIndex: false)
      ..execute(commands, expectedRevision: project.revision);
    final replaced = {for (final line in _command.before) line.id};
    yield SingleLinePreview._(
      project,
      trial.project.sheetById(sheet.id)!,
      commands,
      trial.project,
      List.unmodifiable(issues.where((i) => !replaced.contains(i.graphicId))),
      refreshed: count,
    );
  }
}

Map<TerminalRef, TerminalRef>? _mapEnds(
  ProjectResolver resolver,
  Device source,
  Device view,
  BuiltinSymbolSpec symbol,
  bool single,
) {
  if (single ? view.symbol is! PortBlockSpec : !_supported(view.kind)) {
    return null;
  }
  final origins = {
    for (final p in resolver.ports(source)) p.node.terminalId!: p.ref,
  };
  // Only pole order within a group matters. Symbol replacements can rename ports.
  final expected = <String>{};
  if (single) {
    final groups = <(PortSide, double), List<String>>{};
    for (final port in _overview(symbol).ports) {
      (groups[port.location] ??= []).add(port.terminalId);
    }
    expected.addAll(groups.values.map((g) => g.join('/')));
  } else {
    expected.addAll(origins.keys);
  }
  final points = <String, List<String>>{};
  for (final p in resolver.ports(view)) {
    (points[view.pinLabelId(p.ref.portId)] ??= []).add(p.node.terminalId!);
  }
  final result = <TerminalRef, TerminalRef>{};
  for (final MapEntry(key: port, value: terminals) in points.entries) {
    if (!expected.remove(terminals.join('/'))) return null;
    result[TerminalRef(deviceId: view.id, portId: port)] =
        origins[terminals.first]!;
  }
  return expected.isEmpty ? result : null;
}

Iterable<LineComparison?> _compareSheet(
  ProjectResolver resolver,
  Sheet sheet,
  Sheet source,
  _Circuit circuit,
) sync* {
  final project = resolver.project;
  final single = sheet.type == SheetType.singleLine;
  final issues = <LineViewIssue>[...?circuit.issuesBySheet[source.id]];
  final changes = <LineViewIssue>[];
  final local = <_FunctionKey, List<Device>>{};
  final original = <_FunctionKey, List<Device>>{};
  final devices = <String, Device>{};
  for (final d in sheet.devices) {
    devices[d.id] = d;
    if (d.mode == OccurrenceMode.reference) {
      (local[_key(d)] ??= []).add(d);
    }
    yield null;
  }
  for (final d in source.devices) {
    if (d.mode == OccurrenceMode.wiring &&
        (local.containsKey(_key(d)) || _candidate(resolver, source, d))) {
      (original[_key(d)] ??= []).add(d);
    }
    yield null;
  }
  String name(Device d) => resolver.fullDesignation(
    resolver.components[d.componentId]!,
    functionId: d.functionId,
  );
  String functionName(Device d) {
    final component = resolver.components[d.componentId]!;
    final function = component.electrical!.functionById(d.functionId)!;
    return '${name(d)} · ${function.nameFor(project.documentLanguage)}';
  }

  void function(String code, CoreText text, Sheet page, Device d) {
    changes.add(
      LineViewIssue._(
        code,
        text,
        page.id,
        d.id,
        componentId: d.componentId,
        functionId: d.functionId,
      ),
    );
  }

  final placed = <String>{};
  final uncertain = <String>{};
  final uncertainNets = <ElectricalNode>{};
  final missing = <Device>[];
  final origins = <TerminalRef, TerminalRef>{};
  final sources = <String, String>{};
  for (final entry in original.entries) {
    yield null;
    final d = entry.value.first;
    final views = local.remove(entry.key);
    final symbol = _powerSymbol(resolver, d);
    final view = views?.singleOrNull;
    final kind = view == null ? null : _kind(resolver, view);
    final candidate =
        view ??
        (views == null && symbol != null
            ? d.copyWith(symbol: single ? _overview(symbol) : symbol)
            : null);
    final mapping =
        candidate == null || symbol == null || entry.value.length != 1
            ? null
            : _mapEnds(resolver, d, candidate, symbol, single);
    if (views == null) {
      function(
        'function_added',
        Msg.lineFunctionAdded(functionName(d)),
        source,
        d,
      );
    } else if (mapping == null || (kind != null && kind != symbol?.kind)) {
      function(
        'function_changed',
        Msg.lineFunctionChanged(functionName(d)),
        source,
        d,
      );
    }
    if (mapping == null || candidate == null) {
      if (views != null) uncertain.addAll(views.map((v) => v.id));
      for (final port in entry.value.expand(resolver.ports)) {
        uncertainNets.add(circuit.nets.root(port.node));
      }
      issues.add(
        LineViewIssue._(
          'ambiguous_mapping',
          Msg.lineAmbiguous(name(d)),
          source.id,
          d.id,
        ),
      );
      continue;
    }
    origins.addAll(mapping);
    sources[candidate.id] = d.id;
    if (view != null) {
      placed.add(view.id);
    } else {
      // Unplaced ends participate in the comparison but never in routing.
      missing.add(candidate);
      devices[d.id] = candidate;
    }
  }
  for (final group in local.values) {
    yield null;
    final d = group.first;
    if (_candidate(resolver, sheet, d)) {
      function(
        'function_removed',
        Msg.lineFunctionRemoved(functionName(d)),
        sheet,
        d,
      );
    }
  }

  final groups = <TerminalRef, List<ResolvedPort>>{};
  List<ResolvedPort> poles(TerminalRef end) => groups.putIfAbsent(end, () {
    final d = devices[end.deviceId];
    if (d == null) return const [];
    final id = d.pinLabelId(end.portId);
    return [
      for (final p in resolver.ports(d))
        if (d.pinLabelId(p.ref.portId) == id) p,
    ];
  });

  Object pin(TerminalRef end) {
    final d = devices[end.deviceId];
    if (d == null) return Msg.lineDeletedSymbol(end.deviceId);
    final labels = poles(end).map((p) => p.label);
    return '${name(d)}:${labels.isEmpty ? end.portId : labels.join('/')}';
  }

  bool crossesNets(LineEnds line) {
    final a = poles(line.from), b = poles(line.to);
    if (a.isEmpty || b.isEmpty) return false;
    if (a.length != b.length) return true;
    for (final (i, start) in a.indexed) {
      if (circuit.nets.root(start.node) != circuit.nets.root(b[i].node)) {
        return true;
      }
    }
    return false;
  }

  void connector(
    String code,
    CoreText text,
    DrawingElement? old,
    LineEnds? next,
  ) {
    final before = old?.lineEnds;
    final after =
        next == null ? null : LineEnds(origins[next.from]!, origins[next.to]!);
    final conflict = code == 'connector_conflict';
    final local = conflict || after == null;
    final target =
        local
            ? (devices.containsKey(before!.from.deviceId)
                ? before.from
                : before.to)
            : after.from;
    (conflict ? issues : changes).add(
      LineViewIssue._(
        code,
        text,
        local ? sheet.id : source.id,
        target.deviceId,
        graphicId: old?.id,
        before: before,
        after: after,
      ),
    );
  }

  void warn(String device, CoreText text) {
    issues.add(
      LineViewIssue._('incomplete_bundle', text, source.id, sources[device]!),
    );
  }

  final pairs = <LineEnds>[];
  // Keep the existing branch root when a sheet is reordered or a branch is added.
  final ordered = sheet.devices
      .where((d) => placed.contains(d.id))
      .followedBy(missing);
  // Choosing a new root beside preserved branches would close a loop.
  final held = <TerminalRef>{};
  if (uncertainNets.isNotEmpty) {
    for (final d in ordered) {
      for (final port in resolver.ports(d)) {
        if (uncertainNets.contains(circuit.nets.root(port.node))) {
          held.add(
            TerminalRef(deviceId: d.id, portId: d.pinLabelId(port.ref.portId)),
          );
        }
      }
      yield null;
    }
  }
  bool protected(TerminalRef end) =>
      uncertain.contains(end.deviceId) || held.contains(end);

  // Every retained line also ties up its far end, even after the source moves it to another net.
  final blocked = <TerminalRef, DrawingElement>{};
  if (uncertain.isNotEmpty || held.isNotEmpty) {
    final incident = <TerminalRef, List<DrawingElement>>{};
    final queue = <TerminalRef>[];
    for (final g in sheet.graphics) {
      yield null;
      if (g.lineEnds case final e?) {
        for (final end in [e.from, e.to]) {
          if (!incident.containsKey(end) && protected(end)) queue.add(end);
          (incident[end] ??= []).add(g);
        }
      }
    }
    while (queue.isNotEmpty) {
      final end = queue.removeLast();
      for (final g in incident[end]!) {
        yield null;
        final e = g.lineEnds!;
        final other = end == e.from ? e.to : e.from;
        if (protected(other)) continue;
        held.add(other);
        blocked[other] = g;
        queue.add(other);
      }
    }
  }
  final reported = <String>{};
  for (final ends in _connections(ordered, resolver, circuit, warn)) {
    yield null;
    if (ends == null) continue;
    if (protected(ends.from) || protected(ends.to)) {
      final conflict = blocked[ends.from] ?? blocked[ends.to];
      if (conflict != null) {
        final old = conflict.lineEnds!;
        reported.add(conflict.id);
        connector(
          'connector_conflict',
          Msg.lineConflict(
            pin(old.from),
            pin(old.to),
            pin(ends.from),
            pin(ends.to),
          ),
          conflict,
          ends,
        );
      }
      continue;
    }
    if (!placed.contains(ends.from.deviceId) ||
        !placed.contains(ends.to.deviceId)) {
      connector(
        'connector_added',
        Msg.lineNeedsSymbol(pin(ends.from), pin(ends.to)),
        null,
        ends,
      );
      continue;
    }
    pairs.add(ends);
  }
  final retained = {for (final g in blocked.values) g.id};
  final remaining = <String, DrawingElement>{};
  final exact = <(TerminalRef, TerminalRef), DrawingElement>{};
  for (final g in sheet.graphics) {
    yield null;
    final e = g.lineEnds;
    if (e == null) continue;
    // Every path between separate source nets crosses at least one such edge.
    if (!reported.contains(g.id)) {
      if (crossesNets(e)) {
        connector(
          'connector_conflict',
          Msg.lineSeparateNets(pin(e.from), pin(e.to)),
          g,
          null,
        );
      } else if (retained.contains(g.id)) {
        connector(
          'connector_conflict',
          Msg.lineRetained(pin(e.from), pin(e.to)),
          g,
          null,
        );
      }
    }
    if (protected(e.from) || protected(e.to)) continue;
    remaining[g.id] = g;
    exact.putIfAbsent((e.from, e.to), () => g);
  }
  final matches = <LineEnds, DrawingElement>{};
  final unmatched = <TerminalRef, int>{};
  for (final e in pairs) {
    yield null;
    final g = exact[(e.from, e.to)] ?? exact[(e.to, e.from)];
    if (g != null) {
      matches[e] = g;
      remaining.remove(g.id);
    } else {
      for (final end in [e.from, e.to]) {
        unmatched[end] = (unmatched[end] ?? 0) + 1;
      }
    }
  }
  final byEnd = <TerminalRef, List<DrawingElement>>{};
  for (final g in remaining.values) {
    final ends = g.lineEnds!;
    (byEnd[ends.from] ??= []).add(g);
    (byEnd[ends.to] ??= []).add(g);
    yield null;
  }
  final additions = <DrawingElement>[], updates = <DrawingElement>[];
  final previous = <DrawingElement>[];
  EcadException? problem;
  final routes = <LineEnds, DrawingElement>{};
  try {
    for (final g in _drawConnections(sheet, pairs)) {
      if (g != null) routes[g.lineEnds!] = g;
      yield null;
    }
  } on EcadException catch (error) {
    problem = error;
  }
  for (final ends in pairs) {
    yield null;
    final next = routes[ends];
    var old = matches[ends];
    if (old != null) {
      if (next == null || _sameRoute(old, next)) continue;
      connector(
        'connector_changed',
        Msg.linePathChanged(pin(ends.from), pin(ends.to)),
        old,
        ends,
      );
    } else {
      // Check both directions against the original sets so traversal order cannot assign a style.
      final left = byEnd[ends.from], right = byEnd[ends.to];
      if ((left?.length ?? 0) + (right?.length ?? 0) == 1) {
        final candidate = (left ?? right!).single;
        final prior = candidate.lineEnds!;
        if ((unmatched[prior.from] ?? 0) + (unmatched[prior.to] ?? 0) == 1) {
          old = remaining.remove(candidate.id);
        }
      }
      if (old == null) {
        connector(
          'connector_added',
          Msg.lineConnectorAdded(pin(ends.from), pin(ends.to)),
          null,
          ends,
        );
        if (next != null) additions.add(next);
        continue;
      }
      connector(
        'connector_changed',
        Msg.lineConnectorChanged(
          pin(old.lineEnds!.from),
          pin(old.lineEnds!.to),
          pin(ends.from),
          pin(ends.to),
        ),
        old,
        ends,
      );
    }
    if (next != null) {
      previous.add(old);
      updates.add(
        old.copyWith(
          position: next.position,
          width: next.width,
          height: next.height,
          rotation: next.rotation,
          geometry:
              old.geometry?.copyWith(
                shape: next.geometry!.shape,
                points: next.geometry!.points,
              ) ??
              next.geometry,
          lineEnds: ends,
        ),
      );
    }
  }
  for (final g in remaining.values) {
    final ends = g.lineEnds!;
    connector(
      'connector_removed',
      Msg.lineConnectorRemoved(pin(ends.from), pin(ends.to)),
      g,
      null,
    );
    yield null;
  }
  final command = RefreshLineView(
    project: project,
    sheetId: sheet.id,
    sourceId: source.id,
    before: remaining.values.followedBy(previous),
    added: additions,
    updated: updates,
    removed: remaining.keys,
  );
  if (remaining.values
      .followedBy(updates)
      .any((g) => !sheet.canEditLayer(g.layerId))) {
    problem ??= const EcadException(
      Msg.lockedDrawingLayer,
      code: 'locked_layer',
    );
  }
  yield LineComparison._(
    project,
    sheet,
    source,
    List.unmodifiable(changes),
    List.unmodifiable(issues),
    command,
    problem,
  );
}

bool _sameRoute(DrawingElement old, DrawingElement next) {
  final a = old.geometry, b = next.geometry!;
  return a != null &&
      a.shape == b.shape &&
      old.position == next.position &&
      old.rotation == next.rotation &&
      a.points.length == b.points.length &&
      a.points.indexed.every((entry) => entry.$2 == b.points[entry.$1]);
}
