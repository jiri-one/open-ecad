// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:async';
import 'dart:isolate';

import 'commands.dart';
import 'component_edits.dart';
import 'printed_sheet.dart';
import 'corner_wiring.dart';
import 'junctions.dart';
import 'link_index.dart';
import 'linked_blocks.dart';
import 'block_transform.dart';
import 'autoconnect.dart';
import 'catalog.dart';
import 'device_numbering.dart';
import 'edit_history.dart';
import 'graphics.dart';
import 'harness.dart';
import 'model.dart';
import 'resolver.dart';
import 'potentials.dart';
import 'property_index.dart';
import 'property_table.dart';
import 'pdf_glyph_check.dart';
import 'routing.dart';
import 'schematic_delta.dart';
import 'schematic_selection.dart';
import 'sheet_routing.dart';
import 'structure_suggestions.dart';
import 'symbol_replacement.dart';
import 'transaction_checks.dart';
import 'validation.dart';
import 'wire_insertion.dart';
import 'wire_numbering.dart';

part 'block_effects.dart';

void requireRevision(EcadProject project, int? expectedRevision) {
  if (expectedRevision != null && expectedRevision != project.revision) {
    throw EcadException(
      Msg.revisionMismatch(expectedRevision, project.revision),
      code: 'stale_revision',
    );
  }
}

final _prepared =
    Expando<
      ({EcadProject source, List<EcadCommand> commands, EcadProject result})
    >();

Iterable<void> prepareLineEdit(
  EcadProject project,
  List<EcadCommand> commands,
) sync* {
  yield* validateProjectStructure(project);
  if (project.revision == ProjectLimits.maxRevision) return;
  final draft = _Draft(project, batch: commands.length > 1);
  SchematicIndex index() => SchematicIndex(project);
  for (final command in commands) {
    draft.apply(command, index);
    yield null;
  }
  final result = draft.build(project.revision + 1, local: false);
  try {
    yield* validateProjectStructure(result);
    yield* prepareProjectFileSize(result);
  } on EcadException {
    // Let execute check locked sheets before reporting a candidate error.
    if (!project.pages.any((page) => page.locked)) rethrow;
    return;
  }
  _prepared[commands.first] = (
    source: project,
    commands: List.unmodifiable(commands),
    result: result,
  );
}

EcadProject? _preparedResult(EcadProject project, List<EcadCommand> commands) {
  final prepared = _prepared[commands.first];
  if (prepared == null ||
      !identical(prepared.source, project) ||
      commands.length != prepared.commands.length)
    return null;
  for (final (i, command) in commands.indexed) {
    if (!identical(command, prepared.commands[i])) return null;
  }
  return prepared.result;
}

enum _WireEdit { other, geometry, properties }

_WireEdit _wireEdit(EcadProject project, List<EcadCommand> commands) {
  var edit = _WireEdit.properties;
  for (final c in commands) {
    if (c is! UpdateWire) return _WireEdit.other;
    final w = c.wire;
    final previous =
        project
            .sheetById(c.sheetId)
            ?.wires
            .where((v) => v.id == w.id)
            .firstOrNull;
    if (previous == null || previous.from != w.from || previous.to != w.to) {
      return _WireEdit.other;
    }
    if (previous.fromLeadLimit != w.fromLeadLimit ||
        previous.toLeadLimit != w.toLeadLimit ||
        previous.waypoints.length != w.waypoints.length ||
        previous.waypoints.indexed.any((e) => e.$2 != w.waypoints[e.$1])) {
      edit = _WireEdit.geometry;
    }
  }
  return edit;
}

final _blockPreviews =
    Expando<
      ({EcadProject source, EcadProject result, List<BlockTextEffect> effects})
    >();

typedef BlockUpdatePreview<T> =
    ({List<EcadCommand> commands, T changes, List<BlockTextEffect> effects});
typedef _PreparedBlock<T> =
    ({
      List<EcadCommand> commands,
      EcadProject result,
      T changes,
      List<BlockTextEffect> effects,
    });

({EcadProject result, List<BlockTextEffect> effects}) previewPropertyEdit(
  EcadProject source,
  List<PropertyEdit> commands,
) {
  final effects = <BlockTextEffect>[];
  final engine = ProjectEngine(source, prepareIndex: false, historyLimit: 1);
  for (final _ in engine._executeSteps(
    commands,
    expectedRevision: source.revision,
    previewEffects: effects,
  )) {}
  return (result: engine.project, effects: List.unmodifiable(effects));
}

Future<BlockUpdatePreview<T>> prepareBlockUpdate<T>(
  EcadProject source,
  UpdateBlock operation,
  FutureOr<T> Function(EcadProject, EcadProject) describe, {
  bool Function()? cancelled,
}) async {
  final language = Languages.current;
  Future<_PreparedBlock<T>> prepare() async {
    Languages.current = language;
    final commands = List<EcadCommand>.unmodifiable(
      expandBlock(source, operation),
    );
    final effects = <BlockTextEffect>[];
    final engine = ProjectEngine(source, prepareIndex: false, historyLimit: 1);
    for (final _ in engine._executeSteps(
      commands,
      expectedRevision: source.revision,
      previewEffects: effects,
    )) {}
    return (
      commands: commands,
      result: engine.project,
      changes: await describe(source, engine.project),
      effects: effects,
    );
  }

  final review =
      const bool.fromEnvironment('dart.library.io')
          ? await Isolate.run(prepare)
          : await _cooperativeEdit(
            source,
            blockUpdateBatches(source, operation),
            describe,
            cancelled,
          );
  return _savePreview(source, review);
}

BlockUpdatePreview<T> _savePreview<T>(
  EcadProject source,
  _PreparedBlock<T> review,
) {
  // Only this immutable command list and this exact source can reuse the validation.
  final effects = List<BlockTextEffect>.unmodifiable(
    review.effects.map(
      (effect) =>
          identical(effect.project, source)
              ? effect
              : effect._forProject(source),
    ),
  );
  _blockPreviews[review.commands] = (
    source: source,
    result: review.result,
    effects: effects,
  );
  return (commands: review.commands, changes: review.changes, effects: effects);
}

Future<List<EcadCommand>> prepareCableEdit(
  EcadProject source,
  List<EcadCommand> commands, {
  required bool Function() cancelled,
}) async {
  final review = await _cooperativeEdit<void>(
    source,
    [commands],
    (_, _) {},
    cancelled,
  );
  return _savePreview(source, review).commands;
}

Future<({List<EcadCommand> commands, List<BlockTextEffect> effects})>
prepareDrawingEdit(
  EcadProject source,
  List<EcadCommand> commands, {
  bool Function()? cancelled,
}) async {
  final batch = List<EcadCommand>.unmodifiable(commands);
  if (batch.any(
    (c) =>
        c is! UpdateSheet &&
        c is! DeleteGraphics &&
        c is! DeleteDevices &&
        c is! DeleteWiring &&
        c is! UpdateMountingLayout,
  ))
    throw invalidBlock;
  final review = await _cooperativeEdit<void>(
    source,
    [batch],
    (_, _) {},
    cancelled,
  );
  final preview = _savePreview(source, review);
  return (commands: preview.commands, effects: preview.effects);
}

Future<_PreparedBlock<T>> _cooperativeEdit<T>(
  EcadProject source,
  Iterable<List<EcadCommand>?> batches,
  FutureOr<T> Function(EcadProject, EcadProject) describe,
  bool Function()? cancelled,
) async {
  final budget = _BlockBudget(cancelled);
  await budget.pause();
  await budget.run(validateProjectStructure(source));
  final batch = <EcadCommand>[];
  Iterable<void> expand() sync* {
    for (final part in batches) {
      if (part != null) batch.addAll(part);
      yield null;
    }
  }

  await budget.run(expand());
  final commands = List<EcadCommand>.unmodifiable(batch);
  final engine = ProjectEngine(source, prepareIndex: false, historyLimit: 1);
  final effects = <BlockTextEffect>[];
  await budget.run(
    engine._executeSteps(
      commands,
      expectedRevision: source.revision,
      previewEffects: effects,
      cooperative: true,
    ),
  );
  await budget.pause();
  final changes = await runZoned(
    () => describe(source, engine.project),
    zoneValues: {_BlockBudget: budget},
  );
  budget.check();
  return (
    commands: commands,
    result: engine.project,
    changes: changes,
    effects: effects,
  );
}

final class _BlockBudget {
  _BlockBudget(this.cancelled);
  final bool Function()? cancelled;
  final watch = Stopwatch()..start();

  void check() {
    if (cancelled?.call() == true) throw staleBlock;
  }

  Future<void> pause() async {
    await Future<void>.delayed(Duration.zero);
    check();
    watch.reset();
  }

  Future<void> run(Iterable<void> steps) async {
    for (final _ in steps) {
      check();
      if (watch.elapsedMicroseconds >= 4000) await pause();
    }
  }
}

Future<void> runBlockReviewSteps(Iterable<void> steps) async {
  final budget = Zone.current[_BlockBudget] as _BlockBudget?;
  if (budget != null) return budget.run(steps);
  for (final _ in steps) {}
}

final class BlockUpdateDraft {
  BlockUpdateDraft(this.project) : _draft = _Draft(project, batch: true);

  final _Draft _draft;
  EcadProject project;

  Sheet sheet(String id) {
    final index = _draft._pageIndex[id] ?? (throw missingSheet(id));
    return _draft._edited[index]?.build() ?? _draft._pages[index];
  }

  void append(List<EcadCommand> batch) {
    var allocationChanged = false;
    for (final command in batch) {
      _draft.apply(command, () => SchematicIndex(project));
      if (command is! UpdateSheet && command is! UpdateComponent) {
        allocationChanged = true;
      }
    }
    // Existing members keep their tags. Only structural edits can reserve new names or parts.
    if (allocationChanged)
      project = _draft.build(project.revision, local: false);
  }
}

void _checkAssignedNumbers(EcadProject before, EcadProject after) {
  if (after.sections.isEmpty) return;
  final old = {for (final page in before.pages) page.id: page};
  final tree = SectionTree(after.sections, after.pageSeparator);
  for (final page in after.pages) {
    if (page.sectionId.isEmpty || page.locked) continue;
    final previous = old[page.id];
    if (previous?.number == page.number &&
        previous?.sectionId == page.sectionId)
      continue;
    final prefix = tree.prefix(page.sectionId);
    if (!page.number.startsWith(prefix) ||
        page.number.length == prefix.length) {
      throw const EcadException(
        Msg.invalidSectionNumber,
        code: 'invalid_section_number',
      );
    }
  }
}

void _protectLockedSheets(
  EcadProject before,
  EcadProject after, {
  SchematicDelta? delta,
  Set<Sheet>? readers,
  Map<Sheet, Set<String>>? captionReaders,
  Set<String>? bindings,
  bool unlock = false,
  bool history = false,
}) {
  if (unlock || !before.pages.any((page) => page.locked)) return;
  final locked =
      captionReaders?.keys ??
      readers ??
      delta?.affectedLockedSheets() ??
      before.pages.where((s) => s.locked);
  if (locked.isEmpty) return;
  final pages = {for (final page in after.pages) page.id: page};
  final oldPrint = PrintedDocument(before), newPrint = PrintedDocument(after);
  final affected = <String>[];
  bindings ??= delta?.changedBindings;
  for (final page in locked) {
    final next = pages[page.id];
    if (history && next?.locked != true) continue;
    if (next != null) {
      final a = oldPrint.sheet(page), b = newPrint.sheet(next);
      if (bindings == null
          ? a.sameAs(b, captionIds: captionReaders?[page])
          : a.sameBindingsAs(b, bindings))
        continue;
    }
    affected.add(fullPageDesignation(page));
  }
  if (affected.isNotEmpty) {
    throw EcadException(
      Msg.lockedSheetPrint(affected.join(', ')),
      code: 'locked_sheet',
    );
  }
}

bool _emptySheet(AddSheet command) {
  final s = command.sheet;
  return command.components.isEmpty &&
      command.articles.isEmpty &&
      command.electricalLinks.isEmpty &&
      command.continuationLinks.isEmpty &&
      command.terminalStrips.isEmpty &&
      s.devices.isEmpty &&
      s.wires.isEmpty &&
      s.corners.isEmpty &&
      s.continuations.isEmpty &&
      s.graphics.isEmpty &&
      s.blocks.isEmpty &&
      s.harnessId == null &&
      s.report == null &&
      s.mountingView == null &&
      s.document == null;
}

Component? _textEdit(EcadProject project, List<EcadCommand> commands) {
  if (commands case [UpdateComponent(:final component)]) {
    final old = project.componentById(component.id);
    if (old != null &&
        sameJson(
          old
              .copyWith(
                description: component.description,
                note: component.note,
              )
              .toJson(),
          component.toJson(),
        ))
      return component;
  }
  return null;
}

class _HistoryEntry {
  // Keep the shared records without retaining per-project caches for every undo step.
  _HistoryEntry(
    EcadProject source,
    this.renderLabel,
    this.local,
    this.captionReaders,
  ) : project = historyRevision(source, source.revision);
  final bool local;
  final Map<Sheet, Set<String>>? captionReaders;
  bool get propertyOnly => captionReaders != null;
  final EcadProject project;
  final String Function() renderLabel;
  String get label => renderLabel();

  // A closure in execute can also capture the validated candidate.
  static String Function() fixedLabel(String label) => () => label;
}

/// An all-or-nothing, UI-independent document editor.
///
/// Revisions count state changes, including undo/redo. This means a proposal
/// based on revision N cannot silently apply after undo restores similar data.
class ProjectEngine {
  ProjectEngine(
    EcadProject project, {
    this.historyLimit = 100,
    bool allowMissingSymbols = false,
    bool prepareIndex = true,
  }) : _project = project,
       _maintainIndex = prepareIndex {
    if (historyLimit < 1 || historyLimit > 1000) {
      throw const EcadException(Msg.historyLimitMustBeBetween1And);
    }
    readOnly = allowMissingSymbols && requiresSymbolRepair(project);
    if (!allowMissingSymbols) requireValidProject(project);
    if (prepareIndex && !readOnly) {
      _schematic = SchematicIndex(project);
      PropertyIndex(project);
      // The first edit should only measure changed records.
      projectFileSizeBound(project);
    }
  }

  late final bool readOnly;
  final bool _maintainIndex;

  EcadProject _project;
  SchematicIndex? _schematic;
  SchematicIndex _index() => _schematic ??= SchematicIndex(_project);
  final int historyLimit;
  final _undo = <_HistoryEntry>[];
  final _redo = <_HistoryEntry>[];

  EcadProject get project => _project;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  String? get undoLabel => canUndo ? _undo.last.label : null;
  String? get redoLabel => canRedo ? _redo.last.label : null;
  List<EditHistoryEntry> get undoHistory => _history(_undo);
  List<EditHistoryEntry> get redoHistory => _history(_redo);

  List<EditHistoryEntry> _history(List<_HistoryEntry> entries) =>
      List.unmodifiable([
        for (final (index, entry) in entries.reversed.indexed)
          EditHistoryEntry(label: entry.label, steps: index + 1),
      ]);

  void execute(
    List<EcadCommand> commands, {
    String label = '',
    String Function()? renderLabel,
    int? expectedRevision,
    void Function(EcadProject)? validateCandidate,
    WireNumberApproval? wireApproval,
    WireNumberTransfer? cutNumbers,
    WireNumberTransfer? pasteNumbers,
    BlockTextConfirmation? confirmBlockText,
  }) {
    for (final _ in _executeSteps(
      commands,
      label: label,
      renderLabel: renderLabel,
      expectedRevision: expectedRevision,
      validateCandidate: validateCandidate,
      wireApproval: wireApproval,
      cutNumbers: cutNumbers,
      pasteNumbers: pasteNumbers,
      confirmBlockText: confirmBlockText,
    )) {}
  }

  Iterable<void> _executeSteps(
    List<EcadCommand> commands, {
    String label = '',
    String Function()? renderLabel,
    int? expectedRevision,
    void Function(EcadProject)? validateCandidate,
    WireNumberApproval? wireApproval,
    WireNumberTransfer? cutNumbers,
    WireNumberTransfer? pasteNumbers,
    BlockTextConfirmation? confirmBlockText,
    List<BlockTextEffect>? previewEffects,
    bool cooperative = false,
  }) sync* {
    if (readOnly) requireValidProject(_project);
    requireRevision(_project, expectedRevision);
    final source = _project;
    if (commands.any((c) => c is BlockOperation)) {
      if (commands.length != 1) throw invalidBlock;
      commands = expandBlock(_project, commands.single as BlockOperation);
    }
    if (commands.isEmpty || commands.length > ProjectLimits.maxCommands) {
      throw const EcadException(
        Msg.aTransactionRequires11000Commands,
        code: 'invalid_command',
      );
    }
    final currentLabel = renderLabel?.call() ?? label;
    if (currentLabel.length > 200 || currentLabel.contains('\u0000')) {
      throw const EcadException(
        Msg.transactionLabelExceedsTheFormatLimits,
        code: 'invalid_command',
      );
    }
    final prepared = _blockPreviews[commands];
    if (prepared != null) {
      if (!identical(prepared.source, _project)) throw staleBlock;
      final candidate = prepared.result;
      for (final effect in prepared.effects) {
        _requireApproval(effect._forProject(source), confirmBlockText);
      }
      validateCandidate?.call(candidate);
      if (!identical(source, _project)) throw staleBlock;
      if (candidate.revision == _project.revision) return;
      _commit(
        candidate,
        renderLabel ?? _HistoryEntry.fixedLabel(label),
        false,
        null,
      );
      return;
    }
    if (commands case [final ComponentOperation operation]) {
      if (operation.projectId != _project.id) {
        throw const EcadException(
          Msg.componentEditInvalid,
          code: 'invalid_command',
        );
      }
      requireRevision(_project, operation.baseRevision);
      commands = expandComponentOperation(_project, operation);
    }
    final draft = _Draft(_project, batch: commands.length > 1);
    for (final command in commands) {
      draft.apply(command, _index);
      if (cooperative) yield null;
    }
    final propertyOnly = commands.every((c) => c is PropertyEdit);
    final fieldsOnly = commands.every((c) => c is SetProjectDocumentFields);
    final local =
        !cooperative &&
        (draft.numbersOnly ||
            fieldsOnly ||
            switch (commands) {
              [UpdateSheet(:final sheet)] =>
                _project
                        .sheetById(sheet.id)
                        ?.sameDrawingAndMetadata(
                          sheet,
                          allowBlockMotion: true,
                        ) ==
                    true,
              _ => commands.every(isSchematicEdit),
            });
    var textEdit = _textEdit(_project, commands);
    final append = switch (commands) {
      [final AddSheet command] => _emptySheet(command),
      _ => false,
    };
    var candidate =
        draft.renumbered ??
        _preparedResult(_project, commands) ??
        draft.build(
          _project.revision + 1,
          local: local || append,
          textOnly: textEdit != null,
          propertyOnly: propertyOnly,
        );
    if (!local && !propertyOnly && source.blockDefinitions.isNotEmpty) {
      for (final part in _recordTextEdits(source, candidate)) {
        if (part != null) {
          if (!identical(candidate, part)) textEdit = null;
          candidate = part;
        } else if (cooperative) {
          yield null;
        }
      }
    }
    if (_project.sameContent(candidate)) {
      validateCandidate?.call(_project);
      return;
    }
    _checkRevisionLimit(1);
    final wireEdit = _wireEdit(_project, commands);
    final sameEnds = wireEdit != _WireEdit.other;
    final follow =
        !sameEnds &&
        !propertyOnly &&
        !draft.numbersOnly &&
        !fieldsOnly &&
        !append &&
        textEdit == null &&
        (_project.wireNumbers != null || draft.numberPastedWires) &&
        identical(candidate.wireNumbers, _project.wireNumbers);
    if (follow)
      candidate = EcadProject.sheetRevision(
        candidate,
        candidate.revision,
        wireNumbers: null,
      );
    final delta =
        local && !draft.numbersOnly || propertyOnly && _schematic != null
            ? SchematicDelta(_index(), _project, candidate)
            : null;
    if (sameEnds || draft.numbersOnly) {
      ProjectResolver(candidate).reuseWiringSites(_project);
    }
    if (cooperative) {
      yield* validateProjectStructure(candidate);
    } else if (!draft.numbersOnly) {
      requireValidEdit(
        candidate,
        delta,
        propertySource: propertyOnly ? _project : null,
        textOnly: textEdit,
        append: append ? _index() : null,
      );
    }
    for (final edit in commands) {
      final id = switch (edit) {
        AddHarness(:final harness) ||
        UpdateHarness(:final harness) => harness.id,
        _ => null,
      };
      if (id == null) continue;
      final h = candidate.harnessById(id);
      if (h == null) continue;
      final index = HarnessIndex(candidate);
      final previous = _project.harnessById(id);
      for (final w in h.wires) {
        final link = w.connection;
        if (index.resolve(w) == null &&
            previous?.wires.any(
                  (old) =>
                      old.wireId == w.wireId &&
                      old.connection.joins(link.from, link.to),
                ) !=
                true) {
          throw EcadException(
            Msg.staleHarnessWire(h.name, w.wireId),
            code: 'stale_harness_wire',
          );
        }
      }
      yield null;
    }
    if (sameEnds && candidate.wireNumbers != null) {
      WireNumbering(candidate).reuseWireProperties(_project);
    }
    WireNumberReview? pending;
    if (follow) {
      try {
        candidate = followWireNumbers(
          _project,
          candidate,
          edit:
              delta != null && delta.changed.length == 1
                  ? (delta.previous.single, delta.changed.single)
                  : null,
          splits: {
            for (final split in draft.wireSplits)
              split.original.id: [split.first.id, split.second.id],
            for (final cut in draft.cornerCuts)
              cut.original.id: cut.branches.map((w) => w.id).toList(),
          },
          approval: wireApproval,
          cut: cutNumbers,
          paste: pasteNumbers,
        );
      } on WireNumberReview catch (review) {
        pending = review;
      }
    }
    if (append || textEdit != null)
      reusePrintedReports(_project, candidate, textEdit);
    if (!local && !propertyOnly && textEdit == null) {
      _checkAssignedNumbers(_project, candidate);
      for (final page in append ? [candidate.pages.last] : candidate.pages) {
        if (page.locked && _project.sheetById(page.id)?.locked != true) {
          PrintedDocument(candidate).sheet(page).requireIssuable();
        }
      }
    }
    if (cooperative &&
        _project.pages.any((s) => s.locked && s.harnessId != null)) {
      yield* HarnessIndex(_project).prepare();
      yield* HarnessIndex(candidate).prepare();
    }
    final captions =
        propertyOnly ? CaptionChanges(_project, candidate, commands) : null;
    final captionReaders = captions?.lockedReaders();
    if (pending == null)
      _protectLockedSheets(
        _project,
        candidate,
        delta: delta,
        captionReaders: captionReaders,
        readers:
            append
                ? _index().appendReaders
                : textEdit == null
                ? null
                : _index().componentTextReaders(
                  _project,
                  candidate,
                  textEdit.id,
                ),
        bindings:
            append
                ? const {'project.sheetCount', 'page.count', 'sheet.next'}
                : null,
        unlock: switch (commands) {
          [SetSheetLocked(locked: false)] => true,
          _ => false,
        },
      );
    if (!local &&
        !propertyOnly &&
        !append &&
        textEdit == null &&
        (!_project.electricalLinks.isEmpty ||
            !candidate.electricalLinks.isEmpty)) {
      late final oldLinks = LinkIndex(_project);
      late final newLinks = LinkIndex(candidate);
      for (final page in _project.pages) {
        if (!page.locked) continue;
        for (final device in page.devices) {
          if (device.mode != OccurrenceMode.wiring) continue;
          for (final id in boundTerminals(device)) {
            if (!oldLinks.sameConnection(newLinks, device.componentId, id)) {
              throw const EcadException(
                Msg.lockedSheetEdit,
                code: 'locked_sheet',
              );
            }
          }
        }
      }
      requireCompatibleLinks(_project, candidate);
    }
    if (cooperative) {
      yield* prepareProjectFileSize(candidate);
    } else {
      requireProjectFileSize(candidate);
    }
    SchematicConnections.validateCopies(candidate, commands);
    if (commands case [UpdateSheet(:final sheet)]) {
      reuseDrawingChecks(_project, candidate, sheet.id);
    }
    validateCandidate?.call(candidate);
    if (!propertyOnly && wireEdit != _WireEdit.properties && !draft.numbersOnly)
      yield* checkSchematicChanges(
        _project,
        candidate,
        commands,
        draft.cornerCuts,
        draft.wireSplits,
        draft.renamedPorts,
        draft.explicitWires,
        draft.junction,
        sameWireEnds: sameEnds,
        delta: delta,
        cooperative: cooperative,
      );
    if (!identical(source, _project)) throw staleBlock;
    if (pending != null) throw pending;
    yield* _checkBlockEffects(
      source,
      candidate,
      previewEffects?.add ??
          (effect) => _requireApproval(effect, confirmBlockText),
      captions: captions,
      local: local ? delta : null,
    );
    if (!identical(source, _project)) throw staleBlock;
    // Nothing observable changes until every command and the final graph pass.
    _commit(
      candidate,
      renderLabel ?? _HistoryEntry.fixedLabel(label),
      local || propertyOnly,
      delta,
      captionReaders: captionReaders,
      keepIndex: draft.numbersOnly || textEdit != null,
    );
  }

  void _commit(
    EcadProject candidate,
    String Function() renderLabel,
    bool local,
    SchematicDelta? delta, {
    bool keepIndex = false,
    Map<Sheet, Set<String>>? captionReaders,
  }) {
    _undo.add(_HistoryEntry(_project, renderLabel, local, captionReaders));
    if (_undo.length > historyLimit) _undo.removeAt(0);
    _redo.clear();
    if (delta == null) {
      if (!keepIndex) _schematic = null;
    } else {
      delta.commit();
    }
    if (_maintainIndex) PropertyIndex.commit(_project, candidate);
    _project = candidate;
  }

  bool undo({BlockTextConfirmation? confirmBlockText}) {
    if (!canUndo) return false;
    return undoSteps(1, confirmBlockText: confirmBlockText);
  }

  bool redo({BlockTextConfirmation? confirmBlockText}) {
    if (!canRedo) return false;
    return redoSteps(1, confirmBlockText: confirmBlockText);
  }

  bool undoSteps(
    int count, {
    int? expectedRevision,
    BlockTextConfirmation? confirmBlockText,
  }) => _moveHistory(_undo, _redo, count, expectedRevision, confirmBlockText);

  bool redoSteps(
    int count, {
    int? expectedRevision,
    BlockTextConfirmation? confirmBlockText,
  }) => _moveHistory(_redo, _undo, count, expectedRevision, confirmBlockText);

  bool _moveHistory(
    List<_HistoryEntry> source,
    List<_HistoryEntry> destination,
    int count,
    int? expectedRevision,
    BlockTextConfirmation? confirmBlockText,
  ) {
    requireRevision(_project, expectedRevision);
    if (count < 1 || count > source.length) {
      throw const EcadException(
        Msg.historyStepCountMustBePositiveAnd,
        code: 'invalid_history_count',
      );
    }
    _checkRevisionLimit(count);
    final revision = _project.revision + count;
    final boundary = source.length - count;
    final candidate = historyRevision(source[boundary].project, revision);
    // A longer revision can push an otherwise unchanged snapshot over the limit.
    requireProjectFileSize(candidate);
    final current = _project;
    for (final _ in _checkBlockEffects(
      current,
      candidate,
      (effect) => _requireApproval(effect, confirmBlockText),
    )) {}
    if (!identical(current, _project)) throw staleBlock;
    final moved = <_HistoryEntry>[];
    var previous = _project;
    var historyIndex = _schematic;
    for (var index = source.length - 1; index >= boundary; index--) {
      final entry = source[index];
      if (!entry.local) historyIndex = null;
      // A jump may cross an unlock, an edit and a new lock on the same sheet.
      _protectLockedSheets(
        previous,
        entry.project,
        history: true,
        captionReaders: entry.captionReaders,
        delta:
            historyIndex == null
                ? null
                : SchematicDelta(historyIndex, previous, entry.project),
      );
      moved.add(
        _HistoryEntry(
          previous,
          entry.renderLabel,
          entry.local,
          entry.captionReaders,
        ),
      );
      previous = entry.project;
    }
    // A rejected jump must leave both stacks intact.
    source.removeRange(boundary, source.length);
    destination.addAll(moved);
    if (moved.every((entry) => entry.propertyOnly)) {
      requireValidEdit(candidate, null, propertySource: _project);
    }
    final index = _schematic;
    if (index != null && moved.every((entry) => entry.local)) {
      SchematicDelta(index, _project, candidate).commit();
    } else {
      _schematic = null;
    }
    if (_maintainIndex) PropertyIndex.commit(_project, candidate);
    _project = candidate;
    return true;
  }

  void _checkRevisionLimit(int count) {
    if (count > ProjectLimits.maxRevision - _project.revision) {
      throw const EcadException(
        Msg.projectRevisionLimitReached,
        code: 'limit_exceeded',
      );
    }
  }
}

/// The working copy of one transaction. Commands edit it in place, so a batch
/// of small edits copies each touched collection once rather than per command.
class _Draft {
  _Draft(this._project, {required this.batch}) : _pages = [..._project.pages] {
    for (final (index, sheet) in _pages.indexed) {
      _pageIndex.putIfAbsent(sheet.id, () => index);
    }
  }

  final EcadProject _project;
  final bool batch;
  String? _name;
  String? _description;
  final _removedArticles = <String>{};
  _Items<Article>? _changedArticles;
  _Items<Article> get _articles =>
      _changedArticles ??= _Items(_project.articles, (v) => v.id);
  late final _components = _Items(_project.components, (v) => v.id);
  late final _links = _Items(_project.continuationLinks, (v) => v.id);
  late final _bridges = _project.electricalLinks.bridges.toList();
  late final _pairs = _project.electricalLinks.pairs.toList();
  late final _harnesses = _Items(_project.harnesses, (h) => h.id);
  late final _strips = _Items(_project.terminalStrips, (v) => v.id);
  late final _layouts = _Items(_project.mountingLayouts, (v) => v.id);
  late final _blocks = _project.blockDefinitions.toList();
  late final _symbols = _project.customSymbols.toList();
  late final _profiles = _Items(_project.sheetProfiles, (v) => v.id);
  late final _sheetTemplates = _Items(_project.sheetTemplates, (v) => v.id);
  late final _frameTemplates = _Items(_project.frameTemplates, (v) => v.id);
  String? _documentLanguage;
  WiringPriority? _wiringPriority;
  String? _continuationFormat;
  DesignationProfile? _designationProfile;
  late PropertyBook _book = _project.propertyBook;
  bool _componentValuesChanged = false;
  ReferenceSettings? _referenceSettings;
  bool _referenceOverrides = false;
  FrameChoice? _defaultFrame;
  Map<String, String>? _documentFields;
  final List<Sheet> _pages;
  List<SheetSection>? _sections;
  String? _pageSeparator;
  final cornerCuts = <CornerCut>[];
  final wireSplits = <WireSplit>[];
  final explicitWires = <String, Wire>{};
  final renamedPorts = <String, Map<String, String>>{};
  JunctionResult? junction;
  EcadProject? renumbered;
  bool numbersOnly = false;
  bool numberPastedWires = false;

  // A repeated sheet ID addresses its first sheet until validation rejects it.
  final _pageIndex = <String, int>{};
  final _edited = <int, _SheetDraft>{};

  EcadProject build(
    int revision, {
    required bool local,
    bool propertyOnly = false,
    bool textOnly = false,
  }) {
    if (textOnly) {
      return EcadProject.sheetRevision(
        _project,
        revision,
        components: _components.toList(),
      );
    }
    if (local && _documentFields != null) {
      return EcadProject.sheetRevision(
        _project,
        revision,
        documentFields: _documentFields,
      );
    }
    final pages = [
      for (final (index, sheet) in _pages.indexed)
        _edited[index]?.build() ?? sheet,
    ];
    if (propertyOnly)
      return EcadProject.sheetRevision(
        _project,
        revision,
        pages: _edited.isEmpty ? null : pages,
        propertyBook: _book,
        components: _componentValuesChanged ? _components.toList() : null,
        articles: _changedArticles?.toList(),
      );
    if (local)
      return EcadProject.sheetRevision(
        _project,
        revision,
        pages: pages,
        referenceSettings: _referenceSettings,
        components: _referenceOverrides ? _components.toList() : null,
      );
    final result = _project.copyWith(
      name: _name,
      sections: _sections,
      pageSeparator: _pageSeparator,
      blockDefinitions: _blocks,
      customSymbols: _symbols,
      sheetProfiles: _profiles.toList(),
      sheetTemplates: _sheetTemplates.toList(),
      frameTemplates: _frameTemplates.toList(),
      defaultFrame: _defaultFrame,
      documentLanguage: _documentLanguage,
      wiringPriority: _wiringPriority,
      continuationFormat: _continuationFormat,
      designationProfile: _designationProfile,
      propertyBook: _book,
      referenceSettings: _referenceSettings,
      documentFields: _documentFields,
      description: _description,
      articles: _changedArticles?.toList(),
      components: _components.toList(),
      continuationLinks: _links.toList(),
      electricalLinks:
          _bridges.isEmpty && _pairs.isEmpty
              ? const ElectricalLinks.empty()
              : ElectricalLinks(bridges: _bridges, pairs: _pairs),
      harnesses: _harnesses.toList(),
      terminalStrips: _strips.toList(),
      mountingLayouts: _layouts.toList(),
      revision: revision,
      pages: pages,
    );
    return _removedArticles.isEmpty
        ? result
        : result.resolveDeletedBlockArticles(_removedArticles);
  }

  _SheetDraft _sheet(String id) {
    final index = _pageIndex[id];
    if (index == null) {
      throw missingSheet(id);
    }
    return _edited[index] ??= _SheetDraft(_pages[index], cornerCuts, batch);
  }

  bool _ownersChanged = false;

  void apply(EcadCommand command, SchematicIndex Function() index) {
    if (command is! SetPropertyBook) _ownersChanged = true;
    switch (command) {
      case BlockOperation():
        throw invalidBlock;
      case DefineBlock(:final definition, :final basedOn):
        final active = {for (final d in _blocks) d.variantId: d};
        final local = active[definition.variantId];
        final installed =
            _blocks
                .where((d) => d.revisionKey == definition.revisionKey)
                .firstOrNull;
        if (installed != null) {
          BlockTransferIndex.match(definition, installed);
          if (command.historical &&
              active[installed.variantId]?.revisionId != basedOn) {
            throw staleBlock;
          }
          break;
        }
        if (local?.revisionId != basedOn) {
          if (basedOn != null) throw staleBlock;
          throw EcadException(
            Msg.blockNameConflict(definition.name),
            code: 'block_name_conflict',
          );
        }
        if (local != null && local.familyId != definition.familyId)
          throw invalidBlock;
        if (command.historical) {
          if (local == null) throw staleBlock;
          _blocks.insert(_blocks.indexOf(local), definition);
          break;
        }
        if (active.values.any(
          (d) =>
              d.variantId != definition.variantId &&
              d.nameKey == definition.nameKey,
        ))
          throw EcadException(
            Msg.blockNameConflict(definition.name),
            code: 'block_name_conflict',
          );
        _blocks.add(definition);
      case LinkBlock(:final instance):
        final page = _sheet(command.sheetId);
        page.blocks.add(instance);
      case DetachBlock(:final instanceId):
        final links = _sheet(command.sheetId).blocks;
        final i = links.indexWhere((b) => b.id == instanceId);
        if (i < 0) throw invalidBlock;
        links.removeAt(i);
      case DeleteBlock(:final variantId, :final detach):
        final revisions = {
          for (final d in _blocks)
            if (d.variantId == variantId) d.revisionId,
        };
        if (revisions.isEmpty) throw invalidBlock;
        _flushSheets();
        final affected = <String>[];
        for (final (i, page) in _pages.indexed) {
          final keep =
              page.blocks
                  .where((b) => !revisions.contains(b.revisionId))
                  .toList();
          if (keep.length == page.blocks.length) continue;
          affected.add(page.number);
          if (detach) _pages[i] = page.copyWith(blocks: keep);
        }
        if (!detach && affected.isNotEmpty)
          throw EcadException(
            Msg.blockInUse(affected.join(', ')),
            code: 'block_in_use',
          );
        _blocks.removeWhere((d) => revisions.contains(d.revisionId));
      case InstallSymbol(:final symbol, :final conflict):
        final byKey = _symbols.indexWhere((s) => s.key == symbol.key);
        final byName = _symbols.indexWhere(
          (s) => s.name.toLowerCase() == symbol.name.toLowerCase(),
        );
        if (byKey >= 0 && byName >= 0 && byKey != byName)
          throw EcadException(
            Msg.symbolNameTaken(symbol.name),
            code: 'symbol_conflict',
          );
        final i = byKey >= 0 ? byKey : byName;
        if (i < 0) {
          _symbols.add(symbol);
        } else if (!symbol.same(_symbols[i])) {
          switch (conflict) {
            case null:
              throw EcadException(
                Msg.symbolNameTaken(symbol.name),
                code: 'symbol_conflict',
              );
            case LibraryConflict.keep:
              break;
            case LibraryConflict.replace:
              _symbols[i] = symbol.copyWith(key: _symbols[i].key);
          }
        }
      case MoveSymbolLibrary(:final library, :final index):
        final groups = symbolLibraries(_symbols);
        final entries = groups.remove(library);
        if (entries == null || index < 0 || index > groups.length)
          throw invalidPackage;
        final sorted = groups.values.toList()..insert(index, entries);
        _symbols
          ..clear()
          ..addAll(sorted.expand((group) => group));
      case RemoveSymbol(:final key) || MoveSymbol(:final key):
        final i = _symbols.indexWhere((s) => s.key == key);
        if (i < 0)
          throw EcadException(Msg.missingId(key), code: 'missing_symbol');
        if (command case MoveSymbol(:final index)) {
          final groups = symbolLibraries(_symbols);
          final group = groups[_symbols[i].library]!;
          if (index < 0 || index >= group.length) throw invalidPackage;
          group.remove(_symbols[i]);
          group.insert(index, _symbols[i]);
          _symbols
            ..clear()
            ..addAll(groups.values.expand((items) => items));
        } else {
          _symbols.removeAt(i);
        }
      case DefineSheetProfile():
        final profile = command.profile;
        if (_profiles.contains(profile.id)) {
          _replace(_profiles, profile, profile.id);
        } else {
          _add(_profiles, profile, profile.id);
        }
      case DeleteSheetProfile():
        _remove(_profiles, command.profileId);
        _flushSheets();
        for (final (i, sheet) in _pages.indexed) {
          if (sheet.profileId == command.profileId)
            _pages[i] = sheet.copyWith(profileId: '');
        }
      case AssignSheetProfile():
        _sheet(command.sheetId).profileId = command.profileId;
      case AddSheetTemplate():
        _add(_sheetTemplates, command.template, command.template.id);
      case DeleteSheetTemplate():
        _remove(_sheetTemplates, command.templateId);
      case AddFrameTemplate():
        _add(_frameTemplates, command.template, command.template.id);
      case UpdateFrameTemplate():
        _replace(_frameTemplates, command.template, command.template.id);
      case DeleteFrameTemplate():
        _remove(_frameTemplates, command.templateId);
      case SetDocumentLanguage():
        _documentLanguage = command.language;
      case SetProjectFrame():
        _defaultFrame = command.choice;
      case SetProjectDocumentFields():
        _documentFields = command.fields;
      case SetSheetFrame():
        _sheet(command.sheetId).frame = command.choice;
      case SetSheetDocumentFields():
        _sheet(command.sheetId).documentFields = command.fields;
      case ApplyStructureSuggestions():
        final draft = build(_project.revision, local: false);
        final page =
            draft.sheetById(command.sheetId) ??
            (throw missingSheet(command.sheetId));
        for (final row in structureSuggestions(
          draft,
          page,
          choices: command.choices,
        )) {
          if (row.conflict)
            throw const EcadException(
              Msg.structureAreaConflict,
              code: 'structure_area_conflict',
            );
          if (row.changed)
            _replace(
              _components,
              row.component.copyWith(reference: row.next),
              row.component.id,
            );
        }
      case StructureBranchEdit():
        _renameStructureBranch(command);
      case AddTerminalBridge():
        _bridges.add(command.bridge);
      case RemoveTerminalBridge():
        final bridge = command.bridge;
        final at = _bridges.indexWhere(
          (b) => b.other(bridge.a) == bridge.b && b.kind == bridge.kind,
        );
        if (at < 0)
          throw const EcadException(
            Msg.invalidBridgeEnds,
            code: 'missing_bridge',
          );
        _bridges.removeAt(at);
      case BypassBridgeMember():
        final end = command.end;
        final edges = _bridges.where((b) => b.other(end) != null).toList();
        if (edges.length != 2 || edges.first.kind != edges.last.kind)
          throw const EcadException(
            Msg.invalidBypass,
            code: 'invalid_bridge_bypass',
          );
        _bridges.removeWhere((b) => b.other(end) != null);
        _bridges.add(
          TerminalBridge(
            edges.first.other(end)!,
            edges.last.other(end)!,
            kind: edges.first.kind,
          ),
        );
      case PairConnectors():
        final pair = command.pair;
        if (_pairs.any(
          (p) => p.plugId == pair.plugId && p.socketId == pair.socketId,
        ))
          break;
        _pairs.removeWhere(
          (p) => p.other(pair.plugId) != null || p.other(pair.socketId) != null,
        );
        _pairs.add(pair);
      case UnpairConnector():
        final component = _components.last(command.componentId);
        final kind = component == null ? null : Connector.of(component)?.kind;
        if (kind != DeviceKind.plugM && kind != DeviceKind.plugF)
          throw const EcadException(
            Msg.invalidConnector,
            code: 'invalid_connector',
          );
        _pairs.removeWhere((p) => p.other(command.componentId) != null);
      case AddHarness():
        _add(_harnesses, command.harness, command.harness.id);
      case UpdateHarness():
        _replace(_harnesses, command.harness, command.harness.id);
      case DeleteHarness():
        if (_pages.any((p) => p.harnessId == command.harnessId))
          throw const EcadException(
            Msg.harnessRemoveBoard,
            code: 'harness_in_use',
          );
        _remove(_harnesses, command.harnessId);
      case AddTerminalStrip():
        _add(_strips, command.strip, command.strip.id);
      case UpdateTerminalStrip():
        _replace(_strips, command.strip, command.strip.id);
      case ArrangeTerminals():
        const invalid = EcadException(
          Msg.invalidStripTarget,
          code: 'invalid_command',
        );
        if (batch ||
            command.projectId != _project.id ||
            command.assignments.isEmpty ||
            command.assignments.length > ProjectLimits.maxComponents)
          throw invalid;
        requireRevision(_project, command.baseRevision);
        final assigned = <String>{};
        for (final a in command.assignments) {
          final c = _components.last(a.componentId);
          final t = c?.terminal;
          if (c == null ||
              t == null ||
              t.stripId != command.stripId ||
              !assigned.add(c.id))
            throw invalid;
          _replace(
            _components,
            c.copyWith(terminal: t.copyWith(number: a.number, order: a.order)),
            c.id,
          );
        }
      case AddArticle():
        _add(_articles, command.article, command.article.id);
      case AddArticles():
        for (final article in command.articles) {
          _add(_articles, article, article.id);
        }
      case UpdateArticle():
        final previous = _articles.last(command.article.id);
        if (previous != null &&
            previous.unit != command.article.unit &&
            _components.toList().any((c) => c.articleId == previous.id)) {
          throw const EcadException(
            Msg.theUnitOfAUsedArticleCannot,
            code: 'article_unit_in_use',
          );
        }
        _replace(_articles, command.article, command.article.id);
      case DeleteArticle():
        _remove(_articles, command.articleId);
        _removedArticles.add(command.articleId);
      case AddComponent():
        _add(_components, command.component, command.component.id);
      case SetPropertyBook():
        final next = command.book;
        // A unit-group change must not reinterpret a stored quantity.
        final changed = {
          for (final spec in _book.specs.values)
            if (next.specs[spec.id] == null ||
                !spec.compatible(next.specs[spec.id]!) ||
                spec.precision != next.specs[spec.id]!.precision ||
                spec.unit != next.specs[spec.id]!.unit ||
                spec.local != next.specs[spec.id]!.local)
              spec.id,
        };
        if (changed.isNotEmpty) {
          final uses = PropertyIndex(
            _ownersChanged ? build(_project.revision, local: false) : _project,
          );
          for (final id in changed) {
            uses.validateChange(_book.specs[id]!, next.specs[id]);
          }
        }
        _book = next;
      case WriteProperty():
        final target = command.target;
        final spec = _book.specs[command.propertyId];
        if (spec == null ||
            !spec.allows(target.scope) ||
            (target.scope == PropertyScope.occurrence) !=
                (target.sheetId != null) ||
            command.value != null && !spec.accepts(command.value!))
          throw invalidProperty;
        PropertyBag write(PropertyBag bag) => bag.set(spec.id, command.value);
        final id = target.objectId;
        switch (target.scope) {
          case PropertyScope.component:
            final item = _components.last(id) ?? (throw restrictedProperty);
            _componentValuesChanged = true;
            _replace(
              _components,
              item.copyWith(properties: write(item.properties)),
              id,
            );
          case PropertyScope.article:
            final item = _articles.last(id) ?? (throw restrictedProperty);
            _replace(
              _articles,
              item.copyWith(properties: write(item.properties)),
              id,
            );
          case PropertyScope.occurrence:
            final devices = _sheet(target.sheetId!).devices;
            final item = devices.last(id) ?? (throw restrictedProperty);
            _replace(
              devices,
              item.copyWith(properties: write(item.properties)),
              id,
            );
        }
      case SetCaptionOverride():
        if (!_book.validLayout(command.layout)) throw invalidCaption;
        final devices = _sheet(command.sheetId).devices;
        final item =
            devices.last(command.deviceId) ?? (throw restrictedProperty);
        _replace(
          devices,
          item.copyWith(captionOverride: command.layout),
          item.id,
        );
      case SetDesignationProfile():
        _designationProfile = command.profile;
      case NumberPastedWires():
        if (!batch)
          throw const EcadException(
            Msg.invalidNumberingTarget,
            code: 'invalid_command',
          );
        numberPastedWires = true;
      case RenumberWires() ||
          EndWireMove() ||
          SetWireNumberVisibility() ||
          MoveWireNumber() ||
          ClearWireNumbers():
        if (batch)
          throw const EcadException(
            Msg.invalidNumberingTarget,
            code: 'invalid_command',
          );
        renumbered = WireNumbering(_project).apply(command);
        numbersOnly = true;
      case RenumberDevices():
        // Other edits could take a number reserved in the preview.
        if (batch || command.projectId != _project.id) {
          throw const EcadException(
            Msg.invalidNumberingTarget,
            code: 'invalid_command',
          );
        }
        requireRevision(_project, command.baseRevision);
        renumbered = DeviceNumberingPreview.resolve(_project, command);
      case UpdateComponent():
        _replace(_components, command.component, command.component.id);
      case ComponentOperation():
        throw const EcadException(
          Msg.componentEditInvalid,
          code: 'invalid_command',
        );
      case DeleteComponent():
        _bridges.removeWhere((b) => b.touches(command.componentId));
        _pairs.removeWhere((p) => p.other(command.componentId) != null);
        _remove(_components, command.componentId);
      case SetWiringPriority():
        _wiringPriority = command.priority;
      case SetContinuationFormat():
        _continuationFormat = command.format;
      case AddContinuationLink():
        _add(_links, command.link, command.link.id);
      case UpdateContinuationLink():
        _replace(_links, command.link, command.link.id);
      case DeleteContinuationLink():
        _remove(_links, command.linkId);
      case AddMountingLayout():
        _add(_layouts, command.layout, command.layout.id);
      case UpdateMountingLayout():
        final id = command.layout.id;
        final previous = _layouts.last(id);
        if (previous == null) {
          throw EcadException(Msg.missingId(id), code: 'missing_reference');
        }
        final layout = command.resolve(previous);
        _layouts.update([id], (_) => layout);
      case DeleteMountingLayout():
        _remove(_layouts, command.layoutId);
      case InsertJunction():
        if (junction != null) {
          throw const EcadException(
            Msg.invalidJunction,
            code: 'invalid_junction',
          );
        }
        final sheet = _sheet(command.sheetId).build();
        final placement = JunctionPlacement(
          _project,
          command.sheetId,
          command.corner,
          // A batch can move an endpoint between sheets before cutting.
          networkOn:
              batch
                  ? null
                  : (project, sheet) => index().networkOn(project, sheet),
        );
        final result = placement.apply(sheet, command);
        junction = result;
        wireSplits.addAll(result.splits);
        _pages[_pageIndex[command.sheetId]!] = result.sheet;
        _edited.remove(_pageIndex[command.sheetId]);
      case AddConnectionCorner():
        final draft = _sheet(command.sheetId);
        final original = draft.build();
        if (command.corner.kind != JunctionKind.corner &&
            _project.sheetById(command.sheetId) != null &&
            JunctionPlacement(
              _project,
              command.sheetId,
              command.corner,
            ).intersects) {
          throw const EcadException(
            Msg.invalidJunction,
            code: 'invalid_junction',
          );
        }
        _add(draft.corners, command.corner, command.corner.id);
        draft.insertCorner(original, command.corner, command.splitWireId);
      case UpdateConnectionCorner():
        _sheet(
          command.sheetId,
        ).changeCorner(command.corner, command.splitWireId);
      case DeleteConnectionCorner():
        _remove(_sheet(command.sheetId).corners, command.cornerId);
        _sheet(command.sheetId).deleteAttached(command.cornerId);
      case AddContinuationMarker():
        _add(
          _sheet(command.sheetId).markers,
          command.marker,
          command.marker.id,
        );
      case UpdateContinuationMarker():
        _sheet(command.sheetId).changeMarker(command.marker);
      case DeleteContinuationMarker():
        _remove(_sheet(command.sheetId).markers, command.markerId);
        _sheet(command.sheetId).deleteAttached(command.markerId);
      case SetProjectDescription():
        _description = command.description;
      case UpdateWire():
        _sheet(command.sheetId).updateWire(command.wire);
        explicitWires[command.wire.id] = command.wire;
      case UpdateSheet():
        final original = _sheet(command.sheet.id).build();
        _pages[_pageIndex[command.sheet.id]!] = applyCornerChanges(
          original,
          command.sheet,
          (id) => command.splitWireIds[id]!,
          cornerCuts,
          deferCrossings: batch,
        );
        _edited.remove(_pageIndex[command.sheet.id]);
      case SetSheetLocked():
        _sheet(command.sheetId).locked = command.locked;
      case DeleteSheet():
        _sheet(command.sheetId);
        _flushSheets();
        _pages.removeAt(_pageIndex[command.sheetId]!);
        _reindexSheets();
      case ArrangeSheets():
        _sections = command.sections;
        _pageSeparator = command.separator;
        apply(ReorderSheets([for (final row in command.order) row.id]), index);
        for (final (i, row) in command.order.indexed) {
          final page = _pages[i];
          if (page.sectionId != row.sectionId || page.number != row.number) {
            _pages[i] = page.copyWith(
              sectionId: row.sectionId,
              number: row.number,
            );
          }
        }
      case ReorderSheets():
        if (command.ids.length != _pages.length ||
            command.ids.toSet().length != _pages.length ||
            command.ids.any((id) => !_pageIndex.containsKey(id))) {
          throw const EcadException(
            Msg.reorderRequiresEachSheetIdExactlyOnce,
            code: 'invalid_command',
          );
        }
        _flushSheets();
        final ordered = [for (final id in command.ids) _pages[_pageIndex[id]!]];
        _pages.clear();
        _pages.addAll(ordered);
        _reindexSheets();

      case RenameProject():
        _name = command.name;
      case AddSheet():
        if (_pages.length >= ProjectLimits.maxPages) {
          throw const EcadException(
            Msg.sheetLimitReached,
            code: 'limit_exceeded',
          );
        }
        for (final article in command.articles) {
          _add(_articles, article, article.id);
        }
        _bridges.addAll(command.electricalLinks.bridges);
        _pairs.addAll(command.electricalLinks.pairs);
        for (final strip in command.terminalStrips) {
          _add(_strips, strip, strip.id);
        }
        for (final component in command.components) {
          _add(_components, component, component.id);
        }
        for (final link in command.continuationLinks) {
          _add(_links, link, link.id);
        }
        _pageIndex.putIfAbsent(command.sheet.id, () => _pages.length);
        _pages.add(command.sheet);
      case MoveIntoWire():
        // Other edits in the batch could change the route covered by consent.
        if (batch) {
          throw const EcadException(
            Msg.wireCutSeparate,
            code: 'invalid_command',
          );
        }
        requireRevision(_project, command.target.revision);
        final insertion = WireInsertion.applyMove(_project, command);
        wireSplits.add(insertion.split);
        _pages[_pageIndex[command.target.sheetId]!] = insertion.sheet;
      case InsertIntoWire():
        final draft = _sheet(command.sheetId);
        if (draft.devices.contains(command.device.id)) {
          throw const EcadException(
            Msg.theDeviceAlreadyExistsOnThisSheet,
            code: 'duplicate_id',
          );
        }
        final insertion = WireInsertion(draft.build()).apply(command);
        wireSplits.add(insertion.split);
        _pages[_pageIndex[command.sheetId]!] = insertion.sheet;
        _edited.remove(_pageIndex[command.sheetId]);
      case AddDevice():
        final devices = _sheet(command.sheetId).devices;
        if (devices.contains(command.device.id)) {
          throw EcadException(
            Msg.deviceAlreadyExists(command.device.id),
            code: 'duplicate_id',
          );
        }
        devices.add(command.device);
      case MoveDevices():
        final sheet = _sheet(command.sheetId);
        final positions = command.positions;
        _requireDevices(sheet.devices, positions.keys);
        if (sheet.blocks.isNotEmpty ||
            !batch && sheet._sheet.graphics.any((g) => g.cableId != null) ||
            sheet.corners.toList().any((c) => c.kind == JunctionKind.tee)) {
          final original = sheet.build();
          final moved = moveSchematicSelection(
            original,
            positions,
            project: _project,
          );
          if (!batch)
            checkCornerCrossings(
              original,
              moved,
              changedCorners(original, moved),
            );
          final index = _pageIndex[command.sheetId]!;
          _pages[index] = moved;
          _edited.remove(index);
        } else {
          sheet.changeDevices(
            positions.keys,
            (device) => device.copyWith(position: positions[device.id]),
          );
        }
      case ReplaceSymbols():
        final sheet = _sheet(command.sheetId);
        _requireDevices(sheet.devices, command.ids);
        final changed = replaceSymbols(
          sheet.build(),
          command,
          renamedPorts,
          explicitWires,
        );
        _edited[_pageIndex[command.sheetId]!] = _SheetDraft(
          changed,
          cornerCuts,
          batch,
        );
      case MirrorDevices():
        final sheet = _sheet(command.sheetId);
        _requireDevices(sheet.devices, command.ids);
        final before = sheet.blocks.isEmpty ? null : sheet.build();
        sheet.changeDevices(
          command.ids,
          (d) => d.copyWith(mirrored: !d.mirrored),
        );
        if (before != null) {
          final selected = command.ids.toSet();
          final changed = moveLinkedGroups(before, sheet.build(), {
            for (final d in before.devices)
              if (selected.contains(d.id)) d.id: d.position,
          }, const SymbolTransform(mirrored: true));
          _edited[_pageIndex[command.sheetId]!] = _SheetDraft(
            changed,
            cornerCuts,
            batch,
          );
        }
      case UpdateDevice():
        _updateDevices(command.sheetId, [command.device]);
      case UpdateDevices():
        _updateDevices(command.sheetId, command.devices);
      case SetReferenceOverrides():
        final component = _components.last(command.componentId);
        if (component == null)
          throw EcadException(
            Msg.missingId(command.componentId),
            code: 'missing_component',
          );
        final model = component.electrical;
        if (model == null || model.functionById(command.functionId) == null) {
          throw EcadException(
            Msg.missingId(command.functionId),
            code: 'missing_function',
          );
        }
        _referenceOverrides = true;
        _replace(
          _components,
          component.copyWith(
            showReferences: command.componentText,
            automaticContactImages: command.automaticContactImages,
            electrical: model.copyWith(
              functions: [
                for (final f in model.functions)
                  f.id == command.functionId
                      ? f.copyWith(showReferences: command.functionText)
                      : f,
              ],
            ),
          ),
          component.id,
        );
      case SetReferenceSettings():
        _referenceSettings = command.settings;
      case SetMainFunction(:final sheetId, :final deviceId) ||
          SetPreferredOccurrence(:final sheetId, :final deviceId):
        final sheet = _sheet(sheetId);
        _requireDevices(sheet.devices, [deviceId]);
        final target = sheet.devices.last(deviceId)!;
        _setPreferred({
          target.componentId: target,
        }, promote: command is SetMainFunction);
      case DeleteDevices():
        final sheet = _sheet(command.sheetId);
        _requireDevices(sheet.devices, command.ids);
        sheet.deleteDevices(command.ids);
      case AddWire():
        _sheet(
          command.sheetId,
        ).addWire(command.wire, connect: command is Connect);
        explicitWires[command.wire.id] = command.wire;
      case DeleteWire():
        final wires = _sheet(command.sheetId).wires;
        if (!wires.contains(command.wireId)) {
          throw EcadException(
            Msg.wireDoesNotExistOnThisSheet(command.wireId),
            code: 'missing_wire',
          );
        }
        wires.removeAll([command.wireId]);
      case DeleteWiring():
        final sheet = _sheet(command.sheetId);
        for (final id in command.wireIds) {
          _remove(sheet.wires, id);
        }
        for (final id in command.cornerIds) {
          _remove(sheet.corners, id);
          sheet.deleteAttached(id);
        }
        for (final id in command.markerIds) {
          _remove(sheet.markers, id);
          sheet.deleteAttached(id);
        }
      case RefreshLineView():
        requireRevision(_project, command.baseRevision);
        if (batch || command.projectId != _project.id) {
          throw const EcadException(Msg.lineStale, code: 'stale_projection');
        }
        final draft = _sheet(command.sheetId);
        final page = draft._sheet;
        if (page.lineSourceId != command.sourceId) {
          throw const EcadException(Msg.lineStale, code: 'stale_projection');
        }
        final source = _project.lineSource(page);
        if (page.locked || source.locked) {
          throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
        }
        bool validEnd(TerminalRef end) {
          final device = draft.devices.last(end.deviceId);
          return device != null &&
              device.mode == OccurrenceMode.reference &&
              terminalIdFor(device, end.portId) != null &&
              device.pinLabelId(end.portId) == end.portId;
        }

        final ids = <String>{};
        if (command.before.length !=
            command.removed.length + command.updated.length) {
          throw const EcadException(
            Msg.invalidLineEnds,
            code: 'invalid_command',
          );
        }
        final affected = command.removed.followedBy(
          command.updated.map((g) => g.id),
        );
        for (final (i, id) in affected.indexed) {
          final line = draft.graphics.last(id);
          if (line != null && !page.canEditLayer(line.layerId)) {
            throw const EcadException(
              Msg.lockedDrawingLayer,
              code: 'locked_layer',
            );
          }
          if (!ids.add(id) ||
              line == null ||
              line.lineEnds == null ||
              !command.matchesLine(i, line)) {
            throw const EcadException(Msg.lineStale, code: 'stale_projection');
          }
        }
        if (!command.matchesSource(_project)) {
          throw const EcadException(Msg.lineStale, code: 'stale_projection');
        }
        if (command.count == 0 ||
            command.added.any((g) => !ids.add(g.id)) ||
            command.added.followedBy(command.updated).any((g) {
              final ends = g.lineEnds;
              return ends == null || !validEnd(ends.from) || !validEnd(ends.to);
            })) {
          throw const EcadException(
            Msg.invalidLineEnds,
            code: 'invalid_command',
          );
        }
        if (command.removed.isNotEmpty)
          apply(DeleteGraphics(page.id, command.removed.toSet()), index);
        if (command.updated.isNotEmpty)
          apply(UpdateGraphics(page.id, command.updated), index);
        if (command.added.isNotEmpty)
          apply(AddGraphics(page.id, command.added), index);
      case AddGraphics():
        final graphics = _sheet(command.sheetId).graphics;
        if (command.graphics.isEmpty ||
            command.graphics.length > ProjectLimits.maxGraphics ||
            graphics.length + command.graphics.length >
                ProjectLimits.maxGraphics) {
          throw const EcadException(
            Msg.addRequiresDrawingElementsWithinTheProject,
            code: 'invalid_command',
          );
        }
        final added = <String>{};
        for (final graphic in command.graphics) {
          if (graphics.contains(graphic.id) || !added.add(graphic.id)) {
            throw EcadException(
              Msg.drawingElementAlreadyExists(graphic.id),
              code: 'duplicate_id',
            );
          }
        }
        command.graphics.forEach(graphics.add);
      case UpdateGraphic():
        final graphics = _sheet(command.sheetId).graphics;
        _requireGraphics(graphics, [command.graphic.id]);
        graphics.update([command.graphic.id], (_) => command.graphic);
      case UpdateGraphics():
        final graphics = _sheet(command.sheetId).graphics;
        final replacements = {
          for (final graphic in command.graphics) graphic.id: graphic,
        };
        if (replacements.length != command.graphics.length) {
          throw const EcadException(
            Msg.updateRequiresDistinctDrawingElementIds,
            code: 'invalid_command',
          );
        }
        _requireGraphics(graphics, replacements.keys);
        graphics.update(
          replacements.keys,
          (graphic) => replacements[graphic.id]!,
        );
      case MoveGraphics():
        final sheet = _sheet(command.sheetId);
        final graphics = sheet.graphics;
        final positions = command.positions;
        _requireGraphics(graphics, positions.keys);
        if (sheet.blocks.isNotEmpty) {
          final moved = moveSchematicSelection(sheet.build(), positions);
          _edited[_pageIndex[command.sheetId]!] = _SheetDraft(
            moved,
            cornerCuts,
            batch,
          );
          break;
        }
        graphics.update(
          positions.keys,
          (graphic) => graphic.copyWith(position: positions[graphic.id]),
        );
      case DeleteGraphics():
        final graphics = _sheet(command.sheetId).graphics;
        _requireGraphics(graphics, command.ids);
        graphics.removeAll(command.ids);
      case RenameSheet():
        _sheet(command.sheetId).name = command.name;
      case SetSheetType():
        _sheet(command.sheetId).type = command.sheetType;
    }
  }

  void _renameStructureBranch(StructureBranchEdit command) {
    final StructureBranchEdit(:aspect, :prefix, :replacement) = command;
    bool valid(List<String> path) =>
        path.isNotEmpty &&
        path.length <= 16 &&
        path.every(validReferenceSegment);
    final startsAtSource = structurePathStartsWith(replacement, prefix);
    if (!valid(prefix) ||
        !valid(replacement) ||
        (startsAtSource && replacement.length > prefix.length)) {
      throw const EcadException(
        Msg.invalidStructurePath,
        code: 'invalid_structure',
      );
    }
    final samePath = startsAtSource && replacement.length == prefix.length;
    var found = false;
    StructureContext? replace(StructureContext value) {
      final path = value.paths[aspect.index];
      // An existing target would merge two branches even with distinct local names.
      if (!samePath && structurePathStartsWith(path, replacement)) {
        throw EcadException(
          Msg.structureBranchExists(aspect.label(replacement)),
          code: 'duplicate_structure_branch',
        );
      }
      if (!structurePathStartsWith(path, prefix)) return null;
      found = true;
      if (samePath) return null;
      return replaceStructurePrefix(value, aspect, prefix, replacement);
    }

    _flushSheets();
    for (var i = 0; i < _pages.length; i++) {
      final page = _pages[i];
      final context = replace(page.structure);
      final areas = <StructureArea>[];
      var changed = false;
      for (final area in page.structureAreas) {
        final next = replace(area.structure);
        if (next != null) changed = true;
        areas.add(next == null ? area : area.copyWith(structure: next));
      }
      if (context != null || changed)
        _pages[i] = page.copyWith(structure: context, structureAreas: areas);
    }
    for (final component in _components.toList()) {
      final reference = component.reference;
      if (reference == null) continue;
      if (replace(reference.context) case final context?) {
        _replace(
          _components,
          component.copyWith(reference: reference.copyWith(context: context)),
          component.id,
        );
      }
    }
    for (final strip in _strips.toList()) {
      if (replace(strip.reference.context) case final context?) {
        _replace(
          _strips,
          strip.copyWith(reference: strip.reference.copyWith(context: context)),
          strip.id,
        );
      }
    }
    final sameParent =
        prefix.length == replacement.length &&
        structurePathStartsWith(
          replacement,
          prefix.sublist(0, prefix.length - 1),
        );
    if ((command is RenameStructureBranch) != sameParent)
      throw const EcadException(
        Msg.invalidStructurePath,
        code: 'invalid_structure',
      );
    if (!found) {
      throw EcadException(
        Msg.structureBranchMissing(aspect.label(prefix)),
        code: 'missing_structure_branch',
      );
    }
  }

  void _updateDevices(String sheetId, List<Device> devices) {
    final sheet = _sheet(sheetId);
    final replacements = {for (final device in devices) device.id: device};
    if (replacements.length != devices.length) {
      throw const EcadException(
        Msg.updateRequiresDistinctDeviceIds,
        code: 'invalid_command',
      );
    }
    _requireDevices(sheet.devices, replacements.keys);
    sheet.requireDisconnectedTerminalPorts(devices);
    final rebound = <String, Device>{};
    sheet.changeDevices(replacements.keys, (device) {
      final next = replacements[device.id]!;
      if (device.isMainFunction &&
          next.isMainFunction &&
          device.componentId == next.componentId &&
          device.functionId != next.functionId) {
        rebound[next.componentId] = next;
      }
      return next;
    });
    if (rebound.isNotEmpty) _setPreferred(rebound);
  }

  void _setPreferred(Map<String, Device> targets, {bool promote = false}) {
    final views = <(String, Device)>[];
    final main = <String>{};
    for (final (index, page) in _pages.indexed) {
      for (final d in _edited[index]?.devices.toList() ?? page.devices) {
        final target = targets[d.componentId];
        if (target == null) continue;
        views.add((page.id, d));
        if (d.isMainFunction && d.functionId == target.functionId) {
          main.add(d.componentId);
        }
      }
    }
    for (final (pageId, d) in views) {
      final target = targets[d.componentId]!;
      final selected = d.id == target.id;
      final isMain =
          promote || main.contains(d.componentId) ? selected : d.isMainFunction;
      final preferred =
          d.functionId == target.functionId ? selected : d.preferred;
      if (isMain == d.isMainFunction && preferred == d.preferred) continue;
      _sheet(pageId).devices.update(
        [d.id],
        (device) =>
            device.copyWith(isMainFunction: isMain, preferred: preferred),
      );
    }
  }

  void _flushSheets() {
    for (final entry in _edited.entries) {
      _pages[entry.key] = entry.value.build();
    }
    _edited.clear();
  }

  void _reindexSheets() {
    _pageIndex.clear();
    for (final (index, sheet) in _pages.indexed) {
      _pageIndex[sheet.id] = index;
    }
  }

  static void _add<T extends Object>(_Items<T> items, T value, String id) {
    if (items.contains(id))
      throw EcadException(Msg.existingId(id), code: 'duplicate_id');
    items.add(value);
  }

  static void _replace<T extends Object>(_Items<T> items, T value, String id) {
    if (!items.contains(id))
      throw EcadException(Msg.missingId(id), code: 'missing_reference');
    items.update([id], (_) => value);
  }

  static void _remove<T extends Object>(_Items<T> items, String id) {
    if (!items.contains(id))
      throw EcadException(Msg.missingId(id), code: 'missing_reference');
    items.removeAll([id]);
  }

  static void _requireDevices(_Items<Device> devices, Iterable<String> ids) {
    if (ids.isEmpty || ids.length > ProjectLimits.maxDevices) {
      throw const EcadException(
        Msg.atLeastOneDeviceIdIsRequired,
        code: 'invalid_command',
      );
    }
    final missing = devices.missing(ids);
    if (missing.isNotEmpty) {
      throw EcadException(
        Msg.unknownDevices(missing.join(', ')),
        code: 'missing_device',
      );
    }
  }

  static void _requireGraphics(
    _Items<DrawingElement> graphics,
    Iterable<String> ids,
  ) {
    if (ids.isEmpty || ids.length > ProjectLimits.maxGraphics) {
      throw const EcadException(
        Msg.aBoundedNonemptySetOfDrawingElement,
        code: 'invalid_command',
      );
    }
    final missing = graphics.missing(ids);
    if (missing.isNotEmpty) {
      throw EcadException(
        Msg.unknownDrawingElements(missing.join(', ')),
        code: 'missing_graphic',
      );
    }
  }
}

/// A sheet whose collections are copied on first use and then edited in place.
class _SheetDraft {
  _SheetDraft(this._sheet, this._cornerCuts, this._batch);

  final Sheet _sheet;
  final List<CornerCut> _cornerCuts;
  final bool _batch;
  String? name;
  SheetType? type;
  String? profileId;
  FrameChoice? frame;
  Map<String, String>? documentFields;
  late final blocks = _sheet.blocks.toList();
  _Items<Device>? _devices;
  _Items<ConnectionCorner>? _corners;
  _Items<ConnectionCorner> get corners =>
      _corners ??= _Items(_sheet.corners, (v) => v.id);
  _Items<ContinuationMarker>? _markers;
  _Items<ContinuationMarker> get markers =>
      _markers ??= _Items(_sheet.continuations, (v) => v.id);
  _Items<Wire>? _wires;
  _Items<DrawingElement>? _graphics;
  Map<String, List<int>>? _wiresByDevice;

  _Items<Device> get devices =>
      _devices ??= _Items(_sheet.devices, (device) => device.id);
  _Items<Wire> get wires => _wires ??= _Items(_sheet.wires, (wire) => wire.id);
  _Items<DrawingElement> get graphics =>
      _graphics ??= _Items(_sheet.graphics, (graphic) => graphic.id);

  bool? locked;

  Sheet build() => _sheet.copyWith(
    blocks: blocks,
    locked: locked,
    profileId: profileId,
    name: name,
    type: type,
    frame: frame,
    documentFields: documentFields,
    devices: _devices?.toList(),
    continuations: _markers?.toList(),
    corners: _corners?.toList(),
    wires: _orderedWires(),
    graphics: _graphics?.toList(),
  );

  late final _automaticPairs = {
    for (final wire in AutoConnect.automaticWires(_sheet)) wire.orderedEnds,
  };
  final _converted = <Wire>{};

  List<Wire>? _orderedWires() {
    final all = _wires?.toList();
    if (all == null || _converted.isEmpty) return all;
    // Automatic wires reserve their runs before any stored wire.
    return [
      ...all.where(_converted.contains),
      ...all.where((w) => !_converted.contains(w)),
    ];
  }

  void addWire(Wire wire, {required bool connect}) {
    if (connect &&
        wire.waypoints.isEmpty &&
        _automaticPairs.contains(wire.orderedEnds)) {
      _converted.add(wire);
    }
    final position = wires.add(wire);
    if (_wiresByDevice case final index?) _attach(index, wire, position);
  }

  void updateWire(Wire wire) {
    _Draft._replace(wires, wire, wire.id);
    _wiresByDevice = null;
  }

  void requireDisconnectedTerminalPorts(Iterable<Device> replacements) {
    final removed = <TerminalRef>{};
    for (final next in replacements) {
      final previous = devices.last(next.id)!;
      if (previous.symbol case TerminalSymbolSpec(:final sides)) {
        final retained = geometryFor(next).ports.map((p) => p.id).toSet();
        removed.addAll(
          sides
              .where((s) => !retained.contains(s.name))
              .map((s) => TerminalRef(deviceId: next.id, portId: s.name)),
        );
      }
    }
    if (removed.isNotEmpty &&
        AutoConnect.wires(
          build(),
        ).any((w) => removed.contains(w.from) || removed.contains(w.to))) {
      throw const EcadException(
        Msg.disconnectATerminalPortBeforeRemovingIts,
        code: 'connected_terminal_port',
      );
    }
  }

  /// Manual bends of attached wires follow the devices in the same revision,
  /// so the editor preview, undo and exports all see one geometry.
  void changeDevices(Iterable<String> ids, Device Function(Device) change) {
    final devices = this.devices;
    // Repeated IDs are visited in list order, so the last copy is kept.
    final before = <String, Device>{};
    devices.update(ids, (device) {
      before[device.id] = device;
      return change(device);
    });
    final attached = <int>{};
    for (final MapEntry(key: id, value: device) in before.entries) {
      if (!identical(device, devices.last(id))) {
        attached.addAll(_attachedTo(id));
      }
    }
    // Following reads only the two ends of a wire.
    Map<String, Device> ends(Wire wire, Device? Function(String) lookup) => {
      for (final id in [wire.from.ownerId, wire.to.ownerId])
        if (lookup(id) case final device?) id: device,
    };
    for (final position in attached) {
      final wire = wires.at(position);
      if (wire == null) continue;
      final markerEnds = {
        for (final id in [wire.from.ownerId, wire.to.ownerId])
          if (markers.last(id) case final marker?) id: marker,
      };
      wires.replace(
        position,
        WireRouter.follow(
          wire,
          ends(wire, (id) => before[id] ?? devices.last(id)),
          ends(wire, devices.last),
          beforeCorners: {for (final c in corners.toList()) c.id: c},
          afterCorners: {for (final c in corners.toList()) c.id: c},
          beforeMarkers: markerEnds,
          afterMarkers: markerEnds,
        ),
      );
    }
  }

  void deleteAttached(String id) => _attachedTo(id).forEach(wires.removeAt);

  void changeMarker(ContinuationMarker marker) {
    final old = markers.last(marker.id);
    if (old == null)
      throw const EcadException(
        Msg.unknownContinuationMarker,
        code: 'missing_reference',
      );
    if (marker.position == old.position && marker.direction == old.direction) {
      markers.update([marker.id], (_) => marker);
      return;
    }
    final before = {for (final m in markers.toList()) m.id: m};
    markers.update([marker.id], (_) => marker);
    final after = {...before, marker.id: marker};
    final deviceMap = {for (final d in devices.toList()) d.id: d};
    for (final position in _attachedTo(marker.id)) {
      final wire = wires.at(position);
      if (wire != null)
        wires.replace(
          position,
          WireRouter.follow(
            wire,
            deviceMap,
            deviceMap,
            beforeCorners: {for (final c in corners.toList()) c.id: c},
            afterCorners: {for (final c in corners.toList()) c.id: c},
            beforeMarkers: before,
            afterMarkers: after,
          ),
        );
    }
  }

  void changeCorner(ConnectionCorner corner, String splitWireId) {
    final original = build();
    final before = {for (final c in original.corners) c.id: c};
    _Draft._replace(corners, corner, corner.id);
    final after = {...before, corner.id: corner};
    final deviceMap = {for (final d in devices.toList()) d.id: d};
    final markerMap = {for (final m in markers.toList()) m.id: m};
    for (final position in _attachedTo(corner.id)) {
      final wire = wires.at(position);
      if (wire == null) continue;
      wires.replace(
        position,
        WireRouter.follow(
          wire,
          deviceMap,
          deviceMap,
          beforeMarkers: markerMap,
          afterMarkers: markerMap,
          beforeCorners: before,
          afterCorners: after,
        ),
      );
    }
    insertCorner(original, corner, splitWireId);
  }

  void insertCorner(
    Sheet original,
    ConnectionCorner corner,
    String splitWireId,
  ) {
    final previous = wires.toList();
    final next = insertCornerIntoWires(
      original,
      previous,
      corner,
      splitWireId,
      _cornerCuts,
      deferCrossings: _batch,
    );
    if (previous.length == next.length &&
        previous.indexed.every(
          (entry) => identical(entry.$2, next[entry.$1]),
        )) {
      return;
    }
    _wires = _Items(next, (wire) => wire.id);
    _wiresByDevice = null;
  }

  void deleteDevices(Iterable<String> ids) {
    devices.removeAll(ids);
    for (final id in ids) {
      _attachedTo(id).forEach(wires.removeAt);
    }
  }

  /// Positions of wires with an end on [deviceId]. Positions of wires removed
  /// later in the transaction stay listed and read as null.
  List<int> _attachedTo(String deviceId) {
    final index = _wiresByDevice ??= _indexWires();
    return index[deviceId] ?? const [];
  }

  Map<String, List<int>> _indexWires() {
    final index = <String, List<int>>{};
    wires.forEach((position, wire) => _attach(index, wire, position));
    return index;
  }

  static void _attach(Map<String, List<int>> index, Wire wire, int position) {
    index.putIfAbsent(wire.from.ownerId, () => []).add(position);
    if (wire.to.ownerId != wire.from.ownerId) {
      index.putIfAbsent(wire.to.ownerId, () => []).add(position);
    }
  }
}

/// A sheet collection edited in place. Removed items stay as null until the
/// transaction ends, so recorded positions remain valid.
class _Items<T extends Object> {
  _Items(List<T> items, this._idOf) : _items = List<T?>.of(items);

  final List<T?> _items;
  final String Function(T) _idOf;
  var _removed = 0;
  Map<String, int>? _lastPositions;

  // Validated sheets hold each ID once, but a batch may add a sheet or wire
  // that repeats one. Then every copy is found by a scan, as with a list.
  var _repeated = false;

  int get length => _items.length - _removed;

  T? at(int position) => _items[position];

  void forEach(void Function(int position, T item) action) {
    for (var position = 0; position < _items.length; position++) {
      if (_items[position] case final item?) action(position, item);
    }
  }

  bool contains(String id) => _positions.containsKey(id);

  /// The last copy, as a map built from the list would hold.
  T? last(String id) {
    final position = _positions[id];
    return position == null ? null : _items[position];
  }

  /// Up to six absent IDs, in the order given, for an error message.
  List<String> missing(Iterable<String> ids) =>
      ids.where((id) => !contains(id)).take(6).toList();

  int add(T item) {
    final position = _items.length;
    _items.add(item);
    if (_lastPositions case final positions?) {
      final id = _idOf(item);
      if (positions.containsKey(id)) _repeated = true;
      positions[id] = position;
    }
    return position;
  }

  void replace(int position, T item) => _items[position] = item;

  /// Replaces every copy of [ids], in list order when an ID repeats.
  void update(Iterable<String> ids, T Function(T) change) {
    for (final position in _positionsOf(ids)) {
      _items[position] = change(_items[position]!);
    }
  }

  void removeAll(Iterable<String> ids) => _positionsOf(ids).forEach(removeAt);

  void removeAt(int position) {
    final item = _items[position];
    if (item == null) return;
    _items[position] = null;
    _removed++;
    if (_repeated) {
      _lastPositions = null;
    } else {
      _lastPositions?.remove(_idOf(item));
    }
  }

  /// The remaining items. Without removals this is a view, which the sheet
  /// constructor copies anyway.
  List<T> toList() =>
      _removed == 0
          ? _items.cast<T>()
          : [
            for (final item in _items)
              if (item != null) item,
          ];

  Map<String, int> get _positions {
    var positions = _lastPositions;
    if (positions == null) {
      positions = _lastPositions = {};
      for (var position = 0; position < _items.length; position++) {
        final item = _items[position];
        if (item != null) positions[_idOf(item)] = position;
      }
      _repeated = positions.length != length;
    }
    return positions;
  }

  List<int> _positionsOf(Iterable<String> ids) {
    final positions = _positions;
    if (!_repeated) {
      return [
        for (final id in ids)
          if (positions[id] case final position?) position,
      ];
    }
    final wanted = ids.toSet();
    return [
      for (var position = 0; position < _items.length; position++)
        if (_items[position] case final item? when wanted.contains(_idOf(item)))
          position,
    ];
  }
}
