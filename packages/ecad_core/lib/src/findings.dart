// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';
import 'resolver.dart';
import 'sheet_routing.dart';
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

final class FindingDelta {
  FindingDelta._(
    this.projectId,
    this.beforeRevision,
    this.afterRevision,
    List<ProjectFinding> introduced,
    Iterable<ProjectFinding> resolved,
    List<ProjectFinding> persisting,
  ) : introduced = List.unmodifiable(introduced),
      resolved = List.unmodifiable(resolved),
      persisting = List.unmodifiable(persisting);

  final String projectId;
  final int beforeRevision;
  final int afterRevision;
  final List<ProjectFinding> introduced;
  final List<ProjectFinding> resolved;
  final List<ProjectFinding> persisting;
}

final class OverlapLimitExceeded implements Exception {
  const OverlapLimitExceeded(this.layoutId);
  final String layoutId;
}

final class ProjectFindings {
  // A single surface warning can otherwise expand to hundreds of millions of pairs.
  static const maxOverlapPairs = 100000;

  ProjectFindings(EcadProject project, {Iterable<Diagnostic>? diagnostics})
    : projectId = project.id,
      revision = project.revision,
      items = List.unmodifiable(
        (diagnostics ?? validateProject(project)).expand(
          _Keys(project).resolve,
        ),
      );

  final String projectId;
  final int revision;
  final List<ProjectFinding> items;

  FindingDelta changesSince(ProjectFindings before) {
    if (before.projectId != projectId) {
      throw ArgumentError.value(before.projectId, 'before.projectId');
    }
    // Some integrity checks provide only a code. Preserve their multiplicity.
    final unmatched = <FindingKey, List<ProjectFinding>>{};
    for (final item in before.items) {
      (unmatched[item.key] ??= []).add(item);
    }
    final introduced = <ProjectFinding>[];
    final persisting = <ProjectFinding>[];
    for (final item in items) {
      final matches = unmatched[item.key];
      if (matches == null || matches.isEmpty) {
        introduced.add(item);
      } else {
        matches.removeLast();
        persisting.add(item);
      }
    }
    return FindingDelta._(
      projectId,
      before.revision,
      revision,
      introduced,
      unmatched.values.expand((remaining) => remaining),
      persisting,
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
  late final _occurrences = _groupIds([
    for (final entry in ConnectivityIndex.build(project).portNodes.entries)
      if (entry.key is TerminalRef) (entry.value, entry.key.ownerId),
  ]);
  late final _parallel = _groupIds([
    for (final entry in wires.values) (_ordered(entry.wire), entry.wire.id),
  ]);

  Iterable<ProjectFinding> resolve(Diagnostic d) sync* {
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
  }) {
    final device = d.deviceId == null ? null : devices[d.deviceId];
    final wire = d.wireId == null ? null : wires[d.wireId];
    var deviceId = d.deviceId;
    var wireId = d.wireId;
    ElectricalNode? terminal;
    if (device != null && d.portLabel != null) {
      final ports =
          _terminals[device.id] ??= {
            for (final port in resolver.ports(device)) port.label: port.node,
          };
      terminal = ports[d.portLabel];
      if (terminal != null && d.code == 'unconnected_port') {
        // The validator reports only the first occurrence of a physical terminal.
        deviceId = null;
      } else if (terminal != null && d.code == 'repeated_wiring_terminal') {
        if (_occurrences[terminal] case final group?) {
          (deviceId, relatedId) = group.pair(device.id);
        }
      }
    }
    (FindingEndpoint, FindingEndpoint)? ends;
    if (wire != null) {
      final pair = _ordered(wire.wire);
      FindingEndpoint end(WireEndpoint ref) => (
        ref: ref,
        node: resolver.nodeFor(wire.sheet, ref),
      );
      ends = (end(pair.$1), end(pair.$2));
      if (d.code == 'duplicate_connection') {
        (wireId, relatedId) = _parallel[pair]!.pair(wire.wire.id);
      } else if (d.code == noRoute.code && d.position != null) {
        final bodies = SheetRouting(wire.sheet).bodies;
        relatedId =
            bodies.keys
                .where((id) => bodies[id]!.contains(d.position!))
                .firstOrNull;
      }
    }
    componentId ??= d.componentId ?? device?.componentId;
    final anchored =
        componentId != null ||
        deviceId != null ||
        wireId != null ||
        d.graphicId != null ||
        d.markerId != null ||
        d.articleId != null;
    return (
      key: (
        code: d.code,
        componentId: componentId,
        terminalId: terminal?.terminalId,
        deviceId: deviceId,
        wireId: wireId,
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

Map<T, _Group> _groupIds<T>(Iterable<(T, String)> items) {
  final groups = <T, _Group>{};
  for (final (key, id) in items) {
    final group = groups[key] ??= _Group(id);
    if (id.compareTo(group.smallest) < 0) group.smallest = id;
  }
  return groups;
}

class _Group {
  _Group(this.first) : smallest = first;
  final String first;
  String smallest;

  // Validation skips the first ID in document order. Skip the smallest instead.
  (String, String) pair(String id) => (id == smallest ? first : id, smallest);
}
