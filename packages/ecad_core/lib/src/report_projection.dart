// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
part of 'bom.dart';

final _projectedTables =
    Expando<Map<(BomReportKind, bool, String), ReportData>>();

typedef _Unit = ({QuantityUnit? quantity, String? currency, bool part});

final class _Amount {
  _Amount(
    this.field,
    this.known,
    this.incomplete, {
    QuantityUnit? unit,
    String? currency,
    bool part = false,
  }) : unit = (quantity: unit, currency: currency, part: part);

  factory _Amount.units(ReportField field, int? count, QuantityUnit unit) =>
      _Amount(field, BigInt.from(count ?? 0), count == null, unit: unit);
  factory _Amount.total(
    ReportField field,
    QuantityTotal total,
    QuantityUnit unit,
  ) => _Amount(
    field,
    BigInt.from(total.knownBaseUnits),
    !total.isKnown,
    unit: unit,
  );
  factory _Amount.quantity(Quantity q) =>
      _Amount.units(ReportField.quantity, q.baseUnits, q.unit);
  factory _Amount.part(ArticleRequirement row, {bool material = false}) =>
      _Amount(
        material ? ReportField.quantity : ReportField.count,
        row.knownPieces,
        row.incomplete,
        unit: QuantityUnit.piece,
        part: material,
      );
  factory _Amount.price(BomArticleRow row, ArticlePrice? price) => _Amount(
    ReportField.amount,
    price?.costInBillionths(row.unit, row._minimumOrder) ?? BigInt.one,
    price == null || !row.toPurchase.isKnown,
    currency: price?.currency,
  );

  final ReportField field;
  final _Unit unit;
  final BigInt known;
  final bool incomplete;

  _Amount plus(_Amount other) => _Amount(
    field,
    known + other.known,
    incomplete || other.incomplete,
    unit: unit.quantity,
    currency: unit.currency,
    part: unit.part,
  );

  String display(String language, {bool group = false}) {
    final quantity = unit.quantity;
    if (quantity == null && unit.currency == null) {
      if (group) return Msg.purchaseNoPrice.render(language);
      return '${Msg.purchaseUnpriced.render(language)} · $known';
    }
    const lengths = {
      ReportField.branchLength,
      ReportField.sumBranches,
      ReportField.cableMm,
      ReportField.coreMm,
      ReportField.wireMm,
    };
    final suffix =
        unit.currency ??
        (quantity == QuantityUnit.piece
            ? Msg.pcs.render(language)
            : lengths.contains(field)
            ? 'mm'
            : 'm');
    final value = switch (quantity) {
      QuantityUnit.piece => '$known',
      QuantityUnit.metre when lengths.contains(field) => '$known',
      QuantityUnit.metre => Quantity.formatBaseUnits(
        QuantityUnit.metre,
        known.toInt(),
      ),
      null => ArticlePrice.formatCost(known),
    };
    final number = '${Languages.decimal(value, language)} $suffix';
    final text =
        !incomplete
            ? number
            : known == BigInt.zero
            ? '${Msg.unspecified.render(language)} $suffix'
            : Msg.partiallySpecified(number).render(language);
    return unit.part ? Msg.reportPartsQuantity(text).render(language) : text;
  }
}

class _Totals {
  _Totals(this.resolver);
  final ProjectResolver resolver;
  late final _countedCables = <String>{};
  final amounts = <ReportField, Map<_Unit, _Amount>>{};
  int count = 0;

  void add(ReportRow row) {
    count++;
    for (final amount in row._amounts) {
      if (amount.field == ReportField.cableMm && row.componentIds.isNotEmpty) {
        for (final id in row.componentIds) {
          if (_countedCables.add(id)) {
            _add(
              _Amount.units(
                amount.field,
                resolver.components[id]!.quantity.baseUnits,
                QuantityUnit.metre,
              ),
            );
          }
        }
      } else {
        _add(amount);
      }
    }
  }

  void _add(_Amount amount) {
    final sums = amounts[amount.field] ??= {};
    sums[amount.unit] = sums[amount.unit]?.plus(amount) ?? amount;
  }

  ReportRow row(List<ReportColumn> columns, String language, {int? group}) {
    final cells = [
      for (final c in columns)
        amounts[c.field]?.values.map((a) => a.display(language)).join('\n') ??
            '',
    ];
    final label = (group == null
            ? Msg.reportTotalRows(count)
            : Msg.reportSubtotalRows(count))
        .render(language);
    final empty = cells.indexOf('');
    if (empty < 0) {
      cells[0] = '$label\n${cells.first}';
    } else {
      cells[empty] = label;
    }
    return ReportRow._(
      kind: group == null ? ReportRowKind.total : ReportRowKind.subtotal,
      sourceKey: group == null ? '@total' : '@subtotal:$group',
      componentIds: const [],
      cells: cells,
    );
  }
}

bool _wildcard(String mask, String value) {
  var i = 0, j = 0, retry = -1, start = 0;
  while (j < value.length) {
    if (i < mask.length && mask[i] == '*') {
      retry = ++i;
      start = j;
    } else if (i < mask.length && (mask[i] == '?' || mask[i] == value[j])) {
      i++;
      j++;
    } else if (retry >= 0) {
      i = retry;
      j = ++start;
    } else {
      return false;
    }
  }
  while (i < mask.length && mask[i] == '*') {
    i++;
  }
  return i == mask.length;
}

Iterable<ReportData?> _projectRows(
  ReportData raw,
  ReportTemplate template,
) sync* {
  final project = raw._source._project;
  final language = project.documentLanguage;
  final columns = raw.layout;
  final indices = {
    for (final (i, field) in raw.spec.defaultFields(project).indexed) field: i,
  };
  String cell(ReportRow row, ReportField field) {
    final i = indices[field];
    return i == null ? '' : row.cells[i];
  }

  final filter = template.filterBy;
  final sort = template.sortBy;
  final group = template.groupBy;
  final patterns =
      template.filter
          .toLowerCase()
          .split(';')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
  final selected = <int>[];
  for (final (i, row) in raw.rows.indexed) {
    yield null;
    // The source purchase footer describes all rows, even after filtering.
    if (row.kind != ReportRowKind.item) continue;
    if (filter != null) {
      final value = cell(row, filter).toLowerCase();
      if (!patterns.any((m) => _wildcard(m, value))) continue;
    }
    selected.add(i);
  }

  final groups = <int, String>{};
  if (group != null) {
    for (final i in selected) {
      yield null;
      final r = raw.rows[i];
      final amount =
          r._amounts.where((a) => a.field == template.groupBy).firstOrNull;
      groups[i] = amount?.display(language, group: true) ?? cell(r, group);
    }
  }
  int compare(int a, int b, ReportField field, String x, String y) {
    final left =
        raw.rows[a]._amounts.where((v) => v.field == field).firstOrNull;
    final right =
        raw.rows[b]._amounts.where((v) => v.field == field).firstOrNull;
    if (left != null && right != null) {
      final units = (left.unit.quantity?.name ?? left.unit.currency ?? '')
          .compareTo(right.unit.quantity?.name ?? right.unit.currency ?? '');
      if (units != 0) return units;
      if (left.incomplete != right.incomplete) return left.incomplete ? 1 : -1;
      final order = left.known.compareTo(right.known);
      if (order != 0) return order;
    }
    if (field == ReportField.crossSection ||
        field == ReportField.wireLength ||
        field == ReportField.diagramLength ||
        field == ReportField.pack ||
        field == ReportField.unitPrice) {
      double? number(String cell) {
        final value =
            field == ReportField.wireLength ? cell.split(' ').first : cell;
        return double.tryParse(value.replaceAll(',', '.'));
      }

      final first = number(x);
      final second = number(y);
      if (first != null && second != null) return first.compareTo(second);
      if (first != null) return -1;
      if (second != null) return 1;
    }
    return naturalCompare(x, y);
  }

  if (group != null || sort != null) {
    for (final _ in sortInSteps(selected, (a, b) {
      if (group != null) {
        final x = groups[a]!, y = groups[b]!;
        if (x != y) {
          final order = compare(a, b, group, x, y);
          final diff = order != 0 ? order : x.compareTo(y);
          return sort == group && template.descending ? -diff : diff;
        }
      }
      if (sort != null && sort != group) {
        final order = compare(
          a,
          b,
          sort,
          cell(raw.rows[a], sort),
          cell(raw.rows[b], sort),
        );
        if (order != 0) return template.descending ? -order : order;
      }
      return a.compareTo(b);
    })) {
      yield null;
    }
  }

  final rows = <ReportRow>[];
  final resolver = ProjectResolver(project);
  final total = _Totals(resolver);
  var subtotal = _Totals(resolver);
  var number = 0;
  String? previous;
  void finishGroup() {
    if (template.totals && subtotal.count > 0) {
      rows.add(subtotal.row(columns, language, group: number));
    }
  }

  for (final i in selected) {
    yield null;
    final row = raw.rows[i];
    if (group != null && groups[i] != previous) {
      finishGroup();
      subtotal = _Totals(resolver);
      final value = previous = groups[i]!;
      final name =
          columns
              .where((c) => c.field == template.groupBy)
              .firstOrNull
              ?.title(language) ??
          group.labelText.render(language);
      rows.add(
        ReportRow._(
          kind: ReportRowKind.group,
          sourceKey: '@group:${++number}',
          componentIds: const [],
          cells: [
            Msg.reportGroupValue(
              name,
              value.isEmpty ? Msg.reportGroupEmpty.render(language) : value,
            ).render(language),
            ...List.filled(columns.length - 1, ''),
          ],
        ),
      );
    }
    if (template.totals) {
      if (group != null) subtotal.add(row);
      total.add(row);
    }
    rows.add(
      template.columns == null
          ? row
          : ReportRow._(
            sourceKey: row.sourceKey,
            componentIds: row.componentIds,
            cells: [for (final c in columns) cell(row, c.field)],
          ),
    );
  }
  finishGroup();
  if (total.count > 0) rows.add(total.row(columns, language));
  if (!template.totals &&
      raw.spec.showPrices &&
      columns.any((c) => c.field == ReportField.amount)) {
    var purchase = raw._source.purchase;
    if (filter != null) {
      final lines = purchase.lines;
      purchase = PurchaseSummary._();
      for (final _ in purchase._prepare(selected.map((i) => lines[i].row))) {
        yield null;
      }
    }
    rows.addAll(
      _purchaseFooters(
        purchase,
        [for (final c in columns) c.field],
        language,
        false,
      ),
    );
  }
  yield ReportData._(
    raw._source,
    spec: raw.spec,
    sheetId: raw.sheetId,
    diagramNote:
        filter != null && raw.diagramNote != null
            ? Msg.reportProjectSummary(raw.diagramNote!).render(language)
            : raw.diagramNote,
    totalDiagramLengthMm: raw.totalDiagramLengthMm,
    columns: [for (final c in columns) c.title(language)],
    rows: rows,
  );
}
