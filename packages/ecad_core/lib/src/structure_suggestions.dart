// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';
import 'resolver.dart';

typedef AspectSuggestion =
    ({
      StructureAspect aspect,
      bool manual,
      List<StructureArea> sources,
      List<String> path,
      bool conflict,
    });

final class StructureSuggestion {
  StructureSuggestion(this.component, List<AspectSuggestion> aspects)
    : aspects = List.unmodifiable(aspects);
  final Component component;
  final List<AspectSuggestion> aspects;
  bool get conflict => aspects.any((a) => a.conflict);
  ComponentReference get next => component.reference!.copyWith(
    context: StructureContext(
      functionPath: aspects[0].path,
      locationPath: aspects[1].path,
      productPath: aspects[2].path,
    ),
  );
  bool get changed => !conflict && component.reference!.context != next.context;
}

Iterable<StructureSuggestion> structureSuggestions(
  EcadProject project,
  Sheet sheet, {
  Map<(String, StructureAspect), String> choices = const {},
}) sync* {
  if (!project.analyses(sheet)) return;
  final resolver = ProjectResolver(project);
  for (final device in sheet.devices) {
    if (device.mode != OccurrenceMode.wiring) continue;
    final id = device.componentId;
    final component = resolver.components[id];
    final ref = component?.reference;
    if (component == null ||
        component.kind != ComponentKind.physical ||
        ref == null ||
        component.designationProtected ||
        resolver.mainOccurrence(id)?.device.id != device.id)
      continue;
    final areas =
        sheet.structureAreas.where((a) => a.contains(device.position)).toList();
    AspectSuggestion suggest(StructureAspect aspect) {
      final i = aspect.index;
      final manual = ref.manual.contains(aspect);
      final current = ref.context.paths[i];
      if (manual)
        return (
          aspect: aspect,
          manual: true,
          sources: const [],
          path: current,
          conflict: false,
        );
      final candidates =
          areas.where((a) => a.structure.paths[i].isNotEmpty).toList();
      final sources =
          candidates.where((a) => !candidates.any(a.encloses)).toList();
      final selected = choices[(id, aspect)];
      final paths = {
        for (final a in sources) aspect.label(a.structure.paths[i]),
      };
      final area =
          paths.length > 1
              ? sources.where((a) => a.id == selected).firstOrNull
              : sources.firstOrNull;
      final conflict = area == null && sources.isNotEmpty;
      return (
        aspect: aspect,
        manual: false,
        sources: List<StructureArea>.unmodifiable(sources),
        path:
            conflict ? current : (area?.structure ?? sheet.structure).paths[i],
        conflict: conflict,
      );
    }

    yield StructureSuggestion(
      component,
      StructureAspect.values.map(suggest).toList(),
    );
  }
}

Iterable<(String, String)> structureDifferences(
  EcadProject before,
  EcadProject after,
) sync* {
  final old = ProjectResolver(before), next = ProjectResolver(after);
  for (final (i, sheet) in before.pages.indexed) {
    final other = after.pages[i];
    if (identical(sheet, other)) continue;
    if (sheet.structure != other.structure)
      yield (fullPageDesignation(sheet), fullPageDesignation(other));
    for (final (j, area) in sheet.structureAreas.indexed) {
      final updated = other.structureAreas[j];
      if (!identical(area, updated))
        yield (
          '${area.id} · ${area.structure.prefix}',
          updated.structure.prefix,
        );
    }
  }
  for (final (i, s) in before.terminalStrips.indexed) {
    final updated = after.terminalStrips[i];
    if (!identical(s, updated))
      yield (s.reference.full, updated.reference.full);
  }
  for (final c in before.components) {
    final a = old.fullDesignation(c),
        b = next.fullDesignation(next.components[c.id]!);
    if (a != b) yield (a, b);
  }
}
