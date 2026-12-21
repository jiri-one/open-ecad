// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'action_plan.dart';
import 'autoconnect.dart';
import 'bom.dart';
import 'engine.dart';
import 'findings.dart';
import 'model.dart';
import 'printed_sheet.dart';
import 'wire_numbering.dart';

typedef AffectedObject =
    ({String id, String type, String change, String? sheetId});

class ActionPreview {
  ActionPreview._(
    this.sheetId,
    this.result,
    this.delta,
    this.affected,
    this.materials,
    this.review,
  );
  final WireNumberReview? review;
  final String sheetId;
  final EcadProject result;
  int get revision => result.revision;
  final FindingDelta delta;
  final Iterable<AffectedObject> affected;
  final Iterable<BomChange> materials;

  // A lazy iterator cannot cross isolate boundaries.
  ActionPreview materialized() => ActionPreview._(
    sheetId,
    result,
    delta,
    List<AffectedObject>.unmodifiable(affected),
    List<BomChange>.unmodifiable(materials),
    review,
  );

  static Iterable<ActionPreview?> steps(
    EcadProject project,
    List<Map<String, Object>> actions, {
    required int baseRevision,
    required String? sheetId,
    required Set<String> selected,
  }) sync* {
    final engine = ProjectEngine(project);
    yield null;
    final sheet = requireSelection(project, sheetId, selected);
    late ActionPlan plan;
    for (final step in ActionPlan.steps(
      actions,
      project: project,
      sheetId: sheet.id,
      selectedDeviceIds: selected,
    )) {
      if (step == null) {
        yield null;
      } else {
        plan = step;
      }
    }
    if (plan.standalone == 'undo' || plan.standalone == 'redo') {
      throw const EcadException(
        Msg.historyUnavailable,
        code: 'history_unavailable',
      );
    }
    WireNumberReview? review;
    if (plan.commands.isNotEmpty) {
      try {
        engine.execute(plan.commands, expectedRevision: baseRevision);
      } on WireNumberReview catch (pending) {
        review = pending;
      }
      yield null;
    }
    yield* compare(
      project,
      review?.candidate ?? engine.project,
      sheet.id,
      review: review,
    );
  }

  static Sheet requireSelection(
    EcadProject project,
    String? sheetId,
    Set<String> selected,
  ) {
    final sheet =
        sheetId == null
            ? project.pages.first
            : project.sheetById(sheetId) ?? (throw missingSheet(sheetId));
    if (selected.isNotEmpty) {
      final devices = {for (final device in sheet.devices) device.id};
      for (final id in selected) {
        if (!devices.contains(id)) {
          throw EcadException(Msg.missingId(id), code: 'missing_device');
        }
      }
    }
    return sheet;
  }

  static Iterable<ActionPreview?> compare(
    EcadProject project,
    EcadProject next,
    String sheetId, {
    WireNumberReview? review,
  }) sync* {
    final sheet = next.sheetById(sheetId)!;
    if (sheet.report != null &&
        !identical(sheet.report, project.sheetById(sheetId)?.report)) {
      for (final _ in prepareReport(next, sheet)) {
        yield null;
      }
      final printed = PrintedDocument(next).sheet(sheet);
      for (final _ in printed.prepareReportPages()) {
        yield null;
      }
      if (printed.reportError case final error?) throw error;
    }
    final before = ProjectFindings(project);
    yield null;
    final after = identical(project, next) ? before : ProjectFindings(next);
    try {
      yield null;
      yield ActionPreview._(
        sheetId,
        next,
        after.changesSince(before),
        _changes(project, next, sheetId),
        bomChanges(project, next),
        review,
      );
    } on OverlapLimitExceeded catch (error) {
      throw EcadException(
        Msg.tooManyOverlaps(error.layoutId),
        code: 'limit_exceeded',
      );
    }
  }
}

typedef _Object = ({String type, Object value, String? sheetId});

// Command lists omit implicit wire deletions, split wires and nested IDs.
Iterable<AffectedObject> _changes(
  EcadProject before,
  EcadProject after,
  String sheetId,
) sync* {
  if (identical(before, after)) return;
  final unchanged = before.components.toSet().intersection(
    after.components.toSet(),
  );
  Map<String, _Object> objects(EcadProject project) {
    final sheet = project.sheetById(sheetId)!;
    final layout = project.mountingLayoutById(
      sheet.mountingView?.layoutId ?? '',
    );
    return {
      if (layout != null) ...{
        layout.id: (
          type: 'cabinetWiring',
          value: layout.wiring,
          sheetId: sheetId,
        ),
        for (final d in layout.ducts)
          d.id: (type: 'duct', value: d, sheetId: sheetId),
      },
      if (sheet.report case final spec?)
        sheet.id: (type: 'report', value: spec, sheetId: sheet.id),
      for (final a in project.articles)
        a.id: (type: 'article', value: a, sheetId: null),
      for (final d in project.blockDefinitions)
        d.revisionId: (type: 'blockDefinition', value: d, sheetId: null),
      for (final b in sheet.blocks)
        b.id: (type: 'blockInstance', value: b, sheetId: sheetId),
      for (final g in sheet.graphics)
        g.id: (type: 'graphic', value: g, sheetId: sheetId),
      for (final c in sheet.corners)
        c.id: (type: 'corner', value: c, sheetId: sheetId),
      for (final h in project.harnesses)
        h.id: (type: 'harness', value: h, sheetId: null),
      for (final page in project.pages)
        if (page.harnessId != null)
          page.id: (type: 'nailboard', value: page, sheetId: page.id),
      for (final strip in project.terminalStrips)
        strip.id: (type: 'strip', value: strip, sheetId: null),
      for (final link in project.continuationLinks)
        link.id: (type: 'link', value: link, sheetId: null),
      for (final component in project.components)
        if (!unchanged.contains(component)) ...{
          component.id: (type: 'component', value: component, sheetId: null),
          if (component.electrical case final electrical?) ...{
            for (final terminal in electrical.terminals)
              terminal.id: (type: 'terminal', value: terminal, sheetId: null),
            for (final function in electrical.functions)
              function.id: (type: 'function', value: function, sheetId: null),
          },
        },
      for (final device in sheet.devices)
        device.id: (type: 'device', value: device, sheetId: sheetId),
      for (final graphic in sheet.graphics)
        if (graphic.lineEnds != null)
          graphic.id: (type: 'graphic', value: graphic, sheetId: sheetId),
      for (final marker in sheet.continuations)
        marker.id: (type: 'continuation', value: marker, sheetId: sheetId),
      for (final wire in AutoConnect.wires(sheet))
        wire.id: (
          type: wire.isAutomatic ? 'automaticWire' : 'wire',
          value: wire.isAutomatic ? wire.orderedEnds : wire,
          sheetId: sheetId,
        ),
    };
  }

  final old = objects(before);
  for (final entry in objects(after).entries) {
    final previous = old.remove(entry.key);
    if (previous == entry.value) continue;
    if (previous != null &&
        previous.type == entry.value.type &&
        previous.type != 'automaticWire' &&
        jsonEncode(previous.value) == jsonEncode(entry.value.value)) {
      continue;
    }
    yield (
      id: entry.key,
      type: entry.value.type,
      sheetId: entry.value.sheetId,
      change: previous == null ? 'created' : 'updated',
    );
  }
  for (final entry in old.entries) {
    yield (
      id: entry.key,
      type: entry.value.type,
      sheetId: entry.value.sheetId,
      change: 'deleted',
    );
  }
}
