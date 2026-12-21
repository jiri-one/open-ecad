// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/print_layout.dart' show PrintedRun, frameTextAscent;
import 'package:flutter/painting.dart';

import 'export_fonts.dart';
import 'drawing_text.dart';
import 'frame_layout.dart';

const reportInk = Color(0xff1e293b);
const reportMuted = Color(0xff526276);
const reportGrid = Color(0xffbdc7d3);
const reportHeader = Color(0xffedf1f5);

DrawingTextPainter reportTextPainter(
  String text,
  double size, {
  bool bold = false,
  Color color = reportInk,
  bool underline = false,
}) => DrawingTextPainter(
  text,
  TextStyle(
    fontSize: size,
    fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
    color: color,
    decoration: underline ? TextDecoration.underline : null,
    height: 1.25,
  ),
)..layout();

typedef LabelLine =
    ({
      String text,
      Rect bounds,
      double baseline,
      double size,
      bool bold,
      PrintedFieldKind? field,
      int? captionNumber,
    });

class LabelLayout {
  LabelLayout(
    this.text,
    this.fontSize, {
    bool bold = false,
    PrintedFieldKind? field,
  }) {
    var top = 0.0, width = 0.0;
    for (final row in text.split(_break)) {
      final painter = reportTextPainter(row, fontSize, bold: bold);
      lines.add((
        text: row,
        field: field,
        captionNumber: null,
        bounds: Offset(0, top) & painter.size,
        baseline:
            top +
            painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
        size: fontSize,
        bold: bold,
      ));
      top += painter.height;
      width = math.max(width, painter.width);
      painter.dispose();
    }
    size = Size(width, top);
  }

  static final _break = RegExp(r'\r\n|[\n\r\u0085\u2028\u2029]');
  static bool multiline(String text) => _break.hasMatch(text);
  final String text;
  final double fontSize;
  final lines = <LabelLine>[];
  late final Size size;

  Iterable<LabelLine> at(Offset origin) => lines.map(
    (row) => (
      text: row.text,
      field: row.field,
      captionNumber: row.captionNumber,
      bounds: row.bounds.shift(origin),
      baseline: origin.dy + row.baseline,
      size: row.size,
      bold: row.bold,
    ),
  );

  void paint(Canvas canvas, Color color, {bool underline = false}) {
    for (final row in lines) {
      final painter = reportTextPainter(
        row.text,
        fontSize,
        bold: row.bold,
        color: color,
        underline: underline,
      );
      painter.paint(canvas, row.bounds.topLeft);
      painter.dispose();
    }
  }
}

class ReportText {
  const ReportText({
    required this.text,
    required this.source,
    required this.object,
    required this.run,
    required this.x,
    required this.baseline,
    required this.width,
    required this.ascent,
    required this.fontSize,
    this.bold = false,
    this.color = reportInk,
  });
  final String text;
  final PrintedRun run;
  final String source;
  final int object;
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
  final Rect bounds;
  final Rect? referenceBounds;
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
  ReportLayout(this.printed, this.data, List<ReportPage> pages)
    : pages = List.unmodifiable(pages);
  final PrintedSheet printed;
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
  for (final fragment in page.rowFragments) {
    final id = layout.printed.reportComponent(fragment.rowIndex);
    final bounds = fragment.referenceBounds;
    if (id != null && bounds != null) yield (bounds: bounds, componentId: id);
  }
}

List<ReportNavigationLink> layoutReportNavigationLinks(
  ReportLayout layout,
  ReportPage page,
) => [
  for (final link in reportComponentLinks(layout, page))
    if (layout.printed.navigation(link.componentId).singleOrNull
        case final target?)
      ReportNavigationLink(link.bounds, target),
];

final _preparedPages = Expando<({ExportFonts? fonts, ReportPage page})>();

ReportLayout layoutReport(EcadProject project, Sheet sheet) =>
    preparePrintedReport(PrintedDocument(project).sheet(sheet));

ReportLayout preparePrintedReport(PrintedSheet printed) =>
    prepareReportLayout(printed).last!;

Iterable<ReportLayout?> prepareReportLayout(PrintedSheet printed) sync* {
  final report = printed.report!;
  try {
    yield* printed.prepareReportPages().map((_) => null);
    final pages = <ReportPage>[];
    for (final page in printed.reportPages) {
      pages.add(_preparePage(page));
      yield null;
    }
    yield ReportLayout(printed, report, pages);
  } on EcadException catch (error) {
    throw LocalizedFormatException(() => error.message);
  }
}

ReportPage _preparePage(PrintedReportPage page) {
  final cached = _preparedPages[page];
  if (cached != null && cached.fonts == ExportFonts.loaded) return cached.page;
  final result = _measurePage(page);
  _preparedPages[page] = (fonts: ExportFonts.loaded, page: result);
  return result;
}

ReportPage _measurePage(PrintedReportPage page) {
  Rect rect(RectMm box) => Rect.fromLTWH(box.x, box.y, box.width, box.height);
  ReportText measure(PrintedReportText item) {
    final ascent = frameTextAscent(item.fontSize, height: 1.25);
    return ReportText(
      text: item.run.clusters.map((c) => c.cluster.text).join(),
      source: item.source,
      object: item.object,
      run: item.run,
      x: item.x,
      baseline: item.top + ascent,
      width: item.run.width,
      ascent: ascent,
      fontSize: item.fontSize,
      bold: item.bold,
      color: item.muted ? reportMuted : reportInk,
    );
  }

  return ReportPage(
    sheetId: page.sheetId,
    index: page.index,
    number: page.number,
    sizeMm: page.sizeMm,
    texts: page.texts.map(measure).toList(),
    boxes: [
      for (final b in page.boxes)
        ReportBox(rect(b.rect), fill: b.header ? reportHeader : null),
    ],
    rowFragments: [
      for (final f in page.rowFragments)
        ReportRowFragment(
          rowIndex: f.rowIndex,
          sourceKey: f.sourceKey,
          startLine: f.startLine,
          endLine: f.endLine,
          lineCount: f.lineCount,
          cells: f.cells,
          bounds: rect(f.bounds),
          referenceBounds:
              f.referenceBounds == null ? null : rect(f.referenceBounds!),
        ),
    ],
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
    final active = activeLink?.contains(Offset(text.x, text.baseline)) == true;
    paintPrintedRun(
      canvas,
      text.run,
      Offset(text.x, text.baseline),
      active ? const Color(0xff1976d2) : ink ?? text.color,
      underline: active,
    );
  }
}
