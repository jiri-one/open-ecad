// SPDX-License-Identifier: GPL-3.0-or-later
import 'model.dart';

typedef ArticlePartTotal =
    ({String articleId, ArticlePartRole role, int? count});

typedef ArticleRequirement =
    ({
      Article article,
      ArticlePartRole role,
      BigInt knownPieces,
      bool incomplete,
    });

final class _Demand {
  BigInt known = BigInt.zero;
  bool incomplete = false;

  void add(BigInt n, bool unknown) {
    known += n;
    incomplete |= unknown;
  }
}

final class ArticleRelationError extends EcadException {
  const ArticleRelationError(this.articleId, super.text, {required super.code});

  final String articleId;
}

final class ArticleRelations {
  factory ArticleRelations(EcadProject project) =>
      _cache[project.articles] ??= ArticleRelations._(project.articles);

  ArticleRelations._(List<Article> articles)
    : _byId = {for (final a in articles) a.id: a} {
    final active = <String, int>{};
    final stack = <(Article, int)>[];
    for (final root in articles) {
      if (_totals.containsKey(root.id)) continue;
      stack.add((root, 0));
      // A valid catalogue can be deeper than the call stack.
      while (stack.isNotEmpty) {
        final (item, index) = stack.last;
        final parts = item.composition.parts;
        if (index == 0) {
          if (!item.composition.isEmpty && item.unit != QuantityUnit.piece) {
            throw ArticleRelationError(
              item.id,
              Msg.articlePiecesOnly,
              code: 'article_part_unit',
            );
          }
          active[item.id] = stack.length - 1;
        }
        if (index < parts.length) {
          final id = parts[index].articleId;
          final child = _byId[id];
          if (child == null) {
            throw ArticleRelationError(
              item.id,
              Msg.missingArticlePart(item.name, id),
              code: 'missing_article_part',
            );
          }
          if (child.unit != QuantityUnit.piece) {
            throw ArticleRelationError(
              item.id,
              Msg.articlePiecesOnly,
              code: 'article_part_unit',
            );
          }
          if (active[id] case final start?) {
            final path = stack.skip(start).take(6).map((e) => e.$1.id);
            throw ArticleRelationError(
              id,
              Msg.articleCycle(
                [...path, if (stack.length - start > 6) '…', id].join(' → '),
              ),
              code: 'article_cycle',
            );
          }
          stack.last = (item, index + 1);
          if (!_totals.containsKey(id)) stack.add((child, 0));
          continue;
        }
        var total = 0;
        for (final part in parts) {
          final nested = _totals[part.articleId]!;
          if (nested >= (ProjectLimits.maxRevision - total) ~/ part.count) {
            throw ArticleRelationError(
              item.id,
              Msg.articlePartOverflow,
              code: 'article_part_overflow',
            );
          }
          total += (1 + nested) * part.count;
        }
        _totals[item.id] = total;
        stack.removeLast();
        active.remove(item.id);
      }
    }
  }

  static final _cache = Expando<ArticleRelations>();
  final Map<String, Article> _byId;
  final _totals = <String, int>{};

  Iterable<Article> get dependenciesFirst =>
      _totals.keys.map((id) => _byId[id]!);

  Set<String> usedBy(
    Iterable<Component> components, {
    Iterable<String> extra = const [],
  }) {
    final selected = {
      ...components.map((c) => c.valueArticleId).whereType<String>(),
      ...extra,
    };
    final pending = selected.toList();
    while (pending.isNotEmpty) {
      final article = _byId[pending.removeLast()];
      if (article == null) continue;
      for (final part in article.composition.parts) {
        if (selected.add(part.articleId)) pending.add(part.articleId);
      }
    }
    return selected;
  }

  void checkQuantity(String id, int? count) {
    final total = _totals[id];
    if (total == null)
      throw EcadException(Msg.missingId(id), code: 'missing_article');
    if (count != null && (count < 1 || count > Quantity.maxBaseUnits)) {
      throw const EcadException(
        Msg.quantityIsOutsideTheSupportedRange,
        code: 'invalid_quantity',
      );
    }
    if (count != null && total > ProjectLimits.maxRevision ~/ count) {
      throw ArticleRelationError(
        id,
        Msg.articlePartOverflow,
        code: 'article_part_overflow',
      );
    }
  }

  List<ArticlePartTotal> partsFor(String id, {int? count = 1}) {
    checkQuantity(id, count);
    if (_totals[id] == 0) return const [];
    final seed = _Demand()..add(BigInt.from(count ?? 0), count == null);
    return [
      for (final row in _expand({id: seed}).whereType<ArticleRequirement>())
        (
          articleId: row.article.id,
          role: row.role,
          count: row.incomplete ? null : row.knownPieces.toInt(),
        ),
    ];
  }

  Map<String, int> includedPieces(Iterable<Component> components) {
    final available = <(String, String), int>{};
    for (final c in components) {
      final count = c.quantity.baseUnits;
      final article = _byId[c.articleId];
      if (c.auxiliaryOnly || article == null || count == null) continue;
      for (final part in article.composition.parts) {
        if (part.role == ArticlePartRole.assemblyMember) {
          available[(c.id, part.articleId)] = count * part.count;
        }
      }
    }
    final result = <String, int>{};
    for (final c in components) {
      if (c.auxiliaryOnly || c.procurement.source != ProcurementSource.included)
        continue;
      final parent = c.procurement.includedInComponentId;
      final id = c.articleId;
      final n = c.quantity.baseUnits;
      if (parent == null || id == null || n == null) continue;
      final key = (parent, id);
      final left = available[key] ?? 0;
      if (left <= 0) continue;
      final covered = n < left ? n : left;
      available[key] = left - covered;
      result[c.id] = covered;
    }
    return result;
  }

  List<ArticleRequirement> requirements(Iterable<Component> components) =>
      requirementSteps(components).whereType<ArticleRequirement>().toList();

  Iterable<ArticleRequirement?> requirementSteps(
    Iterable<Component> components,
  ) sync* {
    final included = includedPieces(components);
    final amounts = <String, _Demand>{};
    for (final c in components) {
      yield null;
      final id = c.articleId;
      if (id == null || c.auxiliaryOnly || _totals[id] == 0) continue;
      final n = c.quantity.baseUnits;
      checkQuantity(id, n);
      final extra = (n ?? 0) - (included[c.id] ?? 0);
      if (n != null && extra == 0) continue;
      (amounts[id] ??= _Demand()).add(BigInt.from(extra), n == null);
    }
    yield* _expand(amounts);
  }

  Iterable<ArticleRequirement?> _expand(Map<String, _Demand> amounts) sync* {
    if (amounts.isEmpty) return;
    final rows = <(String, ArticlePartRole), _Demand>{};
    // Propagate the combined demand only once, even for shared subassemblies.
    for (final key in _totals.keys.toList().reversed) {
      yield null;
      final parent = amounts[key];
      if (parent == null) continue;
      for (final part in _byId[key]!.composition.parts) {
        yield null;
        final n = parent.known * BigInt.from(part.count);
        final target = part.articleId;
        (amounts[target] ??= _Demand()).add(n, parent.incomplete);
        (rows[(target, part.role)] ??= _Demand()).add(n, parent.incomplete);
      }
    }
    for (final MapEntry(key: (target, role), value: n) in rows.entries) {
      yield (
        article: _byId[target]!,
        role: role,
        knownPieces: n.known,
        incomplete: n.incomplete,
      );
    }
  }
}
