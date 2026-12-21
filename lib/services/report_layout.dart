// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';

import 'export_fonts.dart';
import 'frame_layout.dart';

const reportInk = Color(0xff1e293b);
const reportMuted = Color(0xff526276);
const reportGrid = Color(0xffbdc7d3);
const reportHeader = Color(0xffedf1f5);

TextPainter reportTextPainter(String text, double size, {bool bold = false}) =>
    TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'NotoSans',
          fontFeatures: ExportFonts.features,
          fontSize: size,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          color: reportInk,
          height: 1.25,
        ),
      ),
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
    if (id != null) yield (bounds: fragment.referenceBounds, componentId: id);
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
    prepareReport(PrintedDocument(project).sheet(sheet));

ReportLayout prepareReport(PrintedSheet printed) {
  final report = printed.report!;
  try {
    return ReportLayout(printed, report, [
      for (final page in printed.reportPages) _preparePage(page),
    ]);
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
    final painter = reportTextPainter(
      item.text,
      item.fontSize,
      bold: item.bold,
    );
    final ascent = painter.computeDistanceToActualBaseline(
      TextBaseline.alphabetic,
    );
    final width = painter.width;
    painter.dispose();
    return ReportText(
      text: item.text,
      x: item.x,
      baseline: item.top + ascent,
      width: width,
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
          referenceBounds: rect(f.referenceBounds),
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
