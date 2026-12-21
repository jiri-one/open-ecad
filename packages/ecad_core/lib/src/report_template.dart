// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'line_wiring.dart';
import 'model.dart';

enum ReportField {
  device(Msg.designationDescription),
  designation(Msg.designation),
  article(Msg.article),
  manufacturer(Msg.manufacturer),
  partNumber(Msg.partNumber),
  name(Msg.nameSpecification),
  unit(Msg.unit),
  quantity(Msg.quantity),
  purpose(Msg.purpose),
  source(Msg.source),
  includedIn(Msg.includedIn),
  location(Msg.location),
  sheets(Msg.sheets),
  note(Msg.note),
  installed(Msg.installed),
  spare(Msg.spare),
  available(Msg.available),
  included(Msg.included),
  toPurchase(Msg.toPurchase),
  role(Msg.partRole),
  count(Msg.partCount),
  pack(Msg.purchasePack),
  packs(Msg.purchasePacks),
  order(Msg.purchaseOrder),
  surplus(Msg.purchaseSurplus),
  unitPrice(Msg.purchaseUnitPrice),
  currency(Msg.purchaseCurrency),
  amount(Msg.purchaseAmount),
  from(Msg.reportFrom),
  to(Msg.reportTo),
  potential(Msg.reportPotential),
  crossSection(Msg.reportCrossSection),
  colour(Msg.reportColour),
  wireClass(Msg.reportWireClass),
  origin(Msg.reportOrigin),
  wireNumber(Msg.reportWireNumber),
  wireNumberKind(Msg.reportWireNumberKind),
  wireLength(Msg.reportWireLength),
  diagramLength(Msg.reportDiagramLength),
  position(Msg.reportPosition),
  tier(Msg.reportTier),
  contacts(Msg.reportContacts),
  links(Msg.reportLinks),
  status(Msg.reportStatus),
  point(Msg.reportPoint),
  signal(Msg.reportSignal),
  targets(Msg.reportTargets),
  scope(Msg.reportScope),
  sourceSheet(Msg.reportSourceSheet),
  points(Msg.reportPoints),
  type(Msg.reportType),
  label(Msg.reportLabelText),
  layout(Msg.mountingLayout),
  cableType(Msg.reportCableType),
  cores(Msg.reportCores),
  cable(Msg.reportCable),
  core(Msg.cableCore),
  assigned(Msg.cableUsed),
  cableLength(Msg.cableLengthM),
  glandFrom(Msg.cableGlandFrom),
  glandTo(Msg.cableGlandTo),
  shield(Msg.cableShield),
  harness(Msg.harness),
  harnessCount(Msg.harnessCount),
  branch(Msg.harnessBranch),
  pins(Msg.harnessPins),
  branchLength(Msg.harnessLength),
  sumBranches(Msg.harnessSum),
  cableMm(Msg.harnessCables),
  coreMm(Msg.harnessCores),
  wireMm(Msg.harnessWires);

  const ReportField(this.labelText);
  final CoreText labelText;

  bool get price => this == unitPrice || this == currency || this == amount;
}

enum ReportAlignment { left, center, right }

final class ReportColumn {
  const ReportColumn(
    this.field, {
    this.header = '',
    this.width = 0,
    this.alignment = ReportAlignment.left,
  });

  final ReportField field;
  final String header;
  final int width;
  final ReportAlignment alignment;

  String title(String language) =>
      header.isEmpty ? field.labelText.render(language) : header;

  Map<String, Object> toJson() => {
    'field': field.name,
    if (header.isNotEmpty) 'header': header,
    if (width != 0) 'width': width,
    if (alignment != ReportAlignment.left) 'alignment': alignment.name,
  };

  factory ReportColumn.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.reportTemplate,
      allowed: const {'field', 'header', 'width', 'alignment'},
    );
    return ReportColumn(
      jsonEnum(map, 'field', ReportField.values),
      header: jsonString(map, 'header', max: 120, fallback: ''),
      width: jsonInteger(map, 'width', max: 100, fallback: 0),
      alignment:
          map.containsKey('alignment')
              ? jsonEnum(map, 'alignment', ReportAlignment.values)
              : ReportAlignment.left,
    );
  }
}

final class ReportTemplate {
  ReportTemplate({
    List<ReportColumn>? columns,
    this.filterBy,
    this.filter = '',
    this.sortBy,
    this.descending = false,
    this.groupBy,
    this.pagePerGroup = false,
    this.totals = false,
  }) : columns = columns == null ? null : List.unmodifiable(columns);

  final List<ReportColumn>? columns;
  final ReportField? filterBy, sortBy, groupBy;
  final String filter;
  final bool descending, pagePerGroup, totals;

  Map<String, Object> toJson() => {
    if (columns != null) 'columns': [for (final c in columns!) c.toJson()],
    if (filterBy != null) 'filterBy': filterBy!.name,
    if (filter.isNotEmpty) 'filter': filter,
    if (sortBy != null) 'sortBy': sortBy!.name,
    if (descending) 'descending': true,
    if (groupBy != null) 'groupBy': groupBy!.name,
    if (pagePerGroup) 'pagePerGroup': true,
    if (totals) 'totals': true,
  };

  factory ReportTemplate.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.reportTemplate,
      allowed: const {
        'columns',
        'filterBy',
        'filter',
        'sortBy',
        'descending',
        'groupBy',
        'pagePerGroup',
        'totals',
      },
    );
    ReportField? field(String key) =>
        map.containsKey(key) ? jsonEnum(map, key, ReportField.values) : null;
    return ReportTemplate(
      columns:
          map.containsKey('columns')
              ? jsonList(
                map,
                'columns',
                max: 12,
              ).map(ReportColumn.fromJson).toList()
              : null,
      filterBy: field('filterBy'),
      filter: jsonString(map, 'filter', max: 200, fallback: ''),
      sortBy: field('sortBy'),
      descending: jsonBool(map, 'descending', fallback: false),
      groupBy: field('groupBy'),
      pagePerGroup: jsonBool(map, 'pagePerGroup', fallback: false),
      totals: jsonBool(map, 'totals', fallback: false),
    );
  }

  CoreText? error(BomTableSpec spec) {
    final fields = spec.availableFields;
    final seen = <ReportField>{};
    if (columns?.isEmpty == true) return Msg.reportSelectColumn;
    for (final c in columns ?? const <ReportColumn>[]) {
      if (!seen.add(c.field) || !fields.containsKey(c.field)) {
        return Msg.invalidReportColumn(c.field.name);
      }
      if (c.width < 0 ||
          c.width > 100 ||
          c.header.length > 120 ||
          !validDocumentText(c.header) ||
          c.header.isNotEmpty && c.header.trim().isEmpty) {
        return Msg.invalidReportColumn(c.field.name);
      }
    }
    for (final field in [filterBy, sortBy, groupBy]) {
      if (field != null && !fields.containsKey(field)) {
        return Msg.invalidReportColumn(field.name);
      }
    }
    if ((filterBy == null) != filter.trim().isEmpty ||
        filterBy != null && filter.replaceAll(';', '').trim().isEmpty ||
        filter.length > 200 ||
        !validDocumentText(filter) ||
        descending && sortBy == null ||
        pagePerGroup && groupBy == null) {
      return Msg.invalidReportOptions;
    }
    return null;
  }

  ReportTemplate withPrices() {
    if (columns == null) return this;
    return ReportTemplate(
      columns: [
        ...columns!,
        for (final field in ReportField.values)
          if (field.price) ReportColumn(field),
      ],
      filterBy: filterBy,
      filter: filter,
      sortBy: sortBy,
      descending: descending,
      groupBy: groupBy,
      pagePerGroup: pagePerGroup,
      totals: totals,
    );
  }

  ReportTemplate withoutPrices() {
    final retained = columns?.where((c) => !c.field.price).toList();
    return ReportTemplate(
      columns: retained?.isEmpty == true ? null : retained,
      filterBy: filterBy?.price == true ? null : filterBy,
      filter: filterBy?.price == true ? '' : filter,
      sortBy: sortBy?.price == true ? null : sortBy,
      descending: descending && sortBy?.price != true,
      groupBy: groupBy?.price == true ? null : groupBy,
      pagePerGroup: pagePerGroup && groupBy?.price != true,
      totals: totals,
    );
  }
}

extension ReportColumns on BomTableSpec {
  Iterable<ReportField> defaultFields(EcadProject project) =>
      availableFields.keys.where(
        (field) => switch (field) {
          ReportField.wireNumber ||
          ReportField.wireNumberKind => project.wireNumbers != null,
          ReportField.diagramLength => LineWiring(project).hasGroups,
          _ => true,
        },
      );

  List<ReportColumn> visibleColumns(EcadProject project) =>
      template?.columns ??
      [for (final field in defaultFields(project)) ReportColumn(field)];

  Map<ReportField, int> get availableFields => switch (kind) {
    BomReportKind.harnesses => const {
      ReportField.harness: 18,
      ReportField.harnessCount: 8,
      ReportField.sumBranches: 15,
      ReportField.wireMm: 18,
      ReportField.coreMm: 14,
      ReportField.cableMm: 13,
      ReportField.status: 14,
    },
    BomReportKind.harnessBranches => const {
      ReportField.harness: 15,
      ReportField.branch: 13,
      ReportField.branchLength: 13,
      ReportField.origin: 15,
      ReportField.pins: 22,
      ReportField.core: 12,
      ReportField.status: 10,
    },
    BomReportKind.harnessParts => const {
      ReportField.harness: 15,
      ReportField.branch: 11,
      ReportField.type: 16,
      ReportField.point: 16,
      ReportField.article: 26,
      ReportField.quantity: 9,
      ReportField.unit: 7,
    },
    BomReportKind.cables => const {
      ReportField.cable: 14,
      ReportField.cableType: 15,
      ReportField.cores: 8,
      ReportField.assigned: 9,
      ReportField.cableLength: 10,
      ReportField.from: 14,
      ReportField.to: 14,
      ReportField.glandFrom: 13,
      ReportField.glandTo: 13,
      ReportField.shield: 12,
    },
    BomReportKind.cableCores => const {
      ReportField.cable: 15,
      ReportField.core: 9,
      ReportField.from: 20,
      ReportField.to: 20,
      ReportField.sheets: 10,
      ReportField.crossSection: 12,
      ReportField.colour: 10,
      ReportField.wireClass: 14,
      ReportField.wireNumber: 12,
    },
    BomReportKind.articles => const {
      ReportField.manufacturer: 12,
      ReportField.partNumber: 15,
      ReportField.name: 30,
      ReportField.unit: 7,
      ReportField.installed: 8,
      ReportField.spare: 8,
      ReportField.available: 10,
      ReportField.included: 9,
      ReportField.toPurchase: 9,
    },
    BomReportKind.components => const {
      ReportField.device: 19,
      ReportField.article: 17,
      ReportField.quantity: 8,
      ReportField.unit: 7,
      ReportField.purpose: 9,
      ReportField.source: 11,
      ReportField.includedIn: 11,
      ReportField.location: 10,
      ReportField.sheets: 9,
      ReportField.note: 19,
    },
    BomReportKind.breakdown => const {
      ReportField.manufacturer: 17,
      ReportField.partNumber: 20,
      ReportField.name: 34,
      ReportField.role: 21,
      ReportField.count: 14,
    },
    BomReportKind.purchase => {
      ReportField.manufacturer: 12,
      ReportField.partNumber: 15,
      ReportField.name: 26,
      ReportField.unit: 7,
      ReportField.toPurchase: 9,
      ReportField.pack: 9,
      ReportField.packs: 9,
      ReportField.order: 10,
      ReportField.surplus: 9,
      if (showPrices) ...{
        ReportField.unitPrice: 12,
        ReportField.currency: 8,
        ReportField.amount: 14,
      },
    },
    BomReportKind.wiring => const {
      ReportField.from: 19,
      ReportField.to: 19,
      ReportField.sheets: 10,
      ReportField.potential: 14,
      ReportField.crossSection: 11,
      ReportField.colour: 10,
      ReportField.wireClass: 15,
      ReportField.origin: 11,
      ReportField.wireNumber: 12,
      ReportField.wireNumberKind: 12,
      ReportField.wireLength: 14,
      ReportField.diagramLength: 12,
    },
    BomReportKind.terminals => const {
      ReportField.designation: 17,
      ReportField.position: 8,
      ReportField.tier: 8,
      ReportField.contacts: 27,
      ReportField.links: 21,
      ReportField.potential: 14,
      ReportField.status: 14,
      ReportField.article: 17,
    },
    BomReportKind.connectionPoints => const {
      ReportField.point: 20,
      ReportField.signal: 15,
      ReportField.targets: 34,
      ReportField.potential: 17,
      ReportField.sheets: 14,
    },
    BomReportKind.potentials => const {
      ReportField.potential: 17,
      ReportField.scope: 13,
      ReportField.sourceSheet: 14,
      ReportField.points: 40,
      ReportField.sheets: 16,
    },
    BomReportKind.labels => const {
      ReportField.type: 16,
      ReportField.label: 25,
      ReportField.source: 24,
      ReportField.sheets: 13,
      ReportField.layout: 22,
    },
    BomReportKind.mountingMaterials => const {
      ReportField.device: 20,
      ReportField.article: 21,
      ReportField.purpose: 14,
      ReportField.quantity: 10,
      ReportField.unit: 8,
      ReportField.cableType: 14,
      ReportField.cores: 8,
      ReportField.from: 13,
      ReportField.to: 13,
    },
  };
}
