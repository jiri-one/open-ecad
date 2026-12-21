// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'custom_properties.dart';

final _integer = RegExp(r'^[+-]?\d+$');
final _maxInteger = BigInt.parse('9007199254740991');

int exactPropertyInteger(String token) {
  if (token.length > 17 || !_integer.hasMatch(token)) throw invalidProperty;
  final n = BigInt.parse(token, radix: 10);
  if (n.abs() > _maxInteger) throw invalidProperty;
  return n.toInt();
}

final _invalidChars = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\uD800-\uDFFF\uFFFE\uFFFF]',
  unicode: true,
);
bool validDocumentText(String value) => !_invalidChars.hasMatch(value);

final _delimiter = RegExp(r'["{}]');
final _colon = RegExp(r'\s*:\s*');
final _number = RegExp(r'[-+0-9.eE]+');

// Both JS and the VM can round a fractional token to an integer in jsonDecode.
Object? decodeEcadJson(String source) {
  if (source.contains('"properties"') ||
      source.contains('"value"') ||
      source.contains('"default"') ||
      source.contains('"precision"') ||
      source.contains('"wrap"') ||
      source.contains(r'\u')) {
    var depth = 0;
    int? bag;
    for (var i = 0; i < source.length;) {
      final start = source.indexOf(_delimiter, i);
      if (start < 0) break;
      i = start + 1;
      switch (source.codeUnitAt(start)) {
        case 123:
          depth++;
          continue;
        case 125:
          if (bag == depth) bag = null;
          depth--;
          continue;
      }
      while (true) {
        final end = source.indexOf('"', i);
        if (end < 0) throw const FormatException();
        var back = end;
        while (back > start && source.codeUnitAt(back - 1) == 92) {
          back--;
        }
        i = end + 1;
        if ((end - back).isEven) break;
      }
      final colon = _colon.matchAsPrefix(source, i);
      if (colon == null) continue;
      var key = source.substring(start + 1, i - 1);
      if (key.contains('\\'))
        key = jsonDecode(source.substring(start, i)) as String;
      i = colon.end;
      if (bag == null && source.startsWith('{', i) && key == 'properties') {
        bag = depth + 1;
      } else if (bag == depth ||
          key == 'value' ||
          key == 'default' ||
          key == 'precision' ||
          key == 'wrap') {
        final token = _number.matchAsPrefix(source, i);
        if (token != null) exactPropertyInteger(token[0]!);
      }
    }
  }
  return jsonDecode(source);
}
