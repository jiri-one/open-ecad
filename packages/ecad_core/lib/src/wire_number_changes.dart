// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'wire_numbering.dart';

typedef WireLabelAnchor =
    ({String wireId, Vec2 point, bool horizontal, double length});

WireLabelAnchor wireLabelAnchor(WireRunPart part, {String? wireId}) {
  final routing = SheetRouting(part.sheet);
  WireLabelAnchor? best;
  for (final step in part.path.steps) {
    if (wireId != null && step.wire.id != wireId) continue;
    final path = routing.route(step.wire).points;
    if (path.length < 2) {
      // An unverified route can have no polyline.
      best ??= (
        wireId: step.wire.id,
        point: routing.ports[step.from]!.point,
        horizontal: true,
        length: 0.0,
      );
    }
    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      final length = a.distanceTo(b);
      if (best == null ||
          length > best.length ||
          length == best.length && step.wire.id.compareTo(best.wireId) < 0) {
        best = (
          wireId: step.wire.id,
          point: (a + b) / 2,
          horizontal: a.y == b.y,
          length: length,
        );
      }
    }
  }
  if (best == null) throw invalidWireBinding;
  return best;
}

enum WireNumberChangeKind { removed, reconnected, split, merged }

final class WireNumberChange {
  WireNumberChange._(
    this.kind,
    Iterable<WireNumberBinding> old,
    Iterable<WireNumberTarget> targets, {
    this.stillUsed = false,
    Iterable<WireNumberBinding> alternatives = const [],
  }) : previous = List.unmodifiable(old),
       alternatives = List.unmodifiable(alternatives),
       targets = List.unmodifiable(targets);
  final WireNumberChangeKind kind;
  final bool stillUsed;
  Map<String, Object> toJson() => {
    'kind': kind.name,
    'previous': [for (final b in previous) b.toJson()],
    'targets': [
      for (final t in targets)
        {
          'wireId': t.firstWireId,
          'sheetIds': [for (final sheet in t.sheets) sheet.id],
          if (t.path.from case final end?) 'from': end.toJson(),
          if (t.path.to case final end?) 'to': end.toJson(),
        },
    ],
    'choices': switch (kind) {
      WireNumberChangeKind.removed => ['reserve', 'release'],
      WireNumberChangeKind.reconnected => ['confirm'],
      WireNumberChangeKind.split => [for (final t in targets) t.firstWireId],
      WireNumberChangeKind.merged => [for (final b in alternatives) b.id],
    },
    if (kind == WireNumberChangeKind.merged)
      'unselectedChoices': ['reserve', 'release'],
    'stillUsed': stillUsed,
  };
  final List<WireNumberBinding> previous, alternatives;
  Iterable<WireNumberBinding> unselected(int selection) =>
      previous.where((b) => b.id != alternatives[selection].id);

  final List<WireNumberTarget> targets;
  int get choices => switch (kind) {
    WireNumberChangeKind.removed => 2,
    WireNumberChangeKind.reconnected => 1,
    WireNumberChangeKind.split => targets.length,
    WireNumberChangeKind.merged => alternatives.length,
  };

  bool _matches(WireNumberChange other) {
    if (kind != other.kind ||
        stillUsed != other.stillUsed ||
        previous.length != other.previous.length ||
        alternatives.length != other.alternatives.length ||
        targets.length != other.targets.length)
      return false;
    for (final (i, record) in previous.indexed) {
      if (record.id != other.previous[i].id) return false;
    }
    for (final (i, record) in alternatives.indexed) {
      if (record.id != other.alternatives[i].id) return false;
    }
    for (final (i, target) in targets.indexed) {
      final path = other.targets[i];
      if (target.firstWireId != path.firstWireId ||
          target.path.from != path.path.from ||
          target.path.to != path.path.to)
        return false;
    }
    return true;
  }
}

final class WireNumberReview extends EcadException {
  WireNumberReview._(
    this.before,
    this.candidate,
    List<WireNumberChange> changes,
  ) : changes = List.unmodifiable(changes),
      super(Msg.wireNumberReviewRequired, code: 'wire_number_review');
  final EcadProject before, candidate;
  final List<WireNumberChange> changes;
  WireNumberApproval approve(
    List<int> selections, {
    Set<int> release = const {},
  }) {
    if (selections.length != changes.length ||
        selections.indexed.any(
          (e) => e.$2 < 0 || e.$2 >= changes[e.$1].choices,
        ))
      throw invalidWireBinding;
    final unused = {
      for (final (i, change) in changes.indexed)
        if (change.kind == WireNumberChangeKind.merged)
          for (final b in change.unselected(selections[i])) b.id,
    };
    if (!unused.containsAll(release)) throw invalidWireBinding;
    return WireNumberApproval._(
      this,
      List.unmodifiable(selections),
      Set.unmodifiable(release),
    );
  }
}

final class WireNumberApproval {
  const WireNumberApproval._(this._review, this._choices, this._release);
  final Set<int> _release;
  final WireNumberReview _review;
  final List<int> _choices;
}

final class WireNumberTransfer {
  WireNumberTransfer._(this._source, this._move);
  final EcadProject _source;
  final PendingWireMove _move;

  static WireNumberTransfer? capture(
    EcadProject project,
    Set<String> owners,
    String fragmentId,
  ) {
    if (project.wireNumbers == null) return null;
    final items = [
      for (final entry in WireNumbering(project)._ledger._assigned.entries)
        if (entry.key.path.steps.every(
          (s) =>
              owners.contains(s.from.ownerId) && owners.contains(s.to.ownerId),
        ))
          entry.value,
    ];
    return items.isEmpty
        ? null
        : WireNumberTransfer._(
          project,
          PendingWireMove(project.id, fragmentId, items),
        );
  }

  static WireNumberTransfer? resume(EcadProject project, String fragmentId) {
    final moves =
        project.wireNumbers?.pendingMoves ?? const <PendingWireMove>[];
    for (final move in moves) {
      if (move.projectId == project.id && move.fragmentId == fragmentId) {
        return WireNumberTransfer._(project, move);
      }
    }
    return null;
  }
}

typedef _Origin = ({WireNumberTarget target, WireNumberBinding binding});

final class _WireChanges {
  _WireChanges(
    this.before,
    this.after,
    this.splits,
    this.approval,
    this.cut,
    this.paste,
  );
  final WireNumbering before, after;
  final Map<String, List<String>> splits;
  final WireNumberApproval? approval;
  final WireNumberTransfer? cut, paste;
  final changes = <WireNumberChange>[];
  final assignments = <WireNumberTarget, List<_Origin>>{};
  late final cutting = {
    if (cut != null)
      for (final b in cut!._move.bindings) b.id,
  };
  late final source = ProjectResolver(before.project);
  late final destination = ProjectResolver(after.project);
  final byEnd = <WireEndpoint, List<WireNumberTarget>>{};

  late final _occupied = () {
    final pool = _NumberPool(after, before.project.wireNumbers!.series);
    for (final entry in before._assigned.entries) {
      final b = entry.value;
      final target = after.targetFor(b.wireId);
      if (target != null && _sameEnds(entry.key, target)) {
        pool.claim(target, b.number, b.fixed, retained: true);
      }
    }
    return pool;
  }();

  List<T> _available<T>(List<T> options, _Origin Function(T) move) {
    final result = <T>[];
    EcadException? conflict;
    for (final option in options) {
      final (:target, :binding) = move(option);
      try {
        _occupied.claim(
          target,
          binding.number,
          binding.fixed,
          retained: true,
          checkOnly: true,
        );
        result.add(option);
      } on EcadException catch (e) {
        if (e.code != 'wire_number_in_use') rethrow;
        conflict = e;
      }
    }
    if (result.isEmpty) throw conflict!;
    return result;
  }

  int _choose(WireNumberChange change) {
    final i = changes.length;
    changes.add(change);
    final decision = approval;
    if (decision == null) return 0;
    if (!identical(before.project, decision._review.before) ||
        i >= decision._choices.length ||
        !change._matches(decision._review.changes[i]))
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    return decision._choices[i];
  }

  bool _sameEnds(WireNumberTarget old, WireNumberTarget t) {
    if (identical(old, t)) return true;
    final a = old.path, b = t.path;
    if (a.closed || b.closed) return a.closed && b.closed;
    if (!(a.from == b.from && a.to == b.to || a.from == b.to && a.to == b.from))
      return false;
    for (final ref in [a.from!, a.to!]) {
      final left = a.from == ref ? old.parts.first.sheet : old.parts.last.sheet;
      final right = b.from == ref ? t.parts.first.sheet : t.parts.last.sheet;
      if (!identical(left, right) &&
          source.nodeFor(left, ref) != destination.nodeFor(right, ref))
        return false;
    }
    return true;
  }

  bool _newRoute(WireNumberTarget t) =>
      t.path.steps.every((s) => before.targetFor(s.wire.id) == null);

  Iterable<WireNumberTarget> _successors(WireNumberTarget old) sync* {
    var tracked = false;
    for (final step in old.path.steps) {
      final id = step.wire.id;
      if (after.targetFor(id) case final t?) {
        tracked = true;
        yield t;
      }
      for (final child in splits[id] ?? const <String>[]) {
        if (after.targetFor(child) case final t?) {
          tracked = true;
          yield t;
        }
      }
    }
    if (old.path.closed || tracked) return;
    final from = byEnd[old.path.from] ?? const <WireNumberTarget>[];
    final to = byEnd[old.path.to] ?? const <WireNumberTarget>[];
    // Only a freshly derived or materialized path can replace a missing segment by its ends.
    for (final t in from) {
      if (_newRoute(t) &&
          _sameEnds(old, t) &&
          (old.path.steps.any((s) => s.wire.isAutomatic) ||
              t.path.steps.any((s) => s.wire.isAutomatic)))
        yield t;
    }
    if (from.length == 1 &&
        to.length == 1 &&
        from.single != to.single &&
        _newRoute(from.single) &&
        _newRoute(to.single)) {
      final a = from.single.path, b = to.single.path;
      final middleA = a.from == old.path.from ? a.to : a.from;
      final middleB = b.from == old.path.to ? b.to : b.from;
      if (middleA?.ownerId == middleB?.ownerId) {
        yield from.single;
        yield to.single;
      }
    }
  }

  WireNumberTarget? _anchored(_Origin origin, List<WireNumberTarget> options) {
    final wireId = origin.binding.wireId;
    final part = origin.target.parts.firstWhere(
      (p) => p.path.steps.any((s) => s.wire.id == wireId),
    );
    final point = wireLabelAnchor(part, wireId: wireId).point;
    bool contains(WireNumberTarget t) {
      for (final p in t.parts) {
        if (p.sheet.id != part.sheet.id) continue;
        final routing = SheetRouting(p.sheet);
        for (final step in p.path.steps) {
          final points = routing.route(step.wire).points;
          for (var i = 1; i < points.length; i++) {
            if (WireRouter.onSegment(points[i - 1], points[i], point))
              return true;
          }
        }
      }
      return false;
    }

    return options.where(contains).singleOrNull;
  }

  void _follow(_Origin origin) {
    final old = origin.target, b = origin.binding;
    if (cutting.contains(b.id)) {
      if (old.locked || after.targetFor(b.wireId) != null)
        throw invalidWireBinding;
      return;
    }
    final successors = _successors(old).toSet();
    if (successors.isEmpty && !old.path.closed) {
      // Removing a feed-through replaces both automatic segment IDs.
      for (final end in [old.path.from, old.path.to]) {
        final t = byEnd[end]?.singleOrNull;
        if (t != null &&
            _newRoute(t) &&
            t.path.steps.any((s) => s.wire.isAutomatic))
          successors.add(t);
      }
    }
    final anchored = after.targetFor(b.wireId);
    final matches = successors.where((t) => _sameEnds(old, t));
    WireNumberTarget? choice =
        anchored != null && _sameEnds(old, anchored)
            ? anchored
            : matches.singleOrNull;
    if (choice == null) {
      if (old._lockedSheet case final page?) throw lockedSheetError(page);
      if (successors.isEmpty) return;
      if (successors.length == 1) {
        choice = successors.single;
      } else {
        final options = successors.toList();
        final match = _anchored(origin, options);
        if (match != null) {
          choice = match;
        } else {
          final available = _available(options, (t) => (target: t, binding: b));
          choice =
              available[_choose(
                WireNumberChange._(WireNumberChangeKind.split, [b], available),
              )];
        }
      }
    }
    for (final page in choice.sheets) {
      if (page.locked && !old.sheets.any((s) => s.id == page.id)) {
        throw lockedSheetError(page);
      }
    }
    (assignments[choice] ??= []).add(origin);
  }

  WireNumberBinding _bind(_Origin origin, WireNumberTarget target) {
    final b = origin.binding;
    if (identical(origin.target, target) ||
        b.offsets.isEmpty &&
            b.from == target.path.from &&
            b.to == target.path.to &&
            after.targetFor(b.wireId) == target)
      return b;
    final offsets = <String, Vec2>{};
    for (final p in origin.target.parts) {
      final offset = b.offsets[_localAnchor(p)];
      if (offset == null) continue;
      final ids = {for (final s in p.path.steps) s.wire.id};
      final match =
          target.parts
              .where((q) => q.path.steps.any((s) => ids.contains(s.wire.id)))
              .singleOrNull ??
          target.parts.where((q) => q.sheet.id == p.sheet.id).singleOrNull ??
          target.parts.singleOrNull;
      if (match != null) offsets[_localAnchor(match)] = offset;
    }
    return WireNumberBinding(
      id: b.id,
      wireId:
          after.targetFor(b.wireId) == target ? b.wireId : target.firstWireId,
      number: b.number,
      fixed: b.fixed,
      from: target.path.from,
      to: target.path.to,
      offsets: offsets,
    );
  }

  WireNumberBook run({_DrawingNumbers? occupied}) {
    final book = before.project.wireNumbers ?? WireNumberBook.empty();
    if (cut != null && !identical(cut!._source, before.project) ||
        paste != null &&
            (!identical(paste!._source, before.project) ||
                !book.pendingMoves.contains(paste!._move)))
      throw invalidWireBinding;
    final moves = [
      if (occupied == null)
        for (final move in book.pendingMoves)
          if (!identical(move, paste?._move)) move,
      if (cut != null) cut!._move,
    ];
    final retained = <WireNumberTarget, WireNumberBinding>{};
    for (final t in after.targets) {
      final old = before.targetFor(t.firstWireId);
      if (identical(old, t)) {
        if (before._assigned[t] case final b?) retained[t] = b;
        continue;
      }
      for (final end in [t.path.from, t.path.to]) {
        if (end != null) (byEnd[end] ??= []).add(t);
      }
    }
    for (final entry in before._assigned.entries) {
      if (!retained.containsKey(entry.key))
        _follow((target: entry.key, binding: entry.value));
    }
    if (paste case final transfer?) {
      for (final b in transfer._move.bindings) {
        final t = after.targetFor(b.wireId);
        if (t == null ||
            t.locked ||
            !_newRoute(t) ||
            retained.containsKey(t) ||
            assignments.containsKey(t) ||
            !(t.path.from == b.from && t.path.to == b.to ||
                t.path.to == b.from && t.path.from == b.to))
          throw invalidWireBinding;
        retained[t] =
            t.path.from == b.from
                ? b
                : WireNumberBinding(
                  id: b.id,
                  wireId: b.wireId,
                  number: b.number,
                  fixed: b.fixed,
                  from: t.path.from,
                  to: t.path.to,
                  offsets: b.offsets,
                );
      }
    }
    for (final entry in assignments.entries) {
      final t = entry.key;
      final options = entry.value;
      var selected = options.first;
      if (options.length > 1) {
        if (t._lockedSheet case final page?) throw lockedSheetError(page);
        for (final option in options) {
          if (option.target._lockedSheet case final page?)
            throw lockedSheetError(page);
        }
        final fixed = options.where((o) => o.binding.fixed).toList();
        final available = _available(
          fixed.isEmpty ? options : fixed,
          (o) => (target: t, binding: o.binding),
        );
        selected =
            available[_choose(
              WireNumberChange._(
                WireNumberChangeKind.merged,
                options.map((o) => o.binding),
                [t],
                alternatives: available.map((o) => o.binding),
              ),
            )];
      }
      retained[t] = _bind(selected, t);
    }
    final pending = {
      if (occupied == null)
        for (final value in book.pendingReservations)
          wireNumberKey(value): value,
    };
    final nextById = {for (final e in retained.entries) e.value.id: e.key};
    final reviewed = {
      for (final change in changes)
        for (final previous in change.previous) previous.id,
    };
    late final inUse = {
      for (final b in retained.values) wireNumberKey(b.number),
      for (final move in moves)
        for (final b in move.bindings) wireNumberKey(b.number),
    };
    for (final entry in before._assigned.entries) {
      final b = entry.value;
      if (cutting.contains(b.id)) continue;
      final target = nextById[b.id];
      if (target != null) {
        if (!reviewed.contains(b.id) && !_sameEnds(entry.key, target)) {
          _choose(
            WireNumberChange._(WireNumberChangeKind.reconnected, [b], [target]),
          );
        }
        continue;
      }
      final key = wireNumberKey(b.number);
      final reserve =
          reviewed.contains(b.id)
              ? !(approval?._release.contains(b.id) ?? false)
              : _choose(
                    WireNumberChange._(
                      WireNumberChangeKind.removed,
                      [b],
                      const [],
                      stillUsed: inUse.contains(key),
                    ),
                  ) ==
                  0;
      if (reserve) pending[key] = b.number;
    }
    if (approval != null && changes.length != approval!._choices.length)
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    final pool = _NumberPool(
      after,
      book.series,
      moves: moves,
      pending: pending.values,
    );
    for (final entry in retained.entries) {
      final b = entry.value;
      pool.claim(entry.key, b.number, b.fixed, retained: true);
    }
    if (changes.isNotEmpty && approval == null)
      throw WireNumberReview._(before.project, after.project, changes);
    var next = book.nextId;
    final result = <WireNumberBinding>[];
    for (final t in after.targets) {
      if (retained[t] case final b?) {
        result.add(b);
      } else if (!t.locked && t.sheets.every(after.project.analyses)) {
        final old = before.targetFor(t.firstWireId);
        if (old != null &&
            !before._assigned.containsKey(old) &&
            _sameEnds(old, t))
          continue;
        result.add(
          WireNumberBinding(
            id: next++,
            wireId: t.firstWireId,
            number: pool.allocate(t, occupied: occupied),
            fixed: false,
            from: t.path.from,
            to: t.path.to,
          ),
        );
      }
    }
    return _issueBook(
      book.series,
      result,
      next,
      book.visible,
      moves,
      pending.values,
    );
  }
}

EcadProject followWireNumbers(
  EcadProject before,
  EcadProject after, {
  required Map<String, List<String>> splits,
  (Sheet, Sheet)? edit,
  WireNumberApproval? approval,
  WireNumberTransfer? cut,
  WireNumberTransfer? paste,
}) {
  final old = WireNumbering(before)._ledger;
  final next = WireNumbering(after)._ledger;
  if (edit != null && approval == null && cut == null && paste == null) {
    final local = _followSheet(old, next, edit.$1, edit.$2, splits);
    if (local != null) return local;
  }
  final book = _WireChanges(old, next, splits, approval, cut, paste).run();
  return next._withBook(book).project;
}

EcadProject? _followSheet(
  WireNumbering old,
  WireNumbering next,
  Sheet previous,
  Sheet sheet,
  Map<String, List<String>> splits,
) {
  final book = old.project.wireNumbers;
  final drawing = old._drawing;
  if (book == null ||
      // A supply change can move remote wires into a reserved range.
      book.series.scope == WireNumberScope.potentialKind ||
      !old._validated ||
      drawing == null ||
      old.project.pages.length == 1 ||
      previous.id != sheet.id ||
      previous.structure != sheet.structure ||
      previous.continuations.any((m) => m.pairGroup != null) ||
      sheet.continuations.any((m) => m.pairGroup != null)) {
    return null;
  }

  final slots = [
    for (final item in drawing.sheets[sheet.id] ?? const <_LabelEntry>[])
      item.slot,
  ];
  final before = WireNumbering._(
    old.project,
    includeDrafts: true,
    bindings: slots.map((slot) => book.bindings[slot]),
  );
  final after = WireNumbering._(next.project, includeDrafts: true);
  for (final _ in before._prepare([previous])) {}
  for (final _ in after._prepare([sheet])) {}

  if (drawing.touchesShared(before, previous) ||
      drawing.touchesShared(after, sheet) ||
      after._byWire!.keys.any(drawing.pendingWires.contains))
    return null;

  final changes = _WireChanges(before, after, splits, null, null, null);
  final WireNumberBook updated;
  try {
    updated = changes.run(occupied: drawing);
  } on WireNumberReview {
    // The decision also needs reservations held outside the edited group.
    return null;
  }
  if (updated.bindings.length < slots.length ||
      slots.indexed.any(
        (e) => updated.bindings[e.$1].id != book.bindings[e.$2].id,
      )) {
    return null;
  }
  final checked = after._withBook(updated);
  final bindings = book.bindings.toList();
  final labels =
      _DrawingNumbers()
        ..sharedNodes.addAll(drawing.sharedNodes)
        ..held.addAll(drawing.held)
        ..pendingWires.addAll(drawing.pendingWires)
        ..byKey.addAll(drawing.byKey);
  for (final item in drawing.sheets[sheet.id] ?? const <_LabelEntry>[]) {
    labels.byKey.remove(item.key);
  }
  labels.sheets.addAll(drawing.sheets);
  labels.sheets.remove(sheet.id);
  labels.wires.addAll(drawing.wires);
  for (final id in before._byWire!.keys) {
    labels.wires.remove(id);
  }
  for (final (i, binding) in updated.bindings.indexed) {
    final slot = i < slots.length ? slots[i] : bindings.length;
    if (slot < bindings.length) {
      bindings[slot] = binding;
    } else {
      bindings.add(binding);
    }
    labels.add(checked.targetFor(binding.wireId)!, slot, binding);
  }
  final result = EcadProject.sheetRevision(
    next.project,
    next.project.revision,
    wireNumbers: WireNumberBook(
      series: book.series,
      nextId: updated.nextId,
      visible: book.visible,
      bindings: bindings,
      pendingMoves: book.pendingMoves,
      pendingReservations: book.pendingReservations,
    ),
  );
  WireNumbering(result)._ledger
    .._drawing = labels
    .._validated = true;
  return result;
}
