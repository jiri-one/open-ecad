// SPDX-License-Identifier: GPL-3.0-or-later
import 'article_relations.dart';
import 'catalog.dart';
import 'commands.dart';
import 'model.dart';

final class ArticleFit {
  ArticleFit(this.article, this.component) {
    final available = <String, ArticleFunctionTemplate>{
      for (final template in article.composition.functions)
        template.terminals.join('\u0000'): template,
    };
    final electrical = component.electrical;
    if (available.isNotEmpty && electrical != null) {
      final names = {
        for (final t in electrical.terminals) t.id: t.designation.trim(),
      };
      for (final f in electrical.functions) {
        final key = f.terminalIds.map((id) => names[id] ?? '').join('\u0000');
        final slot = available.remove(key);
        if (slot == null ||
            f.functionKind != null && f.functionKind != slot.kind.function) {
          throw mismatch(f.id);
        }
        _matched[f.id] = (slot, f);
      }
    }
    unused = List.unmodifiable(available.values);
  }

  final Article article;
  final Component component;
  final _matched = <String, (ArticleFunctionTemplate, ComponentFunction)>{};
  late final List<ArticleFunctionTemplate> unused;

  EcadException mismatch(String functionId) => EcadException(
    Msg.incompatibleArticleFunction(article.name, functionId),
    code: 'incompatible_article_function',
  );

  bool matchesDevice(Device device) {
    final pair = _matched[device.functionId];
    if (pair == null) return true;
    final (template, function) = pair;
    final symbol = device.symbol;
    if (symbol is TerminalSymbolSpec)
      return template.kind.function == SymbolFunction.terminal;
    if (symbol is! BuiltinSymbolSpec || symbol.resolvedKind == null)
      return true;
    final definition = definitionFor(symbol.kind);
    if (template.kind.function != definition.function) return false;
    final ids = function.terminalIds;
    if (definition.isFeedthrough) return ids.length == 1;
    return definition.ports.length == ids.length &&
        definition.ports.indexed.every(
          (e) => symbol.bindings[e.$2.id] == ids[e.$1],
        );
  }

  bool get canAddFunctions =>
      component.kind == ComponentKind.physical &&
      component.usage == ComponentUsage.installed &&
      component.terminal == null;

  ElectricalModel withUnusedFunctions() {
    if (!canAddFunctions) {
      throw const EcadException(
        Msg.articleReserveUnavailable,
        code: 'article_reserve_unavailable',
      );
    }
    final model = component.electrical;
    final terminals = {
      for (final t in model?.terminals ?? const <ComponentTerminal>[])
        t.designation.trim(): t,
    };
    final functions = [...?model?.functions];
    for (final template in unused) {
      functions.add(
        ComponentFunction.fromSymbol(
          id: newId('function'),
          kind: template.kind,
          terminalIds: [
            for (final label in template.terminals)
              (terminals[label] ??= ComponentTerminal(
                    id: newId('terminal'),
                    designation: label,
                  ))
                  .id,
          ],
        ),
      );
    }
    return ElectricalModel(
      terminals: terminals.values.toList(),
      functions: functions,
    );
  }
}

final class ArticleAssignment {
  ArticleAssignment(
    this._project, {
    required String componentId,
    required String articleId,
  }) {
    final component = _project.componentById(componentId);
    final target = _project.articleById(articleId);
    if (component == null)
      throw EcadException(
        Msg.missingId(componentId),
        code: 'missing_component',
      );
    if (target == null)
      throw EcadException(Msg.missingId(articleId), code: 'missing_article');
    if (target.unit != component.quantity.unit) {
      throw const EcadException(
        Msg.componentAndArticleUnitsDiffer,
        code: 'unit_mismatch',
      );
    }
    fit = ArticleFit(target, component);
    if (target.composition.functions.isNotEmpty) {
      for (final page in _project.pages) {
        for (final device in page.devices) {
          if (device.componentId == componentId && !fit.matchesDevice(device)) {
            throw fit.mismatch(device.functionId);
          }
        }
      }
    }
    parts = ArticleRelations(
      _project,
    ).partsFor(articleId, count: component.quantity.baseUnits);
  }

  final EcadProject _project;
  late final ArticleFit fit;
  late final List<ArticlePartTotal> parts;

  UpdateComponent command(EcadProject current, {bool addUnused = false}) {
    if (!identical(_project, current)) {
      throw const EcadException(
        Msg.articleAssignmentChanged,
        code: 'stale_revision',
      );
    }
    return UpdateComponent(
      fit.component.copyWith(
        articleId: fit.article.id,
        electrical:
            addUnused && fit.unused.isNotEmpty
                ? fit.withUnusedFunctions()
                : fit.component.electrical,
      ),
    );
  }
}
