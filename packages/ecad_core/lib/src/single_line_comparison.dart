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
    yield SingleLinePreview._(
      project,
      trial.project.sheetById(sheet.id)!,
      commands,
      trial.project,
      issues,
      refreshed: count,
    );
  }
}

bool _mapped(Device device, BuiltinSymbolSpec symbol, bool single) {
  if (!single) {
    final actual = device.symbol;
    return actual is BuiltinSymbolSpec &&
        _supported(actual.kind) &&
        actual.bindings.length == symbol.bindings.length &&
        symbol.bindings.entries.every((e) => actual.bindings[e.key] == e.value);
  }
  if (device.symbol case PortBlockSpec(:final ports)) {
    final expected = _overview(symbol).ports;
    if (expected.length != ports.length) return false;
    final groups = <(PortSide, double), String>{};
    for (final (i, p) in ports.indexed) {
      if (p.id != expected[i].id ||
          p.terminalId != expected[i].terminalId ||
          device.pinLabelId(p.id) !=
              groups.putIfAbsent(expected[i].location, () => p.id))
        return false;
    }
    return true;
  }
  return false;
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
  final missing = <Device>[];
  final origins = <String, String>{};
  for (final entry in original.entries) {
    yield null;
    final d = entry.value.first;
    final views = local.remove(entry.key);
    final symbol = _powerSymbol(resolver, d);
    final ambiguous =
        symbol == null || entry.value.length != 1 || (views?.length ?? 0) > 1;
    final mapped =
        !ambiguous && views != null && _mapped(views.single, symbol, single);
    final kind = mapped ? _kind(resolver, views.single) : null;
    if (views == null) {
      function(
        'function_added',
        Msg.lineFunctionAdded(functionName(d)),
        source,
        d,
      );
    } else if (!mapped || (kind != null && kind != symbol.kind)) {
      function(
        'function_changed',
        Msg.lineFunctionChanged(functionName(d)),
        source,
        d,
      );
    }
    if (ambiguous) {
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
    if (mapped) {
      final view = views.single;
      placed.add(view.id);
      origins[view.id] = d.id;
    } else {
      // Unplaced ends participate in the comparison but never in routing.
      final virtual = d.copyWith(symbol: single ? _overview(symbol) : symbol);
      missing.add(virtual);
      devices[d.id] = virtual;
      origins[d.id] = d.id;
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

  String pin(TerminalRef end) {
    final d = devices[end.deviceId];
    if (d == null) return end.toString();
    final labels = [
      for (final p in resolver.ports(d))
        if (d.pinLabelId(p.ref.portId) == end.portId) p.label,
    ];
    return '${name(d)}:${labels.isEmpty ? end.portId : labels.join('/')}';
  }

  String description(LineEnds ends) => '${pin(ends.from)} – ${pin(ends.to)}';
  void connector(
    String code,
    CoreText text,
    DrawingElement? old,
    LineEnds? next,
  ) {
    final before = old?.lineEnds;
    final after = next?.remap(origins);
    changes.add(
      LineViewIssue._(
        code,
        text,
        after == null ? sheet.id : source.id,
        after?.from.deviceId ?? before!.from.deviceId,
        graphicId: old?.id,
        before: before,
        after: after,
      ),
    );
  }

  void warn(String device, CoreText text) {
    issues.add(
      LineViewIssue._('incomplete_bundle', text, source.id, origins[device]!),
    );
  }

  final pairs = <LineEnds>[];
  // Keep the existing branch root when a sheet is reordered or a branch is added.
  final ordered = sheet.devices
      .where((d) => placed.contains(d.id))
      .followedBy(missing);
  for (final ends in _connections(ordered, resolver, circuit, warn)) {
    yield null;
    if (ends == null) continue;
    if (!placed.contains(ends.from.deviceId) ||
        !placed.contains(ends.to.deviceId)) {
      connector(
        'connector_added',
        Msg.lineNeedsSymbol(description(ends)),
        null,
        ends,
      );
      continue;
    }
    pairs.add(ends);
  }
  final remaining = <String, DrawingElement>{};
  final exact = <(TerminalRef, TerminalRef), DrawingElement>{};
  for (final g in sheet.graphics) {
    if (g.lineEnds case final e?) {
      remaining[g.id] = g;
      exact.putIfAbsent((e.from, e.to), () => g);
    }
    yield null;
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
        Msg.linePathChanged(description(ends)),
        old,
        ends,
      );
    } else {
      // Only a unique shared end identifies a rerouted branch.
      final candidates = {
        for (final end in [ends.from, ends.to])
          if (unmatched[end] == 1 && byEnd[end]?.length == 1)
            byEnd[end]!.single,
      };
      old = candidates.singleOrNull;
      if (old == null || remaining.remove(old.id) == null) {
        connector(
          'connector_added',
          Msg.lineConnectorAdded(description(ends)),
          null,
          ends,
        );
        if (next != null) additions.add(next);
        continue;
      }
      connector(
        'connector_changed',
        Msg.lineConnectorChanged(description(old.lineEnds!), description(ends)),
        old,
        ends,
      );
    }
    if (next != null) {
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
    connector(
      'connector_removed',
      Msg.lineConnectorRemoved(description(g.lineEnds!)),
      g,
      null,
    );
    yield null;
  }
  final command = RefreshLineView(
    projectId: project.id,
    baseRevision: project.revision,
    sheetId: sheet.id,
    sourceId: source.id,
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
