// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'model.dart';
import 'resolver.dart';
import 'validation.dart';

typedef FindingEndpoint = ({WireEndpoint ref, ElectricalNode? node});

typedef FindingKey =
    ({
      String code,
      String? duplicateValue,
      String? sheetId,
      Vec2? position,
      String? componentId,
      String? terminalId,
      String? deviceId,
      String? wireId,
      (FindingEndpoint, FindingEndpoint)? ends,
      WireEndpoint? endpoint,
      String? markerId,
      String? linkId,
      String? articleId,
      String? graphicId,
      String? layoutId,
      String? relatedId,
    });

typedef ProjectFinding =
    ({
      FindingKey key,
      DiagnosticSeverity severity,
      String? sheetId,
      String? componentId,
      String? deviceId,
      String? wireId,
      Vec2? position,
    });

enum ConnectivityCheck { completed, skipped }

const _connectivityCodes = {
  'no_route',
  'wire_waypoints_bypassed',
  'repeated_wiring_terminal',
  'unconnected_port',
  'unconnected_continuation',
  'orphan_continuation',
};

final class FindingDelta {
  FindingDelta._({
    required this.projectId,
    required this.beforeRevision,
    required this.afterRevision,
    required this.beforeConnectivity,
    required this.afterConnectivity,
    required List<ProjectFinding> introduced,
    required Iterable<ProjectFinding> resolved,
    required List<ProjectFinding> persisting,
    required List<ProjectFinding> uncompared,
  }) : introduced = List.unmodifiable(introduced),
       resolved = List.unmodifiable(resolved),
       persisting = List.unmodifiable(persisting),
       uncompared = List.unmodifiable(uncompared);

  final String projectId;
  final int beforeRevision;
  final int afterRevision;
  final ConnectivityCheck beforeConnectivity;
  final ConnectivityCheck afterConnectivity;
  final List<ProjectFinding> introduced;
  final List<ProjectFinding> resolved;
  final List<ProjectFinding> persisting;
  final List<ProjectFinding> uncompared;
}

final class OverlapLimitExceeded implements Exception {
  const OverlapLimitExceeded(this.layoutId);
  final String layoutId;
}

final class ProjectFindings {
  // A single surface warning can otherwise expand to hundreds of millions of pairs.
  static const maxOverlapPairs = 100000;

  factory ProjectFindings(
    EcadProject project, {
    Iterable<Diagnostic>? diagnostics,
  }) {
    // A filtered diagnostic list may omit the error that prevented wiring checks.
    final validation = validateProject(project);
    return ProjectFindings._(
      project.id,
      project.revision,
      validation.any((d) => d.severity == DiagnosticSeverity.error)
          ? ConnectivityCheck.skipped
          : ConnectivityCheck.completed,
      List.unmodifiable(_Keys(project).resolveAll(diagnostics ?? validation)),
    );
  }

  ProjectFindings._(
    this.projectId,
    this.revision,
    this.connectivity,
    this.items,
  );

  final String projectId;
  final int revision;
  final ConnectivityCheck connectivity;
  final List<ProjectFinding> items;

  FindingDelta changesSince(ProjectFindings before) {
    if (before.projectId != projectId) {
      throw ArgumentError.value(before.projectId, 'before.projectId');
    }
    final compareConnectivity =
        before.connectivity == ConnectivityCheck.completed &&
        connectivity == ConnectivityCheck.completed;
    final uncompared = <ProjectFinding>[];
    Iterable<ProjectFinding> comparable(ProjectFindings snapshot) sync* {
      for (final item in snapshot.items) {
        if (!compareConnectivity &&
            _connectivityCodes.contains(item.key.code)) {
          uncompared.add(item);
        } else {
          yield item;
        }
      }
    }

    // Some integrity checks provide only a code. Preserve their multiplicity.
    final unmatched = <FindingKey, List<ProjectFinding>>{};
    for (final item in comparable(before)) {
      (unmatched[item.key] ??= []).add(item);
    }
    final introduced = <ProjectFinding>[];
    final persisting = <ProjectFinding>[];
    for (final item in comparable(this)) {
      final matches = unmatched[item.key];
      if (matches == null || matches.isEmpty) {
        introduced.add(item);
      } else {
        matches.removeLast();
        persisting.add(item);
      }
    }
    return FindingDelta._(
      projectId: projectId,
      beforeRevision: before.revision,
      afterRevision: revision,
      beforeConnectivity: before.connectivity,
      afterConnectivity: connectivity,
      introduced: introduced,
      resolved: unmatched.values.expand((remaining) => remaining),
      persisting: persisting,
      uncompared: uncompared,
    );
  }
}

typedef _LocatedWire = ({Sheet sheet, Wire wire});
typedef _DiagnosticGroup =
    (String, String?, String?, String?, DiagnosticSeverity);

class _Keys {
  _Keys(this.project);

  final EcadProject project;
  int _pairCount = 0;
  late final resolver = ProjectResolver(project);
  late final devices = {
    for (final sheet in project.pages)
      for (final device in sheet.devices) device.id: device,
  };
  late final links = {
    for (final sheet in project.pages)
      for (final marker in sheet.continuations) marker.id: marker.linkId,
  };
  late final wires = _indexWires();
  late final parallel = _indexWires(duplicatesOnly: true);
  final _sheetDevices = <Sheet, Map<String, Device>>{};
  late final _designations = _conflicts([
    for (final strip in project.terminalStrips)
      (null, referenceKey(strip.reference.full), null),
    for (final component in project.components)
      (
        component.id,
        referenceKey(resolver.fullDesignation(component)),
        resolver.componentDesignationKey(component),
      ),
  ]);
  late final _sheetNumbers = _conflicts([
    for (final sheet in project.pages)
      (
        sheet.id,
        pageDesignationKey(sheet),
        referenceKey(fullPageDesignation(sheet)),
      ),
  ]);
  late final _terminalConflicts = _byOwner([
    for (final c in project.components)
      if (c.electrical case final electrical?)
        for (final label in _repeated(
          electrical.terminals.map(
            (terminal) => referenceKey(terminal.designation),
          ),
        ))
          (c.id, label),
  ]);
  late final _invalidCorners = _byOwner([
    for (final sheet in project.pages)
      for (final corner in sheet.corners)
        if (!(corner.position.x.abs() <= ProjectLimits.maxCoordinate &&
            corner.position.y.abs() <= ProjectLimits.maxCoordinate))
          (sheet.id, corner.id),
  ]);
  final _terminals = <String, Map<String, ElectricalNode>>{};

  Iterable<String> _duplicateValues(Diagnostic d) => switch (d.code) {
    'duplicate_designation' => _designations[d.componentId] ?? const [],
    'duplicate_sheet_number' => _sheetNumbers[d.sheetId] ?? const [],
    'duplicate_id' => _repeated(_projectIds(project)),
    'duplicate_link_label' => _repeated(
      project.continuationLinks.map((link) => referenceKey(link.label)),
    ),
    'duplicate_terminal_designation' =>
      _terminalConflicts[d.componentId] ?? const [],
    _ => const [],
  };

  Map<String, List<_LocatedWire>> _indexWires({bool duplicatesOnly = false}) {
    final result = <String, List<_LocatedWire>>{};
    for (final sheet in project.pages) {
      final seen = <(WireEndpoint, WireEndpoint)>{};
      for (final wire in sheet.wires) {
        if (duplicatesOnly && seen.add(_ordered(wire))) continue;
        (result[wire.id] ??= []).add((sheet: sheet, wire: wire));
      }
    }
    return result;
  }

  Iterable<ProjectFinding> resolveAll(Iterable<Diagnostic> diagnostics) sync* {
    // Missing identities must be inferred as a group since identical
    // diagnostics may arrive in any order.
    final ambiguous = <_DiagnosticGroup, List<Diagnostic>>{};
    for (final d in diagnostics) {
      if (_sheetGeometry(d) ||
          _duplicateCodes.contains(d.code) ||
          d.wireId != null && _wireLocationCodes.contains(d.code)) {
        final key = (d.code, d.sheetId, d.wireId, d.componentId, d.severity);
        (ambiguous[key] ??= []).add(d);
      } else {
        yield* _resolve(d);
      }
    }
    for (final group in ambiguous.values) {
      final d = group.first;
      final inferred = _locations(d).toList();
      if (inferred.length != group.length &&
          _duplicateCodes.contains(d.code) &&
          inferred.isNotEmpty &&
          inferred.every((item) => item.key == inferred.first.key)) {
        for (final _ in group) {
          yield inferred.first;
        }
      } else if (inferred.length <= group.length) {
        yield* inferred;
        yield* group.skip(inferred.length).map(_finding);
      } else {
        // A filtered subset may be too small to identify any one location.
        yield* group.map(_finding);
      }
    }
  }

  Iterable<ProjectFinding> _locations(Diagnostic d) sync* {
    if (_duplicateCodes.contains(d.code)) {
      if (d.code == 'duplicate_id') {
        // Frame validation has its own ID scope and stops at the first conflict.
        final template =
            _repeated(project.frameTemplates.map((t) => t.id)).firstOrNull;
        if (template != null) yield _finding(d, relatedId: template);
      }
      for (final value in _duplicateValues(d)) {
        yield _finding(d, duplicateValue: value);
      }
    } else if (d.wireId == null) {
      for (final id in _invalidCorners[d.sheetId] ?? const <String>[]) {
        yield _finding(d, relatedId: id);
      }
    } else {
      final index = d.code == 'duplicate_connection' ? parallel : wires;
      for (final entry in index[d.wireId] ?? const <_LocatedWire>[]) {
        if (d.sheetId != null && d.sheetId != entry.sheet.id) continue;
        switch (d.code) {
          case 'duplicate_connection':
            yield _finding(d, wire: entry);
          case 'same_endpoint':
            if (entry.wire.from == entry.wire.to) {
              yield _finding(d, wire: entry);
            }
          default:
            for (final ref in [entry.wire.from, entry.wire.to]) {
              if (_endpointError(entry.sheet, ref) == d.code) {
                yield _finding(d, wire: entry, endpoint: ref);
              }
            }
        }
      }
    }
  }

  String? _endpointError(Sheet sheet, WireEndpoint ref) {
    switch (ref) {
      case CornerRef(:final cornerId, :final portId):
        return sheet.cornerById(cornerId)?.direction(portId) == null
            ? 'invalid_corner_endpoint'
            : null;
      case ContinuationRef(:final markerId):
        return sheet.continuationById(markerId) == null
            ? 'missing_marker'
            : null;
      case TerminalRef(:final deviceId, :final portId):
        // With duplicate IDs the validator uses the last occurrence on this sheet.
        final byId =
            _sheetDevices[sheet] ??= {for (final d in sheet.devices) d.id: d};
        final device = byId[deviceId];
        if (device == null) return 'missing_device';
        if (device.mode != OccurrenceMode.wiring) return 'reference_endpoint';
        return geometryFor(device).portById(portId) == null
            ? 'invalid_port'
            : null;
    }
  }

  Iterable<ProjectFinding> _resolve(Diagnostic d) sync* {
    if (d.code == 'mounting_overlap' && d.layoutId != null) {
      final layout = resolver.layouts[d.layoutId];
      if (layout != null) {
        var found = false;
        for (final (a, b) in _overlaps(layout)) {
          if (++_pairCount > ProjectFindings.maxOverlapPairs) {
            throw OverlapLimitExceeded(layout.id);
          }
          found = true;
          yield _finding(d, componentId: a, relatedId: b);
        }
        if (found) return;
      }
    }
    final route = d.code == 'no_route' || d.code == 'wire_waypoints_bypassed';
    yield _finding(d, wire: route ? wires[d.wireId]?.singleOrNull : null);
  }

  ProjectFinding _finding(
    Diagnostic d, {
    String? componentId,
    String? relatedId,
    String? duplicateValue,
    _LocatedWire? wire,
    WireEndpoint? endpoint,
  }) {
    final device = d.deviceId == null ? null : devices[d.deviceId];
    var deviceId = d.code == 'duplicate_main_function' ? null : d.deviceId;
    final duplicate = d.code == 'duplicate_connection';
    ElectricalNode? terminal;
    if (device != null && d.portLabel != null) {
      final ports =
          _terminals[device.id] ??= {
            for (final port in resolver.ports(device)) port.label: port.node,
          };
      terminal = ports[d.portLabel];
      // Multiplicity belongs to the physical terminal, regardless of which
      // occurrence validation happens to visit first.
      if (terminal != null &&
          (d.code == 'unconnected_port' ||
              d.code == 'repeated_wiring_terminal')) {
        deviceId = null;
      }
    }
    (FindingEndpoint, FindingEndpoint)? ends;
    if (wire != null && endpoint == null) {
      final pair = _ordered(wire.wire);
      FindingEndpoint end(WireEndpoint ref) => (
        ref: ref,
        node: resolver.nodeFor(wire.sheet, ref),
      );
      ends = (end(pair.$1), end(pair.$2));
    }
    componentId ??= d.componentId ?? device?.componentId;
    final sheetId = d.sheetId ?? wire?.sheet.id;
    final anchored =
        duplicateValue != null ||
        componentId != null ||
        deviceId != null ||
        d.wireId != null ||
        relatedId != null ||
        d.graphicId != null ||
        d.markerId != null ||
        d.articleId != null;
    return (
      key: (
        code: d.code,
        duplicateValue: duplicateValue,
        componentId:
            d.code == 'duplicate_designation' && duplicateValue != null
                ? null
                : componentId,
        terminalId: terminal?.terminalId,
        deviceId: deviceId,
        wireId: duplicate && ends != null ? null : d.wireId,
        endpoint: endpoint,
        ends: ends,
        markerId: d.markerId,
        linkId: d.markerId == null ? null : links[d.markerId],
        articleId: d.articleId,
        graphicId: d.graphicId,
        layoutId: d.layoutId,
        relatedId: relatedId,
        sheetId: duplicate || !anchored ? sheetId : null,
        position: anchored ? null : d.position,
      ),
      severity: d.severity,
      sheetId: sheetId,
      componentId: componentId,
      deviceId: d.deviceId,
      wireId: d.wireId,
      position: d.position ?? device?.position,
    );
  }

  Iterable<(String, String)> _overlaps(MountingLayout layout) sync* {
    // Validation emits one warning per surface, even when a new pair collides.
    const tolerance = 1e-8;
    final boxes = [
      for (final p in layout.placements)
        if (resolver.mountingBounds(p) case final box?)
          (id: p.componentId, box: box),
    ]..sort((a, b) => a.box.x.compareTo(b.box.x));
    for (final (i, a) in boxes.indexed) {
      for (var j = i + 1; j < boxes.length; j++) {
        final b = boxes[j];
        if (b.box.x >= a.box.x + a.box.width - tolerance) break;
        if (a.box.x < b.box.x + b.box.width - tolerance &&
            a.box.y < b.box.y + b.box.height - tolerance &&
            b.box.y < a.box.y + a.box.height - tolerance) {
          yield a.id.compareTo(b.id) < 0 ? (a.id, b.id) : (b.id, a.id);
        }
      }
    }
  }
}

const _duplicateCodes = {
  'duplicate_designation',
  'duplicate_sheet_number',
  'duplicate_id',
  'duplicate_link_label',
  'duplicate_terminal_designation',
};

Map<String, List<String>> _byOwner(Iterable<(String, String)> entries) {
  final groups = <String, List<String>>{};
  for (final (owner, value) in entries) {
    (groups[owner] ??= []).add(value);
  }
  return groups;
}

// The validator checks the second representation only if the first is unique.
Map<String?, List<String>> _conflicts(
  Iterable<(String?, String, String?)> entries,
) {
  final primary = <String>{};
  final secondary = <String>{};
  final conflicts = <String?, List<String>>{};
  for (final (id, value, alternate) in entries) {
    if (value.isEmpty) continue;
    if (!primary.add(value)) {
      (conflicts[id] ??= []).add(value);
    } else if (alternate != null && !secondary.add(alternate)) {
      (conflicts[id] ??= []).add(alternate);
    }
  }
  return conflicts;
}

Iterable<String> _repeated(Iterable<String> values) sync* {
  final seen = <String>{};
  for (final value in values) {
    if (!seen.add(value)) yield value;
  }
}

Iterable<String> _projectIds(EcadProject project) sync* {
  yield project.id;
  yield* project.articles.map((a) => a.id);
  yield* project.terminalStrips.map((s) => s.id);
  yield* project.continuationLinks.map((link) => link.id);
  for (final component in project.components) {
    yield component.id;
    if (component.electrical case final electrical?) {
      yield* electrical.terminals.map((t) => t.id);
      yield* electrical.functions.map((f) => f.id);
    }
  }
  for (final layout in project.mountingLayouts) {
    yield layout.id;
    yield* layout.placements.map((p) => p.id);
  }
  for (final sheet in project.pages) {
    yield sheet.id;
    yield* sheet.devices.map((d) => d.id);
    yield* sheet.corners.map((c) => c.id);
    yield* sheet.continuations.map((m) => m.id);
    yield* sheet.wires.map((w) => w.id);
    yield* sheet.graphics.map((g) => g.id);
  }
}

(WireEndpoint, WireEndpoint) _ordered(Wire wire) {
  String port(WireEndpoint ref) => switch (ref) {
    TerminalRef(:final portId) => 't$portId',
    CornerRef(:final portId) => 'c$portId',
    ContinuationRef() => '',
  };
  final a = wire.from, b = wire.to;
  final order = a.ownerId.compareTo(b.ownerId);
  return (order < 0 || order == 0 && port(a).compareTo(port(b)) <= 0)
      ? (a, b)
      : (b, a);
}

bool _sheetGeometry(Diagnostic d) =>
    d.code == 'invalid_geometry' &&
    d.sheetId != null &&
    d.position == null &&
    d.wireId == null &&
    d.deviceId == null &&
    d.markerId == null &&
    d.graphicId == null &&
    d.layoutId == null &&
    d.componentId == null &&
    d.articleId == null;

const _wireLocationCodes = {
  'duplicate_connection',
  'same_endpoint',
  'invalid_corner_endpoint',
  'missing_device',
  'reference_endpoint',
  'invalid_port',
  'missing_marker',
};
