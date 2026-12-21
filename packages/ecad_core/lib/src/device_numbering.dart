// SPDX-License-Identifier: GPL-3.0-or-later
import 'commands.dart';
import 'model.dart';
import 'resolver.dart';
import 'validation.dart';

typedef NumberingCandidate =
    ({
      ComponentReference reference,
      String prefix,
      Sheet sheet,
      Device device,
      FrameAddress? address,
    });

final class DeviceNumberingPreview {
  DeviceNumberingPreview._(
    this._source,
    this.command,
    Map<String, ComponentReference> changes,
  ) : changes = Map.unmodifiable(changes);

  final EcadProject _source;
  final RenumberDevices command;
  final Map<String, ComponentReference> changes;

  // Only the original immutable snapshot and command can reuse the validated draft.
  static final _prepared =
      Expando<({EcadProject source, EcadProject result})>();

  Iterable<EcadProject?> _build() sync* {
    if (changes.isEmpty) {
      yield _source;
      return;
    }
    final components = <Component>[];
    for (final component in _source.components) {
      final next = changes[component.id];
      components.add(
        next == null ? component : component.copyWith(reference: next),
      );
      if (components.length % 64 == 0) yield null;
    }
    yield _source.copyWith(
      components: components,
      revision: _source.revision + 1,
    );
  }

  Iterable<void> prepareEdit() sync* {
    late EcadProject result;
    for (final step in _build()) {
      if (step != null) result = step;
      yield null;
    }
    yield* validateProjectStructure(result);
    yield* prepareProjectFileSize(result);
    _prepared[command] = (source: _source, result: result);
  }

  static EcadProject resolve(EcadProject project, RenumberDevices command) {
    final prepared = _prepared[command];
    if (prepared != null && identical(prepared.source, project))
      return prepared.result;
    final preview = DeviceNumbering(project).preview(
      componentIds: command.componentIds,
      aboveMaximum: command.aboveMaximum,
      convertProfile: command.convertProfile,
      start: command.start,
      step: command.step,
    );
    // Independent copies can share a project ID and revision but reserve different numbers.
    for (final (i, expected) in command.assignments.indexed) {
      if (preview.command.assignments[i] != expected) {
        throw const EcadException(
          Msg.numberingMismatch,
          code: 'numbering_mismatch',
        );
      }
    }
    return preview._build().last!;
  }
}

final class DeviceNumbering {
  DeviceNumbering(this.project);

  final EcadProject project;
  List<NumberingCandidate>? _candidates;
  List<NumberingCandidate> get selectable {
    if (_candidates == null) {
      for (final _ in prepare()) {}
    }
    return _candidates!;
  }

  late final List<NumberingCandidate> candidates = List.unmodifiable(
    selectable.where((row) => row.device.mode == OccurrenceMode.wiring),
  );

  Iterable<void> prepare() sync* {
    if (_candidates != null) return;
    final locked = <String>{};
    for (final id in lockedComponentIds(project)) {
      locked.add(id);
      yield null;
    }
    final resolver = ProjectResolver(project);
    final occurrences = <String, List<DeviceOccurrence>>{};
    for (final sheet in project.pages) {
      for (final device in sheet.devices) {
        (occurrences[device.componentId] ??= []).add((
          sheet: sheet,
          device: device,
        ));
        yield null;
      }
      yield null;
    }

    // Leading zeros may encode a format we cannot reproduce.
    final numbered = RegExp(r'^([A-Za-z]+)[1-9][0-9]*$');
    final bySheet = <String, List<NumberingCandidate>>{};
    for (final component in project.components) {
      yield null;
      final reference = component.reference;
      final views = occurrences[component.id];
      if (component.kind != ComponentKind.physical ||
          reference == null ||
          component.designationProtected ||
          component.terminal != null ||
          locked.contains(component.id) ||
          views == null)
        continue;
      final prefix = numbered.firstMatch(reference.localDesignation)?.group(1);
      final main = resolver.chooseMainOccurrence(component, views);
      if (prefix == null || !project.analyses(main.sheet)) continue;
      (bySheet[main.sheet.id] ??= []).add((
        reference: reference,
        prefix: prefix,
        sheet: main.sheet,
        device: main.device,
        address: frameAddress(project, main.sheet, main.device.position),
      ));
    }
    final rows = <NumberingCandidate>[];
    for (final sheet in project.pages) {
      if (bySheet[sheet.id] case final page?) {
        rows.addAll(page..sort(_compare));
      }
      yield null;
    }
    _candidates = List.unmodifiable(rows);
  }

  static int _compare(NumberingCandidate a, NumberingCandidate b) {
    final column = (a.address?.column ?? 0).compareTo(b.address?.column ?? 0);
    if (column != 0) return column;
    final left = a.device.position, right = b.device.position;
    final y = left.y.compareTo(right.y);
    if (y != 0) return y;
    final x = left.x.compareTo(right.x);
    return x != 0 ? x : a.device.componentId.compareTo(b.device.componentId);
  }

  DeviceNumberingPreview preview({
    String? sheetId,
    Iterable<String>? componentIds,
    int start = 1,
    int step = 1,
    bool convertProfile = false,
    bool? aboveMaximum,
  }) =>
      previewSteps(
        sheetId: sheetId,
        componentIds: componentIds,
        convertProfile: convertProfile,
        aboveMaximum: aboveMaximum,
        start: start,
        step: step,
      ).last!;

  Iterable<DeviceNumberingPreview?> previewSteps({
    String? sheetId,
    Iterable<String>? componentIds,
    int start = 1,
    int step = 1,
    bool convertProfile = false,
    bool? aboveMaximum,
  }) sync* {
    if (sheetId != null && project.sheetById(sheetId) == null)
      throw missingSheet(sheetId);
    for (final _ in prepare()) {
      yield null;
    }
    final selected = <String>{};
    var requested = 0;
    if (componentIds != null) {
      for (final id in componentIds) {
        requested++;
        selected.add(id);
        if (requested % 64 == 0) yield null;
      }
    }
    final rows = <NumberingCandidate>[];
    final ids = <String>{};
    for (final row in componentIds == null ? candidates : selectable) {
      yield null;
      if (sheetId != null && row.sheet.id != sheetId) continue;
      final id = row.device.componentId;
      if (componentIds != null && !selected.contains(id)) continue;
      rows.add(row);
      ids.add(id);
    }
    if (componentIds != null && rows.length != requested) {
      throw const EcadException(
        Msg.invalidNumberingSelection,
        code: 'invalid_numbering_selection',
      );
    }
    // Release every selected name before assigning any, so swaps are atomic.
    final sequence = LocalDesignationSequence(
      project,
      aboveMaximum: aboveMaximum,
      excluding: ids,
      start: start,
      step: step,
    );
    for (final _ in sequence.prepare()) {
      yield null;
    }
    final changes = <String, ComponentReference>{};
    final assignments = <DeviceNumberAssignment>[];
    final profile = project.designationProfile;
    late final components = ProjectResolver(project).components;
    for (final row in rows) {
      final id = row.device.componentId;
      final prefix =
          convertProfile
              ? profile.prefix(components[id]!.designationClass, row.prefix)
              : row.prefix;
      final next = sequence.take(row.reference.context, prefix: prefix);
      if (!validReferenceSegment(next.localDesignation)) {
        throw const EcadException(
          Msg.componentReferenceContainsAnInvalidSegment,
          code: 'invalid_structure',
        );
      }
      assignments.add((
        componentId: id,
        before: row.reference.full,
        localDesignation: next.localDesignation,
      ));
      if (next.localDesignation != row.reference.localDesignation)
        changes[id] = row.reference.copyWith(
          localDesignation: next.localDesignation,
        );
      yield null;
    }
    yield DeviceNumberingPreview._(
      project,
      RenumberDevices(
        projectId: project.id,
        baseRevision: project.revision,
        assignments: assignments,
        aboveMaximum: aboveMaximum ?? profile.aboveMaximum,
        convertProfile: convertProfile,
        start: start,
        step: step,
      ),
      changes,
    );
  }
}
