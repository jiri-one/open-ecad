// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'commands.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'resolver.dart';
import 'routing.dart';
import 'sheet_routing.dart';

part 'wire_number_series.dart';
part 'wire_number_changes.dart';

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
  bool get locked => sheets.any((s) => s.locked);
}

typedef WireNumberAssignment =
    ({WireNumberTarget target, String number, bool fixed});

final class WireNumberPlan {
  WireNumberPlan._(this._project, this.command, List<WireNumberAssignment> rows)
    : _rows = List.unmodifiable(rows);

  final EcadProject _project;
  final RenumberWires command;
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
  factory WireNumbering(EcadProject project) =>
      _cache[project] ??= WireNumbering._(project);
  WireNumbering._(this.project);
  static final _cache = Expando<WireNumbering>();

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
    final sheets = project.pages.toList()..sort(comparePrintedSheets);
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

  late final _assigned = {
    for (final record
        in project.wireNumbers?.bindings ?? const <WireNumberBinding>[])
      if (targetFor(record.wireId) case final target?) target: record,
  };
  WireNumberBinding? bindingFor(String wireId) => _assigned[targetFor(wireId)];
  late final _labels = () {
    final bySheet =
        <String, List<({WireRunPart part, WireNumberBinding binding})>>{};
    for (final entry in _assigned.entries) {
      for (final part in entry.key.parts) {
        (bySheet[part.sheet.id] ??= []).add((part: part, binding: entry.value));
      }
    }
    return bySheet;
  }();

  bool hasNumbersOnSheet(String sheetId) => _labels.containsKey(sheetId);

  Iterable<({WireRunPart part, WireNumberBinding binding})> labelsForSheet(
    String sheetId,
  ) sync* {
    if (project.wireNumbers?.visible != true) return;
    yield* _labels[sheetId] ?? const [];
  }

  late final _graph = ConnectivityIndex.build(project);
  String _net(WireNumberTarget t) =>
      _graph.netId(_graph.portNodes[t.path.steps.first.from])!;
  late final _potentials = PotentialIndex(project);

  WireNumberPlan preview({
    int? start,
    int? step,
    String? prefix,
    int? digits,
    List<FixedWireNumber>? fixed,
    List<String>? reserved,
    List<WireNumberRange>? ranges,
    WireNumberScope? scope,
    List<WireNumberField>? fields,
    String? separator,
  }) =>
      previewSteps(
        start: start,
        step: step,
        prefix: prefix,
        digits: digits,
        fixed: fixed,
        reserved: reserved,
        ranges: ranges,
        scope: scope,
        fields: fields,
        separator: separator,
      ).last!;

  Iterable<WireNumberPlan?> previewSteps({
    int? start,
    int? step,
    String? prefix,
    int? digits,
    List<FixedWireNumber>? fixed,
    List<String>? reserved,
    List<WireNumberRange>? ranges,
    WireNumberScope? scope,
    List<WireNumberField>? fields,
    String? separator,
  }) sync* {
    final current = project.wireNumbers?.series ?? WireNumberSeries();
    final command = RenumberWires(
      projectId: project.id,
      baseRevision: project.revision,
      series: WireNumberSeries(
        start: start ?? current.start,
        step: step ?? current.step,
        prefix: prefix ?? current.prefix,
        digits: digits ?? current.digits,
        reserved: reserved ?? current.reserved,
        ranges: ranges ?? current.ranges,
        scope: scope ?? current.scope,
        fields: fields ?? current.fields,
        separator: separator ?? current.separator,
      ),
      fixed:
          fixed ??
          [
            for (final row
                in project.wireNumbers?.bindings ?? const <WireNumberBinding>[])
              if (row.fixed) (wireId: row.wireId, number: row.number),
          ],
    );
    yield* _proposal(command);
  }

  Iterable<WireNumberPlan?> _proposal(RenumberWires command) sync* {
    final pool = _NumberPool(this, command.series);
    if (command.fixed.length > maxInputs)
      throw const EcadException(Msg.wireNumberLimit, code: 'limit_exceeded');
    for (final _ in prepare()) {
      yield null;
    }
    final pinned = <WireNumberTarget, String>{};
    for (final pin in command.fixed) {
      final target = _byWire![pin.wireId];
      if (target == null)
        throw EcadException(Msg.missingId(pin.wireId), code: 'missing_wire');
      if (pinned.containsKey(target))
        throw const EcadException(
          Msg.duplicateWireNumberTarget,
          code: 'duplicate_wire_target',
        );
      pinned[target] = pin.number;
    }
    for (final t in targets) {
      if (t.locked) {
        final existing = _assigned[t];
        if (pinned[t] != (existing?.fixed == true ? existing!.number : null))
          throw _numberLocked;
        if (existing != null) pool.claim(t, existing.number, existing.fixed);
      } else if (pinned[t] case final label?) {
        pool.claim(t, label, true);
      }
      yield null;
    }
    final rows = <WireNumberAssignment>[];
    for (final target in targets) {
      final old = _assigned[target];
      final manual = pinned[target];
      final number =
          target.locked ? old?.number ?? '' : manual ?? pool.allocate(target);
      rows.add((target: target, number: number, fixed: manual != null));
      yield null;
    }
    yield WireNumberPlan._(project, command, rows);
  }

  void validate() {
    final book = project.wireNumbers;
    if (book == null) return;
    final pool = _NumberPool(this, book.series);
    final ids = <int>{};
    if (book.nextId < 1 ||
        book.nextId > ProjectLimits.maxRevision ||
        book.bindings.length != _assigned.length)
      throw invalidWireBinding;
    for (final entry in _assigned.entries) {
      final t = entry.key, b = entry.value;
      if (b.id <= 0 ||
          b.id >= book.nextId ||
          !ids.add(b.id) ||
          b.from != t.path.from ||
          b.to != t.path.to)
        throw invalidWireBinding;
      if (b.offsets.isNotEmpty) {
        final parts = {for (final p in t.parts) p.path.steps.first.wire.id};
        for (final e in b.offsets.entries) {
          final p = e.value;
          if (!parts.contains(e.key) ||
              !p.x.isFinite ||
              !p.y.isFinite ||
              p.x.abs() > ProjectLimits.maxCoordinate ||
              p.y.abs() > ProjectLimits.maxCoordinate)
            throw invalidWireBinding;
        }
      }
      pool.claim(t, b.number, b.fixed);
    }
    if (book.bindings.where((b) => b.fixed).length > maxInputs)
      throw invalidWireBinding;
  }

  WireNumberBook? apply(EcadCommand command) {
    final book = project.wireNumbers;
    switch (command) {
      case RenumberWires():
        if (command.projectId != project.id ||
            command.baseRevision != project.revision) {
          throw const EcadException(
            Msg.schematicPreviewChanged,
            code: 'stale_preview',
          );
        }
        final rows = _proposal(command).last!.rowsFor(project);
        final anchors = {
          for (final pin in command.fixed) targetFor(pin.wireId)!: pin.wireId,
        };
        var next = book?.nextId ?? 1;
        final bindings = <WireNumberBinding>[];
        for (final row in rows) {
          final t = row.target;
          final old = _assigned[t];
          if (t.locked) {
            if (old != null) bindings.add(old);
            continue;
          }
          bindings.add(
            WireNumberBinding(
              id: old?.id ?? next++,
              wireId: anchors[t] ?? old?.wireId ?? t.firstWireId,
              number: row.number,
              fixed: row.fixed,
              from: t.path.from,
              to: t.path.to,
              offsets: old?.offsets ?? const {},
            ),
          );
        }
        return WireNumberBook(
          series: command.series,
          nextId: next,
          bindings: bindings,
          visible: book?.visible ?? true,
        );
      case ClearWireNumbers():
        if (_assigned.keys.any((t) => t.locked)) throw _numberLocked;
        return null;
      case SetWireNumberVisibility():
        if (book == null) throw invalidWireBinding;
        if (book.visible != command.visible &&
            _assigned.keys.any((t) => t.locked))
          throw _numberLocked;
        return book.copyWith(visible: command.visible);
      case MoveWireNumber():
        final target = targetFor(command.wireId);
        final b = _assigned[target];
        if (target == null || book == null || b == null)
          throw invalidWireBinding;
        final part = target.parts.firstWhere(
          (p) => p.path.steps.any((s) => s.wire.id == command.wireId),
        );
        if (part.sheet.locked) throw _numberLocked;
        final key = part.path.steps.first.wire.id;
        final offsets = {...b.offsets};
        if (command.offset == Vec2.zero) {
          offsets.remove(key);
        } else {
          offsets[key] = command.offset;
        }
        return book.copyWith(
          bindings: [
            for (final v in book.bindings)
              if (v == b) v.withOffsets(offsets) else v,
          ],
        );
      default:
        throw invalidWireBinding;
    }
  }
}

const _numberLocked = EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
