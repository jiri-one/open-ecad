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

  static int _luma(int red, int green, int blue) =>
      (299 * red + 587 * green + 114 * blue + 500) ~/ 1000;

  static int _tone(String colour) {
    final rgb = int.parse(colour.substring(1), radix: 16);
    return _luma(rgb >> 16, (rgb >> 8) & 255, rgb & 255);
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

  raster.Image _decode(String data) {
    final decoded = raster.decodePng(base64Decode(data), frame: 0);
    if (decoded == null) {
      throw LocalizedFormatException(
        () => l10n.couldNotLoadEmbeddedPngForExport,
      );
    }
    final rgba = decoded.convert(
      format: raster.Format.uint8,
      numChannels: 4,
      noAnimation: true,
    );
    if (options.mode != PrintMode.colour) {
      final bytes = rgba.toUint8List();
      for (var i = 0; i < bytes.length; i += 4) {
        final grey = _luma(bytes[i], bytes[i + 1], bytes[i + 2]);
        final value = monochrome ? (grey < 128 ? 0 : 255) : grey;
        bytes[i] = bytes[i + 1] = bytes[i + 2] = value;
      }
    }
    return rgba;
  }

  String svgImage(String data) =>
      options.mode == PrintMode.colour
          ? data
          : _svgImages.putIfAbsent(
            data,
            () => base64Encode(raster.encodePng(_decode(data))),
          );

  PdfImage pdfImage(String data) => _pdfImages.putIfAbsent(data, () {
    final rgba = _decode(data);
    final alpha = rgba.any((pixel) => pixel.a != 255);
    return PdfImage(
      document!,
      image:
          alpha
              ? rgba.toUint8List()
              : rgba.getBytes(order: raster.ChannelOrder.rgb),
      width: rgba.width,
      height: rgba.height,
      alpha: alpha,
    );
  });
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
