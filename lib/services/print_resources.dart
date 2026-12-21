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

    for (final cluster in line.clusters) {
      final origin = Offset(cluster.x, line.y);
      int? base, previous;
      var last = origin;
      final baseFamily = assets.symbolFamily[cluster.text.runes.first];
      String? actualText = cluster.text.runes.length > 1 ? cluster.text : null;
      for (final code in cluster.text.runes) {
        final next = assets.symbolFamily[code];
        final face =
            assets.symbolGlyphs[next] ??
            (line.bold ? assets.boldGlyphs : assets.normalGlyphs);
        final font = face.font;
        final glyph = font.charToGlyphIndexMap[code]!;
        var at = origin;
        if (base == null) {
          base = glyph;
        } else if (baseFamily == next) {
          final stacked =
              previous == null
                  ? null
                  : face.attachment(previous, glyph, stacking: true);
          if (stacked != null) {
            at = last + stacked * line.size;
          } else if (face.attachment(base, glyph, stacking: false)
              case final delta?) {
            at = origin + delta * line.size;
          }
          previous = glyph;
          last = at;
        }
        if (font.glyphSizes[glyph] == 0 && code != 32) continue;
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
        if (actualText != null) actualText = '';
      }
    }
    flush();
    return out.toString();
  }
}

typedef _Cluster = ({String text, double x});

class _PrintLine {
  _PrintLine(
    String text,
    double x,
    this.y,
    this.size,
    this.bold,
    bool centered,
  ) {
    final builder =
        ui.ParagraphBuilder(
            ui.ParagraphStyle(textDirection: ui.TextDirection.ltr),
          )
          ..pushStyle(
            ui.TextStyle(
              fontFamily: 'NotoSans',
              fontFamilyFallback: ExportFonts.fallback,
              fontFeatures: ExportFonts.features,
              fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
              fontSize: size,
            ),
          )
          ..addText(text);
    final paragraph = builder.build();
    try {
      paragraph.layout(const ui.ParagraphConstraints(width: double.infinity));
      final left = centered ? x - paragraph.longestLine / 2 : x;
      for (var i = 0; i < text.length;) {
        final info = paragraph.getGlyphInfoAt(i);
        if (info == null) break;
        final end = info.graphemeClusterCodeUnitRange.end;
        clusters.add((
          text: text.substring(i, end),
          x: left + info.graphemeClusterLayoutBounds.left,
        ));
        i = end;
      }
    } finally {
      paragraph.dispose();
    }
  }

  final double y, size;
  final bool bold;
  final clusters = <_Cluster>[];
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
    final value = printedText(text).replaceAll(RegExp(r'[\t\n\r]'), ' ');
    if (value.isEmpty) return '';
    final fonts = pdf?.assets ?? ExportFonts.loaded;
    late final line = _PrintLine(value, x, y, size, bold, centered);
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
    String svgText(String content, String positions, {bool whole = false}) =>
        '<text$data x="$positions" y="${_n(y)}"$family font-size="${_n(size)}"$style${whole ? '$anchor$length' : ' xml:space="preserve"'}>${_xml(content)}</text>';
    if (fonts == null) return svgText(value, _n(x), whole: true);
    final out = StringBuffer(), run = StringBuffer();
    final positions = <String>[];
    void flush() {
      if (run.isEmpty) return;
      out.write(svgText(run.toString(), positions.join(' ')));
      run.clear();
      positions.clear();
    }

    for (final cluster in line.clusters) {
      final code = cluster.text.runes.first;
      final face = fonts.symbolGlyphs[fonts.symbolFamily[code]];
      if (face != null) {
        flush();
        final glyph = face.font.charToGlyphIndexMap[code]!;
        final scale = size / face.font.unitsPerEm;
        out.write(
          '<path d="${face.path(glyph)}" stroke="none"${fill == null ? '' : ' fill="$fill"'} transform="translate(${_n(cluster.x)} ${_n(y)}) scale(${_n(scale)} ${_n(-scale)})"/>',
        );
      } else if (cluster.text.runes.length > 1) {
        // An x per scalar would break a base and its combining marks apart.
        flush();
        out.write(svgText(cluster.text, _n(cluster.x)));
      } else {
        run.write(cluster.text);
        positions.add(_n(cluster.x));
      }
    }
    if (out.isEmpty && value == text) {
      return svgText(
        value,
        centered ? _n(x) : positions.join(' '),
        whole: true,
      );
    }
    flush();
    // Text inside a hidden group remains searchable even without the symbol fonts.
    return '<g><g visibility="hidden">${svgText(text, _n(x), whole: true)}</g>$out</g>';
  }
}
