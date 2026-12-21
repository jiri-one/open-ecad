// SPDX-License-Identifier: GPL-3.0-or-later
part of 'project_export.dart';

class _PrintResources {
  _PrintResources(this.options, [this.document]);

  final ExportOptions options;
  final PdfDocument? document;
  final _svgImages = <String, String>{};
  final _pdfImages = <String, PdfImage>{};
  final _greys = <String, String>{};

  bool get monochrome => options.mode == PrintMode.monochrome;

  static int _tone(String colour) {
    final rgb = int.parse(colour.substring(1), radix: 16);
    return printLuma(rgb >> 16, (rgb >> 8) & 255, rgb & 255);
  }

  String ink(String colour) => switch (options.mode) {
    PrintMode.colour => colour,
    PrintMode.monochrome => '#000000',
    PrintMode.grayscale => _greys.putIfAbsent(colour, () {
      final grey = _tone(colour);
      return '#${grey.toRadixString(16).padLeft(2, '0') * 3}';
    }),
  };

  String fill(String colour, {bool background = false, bool outlined = false}) {
    if (!monochrome) return ink(colour);
    // Keep dark labels legible against pale panels without losing solid marks.
    if (background ||
        colour.toLowerCase() == '#ffffff' ||
        outlined && _tone(colour) >= 224) {
      return '#ffffff';
    }
    return '#000000';
  }

  String svgImage(String data) =>
      _svgImages.putIfAbsent(data, () => svgPrintImage((data, options.mode)));

  Iterable<String> _images(DocumentPage page) sync* {
    if (page.frame.source.geometry.logo case final logo?) yield logo.imageData;
    if (page.report != null) return;
    final sheet = page.sheet;
    for (final graphic in sheet.graphics) {
      if (graphic.kind != DrawingKind.image) continue;
      final layer = sheet.drawingLayer(graphic.layerId);
      if (layer != null && (!layer.visible || !layer.printable)) continue;
      yield graphic.imageData;
    }
  }

  Future<void> prepare(DocumentPage page) async {
    for (final data in _images(page)) {
      if (document case final pdf?) {
        _pdfImages[data] ??= await pdfPrintImage(pdf, data, options.mode);
      } else {
        _svgImages[data] ??= await computeLocalized(svgPrintImage, (
          data,
          options.mode,
        ));
      }
    }
  }

  PdfImage pdfImage(String data) => _pdfImages[data]!;
}

class _PdfLayers {
  _PdfLayers(this.resources, this.format, this.fonts);
  final _PrintResources resources;
  final PdfPageFormat format;
  final _PdfFonts fonts;
  final _layers = <pw.Widget>[];

  void vectors(String source) {
    final root = _svgStart(
      format.width / PdfPageFormat.mm,
      format.height / PdfPageFormat.mm,
    );
    _layers.add(
      pw.SvgImage(
        svg: '$root$source</svg>',
        width: format.width,
        height: format.height,
        fit: pw.BoxFit.fill,
        customFontLookup: fonts.lookup,
      ),
    );
  }

  void image(
    String data,
    Vec2 originMm,
    double widthMm,
    double heightMm, {
    double rotation = 0,
    double opacity = 1,
  }) {
    final image = resources.pdfImage(data);
    _layers.add(
      pw.CustomPaint(
        size: PdfPoint(format.width, format.height),
        painter: (canvas, size) {
          const mm = PdfPageFormat.mm;
          final matrix = Matrix4.translationValues(
            originMm.x * mm,
            size.y - originMm.y * mm,
            0,
          )..rotateZ(-rotation * math.pi / 180);
          canvas.setTransform(matrix);
          if (opacity < 1) {
            canvas.setGraphicState(PdfGraphicState(opacity: opacity));
          }
          canvas.drawImage(
            image,
            0,
            -heightMm * mm,
            widthMm * mm,
            heightMm * mm,
          );
        },
      ),
    );
  }

  pw.Widget build() =>
      _layers.length == 1 ? _layers.single : pw.Stack(children: _layers);
}

class _PdfFonts {
  _PdfFonts(this.document, this.assets, this.regular, this.bold);

  final PdfDocument document;
  final ExportFonts assets;
  final PositionedPdfFont regular, bold;
  final _symbols = <String, PdfTtfFont>{};
  final _pageFonts = <PdfTtfFont>{};

  void attach(PdfPage page) => _pageFonts.forEach(page.addFont);

  void endPage() {
    regular.endPage();
    bold.endPage();
    _pageFonts.clear();
  }

  pw.Font lookup(String family, String style, String weight) =>
      weight == '600' ? bold : regular;

  String render(
    String source,
    List<PositionedCluster> clusters,
    Offset start,
    double size,
    bool isBold,
    String style, {
    double? outlineWidth,
  }) {
    final glyphs = <PrintedGlyph>[];
    void add(int code, Offset at) {
      final family = assets.symbolFamily[code];
      PdfTtfFont? fallback;
      if (family != null) {
        fallback = _symbols.putIfAbsent(
          family,
          () => PdfTtfFont(document, assets.symbols[family]!),
        );
        _pageFonts.add(fallback);
      }
      glyphs.add((
        code: code,
        xEm: (at.dx - start.dx) / size,
        fallback: fallback,
      ));
    }

    if (outlineWidth == null) {
      for (final (:cluster, :origin) in clusters) {
        add(cluster.base.runes.first, origin);
      }
    }
    final font = isBold ? bold : regular;
    return '<text x="${_n(start.dx)}" y="${_n(start.dy)}" font-size="${_n(size)}"$style>${font.register(source, size, glyphs, outlineWidth)}</text>';
  }
}

class _VectorText {
  _VectorText(this.pdf, [String page = ''])
    : _page = base64Url.encode(utf8.encode(page)).replaceAll('=', '');
  final _PdfFonts? pdf;
  final String _page;
  final _paths = <String>{};
  static final _pdfOutline = RegExp(
    r'(?! )\p{Zs}|[\u{10000}-\u{10ffff}]',
    unicode: true,
  );

  String call(
    String text,
    double x,
    double y,
    double size, {
    bool bold = false,
    bool centered = false,
    bool symbol = false,
    String? fill,
    String data = '',
    double? width,
    bool fit = false,
    PrintedRun? run,
    GraphicTextLayout? graphic,
  }) {
    if (text.isEmpty) return '';
    final style =
        '${bold ? ' font-weight="600"' : ''}'
        '${fill != null ? ' fill="$fill"' : ''}'
        '${symbol ? ' stroke="none"' : ''}';
    final source = graphic?.source ?? run?.source ?? printSource(text);
    late final line = run ?? PrintedRun(source, size, bold);
    final glyphSize = run?.glyphSize ?? size;
    final left = centered ? x - (width ?? line.width) / 2 : x;
    late final clusters =
        graphic?.clusters ??
        [
          for (final (:cluster, :x) in line.clusters)
            (cluster: cluster, origin: Offset(left + x, y)),
        ];
    final fonts = pdf?.assets ?? ExportFonts.loaded;
    late final direct = clusters.map((c) => c.cluster.base).join() == source;
    final out = StringBuffer();
    if (pdf case final renderer?) {
      final needsOutline = !direct || _pdfOutline.hasMatch(source);
      out.write(
        renderer.render(
          source,
          clusters,
          Offset(left, y),
          glyphSize,
          bold,
          style,
          outlineWidth: needsOutline ? width ?? line.width : null,
        ),
      );
      if (!needsOutline) return out.toString();
    } else {
      final family =
          run != null || fit ? ' font-family="${ExportFonts.svgFamily}"' : '';
      final length =
          fit
              ? ' textLength="${_n(width!)}" lengthAdjust="spacingAndGlyphs" xml:space="preserve"'
              : source.startsWith(' ') ||
                  source.endsWith(' ') ||
                  source.contains('  ')
              ? ' xml:space="preserve"'
              : '';
      final anchor =
          centered || symbol
              ? ' text-anchor="${centered ? 'middle' : 'start'}"'
              : '';
      String svgText(String content, String positions) =>
          '<text$data x="$positions" y="${_n(y)}"$family font-size="${_n(size)}"$style$anchor$length>$content</text>';
      final escaped = _escapeXml(source);
      if (fonts == null) return svgText(escaped, _n(x));

      final plain =
          run == null &&
          direct &&
          clusters.every(
            (c) => !fonts.symbolFamily.containsKey(c.cluster.base.runes.first),
          );
      if (plain) {
        final positions =
            centered ? _n(x) : clusters.map((c) => _n(c.origin.dx)).join(' ');
        if (graphic != null && clusters.length > 1) {
          final spans =
              clusters
                  .map(
                    (c) =>
                        '<tspan x="${_n(c.origin.dx)}">${_escapeXml(c.cluster.base)}</tspan>',
                  )
                  .join();
          return svgText(spans, positions);
        }
        return svgText(escaped, positions);
      }
      out.write('<g role="img" aria-label="$escaped"><g opacity="0">');
      if (source.contains(RegExp(r'[\t\n\r]'))) {
        // SVG text normalizes these to spaces even with white-space: pre.
        out.write(
          '<foreignObject$data$family$style x="${_n(left)}" y="${_n(y - size)}" '
          'width="${_n(math.max(width ?? size, size))}" height="${_n(graphic?.height ?? size)}" overflow="visible">'
          '<div xmlns="http://www.w3.org/1999/xhtml" style="white-space:pre;font-size:${_n(size)}px;line-height:1">'
          '$escaped</div></foreignObject>',
        );
      } else {
        out.write(svgText(escaped, _n(x)));
      }
      out.write('</g><g aria-hidden="true">');
    }
    if (fonts == null) return '';

    void outline(int code, PrintGlyphs face, int glyph, Offset at) {
      final path = face.path(glyph);
      if (path.isEmpty) return;
      final scale = glyphSize / face.font.unitsPerEm;
      final String shape;
      if (run != null && pdf == null) {
        final id = 'g${_page}_${bold ? 'b' : 'r'}$code';
        if (_paths.add(id)) {
          out.write('<defs><path id="$id" d="$path"/></defs>');
        }
        shape = '<use href="#$id"';
      } else {
        shape = '<path d="$path"';
      }
      out.write(
        '$shape stroke="none"${fill == null ? '' : ' fill="$fill"'} transform="translate(${_n(at.dx)} ${_n(at.dy)}) scale(${_n(scale)} ${_n(-scale)})"/>',
      );
    }

    for (final (:cluster, :origin) in clusters) {
      final code = cluster.base.runes.first;
      final face = fonts.face(code, bold);
      outline(code, face, face.font.charToGlyphIndexMap[code]!, origin);
      if (!cluster.composite) continue;
      for (final mark in fonts.marks(cluster, bold)) {
        outline(
          mark.code,
          mark.face,
          mark.glyph,
          origin + mark.offset * glyphSize,
        );
      }
    }
    if (pdf == null) out.write('</g></g>');
    return out.toString();
  }
}
