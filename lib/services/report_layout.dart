// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart';

import 'export_fonts.dart';
import 'frame_layout.dart';

const reportInk = Color(0xff1e293b);
const reportMuted = Color(0xff526276);
const reportGrid = Color(0xffbdc7d3);
const reportHeader = Color(0xffedf1f5);

TextSpan reportTextSpan(String text, double size, {bool bold = false}) =>
    TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: 'NotoSans',
        fontFeatures: printFeatures,
        fontSize: size,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        color: reportInk,
        height: 1.25,
      ),
    );

TextPainter reportTextPainter(String text, double size, {bool bold = false}) =>
    TextPainter(
      text: reportTextSpan(text, size, bold: bold),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout();

class ReportText {
  const ReportText({
    required this.text,
    required this.x,
    required this.baseline,
    required this.width,
    required this.ascent,
    required this.fontSize,
    this.bold = false,
    this.color = reportInk,
  });
  final String text;
  final double x, baseline, width, ascent, fontSize;
  final bool bold;
  final Color color;
}

class ReportBox {
  const ReportBox(this.rect, {this.fill});
  final Rect rect;
  final Color? fill;
}

class ReportRowFragment {
  ReportRowFragment({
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
  final Rect bounds, referenceBounds;
  bool get continuesBefore => startLine > 0;
  bool get continuesAfter => endLine < lineCount;
}

class ReportPage {
  ReportPage({
    required this.sheetId,
    required this.index,
    required this.number,
    required this.sizeMm,
    required List<ReportText> texts,
    required List<ReportBox> boxes,
    required List<ReportRowFragment> rowFragments,
  }) : texts = List.unmodifiable(texts),
       boxes = List.unmodifiable(boxes),
       rowFragments = List.unmodifiable(rowFragments);
  final String sheetId, number;
  final int index;
  final SizeMm sizeMm;
  final List<ReportText> texts;
  final List<ReportBox> boxes;
  final List<ReportRowFragment> rowFragments;
}

class ReportLayout {
  ReportLayout(this.data, List<ReportPage> pages)
    : pages = List.unmodifiable(pages);
  final ReportData data;
  final List<ReportPage> pages;
}

class ReportNavigationLink {
  const ReportNavigationLink(this.bounds, this.target);
  final Rect bounds;
  final DeviceOccurrence target;
}

typedef ReportComponentLink = ({Rect bounds, String componentId});

Iterable<ReportComponentLink> reportComponentLinks(
  ReportLayout layout,
  ReportPage page,
) sync* {
  if (layout.data.spec.kind != BomReportKind.components) return;
  for (final fragment in page.rowFragments) {
    if (layout.data.rows[fragment.rowIndex].componentIds case [final id]) {
      yield (bounds: fragment.referenceBounds, componentId: id);
    }
  }
}

List<ReportNavigationLink> layoutReportNavigationLinks(
  ProjectResolver resolver,
  ReportLayout layout,
  ReportPage page,
) => [
  for (final link in reportComponentLinks(layout, page))
    if (resolver.schematicOccurrence(link.componentId) case final target?)
      ReportNavigationLink(link.bounds, target),
];

final _reportPages =
    <String, ({List<ReportRow> rows, List<ReportPage> pages})>{};
ExportFonts? _reportFonts;

ReportLayout layoutReport(
  EcadProject project,
  Sheet sheet, {
  ReportData? data,
}) => prepareReportLayout(project, sheet, data: data).last!;

Iterable<ReportLayout?> prepareReportLayout(
  EcadProject project,
  Sheet sheet, {
  ReportData? data,
}) sync* {
  data ??= buildReport(project, sheet);
  final content =
      layoutFrameGeometry(
        sheet.paperSizeMm,
        resolveSheetFrame(project, sheet),
      ).contentRectMm;
  final summary = _reportSummary(project, data.spec.kind);
  if (!identical(_reportFonts, ExportFonts.loaded)) {
    _reportPages.clear();
    _reportFonts = ExportFonts.loaded;
  }
  // Position-only edits and title-field drags do not change table pagination.
  final key = jsonEncode([
    project.documentLanguage,
    sheet.id,
    fullPageDesignation(sheet),
    sheet.name,
    sheet.paperSizeMm.width,
    sheet.paperSizeMm.height,
    content.x,
    content.y,
    content.width,
    content.height,
    data.spec.kind.name,
    data.spec.title,
    data.spec.note,
    summary,
    data.columns,
  ]);
  final cached = _reportPages[key];
  var same = cached != null && cached.rows.length == data.rows.length;
  if (same) {
    for (final (i, row) in data.rows.indexed) {
      final old = cached.rows[i];
      if (row.sourceKey != old.sourceKey || !listEquals(row.cells, old.cells)) {
        same = false;
        break;
      }
      if (i % 128 == 0) yield null;
    }
  }
  final List<ReportPage> pages;
  if (same) {
    pages = cached!.pages;
  } else {
    final builder = _ReportBuilder(
      sheet,
      data,
      content,
      summary,
      project.documentLanguage,
    );
    yield* builder.paginate().map((_) => null);
    pages = builder.result;
  }
  _reportPages.remove(key);
  _reportPages[key] = (rows: data.rows, pages: pages);
  if (_reportPages.length > 32) _reportPages.remove(_reportPages.keys.first);
  yield ReportLayout(data, pages);
}

String reportKindTitle(BomReportKind kind, String language) {
  final strings = translations(language);
  return switch (kind) {
    BomReportKind.articles => strings.billOfMaterials,
    BomReportKind.components => strings.componentList,
    BomReportKind.breakdown => strings.partsBreakdown,
    BomReportKind.purchase => strings.purchaseReport,
    BomReportKind.wiring => strings.wiringReport,
    BomReportKind.terminals => strings.terminalsReport,
    BomReportKind.connectionPoints => strings.connectionPointsReport,
    BomReportKind.potentials => strings.potentialsReport,
    BomReportKind.labels => strings.labelsReport,
    BomReportKind.mountingMaterials => strings.mountingMaterialsReport,
  };
}

String _reportSummary(EcadProject project, BomReportKind kind) {
  final strings = translations(project.documentLanguage);
  switch (kind) {
    case BomReportKind.wiring:
      return strings.wiringReportHint;
    case BomReportKind.terminals:
      return strings.terminalsReportHint;
    case BomReportKind.connectionPoints:
      return strings.connectionPointsReportHint;
    case BomReportKind.potentials:
      return strings.potentialsReportHint;
    case BomReportKind.labels:
      return strings.labelsReportHint;
    case BomReportKind.mountingMaterials:
      return strings.mountingMaterialsReportHint;
    case BomReportKind.breakdown:
      return strings.partsBreakdownHint;
    case BomReportKind.articles:
    case BomReportKind.components:
    case BomReportKind.purchase:
      break;
  }
  final components = project.components.where(
    (c) =>
        !c.auxiliaryOnly &&
        (kind != BomReportKind.purchase ||
            c.procurement.source == ProcurementSource.purchase),
  );
  final usedArticleIds = components.map((c) => c.articleId).toSet();
  final incomplete =
      project.articles
          .where((a) => usedArticleIds.contains(a.id) && !a.complete)
          .length;
  final withoutArticle = components.where((c) => c.articleId == null).length;
  final unknown = components.where((c) => c.quantity.baseUnits == null).length;
  return strings.incompleteArticlesNoArticleUnspecifiedQuantities(
    incomplete,
    withoutArticle,
    unknown,
  );
}

void paintReportPage(
  Canvas canvas,
  ReportPage page, {
  Rect? activeLink,
  PreparedFrameLayout? frame,
  Color paper = const Color(0xffffffff),
  Color? ink,
}) {
  canvas.drawRect(
    Rect.fromLTWH(0, 0, page.sizeMm.width, page.sizeMm.height),
    Paint()..color = paper,
  );
  if (frame != null) paintFrameLayout(canvas, frame, color: ink ?? reportInk);
  for (final box in page.boxes) {
    if (box.fill case final color?) {
      canvas.drawRect(box.rect, Paint()..color = ink == null ? color : paper);
    }
    canvas.drawRect(
      box.rect,
      Paint()
        ..color = ink ?? reportGrid
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.18,
    );
  }
  for (final text in page.texts) {
    final painter = reportTextPainter(
      text.text,
      text.fontSize,
      bold: text.bold,
    );
    painter.text = TextSpan(
      text: text.text,
      style: (painter.text! as TextSpan).style!.copyWith(
        color:
            activeLink?.contains(Offset(text.x, text.baseline)) == true
                ? const Color(0xff1976d2)
                : ink ?? text.color,
        decoration:
            activeLink?.contains(Offset(text.x, text.baseline)) == true
                ? TextDecoration.underline
                : null,
      ),
    );
    painter.layout();
    painter.paint(canvas, Offset(text.x, text.baseline - text.ascent));
    painter.dispose();
  }
}

class _Metrics {
  final _sizes = <(String, double, bool), ({double width, double ascent})>{};
  ({double width, double ascent}) measure(
    String text,
    double size,
    bool bold,
  ) => _sizes.putIfAbsent((text, size, bold), () {
    final p = reportTextPainter(text, size, bold: bold);
    final result = (
      width: p.width,
      ascent: p.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    );
    p.dispose();
    return result;
  });

  double width(String text, double size, bool bold) =>
      measure(text, size, bold).width;

  List<String> wrap(String text, double available, double size, bool bold) {
    final lines = <String>[];
    for (final _ in wrapInto(lines, text, available, size, bold)) {}
    return lines;
  }

  Iterable<void> wrapInto(
    List<String> lines,
    String text,
    double available,
    double size,
    bool bold,
  ) sync* {
    var words = 0;
    for (final paragraph in text.split('\n')) {
      var line = '';
      for (var word in paragraph
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty)) {
        if (++words % 8 == 0) yield null;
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
            throw LocalizedFormatException(() => l10n.reportColumnIsTooNarrow);
          }
          lines.add(part);
          word = String.fromCharCodes(runes.skip(low));
        }
        line = word;
      }
      lines.add(line);
    }
  }
}

class _Page {
  final texts = <ReportText>[];
  final boxes = <ReportBox>[];
  final fragments = <ReportRowFragment>[];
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
    Color color = reportInk,
  }) {
    if (value.isEmpty) return;
    final size = metrics.measure(value, fontSize, bold);
    page.texts.add(
      ReportText(
        text: value,
        x: x,
        baseline: top + size.ascent,
        width: size.width,
        ascent: size.ascent,
        fontSize: fontSize,
        bold: bold,
        color: color,
      ),
    );
  }

  void newPage({bool table = true}) {
    pages.add(_Page());
    final title = reportKindTitle(data.spec.kind, language);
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
      throw LocalizedFormatException(() => l10n.theUsableFrameAreaIsTooSmall);
    }
    if (y + height + lineHeight + padding * 2 > bottom) {
      newPage(table: false);
    }
    cells(headerLines, y, height, fill: reportHeader, bold: true);
    y += height;
  }

  void cells(
    List<List<String>> values,
    double top,
    double height, {
    Color? fill,
    bool bold = false,
  }) {
    var x = margin;
    for (var c = 0; c < columns.length; c++) {
      page.boxes.add(
        ReportBox(Rect.fromLTWH(x, top, columns[c], height), fill: fill),
      );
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

  final result = <ReportPage>[];

  Iterable<void> paginate() sync* {
    final weights = switch (data.spec.kind) {
      BomReportKind.articles => [12, 15, 30, 7, 8, 8, 10, 9, 9],
      BomReportKind.components => [19, 17, 8, 7, 9, 11, 11, 10, 9, 19],
      BomReportKind.breakdown => [17, 20, 34, 21, 14],
      BomReportKind.wiring => [
        19,
        19,
        10,
        14,
        11,
        10,
        15,
        11,
        if (data.columns.length > 8) ...[12, 12],
      ],
      BomReportKind.terminals => [17, 8, 8, 27, 21, 14, 14, 17],
      BomReportKind.connectionPoints => [20, 15, 34, 17, 14],
      BomReportKind.potentials => [17, 13, 14, 40, 16],
      BomReportKind.labels => [16, 25, 24, 13, 22],
      BomReportKind.mountingMaterials => [20, 21, 14, 10, 8, 14, 8, 13, 13],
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
      throw LocalizedFormatException(() => l10n.theUsableFrameAreaIsTooSmall);
    }
    cellInset = minimum == 0 ? padding : padding / 3;
    columns = weights.map((w) => minimum + remaining * w / sum).toList();
    newPage(table: false);
    yield null;
    paragraph(
      data.spec.title.isEmpty ? sheet.name : data.spec.title,
      bold: true,
    );
    yield null;
    paragraph(data.spec.note);
    paragraph(summary);
    yield null;
    if (data.spec.kind == BomReportKind.purchase) {
      paragraph(translations(language).purchasePackHint);
    }
    header();
    yield null;
    if (data.rows.isEmpty) paragraph(translations(language).noItems);
    for (var index = 0; index < data.rows.length; index++) {
      final row = data.rows[index];
      final lines = <List<String>>[];
      for (var c = 0; c < columns.length; c++) {
        final cell = <String>[];
        yield* metrics.wrapInto(
          cell,
          row.cells[c],
          columns[c] - cellInset * 2,
          size,
          false,
        );
        lines.add(cell);
      }
      final count = lines.map((l) => l.length).reduce(math.max);
      final height = count * lineHeight + padding * 2;
      if (height <= bottom - bodyTop && y + height > bottom) newPage();
      var start = 0;
      while (start < count) {
        yield null;
        final markerHeight = start > 0 ? 4.0 : 0.0;
        var capacity =
            ((bottom - y - padding * 2 - markerHeight) / lineHeight).floor();
        if (capacity < 1) {
          newPage();
          continue;
        }
        if (start > 0) {
          text(
            translations(language).rowContinued(index + 1),
            margin + padding,
            y,
            fontSize: 2.4,
            color: reportMuted,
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
          ReportRowFragment(
            rowIndex: index,
            sourceKey: row.sourceKey,
            startLine: start,
            endLine: end,
            lineCount: count,
            cells: fragmentCells,
            bounds: Rect.fromLTWH(margin, y, width, fragmentHeight),
            referenceBounds: Rect.fromLTWH(
              margin,
              y,
              columns.first,
              fragmentHeight,
            ),
          ),
        );
        y += fragmentHeight;
        start = end;
        if (start < count) {
          text(
            translations(language).rowContinuesOnTheNextPage(index + 1),
            margin,
            bottom,
            fontSize: 2.4,
            color: reportMuted,
          );
          newPage();
        }
      }
    }
    for (var i = 0; i < pages.length; i++) {
      yield null;
      final p = pages[i];
      final number =
          i == 0
              ? fullPageDesignation(sheet)
              : '${fullPageDesignation(sheet)}.${i + 1}';
      result.add(
        ReportPage(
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
  }
}
