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
    Iterable<WireNumberTarget> targets,
  ) : previous = List.unmodifiable(old),
      targets = List.unmodifiable(targets);
  final WireNumberChangeKind kind;
  final List<WireNumberBinding> previous;
  final List<WireNumberTarget> targets;
  int get choices => switch (kind) {
    WireNumberChangeKind.removed => 2,
    WireNumberChangeKind.reconnected => 1,
    WireNumberChangeKind.split => targets.length,
    WireNumberChangeKind.merged => previous.length,
  };

  bool _matches(WireNumberChange other) {
    if (kind != other.kind ||
        previous.length != other.previous.length ||
        targets.length != other.targets.length)
      return false;
    for (final (i, record) in previous.indexed) {
      if (record.id != other.previous[i].id) return false;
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
  WireNumberApproval approve(List<int> selections) {
    if (selections.length != changes.length ||
        selections.indexed.any(
          (e) => e.$2 < 0 || e.$2 >= changes[e.$1].choices,
        ))
      throw invalidWireBinding;
    return WireNumberApproval._(this, List.unmodifiable(selections));
  }
}

final class WireNumberApproval {
  const WireNumberApproval._(this._review, this._choices);
  final WireNumberReview _review;
  final List<int> _choices;
}

final class WireNumberTransfer {
  WireNumberTransfer._(this._source, this._items);
  final EcadProject _source;
  final Map<WireNumberTarget, WireNumberBinding> _items;

  static WireNumberTransfer? capture(EcadProject project, Set<String> owners) {
    if (project.wireNumbers == null) return null;
    final items = <WireNumberTarget, WireNumberBinding>{
      for (final entry in WireNumbering(project)._assigned.entries)
        if (entry.key.path.steps.every(
          (s) =>
              owners.contains(s.from.ownerId) && owners.contains(s.to.ownerId),
        ))
          entry.key: entry.value,
    };
    return items.isEmpty ? null : WireNumberTransfer._(project, items);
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
  final reconnect = <WireNumberTarget>{};
  final reserved = <String, String>{};
  final byEnd = <WireEndpoint, List<WireNumberTarget>>{};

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
    final a = old.path, b = t.path;
    if (a.closed || b.closed) return a.closed && b.closed;
    if (!(a.from == b.from && a.to == b.to || a.from == b.to && a.to == b.from))
      return false;
    for (final ref in [a.from, a.to]) {
      final source =
          paste?._items.containsKey(old) == true
              ? WireNumbering(paste!._source)
              : before;
      if (source._graph.portNodes[ref] != after._graph.portNodes[ref])
        return false;
    }
    return true;
  }

  Iterable<WireNumberTarget> _successors(WireNumberTarget old) sync* {
    for (final step in old.path.steps) {
      final id = step.wire.id;
      if (after.targetFor(id) case final t?) yield t;
      for (final child in splits[id] ?? const <String>[]) {
        if (after.targetFor(child) case final t?) yield t;
      }
    }
    if (old.path.closed) return;
    final from = byEnd[old.path.from] ?? const <WireNumberTarget>[];
    final to = byEnd[old.path.to] ?? const <WireNumberTarget>[];
    for (final t in from) {
      if (_sameEnds(old, t)) yield t;
    }
    if (from.length == 1 && to.length == 1 && from.single != to.single) {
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

  void _follow(_Origin origin, {bool moving = false}) {
    final old = origin.target, b = origin.binding;
    final successors = _successors(old).toSet();
    if (successors.isEmpty && !old.path.closed && !moving) {
      // Removing a feed-through replaces both automatic segment IDs.
      for (final end in [old.path.from, old.path.to]) {
        final t = byEnd[end]?.singleOrNull;
        if (t != null && before.targetFor(t.firstWireId) == null)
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
      if (old.locked) throw _numberLocked;
      if (successors.isEmpty) {
        if (moving) throw invalidWireBinding;
        if (cut?._items.containsKey(old) == true ||
            _choose(
                  WireNumberChange._(WireNumberChangeKind.removed, [
                    b,
                  ], const []),
                ) ==
                0) {
          reserved[wireNumberKey(b.number)] = b.number;
        }
        return;
      }
      if (successors.length == 1) {
        choice = successors.single;
        reconnect.add(choice);
      } else {
        final options = successors.toList();
        choice =
            _anchored(origin, options) ??
            options[_choose(
              WireNumberChange._(WireNumberChangeKind.split, [b], options),
            )];
      }
    }
    if (choice.parts.any(
      (p) => p.sheet.locked && !old.sheets.any((s) => s.id == p.sheet.id),
    ))
      throw _numberLocked;
    (assignments[choice] ??= []).add(origin);
  }

  WireNumberBinding _bind(_Origin origin, WireNumberTarget target) {
    final b = origin.binding;
    final offsets = <String, Vec2>{};
    for (final p in origin.target.parts) {
      final offset = b.offsets[p.path.steps.first.wire.id];
      if (offset == null) continue;
      final ids = {for (final s in p.path.steps) s.wire.id};
      final match =
          target.parts
              .where((q) => q.path.steps.any((s) => ids.contains(s.wire.id)))
              .singleOrNull ??
          target.parts.where((q) => q.sheet.id == p.sheet.id).singleOrNull ??
          target.parts.singleOrNull;
      if (match != null) offsets[match.path.steps.first.wire.id] = offset;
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

  WireNumberBook run() {
    final book = before.project.wireNumbers ?? WireNumberBook.empty();
    if (cut != null && !identical(cut!._source, before.project) ||
        paste != null && paste!._source.id != before.project.id)
      throw invalidWireBinding;
    for (final number in book.series.reserved) {
      reserved[wireNumberKey(number)] = number;
    }
    for (final t in after.targets) {
      for (final end in [t.path.from, t.path.to]) {
        if (end != null) (byEnd[end] ??= []).add(t);
      }
    }
    for (final entry in before._assigned.entries) {
      _follow((target: entry.key, binding: entry.value));
    }
    if (paste case final move?) {
      for (final entry in move._items.entries) {
        reserved.remove(wireNumberKey(entry.value.number));
        _follow((target: entry.key, binding: entry.value), moving: true);
      }
    }
    final retained = <WireNumberTarget, WireNumberBinding>{};
    for (final entry in assignments.entries) {
      final t = entry.key;
      final options = entry.value;
      var selected = options.first;
      if (options.length > 1) {
        if (t.locked || options.any((o) => o.target.locked))
          throw _numberLocked;
        final fixed = options.where((o) => o.binding.fixed).toList();
        if (fixed.isNotEmpty) {
          final labels = fixed.map((o) => o.binding.number).toSet();
          selected =
              labels.length == 1
                  ? fixed.first
                  : fixed[_choose(
                    WireNumberChange._(
                      WireNumberChangeKind.merged,
                      fixed.map((o) => o.binding),
                      [t],
                    ),
                  )];
        }
      } else if (reconnect.contains(t)) {
        _choose(
          WireNumberChange._(
            WireNumberChangeKind.reconnected,
            [selected.binding],
            [t],
          ),
        );
      }
      final b = _bind(selected, t);
      retained[t] = b;
      reserved.remove(wireNumberKey(b.number));
    }
    if (changes.isNotEmpty && approval == null)
      throw WireNumberReview._(before.project, after.project, changes);
    if (approval != null && changes.length != approval!._choices.length)
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    final series = book.series.withReservations(reserved.values.toList());
    final pool = _NumberPool(after, series);
    for (final entry in retained.entries) {
      final b = entry.value;
      pool.claim(entry.key, b.number, b.fixed);
    }
    var next = book.nextId;
    final result = <WireNumberBinding>[];
    for (final t in after.targets) {
      if (retained[t] case final b?) {
        result.add(b);
      } else if (!t.locked) {
        final old = before.targetFor(t.firstWireId);
        if (old != null &&
            !before._assigned.containsKey(old) &&
            _sameEnds(old, t))
          continue;
        result.add(
          WireNumberBinding(
            id: next++,
            wireId: t.firstWireId,
            number: pool.allocate(t),
            fixed: false,
            from: t.path.from,
            to: t.path.to,
          ),
        );
      }
    }
    return WireNumberBook(
      series: series,
      nextId: next,
      visible: book.visible,
      bindings: result,
    );
  }
}

WireNumberBook followWireNumbers(
  EcadProject before,
  EcadProject after, {
  required Map<String, List<String>> splits,
  WireNumberApproval? approval,
  WireNumberTransfer? cut,
  WireNumberTransfer? paste,
}) =>
    _WireChanges(
      WireNumbering(before),
      WireNumbering(after),
      splits,
      approval,
      cut,
      paste,
    ).run();
