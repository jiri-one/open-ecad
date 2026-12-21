// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:collection';

import 'cabinet_analysis.dart';
import 'model.dart';
import 'potentials.dart';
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
      CoreText text,
      NetPotential? potential,
      String? sheetId,
      String? componentId,
      String? deviceId,
      String? wireId,
      Vec2? position,
    });

enum FindingComparisonFailure { invalidBefore, invalidAfter, invalidBoth }

enum FindingSide { before, after }

typedef UncomparedFinding = ({FindingSide side, Diagnostic diagnostic});

final class FindingDelta {
  FindingDelta._(
    ProjectFindings before,
    ProjectFindings after, {
    this.reason,
    List<ProjectFinding> introduced = const [],
    List<ProjectFinding> resolved = const [],
    List<ProjectFinding> persisting = const [],
    Iterable<UncomparedFinding> uncompared = const [],
  }) : projectId = after.projectId,
       beforeRevision = before.revision,
       afterRevision = after.revision,
       structuralErrors = after.structuralErrors,
       introduced = UnmodifiableListView(introduced),
       resolved = UnmodifiableListView(resolved),
       persisting = UnmodifiableListView(persisting),
       uncompared = List.unmodifiable(uncompared);

  final String projectId;
  final int beforeRevision;
  final int afterRevision;
  final FindingComparisonFailure? reason;
  bool get comparable => reason == null;
  final List<Diagnostic> structuralErrors;
  final List<ProjectFinding> introduced;
  final List<ProjectFinding> resolved;
  final List<ProjectFinding> persisting;
  final List<UncomparedFinding> uncompared;
}

final class OverlapLimitExceeded implements Exception {
  const OverlapLimitExceeded(this.layoutId);
  final String layoutId;
}

final class ProjectFindings {
  // A single surface warning can otherwise expand to hundreds of millions of pairs.
  static const maxOverlapPairs = 100000;

  ProjectFindings(EcadProject project, {Iterable<Diagnostic>? diagnostics})
    : _project = project,
      projectId = project.id,
      revision = project.revision,
      diagnostics = diagnosticSnapshot(project),
      _selection = diagnostics == null ? null : List.unmodifiable(diagnostics);

  EcadProject? _project;
  final List<Diagnostic>? _selection;
  final List<Diagnostic> diagnostics;
  final String projectId;
  final int revision;
  late final List<Diagnostic> structuralErrors = List.unmodifiable(
    diagnostics.where((d) => d.severity == DiagnosticSeverity.error),
  );
  bool get isValid => structuralErrors.isEmpty;

  // An incomparable pair must never hit the overlap limit on its valid side.
  static final _resolved = Expando<List<ProjectFinding>>();
  List<ProjectFinding>? _items;
  List<ProjectFinding> get items {
    if (_items == null) {
      for (final _ in prepareItems()) {}
    }
    return _items!;
  }

  Iterable<void> prepareItems() sync* {
    if (_items != null) return;
    if (_selection == null && _resolved[diagnostics] != null) {
      _items = _resolved[diagnostics];
      _project = null;
      return;
    }
    final result = <ProjectFinding>[];
    if (isValid || structuralErrors.every((d) => d.code == 'missing_symbol')) {
      final keys = _Keys(_project!);
      final visible = isValid ? _selection ?? diagnostics : structuralErrors;
      for (final item in visible.expand(keys.resolve)) {
        if (item != null) result.add(item);
        if (item == null || result.length % 64 == 0) yield null;
      }
    }
    // Copying thousands of typed records can consume another frame after the last yield.
    _items ??= UnmodifiableListView(result);
    if (_selection == null) _resolved[diagnostics] = _items;
    _project = null;
  }

  /// Only structurally valid snapshots are comparable because validation may
  /// skip checks or encounter ambiguous object IDs in a damaged project.
  FindingDelta changesSince(ProjectFindings before) =>
      comparisonSteps(before).last!;

  Iterable<FindingDelta?> comparisonSteps(ProjectFindings before) sync* {
    final reason = switch ((before.isValid, isValid)) {
      (true, true) => null,
      (false, true) => FindingComparisonFailure.invalidBefore,
      (true, false) => FindingComparisonFailure.invalidAfter,
      (false, false) => FindingComparisonFailure.invalidBoth,
    };
    if (reason != null) {
      yield FindingDelta._(
        before,
        this,
        reason: reason,
        uncompared: [
          for (final d in before.diagnostics)
            (side: FindingSide.before, diagnostic: d),
          for (final d in diagnostics)
            if (d.severity != DiagnosticSeverity.error)
              (side: FindingSide.after, diagnostic: d),
        ],
      );
      return;
    }
    if (before.projectId != projectId) {
      throw ArgumentError.value(before.projectId, 'before.projectId');
    }

    // A terminal or connection may have several excess occurrences.
    final unmatched = <FindingKey, List<ProjectFinding>>{};
    for (final (i, item) in before.items.indexed) {
      (unmatched[item.key] ??= []).add(item);
      if (i % 128 == 127) yield null;
    }
    final introduced = <ProjectFinding>[];
    final persisting = <ProjectFinding>[];
    for (final (i, item) in items.indexed) {
      if (i % 128 == 127) yield null;
      final matches = unmatched[item.key];
      if (matches == null || matches.isEmpty) {
        introduced.add(item);
      } else {
        matches.removeLast();
        persisting.add(item);
      }
    }
    final resolved = <ProjectFinding>[];
    for (final (i, remaining) in unmatched.values.indexed) {
      if (i % 128 == 127) yield null;
      resolved.addAll(remaining);
    }
    yield FindingDelta._(
      before,
      this,
      introduced: introduced,
      resolved: resolved,
      persisting: persisting,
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

  Iterable<ProjectFinding?> resolve(Diagnostic d) sync* {
    if (d.code == 'mounting_overlap' && d.layoutId != null) {
      final layout = resolver.layouts[d.layoutId];
      if (layout != null) {
        final before = _pairCount;
        yield* _overlaps(d, layout);
        if (_pairCount > before) return;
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
    final duplicate = d.code == 'duplicate_connection';
    relatedId ??= d.sourceKey;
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
    if (wire != null) {
      final pair = wire.wire.orderedEnds;
      FindingEndpoint end(WireEndpoint ref) => (
        ref: ref,
        node: resolver.nodeFor(wire.sheet, ref),
      );
      ends = (end(pair.$1), end(pair.$2));
    }
    componentId ??= d.componentId ?? device?.componentId;
    final sheetId = d.sheetId ?? wire?.sheet.id;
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
        terminalId:
            terminal?.terminalId ??
            (d.code == 'shared_function_terminal'
                ? d.parameters['terminalId'] as String?
                : null),
        deviceId: deviceId,
        wireId: duplicate && ends != null ? null : d.wireId,
        ends: ends,
        markerId: d.markerId,
        linkId: d.markerId == null ? null : links[d.markerId],
        articleId: d.articleId,
        graphicId: d.graphicId,
        layoutId: d.layoutId,
        relatedId:
            relatedId ??
            d.mechanicalId ??
            d.railId ??
            d.functionId ??
            d.potential?.conflict?.markerId,
        sheetId:
            duplicate || d.sourceKey != null || !anchored || d.layoutId != null
                ? sheetId
                : null,
        position: anchored ? null : d.position,
      ),
      severity: d.severity,
      text: d.text,
      potential: d.potential,
      sheetId: sheetId,
      componentId: componentId,
      deviceId: d.deviceId,
      wireId: d.wireId,
      position: d.position ?? device?.position,
    );
  }

  Iterable<ProjectFinding?> _overlaps(
    Diagnostic d,
    MountingLayout layout,
  ) sync* {
    final boxes = <({String id, RectUnits box})>[];
    for (final (index, p) in layout.placements.indexed) {
      if (resolver.mountingBounds(p) case final box?) {
        boxes.add((id: p.componentId, box: box));
      }
      if (index % 256 == 255) yield null;
    }
    boxes.sort((a, b) => a.box.x.compareTo(b.box.x));
    // Bucket by the first ID so no single sort has to order all 100,000 pairs.
    final related = <String, List<String>>{};
    var comparisons = 0;
    for (final (i, a) in boxes.indexed) {
      for (var j = i + 1; j < boxes.length; j++) {
        if (++comparisons % 256 == 0) yield null;
        final b = boxes[j];
        if (b.box.x >= a.box.x + a.box.width - mountingTolerance) break;
        if (mountingOverlap(a.box, b.box)) {
          if (++_pairCount > ProjectFindings.maxOverlapPairs) {
            throw OverlapLimitExceeded(layout.id);
          }
          final (first, last) =
              a.id.compareTo(b.id) < 0 ? (a.id, b.id) : (b.id, a.id);
          (related[first] ??= []).add(last);
        }
      }
    }
    for (final first in related.keys.toList()..sort()) {
      for (final last in related[first]!..sort()) {
        yield _finding(d, componentId: first, relatedId: last);
      }
    }
  }
}
