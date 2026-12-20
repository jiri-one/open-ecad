// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'model.dart';
import 'resolver.dart';
import 'validation.dart';

typedef FindingEndpoint = ({WireEndpoint ref, ElectricalNode? node});

typedef FindingKey =
    ({
      String code,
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
  late final wires = {
    for (final sheet in project.pages)
      for (final wire in sheet.wires) wire.id: (sheet: sheet, wire: wire),
  };
  final _terminals = <String, Map<String, ElectricalNode>>{};

  Iterable<ProjectFinding> resolveAll(Iterable<Diagnostic> diagnostics) sync* {
    // The validator omits the offending corner or wire end. Identical
    // diagnostics can arrive in any order, including after localization.
    final ambiguous =
        <(String, String?, String?, DiagnosticSeverity), List<Diagnostic>>{};
    for (final d in diagnostics) {
      if (_sheetGeometry(d) ||
          d.wireId != null && _endpointCodes.contains(d.code)) {
        final key = (d.code, d.sheetId, d.wireId, d.severity);
        (ambiguous[key] ??= []).add(d);
      } else {
        yield* _resolve(d);
      }
    }
    for (final group in ambiguous.values) {
      final d = group.first;
      final inferred = _locations(d).toList();
      // A filtered subset may be too small to identify any one location.
      if (inferred.length <= group.length) {
        yield* inferred;
        yield* group.skip(inferred.length).map(_finding);
      } else {
        yield* group.map(_finding);
      }
    }
  }

  Iterable<ProjectFinding> _locations(Diagnostic d) sync* {
    if (d.wireId == null) {
      final sheet = resolver.sheets[d.sheetId];
      if (sheet == null) return;
      for (final corner in sheet.corners) {
        final p = corner.position;
        if (!(p.x.abs() <= ProjectLimits.maxCoordinate &&
            p.y.abs() <= ProjectLimits.maxCoordinate)) {
          yield _finding(d, relatedId: corner.id);
        }
      }
    } else {
      final entry = wires[d.wireId];
      if (entry == null) return;
      for (final ref in [entry.wire.from, entry.wire.to]) {
        if (_endpointError(entry.sheet, ref) == d.code) {
          yield _finding(d, endpoint: ref);
        }
      }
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
    yield _finding(d);
  }

  ProjectFinding _finding(
    Diagnostic d, {
    String? componentId,
    String? relatedId,
    WireEndpoint? endpoint,
  }) {
    final device = d.deviceId == null ? null : devices[d.deviceId];
    final wire = d.wireId == null ? null : wires[d.wireId];
    var deviceId = d.deviceId;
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
    if (wire != null && !_endpointCodes.contains(d.code)) {
      final pair = _ordered(wire.wire);
      FindingEndpoint end(WireEndpoint ref) => (
        ref: ref,
        node: resolver.nodeFor(wire.sheet, ref),
      );
      ends = (end(pair.$1), end(pair.$2));
    }
    componentId ??= d.componentId ?? device?.componentId;
    final anchored =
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
        componentId: componentId,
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
        sheetId: anchored ? null : d.sheetId,
        position: anchored ? null : d.position,
      ),
      severity: d.severity,
      sheetId: d.sheetId ?? wire?.sheet.id,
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

(WireEndpoint, WireEndpoint) _ordered(Wire wire) {
  String port(WireEndpoint ref) => switch (ref) {
    TerminalRef(:final portId) || CornerRef(:final portId) => portId,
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

const _endpointCodes = {
  'invalid_corner_endpoint',
  'missing_device',
  'reference_endpoint',
  'invalid_port',
  'missing_marker',
};

String? _endpointError(Sheet sheet, WireEndpoint ref) {
  switch (ref) {
    case CornerRef(:final cornerId, :final portId):
      return sheet.cornerById(cornerId)?.direction(portId) == null
          ? 'invalid_corner_endpoint'
          : null;
    case ContinuationRef(:final markerId):
      return sheet.continuationById(markerId) == null ? 'missing_marker' : null;
    case TerminalRef(:final deviceId, :final portId):
      final device = sheet.deviceById(deviceId);
      if (device == null) return 'missing_device';
      if (device.mode != OccurrenceMode.wiring) return 'reference_endpoint';
      return geometryFor(device).portById(portId) == null
          ? 'invalid_port'
          : null;
  }
}
