// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'article_search.dart';
import 'inventory.dart'
    show decimal, editorDialog, showDocumentEditorDialog, unitLabel;

String _role(ArticlePartRole role) => switch (role) {
  ArticlePartRole.requiredAccessory => l10n.articleRequiredAccessory,
  ArticlePartRole.assemblyMember => l10n.articleAssemblyMember,
};

String _label(Article a) => [
  a.name,
  if (!a.missingPartNumber) a.partNumber,
  if (!a.missingManufacturer) a.manufacturer,
].join(' · ');

String _template(ArticleFunctionTemplate f) =>
    '${definitionFor(f.kind).label} · ${f.terminals.join(' / ')}';

Future<Article?> _chooseArticle(
  BuildContext context,
  EcadProject project,
  QuantityUnit unit, {
  Set<String> exclude = const {},
}) {
  return showDialog<Article>(
    context: context,
    builder: (_) => _ArticlePicker(ArticleCatalog(project), unit, exclude),
  );
}

class _ArticlePicker extends StatefulWidget {
  const _ArticlePicker(this.catalog, this.unit, this.exclude);
  final ArticleCatalog catalog;
  final QuantityUnit unit;
  final Set<String> exclude;

  @override
  State<_ArticlePicker> createState() => _ArticlePickerState();
}

class _ArticlePickerState extends State<_ArticlePicker> {
  late final _matches = ArticleSearch(setState);

  @override
  void initState() {
    super.initState();
    _search('');
  }

  void _search(String text) => _matches.start(
    widget.catalog,
    ArticleFilter(text: text, unit: widget.unit),
    exclude: widget.exclude,
  );

  @override
  void dispose() {
    _matches.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matches.results;
    return AlertDialog(
      title: Text(l10n.articlePartPicker),
      content: SizedBox(
        width: 480,
        height: 360,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.articleSearchTitle,
                prefixIcon: Tooltip(
                  message: l10n.articleSearchHint,
                  child: const Icon(Icons.search),
                ),
              ),
              onChanged: (value) => setState(() => _search(value)),
            ),
            if (matches == null)
              const LinearProgressIndicator()
            else if (matches.isEmpty)
              Expanded(child: Center(child: Text(l10n.noMatchingArticles)))
            else
              Expanded(
                child: ListView.builder(
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final a = matches[index];
                    return ListTile(
                      key: ValueKey(('choose-article', a.id)),
                      title: Text(_label(a)),
                      subtitle: Text(a.id),
                      onTap: () => Navigator.pop(context, a),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
      ],
    );
  }
}

class ArticleCompositionEditor extends StatelessWidget {
  const ArticleCompositionEditor({
    super.key,
    required this.project,
    required this.ownerId,
    required this.value,
    required this.onChanged,
  });

  final EcadProject project;
  final String? ownerId;
  final ArticleComposition value;
  final ValueChanged<ArticleComposition> onChanged;

  Future<void> _function(
    BuildContext context, [
    ArticleFunctionTemplate? old,
  ]) async {
    var kind = old?.kind ?? DeviceKind.coil;
    var labels =
        old?.terminals.toList() ?? ArticleFunctionTemplate.labelsFor(kind);
    String? error;
    await showDialog<void>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, refresh) => editorDialog(
                  ctx,
                  title: l10n.articleFunctionTemplate,
                  error: error,
                  children: [
                    DropdownButtonFormField<DeviceKind>(
                      initialValue: kind,
                      isExpanded: true,
                      itemHeight: null,
                      decoration: InputDecoration(labelText: l10n.symbolLabel),
                      items: [
                        for (final d in SymbolCatalog.definitions)
                          if (!d.isLogical && d.ports.isNotEmpty)
                            DropdownMenuItem(
                              value: d.kind,
                              child: Text(
                                d.label,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                      onChanged:
                          (next) => refresh(() {
                            kind = next!;
                            labels = ArticleFunctionTemplate.labelsFor(kind);
                            error = null;
                          }),
                    ),
                    for (var i = 0; i < labels.length; i++)
                      TextFormField(
                        key: ValueKey(('article-terminal', kind, i)),
                        initialValue: labels[i],
                        decoration: InputDecoration(
                          labelText: l10n.articlePortName(
                            definitionFor(kind).ports[i].id,
                          ),
                        ),
                        onChanged: (s) => labels[i] = s,
                      ),
                  ],
                  save: () {
                    try {
                      final slot = ArticleFunctionTemplate(kind, labels);
                      final functions = value.functions.toList();
                      if (old == null) {
                        functions.add(slot);
                      } else {
                        functions[functions.indexOf(old)] = slot;
                      }
                      onChanged(
                        ArticleComposition(
                          functions: functions,
                          parts: value.parts,
                        ),
                      );
                      Navigator.pop(ctx);
                    } on EcadException catch (e) {
                      refresh(() => error = e.message);
                    }
                  },
                ),
          ),
    );
  }

  Future<void> _part(BuildContext context, [ArticlePart? old]) async {
    var article = old == null ? null : project.articleById(old.articleId);
    var role = old?.role ?? ArticlePartRole.requiredAccessory;
    var count = (old?.count ?? 1).toString();
    String? error;
    await showDialog<void>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, refresh) => editorDialog(
                  ctx,
                  title: l10n.articleAddPart,
                  error: error,
                  children: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.search),
                      label: Text(
                        article == null
                            ? l10n.articlePartPicker
                            : _label(article!),
                      ),
                      onPressed: () async {
                        final selected = await _chooseArticle(
                          ctx,
                          project,
                          QuantityUnit.piece,
                          exclude: {
                            if (ownerId != null) ownerId!,
                            for (final p in value.parts)
                              if (p != old) p.articleId,
                          },
                        );
                        if (ctx.mounted && selected != null) {
                          refresh(() => article = selected);
                        }
                      },
                    ),
                    DropdownButtonFormField<ArticlePartRole>(
                      initialValue: role,
                      isExpanded: true,
                      itemHeight: null,
                      decoration: InputDecoration(labelText: l10n.articleRole),
                      items: [
                        for (final r in ArticlePartRole.values)
                          DropdownMenuItem(value: r, child: Text(_role(r))),
                      ],
                      onChanged: (v) => refresh(() => role = v!),
                    ),
                    TextFormField(
                      initialValue: count,
                      decoration: InputDecoration(
                        labelText: l10n.articlePiecesPerUnit,
                      ),
                      keyboardType: TextInputType.number,
                      onChanged: (v) => count = v,
                    ),
                  ],
                  save: () {
                    try {
                      if (article == null) {
                        throw const EcadException(Msg.invalidArticlePart);
                      }
                      final n =
                          Quantity.parse(
                            QuantityUnit.piece,
                            count.trim(),
                          ).baseUnits!;
                      final part = ArticlePart(
                        articleId: article!.id,
                        role: role,
                        count: n,
                      );
                      final parts = value.parts.toList();
                      if (old == null) {
                        parts.add(part);
                      } else {
                        parts[parts.indexOf(old)] = part;
                      }
                      onChanged(
                        ArticleComposition(
                          functions: value.functions,
                          parts: parts,
                        ),
                      );
                      Navigator.pop(ctx);
                    } on EcadException catch (e) {
                      refresh(() => error = e.message);
                    }
                  },
                ),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final articles = ProjectResolver(project).articles;
    Widget row(String title, VoidCallback edit, VoidCallback remove) =>
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          onTap: edit,
          trailing: IconButton(
            tooltip: l10n.articleRemoveEntry,
            icon: const Icon(Icons.delete_outline),
            onPressed: remove,
          ),
        );
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(l10n.articleComposition),
      subtitle:
          value.isEmpty
              ? null
              : Text(
                l10n.articleContents(
                  value.functions.length,
                  value.parts.length,
                ),
              ),
      children: [
        for (final f in value.functions)
          row(
            _template(f),
            () => _function(context, f),
            () => onChanged(
              ArticleComposition(
                functions: value.functions.where((v) => v != f),
                parts: value.parts,
              ),
            ),
          ),
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: Text(l10n.articleAddTemplate),
          onPressed: () => _function(context),
        ),
        for (final p in value.parts)
          row(
            '${articles[p.articleId]?.name ?? p.articleId} · ${l10n.articleRoleEntry(_role(p.role), p.count.toString())}',
            () => _part(context, p),
            () => onChanged(
              ArticleComposition(
                functions: value.functions,
                parts: value.parts.where((v) => v != p),
              ),
            ),
          ),
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: Text(l10n.articleAddPart),
          onPressed: () => _part(context),
        ),
      ],
    );
  }
}

Future<void> replaceArticle(
  BuildContext context,
  EditorController app,
  Component component,
) async {
  final project = app.project;
  final selected = await _chooseArticle(
    context,
    project,
    component.quantity.unit,
  );
  if (!context.mounted || selected == null) return;
  if (!identical(project, app.project) ||
      !identical(component, project.componentById(component.id))) {
    app.reportLocalized(() => Msg.articleAssignmentChanged.render());
    return;
  }
  await assignArticle(context, app, selected, component: component);
}

Future<bool> assignArticle(
  BuildContext context,
  EditorController app,
  Article? article, {
  Component? component,
  Component? draft,
}) async {
  assert(component != null || article != null);
  final project = app.project;
  final resolver = ProjectResolver(project);
  var committed = false;
  String? error;
  ArticleAssignment? preview;
  bool addUnused = false;
  void choose(String id) {
    preview = null;
    addUnused = false;
    error = null;
    try {
      preview = ArticleAssignment(
        project,
        componentId: id,
        articleId: article?.id,
        draft: draft,
      );
    } on EcadException catch (e) {
      error = e.message;
    }
  }

  if (component != null) choose(component.id);
  await showDocumentEditorDialog(
    context,
    app,
    (generation) => StatefulBuilder(
      builder: (ctx, refresh) {
        final plan = preview;
        final c = plan?.fit.component;
        final old = resolver.articles[(component ?? c)?.articleId];
        final replacing = old != null && old.id != article?.id;
        String name(Component item) {
          final designation = resolver.fullDesignation(item);
          if (item.cable != null) return l10n.cableName(designation);
          return designation.isNotEmpty
              ? designation
              : item.description.isNotEmpty
              ? item.description
              : item.id;
        }

        String label() =>
            article == null
                ? l10n.articleUnassign
                : replacing
                ? l10n.articleReplace
                : l10n.articleAssign;
        return editorDialog(
          ctx,
          title:
              replacing || article == null
                  ? label()
                  : l10n.assign(article.name),
          error: error,
          saveLabel: replacing ? label() : l10n.save,
          children: [
            if (component == null)
              DropdownButtonFormField<String>(
                itemHeight: null,
                isExpanded: true,
                decoration: InputDecoration(labelText: l10n.component),
                items: [
                  for (final item in project.components)
                    if (item.quantity.unit == article!.unit)
                      DropdownMenuItem(
                        value: item.id,
                        child: Text(
                          name(item),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                ],
                onChanged: (v) => refresh(() => choose(v!)),
              )
            else
              Text(name(c ?? component)),
            if (plan != null && c != null) ...[
              Text(
                replacing
                    ? '${_label(old)} → ${article == null ? l10n.unassignedArticle : _label(article)}'
                    : _label(article!),
              ),
              Text(
                '${l10n.quantity} · ${c.quantity.amount == null ? l10n.unspecifiedLabel : decimal(c.quantity.amount)} ${unitLabel(c.quantity.unit)}',
              ),
              Text(l10n.articleChangeHint),
              if (plan.fit.unused.isNotEmpty) ...[
                Text(
                  l10n.articleReserve,
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                for (final f in plan.fit.unused) Text(_template(f)),
                if (plan.reserveError case final problem?)
                  Text(l10n.articleReserveProblem(problem.message)),
                if (plan.canAddFunctions)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.articleAddUnused),
                    value: addUnused,
                    onChanged: (v) => refresh(() => addUnused = v!),
                  ),
              ],
              if (plan.parts.isNotEmpty)
                ArticleBreakdown(resolver: resolver, parts: plan.parts),
            ],
          ],
          save:
              plan == null
                  ? null
                  : () {
                    if (!app.isDocumentCurrent(generation)) {
                      refresh(() => error = l10n.originalProjectIsNoLongerOpen);
                      return;
                    }
                    try {
                      if (article != null &&
                          !identical(
                            article,
                            project.articleById(article.id),
                          )) {
                        throw const EcadException(Msg.articleAssignmentChanged);
                      }
                      final command = plan.command(
                        app.project,
                        addUnused: addUnused,
                      );
                      if (app.executeEdit(
                        [command],
                        label,
                        expectedRevision: project.revision,
                      )) {
                        committed = true;
                        Navigator.pop(ctx);
                      } else {
                        refresh(() => error = app.status);
                      }
                    } on EcadException catch (e) {
                      refresh(() => error = e.message);
                    }
                  },
        );
      },
    ),
  );
  return committed;
}

class ArticleBreakdown extends StatelessWidget {
  const ArticleBreakdown({
    super.key,
    required this.resolver,
    required this.parts,
  });
  final ProjectResolver resolver;
  final List<ArticlePartTotal> parts;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        l10n.articleDerivedParts,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(l10n.articleDerivedHint),
      SizedBox(
        height: parts.length < 4 ? parts.length * 82.0 : 280,
        child: ListView.builder(
          key: const PageStorageKey('article-parts'),
          primary: false,
          itemCount: parts.length,
          itemBuilder: (context, index) {
            final row = parts[index];
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(_label(resolver.articles[row.articleId]!)),
              subtitle: Text(
                l10n.articleRoleEntry(
                  _role(row.role),
                  row.count?.toString() ?? l10n.unspecifiedLabel,
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}
