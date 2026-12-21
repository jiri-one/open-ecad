// SPDX-License-Identifier: GPL-3.0-or-later
part of 'project_export.dart';

enum _SvgId { frame, viewport, mark }

class _PrintResources {
  _PrintResources(this.options, [this.document]);

  final ExportOptions options;
  int _nextId = 0;
  String svgId(int page, _SvgId kind) => 'p${page}_${kind.name}_${_nextId++}';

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
  _PdfLayers(this.resources, this.format, this.regular, this.bold);
  final _PrintResources resources;
  final PdfPageFormat format;
  final pw.Font regular, bold;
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
        customFontLookup:
            (family, style, weight) =>
                weight == '600' || weight == '700' || weight == 'bold'
                    ? bold
                    : regular,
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
