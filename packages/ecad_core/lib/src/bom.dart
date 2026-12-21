// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'article_relations.dart';
import 'batched_sort.dart';
import 'cabinet_analysis.dart';
import 'cabinet_routing.dart';
import 'catalog.dart';
import 'harness.dart';
import 'model.dart';
import 'potentials.dart';
import 'printed_text.dart';
import 'resolver.dart';
import 'validation.dart';
import 'wiring_reports.dart';

part 'installation_reports.dart';
part 'purchase.dart';
part 'report_projection.dart';
part 'wiring_tables.dart';

class QuantityTotal {
  QuantityTotal({
    required this.knownBaseUnits,
    Set<String> unknownComponentIds = const {},
  }) : unknownComponentIds = Set.unmodifiable(unknownComponentIds);
  final int knownBaseUnits;
  final Set<String> unknownComponentIds;
  bool get isKnown => unknownComponentIds.isEmpty;
  String display(QuantityUnit unit, [String? language]) {
    final known = _quantityCell(
      Quantity.formatBaseUnits(unit, knownBaseUnits),
      language,
    );
    return isKnown
        ? known
        : knownBaseUnits == 0
        ? Msg.unspecified.render(language)
        : Msg.partiallySpecified(known).render(language);
  }
}

String _quantityCell(String? amount, String? language) =>
    amount == null
        ? Msg.unspecified.render(language)
        : Languages.decimal(amount, language ?? Languages.current);

class BomArticleRow {
  BomArticleRow({
    required this.rowKey,
    required this.article,
    required this.unit,
    required List<String> componentIds,
    required List<String> purchaseComponentIds,
    required List<String> designations,
    required this.installed,
    required this.spare,
    required this.available,
    required this.included,
    required this.toPurchase,
    required this.requiredTotal,
  }) : componentIds = List.unmodifiable(componentIds),
       purchaseComponentIds = List.unmodifiable(purchaseComponentIds),
       designations = List.unmodifiable(designations);
  final String rowKey;
  final Article? article;
  String? get articleId => article?.id;
  final QuantityUnit unit;
  final List<String> componentIds;
  final List<String> purchaseComponentIds;
  final List<String> designations;
  final QuantityTotal installed;
  final QuantityTotal spare;
  final QuantityTotal available;
  final QuantityTotal included;
  final QuantityTotal toPurchase;
  final QuantityTotal requiredTotal;
  bool get articleComplete => article?.complete ?? false;

  int _packsForKnownDemand(int size) {
    final total = toPurchase.knownBaseUnits;
    return total == 0 ? 0 : (total - 1) ~/ size + 1;
  }

  int? get packsToPurchase {
    final size = article?.packSize?.baseUnits;
    if (size == null || !article!.validPackSize || !toPurchase.isKnown)
      return null;
    return _packsForKnownDemand(size);
  }

  int get _minimumOrder {
    final size = article?.packSize?.baseUnits;
    return size == null
        ? toPurchase.knownBaseUnits
        : _packsForKnownDemand(size) * size;
  }

  int? get orderBaseUnits => toPurchase.isKnown ? _minimumOrder : null;

  int? get surplusBaseUnits {
    final ordered = orderBaseUnits;
    return ordered == null ? null : ordered - toPurchase.knownBaseUnits;
  }
}

class ComponentRow {
  ComponentRow({
    required this.component,
    required this.article,
    required List<({String sheetId, String deviceId})> occurrences,
    required List<String> mountingSheetIds,
    required this.layoutId,
    required this.placementId,
    required this.includedInDesignation,
  }) : occurrences = List.unmodifiable(occurrences),
       mountingSheetIds = List.unmodifiable(mountingSheetIds);
  ComponentRow._withText(ComponentRow row, this.component)
    : article = row.article,
      occurrences = row.occurrences,
      mountingSheetIds = row.mountingSheetIds,
      layoutId = row.layoutId,
      placementId = row.placementId,
      includedInDesignation = row.includedInDesignation;
  final Component component;
  final Article? article;
  final List<({String sheetId, String deviceId})> occurrences;
  final List<String> mountingSheetIds;
  final String? layoutId;
  final String? placementId;
  final String? includedInDesignation;
  bool get hasRepresentation =>
      occurrences.isNotEmpty || mountingSheetIds.isNotEmpty;
}

class BomProjection {
  BomProjection._(
    this._project, {
    required List<BomArticleRow> articles,
    required List<ComponentRow> components,
  }) : articles = List.unmodifiable(articles),
       components = List.unmodifiable(components);
  BomProjection._reuse(this._project, BomProjection old, Component? edit)
    : articles = old.articles,
      _purchase = old._purchase,
      _breakdown = old._breakdown,
      components =
          edit == null
              ? old.components
              : List.unmodifiable([
                for (final row in old.components)
                  if (row.component.id == edit.id)
                    ComponentRow._withText(row, edit)
                  else
                    row,
              ]);
  final EcadProject _project;
  int get sourceRevision => _project.revision;
  final List<BomArticleRow> articles;
  final List<ComponentRow> components;
  late final Map<String, ComponentRow> componentsById = Map.unmodifiable({
    for (final row in components) row.component.id: row,
  });
  late final InstallationReports installation = InstallationReports._(this);
  // Checking printable characters reads the report cells before validation ends.
  late final List<Diagnostic> diagnostics = List.unmodifiable(
    validateProject(_project),
  );
  PurchaseSummary? _purchase;
  PurchaseSummary get purchase {
    for (final _ in _preparePurchase()) {}
    return _purchase!;
  }

  Iterable<void> _preparePurchase() sync* {
    if (_purchase != null) return;
    final summary = PurchaseSummary._();
    yield* summary._prepare(articles);
    _purchase ??= summary;
  }

  List<ArticleRequirement>? _breakdown;
  List<ArticleRequirement> get breakdown {
    for (final _ in _prepareBreakdown()) {}
    return _breakdown!;
  }

  Iterable<void> _prepareBreakdown() sync* {
    if (_breakdown != null) return;
    final rows = <ArticleRequirement>[];
    for (final row in ArticleRelations(
      _project,
    ).requirementSteps(_billItems(_project))) {
      if (row != null) rows.add(row);
      yield null;
    }
    yield* _sortRows(rows, _compareRequirements);
    _breakdown ??= List.unmodifiable(rows);
  }
}

int _compareRequirements(ArticleRequirement a, ArticleRequirement b) {
  final order = _compareArticles(a.article, b.article);
  if (order != 0) return order;
  final id = a.article.id.compareTo(b.article.id);
  return id != 0 ? id : a.role.index.compareTo(b.role.index);
}

int _compareComponents(Map<String, String> labels, Component a, Component b) {
  final order = naturalCompare(labels[a.id]!, labels[b.id]!);
  return order != 0 ? order : a.id.compareTo(b.id);
}

class _Total {
  int known = 0;
  final unknown = <String>{};
  void add(Component c) {
    final n = c.quantity.baseUnits;
    if (n == null) {
      unknown.add(c.id);
    } else {
      known += n;
    }
  }

  QuantityTotal build() =>
      QuantityTotal(knownBaseUnits: known, unknownComponentIds: unknown);
}

class _ArticleRow {
  _ArticleRow(this.key, this.article, this.unit);
  final String key;
  final Article? article;
  final QuantityUnit unit;
  final ids = <String>[];
  final purchaseIds = <String>[];
  final designations = <String>[];
  final installed = _Total(),
      spare = _Total(),
      available = _Total(),
      included = _Total(),
      purchase = _Total(),
      total = _Total();
  void add(Component c, String designation) {
    if (c is! _HarnessMaterial) ids.add(c.id);
    if (designation.isNotEmpty) designations.add(designation);
    total.add(c);
    (c.usage == ComponentUsage.installed ? installed : spare).add(c);
    switch (c.procurement.source) {
      case ProcurementSource.available:
        available.add(c);
      case ProcurementSource.included:
        included.add(c);
      case ProcurementSource.purchase:
        if (c is! _HarnessMaterial) purchaseIds.add(c.id);
        purchase.add(c);
    }
  }

  Iterable<Null> sortMembers() sync* {
    if (ids.length < 2) return;
    yield* _sortRows(ids, (a, b) => a.compareTo(b));
    yield* _sortRows(purchaseIds, (a, b) => a.compareTo(b));
    yield* _sortRows(designations, (a, b) {
      final n = naturalCompare(a, b);
      return n != 0 ? n : a.compareTo(b);
    });
  }

  BomArticleRow build() => BomArticleRow(
    rowKey: key,
    article: article,
    unit: unit,
    componentIds: ids,
    purchaseComponentIds: purchaseIds,
    designations: designations,
    installed: installed.build(),
    spare: spare.build(),
    available: available.build(),
    included: included.build(),
    toPurchase: purchase.build(),
    requiredTotal: total.build(),
  );
}

final _projections = Expando<BomProjection>();

typedef BomChange = ({BomArticleRow row, String before, String after});

Iterable<BomChange> bomChanges(EcadProject before, EcadProject after) =>
    bomChangeSteps(before, after).whereType<BomChange>();

final class _HarnessMaterial extends Component {
  _HarnessMaterial(
    WireHarness h,
    HarnessBranch b,
    HarnessPart p,
    int lengthMm,
    String language,
  ) : super(
        id: '@harness/${b.id}/${p.kind.name}/${p.wireId ?? ''}',
        designation: '${h.name} / ${b.name}',
        kind: ComponentKind.material,
        description: p.kind.label.render(language),
        articleId: p.articleId,
        quantity: p.quantity(lengthMm),
      );
}

Iterable<Component> _harnessMaterials(EcadProject project) sync* {
  for (final h in project.harnesses) {
    late final view = HarnessIndex(project).topology(h);
    for (final b in h.branches) {
      for (final p in b.parts) {
        yield _HarnessMaterial(
          h,
          b,
          p,
          b.useRoute &&
                  p.kind.unit == QuantityUnit.metre &&
                  project.mountingLayouts.isNotEmpty
              ? view.lengthOf(b)
              : b.lengthMm,
          project.documentLanguage,
        );
      }
    }
  }
}

Iterable<Component> _billItems(EcadProject project) =>
    project.components.followedBy(_harnessMaterials(project));

void _addToBill(
  Map<String, _ArticleRow> grouped,
  Component c,
  Article? article,
  String label,
) {
  if (c.auxiliaryOnly) return;
  final key =
      article == null
          ? 'component:${c.id}'
          : 'article:${article.id}:${c.quantity.unit.name}';
  grouped
      .putIfAbsent(key, () => _ArticleRow(key, article, c.quantity.unit))
      .add(c, label);
}

Iterable<BomChange?> bomChangeSteps(
  EcadProject before,
  EcadProject after,
) sync* {
  if (identical(before, after)) return;
  final old = <String, _ArticleRow>{}, next = <String, _ArticleRow>{};
  var work = 0;
  for (final (project, rows) in [(before, old), (after, next)]) {
    for (final _ in validateProjectStructure(project)) {
      yield null;
    }
    if (project.hasRoutedHarnessMaterials)
      yield* HarnessIndex(project).prepare().map((_) => null);
    final resolver = ProjectResolver(project);
    for (final c in _billItems(project)) {
      _addToBill(
        rows,
        c,
        resolver.articles[c.articleId],
        resolver.fullDesignation(c),
      );
      if (++work % 32 == 0) yield null;
    }
  }
  String amount(_ArticleRow? row) =>
      row == null ? '0' : row.total.build().display(row.unit);
  final previousRows = <BomChange>[], addedRows = <BomChange>[];
  for (final key in {...old.keys, ...next.keys}) {
    if (++work % 32 == 0) yield null;
    final previous = old[key], current = next[key];
    if (previous != null &&
        current != null &&
        previous.unit == current.unit &&
        previous.total.known == current.total.known &&
        previous.total.unknown.isEmpty == current.total.unknown.isEmpty)
      continue;
    final a = amount(previous), b = amount(current);
    if (a == b) continue;
    final row = current ?? previous!;
    yield* row.sortMembers();
    (previous == null ? addedRows : previousRows).add((
      row: row.build(),
      before: a,
      after: b,
    ));
  }
  for (final changes in [previousRows, addedRows]) {
    yield* _sortRows(changes, (a, b) => _compareRows(a.row, b.row));
    yield* changes;
  }
}

String _componentCell(
  ProjectResolver resolver,
  Component component, {
  bool unassigned = false,
}) {
  final label = resolver.fullDesignation(component);
  final designation = unassigned ? label.trim() : label;
  return [
    if (unassigned && designation.isEmpty) component.id else designation,
    unassigned ? component.description.trim() : component.description,
  ].where((s) => s.isNotEmpty).join(' · ');
}

void reuseReportData(EcadProject before, EcadProject after, Component? edit) {
  final old = _projections[before];
  if (old == null) return;
  final projection =
      _projections[after] ??= BomProjection._reuse(after, old, edit);
  if (_projectedTables[before] case final tables? when edit == null) {
    _projectedTables[after] ??= {
      for (final entry in tables.entries)
        entry.key: ReportData._reuse(projection, entry.value, entry.value.rows),
    };
  }
  final cached = _reportData[before];
  if (cached == null) return;
  final next = _reportData[after] ??= {};
  final resolver = ProjectResolver(after);
  for (final entry in cached.entries) {
    final data = entry.value;
    if (edit != null && BomReportKind.wiringReports.contains(data.spec.kind))
      continue;
    var rows = data.rows;
    if (edit != null && !edit.auxiliaryOnly) {
      final kind = data.spec.kind;
      final parts = kind == BomReportKind.components;
      if (parts ||
          (kind != BomReportKind.breakdown && edit.articleId == null)) {
        final key = parts ? edit.id : 'component:${edit.id}';
        final index = rows.indexWhere((r) => r.sourceKey == key);
        if (index >= 0) {
          final row = rows[index];
          final cells = [...row.cells];
          cells[parts ? 0 : 2] = _componentCell(
            resolver,
            edit,
            unassigned: !parts,
          );
          if (parts) cells.last = edit.note;
          if (!sameJson(row.cells, cells)) {
            final changed = [...rows];
            changed[index] = ReportRow._(
              sourceKey: key,
              componentIds: row.componentIds,
              amounts: row._amounts,
              cells: cells,
            );
            rows = List.unmodifiable(changed);
          }
        }
      }
    }
    next[entry.key] = ReportData._reuse(projection, data, rows);
  }
}

BomProjection buildBom(EcadProject project) {
  if (_projections[project] == null) {
    for (final _ in _prepareBom(project)) {}
  }
  return _projections[project]!;
}

// One uncancellable sort of a large parts list can block a complete frame.
Iterable<Null> _sortRows<T>(List<T> rows, Comparator<T> compare) sync* {
  const block = 128;
  if (rows.length <= block) {
    rows.sort(compare);
    return;
  }
  for (var start = 0; start < rows.length; start += block) {
    final end = (start + block).clamp(0, rows.length);
    rows.setRange(start, end, rows.sublist(start, end)..sort(compare));
    yield null;
  }
  final scratch = rows.toList();
  for (var width = block; width < rows.length; width *= 2) {
    for (var start = 0; start + width < rows.length; start += 2 * width) {
      final mid = start + width;
      final end = (mid + width).clamp(0, rows.length);
      var left = start, right = mid;
      for (var i = start; i < end; i++) {
        scratch[i] =
            right == end || left < mid && compare(rows[left], rows[right]) <= 0
                ? rows[left++]
                : rows[right++];
        if (i % block == block - 1) yield null;
      }
      rows.setRange(start, end, scratch, start);
    }
  }
}

Iterable<void> _prepareBom(EcadProject project) sync* {
  if (_projections[project] != null) return;
  yield* validateProjectStructure(project, forPrinting: true);
  final resolver = ProjectResolver(project);
  yield* resolver.prepareAddresses();
  final articles = resolver.articles;
  final components = resolver.components;
  final occurrences = <String, List<({String sheetId, String deviceId})>>{};
  final views = <String, List<Sheet>>{};
  final visiblePlacements = <String, List<String>>{};
  final placements = <String, ({String layoutId, String placementId})>{};
  for (final sheet in project.pages) {
    for (final device in sheet.devices) {
      yield null;
      occurrences.putIfAbsent(device.componentId, () => []).add((
        sheetId: sheet.id,
        deviceId: device.id,
      ));
    }
    if (sheet.mountingView case final view?)
      views.putIfAbsent(view.layoutId, () => []).add(sheet);
    yield null;
  }
  for (final layout in project.mountingLayouts) {
    for (final p in layout.placements) {
      yield null;
      placements[p.componentId] = (layoutId: layout.id, placementId: p.id);
      final bounds = resolver.mountingBounds(p)!;
      visiblePlacements[p.componentId] = [
        for (final sheet in views[layout.id] ?? <Sheet>[])
          if (!sheet.mountingView!.projection.holesOnly &&
              visibleInMountingView(bounds, sheet))
            sheet.id,
      ];
    }
  }
  final surfaceViews = <String, List<String>>{};
  for (final layout in project.mountingLayouts) {
    void include(String id, RectUnits bounds, {bool support = false}) {
      surfaceViews.putIfAbsent(id, () => []).addAll([
        for (final sheet in views[layout.id] ?? <Sheet>[])
          if ((support || !sheet.mountingView!.projection.holesOnly) &&
              visibleInMountingView(bounds, sheet))
            sheet.id,
      ]);
    }

    for (final id
        in {
          layout.surfaceComponentId,
          layout.enclosureComponentId,
        }.whereType<String>()) {
      include(
        id,
        RectUnits(x: 0, y: 0, width: layout.widthMm, height: layout.heightMm),
        support: true,
      );
    }
    for (final d in CabinetAnalysis(resolver, layout).ducts) {
      include(d.duct.materialComponentId, d.bounds);
    }
    for (final b in layout.busbars) {
      if (b.materialComponentId case final id?) include(id, b.bounds);
    }
    for (final r in layout.rails) {
      if (r.materialComponentId case final id?) include(id, r.bounds);
    }
  }
  final grouped = <String, _ArticleRow>{};
  final rows = <ComponentRow>[];
  final labels = <String, String>{};
  for (final c in project.components) {
    yield null;
    final label = labels[c.id] = resolver.fullDesignation(c);
    final article = articles[c.articleId];
    _addToBill(grouped, c, article, label);
    final placement = placements[c.id];
    rows.add(
      ComponentRow(
        component: c,
        article: article,
        occurrences: occurrences[c.id] ?? [],
        mountingSheetIds:
            {...?visiblePlacements[c.id], ...?surfaceViews[c.id]}.toList(),
        layoutId: placement?.layoutId,
        placementId: placement?.placementId,
        includedInDesignation:
            components[c.procurement.includedInComponentId] == null
                ? null
                : resolver.fullDesignation(
                  components[c.procurement.includedInComponentId]!,
                ),
      ),
    );
    yield null;
  }
  if (project.hasRoutedHarnessMaterials) yield* HarnessIndex(project).prepare();
  for (final c in _harnessMaterials(project)) {
    _addToBill(grouped, c, articles[c.articleId], c.designation!);
    yield null;
  }
  yield* _sortRows(
    rows,
    (a, b) => _compareComponents(labels, a.component, b.component),
  );
  final result = <BomArticleRow>[];
  yield* _finishGroups(grouped.values, result);
  _projections[project] ??= BomProjection._(
    project,
    articles: result,
    components: rows,
  );
}

List<BomArticleRow> _groupArticles(
  ProjectResolver resolver,
  Iterable<Component> components,
) {
  final grouped = <String, _ArticleRow>{};
  for (final c in components) {
    final article = resolver.articles[c.articleId];
    if (!c.auxiliaryOnly) {
      final key =
          article == null
              ? 'component:${c.id}'
              : 'article:${article.id}:${c.quantity.unit.name}';
      grouped
          .putIfAbsent(key, () => _ArticleRow(key, article, c.quantity.unit))
          .add(c, resolver.fullDesignation(c));
    }
  }
  final result = <BomArticleRow>[];
  for (final _ in _finishGroups(grouped.values, result)) {}
  return result;
}

Iterable<void> _finishGroups(
  Iterable<_ArticleRow> groups,
  List<BomArticleRow> result,
) sync* {
  for (final row in groups) {
    yield null;
    yield* row.sortMembers();
    result.add(row.build());
  }
  yield* _sortRows(result, _compareRows);
}

int _compareRows(BomArticleRow a, BomArticleRow b) {
  if (a.article == null && b.article != null) return 1;
  if (a.article != null && b.article == null) return -1;
  final item = _compareArticles(a.article, b.article);
  if (item != 0) return item;
  final order = naturalCompare(
    a.designations.join(','),
    b.designations.join(','),
  );
  if (order != 0) return order;
  return a.rowKey.compareTo(b.rowKey);
}

int _compareArticles(Article? a, Article? b) {
  final maker = naturalCompare(a?.manufacturer ?? '', b?.manufacturer ?? '');
  if (maker != 0) return maker;
  final part = naturalCompare(a?.partNumber ?? '', b?.partNumber ?? '');
  return part != 0 ? part : naturalCompare(a?.name ?? '', b?.name ?? '');
}

bool _digit(int code) => code >= 48 && code <= 57;

int _runEnd(String text, int start, bool numeric) {
  var end = start + 1;
  while (end < text.length && _digit(text.codeUnitAt(end)) == numeric) {
    end++;
  }
  return end;
}

int naturalCompare(String a, String b) {
  if (a == b) return 0;
  final left = a.toLowerCase(), right = b.toLowerCase();
  var i = 0, j = 0;
  while (i < left.length && j < right.length) {
    final numeric = _digit(left.codeUnitAt(i));
    if (numeric != _digit(right.codeUnitAt(j))) {
      return left.codeUnitAt(i).compareTo(right.codeUnitAt(j));
    }
    final endA = _runEnd(left, i, numeric);
    final endB = _runEnd(right, j, numeric);
    if (numeric) {
      while (i < endA && left.codeUnitAt(i) == 48) {
        i++;
      }
      while (j < endB && right.codeUnitAt(j) == 48) {
        j++;
      }
      final length = (endA - i).compareTo(endB - j);
      if (length != 0) return length;
    }
    while (i < endA && j < endB) {
      final order = left.codeUnitAt(i++).compareTo(right.codeUnitAt(j++));
      if (order != 0) return order;
    }
    if (i < endA) return 1;
    if (j < endB) return -1;
  }
  return (left.length - i).compareTo(right.length - j);
}

String reportKindTitle(BomReportKind kind, String language) => switch (kind) {
  BomReportKind.articles => Msg.billOfMaterials.render(language),
  BomReportKind.components => Msg.componentList.render(language),
  BomReportKind.breakdown => Msg.partsBreakdown.render(language),
  BomReportKind.harnesses => Msg.harnesses.render(language),
  BomReportKind.harnessBranches => Msg.harnessBranches.render(language),
  BomReportKind.harnessParts => Msg.harnessParts.render(language),
  BomReportKind.cables => Msg.cablesReport.render(language),
  BomReportKind.cableCores => Msg.cableCoresReport.render(language),
  BomReportKind.wiring => Msg.wiringReport.render(language),
  BomReportKind.terminals => Msg.terminalsReport.render(language),
  BomReportKind.connectionPoints => Msg.connectionPointsReport.render(language),
  BomReportKind.potentials => Msg.potentialsReport.render(language),
  BomReportKind.labels => Msg.labelsReport.render(language),
  BomReportKind.mountingMaterials => Msg.mountingMaterialsReport.render(
    language,
  ),
  BomReportKind.purchase => Msg.purchaseReport.render(language),
};

enum ReportRowKind { item, group, subtotal, total }

class ReportRow {
  ReportRow._({
    required this.sourceKey,
    required List<String> componentIds,
    required List<String> cells,
    this.kind = ReportRowKind.item,
    List<_Amount> amounts = const [],
  }) : _amounts = amounts,
       componentIds = List.unmodifiable(componentIds),
       cells = List.unmodifiable(cells);
  final ReportRowKind kind;
  final List<_Amount> _amounts;
  final String sourceKey;
  final List<String> componentIds;
  final List<String> cells;

  Map<String, Object> toJson() => {
    'sourceKey': sourceKey,
    if (kind != ReportRowKind.item) 'rowKind': kind.name,
    'componentIds': componentIds,
    'cells': cells,
  };
}

String reportCsv(List<String> columns, Iterable<ReportRow> rows) =>
    reportCsvLines(columns, rows).join();

Iterable<String> reportCsvLines(
  List<String> columns,
  Iterable<ReportRow> rows,
) sync* {
  String cell(String value) {
    final text = csvCellText(value);
    return '"${text.replaceAll('"', '""')}"';
  }

  String line(List<String> cells) => cells.map(cell).join(',');
  yield '${line(columns)}\r\n';
  for (final row in rows) {
    yield '${line(row.cells)}\r\n';
  }
}

abstract interface class ReportTable {
  List<String> get columns;
  List<ReportRow> get rows;
  Map<String, Object> get header;
}

class ReportData implements ReportTable {
  ReportData._(
    this._source, {
    required this.sheetId,
    required this.spec,
    this.diagramNote,
    this.totalDiagramLengthMm,
    List<String>? columns,
    required List<ReportRow> rows,
  }) : columns = List.unmodifiable(
         columns ??
             spec.availableFields.keys.map(
               (f) => f.labelText.render(_source._project.documentLanguage),
             ),
       ),
       rows = List.unmodifiable(rows),
       sourceRevision = _source.sourceRevision;
  ReportData._forSheet(ReportData data, Sheet sheet, this.sourceRevision)
    : sheetId = sheet.id,
      spec = sheet.report!,
      diagramNote = data.diagramNote,
      totalDiagramLengthMm = data.totalDiagramLengthMm,
      _source = data._source,
      columns = data.columns,
      rows = data.rows;
  ReportData._reuse(this._source, ReportData old, this.rows)
    : sheetId = old.sheetId,
      spec = old.spec,
      diagramNote = old.diagramNote,
      totalDiagramLengthMm = old.totalDiagramLengthMm,
      sourceRevision = _source.sourceRevision,
      columns = old.columns;
  final BomProjection _source;
  final int sourceRevision;
  final String sheetId;
  final BomTableSpec spec;
  final String? diagramNote;
  final double? totalDiagramLengthMm;
  final List<String> columns;
  final List<ReportRow> rows;
  List<Diagnostic> get diagnostics => _source.diagnostics;
  late final List<ReportColumn> layout = List.unmodifiable(
    spec.visibleColumns(_source._project),
  );
  late final int deviceColumn = layout.indexWhere(
    (c) => c.field == ReportField.device,
  );

  Map<String, Object> get header => {
    'kind': spec.kind.name,
    'language': _source._project.documentLanguage,
    'columns': columns,
    'fields': [for (final c in layout) c.field.name],
    'availableFields': [for (final f in spec.availableFields.keys) f.name],
    'sheetId': sheetId,
    if (diagramNote != null) 'diagramNote': diagramNote!,
    if (totalDiagramLengthMm != null)
      'totalDiagramLengthMm': totalDiagramLengthMm!,
    if (spec.template case final t?) 'template': t.toJson(),
  };

  ReportData forRevision(EcadProject project, Sheet sheet) {
    if (!identical(project.drawingKey, _source._project.drawingKey))
      throw ArgumentError.value(project);
    return sourceRevision == project.revision && sheet.id == sheetId
        ? this
        : ReportData._forSheet(this, sheet, project.revision);
  }
}

// Titles, notes and templates do not change the underlying rows.
final _reportData = Expando<Map<(BomReportKind, bool, bool), ReportData>>();

ReportData buildReport(
  EcadProject project,
  Sheet sheet, {
  bool forCsv = false,
}) {
  return prepareReport(project, sheet, forCsv: forCsv).last!;
}

Iterable<ReportData?> prepareReport(
  EcadProject project,
  Sheet sheet, {
  bool forCsv = false,
}) sync* {
  final spec = sheet.report;
  if (spec == null ||
      sheet.type != SheetType.billOfMaterials ||
      !identical(project.sheetById(sheet.id), sheet))
    throw const EcadException(
      Msg.reportSheetMustBelongToThisProject,
      code: 'invalid_report',
    );
  if (spec.template case final template?) {
    if (template.error(spec) case final error?) {
      throw EcadException(error, code: 'invalid_report');
    }
    final key = (spec.kind, spec.showPrices, jsonEncode(template.toJson()));
    final cache = _projectedTables[project] ??= {};
    if (cache[key] case final cached?) {
      yield cached.forRevision(project, sheet);
      return;
    }
    for (final raw in _prepareTable(project, sheet, spec, false)) {
      if (raw == null) {
        yield null;
      } else {
        for (final table in _projectRows(raw, template)) {
          if (table != null) cache[key] = table;
          yield table;
        }
      }
    }
    return;
  }
  yield* _prepareTable(project, sheet, spec, forCsv);
}

Iterable<ReportData?> _prepareTable(
  EcadProject project,
  Sheet sheet,
  BomTableSpec spec,
  bool forCsv,
) sync* {
  final wiring = BomReportKind.wiringReports.contains(spec.kind);
  final key = (spec.kind, spec.showPrices, forCsv && !wiring);
  final reports = _reportData[project] ??= {};
  if (reports[key] case final data?) {
    yield data.forRevision(project, sheet);
    return;
  }
  // The first marker body would otherwise load the whole symbol catalog.
  if (project.pages.any(
    (p) => p.devices.isNotEmpty || wiring && p.continuations.isNotEmpty,
  )) {
    for (final _ in SymbolCatalog.prepare()) {
      yield null;
    }
  }
  for (final _ in _prepareBom(project)) {
    yield null;
  }
  final language = project.documentLanguage;
  final bom = buildBom(project);
  if (wiring) {
    for (final table in prepareWiringTable(project, spec.kind)) {
      if (table == null) {
        yield null;
      } else {
        yield reports[key] = ReportData._(
          bom,
          sheetId: sheet.id,
          spec: spec,
          columns: table.columns,
          diagramNote: table.diagramNote,
          totalDiagramLengthMm: table.totalDiagramLengthMm,
          rows: table.rows,
        );
      }
    }
    return;
  }
  final resolver = ProjectResolver(project);
  final articleReport = spec.kind == BomReportKind.articles;
  String total(QuantityTotal value, QuantityUnit unit) {
    if (!forCsv) return value.display(unit, language);
    final known = Quantity.formatBaseUnits(unit, value.knownBaseUnits);
    if (value.isKnown) return known;
    return value.knownBaseUnits == 0 ? '' : '$known + ?';
  }

  String unit(QuantityUnit u) =>
      forCsv
          ? u.name
          : u == QuantityUnit.piece
          ? Msg.pcs.render(language)
          : 'm';
  String unassignedName(String id) =>
      _componentCell(resolver, resolver.components[id]!, unassigned: true);

  if (spec.kind == BomReportKind.breakdown) {
    for (final _ in bom._prepareBreakdown()) {
      yield null;
    }
    for (final step in _partsReport(bom, sheet, language, forCsv)) {
      if (step != null) reports[key] = step;
      yield step;
    }
    return;
  }
  if (spec.kind == BomReportKind.purchase) {
    for (final _ in bom._preparePurchase()) {
      yield null;
    }
    for (final step in _purchaseReport(
      bom,
      sheet,
      language,
      forCsv,
      unassignedName,
      unit,
      total,
    )) {
      if (step != null) reports[key] = step;
      yield step;
    }
    return;
  }
  final rows = <ReportRow>[];
  if (articleReport) {
    for (final r in bom.articles) {
      yield null;
      rows.add(
        ReportRow._(
          sourceKey: r.rowKey,
          componentIds: r.componentIds,
          amounts: [
            _Amount.total(ReportField.installed, r.installed, r.unit),
            _Amount.total(ReportField.spare, r.spare, r.unit),
            _Amount.total(ReportField.available, r.available, r.unit),
            _Amount.total(ReportField.included, r.included, r.unit),
            _Amount.total(ReportField.toPurchase, r.toPurchase, r.unit),
          ],
          cells: [
            r.article?.manufacturer ?? '',
            r.article?.partNumber ?? '',
            r.article == null
                ? unassignedName(r.componentIds.single)
                : _partName(r.article!),
            unit(r.unit),
            total(r.installed, r.unit),
            total(r.spare, r.unit),
            total(r.available, r.unit),
            total(r.included, r.unit),
            total(r.toPurchase, r.unit),
          ],
        ),
      );
    }
  } else {
    for (final r in bom.components) {
      if (r.component.auxiliaryOnly) continue;
      yield null;
      rows.add(
        ReportRow._(
          sourceKey: r.component.id,
          componentIds: [r.component.id],
          amounts: [_Amount.quantity(r.component.quantity)],
          cells: [
            _componentCell(resolver, r.component),
            r.article?.name ?? (forCsv ? '' : Msg.noArticle.render(language)),
            forCsv
                ? r.component.quantity.amount ?? ''
                : _quantityCell(r.component.quantity.amount, language),
            unit(r.component.quantity.unit),
            forCsv
                ? r.component.usage.name
                : r.component.usage == ComponentUsage.installed
                ? Msg.installed.render(language)
                : Msg.spare.render(language),
            forCsv
                ? r.component.procurement.source.name
                : switch (r.component.procurement.source) {
                  ProcurementSource.available => Msg.available.render(language),
                  ProcurementSource.included => Msg.included.render(language),
                  ProcurementSource.purchase => Msg.toPurchase.render(language),
                },
            r.includedInDesignation ??
                r.component.procurement.includedInComponentId ??
                '',
            r.component.location,
            {
              for (final id in [
                ...r.occurrences.map((o) => o.sheetId),
                ...r.mountingSheetIds,
              ])
                fullPageDesignation(project.sheetById(id)!),
            }.join(', '),
            r.component.note,
          ],
        ),
      );
    }
  }
  yield reports[key] = ReportData._(
    bom,
    sheetId: sheet.id,
    spec: spec,
    rows: rows,
  );
}
