// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:image/image.dart' as raster;
import 'package:pdf/pdf.dart';

import '../l10n/language.dart';
import 'export_options.dart';
import 'export_pdf_objects.dart';

int printLuma(int red, int green, int blue) =>
    (299 * red + 587 * green + 114 * blue + 500) ~/ 1000;

bool monochromeBackground(String colour, {required bool outlined}) {
  final rgb = int.parse(colour.substring(1), radix: 16);
  return rgb == 0xffffff ||
      outlined && printLuma(rgb >> 16, (rgb >> 8) & 255, rgb & 255) >= 224;
}

raster.Image _decode(String data) {
  try {
    final decoded = raster.decodePng(validatedPngBytes(data), frame: 0);
    if (decoded != null) return decoded;
  } catch (_) {
    // A damaged PNG can either return null or throw, depending on the chunk.
  }
  throw LocalizedFormatException(() => l10n.couldNotLoadEmbeddedPngForExport);
}

raster.Image _rgba(raster.Image decoded) =>
    decoded.format == raster.Format.uint8 &&
            decoded.numChannels == 4 &&
            !decoded.hasPalette
        ? decoded
        : decoded.convert(
          format: raster.Format.uint8,
          numChannels: 4,
          noAnimation: true,
        );

raster.Image printPixels(String data) => _rgba(_decode(data));

int _grey(Uint8List bytes, int i, PrintMode mode) {
  final grey = printLuma(bytes[i], bytes[i + 1], bytes[i + 2]);
  return mode == PrintMode.monochrome ? (grey < 128 ? 0 : 255) : grey;
}

String svgPrintImage((String, PrintMode) input) {
  final (data, mode) = input;
  final decoded = _decode(data);
  if (mode == PrintMode.colour) return data;
  final rgba = _rgba(decoded);
  final bytes = rgba.toUint8List();
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = bytes[i + 1] = bytes[i + 2] = _grey(bytes, i, mode);
  }
  return base64Encode(raster.encodePng(rgba));
}

typedef _Compressed =
    ({int width, int height, List<int> pixels, List<int>? mask});

_Compressed _compress((String, PrintMode, DeflateCallback) input) {
  final (data, mode, deflate) = input;
  final rgba = _rgba(_decode(data));
  final bytes = rgba.toUint8List();
  final size = rgba.width * rgba.height;
  Uint8List? alpha;
  var out = 0;
  // Compact in place so only one image needs a full RGBA buffer.
  for (var pixel = 0; pixel < size; pixel++) {
    final i = pixel * 4;
    final a = bytes[i + 3];
    if (a != 255) {
      alpha ??= Uint8List(size)..fillRange(0, size, 255);
      alpha[pixel] = a;
    }
    if (mode == PrintMode.colour) {
      bytes[out++] = bytes[i];
      bytes[out++] = bytes[i + 1];
      bytes[out++] = bytes[i + 2];
    } else {
      bytes[out++] = _grey(bytes, i, mode);
    }
  }
  return (
    width: rgba.width,
    height: rgba.height,
    pixels: deflate(Uint8List.sublistView(bytes, 0, out)),
    mask: alpha == null ? null : deflate(alpha),
  );
}

Future<PdfImage> pdfPrintImage(
  PdfDocument document,
  String data,
  PrintMode mode,
) async {
  final image = await computeLocalized(_compress, (
    data,
    mode,
    document.settings.deflate!,
  ));
  return CompressedPdfImage(
    document,
    image.width,
    image.height,
    image.pixels,
    mask: image.mask,
    gray: mode != PrintMode.colour,
  );
}
