// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

// Port IDs are local to their symbol; only document-wide identities collide.
Iterable<String> projectIds(EcadProject project) sync* {
  yield project.id;
  yield* project.blockDefinitions.map((b) => b.revisionId);
  yield* project.sections.map((item) => item.id);
  yield* project.sheetProfiles.map((item) => item.id);
  yield* project.sheetTemplates.map((item) => item.id);
  yield* project.articles.map((item) => item.id);
  for (final h in project.harnesses) yield* h.ids;
  yield* project.terminalStrips.map((item) => item.id);
  yield* project.continuationLinks.map((item) => item.id);
  for (final component in project.components) {
    yield component.id;
    if (component.cable case final cable?) yield* cable.ids;
    final electrical = component.electrical;
    if (electrical != null) {
      yield* electrical.terminals.map((item) => item.id);
      yield* electrical.functions.map((item) => item.id);
    }
  }
  for (final layout in project.mountingLayouts) {
    yield layout.id;
    yield* layout.detailIds;
    yield* layout.placements.map((item) => item.id);
  }
  for (final sheet in project.pages) {
    yield sheet.id;
    yield* sheet.structureAreas.map((a) => a.id);
    yield* sheet.blocks.map((b) => b.id);
    yield* sheet.devices.map((item) => item.id);
    yield* sheet.corners.map((item) => item.id);
    yield* sheet.continuations.map((item) => item.id);
    yield* sheet.wires.map((item) => item.id);
    yield* sheet.graphics.map((item) => item.id);
  }
}
