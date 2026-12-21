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
  _PdfFonts(PdfDocument document, this.assets, this.regular, this.bold)
    : context = pw.Context(document: document),
      symbols = assets.symbols.map(
        (key, value) => MapEntry(key, pw.Font.ttf(value)),
      );

  final pw.Context context;
  final ExportFonts assets;
  final pw.Font regular, bold;
  final Map<String, pw.Font> symbols;

  pw.Font lookup(String family, String style, String weight) =>
      symbols[family] ?? (weight == '600' ? bold : regular);

  String line(
    String value,
    double x,
    double y,
    double size, {
    required bool heavy,
    required bool centered,
    required String style,
    double? width,
  }) {
    if (width == null) {
      final painter = reportTextPainter(value, size, bold: heavy);
      width = painter.width;
      painter.dispose();
    }
    final left = centered ? x - width / 2 : x;
    final primary = heavy ? bold : regular;
    final runs = StringBuffer();
    final run = StringBuffer();
    var start = 0.0, advance = 0.0;
    String? family;
    void flush() {
      if (run.isEmpty) return;
      final face = family == null ? '' : ' font-family="$family"';
      runs.write(
        '<text x="${_n(left + start)}" y="${_n(y)}" font-size="${_n(size)}"$face$style>${_xml(run.toString().trimRight())}</text>',
      );
      run.clear();
    }

    for (final rune in value.runes) {
      final code = switch (rune) {
        9 || 10 || 13 => 32,
        _ => rune,
      };
      final next = code < 128 ? null : assets.symbolFamily[code];
      if (family != next) {
        flush();
        family = next;
      }
      final font = (symbols[next] ?? primary).getFont(context) as PdfTtfFont;
      final glyph = font.font.charToGlyphIndexMap[code] ?? 0;
      // Glyph zero is already reserved by the PDF subset writer.
      final missing = glyph == 0 || code == 0;
      final printable = missing ? 0xfffd : code;
      // The SVG reader trims each run. Keep white space in the pen position.
      if (missing ||
          font.font.glyphSizes[glyph] > 0 ||
          code == 32 && run.isNotEmpty) {
        if (run.isEmpty) start = advance;
        run.writeCharCode(printable);
      } else {
        flush();
      }
      advance += font.glyphMetrics(printable).advanceWidth * size;
    }
    flush();
    if (runs.isEmpty) return '';
    final scale = width > 0 && advance > 0 ? _n(width / advance) : '1';
    if (scale == '1') return runs.toString();
    return '<g transform="translate(${_n(left)} 0) scale($scale 1) translate(${_n(-left)} 0)">$runs</g>';
  }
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
    if (pdf case final fonts?) {
      return fonts.line(
        text,
        x,
        y,
        size,
        heavy: bold,
        centered: centered,
        style: style,
        width: width,
      );
    }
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
    return '<text$data x="${_n(x)}" y="${_n(y)}"$family font-size="${_n(size)}"$style$anchor$length>${_xml(text)}</text>';
  }
}
