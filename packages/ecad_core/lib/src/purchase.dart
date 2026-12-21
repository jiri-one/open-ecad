// SPDX-License-Identifier: GPL-3.0-or-later
part of 'bom.dart';

typedef PurchaseLine = ({BomArticleRow row, String? knownCost});
typedef CurrencyTotal =
    ({String currency, String? knownAmount, bool incomplete});

final class PurchaseSummary {
  PurchaseSummary._();

  Iterable<void> _prepare(Iterable<BomArticleRow> articles) sync* {
    final rows = <PurchaseLine>[];
    final sums = <String, BigInt>{};
    final unknown = <String>{};
    var unpriced = 0;
    for (final row in articles) {
      yield null;
      if (row.toPurchase.isKnown && row.toPurchase.knownBaseUnits == 0)
        continue;
      final price = row.article?.unitPrice;
      String? knownCost;
      if (price == null) {
        unpriced++;
      } else {
        if (!row.toPurchase.isKnown) unknown.add(price.currency);
        if (row.toPurchase.knownBaseUnits > 0) {
          final n = price.costInBillionths(row.unit, row._minimumOrder);
          knownCost = ArticlePrice.formatCost(n);
          sums[price.currency] = (sums[price.currency] ?? BigInt.zero) + n;
        }
      }
      rows.add((row: row, knownCost: knownCost));
    }
    lines = List.unmodifiable(rows);
    unpricedRows = unpriced;
    final currencies = {...sums.keys, ...unknown}.toList()..sort();
    totals = List.unmodifiable([
      for (final currency in currencies)
        (
          currency: currency,
          knownAmount:
              sums.containsKey(currency)
                  ? ArticlePrice.formatCost(sums[currency]!)
                  : null,
          incomplete: unknown.contains(currency),
        ),
    ]);
  }

  late final List<PurchaseLine> lines;
  late final List<CurrencyTotal> totals;
  late final int unpricedRows;
}

String _partName(Article article) => [
  article.name,
  article.specification,
].where((s) => s.isNotEmpty).join(' · ');

String _partial(String? known, String language, bool csv) {
  if (known == null) return csv ? '?' : Msg.unspecified.render(language);
  return csv
      ? '$known + ?'
      : Msg.partiallySpecified(
        Languages.decimal(known, language),
      ).render(language);
}

Iterable<ReportData?> _partsReport(
  BomProjection bom,
  Sheet sheet,
  String language,
  bool csv,
) sync* {
  String role(ArticlePartRole role) =>
      csv
          ? role.name
          : switch (role) {
            ArticlePartRole.requiredAccessory => Msg.partRequiredAccessory
                .render(language),
            ArticlePartRole.assemblyMember => Msg.partAssemblyMember.render(
              language,
            ),
          };
  final rows = <ReportRow>[];
  for (final part in bom.breakdown) {
    yield null;
    rows.add(
      ReportRow._(
        sourceKey: 'part:${part.article.id}:${part.role.name}',
        componentIds: const [],
        amounts: [_Amount.part(part)],
        cells: [
          part.article.manufacturer ?? '',
          part.article.partNumber ?? '',
          _partName(part.article),
          role(part.role),
          part.incomplete
              ? _partial(
                part.knownPieces == BigInt.zero
                    ? null
                    : part.knownPieces.toString(),
                language,
                csv,
              )
              : part.knownPieces.toString(),
        ],
      ),
    );
  }
  yield ReportData._(bom, sheetId: sheet.id, spec: sheet.report!, rows: rows);
}

enum _PurchaseFooter {
  total(Msg.purchaseTotal),
  subtotal(Msg.purchaseSubtotal),
  unpriced(Msg.purchaseUnpriced);

  const _PurchaseFooter(this.label);
  final CoreText label;

  String cell(String language, bool csv) => csv ? name : label.render(language);
}

Iterable<ReportData?> _purchaseReport(
  BomProjection bom,
  Sheet sheet,
  String language,
  bool csv,
  String Function(String) unassignedName,
  String Function(QuantityUnit) unit,
  String Function(QuantityTotal, QuantityUnit) total,
) sync* {
  final spec = sheet.report!;
  final purchase = bom.purchase;
  String number(String? amount) =>
      csv ? amount ?? '' : _quantityCell(amount, language);
  ReportRow item(PurchaseLine line) {
    final row = line.row;
    final article = row.article;
    final pack = article?.packSize;
    final price = article?.unitPrice;
    String quantity(int? n) =>
        number(n == null ? null : Quantity.formatBaseUnits(row.unit, n));
    return ReportRow._(
      sourceKey: row.rowKey,
      componentIds: row.purchaseComponentIds,
      amounts: [
        _Amount.total(ReportField.toPurchase, row.toPurchase, row.unit),
        _Amount.units(ReportField.order, row.orderBaseUnits, row.unit),
        _Amount.units(ReportField.surplus, row.surplusBaseUnits, row.unit),
        if (spec.showPrices) _Amount.price(row, price),
      ],
      cells: [
        article?.manufacturer ?? '',
        article == null && !csv
            ? Msg.noArticle.render(language)
            : article?.partNumber ?? '',
        article == null
            ? unassignedName(row.componentIds.single)
            : _partName(article),
        unit(row.unit),
        total(row.toPurchase, row.unit),
        pack == null ? '' : number(pack.amount),
        pack == null ? '' : number(row.packsToPurchase?.toString()),
        quantity(row.orderBaseUnits),
        quantity(row.surplusBaseUnits),
        if (spec.showPrices) ...[
          number(price?.amount),
          price?.currency ?? '',
          price != null && !row.toPurchase.isKnown
              ? _partial(line.knownCost, language, csv)
              : number(line.knownCost),
        ],
      ],
    );
  }

  final items = <ReportRow>[];
  for (final line in purchase.lines) {
    yield null;
    items.add(item(line));
  }
  yield ReportData._(
    bom,
    sheetId: sheet.id,
    spec: spec,
    rows: [
      ...items,
      if (spec.showPrices)
        ..._purchaseFooters(
          purchase,
          spec.availableFields.keys.toList(),
          language,
          csv,
        ),
    ],
  );
}

Iterable<ReportRow> _purchaseFooters(
  PurchaseSummary purchase,
  List<ReportField> fields,
  String language,
  bool csv,
) sync* {
  final name = fields.indexOf(ReportField.name);
  final amount = fields.indexOf(ReportField.amount);
  final currency = fields.indexOf(ReportField.currency);
  final count = fields.indexOf(ReportField.toPurchase);

  ReportRow footer(
    String key,
    _PurchaseFooter kind,
    String value, {
    String? code,
  }) {
    final cells = List.filled(fields.length, '');
    if (code != null && currency >= 0) cells[currency] = code;
    final target = code == null && count >= 0 ? count : amount;
    cells[target] = code != null && currency < 0 ? '$value $code' : value;
    final label = kind.cell(language, csv);
    final slot = name >= 0 ? name : cells.indexOf('');
    if (slot < 0) {
      cells[target] = '$label\n${cells[target]}';
    } else {
      cells[slot] = label;
    }
    return ReportRow._(
      kind: ReportRowKind.total,
      sourceKey: key,
      componentIds: const [],
      cells: cells,
    );
  }

  for (final sum in purchase.totals) {
    final partial = sum.incomplete || purchase.unpricedRows != 0;
    yield footer(
      'currency:${sum.currency}',
      partial ? _PurchaseFooter.subtotal : _PurchaseFooter.total,
      sum.incomplete
          ? _partial(sum.knownAmount, language, csv)
          : csv
          ? sum.knownAmount!
          : _quantityCell(sum.knownAmount, language),
      code: sum.currency,
    );
  }
  if (purchase.unpricedRows > 0) {
    yield footer(
      'unpriced',
      _PurchaseFooter.unpriced,
      purchase.unpricedRows.toString(),
    );
  }
}
