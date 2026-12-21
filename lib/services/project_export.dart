// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../l10n/language.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/services.dart';
import 'print_glyphs.dart';
import 'drawing_text.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'document_layout.dart';
import 'export_images.dart';
import 'export_pdf_objects.dart';
import 'export_fonts.dart';
import 'export_options.dart';
import 'project_persistence.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';

part 'print_resources.dart';

class ProjectExportService {
  ProjectExportService({ProjectPersistence? persistence})
    : _persistence = persistence ?? ProjectPersistence();

  final ProjectPersistence _persistence;
  static const pageWidth = 1100.0;
  static const pageHeight = 780.0;

  String svg(
    EcadProject project, {
    String? sheetId,
    ExportOptions options = const ExportOptions(),
    void Function(CoreText)? onWarning,
  }) {
    final ids = options.resolve(project, sheetId);
    final document = layoutDocument(project, options: options)
      ..requireExportable(sheetIds: ids);
    final output = StringBuffer();
    for (final _ in _writeSvg(
      output,
      project,
      _pages(document, ids),
      _PrintResources(options),
      onWarning,
    )) {}
    return output.toString();
  }

  Iterable<void> _writeSvg(
    StringBuffer buffer,
    EcadProject project,
    List<DocumentPage> pages,
    _PrintResources resources,
    void Function(CoreText)? onWarning,
  ) sync* {
    final width = pages.map((p) => p.sizeMm.width).reduce(math.max);
    final height = pages.fold<double>(0, (h, p) => h + p.sizeMm.height);
    buffer
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(_svgStart(width, height, unit: 'mm'))
      ..writeln('<title>${_xml(project.name)}</title>')
      ..writeln('<desc>${_xml(project.description)}</desc>')
      ..writeln(ExportFonts.svgTextStyle)
      ..writeln(ExportFonts.loaded?.svgStyle ?? '');
    var offset = 0.0;
    for (final page in pages) {
      buffer.writeln(
        '<svg data-sheet="${_xml(page.sheet.id)}" data-page="${_xml(page.number)}" x="0" y="${_n(offset)}" width="${_n(page.sizeMm.width)}" height="${_n(page.sizeMm.height)}" viewBox="0 0 ${_n(page.sizeMm.width)} ${_n(page.sizeMm.height)}">',
      );
      page.drawing.replay(
        buffer.write,
        encodeImage: resources.svgImage,
        renderText:
            _VectorText(
              null,
              '${page.sheet.id}-${page.report?.index ?? 0}',
            ).call,
      );
      if (onWarning != null) page.captionWarnings.forEach(onWarning);
      buffer.writeln('</svg>');
      offset += page.sizeMm.height;
      yield null;
    }
    buffer.writeln('</svg>');
  }

  Future<DocumentLayout> _prepare(
    EcadProject project,
    Stopwatch slice,
    Set<String>? sheetIds,
    ExportOptions options,
  ) async {
    late DocumentLayout layout;
    for (final step in prepareExportLayout(
      project,
      sheetIds: sheetIds,
      options: options,
    )) {
      if (step != null) layout = step;
      if (slice.elapsedMilliseconds >= 12) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
    }
    return layout;
  }

  Future<Uint8List> pdf(
    EcadProject project, {
    String? sheetId,
    ExportOptions options = const ExportOptions(),
    void Function(CoreText)? onWarning,
  }) async {
    final ids = options.resolve(project, sheetId);
    final fonts = await ExportFonts.load();
    final slice = Stopwatch()..start();
    final layout = await _prepare(project, slice, ids, options);
    final pages = _pages(layout, ids);
    final destinations = <String, Map<String, Vec2>>{};
    final targetIds = <String>{};
    for (final page in pages) {
      if (page.report == null) {
        final targets = {
          for (final device in page.sheet.devices) device.id: device.position,
          for (final marker in page.sheet.continuations)
            marker.id: marker.position,
        };
        destinations[page.sheet.id] = targets;
        targetIds.addAll(targets.keys);
      }
      if (slice.elapsedMilliseconds >= 12) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
    }
    final regular = PositionedPdfFont(fonts.regular);
    final bold = PositionedPdfFont(fonts.bold);
    final document = pw.Document(
      title: visibleDrawingText(project.name),
      subject: visibleDrawingText(project.description),
      creator: 'Open ECAD',
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
    );
    final resources = _PrintResources(options, document.document);
    final pdfFonts = _PdfFonts(document.document, fonts, regular, bold);
    for (final page in pages) {
      if (slice.elapsedMilliseconds >= 12) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
      final format = PdfPageFormat(
        page.sizeMm.width * PdfPageFormat.mm,
        page.sizeMm.height * PdfPageFormat.mm,
      );
      final links = _PdfPageLinks(page.sheet, targetIds);
      if (page.report case final report?) {
        final reportLayout = layout.reports[page.sheet.id]!;
        for (final link in layoutReportNavigationLinks(reportLayout, report)) {
          links.add(link.target.device.id, link.bounds, paperMm: true);
        }
      }
      await resources.prepare(page);
      final layers = _PdfLayers(resources, format, pdfFonts);
      page.drawing.replay(
        layers.vectors,
        renderText: _VectorText(pdfFonts).call,
        encodeImage: resources.svgImage,
        image:
            (b) => layers.image(
              b.data,
              b.origin,
              b.width,
              b.height,
              rotation: b.rotation,
              opacity: b.opacity,
            ),
        link: (link) {
          if (link.reference case final run?) {
            links.addReference(link.target, run);
          } else if (link.line case final l?) {
            links.add(link.target, l.bounds);
          } else {
            links.add(link.target, link.bounds!);
          }
        },
      );
      if (onWarning != null) page.captionWarnings.forEach(onWarning);
      // Document.save would render every deferred page in a single event.
      final output = pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (context) {
          context.document.outline.add(
            SheetBookmark(
              context.document,
              title: visibleDrawingText('${page.number} · ${page.sheet.name}'),
              dest: context.page,
            ),
          );
          pdfFonts.attach(context.page);
          links.attach(context, destinations[page.sheet.id] ?? const {});
          return layers.build();
        },
      );
      output.generate(document);
      output.postProcess(document);
      pdfFonts.endPage();
    }
    return document.document.save();
  }

  List<DocumentPage> _pages(DocumentLayout document, Set<String>? sheetIds) {
    final pages =
        document.pages
            .where((p) => sheetIds == null || sheetIds.contains(p.sheet.id))
            .toList();
    if (pages.isEmpty) {
      throw LocalizedFormatException(() => l10n.sheetToExportDoesNotExist);
    }
    return pages;
  }

  String _fileName(
    EcadProject project,
    String? sheetId,
    ExportOptions options,
    String extension,
  ) {
    final strings = translations(project.documentLanguage);
    final suffix = switch (sheetId == null ? options.sheetIds?.length : 1) {
      null => '',
      1 => strings.sheetSuffix,
      _ => strings.sheetSelectionSuffix,
    };
    return '${ProjectPersistence.safeFileName(project.name)}$suffix.$extension';
  }

  Future<String?> saveSvg(
    EcadProject project, {
    String? sheetId,
    ExportOptions options = const ExportOptions(),
    void Function(CoreText)? onWarning,
  }) async {
    final ids = options.resolve(project, sheetId);
    await ExportFonts.load();
    final slice = Stopwatch()..start();
    final layout = await _prepare(project, slice, ids, options);
    final output = StringBuffer();
    final bytes = BytesBuilder(copy: false);
    final pages = _pages(layout, ids);
    final resources = _PrintResources(options);
    for (final page in pages) {
      await resources.prepare(page);
    }
    for (final _ in _writeSvg(output, project, pages, resources, onWarning)) {
      // Keep UTF-8 conversion inside the page budget.
      bytes.add(utf8.encode(output.toString()));
      output.clear();
      if (slice.elapsedMilliseconds >= 12) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
    }
    bytes.add(utf8.encode(output.toString()));
    return _persistence.saveBytes(
      bytes.takeBytes(),
      fileName: _fileName(project, sheetId, options, 'svg'),
      mimeType: 'image/svg+xml',
      extension: 'svg',
    );
  }

  Future<String?> savePdf(
    EcadProject project, {
    String? sheetId,
    ExportOptions options = const ExportOptions(),
    void Function(CoreText)? onWarning,
  }) async => _persistence.saveBytes(
    await pdf(
      project,
      sheetId: sheetId,
      options: options,
      onWarning: onWarning,
    ),
    fileName: _fileName(project, sheetId, options, 'pdf'),
    mimeType: 'application/pdf',
    extension: 'pdf',
  );

  String csv(EcadProject project, {required String sheetId}) {
    final sheet = project.sheetById(sheetId);
    if (sheet == null) {
      throw LocalizedFormatException(() => l10n.sheetToExportDoesNotExist);
    }
    final data = buildReport(project, sheet, forCsv: true);
    return reportCsv(data.columns, data.rows);
  }

  Future<String?> saveCsv(
    EcadProject project, {
    required String sheetId,
  }) async {
    final sheet = project.sheetById(sheetId);
    if (sheet == null) {
      throw LocalizedFormatException(() => l10n.sheetToExportDoesNotExist);
    }
    final large = needsReportBatches(project);
    final data = await prepareCsvData(project, sheet);
    final bytes =
        !large
            ? _csvBytes(data)
            : kIsWeb
            ? await _webCsvBytes(data)
            : await compute(_csvBytes, data);
    return _persistence.saveBytes(
      bytes,
      fileName: translations(
        project.documentLanguage,
      ).bomFile(ProjectPersistence.safeFileName(project.name)),
      mimeType: 'text/csv',
      extension: 'csv',
    );
  }

  static Uint8List _csvBytes(ReportData data) =>
      utf8.encode('\ufeff${reportCsv(data.columns, data.rows)}');

  static Future<Uint8List> _webCsvBytes(ReportData data) async {
    final bytes = BytesBuilder(copy: false)..add(utf8.encode('\ufeff'));
    final slice = Stopwatch()..start();
    for (final line in reportCsvLines(data.columns, data.rows)) {
      bytes.add(utf8.encode(line));
      if (slice.elapsedMicroseconds < 3000) continue;
      await Future<void>.delayed(Duration.zero);
      slice.reset();
    }
    return bytes.takeBytes();
  }

  static String symbolSvg(DeviceKind kind) => symbolPrint(
    definitionFor(kind).graphics,
    '#26374d',
    _VectorText(null).call,
  );
}

String _svgStart(double width, double height, {String unit = ''}) {
  final w = _n(width), h = _n(height);
  return '<svg xmlns="http://www.w3.org/2000/svg" width="$w$unit" height="$h$unit" viewBox="0 0 $w $h">';
}

String _n(num value) =>
    value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
String _xml(String value) => _escapeXml(visibleDrawingText(value));
String _escapeXml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;')
    .replaceAll('\r', '&#13;')
    .replaceAll('\n', '&#10;')
    .replaceAll('\t', '&#9;');

class _PdfPageLinks {
  _PdfPageLinks(this.sheet, this.targetIds);

  final Sheet sheet;
  final Set<String> targetIds;
  final _links = <({String destination, Rect bounds, bool paperMm})>[];

  void addReference(String id, ContinuationRun run) {
    if (!targetIds.contains(id)) return;
    if (run.angle % 90 == 0) {
      add(id, run.bounds);
      return;
    }
    // Many PDF viewers use only Rect. Inscribed strips keep neighbouring lines disjoint.
    final c = math.cos(run.radians), s = math.sin(run.radians);
    final vertical = s.abs() > c.abs();
    final a = vertical ? s : c, b = vertical ? c : s;
    final length = vertical ? run.bounds.height : run.bounds.width;
    final count = (length / 2).ceil() | 1;
    final step = length / count;
    final halfWidth = run.size.width / 2;
    final halfHeight = run.size.height / 2;
    for (var i = 0; i < count; i++) {
      final u = -length / 2 + i * step;
      final mid = u + step / 2;
      final first = (halfWidth - a.abs() * step / 2) / b.abs();
      final second = (halfHeight - b.abs() * step / 2) / a.abs();
      final low = math.max(-a * mid / b - first, b * mid / a - second);
      final high = math.min(-a * mid / b + first, b * mid / a + second);
      if (high - low < .001) continue;
      final strip =
          vertical
              ? Rect.fromLTRB(low, u, high, u + step)
              : Rect.fromLTRB(u, low, u + step, high);
      add(id, strip.shift(run.center));
    }
  }

  void add(String destination, Rect bounds, {bool paperMm = false}) {
    if (!targetIds.contains(destination) || bounds.isEmpty) return;
    _links.add((destination: destination, bounds: bounds, paperMm: paperMm));
  }

  void attach(pw.Context context, Map<String, Vec2> destinations) {
    final transform = SheetTransform(sheet);
    final height = sheet.paperSizeMm.height * PdfPageFormat.mm;
    final paper = Rect.fromLTWH(
      0,
      0,
      sheet.paperSizeMm.width * PdfPageFormat.mm,
      height,
    );
    for (final entry in destinations.entries) {
      final point = transform.toPdfPoints(entry.value);
      context.document.pdfNames.addDest(
        'ecad:${entry.key}',
        context.page,
        posX: point.x,
        posY: height - point.y,
      );
    }
    for (final link in _links) {
      Vec2 toPoints(double x, double y) =>
          link.paperMm
              ? Vec2(x, y) * PdfPageFormat.mm
              : transform.toPdfPoints(Vec2(x, y));
      final start = toPoints(link.bounds.left, link.bounds.top);
      final end = toPoints(link.bounds.right, link.bounds.bottom);
      final rect = Rect.fromLTRB(
        start.x,
        start.y,
        end.x,
        end.y,
      ).intersect(paper);
      if (rect.isEmpty) continue;
      PdfAnnot(
        context.page,
        PdfAnnotNamedLink(
          rect: PdfRect(
            rect.left,
            height - rect.bottom,
            rect.width,
            rect.height,
          ),
          dest: 'ecad:${link.destination}',
        ),
      );
    }
  }
}
