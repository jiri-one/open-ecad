// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:unorm_dart/unorm_dart.dart' show nfc;

final _special = RegExp(r'[^\x20-\x7e]|^ | $|  ');
final _unsafeCell = RegExp(r"^['=+@\-\t\r\n]");

String csvCellText(String value) =>
    _unsafeCell.hasMatch(value) ? "'$value" : value;

final _space = RegExp(r'\s+');
final invisibleCharacters = RegExp(
  r'(?![\t-\r])[\p{Cc}\p{Cf}\p{Default_Ignorable_Code_Point}\u2800]',
  unicode: true,
);

String printedText(String value) {
  if (!_special.hasMatch(value)) return value;
  final words = value.replaceAll(invisibleCharacters, '');
  return nfc(words.replaceAll(_space, ' ').trim());
}

final _identifierSpaces = RegExp(r'\p{Zs}+', unicode: true);
final _edgeSpace = RegExp(r'^ | $');
final _identifierCharacters = RegExp(
  r'[^a-zA-Z0-9 .+\-_/=:()\[\]#@%\u00c0-\u00d6\u00d8-\u00f6\u00f8-\u024f\u1e00-\u1eff]',
  unicode: true,
);

String printedIdentifier(String value) {
  if (!_special.hasMatch(value)) return value;
  return nfc(
    value.replaceAll(_identifierSpaces, ' ').replaceAll(_edgeSpace, ''),
  );
}

bool isPrintedIdentifier(String value) =>
    !_identifierCharacters.hasMatch(value);

// These capitals have the same outline in both bundled font weights.
const printedShapeGroups = ['ÐĐƉ'];

String printedTextKey(String value) {
  var key = printedText(value).toLowerCase();
  if (!_special.hasMatch(key)) return key;
  for (final group in printedShapeGroups) {
    final letters = group.toLowerCase();
    for (var i = 1; i < letters.length; i++) {
      key = key.replaceAll(letters[i], letters[0]);
    }
  }
  return key;
}
