// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

Uint8List encodeUtf8(String source) => utf8.encode(source);
Future<Uint8List?> sha256Bytes(Uint8List bytes) async => null;
