// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../l10n/language.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../editor/drawing_graphics.dart';
import '../editor/spatial_index.dart';
import 'cabinet_guides.dart';
import 'document_layout.dart';
import 'export_images.dart';
import 'export_pdf_objects.dart';
import 'export_fonts.dart';
import 'export_options.dart';
import 'frame_layout.dart';
import 'project_persistence.dart';
import 'report_layout.dart';
import 'schematic_annotations.dart';
import 'wire_strokes.dart';
import 'mounting_annotations.dart';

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
    )) {}
    return output.toString();
  }

  Iterable<void> _writeSvg(
    StringBuffer buffer,
    EcadProject project,
    List<DocumentPage> pages,
    _PrintResources resources,
  ) sync* {
    final resolver = ProjectResolver(project);
    final width = pages.map((p) => p.sizeMm.width).reduce(math.max);
    final height = pages.fold<double>(0, (h, p) => h + p.sizeMm.height);
    buffer
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln(_svgStart(width, height, unit: 'mm'))
      ..writeln('<title>${_xml(project.name)}</title>')
      ..writeln('<desc>${_xml(project.description)}</desc>')
      ..writeln(ExportFonts.loaded?.svgStyle ?? '');
    var offset = 0.0;
    for (final page in pages) {
      buffer.writeln(
        '<svg data-sheet="${_xml(page.sheet.id)}" data-page="${_xml(page.number)}" x="0" y="${_n(offset)}" width="${_n(page.sizeMm.width)}" height="${_n(page.sizeMm.height)}" viewBox="0 0 ${_n(page.sizeMm.width)} ${_n(page.sizeMm.height)}">',
      );
      _PageRenderer(resources, page).write(resolver, buffer.write);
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
  }) async {
    final ids = options.resolve(project, sheetId);
    final fonts = await ExportFonts.load();
    final slice = Stopwatch()..start();
    final layout = await _prepare(project, slice, ids, options);
    final resolver = ProjectResolver(project);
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
    final regular = pw.Font.ttf(fonts.regular);
    final bold = pw.Font.ttf(fonts.bold);
    final document = pw.Document(
      title: project.name,
      subject: project.description,
      creator: 'Open ECAD',
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
    );
    final resources = _PrintResources(options, document.document);
    final context = pw.Context(document: document.document);
    final regularPdf = regular.getFont(context);
    final boldPdf = bold.getFont(context);
    _TextMeasure measure(String text, bool isBold, double size) {
      final font = isBold ? boldPdf : regularPdf;
      return _TextMeasure(
        (font.stringMetrics(text) * size).advanceWidth,
        size,
        font.ascent / font.emptyLineHeight * size,
      );
    }

    for (final page in pages) {
      if (slice.elapsedMilliseconds >= 12) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
      final format = PdfPageFormat(
        page.sizeMm.width * PdfPageFormat.mm,
        page.sizeMm.height * PdfPageFormat.mm,
      );
      final links = _PdfPageLinks(page.sheet, regularPdf, targetIds);
      if (page.report case final report?) {
        final reportLayout = layout.reports[page.sheet.id]!;
        for (final link in layoutReportNavigationLinks(
          resolver,
          reportLayout,
          report,
        )) {
          links.add(link.target.device.id, link.bounds, paperMm: true);
        }
      }
      await resources.prepare(page);
      final layers = _PdfLayers(resources, format, regular, bold);
      _PageRenderer(
        resources,
        page,
        layers: layers,
        measureText: measure,
        links: links,
      ).write(resolver, layers.vectors);
      // Document.save would render every deferred page in a single event.
      final output = pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (context) {
          context.document.outline.add(
            SheetBookmark(
              context.document,
              title: '${page.number} · ${page.sheet.name}',
              dest: context.page,
            ),
          );
          links.attach(context, destinations[page.sheet.id] ?? const {});
          return layers.build();
        },
      );
      output.generate(document);
      output.postProcess(document);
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
  }) async {
    final ids = options.resolve(project, sheetId);
    await ExportFonts.load();
    final slice = Stopwatch()..start();
    final layout = await _prepare(project, slice, ids, options);
    final output = StringBuffer();
    final pages = _pages(layout, ids);
    final resources = _PrintResources(options);
    for (final page in pages) {
      await resources.prepare(page);
    }
    for (final _ in _writeSvg(output, project, pages, resources)) {
      if (slice.elapsedMilliseconds >= 12) {
        await Future<void>.delayed(Duration.zero);
        slice.reset();
      }
    }
    return _persistence.saveBytes(
      utf8.encode(output.toString()),
      fileName: _fileName(project, sheetId, options, 'svg'),
      mimeType: 'image/svg+xml',
      extension: 'svg',
    );
  }

  Future<String?> savePdf(
    EcadProject project, {
    String? sheetId,
    ExportOptions options = const ExportOptions(),
  }) async => _persistence.saveBytes(
    await pdf(project, sheetId: sheetId, options: options),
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
    String cell(String value) {
      final text =
          RegExp(r'^[=+@\-\t\r\n]').hasMatch(value) ? "'$value" : value;
      return '"${text.replaceAll('"', '""')}"';
    }

    String row(List<String> cells) => cells.map(cell).join(',');
    return '${[row(data.columns), ...data.rows.map((r) => row(r.cells))].join('\r\n')}\r\n';
  }

  Future<String?> saveCsv(EcadProject project, {required String sheetId}) =>
      _persistence.saveBytes(
        Uint8List.fromList(
          utf8.encode('\ufeff${csv(project, sheetId: sheetId)}'),
        ),
        fileName: translations(
          project.documentLanguage,
        ).bomFile(ProjectPersistence.safeFileName(project.name)),
        mimeType: 'text/csv',
        extension: 'csv',
      );

  static String symbolSvg(DeviceKind kind) =>
      _PageRenderer._graphicsSvg(definitionFor(kind).graphics, '#26374d');
}

class _PageRenderer {
  _PageRenderer(
    this.resources,
    this.page, {
    this.layers,
    this.measureText,
    this.links,
  });

  final _PrintResources resources;
  final DocumentPage page;
  final _PdfLayers? layers;
  final _TextMeasure Function(String, bool, double)? measureText;
  final _PdfPageLinks? links;
  late final _transform = SheetTransform(page.sheet);
  late final _ink = resources.ink('#1e293b');
  late final _symbol = resources.ink('#26374d');
  late final _muted = resources.ink('#526276');
  late final _minimum = resources.options.minimumWidthMm / _transform.mmPerUnit;

  String _width(double value) => _n(math.max(value, _minimum));

  void write(ProjectResolver resolver, void Function(String) emit) {
    final minimum = resources.options.minimumWidthMm;
    final sheet = page.sheet;
    final logo = page.frame.source.geometry.logo;
    final separateLogo = layers != null && logo != null;
    var frame =
        '<rect width="${_n(page.sizeMm.width)}" height="${_n(page.sizeMm.height)}" fill="#ffffff"/>';
    if (separateLogo) {
      emit('$frame${frameStrokesSvg(page.frame, _ink, minimum)}');
      final r = logo.rectMm;
      layers!.image(logo.imageData, Vec2(r.x, r.y), r.width, r.height);
      frame = '';
    }
    frame += frameLayoutSvg(
      page.frame,
      newClipId: () => resources.svgId(page.index, _SvgId.frame),
      textOnly: separateLogo,
      ink: _ink,
      minimumWidthMm: minimum,
      encodeImage: resources.svgImage,
    );
    if (page.report case final report?) {
      emit(_reportSvg(report, frame));
      return;
    }

    final scale = _transform.mmPerUnit;
    final offset = _transform.offsetMm;
    final group =
        '<g transform="translate(${_n(offset.x)} ${_n(offset.y)}) scale(${_n(scale)})"><g font-family="Noto Sans" fill="$_ink">';
    final buffer = StringBuffer();
    void flush() {
      if (buffer.isNotEmpty) {
        emit('$frame$group$buffer</g></g>');
      } else if (frame.isNotEmpty) {
        emit(frame);
      }
      frame = '';
      buffer.clear();
    }

    for (final graphic in sheet.visibleGraphics(printing: true)) {
      if (layers != null && graphic.kind == DrawingKind.image) {
        // A shared PDF image must stay between the same two vector runs.
        flush();
        layers!.image(
          graphic.imageData,
          _transform.toPaperMm(graphic.position),
          graphic.width * scale,
          graphic.height * scale,
          rotation: graphic.rotation,
          opacity: graphic.opacity,
        );
      } else {
        buffer.write(_graphicSvg(graphic, resolver.project.documentLanguage));
      }
    }

    final layout = page.schematic;
    if (sheet.mountingView != null) {
      buffer.write(_mountingSvg(resolver, sheet));
    }
    for (final marker in sheet.continuations) {
      buffer.write(_continuationSvg(marker, layout.markerLabels[marker.id]!));
    }
    for (final device in sheet.devices) {
      buffer.write(_deviceSvg(resolver, device, layout));
    }
    for (final corner in sheet.corners) {
      for (final path in corner.paths) {
        buffer.writeln(
          '<polyline data-corner="${_xml(corner.id)}" points="${path.map((p) => '${_n(p.x)},${_n(p.y)}').join(' ')}" fill="none" stroke="$_symbol" stroke-width="${_width(1.8)}" stroke-linejoin="round"/>',
        );
      }
      final radius = corner.dotRadius(sheet.teeDot);
      if (radius > 0) {
        buffer.writeln(
          '<circle data-junction="${_xml(corner.id)}" cx="${_n(corner.position.x)}" cy="${_n(corner.position.y)}" r="${_n(radius)}" fill="$_symbol"/>',
        );
      }
    }
    final jumps = WireJumps.forSheet(sheet);
    for (final entry in layout.routes.entries) {
      final route = SheetRouting(sheet).route(entry.key);
      final conflict = route.conflict;
      final stroke = resources.ink(
        route.unverified
            ? '#bf6500'
            : conflict == null
            ? '#26374d'
            : '#c62828',
      );
      for (final points in jumps[entry.key.id] ?? [entry.value]) {
        if (points.length < 2) continue;
        buffer.writeln(
          '<polyline points="${points.map((point) => '${_n(point.x)},${_n(point.y)}').join(' ')}" '
          'fill="none" stroke="$stroke" stroke-width="${_width(1.8)}" stroke-linejoin="round" stroke-linecap="round"/>',
        );
      }
      if (conflict != null) {
        buffer.writeln(
          '<g data-${route.unverified ? 'route-unverified' : 'no-route'}="${_xml(entry.key.id)}" transform="translate(${_n(conflict.x)} ${_n(conflict.y)})">'
          '<circle cx="0" cy="0" r="7" stroke="$stroke" stroke-width="${_width(2)}" fill="#ffffff"/>'
          '<path d="M0 -4 L0 1 M0 3 L0 4" stroke="$stroke" stroke-width="${_width(2)}"/></g>',
        );
      }
    }
    flush();
  }

  String _labelSvg(LabelLine line, {String? ink}) => _rowSvg(
    line,
    ink: ink,
    measured: measureText?.call(line.text, line.bold, line.size).width,
  );

  static String _rowSvg(LabelLine line, {String? ink, double? measured}) {
    if (line.text.isEmpty || line.bounds.width == 0) return '';
    final width = line.bounds.width;
    // The PDF SVG reader ignores textLength.
    final scale = measured == null || measured == 0 ? 1.0 : width / measured;
    final element =
        '<text x="${_n(line.bounds.left)}" y="${_n(line.baseline)}" font-size="${_n(line.size)}"'
        '${line.bold ? ' font-weight="600"' : ''}${ink == null ? '' : ' fill="$ink"'}'
        ' textLength="${_n(width)}" lengthAdjust="spacingAndGlyphs" xml:space="preserve">${_xml(line.text)}</text>';
    if (scale == 1) return element;
    final left = line.bounds.left;
    return '<g transform="translate(${_n(left)} 0) scale(${_n(scale)} 1) translate(${_n(-left)} 0)">$element</g>';
  }

  String _deviceSvg(
    ProjectResolver resolver,
    Device device,
    SchematicLayout layout,
  ) {
    final buffer =
        StringBuffer()..writeln(
          '<g data-device="${_xml(device.id)}" transform="translate(${_n(device.position.x)} ${_n(device.position.y)})" stroke="$_symbol" stroke-width="${_width(SymbolDefinition.strokeWidth)}" stroke-linecap="round" stroke-linejoin="round" fill="none">',
        );
    switch (device.symbol) {
      case TerminalSymbolSpec(:final sides):
        final terminal = TerminalSymbolGeometry(
          sides: sides,
          center: device.position,
          quarterTurns: device.rotation ~/ 90,
          mirrored: device.mirrored,
        );
        final texts = layout.terminals[device.id]!.map(_labelSvg).join();
        return '<g data-device="${_xml(device.id)}" stroke="$_symbol" stroke-width="${_width(SymbolDefinition.strokeWidth)}" fill="none">'
            '${terminal.arms.map((a) => '<line x1="${_n(a.start.x)}" y1="${_n(a.start.y)}" x2="${_n(a.end.x)}" y2="${_n(a.end.y)}"/>').join()}'
            '<circle cx="${_n(terminal.center.x)}" cy="${_n(terminal.center.y)}" r="${_n(terminal.radius)}" fill="#ffffff"/>'
            '</g>$texts'
            '${_deviceReferencesSvg(layout, device)}';
      case BuiltinSymbolSpec():
        buffer.write(
          _graphicsSvg(
            layout.symbolGraphics[device.id] ??
                orientSymbol(
                  resolver.builtinGraphics(device),
                  device.transform,
                ),
            _symbol,
            renderRow: _labelSvg,
          ),
        );
      case PortBlockSpec(:final width, :final height):
        buffer.writeln(
          '<rect transform="rotate(${_n(device.rotation)})" x="${_n(-width / 2)}" y="${_n(-height / 2)}" width="${_n(width)}" height="${_n(height)}" fill="#ffffff"/>',
        );
    }
    buffer.writeln('</g>');
    final labels = layout.ports[device.id]!;
    for (final p
        in resolver.ports(device).map((port) => port.geometry.point).toSet()) {
      buffer.writeln(
        '<circle cx="${_n(p.x)}" cy="${_n(p.y)}" r="2.4" fill="#ffffff" stroke="$_symbol" stroke-width="${_width(1)}"/>',
      );
    }
    for (final label in labels) {
      final r = label.bounds;
      final lines = label.text.split('\n');
      for (var i = 0; i < lines.length; i++) {
        buffer.writeln(
          '<text x="${_n(r.left)}" y="${_n(label.baselines[i])}" font-size="9" fill="$_symbol">${_xml(lines[i])}</text>',
        );
      }
    }
    for (final line in layout.captionLines[device.id]!) {
      buffer.writeln(_labelSvg(line, ink: line.bold ? null : _muted));
    }
    buffer.write(_deviceReferencesSvg(layout, device));
    return buffer.toString();
  }

  String _deviceReferencesSvg(SchematicLayout layout, Device device) {
    final buffer = StringBuffer();
    if (layout.contactImages[device.id] case final image?) {
      buffer.writeln(
        '<g data-contact-image="${_xml(device.id)}" transform="translate(${_n(image.bounds.left)} ${_n(image.bounds.top)})" fill="none" stroke="$_symbol" stroke-linecap="round" stroke-linejoin="round" stroke-width="${_width(SymbolDefinition.strokeWidth)}">',
      );
      buffer.writeln(_graphicsSvg(image.graphics, _symbol));
      buffer.writeln('</g>');
      for (final label in image.labels) {
        buffer.writeln(
          '<text x="${_n(label.bounds.left)}" y="${_n(label.baseline)}" font-size="8.5" fill="$_symbol">${_xml(label.text)}</text>',
        );
      }
    }
    for (final reference
        in layout.references[device.id] ?? const <DeviceCrossReference>[]) {
      links?.addText(
        reference.target.device.id,
        reference.text,
        reference.bounds.left,
        reference.baseline,
        8.5,
      );
      buffer.writeln(
        '<text data-cross-reference="${_xml(reference.target.device.id)}" x="${_n(reference.bounds.left)}" y="${_n(reference.baseline)}" font-size="8.5">${_xml(reference.text)}</text>',
      );
    }
    return buffer.toString();
  }

  String _continuationSvg(
    ContinuationMarker marker,
    ContinuationCrossReference annotation,
  ) {
    final origin = marker.symbolOrigin;
    final buffer =
        StringBuffer()
          ..writeln(
            '<g transform="translate(${_n(origin.x)} ${_n(origin.y)}) rotate(${_n(marker.rotation)})" fill="none" stroke="$_symbol" stroke-linecap="round" stroke-linejoin="round" stroke-width="${_width(SymbolDefinition.strokeWidth)}">',
          )
          ..writeln(_graphicsSvg(marker.definition.graphics, _symbol))
          ..writeln('</g>');
    for (final run in annotation.names.followedBy(annotation.references)) {
      final id = run.target?.marker.id;
      if (id != null) links?.addReference(id, run);
      final attribute = id == null ? '' : ' data-continuation="${_xml(id)}"';
      buffer.writeln(
        '<g transform="translate(${_n(run.center.dx)} ${_n(run.center.dy)}) rotate(${-run.angle})">'
        '<text$attribute x="${_n(run.origin.dx)}" y="${_n(run.origin.dy + run.baseline)}" font-size="10">${_xml(run.text)}</text></g>',
      );
    }
    return buffer.toString();
  }

  String _mountingSvg(ProjectResolver resolver, Sheet sheet) {
    final view = sheet.mountingView!;
    final layout = resolver.layouts[view.layoutId]!;
    final transform = MountingTransform(sheet, view);
    final scale = transform.unitsPerMm;
    final origin = transform.surfaceOrigin(layout);
    final viewport = view.viewport;
    final guides = page.guides!;
    final window = guides.printWindow;
    final clipId = resources.svgId(page.index, _SvgId.viewport);
    final buffer =
        StringBuffer()
          ..writeln(
            '<defs><clipPath id="$clipId"><rect x="${_n(window.left)}" y="${_n(window.top)}" width="${_n(window.width)}" height="${_n(window.height)}"/></clipPath></defs>',
          )
          ..writeln('<g clip-path="url(#$clipId)">')
          ..writeln(
            '<rect data-surface="${_xml(layout.id)}" x="${_n(origin.x)}" y="${_n(origin.y)}" width="${_n(layout.widthMm * scale)}" height="${_n(layout.heightMm * scale)}" fill="none" stroke="${resources.ink('#6b7c91')}" stroke-width="${_width(1.2)}"/>',
          );
    buffer.writeln('</g>');
    final clips = <Rect, String>{};
    String markClip(String kind, String id) {
      final r = guides.markClip(kind, id);
      if (r == null) return '';
      final clipRef = clips.putIfAbsent(r, () {
        final key = resources.svgId(page.index, _SvgId.mark);
        buffer.writeln(
          '<defs><clipPath id="$key"><rect x="${_n(r.left)}" y="${_n(r.top)}" width="${_n(r.width)}" height="${_n(r.height)}"/></clipPath></defs>',
        );
        return key;
      });
      return ' clip-path="url(#$clipRef)"';
    }

    void drawGuides({required bool entries, bool outside = false}) {
      if (!outside) buffer.writeln('<g clip-path="url(#$clipId)">');
      if (entries && !outside) {
        for (final circle in guides.circles) {
          buffer.writeln(
            '<circle data-opening="${_xml(circle.id)}" cx="${_n(circle.center.dx)}" cy="${_n(circle.center.dy)}" r="${_n(circle.radius)}" fill="none" stroke="$_symbol" stroke-width="${_width(.9)}"/>',
          );
        }
      }
      for (final line in guides.lines) {
        if (outside || foregroundGuide(line.kind) != entries) continue;
        final dash = line.dashed ? ' stroke-dasharray="4 3"' : '';
        final ink = entries ? _symbol : _muted;
        buffer.writeln(
          '<path data-${line.kind}="${_xml(line.id)}"${markClip(line.kind, line.id)} d="M ${_n(line.a.dx)} ${_n(line.a.dy)} L ${_n(line.b.dx)} ${_n(line.b.dy)}" fill="none" stroke="$ink" stroke-width="${_width(.9)}"$dash/>',
        );
      }
      if (!outside) buffer.writeln('</g>');
      for (final label in guides.labels) {
        if (outside != label.outside ||
            foregroundGuide(label.kind) != entries) {
          continue;
        }
        final ink = entries ? _symbol : _muted;
        if (label.backed) {
          final r = label.bounds;
          buffer.writeln(
            '<rect x="${_n(r.left)}" y="${_n(r.top)}" width="${_n(r.width)}" height="${_n(r.height)}" fill="#ffffff"/>',
          );
        }
        if (label.ring case final radius?) {
          final center = label.bounds.center;
          buffer.writeln(
            '<circle data-${label.kind}-ring="${_xml(label.id)}"${markClip(label.kind, label.id)} cx="${_n(center.dx)}" cy="${_n(center.dy)}" r="${_n(radius)}" fill="none" stroke="$ink" stroke-width="${_width(.9)}"/>',
          );
        }
        buffer.writeln(
          '<g data-${label.kind}="${_xml(label.id)}" transform="translate(${_n(label.origin.dx)} ${_n(label.origin.dy)}) rotate(${label.vertical ? -90 : 0})">'
          '${label.layout.lines.map((l) => _labelSvg(l, ink: ink)).join()}</g>',
        );
      }
    }

    drawGuides(entries: false);
    buffer.writeln('<g clip-path="url(#$clipId)">');
    for (final placement in guides.visible) {
      final component = resolver.components[placement.componentId]!;
      final size = resolver.dimensionsFor(component);
      if (size.width == null || size.height == null) {
        throw LocalizedFormatException(
          () => l10n.missingDimensionsForAPlacedComponent,
        );
      }
      final center = transform.toSheet(placement.centerMm);
      final width = size.width! * scale, height = size.height! * scale;
      buffer.writeln(
        '<g data-placement="${_xml(placement.id)}" transform="translate(${_n(center.x)} ${_n(center.y)}) rotate(${_n(placement.rotation)})">'
        '<rect x="${_n(-width / 2)}" y="${_n(-height / 2)}" width="${_n(width)}" height="${_n(height)}" fill="${resources.fill('#edf1f5', background: true)}" stroke="$_symbol" stroke-width="${_width(1.2)}"/></g>',
      );
    }
    final annotations = guides.annotations;
    final placements = {for (final p in guides.visible) p.id: p};
    for (final a in annotations) {
      if (a.leaderStart case final start?) {
        buffer.writeln(
          '<path data-designation-leader="${_xml(a.placementId)}" d="M ${_n(start.dx)} ${_n(start.dy)} L ${_n(a.leaderEnd!.dx)} ${_n(a.leaderEnd!.dy)}" fill="none" stroke="$_muted" stroke-width="${_width(0.7)}"/>',
        );
      }
    }
    buffer.writeln('</g>');
    for (final a in annotations) {
      final placement = placements[a.placementId]!;
      final target = resolver.schematicOccurrence(placement.componentId);
      if (target != null) {
        links?.add(
          target.device.id,
          a.bounds.intersect(
            Rect.fromLTWH(
              viewport.x,
              viewport.y,
              viewport.width,
              viewport.height,
            ),
          ),
        );
      }
      if (a.leaderStart != null) {
        final b = a.bounds.inflate(1);
        buffer.writeln(
          '<rect x="${_n(b.left)}" y="${_n(b.top)}" width="${_n(b.width)}" height="${_n(b.height)}" fill="#ffffff"/>',
        );
      }
      final at = a.textOrigin;
      buffer.writeln(
        '<g data-mounting-label="${_xml(a.placementId)}" transform="translate(${_n(at.dx)} ${_n(at.dy)}) rotate(${a.rotated ? -90 : 0})">'
        '${a.layout.lines.map(_labelSvg).join()}</g>',
      );
    }
    drawGuides(entries: true);
    drawGuides(entries: true, outside: true);
    if (view.showSurfaceDimensions) {
      final caption = mountingSurfaceCaption(
        layout,
        resolver.project.documentLanguage,
        view.projection,
      );
      final painter = reportTextPainter(caption, mountingCaptionSize);
      final baseline =
          viewport.y +
          viewport.height +
          mountingCaptionGap +
          painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      painter.dispose();
      buffer.writeln(
        '<text x="${_n(viewport.x)}" y="${_n(baseline)}" font-size="11">${_xml(caption)}</text>',
      );
    }
    return buffer.toString();
  }

  String _reportSvg(ReportPage page, String frame) {
    final buffer = StringBuffer(frame);
    for (final box in page.boxes) {
      buffer.writeln(
        '<rect x="${_n(box.rect.left)}" y="${_n(box.rect.top)}" width="${_n(box.rect.width)}" height="${_n(box.rect.height)}" fill="${box.fill == null ? 'none' : resources.fill(_color(box.fill!), background: true)}" stroke="${resources.ink(_color(reportGrid))}" stroke-width="${_n(math.max(.18, resources.options.minimumWidthMm))}"/>',
      );
    }
    for (final text in page.texts) {
      buffer.writeln(
        '<text x="${_n(text.x)}" y="${_n(text.baseline)}" font-family="Noto Sans" font-size="${_n(text.fontSize)}" font-weight="${text.bold ? '600' : '400'}" fill="${resources.ink(_color(text.color))}">${_xml(text.text)}</text>',
      );
    }
    return buffer.toString();
  }

  static String _color(Color color) =>
      '#${color.toARGB32().toRadixString(16).substring(2)}';

  late final _hasLabels = page.sheet.graphics.any(
    (g) => g.kind == DrawingKind.text,
  );
  late final _panels =
      SpatialIndex<({int order, DrawingVisual visual, String fill})>();

  String _textInk(DrawingElement element) {
    if (!resources.monochrome) {
      return resources.ink(element.fill ?? element.stroke ?? '#000000');
    }
    final point =
        element.position +
        Vec2(element.width / 2, element.height / 2).rotated(element.rotation);
    final center = Offset(point.x, point.y);
    var order = -1;
    var ink = '#000000';
    for (final panel in _panels.query(
      Rect.fromPoints(center, center),
      inclusive: true,
    )) {
      if (panel.order > order && panel.visual.hitTest(center, 0)) {
        order = panel.order;
        ink = panel.fill == '#000000' ? '#ffffff' : '#000000';
      }
    }
    return ink;
  }

  String _graphicSvg(
    DrawingElement element,
    String language, {
    bool decoration = false,
  }) {
    final opacity =
        resources.monochrome &&
                element.opacity > 0 &&
                element.kind != DrawingKind.image
            ? 1.0
            : element.opacity;
    // The editor composites fill and stroke separately at their shared edge.
    final alpha =
        element.kind == DrawingKind.path
            ? 'fill-opacity="${_n(opacity)}" stroke-opacity="${_n(opacity)}"'
            : 'opacity="${_n(opacity)}"';
    final buffer =
        StringBuffer()..writeln(
          '<g transform="translate(${_n(element.position.x)} ${_n(element.position.y)}) rotate(${_n(element.rotation)})" $alpha>',
        );
    final appearance = element.presentation(language);
    switch (element.kind) {
      case DrawingKind.path:
        final path = appearance.body.path
            .map((segment) {
              final command = switch (segment.verb) {
                PathVerb.moveTo => 'M',
                PathVerb.lineTo => 'L',
                PathVerb.cubicTo => 'C',
                PathVerb.close => 'Z',
              };
              return '$command${segment.points.map((point) => '${_n(point.x)} ${_n(point.y)}').join(' ')}';
            })
            .join(' ');
        final fill = switch (element.fill) {
          null => 'none',
          final colour when decoration => resources.ink(colour),
          final colour => resources.fill(
            colour,
            outlined: element.stroke != null,
          ),
        };
        if (resources.monochrome &&
            !decoration &&
            fill != 'none' &&
            opacity > 0 &&
            _hasLabels) {
          final visual = DrawingVisual(element);
          _panels.insert((
            order: _panels.length,
            visual: visual,
            fill: fill,
          ), visual.searchBounds);
        }
        buffer.writeln(
          '<path d="$path" fill="$fill" '
          'stroke="${element.stroke == null ? 'none' : resources.ink(element.stroke!)}" ${_strokeWidth(math.max(element.strokeWidth, _minimum), pdf: layers != null)} '
          'stroke-linecap="${['butt', 'round', 'square'][element.lineCap]}" '
          'stroke-linejoin="${['miter', 'round', 'bevel'][element.lineJoin]}" '
          'fill-rule="${element.evenOdd ? 'evenodd' : 'nonzero'}"'
          '${element.dash.isEmpty ? '' : ' stroke-dasharray="${element.dash.map(_n).join(' ')}"'}/>',
        );
      case DrawingKind.text:
        final measure = measureText ?? _measureFlutterText;
        final lines = element.text.split('\n');
        final measurements = [
          for (final line in lines)
            measure(line, element.bold, element.fontSize),
        ];
        final naturalWidth = measurements.fold<double>(
          0,
          (value, item) => math.max(value, item.width),
        );
        final lineHeight = measurements.first.lineHeight;
        if (naturalWidth > 0 && lineHeight > 0) {
          buffer.writeln(
            '<g transform="scale(${_n(element.width / naturalWidth)} ${_n(element.height / (lineHeight * lines.length))})">',
          );
          final textInk = _textInk(element);
          for (var i = 0; i < lines.length; i++) {
            // Explicit indentation survives whitespace trimming by the PDF parser.
            final leading = RegExp(r'^\s*').stringMatch(lines[i]) ?? '';
            final content = lines[i].trim();
            if (content.isEmpty) continue;
            final advance =
                measure(leading, element.bold, element.fontSize).width;
            final contentWidth =
                measure(content, element.bold, element.fontSize).width;
            buffer.writeln(
              '<text x="${_n(advance)}" y="${_n(measurements[i].ascent + i * lineHeight)}" '
              'font-family="Noto Sans" font-size="${_n(element.fontSize)}" '
              'font-weight="${element.bold ? '600' : '400'}" fill="$textInk" '
              'textLength="${_n(contentWidth)}" lengthAdjust="spacingAndGlyphs" xml:space="preserve">${_xml(content)}</text>',
            );
          }
          buffer.writeln('</g>');
        }
      case DrawingKind.image:
        buffer.writeln(
          '<image x="0" y="0" width="${_n(element.width)}" height="${_n(element.height)}" '
          'preserveAspectRatio="none" href="data:image/png;base64,${resources.svgImage(element.imageData)}"/>',
        );
    }
    buffer.writeln('</g>');
    for (final part in appearance.decorations) {
      buffer.write(_graphicSvg(part, language, decoration: true));
    }
    return buffer.toString();
  }

  static _TextMeasure _measureFlutterText(String text, bool bold, double size) {
    final painter = TextPainter(
      text: TextSpan(
        text: text.isEmpty ? ' ' : text,
        style: TextStyle(
          fontFamily: 'NotoSans',
          fontSize: size,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          height: 1,
          leadingDistribution: TextLeadingDistribution.proportional,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final result = _TextMeasure(
      text.isEmpty ? 0 : painter.width,
      painter.height,
      painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    );
    painter.dispose();
    return result;
  }

  static String _graphicsSvg(
    List<SymbolPrimitive> graphics,
    String ink, {
    String Function(LabelLine) renderRow = _rowSvg,
  }) {
    final buffer = StringBuffer();
    for (final shape in graphics) {
      switch (shape) {
        case SymbolPath(:final points, :final closed, :final filled):
          buffer.write('<path d="M${_n(points.first.x)} ${_n(points.first.y)}');
          for (final p in points.skip(1)) {
            buffer.write(' L${_n(p.x)} ${_n(p.y)}');
          }
          if (closed) buffer.write(' Z');
          buffer.write('"${filled ? ' fill="$ink"' : ''}/>');
        case SymbolCircle(:final center, :final radius, :final filled):
          buffer.write(
            '<circle cx="${_n(center.x)}" cy="${_n(center.y)}" r="${_n(radius)}"${filled ? ' fill="$ink"' : ''}/>',
          );
        case SymbolText(
          :final position,
          :final text,
          :final size,
          :final centered,
        ):
          if (multilineSymbolRows(shape) case final rows?) {
            buffer.write(
              '<g fill="$ink" stroke="none">${rows.map(renderRow).join()}</g>',
            );
            continue;
          }
          buffer.write(
            '<text x="${_n(position.x)}" y="${_n(shape.baseline)}" text-anchor="${centered ? 'middle' : 'start'}" fill="$ink" stroke="none" font-size="${_n(size)}">${_xml(text)}</text>',
          );
      }
    }
    return buffer.toString();
  }

  // SVG drops zero-width paths while PDF draws them as hairlines.
  static String _strokeWidth(double width, {required bool pdf}) =>
      width == 0 && !pdf
          ? 'stroke-width="1" vector-effect="non-scaling-stroke"'
          : 'stroke-width="${_n(width)}"';
}

String _svgStart(double width, double height, {String unit = ''}) {
  final w = _n(width), h = _n(height);
  return '<svg xmlns="http://www.w3.org/2000/svg" width="$w$unit" height="$h$unit" viewBox="0 0 $w $h">';
}

String _n(num value) =>
    value.toStringAsFixed(6).replaceFirst(RegExp(r'\.?0+$'), '');
String _xml(String value) => value
    .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

class _TextMeasure {
  const _TextMeasure(this.width, this.lineHeight, this.ascent);
  final double width;
  final double lineHeight;
  final double ascent;
}

class _PdfPageLinks {
  _PdfPageLinks(this.sheet, this.font, this.targetIds);

  final Sheet sheet;
  final PdfFont font;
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

  void addText(
    String destination,
    String text,
    double x,
    double baseline,
    double size,
  ) {
    final metrics = font.stringMetrics(text) * size;
    add(
      destination,
      Rect.fromLTRB(
        x + math.min(0, metrics.left),
        baseline - metrics.bottom,
        x + math.max(metrics.advanceWidth, metrics.right),
        baseline - metrics.top,
      ).inflate(0.5),
    );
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
