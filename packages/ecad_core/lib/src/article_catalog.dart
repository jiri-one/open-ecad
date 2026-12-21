// SPDX-License-Identifier: GPL-3.0-or-later
import 'bom.dart';
import 'model.dart';

final class ArticlePattern {
  ArticlePattern(String pattern) : _pattern = pattern.runes.toList();
  final List<int> _pattern;

  bool matches(String value) {
    const star = 0x2a, question = 0x3f;
    if (_pattern.length == 1 && _pattern.first == star) return true;
    final text = value.runes.toList();
    var i = 0, j = 0, retry = -1, start = 0;
    while (i < text.length) {
      if (j < _pattern.length && _pattern[j] == star) {
        // Only the latest star can absorb a mismatch in the remaining suffix.
        retry = ++j;
        start = i;
      } else if (j < _pattern.length &&
          (_pattern[j] == question || _pattern[j] == text[i])) {
        i++;
        j++;
      } else if (retry >= 0) {
        i = ++start;
        j = retry;
      } else {
        return false;
      }
    }
    while (j < _pattern.length && _pattern[j] == star) {
      j++;
    }
    return j == _pattern.length;
  }
}

final class ArticleFilter {
  const ArticleFilter({
    this.text = '',
    this.manufacturer,
    this.partNumber,
    this.unit,
    this.incomplete,
    this.duplicate,
  });

  final String text;
  final String? manufacturer, partNumber;
  final QuantityUnit? unit;
  final bool? incomplete, duplicate;
}

String _key(String? value) => (value ?? '').trim().toLowerCase();

final class ArticleCatalog {
  ArticleCatalog._(this._articles);
  final List<Article> _articles;
  static final _cache = Expando<ArticleCatalog>();
  factory ArticleCatalog(EcadProject project) =>
      _cache[project.articles] ??= ArticleCatalog._(project.articles);

  late final _duplicates = _findDuplicates();
  Iterable<Article> get duplicateLeaders => _duplicates.leaders;
  bool isDuplicate(Article article) => _duplicates.ids.contains(article.id);

  ({Iterable<Article> leaders, Set<String> ids}) _findDuplicates() {
    final first = <(String, String), Article>{};
    final repeated = <(String, String)>{};
    final ids = <String>{};
    for (final article in _articles) {
      final code = _key(article.partNumber);
      if (code.isEmpty) continue;
      final key = (_key(article.manufacturer), code);
      final previous = first[key];
      if (previous != null) {
        repeated.add(key);
        ids
          ..add(previous.id)
          ..add(article.id);
      }
      if (previous == null || article.id.compareTo(previous.id) < 0) {
        first[key] = article;
      }
    }
    return (
      leaders: List<Article>.unmodifiable(repeated.map((key) => first[key]!)),
      ids: ids,
    );
  }

  late final List<String> manufacturers = List.unmodifiable(
    ({
        for (final a in _articles)
          if (_key(a.manufacturer).isNotEmpty)
            _key(a.manufacturer): a.manufacturer!.trim(),
      }.values.toList()
      ..sort(naturalCompare)),
  );

  late final _ordered =
      _articles.toList()..sort((a, b) {
        final byCode = naturalCompare(
          a.partNumber?.trim() ?? '',
          b.partNumber?.trim() ?? '',
        );
        if (byCode != 0) return byCode;
        final byName = naturalCompare(a.name, b.name);
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });

  static final _searchFields = Expando<List<String>>();

  Iterable<Article> search([ArticleFilter filter = const ArticleFilter()]) {
    final terms = <bool Function(String)>[];
    for (final word
        in foldForSearch(filter.text).split(RegExp(r'\s+')).toSet()) {
      if (word.isEmpty) continue;
      terms.add(
        word.contains('*') || word.contains('?')
            ? ArticlePattern(word).matches
            : (field) => field.contains(word),
      );
    }
    final maker = _key(filter.manufacturer);
    final number = _key(filter.partNumber);
    return _ordered.where((article) {
      if (filter.unit != null && article.unit != filter.unit ||
          filter.manufacturer != null && _key(article.manufacturer) != maker ||
          filter.partNumber != null && _key(article.partNumber) != number ||
          filter.incomplete != null && article.complete == filter.incomplete ||
          filter.duplicate != null &&
              isDuplicate(article) != filter.duplicate) {
        return false;
      }
      if (terms.isEmpty) return true;
      final fields =
          _searchFields[article] ??=
              [
                article.id,
                article.name,
                if (article.manufacturer case final name?) name.trim(),
                if (article.partNumber case final code?) code.trim(),
                article.specification,
              ].map(foldForSearch).toList();
      return terms.every(fields.any);
    });
  }
}

String foldForSearch(String value) {
  const accents = {
    'á': 'a',
    'č': 'c',
    'ď': 'd',
    'é': 'e',
    'ě': 'e',
    'í': 'i',
    'ň': 'n',
    'ó': 'o',
    'ř': 'r',
    'š': 's',
    'ť': 't',
    'ú': 'u',
    'ů': 'u',
    'ý': 'y',
    'ž': 'z',
  };
  var result = value.toLowerCase();
  accents.forEach((key, value) => result = result.replaceAll(key, value));
  return result;
}
