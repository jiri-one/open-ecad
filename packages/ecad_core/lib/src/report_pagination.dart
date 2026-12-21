// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:math' as math;

import 'bom.dart';
import 'model.dart';

part 'report_metrics.g.dart';

class ReportPrint {
  ReportPrint(this._project, this.sheet, this.data, this.content);

  static final _cache = <String, List<PrintedReportPage>>{};
  late final List<PrintedReportPage> pages = _paginate();
  List<PrintedReportPage> _paginate() {
    final key = layoutKey;
    final result =
        _cache.remove(key) ??
        _ReportBuilder(
          sheet,
          data,
          content,
          summary,
          _project.documentLanguage,
        ).build();
    _cache[key] = result;
    if (_cache.length > 32) _cache.remove(_cache.keys.first);
    return result;
  }

  final EcadProject _project;
  final Sheet sheet;
  final ReportData data;
  final RectMm content;
  late final String summary = _summary();

  String _summary() {
    final kind = data.spec.kind;
    if (kind == BomReportKind.breakdown) {
      return Msg.reportBreakdownHint.render(_project.documentLanguage);
    }
    final components = _project.components.where(
      (c) =>
          !c.auxiliaryOnly &&
          (kind != BomReportKind.purchase ||
              c.procurement.source == ProcurementSource.purchase),
    );
    final used = components.map((c) => c.articleId).toSet();
    return Msg.reportSummary(
      _project.articles.where((a) => used.contains(a.id) && !a.complete).length,
      components.where((c) => c.articleId == null).length,
      components.where((c) => c.quantity.baseUnits == null).length,
    ).render(_project.documentLanguage);
  }

  late final String _tableKey = jsonEncode([
    _project.documentLanguage,
    content.toJson(),
    data.spec.kind.name,
    data.spec.title.isEmpty ? sheet.name : data.spec.title,
    data.spec.note,
    summary,
    data.columns,
    for (final row in data.rows) row.cells,
  ]);

  late final String layoutKey = jsonEncode([
    sheet.id,
    fullPageDesignation(sheet),
    sheet.paperSizeMm.width,
    sheet.paperSizeMm.height,
    _tableKey,
    for (final row in data.rows) row.sourceKey,
  ]);
}

typedef PrintedReportText =
    ({
      String text,
      double x,
      double top,
      double fontSize,
      bool bold,
      bool muted,
    });
typedef PrintedReportBox = ({RectMm rect, bool header});

class PrintedReportRowFragment {
  PrintedReportRowFragment({
    required this.rowIndex,
    required this.sourceKey,
    required this.startLine,
    required this.endLine,
    required this.lineCount,
    required List<List<String>> cells,
    required this.bounds,
    required this.referenceBounds,
  }) : cells = List.unmodifiable(cells.map(List<String>.unmodifiable));
  final int rowIndex, startLine, endLine, lineCount;
  final String sourceKey;
  final List<List<String>> cells;
  final RectMm bounds, referenceBounds;
  bool get continuesBefore => startLine > 0;
  bool get continuesAfter => endLine < lineCount;
}

class PrintedReportPage {
  PrintedReportPage({
    required this.sheetId,
    required this.index,
    required this.number,
    required this.sizeMm,
    required List<PrintedReportText> texts,
    required List<PrintedReportBox> boxes,
    required List<PrintedReportRowFragment> rowFragments,
  }) : texts = List.unmodifiable(texts),
       boxes = List.unmodifiable(boxes),
       rowFragments = List.unmodifiable(rowFragments);
  final String sheetId, number;
  final int index;
  final SizeMm sizeMm;
  final List<PrintedReportText> texts;
  final List<PrintedReportBox> boxes;
  final List<PrintedReportRowFragment> rowFragments;
}

class _Metrics {
  final _widths = <(String, double, bool), double>{};
  double width(
    String text,
    double size,
    bool bold,
  ) => _widths.putIfAbsent((text, size, bold), () {
    // Pagination must be identical without a Flutter engine, including in the CLI.
    var units = 0;
    for (final code in text.runes) {
      final pair = _advances[code ~/ 64]?[code % 64] ?? -1;
      units +=
          pair < 0
              ? 1000
              : bold
              ? pair % 4096
              : pair ~/ 4096;
    }
    return size * units / 1000;
  });

  List<String> wrap(String text, double available, double size, bool bold) {
    final lines = <String>[];
    for (final paragraph in text.split('\n')) {
      var line = '';
      for (var word in paragraph
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty)) {
        final next = line.isEmpty ? word : '$line $word';
        if (width(next, size, bold) <= available) {
          line = next;
          continue;
        }
        if (line.isNotEmpty) lines.add(line);
        line = '';
        while (width(word, size, bold) > available) {
          final runes = word.runes.toList();
          var low = 1, high = runes.length;
          while (low < high) {
            final mid = (low + high + 1) ~/ 2;
            if (width(String.fromCharCodes(runes.take(mid)), size, bold) <=
                available) {
              low = mid;
            } else {
              high = mid - 1;
            }
          }
          final part = String.fromCharCodes(runes.take(low));
          if (width(part, size, bold) > available) {
            throw const EcadException(
              Msg.reportColumnIsTooNarrow,
              code: 'invalid_report_layout',
            );
          }
          lines.add(part);
          word = String.fromCharCodes(runes.skip(low));
        }
        line = word;
      }
      lines.add(line);
    }
    return lines;
  }
}

class _Page {
  final texts = <PrintedReportText>[];
  final boxes = <PrintedReportBox>[];
  final fragments = <PrintedReportRowFragment>[];
}

class _ReportBuilder {
  _ReportBuilder(
    this.sheet,
    this.data,
    this.content,
    this.summary,
    this.language,
  );
  final String language;
  final RectMm content;
  final String summary;
  final Sheet sheet;
  final ReportData data;
  final metrics = _Metrics();
  final pages = <_Page>[];
  static const padding = 1.8, size = 2.8, lineHeight = 3.9;
  double get margin => content.x;
  double get tableTop => content.y + 11;
  late final width = content.width;
  late final bottom = content.bottom - 4;
  late final List<double> columns;
  late final double cellInset;
  late double bodyTop;
  var y = 0.0;
  _Page get page => pages.last;

  void text(
    String value,
    double x,
    double top, {
    double fontSize = size,
    bool bold = false,
    bool muted = false,
  }) {
    if (value.isEmpty) return;
    page.texts.add((
      text: value,
      x: x,
      top: top,
      fontSize: fontSize,
      bold: bold,
      muted: muted,
    ));
  }

  void newPage({bool table = true}) {
    pages.add(_Page());
    final title = switch (data.spec.kind) {
      BomReportKind.articles => Msg.billOfMaterials.render(language),
      BomReportKind.components => Msg.componentList.render(language),
      BomReportKind.breakdown => Msg.partsBreakdown.render(language),
      BomReportKind.purchase => Msg.purchaseReport.render(language),
    };
    text(title, margin, content.y, fontSize: 4.5, bold: true);
    y = tableTop;
    if (table) header();
  }

  void header() {
    final headerLines = [
      for (var i = 0; i < columns.length; i++)
        metrics.wrap(data.columns[i], columns[i] - cellInset * 2, size, true),
    ];
    final height =
        headerLines.map((l) => l.length).reduce(math.max) * lineHeight +
        padding * 2;
    bodyTop = tableTop + height;
    if (bottom - bodyTop < lineHeight + padding * 2 + 4) {
      throw const EcadException(
        Msg.theUsableFrameAreaIsTooSmall,
        code: 'invalid_report_layout',
      );
    }
    if (y + height + lineHeight + padding * 2 > bottom) {
      newPage(table: false);
    }
    cells(headerLines, y, height, bold: true);
    y += height;
  }

  void cells(
    List<List<String>> values,
    double top,
    double height, {
    bool bold = false,
  }) {
    var x = margin;
    for (var c = 0; c < columns.length; c++) {
      page.boxes.add((
        rect: RectMm(x: x, y: top, width: columns[c], height: height),
        header: bold,
      ));
      for (var l = 0; l < values[c].length; l++) {
        text(
          values[c][l],
          x + cellInset,
          top + padding + l * lineHeight,
          bold: bold,
        );
      }
      x += columns[c];
    }
  }

  void paragraph(String value, {bool bold = false}) {
    if (value.isEmpty) return;
    final lines = metrics.wrap(value, width - padding * 2, size, bold);
    for (final line in lines) {
      if (y + lineHeight + padding > bottom) newPage(table: false);
      text(line, margin + padding, y + padding, bold: bold);
      y += lineHeight;
    }
    y += padding * 2;
  }

  List<PrintedReportPage> build() {
    final weights = switch (data.spec.kind) {
      BomReportKind.articles => [12, 15, 30, 7, 8, 8, 10, 9, 9],
      BomReportKind.components => [19, 17, 8, 7, 9, 11, 11, 10, 9, 19],
      BomReportKind.breakdown => [17, 20, 34, 21, 14],
      BomReportKind.purchase => [
        12,
        15,
        26,
        7,
        9,
        9,
        9,
        10,
        9,
        if (data.spec.showPrices) ...[12, 8, 14],
      ],
    };
    final sum = weights.reduce((a, b) => a + b);
    // Narrow frames still need room for one glyph and both cell margins.
    const minCell = padding * 2 + size;
    final minimum =
        weights.reduce(math.min) * width / sum < minCell ? minCell : 0.0;
    final remaining = width - minimum * weights.length;
    if (content.height < 35 || width < 70 || remaining < 0) {
      throw const EcadException(
        Msg.theUsableFrameAreaIsTooSmall,
        code: 'invalid_report_layout',
      );
    }
    cellInset = minimum == 0 ? padding : padding / 3;
    columns = weights.map((w) => minimum + remaining * w / sum).toList();
    newPage(table: false);
    paragraph(
      data.spec.title.isEmpty ? sheet.name : data.spec.title,
      bold: true,
    );
    paragraph(data.spec.note);
    paragraph(summary);
    if (data.spec.kind == BomReportKind.purchase) {
      paragraph(Msg.purchasePackHint.render(language));
    }
    header();
    if (data.rows.isEmpty) paragraph(Msg.noItems.render(language));
    for (var index = 0; index < data.rows.length; index++) {
      final row = data.rows[index];
      final lines = [
        for (var c = 0; c < columns.length; c++)
          metrics.wrap(row.cells[c], columns[c] - cellInset * 2, size, false),
      ];
      final count = lines.map((l) => l.length).reduce(math.max);
      final height = count * lineHeight + padding * 2;
      if (height <= bottom - bodyTop && y + height > bottom) newPage();
      var start = 0;
      while (start < count) {
        final markerHeight = start > 0 ? 4.0 : 0.0;
        final capacity =
            ((bottom - y - padding * 2 - markerHeight) / lineHeight).floor();
        if (capacity < 1) {
          newPage();
          continue;
        }
        if (start > 0) {
          text(
            Msg.rowContinued(index + 1).render(language),
            margin + padding,
            y,
            fontSize: 2.4,
            muted: true,
          );
          y += markerHeight;
        }
        final end = math.min(count, start + capacity);
        final fragmentCells = [
          for (final cell in lines) cell.skip(start).take(end - start).toList(),
        ];
        final fragmentHeight = (end - start) * lineHeight + padding * 2;
        cells(fragmentCells, y, fragmentHeight);
        page.fragments.add(
          PrintedReportRowFragment(
            rowIndex: index,
            sourceKey: row.sourceKey,
            startLine: start,
            endLine: end,
            lineCount: count,
            cells: fragmentCells,
            bounds: RectMm(
              x: margin,
              y: y,
              width: width,
              height: fragmentHeight,
            ),
            referenceBounds: RectMm(
              x: margin,
              y: y,
              width: columns.first,
              height: fragmentHeight,
            ),
          ),
        );
        y += fragmentHeight;
        start = end;
        if (start < count) {
          text(
            Msg.rowContinuesOnTheNextPage(index + 1).render(language),
            margin,
            bottom,
            fontSize: 2.4,
            muted: true,
          );
          newPage();
        }
      }
    }
    final result = <PrintedReportPage>[];
    for (var i = 0; i < pages.length; i++) {
      final p = pages[i];
      final number =
          i == 0
              ? fullPageDesignation(sheet)
              : '${fullPageDesignation(sheet)}.${i + 1}';
      result.add(
        PrintedReportPage(
          sheetId: sheet.id,
          index: i,
          number: number,
          sizeMm: sheet.paperSizeMm,
          texts: p.texts,
          boxes: p.boxes,
          rowFragments: p.fragments,
        ),
      );
    }
    return List.unmodifiable(result);
  }
}
