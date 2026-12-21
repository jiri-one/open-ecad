// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ecad_core/ecad_core.dart';
import 'package:web/web.dart' as web;

import '../l10n/language.dart';
import 'export_images.dart';

Future<PrintBitmap> loadPrintBitmap(String data) async {
  try {
    final source = web.Blob(
      <JSAny>[validatedPngBytes(data).toJS].toJS,
      web.BlobPropertyBag(type: 'image/png'),
    );
    final image = await web.window.createImageBitmap(source).toDart;
    try {
      final w = image.width, h = image.height;
      // Avoid reading the whole image back from the graphics card.
      final rows = math.min(h, 262144 ~/ w);
      if (rows < h) await Future<void>.delayed(Duration.zero);
      final canvas = web.OffscreenCanvas(w, rows);
      final context =
          canvas.getContext(
                '2d',
                web.CanvasRenderingContext2DSettings(willReadFrequently: true),
              )
              as web.OffscreenCanvasRenderingContext2D;
      final pixels = Uint8List(4 * w * h);
      final slice = Stopwatch()..start();
      for (var y = 0; y < h; y += rows) {
        final n = math.min(h - y, rows);
        context.drawImage(image, 0, y, w, n, 0, 0, w, n);
        final data = context.getImageData(0, 0, w, n).data.toDart;
        pixels.setRange(
          4 * w * y,
          4 * w * (y + n),
          Uint8List.sublistView(data),
        );
        if (slice.elapsedMilliseconds >= 3 && y + n < h) {
          await Future<void>.delayed(Duration.zero);
          slice.reset();
        }
        context.clearRect(0, 0, w, n);
      }
      return PrintBitmap.rgba(w, h, pixels);
    } finally {
      image.close();
    }
  } catch (_) {
    throw LocalizedFormatException(() => l10n.couldNotLoadEmbeddedPngForExport);
  }
}
