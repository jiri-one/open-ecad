// SPDX-License-Identifier: GPL-3.0-or-later
import 'commands.dart';
import 'cable_assignments.dart';
import 'model.dart';
import 'potentials.dart';
import 'printed_sheet.dart';
import 'resolver.dart';

bool isSchematicEdit(EcadCommand command) => switch (command) {
  SetReferenceSettings() ||
  SetReferenceOverrides() ||
  SetPreferredOccurrence() ||
  SetMainFunction() ||
  AddWire() ||
  UpdateWire() ||
  DeleteWire() ||
  DeleteWiring() ||
  MoveDevices() ||
  MirrorDevices() ||
  UpdateDevice() ||
  UpdateDevices() ||
  AddDevice() ||
  DeleteDevices() ||
  InsertIntoWire() ||
  MoveIntoWire() ||
  InsertJunction() ||
  AddConnectionCorner() ||
  UpdateConnectionCorner() ||
  DeleteConnectionCorner() ||
  AddContinuationMarker() ||
  UpdateContinuationMarker() ||
  DeleteContinuationMarker() => true,
  _ => false,
};

Iterable<String> _ids(Sheet s) sync* {
  yield s.id;
  yield* s.structureAreas.map((a) => a.id);
  for (final d in s.devices) {
    yield d.id;
  }
  for (final m in s.continuations) {
    yield m.id;
  }
  for (final c in s.corners) {
    yield c.id;
  }
  for (final w in s.wires) {
    yield w.id;
  }
}

int _ports(Device d) => switch (d.symbol) {
  BuiltinSymbolSpec(:final bindings) => bindings.length,
  PortBlockSpec(:final ports) => ports.length,
  TerminalSymbolSpec(:final sides) => sides.length,
};

class SchematicIndex {
  SchematicIndex(EcadProject project) : _blocks = BlockEditIndex(project) {
    final print = PrintedDocument(project);
    final firstReport = project.pages.indexWhere(
      (s) => s.report != null && print.sheet(s).listsOccurrences,
    );
    final routedMaterials = project.hasRoutedHarnessMaterials;
    bool readsWiring(Sheet s) =>
        s.report != null &&
        (routedMaterials ||
            BomReportKind.wiringReports.contains(s.report?.kind));
    final firstWiring = project.pages.indexWhere(readsWiring);
    for (final (i, s) in project.pages.indexed) {
      _track(s, true);
      _known.addAll(s.blocks.map((b) => b.id));
      _numbers.add(pageDesignationKey(s));
      _labels.add(referenceKey(fullPageDesignation(s)));
      if (s.report != null) _reports.add(s);
      if (s.locked) {
        final page = print.sheet(s);
        for (final source in page.sources) {
          (_lockedBySource[source] ??= {}).add(s);
        }
        if (s.devices.isNotEmpty || s.continuations.isNotEmpty) {
          _addressReaders.add(s);
        }
        for (final name in page.documentKeys) {
          (_lockedByField[name] ??= {}).add(s);
        }
        final bindings = page.geometry.bindings;
        if (page.readsCount ||
            bindings.contains('project.sheetCount') ||
            i == project.pages.length - 1 && bindings.contains('sheet.next')) {
          appendReaders.add(s);
        }
        if (s.harnessId != null) _wiringReaders.add(s);
        if (s.report != null) _lockedTables.add(s);
        if (page.listsOccurrences) _lockedReports.add(s);
        if (s.mountingView case final view? when !view.projection.holesOnly) {
          _wiringReaders.add(s);
        }
        if (firstWiring >= 0 &&
            (readsWiring(s) ||
                page.readsCount ||
                i > firstWiring && page.readsPosition)) {
          _wiringReaders.add(s);
        }
        if (firstReport >= 0 &&
            (page.readsCount || i > firstReport && page.readsPosition)) {
          _paginationReaders.add(s);
        }
      }
      for (final g in s.graphics) {
        _known.add(g.id);
      }
    }
    _known.add(project.id);
    for (final d in project.blockDefinitions) {
      _known.addAll([d.revisionId, d.variantId, d.familyId]);
    }
    _known.addAll(project.sections.map((s) => s.id));
    _known.addAll(project.sheetProfiles.map((p) => p.id));
    _known.addAll(project.sheetTemplates.map((t) => t.id));
    for (final component in project.components) {
      _known.add(component.id);
      if (component.cable case final cable?) {
        _known.addAll(cable.ids);
        for (final row in cable.rows) {
          if (row.connection case final link?) _assigned[link.wireId] = link;
        }
      }
      if (component.electrical case final model?) {
        for (final t in model.terminals) {
          _known.add(t.id);
        }
        for (final f in model.functions) {
          _known.add(f.id);
        }
      }
    }
    for (final a in project.articles) {
      _known.add(a.id);
    }
    for (final link in project.continuationLinks) {
      _known.add(link.id);
    }
    for (final h in project.harnesses) {
      _known.addAll(h.ids);
    }
    for (final strip in project.terminalStrips) {
      _known.add(strip.id);
    }
    for (final layout in project.mountingLayouts) {
      _known.add(layout.id);
      _known.addAll(layout.detailIds);
      for (final placement in layout.placements) {
        _known.add(placement.id);
      }
    }
  }

  final BlockEditIndex _blocks;
  final _known = <String>{};
  final _assigned = <String, CoreConnection>{};
  final _numbers = <String>{}, _labels = <String>{};
  final _reports = <Sheet>[];
  bool available(Sheet page) =>
      !_known.contains(page.id) &&
      !_numbers.contains(pageDesignationKey(page)) &&
      !_labels.contains(referenceKey(fullPageDesignation(page))) &&
      !_reports.any((r) => isReportContinuation(r, page));
  final appendReaders = <Sheet>{};
  final _occurrences = <String, Set<Sheet>>{};
  // Lock, layout and report changes invalidate the whole index.
  final _lockedBySource = <String, Set<Sheet>>{};
  final _addressReaders = <Sheet>{};
  final _lockedReports = <Sheet>{};
  final _wiringReaders = <Sheet>{};
  final _lockedTables = <Sheet>{};
  final _paginationReaders = <Sheet>{};
  final _lockedByField = <String, Set<Sheet>>{};
  Set<Sheet> componentTextReaders(
    EcadProject before,
    EcadProject after,
    String id,
  ) {
    final oldPrint = PrintedDocument(before),
        nextPrint = PrintedDocument(after);
    return {
      ...?_lockedBySource[id],
      ..._lockedTables,
      if (before.pages.any((page) => page.report != null))
        for (final sheet in before.pages)
          if (sheet.locked &&
              !oldPrint.sheet(sheet).samePageNumbersAs(nextPrint.sheet(sheet)))
            sheet,
    };
  }

  int _portsTotal = 0, _devices = 0, _wires = 0, _corners = 0, _markers = 0;

  void _track(Sheet sheet, bool add) {
    final sign = add ? 1 : -1;
    _devices += sign * sheet.devices.length;
    _wires += sign * sheet.wires.length;
    _corners += sign * sheet.corners.length;
    _markers += sign * sheet.continuations.length;
    if (add) {
      _known.addAll(_ids(sheet));
    } else {
      _known.removeAll(_ids(sheet));
    }
    void track(String key) {
      if (add) {
        (_occurrences[key] ??= {}).add(sheet);
      } else {
        final sheets = _occurrences[key];
        if (sheets != null && sheets.remove(sheet) && sheets.isEmpty)
          _occurrences.remove(key);
      }
    }

    for (final d in sheet.devices) {
      _portsTotal += sign * _ports(d);
      if (d.mode == OccurrenceMode.wiring || d.preferred) track(d.componentId);
    }
    for (final m in sheet.continuations) {
      track(m.linkId);
    }
  }

  Iterable<Sheet> _sheetsFor(ElectricalNode node) =>
      _occurrences[node.componentId ?? node.linkId] ?? const <Sheet>[];

  ConnectivityIndex networkOn(EcadProject project, Sheet sheet) => _network(
    ProjectResolver(project),
    sheet,
    _sheetsFor,
    includeDrafts: false,
  );

  static ConnectivityIndex previewNetwork(
    ProjectResolver resolver,
    Sheet sheet,
  ) {
    final cache = <String, Set<Sheet>>{};
    Iterable<Sheet> sources(ElectricalNode node) {
      final id = node.componentId ?? node.linkId!;
      return cache[id] ??= {
        if (node.linkId != null)
          for (final o in resolver.continuations.occurrences(id)) o.sheet
        else
          for (final o in resolver.occurrencesOf(id))
            if (o.device.mode == OccurrenceMode.wiring) o.sheet,
      };
    }

    return _network(resolver, sheet, sources, includeDrafts: true);
  }

  static ConnectivityIndex _network(
    ProjectResolver resolver,
    Sheet sheet,
    Iterable<Sheet> Function(ElectricalNode) sources, {
    required bool includeDrafts,
  }) {
    final wiring = _Wiring();
    if (includeDrafts || resolver.project.analyses(sheet)) {
      wiring.add(resolver, sheet);
      _includeRemote(
        resolver,
        {sheet},
        wiring,
        sources,
        includeDrafts: includeDrafts,
      );
    }
    return ConnectivityIndex.fromWiring(resolver, wiring.nodes, wiring.wires);
  }

  static void _includeRemote(
    ProjectResolver old,
    Set<Sheet> previous,
    _Wiring wiring,
    Iterable<Sheet> Function(ElectricalNode) sources, {
    _Wiring? other,
    bool includeDrafts = true,
    List<EcadCommand> commands = const [],
  }) {
    final seen = <ElectricalNode>{};
    final pending = <ElectricalNode>[];
    void enqueue(ElectricalNode node) {
      if (node.cornerId == null && seen.add(node)) pending.add(node);
    }

    wiring.nodes.values.forEach(enqueue);
    other?.nodes.values.forEach(enqueue);
    // A batch can use an intermediate binding in the permitted graph.
    if (commands.length > 1) {
      for (final c in commands) {
        switch (c) {
          case UpdateContinuationMarker(:final marker):
            enqueue(ElectricalNode.link(marker.linkId));
          case UpdateDevice() || UpdateDevices():
            final devices =
                c is UpdateDevice ? [c.device] : (c as UpdateDevices).devices;
            for (final d in devices) {
              for (final id in boundTerminals(d)) {
                enqueue(ElectricalNode.terminal(d.componentId, id));
              }
            }
          default:
            break;
        }
      }
    }
    // Unchanged sheets matter only through a shared terminal or link.
    final external = <Wire>{};
    while (pending.isNotEmpty) {
      final node = pending.removeLast();
      for (final s in sources(node)) {
        if (previous.contains(s) ||
            (!includeDrafts && !old.project.analyses(s)))
          continue;
        final remote = _external[s] ??= _ExternalSheet(old, s);
        remote.visit(
          node,
          (ref, n) {
            wiring.nodes[ref] = n;
            other?.nodes[ref] = n;
          },
          external,
          enqueue,
        );
      }
    }
    wiring.wires.addAll(external);
    other?.wires.addAll(external);
  }
}

class SchematicDelta {
  SchematicDelta(this._index, this.before, this.after) {
    if (identical(before.pages, after.pages)) {
      PrintedDocument.reuseDrawings(before, after);
    } else {
      for (final (i, sheet) in after.pages.indexed) {
        final old = before.pages[i];
        if (identical(old, sheet)) continue;
        previous.add(old);
        changed.add(sheet);
      }
    }
    if (previous.isEmpty && identical(before.components, after.components)) {
      ProjectResolver(after).reuseWiringSites(before);
    }
  }

  final SchematicIndex _index;
  final EcadProject before, after;
  final previous = <Sheet>{}, changed = <Sheet>{};

  void commit() {
    if (previous.length == 1 && changed.length == 1) {
      reuseWirePotentials(before, after, previous.single, changed.single);
    }
    for (final s in previous) {
      _index._track(s, false);
    }
    for (final s in changed) {
      _index._track(s, true);
    }
  }

  bool get fieldsOnly => identical(before.drawingKey, after.drawingKey);

  late final _changedFields = {
    for (final key in {
      ...before.documentFields.keys,
      ...after.documentFields.keys,
    })
      if (boundDocumentField(
            before.documentFields,
            key,
            before.documentLanguage,
          ) !=
          boundDocumentField(after.documentFields, key, after.documentLanguage))
        key,
  };

  Set<String>? get changedBindings =>
      fieldsOnly ? {for (final key in _changedFields) 'document.$key'} : null;

  Set<Sheet>? affectedLockedSheets() {
    if (!identical(before.referenceSettings, after.referenceSettings))
      return null;
    final result = <Sheet>{};
    if (!identical(before.documentFields, after.documentFields)) {
      for (final key in _changedFields) {
        final sheets = _index._lockedByField[key];
        if (sheets != null) result.addAll(sheets);
      }
    }
    if (fieldsOnly) return result;
    result.addAll(_index._wiringReaders);
    void include(String id) {
      final dependents = _index._lockedBySource[id];
      if (dependents != null) result.addAll(dependents);
    }

    void component(String id) {
      include(id);
      result.addAll(_index._lockedReports);
    }

    for (final page in previous) {
      if (page.locked) result.add(page);
      // The landing in a continuation label can change with any local wire.
      for (final marker in page.continuations) {
        include(marker.linkId);
      }
    }
    final removed = {
      for (final page in previous)
        for (final d in page.devices) (page.id, d.id): d,
    };
    var addressesChanged = previous.any((s) => s.corners.isNotEmpty);
    for (final page in changed) {
      if (page.corners.isNotEmpty) addressesChanged = true;
      for (final marker in page.continuations) {
        include(marker.linkId);
      }
      for (final d in page.devices) {
        final old = removed.remove((page.id, d.id));
        if (identical(old, d)) continue;
        if (old?.componentId != d.componentId ||
            old?.functionId != d.functionId ||
            !identical(old?.symbol, d.symbol)) {
          addressesChanged = true;
        }
        // A new component on a sheet can repaginate the report and all page totals.
        if (old?.componentId != d.componentId) {
          result.addAll(_index._paginationReaders);
          if (old != null) component(old.componentId);
        }
        component(d.componentId);
      }
    }
    if (removed.isNotEmpty) result.addAll(_index._paginationReaders);
    // A new contact can disambiguate a printed name on an unrelated sheet.
    if (addressesChanged || removed.isNotEmpty) {
      result.addAll(_index._addressReaders);
    }
    for (final d in removed.values) {
      component(d.componentId);
    }
    if (!identical(before.components, after.components)) {
      for (final (i, c) in after.components.indexed) {
        if (!identical(c, before.components[i])) component(c.id);
      }
    }
    return result;
  }

  Set<Sheet> relatedSheets() => {
    ...changed,
    for (final id in {
      for (final s in changed)
        for (final d in s.devices) d.componentId,
    })
      for (final sheet in _index._occurrences[id] ?? const <Sheet>{})
        if (!previous.contains(sheet)) sheet,
  };

  bool withinLimits() {
    var ports = _index._portsTotal;
    var preferences = false;
    final paired = <(String, String, String)>{};
    for (final s in previous) {
      for (final m in s.continuations) {
        if (m.pairGroup case final group?) paired.add((m.linkId, group, m.id));
      }
      for (final d in s.devices) {
        ports -= _ports(d);
      }
    }
    for (final s in changed) {
      // Other members of a newly assigned pair can be on unchanged sheets.
      for (final m in s.continuations) {
        if (m.pairGroup case final group?
            when !paired.contains((m.linkId, group, m.id))) {
          return false;
        }
      }
      for (final d in s.devices) {
        ports += _ports(d);
        if (_ports(d) > 256) return false;
        preferences |= d.preferred;
      }
    }
    if (preferences) {
      final main = <String>{}, preferred = <(String, String)>{};
      for (final sheet in relatedSheets()) {
        for (final d in sheet.devices) {
          if (d.isMainFunction && !main.add(d.componentId)) return false;
          if (d.preferred && !preferred.add((d.componentId, d.functionId)))
            return false;
        }
      }
    }
    int total(int initial, int Function(Sheet) count) =>
        changed.fold(initial, (n, s) => n + count(s)) -
        previous.fold<int>(0, (n, s) => n + count(s));
    return ports <= ProjectLimits.maxPorts &&
        total(_index._devices, (s) => s.devices.length) <=
            ProjectLimits.maxDevices &&
        total(_index._corners, (s) => s.corners.length) <=
            ProjectLimits.maxDevices &&
        total(_index._markers, (s) => s.continuations.length) <=
            ProjectLimits.maxDevices &&
        total(_index._wires, (s) => s.wires.length) <= ProjectLimits.maxWires;
  }

  void checkBlocks() => changed.forEach(_index._blocks.checkEdit);
  void checkCores() => CableAssignments.checkChangedPaths(
    after,
    _index._assigned,
    previous,
    changed,
  );

  bool uniqueIds(Set<String> ids) {
    final replaced = previous.expand(_ids).toSet();
    return ids.every(
      (id) => replaced.contains(id) || !_index._known.contains(id),
    );
  }

  (ConnectivityIndex, ConnectivityIndex) networks(List<EcadCommand> commands) {
    final old = ProjectResolver(before), next = ProjectResolver(after);
    final a = _Wiring(), b = _Wiring();
    for (final s in previous) {
      a.add(old, s);
    }
    for (final s in changed) {
      b.add(next, s);
    }
    SchematicIndex._includeRemote(
      old,
      previous,
      a,
      _index._sheetsFor,
      other: b,
      commands: commands,
    );
    return (
      ConnectivityIndex.fromWiring(old, a.nodes, a.wires),
      ConnectivityIndex.fromWiring(next, b.nodes, b.wires),
    );
  }
}

final _external = Expando<_ExternalSheet>();

class _Wiring {
  final nodes = <WireEndpoint, ElectricalNode>{};
  final wires = <Wire>[];
  void add(ProjectResolver resolver, Sheet sheet) {
    ConnectivityIndex.collectSheet(resolver, sheet, nodes, wires);
  }
}

class _ExternalSheet extends _Wiring {
  final _aliases = <ElectricalNode, List<WireEndpoint>>{};
  final _edges = <ElectricalNode, List<Wire>>{};
  _ExternalSheet(ProjectResolver resolver, Sheet sheet) {
    add(resolver, sheet);
    for (final e in nodes.entries) {
      (_aliases[e.value] ??= []).add(e.key);
    }
    for (final w in wires) {
      (_edges[nodes[w.from]!] ??= []).add(w);
      (_edges[nodes[w.to]!] ??= []).add(w);
    }
  }
  void visit(
    ElectricalNode start,
    void Function(WireEndpoint, ElectricalNode) add,
    Set<Wire> external,
    void Function(ElectricalNode) enqueue,
  ) {
    final remaining = [start];
    while (remaining.isNotEmpty) {
      final n = remaining.removeLast();
      for (final ref in _aliases[n] ?? const <WireEndpoint>[]) {
        add(ref, n);
      }
      for (final w in _edges[n] ?? const <Wire>[]) {
        if (!external.add(w)) continue;
        final other = nodes[w.from] == n ? nodes[w.to]! : nodes[w.from]!;
        if (other.cornerId != null) {
          remaining.add(other);
        } else {
          enqueue(other);
        }
      }
    }
  }
}
