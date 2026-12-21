// SPDX-License-Identifier: GPL-3.0-or-later
import 'bom.dart' show naturalCompare;
import 'model.dart';
import 'physical_connections.dart';
import 'sheet_routing.dart';

typedef FixedWireNumber = ({String wireId, String number});
typedef WireRunPart = ({Sheet sheet, PhysicalConnection path});

final class WireNumberTarget {
  WireNumberTarget._(
    this.sheet,
    this.path,
    this.position,
    this.address, [
    this._parts,
    String? anchorWireId,
  ]) : firstWireId = anchorWireId ?? path.steps.first.wire.id;

  final Sheet sheet;
  final PhysicalConnection path;
  final Vec2 position;
  final FrameAddress? address;
  final List<WireRunPart>? _parts;
  late final List<WireRunPart> parts =
      _parts ?? List.unmodifiable([(sheet: sheet, path: path)]);
  late final List<Sheet> sheets = List.unmodifiable({
    for (final part in parts) part.sheet,
  });
  final String firstWireId;
}

typedef WireNumberAssignment =
    ({WireNumberTarget target, String number, bool fixed});

final class WireNumberPlan {
  WireNumberPlan._(this._project, List<WireNumberAssignment> rows)
    : _rows = List.unmodifiable(rows);

  final EcadProject _project;
  final List<WireNumberAssignment> _rows;

  List<WireNumberAssignment> rowsFor(EcadProject current) {
    // Cutting a route can leave its ID on a different pair of ends.
    if (!identical(_project, current)) {
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    }
    return _rows;
  }
}

final class WireNumbering {
  WireNumbering(this.project);

  static const maxInputs = 1000;
  static const maxDigits = 12;
  static const maxPrefix = 32;
  static const maxNumber = 64;
  static final forbidden = RegExp(r'[,\s\x00-\x1f\x7f-\x9f]');
  final EcadProject project;
  List<WireNumberTarget>? _targets;
  Map<String, WireNumberTarget>? _byWire;

  List<WireNumberTarget> get targets {
    if (_targets == null) {
      for (final _ in prepare()) {}
    }
    return _targets!;
  }

  WireNumberTarget? targetFor(String wireId) {
    if (_targets == null) {
      for (final _ in prepare()) {}
    }
    return _byWire![wireId];
  }

  Iterable<void> prepare() sync* {
    if (_targets != null) return;
    final targets = <WireNumberTarget>[];
    final byWire = <String, WireNumberTarget>{};
    final paired = {
      for (final link in project.continuationLinks)
        if (link.mode == ContinuationMode.pairs) link.id,
    };
    final groups = <(String, String), List<ContinuationRef>>{};
    final endpoints = <ContinuationRef, WireNumberTarget?>{};
    final sheets =
        project.pages.toList()..sort((a, b) {
          final label = naturalCompare(
            fullPageDesignation(a),
            fullPageDesignation(b),
          );
          return label != 0 ? label : a.id.compareTo(b.id);
        });
    for (final sheet in sheets) {
      if (!project.analyses(sheet)) continue;
      for (final m in sheet.continuations) {
        if (m.pairGroup == null || !paired.contains(m.linkId)) continue;
        (groups[(m.linkId, m.pairGroup!)] ??= []).add(
          ContinuationRef(markerId: m.id),
        );
      }
      final rows = <WireNumberTarget>[];
      final ports = SheetRouting(sheet).ports;
      yield null;
      yield* PhysicalConnections.prepare(sheet);
      for (final path in PhysicalConnections(sheet).connections) {
        final ends =
            path.closed
                ? path.steps.expand((step) => [step.from, step.to])
                : [path.from!, path.to!];
        WireNumberTarget? first;
        var work = 0;
        for (final end in ends) {
          if (++work % 128 == 0) yield null;
          final point = ports[end]?.point;
          if (point == null) {
            throw EcadException(
              Msg.missingId(end.ownerId),
              code: 'missing_endpoint',
            );
          }
          final row = WireNumberTarget._(
            sheet,
            path,
            point,
            frameAddress(project, sheet, point, clamp: false),
          );
          if (first == null || _compare(row, first) < 0) first = row;
        }
        rows.add(first!);
        for (final end in [path.from, path.to]) {
          if (end is ContinuationRef) {
            // A second lead on either marker makes it a branch.
            endpoints[end] = endpoints.containsKey(end) ? null : first;
          }
        }
        for (final step in path.steps) {
          if (++work % 128 == 0) yield null;
          byWire[step.wire.id] = first;
        }
        yield null;
      }
      targets.addAll(rows..sort(_compare));
      yield null;
    }
    final links = <WireEndpoint, ContinuationRef>{};
    for (final group in groups.values) {
      if (group case [final a, final b]) {
        final left = endpoints[a], right = endpoints[b];
        if (left == null || right == null || left.sheet == right.sheet)
          continue;
        links[a] = b;
        links[b] = a;
      }
    }
    final joined = <WireNumberTarget>[];
    final used = <WireNumberTarget>{};
    if (links.isNotEmpty) {
      for (final anchor in targets) {
        if (!used.add(anchor)) continue;
        if (!links.containsKey(anchor.path.from) &&
            !links.containsKey(anchor.path.to)) {
          joined.add(anchor);
          continue;
        }
        final left = <WireRunPart>[], right = <WireRunPart>[];
        var closed = false;
        for (final side in WireSide.values) {
          final before = side == WireSide.from;
          var end = before ? anchor.path.from : anchor.path.to;
          while (true) {
            final next = links[end];
            if (next == null) break;
            final part = endpoints[next]!;
            if (!used.add(part)) {
              closed = true;
              break;
            }
            final path =
                (part.path.to == next) == before
                    ? part.path
                    : part.path.reversed;
            (before ? left : right).add((sheet: part.sheet, path: path));
            end = before ? path.from : path.to;
            yield null;
          }
          if (closed) break;
        }
        final parts = List<WireRunPart>.unmodifiable([
          ...left.reversed,
          ...anchor.parts,
          ...right,
        ]);
        final path = joinPhysicalPaths(
          parts.map((p) => p.path),
          closed: closed,
        );
        final row = WireNumberTarget._(
          anchor.sheet,
          path,
          anchor.position,
          anchor.address,
          parts,
          anchor.firstWireId,
        );
        for (final step in path.steps) {
          byWire[step.wire.id] = row;
        }
        joined.add(row);
        yield null;
      }
    }
    if (_targets != null) return;
    _targets = List.unmodifiable(links.isEmpty ? targets : joined);
    _byWire = byWire;
  }

  static int _compare(WireNumberTarget a, WireNumberTarget b) {
    final column = (a.address?.column ?? 0).compareTo(b.address?.column ?? 0);
    if (column != 0) return column;
    final y = a.position.y.compareTo(b.position.y);
    if (y != 0) return y;
    final x = a.position.x.compareTo(b.position.x);
    return x != 0 ? x : a.firstWireId.compareTo(b.firstWireId);
  }

  WireNumberPlan preview({
    int start = 1,
    int step = 1,
    String prefix = '',
    int digits = 1,
    List<FixedWireNumber> fixed = const [],
    List<String> reserved = const [],
  }) =>
      previewSteps(
        start: start,
        step: step,
        prefix: prefix,
        digits: digits,
        fixed: fixed,
        reserved: reserved,
      ).last!;

  Iterable<WireNumberPlan?> previewSteps({
    int start = 1,
    int step = 1,
    String prefix = '',
    int digits = 1,
    List<FixedWireNumber> fixed = const [],
    List<String> reserved = const [],
  }) sync* {
    if (start < 1 || start > 1000000 || step < 1 || step > 1000000) {
      throw const EcadException(
        Msg.invalidNumberingStep,
        code: 'invalid_numbering',
      );
    }
    if (digits < 1 ||
        digits > maxDigits ||
        prefix.runes.length > maxPrefix ||
        forbidden.hasMatch(prefix)) {
      throw const EcadException(
        Msg.invalidWireSeries,
        code: 'invalid_numbering',
      );
    }
    if (fixed.length > maxInputs || reserved.length > maxInputs) {
      throw const EcadException(Msg.wireNumberLimit, code: 'limit_exceeded');
    }
    final used = <String>{};
    void reserve(String number) {
      if (number.isEmpty ||
          number.runes.length > maxNumber ||
          forbidden.hasMatch(number)) {
        throw const EcadException(
          Msg.invalidWireNumber,
          code: 'invalid_wire_number',
        );
      }
      if (!used.add(number)) {
        throw EcadException(
          Msg.wireNumberInUse(number),
          code: 'wire_number_in_use',
        );
      }
    }

    for (final number in reserved) {
      reserve(number);
    }
    for (final _ in prepare()) {
      yield null;
    }
    final pinned = <WireNumberTarget, String>{};
    for (final entry in fixed) {
      final target = _byWire![entry.wireId];
      if (target == null) {
        throw EcadException(Msg.missingId(entry.wireId), code: 'missing_wire');
      }
      if (pinned.containsKey(target)) {
        throw const EcadException(
          Msg.duplicateWireNumberTarget,
          code: 'duplicate_wire_target',
        );
      }
      reserve(entry.number);
      pinned[target] = entry.number;
    }
    var next = start;
    final rows = <WireNumberAssignment>[];
    for (final target in targets) {
      final manual = pinned[target];
      var number = manual;
      if (number == null) {
        do {
          number = prefix + next.toString().padLeft(digits, '0');
          next += step;
        } while (used.contains(number));
      }
      rows.add((target: target, number: number, fixed: manual != null));
      yield null;
    }
    yield WireNumberPlan._(project, rows);
  }
}
