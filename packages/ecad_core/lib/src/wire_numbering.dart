// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'commands.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'printed_text.dart';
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
  late final _lockedSheet = sheets.where((s) => s.locked).firstOrNull;
  bool get locked => _lockedSheet != null;

  WireNumberTarget withPath(PhysicalConnection changed) =>
      WireNumberTarget._(sheet, changed, position, address);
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

String _localAnchor(WireRunPart part) {
  final id = part.path.steps.first.wire.id;
  return PhysicalConnections(part.sheet).ofWire(id)!.steps.first.wire.id;
}

typedef _LabelEntry =
    ({
      int slot,
      String sheetId,
      String primarySheetId,
      String anchor,
      String key,
    });

final class WireNumberHit {
  const WireNumberHit._(this.sheet, this.path, this.binding, this.series);
  final Sheet sheet;
  final PhysicalConnection path;
  final WireNumberBinding binding;
  final String series;
  String get wireId => path.steps.first.wire.id;

  Map<String, Object> toJson() => {
    'sheetId': sheet.id,
    'wireId': wireId,
    'wireIds': [for (final step in path.steps) step.wire.id],
    'conductorId': binding.id,
    'storedNumber': binding.number,
    'storedFixed': binding.fixed,
    'series': series,
  };
}

final class _DrawingNumbers {
  final byKey = <String, List<_LabelEntry>>{};
  final wires = <String, _LabelEntry>{};
  final sheets = <String, List<_LabelEntry>>{};
  final sharedNodes = <ElectricalNode>{};
  final pendingWires = <String>{};
  final held = <String>{};

  bool occupied(String key) => byKey.containsKey(key) || held.contains(key);

  bool touchesShared(WireNumbering index, Sheet sheet) {
    if (sharedNodes.isEmpty) return false;
    final resolver = ProjectResolver(index.project);
    for (final t in index.targets) {
      for (final step in t.path.steps) {
        if (sharedNodes.contains(resolver.nodeFor(sheet, step.from)) ||
            sharedNodes.contains(resolver.nodeFor(sheet, step.to)))
          return true;
      }
    }
    return false;
  }

  String add(WireNumberTarget target, int slot, WireNumberBinding binding) {
    final key = wireNumberKey(binding.number);
    for (final part in target.parts) {
      final item = (
        slot: slot,
        sheetId: part.sheet.id,
        primarySheetId: target.sheet.id,
        anchor: _localAnchor(part),
        key: key,
      );
      (sheets[item.sheetId] ??= []).add(item);
      (byKey[key] ??= []).add(item);
      for (final step in part.path.steps) {
        wires[step.wire.id] = item;
      }
    }
    return key;
  }
}

bool _validOffset(Vec2 p) =>
    p.x.isFinite &&
    p.y.isFinite &&
    p.x.abs() <= ProjectLimits.maxCoordinate &&
    p.y.abs() <= ProjectLimits.maxCoordinate;

final class WireNumbering {
  factory WireNumbering(EcadProject project) =>
      _cache[project] ??= WireNumbering._(project);
  WireNumbering._(
    this.project, {
    bool includeDrafts = false,
    Iterable<WireNumberBinding>? bindings,
  }) : _includeDrafts = includeDrafts,
       _bindings = bindings ?? project.wireNumbers?.bindings ?? const [];
  final Iterable<WireNumberBinding> _bindings;
  final bool _includeDrafts;
  // Reports filter drafts. An issued number still belongs to the physical path.
  late final WireNumbering _ledger =
      !_includeDrafts &&
              project.pages.any(
                (s) => s.type.electrical && !project.analyses(s),
              )
          ? WireNumbering._(project, includeDrafts: true)
          : this;
  final _prepared = Expando<EcadProject>();
  static final _cache = Expando<WireNumbering>();
  static final _local =
      Expando<((FrameTemplate?, int?), List<WireNumberTarget>)>();

  static const maxInputs = 1000;
  static const maxDigits = 12;
  static const maxPrefix = 32;
  static const maxNumber = 64;
  static final forbidden = RegExp(
    r'[,\t-\r]|' + invisibleCharacters.pattern,
    unicode: true,
  );
  final EcadProject project;
  List<WireNumberTarget>? _targets;
  Map<String, WireNumberTarget>? _byWire;

  String _group(WireNumberScope scope, Sheet sheet, WireEndpoint source) {
    switch (scope) {
      case WireNumberScope.project:
        return project.id;
      case WireNumberScope.sheet:
        return sheet.id;
      case WireNumberScope.structure:
        return sheet.structure.isEmpty
            ? 'S0'
            : printedIdentifier(sheet.structure.prefix);
      case WireNumberScope.potentialKind:
        final p = _potentials.at(source);
        if (p == null) return 'U';
        if (p.conflict != null) return 'X';
        return p.source.protective ? 'PE' : 'P';
    }
  }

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

  Iterable<void> prepare() => _prepare(project.pages);

  Iterable<void> _prepare(Iterable<Sheet> pages) sync* {
    if (_targets != null) return;
    final targets = <WireNumberTarget>[];
    final byWire = <String, WireNumberTarget>{};
    final paired = {
      for (final link in project.continuationLinks)
        if (link.mode == ContinuationMode.pairs) link.id,
    };
    final groups = <(String, String), List<ContinuationRef>>{};
    final endpoints = <ContinuationRef, WireNumberTarget?>{};
    final sheets = pages.toList()..sort(comparePrintedSheets);
    for (final sheet in sheets) {
      if (!(_includeDrafts ? sheet.type.electrical : project.analyses(sheet)))
        continue;
      for (final m in sheet.continuations) {
        if (m.pairGroup == null || !paired.contains(m.linkId)) continue;
        (groups[(m.linkId, m.pairGroup!)] ??= []).add(
          ContinuationRef(markerId: m.id),
        );
      }
      final frame = resolveSheetFrame(project, sheet);
      final key =
          frame?.zones == true
              ? (frame!.template, frame.columnOffset)
              : (null, null);
      final cached = _local[sheet];
      final List<WireNumberTarget> rows;
      if (cached != null && cached.$1 == key) {
        rows = cached.$2;
      } else {
        rows = [];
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
          yield null;
        }
        rows.sort(_compare);
        _local[sheet] = (key, rows);
      }
      for (final first in rows) {
        final path = first.path;
        var work = 0;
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
      targets.addAll(rows);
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

  Sheet? get _lockedAssignment {
    for (final target in _assigned.keys) {
      if (target._lockedSheet case final page?) return page;
    }
    return null;
  }

  late final _assigned = {
    for (final record in _bindings)
      if (targetFor(record.wireId) case final target?) target: record,
  };
  _DrawingNumbers? _drawing;

  void reuseWireProperties(EcadProject before) {
    if (project.wireNumbers != null &&
        identical(project.wireNumbers, before.wireNumbers)) {
      final previous = WireNumbering(before)._ledger;
      _ledger._drawing = previous._drawing;
      _ledger._validated = previous._validated;
    }
  }

  _DrawingNumbers get _drawingNumbers {
    if (_drawing == null) {
      final index = _DrawingNumbers();
      for (final (slot, binding) in project.wireNumbers!.bindings.indexed) {
        if (targetFor(binding.wireId) case final target?)
          index.add(target, slot, binding);
      }
      _drawing = index;
    }
    return _drawing!;
  }

  WireNumberBinding? bindingFor(String wireId) {
    final book = project.wireNumbers;
    if (book == null) return null;
    final entry = _ledger._drawingNumbers.wires[wireId];
    return entry == null ? null : book.bindings[entry.slot];
  }

  Iterable<WireNumberHit> occurrences(
    String text, {
    String? sheetId,
    String? series,
  }) sync* {
    final book = project.wireNumbers;
    if (book == null) return;
    var number = printedIdentifier(text);
    if (number.startsWith("'") && csvCellText(number.substring(1)) == number) {
      number = number.substring(1);
    }
    if (number.isEmpty || !isPrintedIdentifier(number)) return;
    final entries = _ledger._drawingNumbers.byKey[wireNumberKey(number)];
    if (entries == null) return;
    for (final item in entries) {
      if (sheetId != null && item.sheetId != sheetId) continue;
      final sheet = project.sheetById(item.sheetId)!;
      final path = PhysicalConnections(sheet).ofWire(item.anchor)!;
      final binding = book.bindings[item.slot];
      final group = _ledger._group(
        book.series.scope,
        project.sheetById(item.primarySheetId)!,
        path.steps.first.from,
      );
      if (series != null && series != group) continue;
      yield WireNumberHit._(sheet, path, binding, group);
    }
  }

  bool hasNumbersOnSheet(String sheetId) =>
      project.wireNumbers != null &&
      _ledger._drawingNumbers.sheets.containsKey(sheetId);

  bool get visibilityLocked => visibilityLockedBy != null;

  Sheet? get visibilityLockedBy =>
      project.pages
          .where(
            (sheet) =>
                sheet.locked &&
                sheet.type.electrical &&
                hasNumbersOnSheet(sheet.id),
          )
          .firstOrNull;

  Iterable<({WireRunPart part, WireNumberBinding binding})> labelsForSheet(
    String sheetId,
  ) sync* {
    if (project.wireNumbers?.visible != true) return;
    final drawing = _ledger._drawingNumbers;
    final entries = drawing.sheets[sheetId];
    if (entries == null) return;
    final sheet = project.sheetById(sheetId)!;
    final paths = PhysicalConnections(sheet);
    final bindings = project.wireNumbers!.bindings;
    for (final item in entries) {
      final path = paths.ofWire(item.anchor)!;
      yield (part: (sheet: sheet, path: path), binding: bindings[item.slot]);
    }
  }

  late final _graph =
      _includeDrafts
          ? ConnectivityIndex.forEditing(project)
          : ConnectivityIndex.build(project);
  String _net(WireNumberTarget t) =>
      _graph.netId(_graph.portNodes[t.path.steps.first.from])!;
  late final _potentials =
      _includeDrafts
          ? PotentialIndex.forEditing(project)
          : PotentialIndex(project);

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
        fields:
            fields ??
            (scope == null || scope == current.scope ? current.fields : null),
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
    final book = project.wireNumbers;
    final physical = _ledger;
    final pool = _NumberPool(
      physical,
      command.series,
      moves: book?.pendingMoves ?? const [],
      pending: book?.pendingReservations ?? const [],
    );
    if (command.fixed.length > maxInputs)
      throw const EcadException(Msg.wireNumberLimit, code: 'limit_exceeded');
    for (final _ in physical.prepare()) {
      yield null;
    }
    final locked = book == null ? null : physical._lockedAssignment;
    if (book != null && locked != null) {
      for (final number in book.series.reserved) {
        if (!pool.reserved.contains(wireNumberKey(number)))
          throw lockedSheetError(locked);
      }
      for (final range in book.series.ranges) {
        final i = pool._rangeIndex(range.first);
        if (i == command.series.ranges.length ||
            command.series.ranges[i].first > range.first ||
            command.series.ranges[i].last < range.last)
          throw lockedSheetError(locked);
      }
    }
    final pinned = <WireNumberTarget, FixedWireNumber>{};
    bool excluded(WireNumberTarget t) =>
        physical._includeDrafts && t.sheets.any((s) => !project.analyses(s));
    for (final pin in command.fixed) {
      final target = physical.targetFor(pin.wireId);
      if (target == null ||
          excluded(target) && physical._assigned[target]?.fixed != true)
        throw EcadException(Msg.missingId(pin.wireId), code: 'missing_wire');
      if (pinned.containsKey(target))
        throw const EcadException(
          Msg.duplicateWireNumberTarget,
          code: 'duplicate_wire_target',
        );
      pinned[target] = pin;
    }
    for (final t in physical.targets) {
      final existing = physical._assigned[t];
      final label = pinned[t]?.number;
      if (t.locked || excluded(t)) {
        if ((!excluded(t) || label != null) &&
            label != (existing?.fixed == true ? existing!.number : null)) {
          if (t._lockedSheet case final page?) throw lockedSheetError(page);
          throw invalidWireBinding;
        }
        if (existing != null)
          pool.claim(t, existing.number, existing.fixed, retained: true);
      } else if (label != null) {
        pool.claim(t, label, true, retained: existing?.number == label);
      }
      yield null;
    }
    var next = book?.nextId ?? 1;
    final rows = <WireNumberAssignment>[];
    final bindings = <WireNumberBinding>[];
    for (final target in physical.targets) {
      final old = physical._assigned[target];
      final manual = pinned[target];
      final frozen = target.locked || excluded(target);
      final number =
          frozen ? old?.number ?? '' : manual?.number ?? pool.allocate(target);
      final fixed = frozen ? old?.fixed ?? false : manual != null;
      if (!excluded(target))
        rows.add((target: target, number: number, fixed: fixed));
      if (number.isNotEmpty) {
        final anchor =
            frozen
                ? old!.wireId
                : manual?.wireId ?? old?.wireId ?? target.firstWireId;
        bindings.add(
          old != null &&
                  old.wireId == anchor &&
                  old.number == number &&
                  old.fixed == fixed
              ? old
              : WireNumberBinding(
                id: old?.id ?? next++,
                wireId: anchor,
                number: number,
                fixed: fixed,
                from: target.path.from,
                to: target.path.to,
                offsets: old?.offsets ?? const {},
              ),
        );
      }
      yield null;
    }
    final updated = _issueBook(
      command.series,
      bindings,
      next,
      book?.visible ?? true,
      book?.pendingMoves ?? const [],
      book?.pendingReservations ?? const [],
    );
    final candidate = EcadProject.sheetRevision(
      project,
      project.revision + 1,
      wireNumbers: updated,
    );
    final index = WireNumbering(candidate)._ledger;
    index._targets = physical._targets;
    index._byWire = physical._byWire;
    for (final _ in index.validateSteps()) {
      yield null;
    }
    for (final _ in prepareProjectFileSize(candidate)) {
      yield null;
    }
    // Keep the first redraw out of the synchronous confirmation.
    for (final _ in ProjectResolver(project).prepareDrawing()) {
      yield null;
    }
    _prepared[command] = candidate;
    yield WireNumberPlan._(project, command, rows);
  }

  Iterable<void> prepareIssuance() => _ledger.prepare();
  Iterable<WireNumberTarget> get issueTargets =>
      _ledger.targets.where((t) => t.sheets.every(project.analyses));

  bool _validated = false;
  void validate() {
    for (final _ in validateSteps()) {}
  }

  Iterable<void> validateSteps() sync* {
    if (_ledger != this) {
      yield* _ledger.validateSteps();
      return;
    }
    final book = project.wireNumbers;
    if (book == null || _validated) return;
    yield* prepare();
    final pool = _NumberPool(
      this,
      book.series,
      moves: book.pendingMoves,
      pending: book.pendingReservations,
    );
    final ids = <int>{};
    final drawing = _DrawingNumbers();
    if (book.nextId < 1 ||
        book.nextId > ProjectLimits.maxRevision ||
        book.bindings.length != _assigned.length)
      throw invalidWireBinding;
    final used = <String>{};
    final fragments = <String>{};
    final steps = <String>{};
    for (final move in book.pendingMoves) {
      if (move.projectId != project.id ||
          move.fragmentId.isEmpty ||
          !fragments.add(move.fragmentId) ||
          move.bindings.isEmpty)
        throw invalidWireBinding;
      for (final b in move.bindings) {
        if (b.id <= 0 ||
            b.id >= book.nextId ||
            !ids.add(b.id) ||
            b.wireId.isEmpty ||
            !steps.add(b.wireId) ||
            (b.from == null) != (b.to == null) ||
            targetFor(b.wireId) != null)
          throw invalidWireBinding;
        used.add(wireNumberKey(b.number));
        yield null;
      }
    }
    for (final (slot, entry) in _assigned.entries.indexed) {
      final t = entry.key, b = entry.value;
      if (b.id <= 0 ||
          b.id >= book.nextId ||
          !ids.add(b.id) ||
          b.from != t.path.from ||
          b.to != t.path.to)
        throw invalidWireBinding;
      if (b.offsets.isNotEmpty) {
        final parts = {for (final p in t.parts) _localAnchor(p)};
        for (final e in b.offsets.entries) {
          if (!parts.contains(e.key) || !_validOffset(e.value))
            throw invalidWireBinding;
        }
      }
      pool.claim(t, b.number, b.fixed, retained: true);
      used.add(drawing.add(t, slot, b));
      yield null;
    }
    if (book.pendingReservations.any((n) => !used.contains(wireNumberKey(n))))
      throw invalidWireBinding;
    if (book.bindings.where((b) => b.fixed).length +
            book.pendingBindings.where((b) => b.fixed).length >
        maxInputs)
      throw invalidWireBinding;
    drawing.pendingWires.addAll(steps);
    drawing.held.addAll(pool.held);
    if (pool.sharedNets.isNotEmpty) {
      for (final node in _graph.wiredNodes) {
        if (pool.sharedNets.contains(_graph.netId(node))) {
          drawing.sharedNodes.add(node);
        }
        yield null;
      }
    }
    _drawing = drawing;
    _validated = true;
  }

  WireNumbering _withBook(WireNumberBook book) {
    final result = EcadProject.sheetRevision(
      project,
      project.revision,
      wireNumbers: book,
    );
    final next = WireNumbering(result)._ledger;
    next._targets = _ledger._targets;
    next._byWire = _ledger._byWire;
    next.validate();
    return next;
  }

  EcadProject apply(EcadCommand command) {
    if (command is RenumberWires) {
      if (command.projectId != project.id ||
          command.baseRevision != project.revision) {
        throw const EcadException(
          Msg.schematicPreviewChanged,
          code: 'stale_preview',
        );
      }
      if (_prepared[command] == null) _proposal(command).last;
      return _prepared[command]!;
    }
    final next = EcadProject.sheetRevision(
      project,
      project.revision + 1,
      wireNumbers: _ledger._edit(command),
    );
    final index = WireNumbering(next)._ledger;
    index._targets = _ledger._targets;
    index._byWire = _ledger._byWire;
    if (command is MoveWireNumber || command is SetWireNumberVisibility) {
      index._drawing = _ledger._drawing;
      index._validated = _ledger._validated;
    } else {
      index.validate();
    }
    return next;
  }

  WireNumberBook? _edit(EcadCommand command) {
    final book = project.wireNumbers;
    switch (command) {
      case EndWireMove():
        if (book == null || book.pendingMoves.isEmpty) throw invalidWireBinding;
        return _issueBook(
          book.series,
          book.bindings,
          book.nextId,
          book.visible,
          const [],
          book.pendingReservations,
        );
      case ClearWireNumbers():
        if (_lockedAssignment case final page?) throw lockedSheetError(page);
        return null;
      case SetWireNumberVisibility():
        if (book == null) throw invalidWireBinding;
        return book.copyWith(visible: command.visible);
      case MoveWireNumber():
        final offset = command.offset;
        if (book == null || offset != null && !_validOffset(offset))
          throw invalidWireBinding;
        final entry = _drawingNumbers.wires[command.wireId];
        if (entry == null) throw invalidWireBinding;
        final page = project.sheetById(entry.sheetId)!;
        if (page.locked) throw lockedSheetError(page);
        final b = book.bindings[entry.slot];
        final key = entry.anchor;
        final offsets = {...b.offsets};
        if (offset == null) {
          offsets.remove(key);
        } else {
          offsets[key] = offset;
        }
        final bindings = book.bindings.toList();
        bindings[entry.slot] = b.withOffsets(offsets);
        return book.copyWith(bindings: bindings);
      default:
        throw invalidWireBinding;
    }
  }
}
