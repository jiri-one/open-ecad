// SPDX-License-Identifier: GPL-3.0-or-later
import 'commands.dart';
import 'model.dart';

class ContinuationTarget {
  const ContinuationTarget({required this.sheet, required this.marker});

  final Sheet sheet;
  final ContinuationMarker marker;
}

enum ContinuationDirectionWarning {
  noEarlierSheet(
    'continuation_direction_no_earlier_sheet',
    Msg.continuationNoEarlierSheet,
  ),
  noLaterSheet(
    'continuation_direction_no_later_sheet',
    Msg.continuationNoLaterSheet,
  ),
  missingIncoming(
    'continuation_direction_missing_incoming',
    Msg.continuationMissingIncoming,
  ),
  missingOutgoing(
    'continuation_direction_missing_outgoing',
    Msg.continuationMissingOutgoing,
  );

  const ContinuationDirectionWarning(this.code, this.text);
  final String code;
  final CoreText text;
}

class ContinuationIndex {
  static const _directReferences = 12;
  static final _cache = Expando<ContinuationIndex>();
  static final _order = Expando<List<ContinuationMarker>>();
  factory ContinuationIndex(EcadProject project) =>
      _cache[project] ??= ContinuationIndex._(project, project.pages);

  // Drafts stay navigable but cannot supply a missing electrical counterpart.
  factory ContinuationIndex.forAnalysis(EcadProject project) =>
      project.pages.any(
            (s) => s.continuations.isNotEmpty && !project.analyses(s),
          )
          ? ContinuationIndex._(project, project.pages.where(project.analyses))
          : ContinuationIndex(project);

  ContinuationIndex._(EcadProject project, Iterable<Sheet> sheets) {
    for (final link in project.continuationLinks) {
      _modes[link.id] = link.mode;
    }
    for (final sheet in sheets) {
      final sorted =
          _order[sheet] ??= ([...sheet.continuations]..sort(_compare));
      for (final marker in sorted) {
        if (!_modes.containsKey(marker.linkId)) continue;
        _add(ContinuationTarget(sheet: sheet, marker: marker));
      }
    }
    _resolve();
  }

  static int _compare(ContinuationMarker a, ContinuationMarker b) {
    final x = a.position.x.compareTo(b.position.x);
    if (x != 0) return x;
    final y = a.position.y.compareTo(b.position.y);
    return y != 0 ? y : a.id.compareTo(b.id);
  }

  bool matchesDrawingOrder(Iterable<ContinuationMarker> local) {
    final last = <String, int>{};
    for (final marker in local.toList()..sort(_compare)) {
      final id = marker.linkId;
      final at = _positions[marker.id];
      if (at == null || at <= (last[id] ?? -1)) return false;
      if (_modes[id] == ContinuationMode.chain &&
          _byId[marker.id]!.marker.outgoing != marker.outgoing) {
        return false;
      }
      last[id] = at;
    }
    return true;
  }

  // Moving past a stationary marker can change its partners on other sheets.
  ContinuationIndex.movedLinks(
    ContinuationIndex original,
    Map<String, ContinuationMarker> moved,
  ) {
    for (final id in moved.values.map((m) => m.linkId).toSet()) {
      final mode = original._modes[id];
      if (mode == null) continue;
      _modes[id] = mode;
      for (final page in _sheets(original.occurrences(id))) {
        if (!page.any((t) => moved.containsKey(t.marker.id))) {
          page.forEach(_add);
          continue;
        }
        final targets = [
          for (final target in page)
            if (moved[target.marker.id] case final marker?)
              ContinuationTarget(sheet: target.sheet, marker: marker)
            else
              target,
        ]..sort((a, b) => _compare(a.marker, b.marker));
        targets.forEach(_add);
      }
    }
    _resolve();
  }

  void _add(ContinuationTarget target) {
    final marker = target.marker;
    _byId[marker.id] = target;
    final group = _byLink[marker.linkId] ??= [];
    _positions[marker.id] = group.length;
    group.add(target);
  }

  void _resolve() {
    _byLink.updateAll((id, targets) {
      if (_modes[id] == ContinuationMode.pairs) {
        // Block pairs share a net but keep their partners through rotation and cuts.
        final pending = <String?, ContinuationTarget>{};
        for (final target in targets) {
          final group = target.marker.pairGroup;
          final partner = pending.remove(group);
          if (partner == null) {
            pending[group] = target;
          } else {
            _adjacent[partner.marker.id] = List.unmodifiable([target]);
            _adjacent[target.marker.id] = List.unmodifiable([partner]);
          }
        }
      }
      if (_modes[id] == ContinuationMode.chain) _chain(targets);
      if (_modes[id] == ContinuationMode.all &&
          targets.length - 1 > _directReferences) {
        _compact(targets);
      }
      return List.unmodifiable(targets);
    });
  }

  final _byId = <String, ContinuationTarget>{};
  final _byLink = <String, List<ContinuationTarget>>{};
  final _modes = <String, ContinuationMode>{};
  final _positions = <String, int>{};
  final _adjacent = <String, List<ContinuationTarget>>{};
  final _warnings = <String, Set<ContinuationDirectionWarning>>{};
  final _compactTargets = <String, List<ContinuationTarget>>{};
  void _warn(String id, ContinuationDirectionWarning warning) =>
      (_warnings[id] ??= {}).add(warning);

  List<List<ContinuationTarget>> _sheets(List<ContinuationTarget> group) {
    final bySheet = <String, List<ContinuationTarget>>{};
    for (final t in group) {
      (bySheet[t.sheet.id] ??= []).add(t);
    }
    return bySheet.values.toList();
  }

  // Local links keep every marker reachable when sheets differ in size.
  void _compact(List<ContinuationTarget> group) {
    final pages = _sheets(group);
    for (final (i, page) in pages.indexed) {
      for (final (j, t) in page.indexed) {
        _compactTargets[t.marker.id] = List.unmodifiable([
          if (i > 0 && j < pages[i - 1].length) pages[i - 1][j],
          if (j > 0) page[j - 1],
          if (j + 1 < page.length) page[j + 1],
          if (i + 1 < pages.length && j < pages[i + 1].length) pages[i + 1][j],
        ]);
      }
    }
  }

  List<ContinuationTarget> drawingTargets(ContinuationMarker marker) =>
      _compactTargets[marker.id] ?? counterparts(marker);

  void _chain(List<ContinuationTarget> group) {
    final pages = _sheets(group);
    if (pages.length == 1) return;
    for (final (i, page) in pages.indexed) {
      final first = i == 0, last = i == pages.length - 1;
      final incoming = <ContinuationTarget>[],
          outgoing = <ContinuationTarget>[];
      for (final t in page) {
        if (first && t.marker.flow == ContinuationFlow.incoming) {
          _warn(t.marker.id, ContinuationDirectionWarning.noEarlierSheet);
        } else if (last && t.marker.flow == ContinuationFlow.outgoing) {
          _warn(t.marker.id, ContinuationDirectionWarning.noLaterSheet);
        }
        (first || !last && t.marker.outgoing ? outgoing : incoming).add(t);
      }
      void connect(
        List<ContinuationTarget> sources,
        int destination,
        bool forward,
      ) {
        if (sources.isEmpty) return;
        final others = pages[destination];
        final matches =
            others
                .where(
                  (t) =>
                      destination == 0 ||
                      destination == pages.length - 1 ||
                      t.marker.outgoing != forward,
                )
                .toList();
        final targets = List<ContinuationTarget>.unmodifiable(
          matches.isEmpty ? others : matches,
        );
        for (final source in sources) {
          _adjacent[source.marker.id] = targets;
          if (matches.isEmpty) {
            _warn(
              source.marker.id,
              forward
                  ? ContinuationDirectionWarning.missingIncoming
                  : ContinuationDirectionWarning.missingOutgoing,
            );
          }
        }
      }

      connect(outgoing, i + 1, true);
      connect(incoming, i - 1, false);
    }
  }

  Iterable<ContinuationDirectionWarning> directionWarnings(
    String markerId,
  ) sync* {
    yield* _warnings[markerId] ?? const <ContinuationDirectionWarning>{};
  }

  ContinuationTarget? occurrence({
    required String sheetId,
    required String markerId,
  }) {
    final target = _byId[markerId];
    return target?.sheet.id == sheetId ? target : null;
  }

  List<ContinuationTarget> occurrences(String linkId) =>
      _byLink[linkId] ?? const [];

  bool hasCounterpart(ContinuationMarker marker) {
    final count = occurrences(marker.linkId).length;
    if (_modes[marker.linkId] == ContinuationMode.pairs) {
      return _adjacent.containsKey(marker.id);
    }
    return count > 1;
  }

  List<ContinuationTarget> targets({
    required String sheetId,
    required String markerId,
  }) {
    final source = occurrence(sheetId: sheetId, markerId: markerId);
    return source == null ? const [] : counterparts(source.marker);
  }

  List<ContinuationTarget> counterparts(ContinuationMarker marker) {
    final source = _byId[marker.id];
    if (source == null || source.marker.linkId != marker.linkId)
      return const [];
    final group = occurrences(marker.linkId);
    final at = _positions[marker.id]!;
    switch (_modes[marker.linkId]!) {
      case ContinuationMode.pairs:
        return _adjacent[marker.id] ?? const [];
      case ContinuationMode.star when at > 0:
        return List.unmodifiable([group.first]);
      case ContinuationMode.chain when _adjacent.containsKey(marker.id):
        return _adjacent[marker.id]!;
      default:
        return List.unmodifiable(group.where((t) => t != source));
    }
  }
}

List<UpdateContinuationMarker> continuationStyleCommands(
  Sheet sheet,
  Iterable<String> ids, {
  ContinuationFlow? flow,
  ContinuationSide? side,
  bool? along,
}) {
  final selected = ids.toSet();
  final commands = <UpdateContinuationMarker>[];
  for (final m in sheet.continuations) {
    if (!selected.remove(m.id)) continue;
    final next = m.placeTexts(side: side, along: along).copyWith(flow: flow);
    if (next.flow != m.flow ||
        next.textSide != m.textSide ||
        next.nameAngle != m.nameAngle ||
        next.referenceAngle != m.referenceAngle ||
        next.verticalNameAngle != m.verticalNameAngle ||
        next.verticalReferenceAngle != m.verticalReferenceAngle ||
        next.nameAnchor != m.nameAnchor ||
        next.referenceAnchor != m.referenceAnchor) {
      commands.add(UpdateContinuationMarker(sheet.id, next));
    }
  }
  if (selected.isNotEmpty) {
    throw EcadException(
      Msg.continuationDoesNotExistOnSheet(selected.first, sheet.id),
      code: 'missing_reference',
    );
  }
  return commands;
}

List<EcadCommand> continuationEditCommands(
  EcadProject project, {
  required String sheetId,
  required ContinuationMarker marker,
  required bool isNewMarker,
  required String label,
  String? scope,
  ContinuationMode? mode,
  bool createLink = false,
  bool renameLink = false,
}) {
  for (final id in [sheetId, marker.id, marker.linkId]) {
    if (!_identifier.hasMatch(id)) {
      throw EcadException(Msg.invalidIdentifier(id), code: 'invalid_id');
    }
  }
  final name = label.trim();
  if (name.isEmpty || label.length > 200 || label.contains('\u0000')) {
    throw const EcadException(
      Msg.continuationLabelMustContain1200Characters,
      code: 'invalid_metadata',
    );
  }
  final position = marker.position;
  if (!position.x.isFinite ||
      !position.y.isFinite ||
      position.x.abs() > ProjectLimits.maxCoordinate ||
      position.y.abs() > ProjectLimits.maxCoordinate) {
    throw const EcadException(
      Msg.continuationPositionMustBeFiniteAndWithin,
      code: 'invalid_geometry',
    );
  }
  final sheet = project.sheetById(sheetId);
  if (sheet == null) {
    throw EcadException(Msg.unknownSheet(sheetId), code: 'missing_reference');
  }
  if (sheet.type != SheetType.multiLine && sheet.type != SheetType.singleLine) {
    throw const EcadException(
      Msg.continuationsRequireAnElectricalSheet,
      code: 'incompatible_sheet_content',
    );
  }
  if (!isNewMarker && sheet.continuationById(marker.id) == null) {
    throw EcadException(
      Msg.continuationDoesNotExistOnSheet(marker.id, sheetId),
      code: 'missing_reference',
    );
  }
  if (marker.id == marker.linkId) {
    throw const EcadException(
      Msg.aContinuationMarkerAndItsGroupRequire,
      code: 'duplicate_id',
    );
  }
  final link = project.continuationLinkById(marker.linkId);
  if (!createLink && link == null) {
    throw EcadException(
      Msg.unknownContinuationGroup(marker.linkId),
      code: 'missing_link',
    );
  }
  final newIds = {if (createLink) marker.linkId, if (isNewMarker) marker.id};
  if (newIds.isNotEmpty) {
    for (final id in _projectIds(project)) {
      if (newIds.contains(id)) {
        throw EcadException(
          Msg.identifierAlreadyExists(id),
          code: 'duplicate_id',
        );
      }
    }
  }
  final edited = ContinuationLink(
    id: marker.linkId,
    label: name,
    scope: scope?.trim() ?? link?.scope ?? '',
    mode: mode ?? link?.mode ?? ContinuationMode.all,
  );
  if (!createLink && !renameLink && link!.key != edited.key) {
    throw const EcadException(
      Msg.changingASharedContinuationLabelRequiresExplicit,
      code: 'rename_required',
    );
  }
  if (createLink || renameLink) {
    for (final other in project.continuationLinks) {
      if (other.id != marker.linkId && other.key == edited.key) {
        throw EcadException(
          Msg.continuationLabelAlreadyBelongsToAnotherGroup(name),
          code: 'duplicate_link_label',
        );
      }
    }
  }
  return List.unmodifiable([
    if (createLink)
      AddContinuationLink(edited)
    else if (link!.mode != edited.mode ||
        (renameLink && (link.label != name || link.scope != edited.scope)))
      UpdateContinuationLink(
        renameLink ? edited : link.copyWith(mode: edited.mode),
      ),
    if (isNewMarker)
      AddContinuationMarker(sheetId, marker)
    else
      UpdateContinuationMarker(sheetId, marker),
  ]);
}

final _identifier = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}$');

// Port IDs are local to their symbol; only document-wide identities collide.
Iterable<String> _projectIds(EcadProject project) sync* {
  yield project.id;
  yield* project.articles.map((item) => item.id);
  yield* project.terminalStrips.map((item) => item.id);
  yield* project.continuationLinks.map((item) => item.id);
  for (final component in project.components) {
    yield component.id;
    final electrical = component.electrical;
    if (electrical != null) {
      yield* electrical.terminals.map((item) => item.id);
      yield* electrical.functions.map((item) => item.id);
    }
  }
  for (final layout in project.mountingLayouts) {
    yield layout.id;
    yield* layout.placements.map((item) => item.id);
  }
  for (final sheet in project.pages) {
    yield sheet.id;
    yield* sheet.devices.map((item) => item.id);
    yield* sheet.corners.map((item) => item.id);
    yield* sheet.continuations.map((item) => item.id);
    yield* sheet.wires.map((item) => item.id);
    yield* sheet.graphics.map((item) => item.id);
  }
}
