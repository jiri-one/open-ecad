// SPDX-License-Identifier: GPL-3.0-or-later
import 'action_plan.dart';
import 'autoconnect.dart';
import 'engine.dart';
import 'findings.dart';
import 'model.dart';

typedef AffectedObject =
    ({String id, String type, String change, String? sheetId});

class ActionPreview {
  ActionPreview._(this.sheetId, this.revision, this.delta, this.affected);
  final String sheetId;
  final int revision;
  final FindingDelta delta;
  final Iterable<AffectedObject> affected;

  factory ActionPreview.run(
    EcadProject project,
    List<Map<String, Object>> actions, {
    required int baseRevision,
    required String? sheetId,
    required Set<String> selected,
  }) {
    final engine = ProjectEngine(project);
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
    final plan = ActionPlan.build(
      actions,
      project: project,
      sheetId: sheet.id,
      selectedDeviceIds: selected,
    );
    if (plan.standalone == 'undo' || plan.standalone == 'redo') {
      throw const EcadException(
        Msg.historyUnavailable,
        code: 'history_unavailable',
      );
    }
    if (plan.commands.isNotEmpty) {
      engine.execute(plan.commands, expectedRevision: baseRevision);
    }
    final next = engine.project;
    final before = ProjectFindings(project);
    final after = identical(project, next) ? before : ProjectFindings(next);
    try {
      return ActionPreview._(
        sheet.id,
        next.revision,
        after.changesSince(before),
        _changes(project, next, sheet.id),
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
    return {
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
