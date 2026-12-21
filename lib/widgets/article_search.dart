// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/widgets.dart';

final class ArticleSearch {
  ArticleSearch(this._refresh);

  final StateSetter _refresh;
  Timer? _pending;
  List<Article>? results;

  void cancel() {
    _pending?.cancel();
    _pending = null;
    results = null;
  }

  void start(
    ArticleCatalog catalog,
    ArticleFilter filter, {
    Set<String> exclude = const {},
  }) {
    cancel();
    final scan = catalog.searchSteps(filter).iterator;
    final found = <Article>[];
    void advance() {
      final clock = Stopwatch()..start();
      while (scan.moveNext()) {
        if (scan.current case final item? when !exclude.contains(item.id)) {
          found.add(item);
        }
        if (clock.elapsedMicroseconds < 3000) continue;
        _pending = Timer(Duration.zero, () => _refresh(advance));
        return;
      }
      _pending = null;
      results = found;
    }

    advance();
  }
}
