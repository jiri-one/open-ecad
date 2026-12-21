// SPDX-License-Identifier: GPL-3.0-or-later
import 'catalog.dart';
import 'model.dart';

enum ArticlePartRole { requiredAccessory, assemblyMember }

final class ArticlePart {
  const ArticlePart({
    required this.articleId,
    required this.role,
    this.count = 1,
  });

  final String articleId;
  final ArticlePartRole role;
  final int count;

  Map<String, Object?> toJson() => {
    'articleId': articleId,
    'role': role.name,
    'count': count,
  };

  factory ArticlePart.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaArticlePart,
      allowed: const {'articleId', 'role', 'count'},
    );
    return ArticlePart(
      articleId: jsonString(map, 'articleId', max: 128),
      role: jsonEnum(map, 'role', ArticlePartRole.values),
      count: jsonInteger(map, 'count', max: Quantity.maxBaseUnits),
    );
  }
}

final class ArticleFunctionTemplate {
  ArticleFunctionTemplate(this.kind, Iterable<String> terminals)
    : terminals = List.unmodifiable(terminals.map((s) => s.trim())) {
    final definition = definitionFor(kind);
    final expected = definition.isFeedthrough ? 1 : definition.ports.length;
    if (definition.isLogical ||
        expected == 0 ||
        this.terminals.length != expected ||
        this.terminals.any(
          (t) => t.isEmpty || t.length > 64 || t.contains('\u0000'),
        ) ||
        this.terminals.map((t) => t.toLowerCase()).toSet().length != expected) {
      throw const EcadException(
        Msg.invalidArticleTemplate,
        code: 'invalid_article_template',
      );
    }
  }

  final DeviceKind kind;
  final List<String> terminals;

  static List<String> labelsFor(DeviceKind kind) {
    final definition = definitionFor(kind);
    return definition.ports
        .take(definition.isFeedthrough ? 1 : definition.ports.length)
        .map((p) => p.label)
        .toList();
  }

  Map<String, Object?> toJson() => {'kind': kind.name, 'terminals': terminals};

  factory ArticleFunctionTemplate.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaArticleTemplate,
      allowed: const {'kind', 'terminals'},
    );
    return ArticleFunctionTemplate(
      jsonEnum(map, 'kind', DeviceKind.values),
      jsonList(
        map,
        'terminals',
        max: 256,
      ).map((s) => jsonString({'terminal': s}, 'terminal', max: 64)),
    );
  }
}

final class ArticleComposition {
  const ArticleComposition.empty() : functions = const [], parts = const [];

  ArticleComposition({
    Iterable<ArticleFunctionTemplate> functions = const [],
    Iterable<ArticlePart> parts = const [],
  }) : functions = List.unmodifiable(functions),
       parts = List.unmodifiable(parts) {
    final labels = <String, String>{};
    final keys = <String>{};
    for (final template in this.functions) {
      if (!keys.add(template.terminals.join('\u0000')) ||
          template.terminals.any(
            (label) => (labels[label.toLowerCase()] ??= label) != label,
          )) {
        throw const EcadException(
          Msg.invalidArticleTemplate,
          code: 'invalid_article_template',
        );
      }
    }
    if (this.functions.length > 64 || labels.length > 256) {
      throw const EcadException(
        Msg.invalidArticleTemplate,
        code: 'invalid_article_template',
      );
    }
    final ids = <String>{};
    if (this.parts.length > 256 ||
        this.parts.any(
          (p) =>
              !ids.add(p.articleId) ||
              !ProjectLimits.identifier.hasMatch(p.articleId) ||
              p.count <= 0 ||
              p.count > Quantity.maxBaseUnits,
        )) {
      throw const EcadException(
        Msg.invalidArticlePart,
        code: 'invalid_article_part',
      );
    }
  }

  final List<ArticleFunctionTemplate> functions;
  final List<ArticlePart> parts;

  bool get isEmpty => functions.isEmpty && parts.isEmpty;

  ArticleComposition remap(Map<String, String> ids) =>
      parts.isEmpty
          ? this
          : ArticleComposition(
            functions: functions,
            parts: [
              for (final part in parts)
                ArticlePart(
                  articleId: ids[part.articleId]!,
                  role: part.role,
                  count: part.count,
                ),
            ],
          );

  Map<String, Object?> toJson() => {
    if (functions.isNotEmpty)
      'functions': functions.map((f) => f.toJson()).toList(),
    if (parts.isNotEmpty) 'parts': parts.map((p) => p.toJson()).toList(),
  };

  factory ArticleComposition.fromJson(Object? value) {
    final map = jsonObject(
      value,
      Msg.schemaArticleComposition,
      allowed: const {'functions', 'parts'},
    );
    return ArticleComposition(
      functions: jsonList(
        map,
        'functions',
        max: 64,
        optional: true,
      ).map(ArticleFunctionTemplate.fromJson),
      parts: jsonList(
        map,
        'parts',
        max: 256,
        optional: true,
      ).map(ArticlePart.fromJson),
    );
  }
}
