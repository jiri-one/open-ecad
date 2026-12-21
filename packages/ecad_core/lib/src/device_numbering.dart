// SPDX-License-Identifier: GPL-3.0-or-later
import 'commands.dart';
import 'model.dart';
import 'resolver.dart';

typedef NumberingCandidate =
    ({
      ComponentReference reference,
      String prefix,
      Sheet sheet,
      Device device,
      FrameAddress? address,
    });

class DeviceNumberingPreview {
  DeviceNumberingPreview._(
    this.command,
    Map<String, ComponentReference> changes,
  ) : changes = Map.unmodifiable(changes);

  final RenumberDevices command;
  final Map<String, ComponentReference> changes;
}

class DeviceNumbering {
  DeviceNumbering(this.project);

  final EcadProject project;
  late final _resolver = ProjectResolver(project);
  late final candidates = List<NumberingCandidate>.unmodifiable(_ordered());

  List<NumberingCandidate> _ordered() {
    final order = {
      for (final (index, sheet) in project.pages.indexed) sheet.id: index,
    };
    final locked = <String>{};
    final layouts = <String>{};
    for (final sheet in project.pages.where((s) => s.locked)) {
      locked.addAll(sheet.devices.map((d) => d.componentId));
      if (sheet.mountingView case final view?) layouts.add(view.layoutId);
    }
    for (final layout in project.mountingLayouts) {
      if (!layouts.contains(layout.id)) continue;
      if (layout.surfaceComponentId case final id?) locked.add(id);
      locked.addAll(layout.placements.map((p) => p.componentId));
    }

    // Leading zeros may encode a format we cannot reproduce.
    final numbered = RegExp(r'^([A-Za-z]+)[1-9][0-9]*$');
    final rows = <NumberingCandidate>[];
    for (final component in project.components) {
      final reference = component.reference;
      if (component.kind != ComponentKind.physical ||
          reference == null ||
          component.terminal != null ||
          locked.contains(component.id))
        continue;
      final prefix = numbered.firstMatch(reference.localDesignation)?.group(1);
      final main = _resolver.mainOccurrence(component.id);
      if (prefix == null ||
          main == null ||
          main.device.mode != OccurrenceMode.wiring ||
          !project.analyses(main.sheet))
        continue;
      rows.add((
        reference: reference,
        prefix: prefix,
        sheet: main.sheet,
        device: main.device,
        address: frameAddress(project, main.sheet, main.device.position),
      ));
    }
    return rows..sort((a, b) {
      final page = order[a.sheet.id]!.compareTo(order[b.sheet.id]!);
      if (page != 0) return page;
      final column = (a.address?.column ?? 0).compareTo(b.address?.column ?? 0);
      if (column != 0) return column;
      final left = a.device.position, right = b.device.position;
      final y = left.y.compareTo(right.y);
      if (y != 0) return y;
      final x = left.x.compareTo(right.x);
      return x != 0 ? x : a.device.componentId.compareTo(b.device.componentId);
    });
  }

  DeviceNumberingPreview preview({
    String? sheetId,
    Iterable<String>? componentIds,
    int start = 1,
    int step = 1,
  }) {
    if (sheetId != null) _resolver.requireSheet(sheetId);
    final selected = <String>{};
    var requested = 0;
    if (componentIds != null) {
      for (final id in componentIds) {
        requested++;
        selected.add(id);
      }
    }
    final rows =
        candidates
            .where(
              (row) =>
                  (sheetId == null || row.sheet.id == sheetId) &&
                  (componentIds == null ||
                      selected.contains(row.device.componentId)),
            )
            .toList();
    if (componentIds != null && rows.length != requested) {
      throw const EcadException(
        Msg.invalidNumberingSelection,
        code: 'invalid_numbering_selection',
      );
    }

    // Release every selected name before assigning any, so swaps are atomic.
    final ids = rows.map((row) => row.device.componentId).toSet();
    final sequence = LocalDesignationSequence(
      project,
      excluding: ids,
      start: start,
      step: step,
    );
    final changes = <String, ComponentReference>{};
    for (final row in rows) {
      final next = sequence.take(row.reference.context, row.prefix);
      if (next.localDesignation != row.reference.localDesignation) {
        changes[row.device.componentId] = next;
      }
    }
    return DeviceNumberingPreview._(
      RenumberDevices(
        projectId: project.id,
        baseRevision: project.revision,
        componentIds: ids,
        start: start,
        step: step,
      ),
      changes,
    );
  }
}
