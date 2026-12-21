// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

Uint8List encodeUtf8(String source) => web.TextEncoder().encode(source).toDart;
Future<Uint8List?> sha256Bytes(Uint8List bytes) async {
  if (!web.window.isSecureContext) return null;
  final digest =
      await web.window.crypto.subtle.digest('SHA-256'.toJS, bytes.toJS).toDart;
  return (digest as JSArrayBuffer).toDart.asUint8List();
}
