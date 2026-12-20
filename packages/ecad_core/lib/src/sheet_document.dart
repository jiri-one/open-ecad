// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'graphics.dart';
import 'model.dart';

final class SheetDocument {
  SheetDocument._(this.name, this._data) {
    if (name.length > 200 ||
        name.trim() != name ||
        name.startsWith('.') ||
        RegExp(
          r'[\x00-\x1f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]',
        ).hasMatch(name) ||
        !name.contains('.') ||
        !extensions.contains(extension)) {
      throw invalid;
    }
  }

  static const extensions = ['pdf', 'txt', 'csv', 'docx', 'xlsx', 'odt', 'ods'];
  static const maxBytes = 16 * 1024 * 1024;
  static const invalid = EcadException(
    Msg.invalidSheetDocument,
    code: 'invalid_sheet_document',
  );

  final String name;
  final String _data;
  String get extension => name.split('.').last.toLowerCase();
  String get title => name.substring(0, name.lastIndexOf('.'));
  int get encodedLength => _data.length;
  Uint8List get bytes => base64Decode(_data);

  factory SheetDocument(String name, Uint8List data) {
    if (data.length > maxBytes) throw invalid;
    return SheetDocument._(name, base64Encode(data));
  }

  factory SheetDocument.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaSheetDocument,
      allowed: const {'name', 'data'},
    );
    final name = jsonString(map, 'name', max: 200);
    final data = jsonString(map, 'data', max: ((maxBytes + 2) ~/ 3) * 4);
    try {
      final result = SheetDocument(name, base64Decode(data));
      if (result._data != data) throw invalid;
      return result;
    } on FormatException {
      throw invalid;
    }
  }

  Map<String, Object?> toJson() => {'name': name, 'data': _data};

  DrawingElement caption(String id) => DrawingElement(
    id: id,
    kind: DrawingKind.text,
    text: name,
    position: const Vec2(100, 300),
    width: 900,
    height: 32,
    fontSize: 24,
    bold: true,
    fill: '#17212B',
  );
}
