// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import '../l10n/language.dart';

final _searchIndex = {
  for (final d in SymbolCatalog.definitions)
    d.kind: (
      names: {
        foldForSearch(d.kind.key),
        for (final l in Languages.supported) foldForSearch(d.labelFor(l)),
      },
      text: _searchText(d),
    ),
};

Iterable<SymbolDefinition> searchSymbols(
  Iterable<SymbolDefinition> source,
  String query,
) {
  final text = foldForSearch(query.trim());
  if (text.isEmpty) return source;
  final terms = text.split(RegExp(r'\s+'));
  final exact = <SymbolDefinition>[], others = <SymbolDefinition>[];
  for (final d in source) {
    final entry = _searchIndex[d.kind]!;
    if (d.snapshot != null) {
      final name = foldForSearch(d.label), key = foldForSearch(d.key);
      final library = foldForSearch(d.snapshot!.library);
      if (name == text || key == text) {
        exact.add(d);
      } else if (terms.every('$name $key $library ${entry.text}'.contains)) {
        others.add(d);
      }
    } else if (entry.names.contains(text)) {
      exact.add(d);
    } else if (terms.every(entry.text.contains)) {
      others.add(d);
    }
  }
  return exact.followedBy(others);
}

String _searchText(SymbolDefinition symbol) {
  final poles = symbol.poles;
  return foldForSearch(
    [
      for (final language in Languages.supported) ...[
        symbol.labelFor(language),
        symbol.function.text.render(language),
        symbol.category.labelFor(language),
      ],
      symbol.kind.key,
      if (poles != null) '${poles}P',
      if (poles == 1)
        for (final language in Languages.supported)
          translations(language).singlePoleSearch,
      if (poles == 3)
        for (final language in Languages.supported)
          translations(language).threePoleSearch,
    ].join(' '),
  );
}
