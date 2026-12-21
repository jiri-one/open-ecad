// SPDX-License-Identifier: GPL-3.0-or-later
const _plain = {
  'á': 'a',
  'ä': 'a',
  'ą': 'a',
  'č': 'c',
  'ć': 'c',
  'ď': 'd',
  'é': 'e',
  'ě': 'e',
  'ę': 'e',
  'í': 'i',
  'ĺ': 'l',
  'ľ': 'l',
  'ł': 'l',
  'ň': 'n',
  'ń': 'n',
  'ó': 'o',
  'ô': 'o',
  'ö': 'o',
  'ŕ': 'r',
  'ř': 'r',
  'š': 's',
  'ś': 's',
  'ß': 'ss',
  'ť': 't',
  'ú': 'u',
  'ů': 'u',
  'ü': 'u',
  'ý': 'y',
  'ź': 'z',
  'ż': 'z',
  'ž': 'z',
};

final _foldedCharacters = RegExp('[${_plain.keys.join()}\u0300-\u036f]');

String foldForSearch(String value) => value.toLowerCase().replaceAllMapped(
  _foldedCharacters,
  (match) => _plain[match[0]] ?? '',
);
