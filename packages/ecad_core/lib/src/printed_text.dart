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

String printedTextKey(String value) => printedText(value).toLowerCase();
