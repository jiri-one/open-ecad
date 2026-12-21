// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'bom.dart';
import 'model.dart';
import 'resolver.dart';
import 'validation.dart';

typedef ContentsRow =
    ({
      Sheet sheet,
      String designation,
      List<SheetSection> sections,
      List<String> componentIds,
    });

typedef SectionUse =
    ({SheetSection section, String number, List<Sheet> sheets});
typedef DocumentUse = ({String code, List<Sheet> sheets});
typedef IdentifierUse =
    ({
      StructureAspect aspect,
      String designation,
      List<Sheet> sheets,
      List<Component> components,
      List<TerminalStrip> strips,
    });

final class StructureReport {
  factory StructureReport(EcadProject project) =>
      _cache[project] ??= StructureReport._(project);
  static final _cache = Expando<StructureReport>();

  StructureReport._(EcadProject project) {
    requireValidProject(project);
    final tree = SectionTree(project.sections, project.pageSeparator);
    final pages = <String, List<Sheet>>{};
    final codes = <String, List<Sheet>>{};
    final identifiers = <String, _Usage>{};
    Iterable<_Usage> uses(StructureContext context) sync* {
      for (final (i, path) in context.paths.indexed) {
        if (path.isEmpty) continue;
        final aspect = StructureAspect.values[i];
        final name = aspect.label(path);
        yield identifiers[referenceKey(name)] ??= _Usage(aspect, name);
      }
    }

    final rows = <ContentsRow>[];
    for (final sheet in project.pages) {
      final path = <SheetSection>[];
      for (var id = sheet.sectionId; id.isNotEmpty;) {
        final section = tree.byId[id]!;
        path.add(section);
        (pages[id] ??= []).add(sheet);
        id = section.parentId;
      }
      if (sheet.documentCode.isNotEmpty) {
        (codes[referenceKey(sheet.documentCode)] ??= []).add(sheet);
      }
      for (final row in uses(sheet.structure)) {
        row.sheets.add(sheet);
      }
      rows.add((
        sheet: sheet,
        designation: fullPageDesignation(sheet),
        sections: List.unmodifiable(path.reversed),
        componentIds: List.unmodifiable({
          for (final device in sheet.devices) device.componentId,
        }),
      ));
    }
    final resolver = ProjectResolver(project);
    for (final c in project.components) {
      for (final row in uses(resolver.contextFor(c))) {
        row.components.add(c);
      }
    }
    for (final strip in project.terminalStrips) {
      for (final row in uses(strip.reference.context)) {
        row.strips.add(strip);
      }
    }
    contents = List.unmodifiable(rows);
    sections = List.unmodifiable([
      for (final section in tree.ordered)
        (
          section: section,
          number: tree.fullNumber(section.id),
          sheets: List<Sheet>.unmodifiable(pages[section.id] ?? const []),
        ),
    ]);
    documents = List.unmodifiable([
      for (final sheets in codes.values)
        (
          code: sheets.first.documentCode,
          sheets: List<Sheet>.unmodifiable(sheets),
        ),
    ]);
    final sorted =
        identifiers.values.toList()..sort((a, b) {
          final order = a.aspect.index.compareTo(b.aspect.index);
          if (order != 0) return order;
          final name = naturalCompare(a.name, b.name);
          return name != 0 ? name : a.name.compareTo(b.name);
        });
    this.identifiers = List.unmodifiable(sorted.map((u) => u.row));
  }

  late final List<ContentsRow> contents;
  late final List<SectionUse> sections;
  late final List<IdentifierUse> identifiers;
  late final List<DocumentUse> documents;
}

final class _Usage {
  _Usage(this.aspect, this.name);

  final StructureAspect aspect;
  final String name;
  final sheets = <Sheet>[];
  final components = <Component>[];
  final strips = <TerminalStrip>[];

  IdentifierUse get row => (
    aspect: aspect,
    designation: name,
    sheets: List.unmodifiable(sheets),
    components: List.unmodifiable(components),
    strips: List.unmodifiable(strips),
  );
}
