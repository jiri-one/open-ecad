// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:math' as math;

import 'bom.dart';
import 'model.dart';
import 'print_metrics.dart';
import 'print_text.dart';

class ReportPrint {
  ReportPrint(this._project, this.sheet, this.data, this.content);

  static final _cache = <String, _TableLayout>{};
  _TableLayout? _layout;
  List<PrintedReportPage> get pages {
    for (final _ in prepare()) {}
    return _layout!.pages;
  }

  _ReportBuilder get _builder =>
      _ReportBuilder(sheet, data, content, summary, _project.documentLanguage);

  Iterable<void> prepare() sync* {
    if (_layout != null) return;
    final identity = StringBuffer(
      jsonEncode([
        sheet.id,
        fullPageDesignation(sheet),
        sheet.paperSizeMm.width,
        sheet.paperSizeMm.height,
        _project.documentLanguage,
        content.toJson(),
        data.spec.toJson(),
        data.spec.title.isEmpty ? sheet.name : null,
        summary,
        data.columns,
      ]),
    );
    for (final (i, row) in data.rows.indexed) {
      identity.writeln(jsonEncode([row.sourceKey, row.kind.name, row.cells]));
      if (i % 64 == 63) yield null;
    }
    final key = identity.toString();
    var result = _cache.remove(key);
    if (result == null) {
      for (final part in _builder.build()) {
        if (part != null) result = part;
        yield null;
      }
    }
    _layout ??= result!;
    _cache[key] = _layout!;
    if (_cache.length > 32) _cache.remove(_cache.keys.first);
  }

  void reuseCells(ReportPrint source) {
    final old = source._layout;
    if (old == null ||
        !identical(sheet, source.sheet) ||
        !sameJson(content.toJson(), source.content.toJson()) ||
        !identical(data.columns, source.data.columns) ||
        data.diagramNote != source.data.diagramNote ||
        data.rows.length != source.data.rows.length)
      return;
    var change = -1;
    for (var i = 0; i < data.rows.length; i++) {
      if (identical(data.rows[i], source.data.rows[i])) continue;
      if (change >= 0 ||
          data.rows[i].sourceKey != source.data.rows[i].sourceKey)
        return;
      change = i;
    }
    if (change < 0) {
      _layout = old;
      return;
    }
    _layout =
        _builder
            .build(
              previous: old,
              changed: change,
              oldCells: source.data.rows[change].cells,
            )
            .last!;
  }

  final EcadProject _project;
  final Sheet sheet;
  final ReportData data;
  final RectMm content;
  late final String summary = _summary();

  String _summary() {
    final kind = data.spec.kind;
    if (BomReportKind.harnessReports.contains(kind))
      return (kind == BomReportKind.harnessParts
              ? Msg.harnessPartsHint
              : Msg.harnessReportHint)
          .render(_project.documentLanguage);
    if (kind == BomReportKind.cables)
      return Msg.cablesHint.render(_project.documentLanguage);
    if (kind == BomReportKind.cableCores)
      return Msg.coresHint.render(_project.documentLanguage);
    if (kind == BomReportKind.wiring)
      return [
        Msg.wiringReportHint.render(_project.documentLanguage),
        if (data.diagramNote case final note?) note,
      ].join(' ');
    if (kind == BomReportKind.terminals)
      return Msg.terminalsReportHint.render(_project.documentLanguage);
    if (kind == BomReportKind.connectionPoints)
      return Msg.connectionPointsReportHint.render(_project.documentLanguage);
    if (kind == BomReportKind.potentials)
      return Msg.potentialsReportHint.render(_project.documentLanguage);
    if (kind == BomReportKind.labels)
      return Msg.labelsReportHint.render(_project.documentLanguage);
    if (kind == BomReportKind.mountingMaterials)
      return Msg.mountingMaterialsReportHint.render(_project.documentLanguage);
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
    if (kind == BomReportKind.articles || kind == BomReportKind.purchase) {
      for (final h in _project.harnesses) {
        for (final b in h.branches) {
          used.addAll(b.parts.map((p) => p.articleId));
        }
      }
    }
    final summary = Msg.reportSummary(
      _project.articles.where((a) => used.contains(a.id) && !a.complete).length,
      components.where((c) => c.articleId == null).length,
      components.where((c) => c.quantity.baseUnits == null).length,
    ).render(_project.documentLanguage);
    return data.spec.template?.filterBy == null
        ? summary
        : Msg.reportProjectSummary(summary).render(_project.documentLanguage);
  }
}

typedef PrintedReportText =
    ({
      String text,
      String source,
      int object,
      PrintedRun run,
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
  final RectMm bounds;
  final RectMm? referenceBounds;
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
  PrintedReportPage._renumber(PrintedReportPage source, this.index, this.number)
    : sheetId = source.sheetId,
      sizeMm = source.sizeMm,
      texts = source.texts,
      boxes = source.boxes,
      rowFragments = source.rowFragments;
  final String sheetId, number;
  final int index;
  final SizeMm sizeMm;
  final List<PrintedReportText> texts;
  final List<PrintedReportBox> boxes;
  final List<PrintedReportRowFragment> rowFragments;
}

class _Metrics {
  final _runs = <(String, double, bool), PrintedRun>{};
  PrintedRun run(String text, double size, bool bold) =>
      _runs.putIfAbsent((text, size, bold), () => PrintedRun(text, size, bold));

  double width(String text, double size, bool bold) {
    final line = run(text, size, bold);
    return math.max(line.width, line.ink.right) - math.min(0, line.ink.left);
  }

  List<String> wrap(String text, double available, double size, bool bold) =>
      wrapSteps(text, available, size, bold).last!;

  Iterable<List<String>?> wrapSteps(
    String text,
    double available,
    double size,
    bool bold,
  ) sync* {
    final lines = <String>[];
    for (final paragraph in printSource(text).split(drawingLineBreak)) {
      var line = '';
      for (final word in paragraph
          .split(RegExp(r' +'))
          .where((s) => s.isNotEmpty)) {
        yield null;
        final next = line.isEmpty ? word : '$line $word';
        if (width(next, size, bold) <= available) {
          line = next;
          continue;
        }
        if (line.isNotEmpty) lines.add(line);
        if (width(word, size, bold) <= available) {
          line = word;
          continue;
        }
        // A narrow column can split a long identifier hundreds of times.
        line = '';
        for (final cluster in printClusters(word)) {
          final candidate = line + cluster.source;
          if (width(candidate, size, bold) <= available) {
            line = candidate;
            continue;
          }
          if (line.isEmpty || width(cluster.source, size, bold) > available) {
            throw const EcadException(
              Msg.reportColumnIsTooNarrow,
              code: 'invalid_report_layout',
            );
          }
          lines.add(line);
          line = cluster.source;
          yield null;
        }
      }
      lines.add(line);
    }
    yield lines;
  }
}

typedef _TableLayout =
    ({
      List<PrintedReportPage> pages,
      List<List<List<String>>> rows,
      double bodyTop,
    });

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
  (ReportRow, List<List<String>>, double)? activeGroup;
  var y = 0.0;
  _Page get page => pages.last;

  void text(
    String value,
    double x,
    double top, {
    double fontSize = size,
    bool bold = false,
    bool muted = false,
    String? source,
    int? object,
  }) {
    if (value.isEmpty) return;
    final run = metrics.run(value, fontSize, bold);
    page.texts.add((
      text: value,
      source: source ?? value,
      object: object ?? page.texts.length,
      run: run,
      x: x - math.min(0, run.ink.left),
      top: top,
      fontSize: fontSize,
      bold: bold,
      muted: muted,
    ));
  }

  void newPage({bool table = true}) {
    pages.add(_Page());
    final title = reportKindTitle(data.spec.kind, language);
    text(title, margin, content.y, fontSize: 4.5, bold: true);
    y = tableTop;
    if (!table) return;
    header();
    if (activeGroup case (final row, final lines, final height)) {
      if (bottom - y >= height + lineHeight + padding * 2 + 4) {
        cells(lines, row.cells, y, height, bold: true, group: true);
        y += height;
        bodyTop = y;
      }
    }
  }

  late final headerLines = [
    for (var i = 0; i < columns.length; i++)
      metrics.wrap(data.columns[i], columns[i] - cellInset * 2, size, true),
  ];
  late final headerHeight =
      headerLines.map((l) => l.length).reduce(math.max) * lineHeight +
      padding * 2;

  void header() {
    final height = headerHeight;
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
    cells(headerLines, data.columns, y, height, bold: true);
    y += height;
  }

  void cells(
    List<List<String>> values,
    List<String> sources,
    double top,
    double height, {
    bool bold = false,
    bool group = false,
    int start = 0,
    List<int>? firstLines,
  }) {
    var x = margin;
    for (var c = 0; c < (group ? 1 : columns.length); c++) {
      final w = group ? width : columns[c];
      page.boxes.add((
        rect: RectMm(x: x, y: top, width: w, height: height),
        header: bold,
      ));
      final object = page.texts.length;
      final align = group ? ReportAlignment.left : data.layout[c].alignment;
      final first = firstLines?[c] ?? values[c].indexWhere((s) => s.isNotEmpty);
      for (var l = 0; l < values[c].length; l++) {
        final line = values[c][l];
        final space = w - cellInset * 2 - metrics.width(line, size, bold);
        final shift = switch (align) {
          ReportAlignment.left => 0.0,
          ReportAlignment.center => space / 2,
          ReportAlignment.right => space,
        };
        text(
          line,
          x + cellInset + shift,
          top + padding + l * lineHeight,
          bold: bold,
          object: object,
          source: start + l == first ? printSource(sources[c]) : '',
        );
      }
      x += w;
    }
  }

  void paragraph(String value, {bool bold = false}) {
    if (value.isEmpty) return;
    final lines = metrics.wrap(value, width - padding * 2, size, bold);
    var object = page.texts.length;
    var source = printSource(value);
    for (final line in lines) {
      if (y + lineHeight + padding > bottom) {
        newPage(table: false);
        object = page.texts.length;
      }
      text(
        line,
        margin + padding,
        y + padding,
        bold: bold,
        object: object,
        source: source,
      );
      if (line.isNotEmpty) source = '';
      y += lineHeight;
    }
    y += padding * 2;
  }

  String _number(int index) =>
      index == 0
          ? fullPageDesignation(sheet)
          : '${fullPageDesignation(sheet)}.${index + 1}';

  // A shorter row may now fit on the page preceding its old first fragment.
  bool _resume(_TableLayout old, int row, List<PrintedReportPage> prefix) {
    bodyTop = old.bodyTop;
    for (final p in old.pages) {
      for (final fragment in p.rowFragments) {
        if (fragment.rowIndex != row - 1 || fragment.continuesAfter) continue;
        y = fragment.bounds.bottom;
        pages.add(
          _Page()
            ..texts.addAll(p.texts.takeWhile((t) => t.top < y))
            ..boxes.addAll(p.boxes.takeWhile((b) => b.rect.y < y))
            ..fragments.addAll(
              p.rowFragments.takeWhile((f) => f.rowIndex < row),
            ),
        );
        return true;
      }
      prefix.add(p);
    }
    return false;
  }

  Iterable<_TableLayout?> build({
    _TableLayout? previous,
    int changed = 0,
    List<String>? oldCells,
  }) sync* {
    final defaults = data.spec.availableFields;
    final weights = [
      for (final column in data.layout)
        column.width == 0 ? defaults[column.field]! : column.width,
    ];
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
    final result = <PrintedReportPage>[];
    final wrapped =
        previous == null ? <List<List<String>>>[] : [...previous.rows];
    if (previous != null && changed > 0) {
      if (!_resume(previous, changed, result)) {
        yield* _ReportBuilder(sheet, data, content, summary, language).build();
        return;
      }
    } else {
      newPage(table: false);
      paragraph(
        data.spec.title.isEmpty ? sheet.name : data.spec.title,
        bold: true,
      );
      paragraph(data.spec.note);
      paragraph(summary);
      if (data.spec.template?.filterBy case final field?) {
        paragraph(
          Msg.reportFilterSummary(
            field.labelText.render(language),
            data.spec.template!.filter,
          ).render(language),
        );
      }
      if (data.spec.kind == BomReportKind.purchase) {
        paragraph(Msg.purchasePackHint.render(language));
      }
      header();
      if (data.rows.isEmpty) paragraph(Msg.noItems.render(language));
    }
    final boundaries = <int, int>{
      if (previous != null)
        for (final p in previous.pages)
          if (p.rowFragments.firstOrNull case final first?)
            if (!first.continuesBefore && first.bounds.y == bodyTop)
              first.rowIndex: p.index,
    };
    Iterable<_TableLayout?> wrapRow(int index) sync* {
      final row = data.rows[index];
      final measured = <List<String>>[];
      final group = row.kind == ReportRowKind.group;
      for (var c = 0; c < columns.length; c++) {
        if (previous != null && oldCells![c] == row.cells[c]) {
          measured.add(previous.rows[index][c]);
        } else {
          for (final lines in metrics.wrapSteps(
            row.cells[c],
            (group ? width : columns[c]) - cellInset * 2,
            size,
            row.kind != ReportRowKind.item,
          )) {
            if (lines != null) measured.add(lines);
            yield null;
          }
        }
      }
      if (previous == null) {
        wrapped.add(measured);
      } else {
        wrapped[index] = measured;
      }
    }

    int? suffix;
    rows:
    for (var index = changed; index < data.rows.length; index++) {
      final row = data.rows[index];
      if (previous != null && index == changed) {
        yield* wrapRow(index);
      } else if (index >= wrapped.length) {
        yield* wrapRow(index);
      }
      final lines = wrapped[index];
      final count = lines.map((l) => l.length).reduce(math.max);
      final height = count * lineHeight + padding * 2;
      final firstLines = [
        for (final cell in lines) cell.indexWhere((s) => s.isNotEmpty),
      ];
      final group = row.kind == ReportRowKind.group;
      if (group || row.kind == ReportRowKind.total) {
        activeGroup = null;
        bodyTop = tableTop + headerHeight;
      }
      final space = bottom - bodyTop;
      var needed = height;
      if (group && index + 1 < data.rows.length) {
        if (index + 1 == wrapped.length) yield* wrapRow(index + 1);
        final next = wrapped[index + 1].map((c) => c.length).reduce(math.max);
        final pair = height + next * lineHeight + padding * 2;
        needed = pair <= space ? pair : height + lineHeight + padding * 2;
      }
      if (group && index > 0 && data.spec.template!.pagePerGroup ||
          y + needed > bottom && needed <= space) {
        newPage();
      }
      var start = 0;
      while (start < count) {
        yield null;
        final markerHeight = start > 0 ? 4.0 : 0.0;
        final capacity =
            ((bottom - y - padding * 2 - markerHeight) / lineHeight).floor();
        if (capacity < 1) {
          newPage();
          continue;
        }
        // All remaining rows are identical after this single edited row.
        if (index > changed &&
            start == 0 &&
            y == bodyTop &&
            page.fragments.isEmpty &&
            boundaries.containsKey(index)) {
          suffix = boundaries[index];
          pages.removeLast();
          break rows;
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
        cells(
          fragmentCells,
          row.cells,
          y,
          fragmentHeight,
          bold: row.kind != ReportRowKind.item,
          group: group,
          start: start,
          firstLines: firstLines,
        );
        final device = data.deviceColumn;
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
            referenceBounds:
                device >= 0 &&
                        row.kind == ReportRowKind.item &&
                        fragmentCells[device].any(
                          (line) => line.trim().isNotEmpty,
                        )
                    ? RectMm(
                      x: columns.take(device).fold(margin, (x, w) => x + w),
                      y: y,
                      width: columns[device],
                      height: fragmentHeight,
                    )
                    : null,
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
      if (group) {
        activeGroup = (row, lines, height);
        if (bottom - bodyTop >= height + lineHeight + padding * 2 + 4) {
          bodyTop += height;
        }
      }
    }
    for (final p in pages) {
      yield null;
      result.add(
        PrintedReportPage(
          sheetId: sheet.id,
          index: result.length,
          number: _number(result.length),
          sizeMm: sheet.paperSizeMm,
          texts: p.texts,
          boxes: p.boxes,
          rowFragments: p.fragments,
        ),
      );
    }
    if (suffix != null) {
      for (final p in previous!.pages.skip(suffix)) {
        result.add(
          p.index == result.length
              ? p
              : PrintedReportPage._renumber(
                p,
                result.length,
                _number(result.length),
              ),
        );
      }
    }
    yield (
      pages: List<PrintedReportPage>.unmodifiable(result),
      rows: wrapped,
      bodyTop: bodyTop,
    );
  }
}
