// SPDX-License-Identifier: GPL-3.0-or-later
import 'article_relations.dart';
import 'batched_sort.dart';
import 'catalog.dart';
import 'model.dart';
import 'potentials.dart';
import 'resolver.dart';
import 'validation.dart';
import 'wiring_reports.dart';

part 'installation_reports.dart';
part 'purchase.dart';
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
    required List<Diagnostic> diagnostics,
  }) : articles = List.unmodifiable(articles),
       components = List.unmodifiable(components),
       diagnostics = List.unmodifiable(diagnostics);
  final EcadProject _project;
  int get sourceRevision => _project.revision;
  final List<BomArticleRow> articles;
  final List<ComponentRow> components;
  final List<Diagnostic> diagnostics;
  late final PurchaseSummary purchase = PurchaseSummary._(articles);
  late final Map<String, ComponentRow> componentsById = Map.unmodifiable({
    for (final row in components) row.component.id: row,
  });
  late final InstallationReports installation = InstallationReports._(this);
  late final List<ArticleRequirement> breakdown = _breakdown(
    _project.components,
  );

  List<ArticleRequirement> _breakdown(Iterable<Component> components) =>
      List.unmodifiable(
        ArticleRelations(_project).requirements(components)
          ..sort(_compareRequirements),
      );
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
    ids.add(c.id);
    if (designation.isNotEmpty) designations.add(designation);
    total.add(c);
    (c.usage == ComponentUsage.installed ? installed : spare).add(c);
    switch (c.procurement.source) {
      case ProcurementSource.available:
        available.add(c);
      case ProcurementSource.included:
        included.add(c);
      case ProcurementSource.purchase:
        purchaseIds.add(c.id);
        purchase.add(c);
    }
  }

  BomArticleRow build() => BomArticleRow(
    rowKey: key,
    article: article,
    unit: unit,
    componentIds: ids..sort(),
    purchaseComponentIds: purchaseIds..sort(),
    designations:
        designations..sort((a, b) {
          final n = naturalCompare(a, b);
          return n != 0 ? n : a.compareTo(b);
        }),
    installed: installed.build(),
    spare: spare.build(),
    available: available.build(),
    included: included.build(),
    toPurchase: purchase.build(),
    requiredTotal: total.build(),
  );
}

final _projections = Expando<BomProjection>();

BomProjection buildBom(EcadProject project) =>
    _projections[project] ??= _buildBom(project);

List<Diagnostic> _reportDiagnostics(EcadProject project) {
  final diagnostics = validateProject(project);
  final errors = diagnostics.where(
    (d) => d.severity == DiagnosticSeverity.error,
  );
  if (errors.isNotEmpty)
    throw EcadException(errors.first.text, code: errors.first.code);
  return diagnostics;
}

BomProjection _buildBom(EcadProject project) {
  final diagnostics = _reportDiagnostics(project);
  final resolver = ProjectResolver(project);
  final articles = resolver.articles;
  final occurrences = <String, List<({String sheetId, String deviceId})>>{};
  final views = <String, List<Sheet>>{};
  final visiblePlacements = <String, List<String>>{};
  final placements = <String, ({String layoutId, String placementId})>{};
  for (final sheet in project.pages) {
    for (final device in sheet.devices) {
      occurrences.putIfAbsent(device.componentId, () => []).add((
        sheetId: sheet.id,
        deviceId: device.id,
      ));
    }
    if (sheet.mountingView case final view?)
      views.putIfAbsent(view.layoutId, () => []).add(sheet);
  }
  for (final layout in project.mountingLayouts) {
    for (final p in layout.placements) {
      placements[p.componentId] = (layoutId: layout.id, placementId: p.id);
      final bounds = resolver.mountingBounds(p)!;
      visiblePlacements[p.componentId] = [
        for (final sheet in views[layout.id] ?? <Sheet>[])
          if (visibleInMountingView(bounds, sheet)) sheet.id,
      ];
    }
  }
  final surfaceViews = <String, List<String>>{};
  for (final layout in project.mountingLayouts) {
    if (layout.surfaceComponentId case final id?)
      surfaceViews.putIfAbsent(id, () => []).addAll([
        for (final sheet in views[layout.id] ?? <Sheet>[])
          if (visibleInMountingView(
            RectUnits(
              x: 0,
              y: 0,
              width: layout.widthMm,
              height: layout.heightMm,
            ),
            sheet,
          ))
            sheet.id,
      ]);
  }
  final rows = <ComponentRow>[];
  final labels = {
    for (final c in project.components) c.id: resolver.fullDesignation(c),
  };
  for (final c in project.components) {
    final article = articles[c.articleId];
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
        includedInDesignation: labels[c.procurement.includedInComponentId],
      ),
    );
  }
  rows.sort((a, b) => _compareComponents(labels, a.component, b.component));
  return BomProjection._(
    project,
    articles: _groupArticles(resolver, project.components, labels: labels),
    components: rows,
    diagnostics: diagnostics,
  );
}

List<BomArticleRow> _groupArticles(
  ProjectResolver resolver,
  Iterable<Component> components, {
  Map<String, String>? labels,
}) {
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
          .add(c, labels?[c.id] ?? resolver.fullDesignation(c));
    }
  }
  return grouped.values.map((r) => r.build()).toList()..sort((a, b) {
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
  });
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

class ReportRow {
  ReportRow({
    required this.sourceKey,
    required List<String> componentIds,
    required List<String> cells,
  }) : componentIds = List.unmodifiable(componentIds),
       cells = List.unmodifiable(cells);
  final String sourceKey;
  final List<String> componentIds;
  final List<String> cells;

  Map<String, Object> toJson() => {
    'sourceKey': sourceKey,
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
  final protect = RegExp(r"^['=+@\-\t\r\n]");
  String cell(String value) {
    final text = protect.hasMatch(value) ? "'$value" : value;
    return '"${text.replaceAll('"', '""')}"';
  }

  String line(List<String> cells) => cells.map(cell).join(',');
  yield '${line(columns)}\r\n';
  for (final row in rows) {
    yield '${line(row.cells)}\r\n';
  }
}

class ReportData {
  ReportData({
    required this.sourceRevision,
    required this.sheetId,
    required this.spec,
    required List<String> columns,
    required List<ReportRow> rows,
    required List<Diagnostic> diagnostics,
  }) : columns = List.unmodifiable(columns),
       rows = List.unmodifiable(rows),
       diagnostics = List.unmodifiable(diagnostics);
  ReportData._forSheet(ReportData data, Sheet sheet)
    : sheetId = sheet.id,
      spec = sheet.report!,
      sourceRevision = data.sourceRevision,
      columns = data.columns,
      rows = data.rows,
      diagnostics = data.diagnostics;
  final int sourceRevision;
  final String sheetId;
  final BomTableSpec spec;
  final List<String> columns;
  final List<ReportRow> rows;
  final List<Diagnostic> diagnostics;
}

// Titles and notes affect pagination only.
final _reportData = Expando<Map<(BomReportKind, bool, bool), ReportData>>();

Iterable<ReportData?> prepareReport(
  EcadProject project,
  Sheet sheet, {
  bool forCsv = false,
}) sync* {
  for (final _ in SymbolCatalog.prepare()) {
    yield null;
  }
  for (final _ in prepareProjectValidation(project)) {
    yield null;
  }
  final kind = sheet.report?.kind;
  if (kind != null && BomReportKind.wiringReports.contains(kind)) {
    for (final _ in prepareWiringTable(project, kind)) {
      yield null;
    }
  }
  yield buildReport(project, sheet, forCsv: forCsv);
}

ReportData buildReport(
  EcadProject project,
  Sheet sheet, {
  bool forCsv = false,
}) {
  final spec = sheet.report;
  if (spec == null ||
      sheet.type != SheetType.billOfMaterials ||
      !identical(project.sheetById(sheet.id), sheet))
    throw const EcadException(
      Msg.reportSheetMustBelongToThisProject,
      code: 'invalid_report',
    );
  final key = (
    spec.kind,
    spec.showPrices,
    forCsv && !BomReportKind.wiringReports.contains(spec.kind),
  );
  final data = (_reportData[project] ??= {}).putIfAbsent(
    key,
    () => _buildReport(project, sheet, forCsv: forCsv),
  );
  return data.sheetId == sheet.id ? data : ReportData._forSheet(data, sheet);
}

ReportData _buildReport(
  EcadProject project,
  Sheet sheet, {
  bool forCsv = false,
}) {
  final language = project.documentLanguage;
  final spec = sheet.report!;
  if (BomReportKind.wiringReports.contains(spec.kind)) {
    final diagnostics = _reportDiagnostics(project);
    final table = buildWiringTable(project, spec.kind);
    return ReportData(
      sourceRevision: project.revision,
      sheetId: sheet.id,
      spec: spec,
      columns: table.columns,
      rows: table.rows,
      diagnostics: diagnostics,
    );
  }
  final bom = buildBom(project);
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
  String unassignedName(String id) {
    final component = resolver.components[id]!;
    final designation = resolver.fullDesignation(component).trim();
    return [
      if (designation.isNotEmpty) designation else id,
      component.description.trim(),
    ].where((s) => s.isNotEmpty).join(' · ');
  }

  if (spec.kind == BomReportKind.breakdown) {
    return _partsReport(bom, sheet, language, forCsv);
  }
  if (spec.kind == BomReportKind.purchase) {
    return _purchaseReport(
      bom,
      sheet,
      language,
      forCsv,
      unassignedName,
      unit,
      total,
    );
  }
  return ReportData(
    sourceRevision: project.revision,
    sheetId: sheet.id,
    spec: spec,
    diagnostics: bom.diagnostics,
    columns:
        articleReport
            ? [
              Msg.manufacturer.render(language),
              Msg.partNumber.render(language),
              Msg.nameSpecification.render(language),
              Msg.unit.render(language),
              Msg.installed.render(language),
              Msg.spare.render(language),
              Msg.available.render(language),
              Msg.included.render(language),
              Msg.toPurchase.render(language),
            ]
            : [
              Msg.designationDescription.render(language),
              Msg.article.render(language),
              Msg.quantity.render(language),
              Msg.unit.render(language),
              Msg.purpose.render(language),
              Msg.source.render(language),
              Msg.includedIn.render(language),
              Msg.location.render(language),
              Msg.sheets.render(language),
              Msg.note.render(language),
            ],
    rows:
        articleReport
            ? [
              for (final r in bom.articles)
                ReportRow(
                  sourceKey: r.rowKey,
                  componentIds: r.componentIds,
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
            ]
            : [
              for (final r in bom.components.where(
                (r) => !r.component.auxiliaryOnly,
              ))
                ReportRow(
                  sourceKey: r.component.id,
                  componentIds: [r.component.id],
                  cells: [
                    [
                      resolver.fullDesignation(r.component),
                      r.component.description,
                    ].where((s) => s.isNotEmpty).join(' · '),
                    r.article?.name ??
                        (forCsv ? '' : Msg.noArticle.render(language)),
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
                          ProcurementSource.available => Msg.available.render(
                            language,
                          ),
                          ProcurementSource.included => Msg.included.render(
                            language,
                          ),
                          ProcurementSource.purchase => Msg.toPurchase.render(
                            language,
                          ),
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
            ],
  );
}
