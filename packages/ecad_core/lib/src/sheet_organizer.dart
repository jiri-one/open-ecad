// SPDX-License-Identifier: GPL-3.0-or-later
import 'commands.dart';
import 'model.dart';

class SheetOrganizer {
  SheetOrganizer(this.project)
    : tree = SectionTree(project.sections, project.pageSeparator);

  final EcadProject project;
  final SectionTree tree;
  String fullNumber(String id) => tree.fullNumber(id);

  ArrangeSheets setSection(SheetSection section) {
    final existing = tree.byId[section.id];
    if (existing != null && section.parentId != existing.parentId)
      throw SectionTree.invalid;
    return _plan([
      for (final current in tree.ordered)
        current.id == section.id ? section : current,
      if (existing == null) section,
    ]);
  }

  ArrangeSheets setSeparator(String separator) =>
      _plan(tree.ordered, separator: separator);

  ArrangeSheets movePage(String id, String sectionId, {String? before}) {
    final page = project.sheetById(id) ?? (throw missingSheet(id));
    if (page.locked)
      throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
    tree.fullNumber(sectionId);
    final pages = project.pages.where((p) => p.id != id).toList();
    final index =
        before == null
            ? pages.length
            : pages.indexWhere(
              (p) => p.id == before && p.sectionId == sectionId,
            );
    if (index < 0) throw SectionTree.invalid;
    pages.insert(index, page);
    return _plan(tree.ordered, pages: pages, moved: {id: sectionId});
  }

  SheetSection _relocate(
    SheetSection section,
    String parent,
    List<SheetSection> others,
  ) {
    final used = {
      for (final s in others)
        if (s.parentId == parent) referenceKey(s.number),
    };
    if (!used.contains(referenceKey(section.number)))
      return section.copyWith(parentId: parent);
    var next = 1;
    while (used.contains('$next')) {
      next++;
    }
    return section.copyWith(parentId: parent, number: '$next');
  }

  ArrangeSheets moveSection(String id, String parent, {String? before}) {
    final section = tree.byId[id] ?? (throw SectionTree.invalid);
    final others = tree.ordered.where((s) => s.id != id).toList();
    final index =
        before == null
            ? others.length
            : others.indexWhere((s) => s.id == before && s.parentId == parent);
    if (index < 0) throw SectionTree.invalid;
    others.insert(index, _relocate(section, parent, others));
    return _plan(others);
  }

  ArrangeSheets deleteSection(String id) {
    final removed = tree.byId[id] ?? (throw SectionTree.invalid);
    final remaining =
        tree.ordered.where((s) => s.id != id && s.parentId != id).toList();
    for (final child in tree.children[id] ?? const <SheetSection>[]) {
      remaining.add(_relocate(child, removed.parentId, remaining));
    }
    return _plan(
      remaining,
      moved: {
        for (final page in project.pages)
          if (page.sectionId == id) page.id: removed.parentId,
      },
    );
  }

  ArrangeSheets renumber({
    int start = 1,
    int step = 1,
    bool perStructure = false,
    bool subpages = true,
    bool sections = false,
    String? separator,
  }) {
    if (start < 1 || start > 1000000 || step < 1 || step > 1000000) {
      throw const EcadException(
        Msg.invalidNumberingStep,
        code: 'invalid_numbering',
      );
    }
    final counts = <String, int>{};
    final result = [
      for (final section in tree.ordered)
        if (sections)
          section.copyWith(
            number:
                counts
                    .update(section.parentId, (n) => n + 1, ifAbsent: () => 1)
                    .toString(),
          )
        else
          section,
    ];
    final target = SectionTree(result, separator ?? tree.separator);
    final locked = {
      for (final p in project.pages)
        if (p.locked) referenceKey(fullPageDesignation(p)),
    };
    final counters = <(String, String, String), int>{};
    final numbers = <String, String>{};
    final suffix = RegExp(r'^([0-9]+)(\.[a-zA-Z0-9]+)$');
    final families =
        <(String, String, String, String), List<(Sheet, String)>>{};
    for (final page in project.pages) {
      if (page.locked) continue;
      final local = tree.localNumber(page);
      final match = subpages ? suffix.firstMatch(local) : null;
      final key = (
        page.sectionId,
        page.structure.key,
        referenceKey(page.documentCode),
        match?[1] ?? local,
      );
      (families[key] ??= []).add((page, match?[2] ?? ''));
    }
    // A subpage can appear first, and a locked label can block any family member.
    for (final entry in families.entries) {
      final (section, structure, code, _) = entry.key;
      final group = (
        section,
        perStructure ? structure : '',
        perStructure ? code : '',
      );
      final prefix = target.prefix(section);
      int next;
      do {
        next = counters.update(group, (v) => v + step, ifAbsent: () => start);
      } while (entry.value.any(
        (member) => locked.contains(
          referenceKey(
            fullPageDesignation(member.$1, number: '$prefix$next${member.$2}'),
          ),
        ),
      ));
      for (final (page, suffix) in entry.value) {
        numbers[page.id] = '$next$suffix';
      }
    }
    return _plan(
      result,
      separator: separator,
      number: (page, _) => numbers[page.id]!,
    );
  }

  ArrangeSheets _plan(
    List<SheetSection> sections, {
    String? separator,
    List<Sheet>? pages,
    Map<String, String> moved = const {},
    String Function(Sheet, String)? number,
  }) {
    final target = SectionTree(sections, separator ?? tree.separator);
    final groups = <String, List<Sheet>>{};
    final reserved = {
      for (final page in project.pages)
        if (page.locked) referenceKey(fullPageDesignation(page)),
    };
    final nextFree = <(String, String, String), int>{};
    final positions = <String, SheetPosition>{};
    SheetPosition position(Sheet page) {
      final id = moved[page.id] ?? page.sectionId;
      if (page.locked) {
        if (page.sectionId != id)
          throw const EcadException(Msg.lockedSheetEdit, code: 'locked_sheet');
        return (id: page.id, sectionId: id, number: page.number);
      }
      final prefix = target.prefix(id);
      var local = tree.localNumber(page);
      if (page.sectionId.isEmpty &&
          id.isNotEmpty &&
          local.startsWith(prefix) &&
          local.length > prefix.length) {
        local = local.substring(prefix.length);
      }
      var value = prefix + (number?.call(page, local) ?? local);
      String key() => referenceKey(fullPageDesignation(page, number: value));
      if (!reserved.add(key()) && id != page.sectionId) {
        final scope = (id, page.structure.key, referenceKey(page.documentCode));
        var i = nextFree[scope] ?? 1;
        do {
          value = '$prefix${i++}';
        } while (!reserved.add(key()));
        nextFree[scope] = i;
      }
      return (id: page.id, sectionId: id, number: value);
    }

    for (final page in pages ?? project.pages) {
      final id = moved[page.id] ?? page.sectionId;
      (groups[id] ??= []).add(page);
      if (id == page.sectionId) positions[page.id] = position(page);
    }
    return ArrangeSheets(target.ordered, target.separator, [
      for (final id in ['', for (final section in target.ordered) section.id])
        for (final page in groups[id] ?? const <Sheet>[])
          positions[page.id] ?? position(page),
    ]);
  }
}
