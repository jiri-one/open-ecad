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
  _PdfFonts(this.assets, this.regular, this.bold)
    : symbols = assets.symbols.map(
        (key, value) => MapEntry(key, PositionedPdfFont(value)),
      );

  final ExportFonts assets;
  final PositionedPdfFont regular, bold;
  final Map<String, PositionedPdfFont> symbols;

  void endPage() {
    regular.endPage();
    bold.endPage();
    for (final font in symbols.values) {
      font.endPage();
    }
  }

  pw.Font lookup(String family, String style, String weight) =>
      symbols[family] ?? (weight == '600' ? bold : regular);

  String line(_PrintLine line, String style) {
    final out = StringBuffer();
    var run = <PrintedGlyph>[];
    String? family;
    var start = 0.0;
    void flush() {
      if (run.isEmpty) return;
      final face = family == null ? '' : ' font-family="$family"';
      final font = symbols[family] ?? (line.bold ? bold : regular);
      out.write(
        '<text x="${_n(start)}" y="${_n(line.y)}" font-size="${_n(line.size)}"$face$style>${font.register(run)}</text>',
      );
      run = [];
    }

    void add(int code, Offset at, String? actualText) {
      final next = assets.symbolFamily[code];
      if (next != family) flush();
      if (run.isEmpty) {
        start = at.dx;
        family = next;
      }
      run.add((
        code: code,
        xEm: (at.dx - start) / line.size,
        rise: line.y - at.dy,
        actualText: actualText,
      ));
    }

    for (final (:cluster, :x) in line.clusters) {
      final origin = Offset(x, line.y);
      final base = cluster.base;
      // The PDF subsetter only synthesizes an empty outline for ASCII space.
      final blank = base != ' ' && _space.hasMatch(base);
      add(
        blank ? 32 : base.runes.first,
        origin,
        blank || cluster.source != base ? cluster.source : null,
      );
      if (!cluster.composite) continue;
      for (final mark in assets.marks(cluster, line.bold)) {
        add(mark.code, origin + mark.offset * line.size, '');
      }
    }
    flush();
    return out.toString();
  }
}

final _space = RegExp(r'\p{Zs}', unicode: true);

class _PrintLine {
  _PrintLine(
    List<PrintCluster> input,
    double x,
    this.y,
    this.size,
    this.bold,
    bool centered,
  ) {
    final bases = input.map((c) => c.base).join();
    final paragraph = _layout(bases, ExportFonts.features);
    try {
      final left = centered ? x - paragraph.longestLine / 2 : x;
      var i = 0;
      for (final cluster in input) {
        final info = paragraph.getGlyphInfoAt(i);
        if (info == null) break;
        clusters.add((
          cluster: cluster,
          x: left + info.graphemeClusterLayoutBounds.left,
        ));
        i += cluster.base.length;
      }
    } finally {
      paragraph.dispose();
    }
  }

  ui.Paragraph _layout(String text, List<ui.FontFeature>? features) {
    final builder =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(textDirection: ui.TextDirection.ltr),
          )
          ..pushStyle(
            ui.TextStyle(
              fontFamily: 'NotoSans',
              fontFamilyFallback: ExportFonts.fallback,
              fontFeatures: features,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
              fontSize: size,
            ),
          )
          ..addText(text);
    return builder.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
  }

  // Some SVG readers ignore both font-kerning and lists of x coordinates.
  bool needsSpans(String source) {
    if (clusters.length < 2) return false;
    final native = _layout(source, null);
    try {
      var index = 0;
      for (final (:cluster, :x) in clusters) {
        final info = native.getGlyphInfoAt(index);
        if (info == null ||
            (info.graphemeClusterLayoutBounds.left - (x - clusters.first.x))
                    .abs() >
                0.0001) {
          return true;
        }
        index += cluster.base.length;
      }
      return false;
    } finally {
      native.dispose();
    }
  }

  final double y, size;
  final bool bold;
  final clusters = <({PrintCluster cluster, double x})>[];
}

class _VectorText {
  const _VectorText(this.pdf);
  final _PdfFonts? pdf;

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
    bool standalone = false,
  }) {
    final style =
        '${bold ? ' font-weight="600"' : ''}'
        '${fill != null ? ' fill="$fill"' : ''}'
        '${symbol ? ' stroke="none"' : ''}';
    final source = visibleDrawingText(
      text,
    ).replaceAll(RegExp(r'[\t\n\r]'), ' ');
    if (source.isEmpty) return '';
    final input = printClusters(source).toList();
    final fonts = pdf?.assets ?? ExportFonts.loaded;
    late final line = _PrintLine(input, x, y, size, bold, centered);
    if (pdf case final renderer?) return renderer.line(line, style);
    final family =
        standalone || fit ? ' font-family="${ExportFonts.svgFamily}"' : '';
    final length =
        fit
            ? ' textLength="${_n(width!)}" lengthAdjust="spacingAndGlyphs" xml:space="preserve"'
            : '';
    final anchor =
        centered || symbol
            ? ' text-anchor="${centered ? 'middle' : 'start'}"'
            : '';
    String svgText(String content, String positions) =>
        '<text$data x="$positions" y="${_n(y)}"$family font-size="${_n(size)}"$style$anchor$length>${_xml(content)}</text>';
    String withAlternative(String alternative, String drawing) =>
        '<g role="img" aria-label="${_xml(source)}">'
        '<g opacity="0">$alternative</g>'
        '<g aria-hidden="true">$drawing</g></g>';
    if (fonts == null) {
      final displayed = input.map((c) => c.text).join();
      final drawing = svgText(displayed, _n(x));
      return source == displayed
          ? drawing
          : withAlternative(svgText(source, _n(x)), drawing);
    }
    final plain = input.every(
      (c) =>
          c.source == c.base &&
          !fonts.symbolFamily.containsKey(c.text.runes.first),
    );
    final positions =
        plain && !centered
            ? line.clusters.map((c) => _n(c.x)).join(' ')
            : _n(x);
    final alternative = svgText(source, positions);
    if (plain && !line.needsSpans(source)) return alternative;

    final out = StringBuffer(), run = StringBuffer();
    void flush() {
      if (run.isEmpty) return;
      out.write(
        '<text y="${_n(y)}"$family font-size="${_n(size)}"$style xml:space="preserve">$run</text>',
      );
      run.clear();
    }

    void outline(PrintGlyphs face, int glyph, Offset at) {
      final scale = size / face.font.unitsPerEm;
      out.write(
        '<path d="${face.path(glyph)}" stroke="none"${fill == null ? '' : ' fill="$fill"'} transform="translate(${_n(at.dx)} ${_n(at.dy)}) scale(${_n(scale)} ${_n(-scale)})"/>',
      );
    }

    for (final (:cluster, :x) in line.clusters) {
      final code = cluster.text.runes.first;
      final face = fonts.symbolGlyphs[fonts.symbolFamily[code]];
      if (face != null) {
        flush();
        outline(face, face.font.charToGlyphIndexMap[code]!, Offset(x, y));
      } else {
        run.write('<tspan x="${_n(x)}">${_xml(cluster.base)}</tspan>');
      }
      if (!cluster.composite) continue;
      flush();
      for (final mark in fonts.marks(cluster, bold)) {
        outline(mark.face, mark.glyph, Offset(x, y) + mark.offset * size);
      }
    }
    flush();
    return withAlternative(alternative, out.toString());
  }
}
