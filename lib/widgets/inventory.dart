import '../l10n/language.dart';
import 'project_menu.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../app/workspace_controller.dart';
import 'article_details.dart';
import 'article_search.dart';
import 'cable_fields.dart';
import 'cable_cores.dart';
import 'harness_editor.dart';
export 'article_details.dart' show assignArticle, replaceArticle;
import 'device_numbering.dart';
import 'component_operations.dart';
import 'unplaced_functions.dart';
import 'property_search.dart';
import 'custom_properties.dart';
import 'sheet_document_files.dart';
import 'single_line.dart';
import 'occurrence_dialog.dart';
import 'structure_fields.dart';
import 'structure_tree.dart';
import 'terminal_editor.dart';
import 'terminal_strips.dart';
import 'electrical_links.dart';

List<Widget> materialChanges(EcadProject before, EcadProject after) =>
    materialChangeRows(bomChanges(before, after).toList());

List<Widget> materialChangeRows(List<BomChange> changes) {
  return [
    if (changes.isEmpty) Text(l10n.blockBomStable),
    for (final change in changes)
      Text(
        '${change.row.article?.name ?? l10n.blockUnassigned} · ${change.before} → ${change.after} ${unitLabel(change.row.unit)}',
      ),
  ];
}

String unitLabel(QuantityUnit unit) =>
    unit == QuantityUnit.piece ? l10n.pieces : 'm';
String quantityText(Quantity quantity) {
  final unit =
      quantity.unit == QuantityUnit.piece && quantity.baseUnits == 1
          ? Msg.pc.render()
          : unitLabel(quantity.unit);
  final amount = quantity.amount;
  return '${amount == null ? l10n.unspecifiedLabel : decimal(amount)} $unit';
}

String decimal(Object? value) => localDecimal(value?.toString() ?? '');
String? optionalText(String value) =>
    value.trim().isEmpty ? null : value.trim();
double? dimension(String value) {
  if (value.trim().isEmpty) return null;
  final number = double.tryParse(value.replaceAll(',', '.'));
  if (number == null || !number.isFinite || number <= 0) {
    throw FormatException(l10n.enterPositiveDimensionsInMmOrLeave);
  }
  return number;
}

String _componentSubtitle(
  ComponentRow row,
  ProjectResolver resolver,
  Set<String>? supportLayouts,
) {
  final component = row.component;
  final article = row.article?.name ?? l10n.missingArticle;
  if (component.cable case final cable?) {
    return '${cable.type} · ${l10n.cableCoreCount} ${cable.coreCount}\n${decimal(component.quantity.amount ?? l10n.unspecifiedLabel)} m · $article';
  }

  final drawings = row.occurrences.map((o) => o.sheetId).toSet();
  String compact(Iterable<String> names) =>
      [...names.take(3), if (names.length > 3) '…'].join(', ');

  String sheets(Iterable<String> ids) {
    if (ids.length == 1) {
      final sheet = resolver.sheets[ids.single]!;
      return '${fullPageDesignation(sheet)} ${sheet.name}'.trim();
    }
    return compact(ids.map((id) => fullPageDesignation(resolver.sheets[id]!)));
  }

  final summary = [
    if (component.auxiliaryOnly)
      l10n.auxiliaryFunction
    else ...[
      '$article\n${quantityText(component.quantity)}',
      component.usage == ComponentUsage.spare
          ? l10n.spareUsage
          : l10n.installedUsage,
    ],
    if (drawings.length == 1)
      l10n.sheetIdentifier(sheets(drawings))
    else if (drawings.isNotEmpty)
      '${l10n.sheets} ${sheets(drawings)}',
    if (row.occurrences.length > drawings.length)
      l10n.occurrences(row.occurrences.length),
    if (row.mountingSheetIds.isNotEmpty)
      '${sheets(row.mountingSheetIds)} (${l10n.inventoryMounting})'
    else if (row.layoutId case final id?)
      '${resolver.layouts[id]!.name} (${l10n.inventoryMounting})'
    else if (supportLayouts != null)
      '${compact(supportLayouts)} (${l10n.inventoryMounting})'
    else if (drawings.isEmpty && !component.auxiliaryOnly)
      l10n.inventoryBomOnly,
    if (component.designationProtected) l10n.inventoryProtected,
  ].join(' · ');
  return row.article?.complete == false && !component.auxiliaryOnly
      ? '$summary${l10n.incompleteArticle}'
      : summary;
}

class InventoryPanel extends StatefulWidget {
  const InventoryPanel({
    super.key,
    required this.app,
    this.workspace,
    this.articles = false,
  });
  final EditorController app;
  final WorkspaceController? workspace;
  final bool articles;
  @override
  State<InventoryPanel> createState() => _InventoryPanelState();
}

class _InventoryPanelState extends State<InventoryPanel> {
  String query = '';
  final _search = TextEditingController();
  ArticleFilter _filter = const ArticleFilter();
  late String _session = widget.app.documentSessionId;
  ArticleCatalog? _catalog;
  late final _matches = ArticleSearch(setState);

  @override
  void initState() {
    super.initState();
    _refreshArticles();
  }

  @override
  void didUpdateWidget(InventoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.articles != oldWidget.articles) query = '';
    final sessionChanged = _session != widget.app.documentSessionId;
    if (sessionChanged) {
      _session = widget.app.documentSessionId;
      _search.clear();
      _filter = const ArticleFilter();
      query = '';
    }
    if (sessionChanged ||
        widget.articles != oldWidget.articles ||
        widget.articles && _catalog != ArticleCatalog(widget.app.project)) {
      _refreshArticles();
    }
  }

  @override
  void dispose() {
    _matches.cancel();
    _search.dispose();
    super.dispose();
  }

  void _setFilter(ArticleFilter next) => setState(() {
    _filter = next;
    _refreshArticles();
  });

  void _refreshArticles() {
    _catalog = widget.articles ? ArticleCatalog(widget.app.project) : null;
    if (_catalog case final catalog?) {
      _matches.start(catalog, _filter);
    } else {
      _matches.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    if (widget.articles) return _articles(app);
    final bom = app.bom;
    final resolver = app.resolver;
    final supportLayouts = <String, Set<String>>{};
    for (final layout in resolver.layouts.values) {
      for (final id in layout.supportIds) {
        (supportLayouts[id] ??= {}).add(layout.name);
      }
    }
    final needle = foldForSearch(query);
    bool matches(String text) => foldForSearch(text).contains(needle);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: TextField(
            key: ValueKey(_session),
            decoration: InputDecoration(
              hintText: l10n.search,
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              _addButton(app),
              _wiringButtons(app),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => showDeviceNumbering(context, app),
                        icon: const Icon(Icons.format_list_numbered, size: 16),
                        label: Text(l10n.renumberDevices),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.designationProfile,
                      icon: const Icon(Icons.settings_outlined),
                      onPressed:
                          app.readOnly || app.showingProposal
                              ? null
                              : () => showDesignationProfile(context, app),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: OutlinedButton.icon(
                  onPressed: () => showPropertySearch(context, app),
                  icon: const Icon(Icons.search, size: 16),
                  label: Text(l10n.findProperties),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: OutlinedButton.icon(
                  onPressed:
                      app.readOnly || app.showingProposal
                          ? null
                          : () => showCustomProperties(context, app),
                  icon: const Icon(Icons.tune, size: 16),
                  label: Text(l10n.customProperties),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: OutlinedButton.icon(
                  key: const ValueKey('compare-line-views'),
                  onPressed:
                      app.showingProposal || app.readOnly
                          ? null
                          : () => showLineViews(context, app),
                  icon: const Icon(Icons.compare_arrows, size: 16),
                  label: Text(l10n.compareLineViews),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: OutlinedButton.icon(
                  key: const ValueKey('terminal-strips'),
                  onPressed:
                      app.showingProposal || app.readOnly
                          ? null
                          : () => showTerminalStrips(context, app),
                  icon: const Icon(Icons.view_week_outlined, size: 16),
                  label: Text(l10n.terminalStrips),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: OutlinedButton.icon(
                  key: const ValueKey('electrical-links'),
                  onPressed:
                      app.showingProposal || app.readOnly
                          ? null
                          : () => showElectricalLinks(context, app),
                  icon: const Icon(Icons.link, size: 16),
                  label: Text(l10n.electricalLinksTitle),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: OutlinedButton.icon(
                  onPressed:
                      app.showingProposal || app.readOnly
                          ? null
                          : () => showUnplacedFunctions(context, app),
                  icon: const Icon(Icons.playlist_add, size: 16),
                  label: Text(l10n.unplacedFunctions),
                ),
              ),
              for (final h in app.project.harnesses)
                if (matches(h.name))
                  ListTile(
                    key: ValueKey(('harness', h.id)),
                    leading: const Icon(Icons.hub_outlined),
                    title: Text(h.name),
                    subtitle: Text(
                      Msg.harnessSelectedCount(h.wires.length).render(),
                    ),
                    onTap:
                        app.showingProposal || app.readOnly
                            ? null
                            : () =>
                                showHarnessEditor(context, app, previous: h),
                  ),
              StructureTree<ComponentRow>(
                items:
                    bom.components
                        .where(
                          (r) => matches(
                            '${resolver.fullDesignation(r.component)} ${r.component.description} ${r.article?.name ?? ''} ${r.component.cable?.type ?? ''}',
                          ),
                        )
                        .toList(),
                contextFor: (r) => resolver.contextFor(r.component),
                compare: (a, b) {
                  final left = resolver.fullDesignation(a.component),
                      right = resolver.fullDesignation(b.component);
                  final n = naturalCompare(left, right);
                  return n != 0
                      ? n
                      : left != right
                      ? left.compareTo(right)
                      : a.component.id.compareTo(b.component.id);
                },
                onRename:
                    (aspect, path) =>
                        renameStructureBranchDialog(context, app, aspect, path),
                leaf:
                    (row) => ExpansionTile(
                      key: PageStorageKey(
                        '${app.documentSessionId}-${row.component.id}',
                      ),
                      dense: true,
                      title: ListTile(
                        dense: true,
                        titleAlignment: ListTileTitleAlignment.top,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          row.component.cable != null
                              ? l10n.cableName(
                                resolver.fullDesignation(row.component),
                              )
                              : resolver.fullDesignation(row.component).isEmpty
                              ? row.article?.name ?? l10n.undesignatedMaterial
                              : resolver.fullDesignation(row.component),
                        ),
                        subtitle: Text(
                          _componentSubtitle(
                            row,
                            resolver,
                            supportLayouts[row.component.id],
                          ),
                        ),
                        onTap:
                            () => editComponent(
                              context,
                              app,
                              component: row.component,
                            ),
                        trailing: ProjectMenuButton<String>(
                          controller: app,
                          workspace: widget.workspace,
                          target: row.component.id,
                          onSelected: (v) {
                            if (v == 'article') {
                              replaceArticle(context, app, row.component);
                            }
                            if (v == 'show') {
                              showOccurrenceDialog(
                                context,
                                app,
                                component: row.component,
                              );
                            }
                            if (v == 'mount') {
                              showMountPlacementDialog(
                                context,
                                app,
                                component: row.component,
                              );
                            }
                            if (v == 'cores' || v == 'mark') {
                              showCableCores(
                                context,
                                app,
                                row.component.id,
                                across: v == 'mark',
                              );
                            }
                            if (v == 'copy') {
                              if (row.component.cable != null) {
                                editComponent(
                                  context,
                                  app,
                                  newCable: true,
                                  component: row.component,
                                );
                                return;
                              }
                              final copy = app.duplicateInventoryComponent(
                                row.component,
                              );
                              if (copy == null) return;
                              editComponent(context, app, component: copy);
                            }
                            switch (v) {
                              case 'deleteAll':
                                confirmComponentRemoval(
                                  context,
                                  app,
                                  row.component,
                                );
                              case 'transfer':
                                showFunctionTransfer(
                                  context,
                                  app,
                                  row.component,
                                );
                              case 'navigate':
                                navigateToComponent(
                                  context,
                                  app,
                                  row.component.id,
                                );
                              case 'mounting':
                                navigateToMounting(context, app, row);
                            }
                            if (v == 'delete') {
                              if (app.resolver.componentInUse(
                                row.component.id,
                              )) {
                                app.reportLocalized(
                                  () =>
                                      l10n.componentStillUsedInADrawingMounting,
                                );
                                return;
                              }
                              confirmComponentRemoval(
                                context,
                                app,
                                row.component,
                              );
                            }
                            if (v.startsWith('goto:')) {
                              final id = v.substring(5);
                              app.setSheet(id);
                            }
                          },
                          itemBuilder:
                              (_) => [
                                PopupMenuItem(
                                  value: 'article',
                                  child: Text(
                                    row.article == null
                                        ? l10n.articleAssign
                                        : l10n.articleReplace,
                                  ),
                                ),
                                if (row.component.cable != null) ...[
                                  PopupMenuItem(
                                    value: 'cores',
                                    child: Text(l10n.cableSchedule),
                                  ),
                                  PopupMenuItem(
                                    value: 'mark',
                                    child: Text(l10n.cableMark),
                                  ),
                                ],
                                if (row.component.kind ==
                                        ComponentKind.physical &&
                                    row.component.usage !=
                                        ComponentUsage.spare) ...[
                                  PopupMenuItem(
                                    value: 'show',
                                    child: Text(
                                      l10n.anotherElectricalOccurrence,
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'mount',
                                    child: Text(l10n.placeInMountingLayout),
                                  ),
                                ],
                                if (app.resolver.canNavigateToComponent(
                                  row.component.id,
                                ))
                                  PopupMenuItem(
                                    value: 'navigate',
                                    child: Text(l10n.chooseSchematicOccurrence),
                                  ),
                                if (row.placementId != null &&
                                    row.mountingSheetIds.isNotEmpty)
                                  PopupMenuItem(
                                    value: 'mounting',
                                    child: Text(l10n.chooseMountingView),
                                  ),
                                if (row.component.terminal == null &&
                                    row
                                            .component
                                            .electrical
                                            ?.functions
                                            .isNotEmpty ==
                                        true)
                                  PopupMenuItem(
                                    value: 'transfer',
                                    child: Text(l10n.transferFunction),
                                  ),
                                for (final id in {
                                  ...row.occurrences.map((o) => o.sheetId),
                                  ...row.mountingSheetIds,
                                })
                                  PopupMenuItem(
                                    value: 'goto:$id',
                                    child: Text(
                                      l10n.goToSheet(
                                        fullPageDesignation(
                                          app.project.sheetById(id)!,
                                        ),
                                      ),
                                    ),
                                  ),
                                PopupMenuItem(
                                  value: 'copy',
                                  child: Text(
                                    row.component.cable != null
                                        ? l10n.copyCable
                                        : l10n.newPhysicalComponentBasedOnThis,
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text(l10n.deleteUnusedComponent),
                                ),
                                PopupMenuItem(
                                  value: 'deleteAll',
                                  child: Text(l10n.deleteWholeComponent),
                                ),
                              ],
                        ),
                      ),
                      children: [
                        if (row.article?.composition.parts.isNotEmpty == true)
                          Builder(
                            builder:
                                (_) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  child: ArticleBreakdown(
                                    resolver: app.resolver,
                                    parts: ArticleRelations(
                                      app.project,
                                    ).partsFor(
                                      row.article!.id,
                                      count: row.component.quantity.baseUnits,
                                    ),
                                  ),
                                ),
                          ),
                        for (final occurrence in row.occurrences)
                          ListTile(
                            dense: true,
                            title: Text(
                              fullPageDesignation(
                                resolver.sheets[occurrence.sheetId]!,
                              ),
                            ),
                            subtitle: Text(
                              resolver.sheets[occurrence.sheetId]!.name,
                            ),
                            onTap: () {
                              app.setSheet(occurrence.sheetId);
                              app.select({occurrence.deviceId});
                              app.setPanel(SidePanel.properties);
                            },
                          ),
                      ],
                    ),
              ),
              if (app.project.components.isEmpty)
                Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(l10n.createAPhysicalDeviceOrMaterialSymbols),
                ),
              if (app.status.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(app.status, style: const TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _removeArticle(EditorController app, Article article) async {
    final source = app.project;
    final changes = <String>[];
    for (final use in source.blockArticleUses({article.id})) {
      final replacement = use.replacement;
      if (replacement == null && use.parameter.required) {
        app.reportLocalized(
          () =>
              Msg.blockNeedsArticle(
                use.parameter.key,
                use.definition.name,
                use.page.number,
              ).render(),
        );
        return;
      }
      final name =
          replacement == null
              ? l10n.blockUnassigned
              : source.articleById(replacement)!.name;
      changes.add(
        '${fullPageDesignation(use.page)} · ${use.definition.name} · ${use.definition.variant} · ${use.parameter.key} · ${article.name} → $name',
      );
    }
    if (changes.isNotEmpty) {
      final accepted = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: Text(l10n.deleteUnusedArticle),
              content: SingleChildScrollView(
                child: Text([l10n.blockArticleChanges, ...changes].join('\n')),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(l10n.apply),
                ),
              ],
            ),
      );
      if (!mounted || accepted != true) return;
      if (!identical(source, app.project)) {
        app.reportLocalized(() => l10n.replacementStale);
        return;
      }
    }
    app.executeEdit(
      [DeleteArticle(article.id)],
      () => l10n.articleRemoved,
      expectedRevision: source.revision,
    );
  }

  Widget _articles(EditorController app) {
    final catalog = _catalog!;
    final items = _matches.results;
    final rows = {
      if (items != null)
        for (final row in app.bom.articles) row.articleId: row,
    };
    final active =
        _filter.manufacturer != null ||
        _filter.unit != null ||
        _filter.duplicate != null ||
        _filter.incomplete != null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey(_session),
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: l10n.search,
                    prefixIcon: Tooltip(
                      message: l10n.articleSearchHint,
                      child: const Icon(Icons.search),
                    ),
                    suffixIcon:
                        active || _search.text.isNotEmpty
                            ? IconButton(
                              tooltip: l10n.clearCriteria,
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _search.clear();
                                _setFilter(const ArticleFilter());
                              },
                            )
                            : null,
                  ),
                  onChanged:
                      (value) => _setFilter(
                        ArticleFilter(
                          text: value,
                          manufacturer: _filter.manufacturer,
                          unit: _filter.unit,
                          incomplete: _filter.incomplete,
                          duplicate: _filter.duplicate,
                        ),
                      ),
                ),
              ),
              IconButton(
                tooltip: l10n.articleFilter,
                icon: Icon(
                  Icons.filter_list,
                  color: active ? Theme.of(context).colorScheme.primary : null,
                ),
                onPressed: () async {
                  final generation = app.documentGeneration;
                  final next = await _showFilter(catalog);
                  if (mounted &&
                      next != null &&
                      identical(app, widget.app) &&
                      app.isDocumentCurrent(generation)) {
                    _setFilter(next);
                  }
                },
              ),
            ],
          ),
        ),
        if (items == null)
          const LinearProgressIndicator()
        else
          Expanded(
            child: ListView.builder(
              itemCount: items.length + 2,
              itemBuilder: (context, index) {
                if (index == 0) return _addButton(app);
                if (index > items.length) {
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (items.isEmpty)
                          Text(
                            app.project.articles.isEmpty
                                ? l10n.articlesFormAProductCatalogueAssignThem
                                : l10n.noMatchingArticles,
                          ),
                        if (app.status.isNotEmpty)
                          Text(
                            app.status,
                            style: const TextStyle(fontSize: 12),
                          ),
                      ],
                    ),
                  );
                }
                final article = items[index - 1];
                final pack = article.packSize;
                final packs = rows[article.id]?.packsToPurchase;
                final details = [
                  optionalText(article.manufacturer ?? '') ??
                      l10n.manufacturerUnspecified,
                  optionalText(article.partNumber ?? '') ??
                      l10n.codeUnspecified,
                  unitLabel(article.unit),
                  if (catalog.isDuplicate(article)) l10n.articleDuplicate,
                  if (pack != null) l10n.articlePack(quantityText(pack)),
                  if (packs != null) l10n.articlePackCount(packs),
                  if (rows[article.id]?.toPurchase.isKnown == false)
                    l10n.purchaseIncomplete,
                  if (article.attachments.files.isNotEmpty)
                    l10n.articleFileCount(article.attachments.files.length),
                  if (!article.composition.isEmpty)
                    l10n.articleContents(
                      article.composition.functions.length,
                      article.composition.parts.length,
                    ),
                ];
                return ListTile(
                  key: ValueKey(article.id),
                  dense: true,
                  title: Text(article.name),
                  subtitle: Text(details.join(' · ')),
                  onTap: () => editArticle(context, app, article: article),
                  trailing: ProjectMenuButton<String>(
                    controller: app,
                    workspace: widget.workspace,
                    target: article.id,
                    onSelected: (v) {
                      if (v == 'copy') {
                        editArticle(
                          context,
                          app,
                          article: article.copyWith(
                            id: newId('article'),
                            name: translations(
                              app.project.documentLanguage,
                            ).articleCopy(article.name),
                          ),
                        );
                      }
                      if (v == 'assign') {
                        assignArticle(context, app, article);
                      }
                      if (v == 'delete') {
                        if (app.project.articles.any(
                          (other) => other.composition.parts.any(
                            (p) => p.articleId == article.id,
                          ),
                        )) {
                          app.reportLocalized(() => l10n.articlePartInUse);
                          return;
                        }
                        if (app.project.components.any(
                          (c) => c.articleId == article.id,
                        )) {
                          app.reportLocalized(
                            () =>
                                l10n.articleAssignedToAComponentUnassignBefore,
                          );
                          return;
                        }
                        _removeArticle(app, article);
                      }
                    },
                    itemBuilder:
                        (_) => [
                          PopupMenuItem(
                            value: 'copy',
                            child: Text(l10n.copyArticle),
                          ),
                          PopupMenuItem(
                            value: 'assign',
                            child: Text(l10n.assignToComponent),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(l10n.deleteUnusedArticle),
                          ),
                        ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Future<ArticleFilter?> _showFilter(ArticleCatalog catalog) {
    var manufacturer = _filter.manufacturer;
    var unit = _filter.unit;
    var duplicate = _filter.duplicate ?? false;
    var incomplete = _filter.incomplete ?? false;
    return showDialog<ArticleFilter>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder:
                (context, change) => AlertDialog(
                  title: Text(l10n.articleFilter),
                  content: SizedBox(
                    width: 400,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            initialValue: manufacturer ?? '',
                            decoration: InputDecoration(
                              labelText: l10n.manufacturerLabel,
                            ),
                            items: [
                              DropdownMenuItem(
                                value: '',
                                child: Text(l10n.all),
                              ),
                              for (final name in {
                                ...catalog.manufacturers,
                                if (manufacturer != null) manufacturer!,
                              })
                                DropdownMenuItem(
                                  value: name,
                                  child: Text(
                                    name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged:
                                (value) => change(
                                  () => manufacturer = optionalText(value!),
                                ),
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<QuantityUnit>(
                            initialValue: unit,
                            decoration: InputDecoration(labelText: l10n.unit),
                            items: [
                              DropdownMenuItem(child: Text(l10n.all)),
                              for (final u in QuantityUnit.values)
                                DropdownMenuItem(
                                  value: u,
                                  child: Text(unitLabel(u)),
                                ),
                            ],
                            onChanged: (value) => change(() => unit = value),
                          ),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(l10n.articleDuplicate),
                            value: duplicate,
                            onChanged: (v) => change(() => duplicate = v!),
                          ),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(l10n.articleMissingData),
                            value: incomplete,
                            onChanged: (v) => change(() => incomplete = v!),
                          ),
                          Text(l10n.articleSearchHint),
                        ],
                      ),
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l10n.cancel),
                    ),
                    FilledButton(
                      onPressed:
                          () => Navigator.pop(
                            context,
                            ArticleFilter(
                              text: _search.text,
                              manufacturer: manufacturer,
                              unit: unit,
                              duplicate: duplicate ? true : null,
                              incomplete: incomplete ? true : null,
                            ),
                          ),
                      child: Text(l10n.applyFilter),
                    ),
                  ],
                ),
          ),
    );
  }

  Widget _wiringButtons(EditorController app) {
    final disabled = app.showingProposal || app.readOnly;
    final cable = OutlinedButton.icon(
      onPressed:
          disabled ? null : () => editComponent(context, app, newCable: true),
      icon: const Icon(Icons.cable, size: 16),
      label: Text(l10n.newCable),
    );
    final harness = OutlinedButton.icon(
      onPressed: disabled ? null : () => showHarnessEditor(context, app),
      icon: const Icon(Icons.hub_outlined, size: 16),
      label: Text(Msg.newHarness.render()),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: LayoutBuilder(
        builder:
            (_, bounds) =>
                bounds.maxWidth < 340
                    ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [cable, harness],
                    )
                    : Row(
                      children: [
                        Expanded(child: cable),
                        const SizedBox(width: 8),
                        Expanded(child: harness),
                      ],
                    ),
      ),
    );
  }

  Widget _addButton(EditorController app) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: FilledButton.icon(
      onPressed:
          () =>
              widget.articles
                  ? editArticle(context, app)
                  : editComponent(context, app),
      icon: const Icon(Icons.add, size: 16),
      label: Text(
        widget.articles ? l10n.newArticle : l10n.newComponentMaterial,
      ),
    ),
  );
}

Future<void> editArticle(
  BuildContext context,
  EditorController app, {
  Article? article,
}) => showDocumentEditorDialog(
  context,
  app,
  (generation) => _ArticleDialog(
    app,
    article,
    generation,
    article != null && app.project.articleById(article.id) != null,
  ),
);

Future<void> showDocumentEditorDialog(
  BuildContext context,
  EditorController owner,
  Widget Function(int generation) builder,
) {
  final generation = owner.documentGeneration;
  return showDialog<void>(
    context: context,
    builder:
        (context) =>
            owner.isDocumentCurrent(generation)
                ? builder(generation)
                : AlertDialog(
                  content: Text(l10n.originalProjectIsNoLongerOpen),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l10n.close),
                    ),
                  ],
                ),
  );
}

enum _Field {
  articleName,
  manufacturerLabel,
  partNumber,
  specification,
  widthMm,
  heightMm,
  depthMm,
  note,
  sourceUrl,
  designation,
  descriptionLabel,
  quantity,
  location,
  widthMmOverride,
  heightMmOverride,
  depthMmOverride;

  String get label => switch (this) {
    _Field.articleName => l10n.articleName,
    _Field.manufacturerLabel => l10n.manufacturerLabel,
    _Field.partNumber => l10n.partNumber,
    _Field.specification => l10n.specification,
    _Field.widthMm => l10n.widthMm,
    _Field.heightMm => l10n.heightMm,
    _Field.depthMm => l10n.depthMm,
    _Field.note => l10n.note,
    _Field.sourceUrl => l10n.sourceUrl,
    _Field.designation => l10n.designation,
    _Field.descriptionLabel => l10n.descriptionLabel,
    _Field.quantity => l10n.quantity,
    _Field.location => l10n.location,
    _Field.widthMmOverride => l10n.widthMmOverride,
    _Field.heightMmOverride => l10n.heightMmOverride,
    _Field.depthMmOverride => l10n.depthMmOverride,
  };
}

class _ArticleDialog extends StatefulWidget {
  const _ArticleDialog(
    this.app,
    this.article,
    this.generation,
    this.wasExisting,
  );
  final EditorController app;
  final Article? article;
  final int generation;
  final bool wasExisting;
  @override
  State<_ArticleDialog> createState() => _ArticleDialogState();
}

class _ArticleDialogState extends State<_ArticleDialog> {
  late final fields = {
    for (final e
        in <_Field, String>{
          _Field.articleName: widget.article?.name ?? '',
          _Field.manufacturerLabel: widget.article?.manufacturer ?? '',
          _Field.partNumber: widget.article?.partNumber ?? '',
          _Field.specification: widget.article?.specification ?? '',
          _Field.widthMm: decimal(widget.article?.dimensionsMm?.width),
          _Field.heightMm: decimal(widget.article?.dimensionsMm?.height),
          _Field.depthMm: decimal(widget.article?.dimensionsMm?.depth),
          _Field.note: widget.article?.note ?? '',
          _Field.sourceUrl: widget.article?.sourceUrl ?? '',
        }.entries)
      e.key: TextEditingController(text: e.value),
  };
  late QuantityUnit unit = widget.article?.unit ?? QuantityUnit.piece;
  late final ductArea = TextEditingController(
    text: decimal(widget.article?.ductAreaMm2),
  );
  late final outsideDiameter = TextEditingController(
    text: decimal(widget.article?.cableDiameterMm),
  );
  late final mass = TextEditingController(
    text: decimal(widget.article?.massKg),
  );
  late final packSize = TextEditingController(
    text: decimal(widget.article?.packSize?.amount),
  );
  late final price = TextEditingController(
    text: decimal(widget.article?.unitPrice?.amount),
  );
  late final currency = TextEditingController(
    text: widget.article?.unitPrice?.currency,
  );
  bool get unitFixed =>
      mass.text.trim().isNotEmpty ||
      packSize.text.trim().isNotEmpty ||
      price.text.trim().isNotEmpty;
  late ArticleAttachments attachments =
      widget.article?.attachments ?? const ArticleAttachments.empty();
  late ArticleComposition composition =
      widget.article?.composition ?? const ArticleComposition.empty();
  bool picking = false;
  String? error;
  String value(_Field key) => fields[key]!.text.trim();
  @override
  void dispose() {
    ductArea.dispose();
    outsideDiameter.dispose();
    mass.dispose();
    packSize.dispose();
    price.dispose();
    currency.dispose();
    for (final f in fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  bool get current =>
      mounted && widget.app.isDocumentCurrent(widget.generation);

  Future<void> attach() async {
    if (!current || picking) return;
    setState(() => picking = true);
    try {
      final file = await selectDocumentFile(() => current);
      if (file == null || !current) return;
      attachments = ArticleAttachments([...attachments.files, file]);
      error = null;
    } on Exception catch (e) {
      if (current) error = errorText(e);
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  void save() {
    if (picking) return;
    try {
      if (value(_Field.articleName).isEmpty) {
        throw FormatException(l10n.enterArticleName);
      }
      if (!widget.app.isDocumentCurrent(widget.generation)) {
        throw FormatException(l10n.originalProjectIsNoLongerOpen);
      }
      if (widget.article case final original?) {
        final stored = widget.app.project.articleById(original.id);
        if (widget.wasExisting && stored == null) {
          throw FormatException(l10n.originalArticleNoLongerExists);
        }
        if (!identical(stored, widget.wasExisting ? original : null)) {
          throw FormatException(l10n.articleChanged);
        }
      }
      final amount = optionalText(packSize.text);
      final kg = optionalText(mass.text);
      final massKg =
          kg == null ? null : double.tryParse(kg.replaceAll(',', '.'));
      if (kg != null && (massKg == null || !massKg.isFinite || massKg < 0)) {
        throw FormatException(Msg.invalidMass.render());
      }
      final article = Article(
        id: widget.article?.id ?? newId('article'),
        properties: widget.article?.properties ?? const PropertyBag.empty(),
        name: value(_Field.articleName),
        unit: unit,
        manufacturer: optionalText(value(_Field.manufacturerLabel)),
        partNumber: optionalText(value(_Field.partNumber)),
        specification: value(_Field.specification),
        massKg: massKg,
        ductAreaMm2:
            unit == QuantityUnit.metre ? dimension(ductArea.text.trim()) : null,
        cableDiameterMm:
            unit == QuantityUnit.metre
                ? dimension(outsideDiameter.text.trim())
                : null,
        dimensionsMm: DimensionsMm(
          width: dimension(value(_Field.widthMm)),
          height: dimension(value(_Field.heightMm)),
          depth: dimension(value(_Field.depthMm)),
        ),
        note: value(_Field.note),
        sourceUrl: optionalText(value(_Field.sourceUrl)),
        packSize:
            amount == null
                ? null
                : Quantity.parse(unit, amount.replaceAll(',', '.')),
        unitPrice:
            price.text.trim().isEmpty && currency.text.trim().isEmpty
                ? null
                : ArticlePrice(
                  amount: price.text.trim().replaceAll(',', '.'),
                  currency: currency.text.trim().toUpperCase(),
                ),
        attachments: attachments,
        composition: composition,
      );
      if (widget.app.saveArticle(article)) {
        Navigator.pop(context);
      } else {
        setState(() => error = widget.app.status);
      }
    } catch (e) {
      setState(() => error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) => editorDialog(
    context,
    title: l10n.articleLabel,
    error: error,
    save: save,
    children: [
      for (final entry in fields.entries)
        formField(entry.key.label, entry.value),
      DropdownButtonFormField<QuantityUnit>(
        itemHeight: null,
        initialValue: unit,
        decoration: InputDecoration(
          labelText: l10n.unit,
          helperText: unitFixed ? l10n.articleUnitChange : null,
          helperMaxLines: 2,
        ),
        items: [
          for (final u in QuantityUnit.values)
            DropdownMenuItem(value: u, child: Text(unitLabel(u))),
        ],
        onChanged:
            !unitFixed && composition.isEmpty
                ? (v) => setState(() => unit = v!)
                : null,
      ),
      formField(
        l10n.massPerUnit(unitLabel(unit)),
        mass,
        onChanged: (_) => setState(() {}),
      ),
      Text(l10n.massPerUnitHint),
      if (unit == QuantityUnit.metre) ...[
        formField(l10n.ductArea, ductArea),
        Text(l10n.ductAreaHint),
        formField(l10n.cableDiameter, outsideDiameter),
      ],
      formField(
        l10n.articlePackSize(unitLabel(unit)),
        packSize,
        onChanged: (_) => setState(() {}),
      ),
      formField(
        unit == QuantityUnit.piece
            ? l10n.articlePricePerPiece
            : l10n.articleUnitPrice(unitLabel(unit)),
        price,
        onChanged: (_) => setState(() {}),
      ),
      formField(l10n.articleCurrency, currency),
      Text(l10n.articlePriceHint),
      Text(l10n.blankDimensionsRemainUnknownChangesAffectAll),
      if (unit == QuantityUnit.piece)
        ArticleCompositionEditor(
          project: widget.app.project,
          ownerId: widget.article?.id,
          value: composition,
          onChanged: (next) {
            if (mounted) setState(() => composition = next);
          },
        ),
      for (final file in attachments.files)
        Row(
          children: [
            Expanded(child: Text(file.name)),
            IconButton(
              tooltip: l10n.saveSheetDocument,
              icon: const Icon(Icons.save_alt),
              onPressed: () {
                if (current) saveSheetDocument(widget.app, file);
              },
            ),
            IconButton(
              tooltip: l10n.articleDetach,
              icon: const Icon(Icons.delete_outline),
              onPressed:
                  picking
                      ? null
                      : () => setState(() {
                        attachments = ArticleAttachments(
                          attachments.files.where((f) => f != file),
                        );
                        error = null;
                      }),
            ),
          ],
        ),
      OutlinedButton.icon(
        icon: const Icon(Icons.attach_file),
        onPressed:
            picking || attachments.files.length >= ArticleAttachments.maxFiles
                ? null
                : attach,
        label: Text(l10n.articleAttach),
      ),
    ],
  );
}

Future<void> editComponent(
  BuildContext context,
  EditorController app, {
  Component? component,
  bool newCable = false,
}) {
  final resolver = app.resolver;
  final current = component == null ? null : resolver.components[component.id];
  if (component != null && current == null) {
    app.reportLocalized(() => l10n.originalComponentNoLongerExists);
    return Future.value();
  }
  if (component?.cable != null && current?.cable == null) {
    app.reportLocalized(() => l10n.cableDraftExpired);
    return Future.value();
  }
  final initial = newCable ? null : current;
  final initialContext =
      initial == null ? app.sheet.structure : const StructureContext.empty();
  final spec = current?.cable;
  final cable =
      newCable || spec != null
          ? CableDraft(
            resolver,
            newCable && spec != null
                ? CableSpec(type: spec.type, coreCount: spec.coreCount)
                : spec,
            cableId: initial?.id,
          )
          : null;
  return showDocumentEditorDialog(
    context,
    app,
    (generation) => _ComponentDialog(
      app,
      resolver,
      initial,
      generation,
      initialContext,
      current?.articleId,
      cable,
    ),
  );
}

class _ComponentDialog extends StatefulWidget {
  const _ComponentDialog(
    this.app,
    this.resolver,
    this.component,
    this.generation,
    this.initialContext,
    this.initialArticleId,
    this.cable,
  );
  final ProjectResolver resolver;
  final CableDraft? cable;
  bool get isCable => cable != null;
  final EditorController app;
  final Component? component;
  final int generation;
  final StructureContext initialContext;
  final String? initialArticleId;
  bool get wasExisting => component != null;
  @override
  State<_ComponentDialog> createState() => _ComponentDialogState();
}

class _ComponentDialogState extends State<_ComponentDialog> {
  CableDraft? get cable => widget.cable;
  bool assignAcross = false;
  bool preparingMark = false;
  late final markSheet = widget.app.sheet;
  late final line = widget.app.selectedGraphics.singleOrNull;
  late ProjectResolver _resolver = widget.resolver;
  EcadProject get _inventory => _resolver.project;
  final _errorKey = GlobalKey();
  late final structure = StructureFieldsController(
    widget.component?.reference?.context ?? widget.initialContext,
  );
  late final manual = {...?widget.component?.reference?.manual};
  late bool structured =
      widget.component == null || widget.component?.reference != null;
  late String? stripId = widget.component?.terminal?.stripId;
  late final fields = {
    for (final e
        in <_Field, String>{
          _Field.designation:
              widget.component?.reference?.localDesignation ??
              widget.component?.terminal?.number ??
              widget.component?.designation ??
              '',
          _Field.descriptionLabel: widget.component?.description ?? '',
          _Field.quantity: decimal(
            widget.component?.quantity.amount ??
                (widget.component == null && !widget.isCable ? '1' : ''),
          ),
          _Field.location: widget.component?.location ?? '',
          _Field.note: widget.component?.note ?? '',
          _Field.widthMmOverride: decimal(
            widget.component?.mountingSizeOverrideMm?.width,
          ),
          _Field.heightMmOverride: decimal(
            widget.component?.mountingSizeOverrideMm?.height,
          ),
          _Field.depthMmOverride: decimal(
            widget.component?.mountingSizeOverrideMm?.depth,
          ),
        }.entries)
      e.key: TextEditingController(text: e.value),
  };
  late String holes = (widget.component?.glandHoles ?? 1).toString();
  late ComponentKind kind =
      widget.isCable
          ? ComponentKind.material
          : widget.component?.kind ?? ComponentKind.physical;
  late QuantityUnit unit =
      widget.isCable
          ? QuantityUnit.metre
          : widget.component?.quantity.unit ?? QuantityUnit.piece;
  late ComponentUsage usage =
      widget.component?.usage ?? ComponentUsage.installed;
  late ProcurementSource source =
      widget.component?.procurement.source ?? ProcurementSource.purchase;
  late String? included = widget.component?.procurement.includedInComponentId;
  late String? articleId = widget.initialArticleId;
  late SymbolFunction? designationClass = widget.component?.designationClass;
  late bool designationProtected =
      widget.component?.designationProtected ?? false;
  String? error;
  String value(_Field key) => fields[key]!.text.trim();
  @override
  void dispose() {
    structure.dispose();
    for (final f in fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    try {
      if (!widget.app.isDocumentCurrent(widget.generation)) {
        throw FormatException(l10n.originalProjectIsNoLongerOpen);
      }
      if (cable != null &&
          !identical(cable!.resolver.project, widget.app.project)) {
        throw FormatException(l10n.cableDraftExpired);
      }
      final current =
          widget.component == null
              ? null
              : widget.app.project.componentById(widget.component!.id);
      if (widget.wasExisting && current == null) {
        throw FormatException(l10n.originalComponentNoLongerExists);
      }
      if (stripId != null && !identical(_inventory, widget.app.project)) {
        throw FormatException(l10n.projectOrSheetChangedSelectTheTerminal);
      }
      if (current != null &&
          (current.designationClass != widget.component?.designationClass ||
              current.designationProtected !=
                  widget.component?.designationProtected)) {
        throw FormatException(l10n.numberingOutdated);
      }
      if (widget.wasExisting &&
          current?.articleId != widget.component?.articleId) {
        throw const EcadException(Msg.articleAssignmentChanged);
      }
      if (kind == ComponentKind.physical && value(_Field.designation).isEmpty) {
        throw FormatException(l10n.enterAPhysicalDeviceDesignation);
      }
      final dimensions =
          kind == ComponentKind.physical
              ? DimensionsMm(
                width: dimension(value(_Field.widthMmOverride)),
                height: dimension(value(_Field.heightMmOverride)),
                depth: dimension(value(_Field.depthMmOverride)),
              )
              : null;
      final component = Component(
        id: widget.component?.id ?? newId('component'),
        properties:
            current?.properties ??
            widget.component?.properties ??
            const PropertyBag.empty(),
        kind: kind,
        designationClass:
            kind == ComponentKind.physical ? designationClass : null,
        designationProtected:
            kind == ComponentKind.physical && designationProtected,
        showReferences: current?.showReferences,
        automaticContactImages: current?.automaticContactImages,
        designation:
            structured || stripId != null
                ? widget.isCable
                    ? null
                    : widget.component?.legacyDesignation
                : optionalText(value(_Field.designation)),
        cable: cable?.value,
        glandHoles:
            kind == ComponentKind.material && unit == QuantityUnit.piece
                ? (int.tryParse(holes.trim(), radix: 10) ?? 0)
                : 1,
        reference:
            structured &&
                    stripId == null &&
                    value(_Field.designation).isNotEmpty
                ? ComponentReference(
                  context: structure.value,
                  manual: manual,
                  localDesignation: value(_Field.designation),
                )
                : null,
        terminal: (current?.terminal ?? widget.component?.terminal)?.copyWith(
          stripId: stripId,
          number: value(_Field.designation),
        ),
        description: value(_Field.descriptionLabel),
        articleId: articleId,
        auxiliaryOnly:
            articleId == null &&
            kind == ComponentKind.physical &&
            (current?.auxiliaryOnly ??
                widget.component?.auxiliaryOnly ??
                false),
        quantity:
            kind == ComponentKind.physical
                ? const Quantity.pieces(1)
                : Quantity.parse(
                  unit,
                  optionalText(value(_Field.quantity).replaceAll(',', '.')),
                ),
        usage: usage,
        procurement: Procurement(
          source: source,
          includedInComponentId:
              source == ProcurementSource.included ? included : null,
        ),
        location: kind == ComponentKind.physical ? value(_Field.location) : '',
        note: value(_Field.note),
        electrical: current?.electrical,
        mountingSizeOverrideMm:
            dimensions?.width == null &&
                    dimensions?.height == null &&
                    dimensions?.depth == null
                ? null
                : dimensions,
      );
      if (assignAcross && line != null && current == null) {
        if (preparingMark) return;
        preparingMark = true;
        try {
          bool stale() =>
              !mounted ||
              !identical(widget.app.project, _inventory) ||
              widget.app.activeSheetId != markSheet.id;
          final index = CableAssignments(_inventory);
          final watch = Stopwatch()..start();
          for (final steps in [
            index.prepare(),
            index.wires.prepare(),
            SheetRouting(markSheet).prepareRoutes(),
          ]) {
            for (final _ in steps) {
              if (watch.elapsedMicroseconds < 4000) continue;
              await Future<void>.delayed(Duration.zero);
              if (stale()) throw FormatException(l10n.cableDraftExpired);
              watch.reset();
            }
          }
          final edit = index.createAcross(component, markSheet.id, line!.id);
          final prepared = await prepareCableEdit(
            _inventory,
            edit.commandsFor(_inventory),
            cancelled: stale,
          );
          if (stale()) throw FormatException(l10n.cableDraftExpired);
          if (widget.app.confirmBlockEdit(
            prepared,
            () => l10n.newCable,
            expectedRevision: edit.baseRevision,
          )) {
            if (mounted) Navigator.pop(context);
          } else if (mounted) {
            _showError(widget.app.status);
          }
        } finally {
          preparingMark = false;
        }
      } else if (current != null && current.articleId != component.articleId) {
        final article =
            articleId == null
                ? null
                : widget.app.project.articleById(articleId!);
        if (articleId != null && article == null) {
          throw const EcadException(Msg.articleAssignmentChanged);
        }
        final committed = await assignArticle(
          context,
          widget.app,
          article,
          component: current,
          draft: component,
        );
        if (mounted && committed) Navigator.pop(context);
      } else if (widget.app.saveComponent(component)) {
        Navigator.pop(context);
      } else {
        _showError(widget.app.status);
      }
    } catch (e) {
      if (mounted) _showError(errorText(e));
    }
  }

  void _showError(String message) {
    setState(() => error = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_errorKey.currentContext case final target?) {
        Scrollable.ensureVisible(target, alignment: 1);
      }
    });
  }

  Future<void> _editStrip([TerminalStrip? strip]) async {
    if (!identical(_inventory, widget.app.project)) {
      _showError(l10n.projectOrSheetChangedSelectTheTerminal);
      return;
    }
    final id = await editTerminalStrip(context, widget.app, strip: strip);
    if (!mounted || id == null) return;
    final updated = widget.app.resolver;
    if (updated.project.terminalStripById(id) == null) {
      _showError(l10n.projectOrSheetChangedSelectTheTerminal);
      return;
    }
    setState(() {
      _resolver = updated;
      stripId = id;
    });
  }

  Iterable<Widget> _dimensionFields() sync* {
    final id = articleId;
    final size = id == null ? null : _inventory.articleById(id)?.dimensionsMm;
    yield _dimensionField(_Field.widthMmOverride, size?.width);
    yield _dimensionField(_Field.heightMmOverride, size?.height);
    yield _dimensionField(_Field.depthMmOverride, size?.depth);
  }

  Widget _dimensionField(_Field name, double? inherited) {
    final controller = fields[name]!;
    return ListenableBuilder(
      listenable: controller,
      builder:
          (_, _) => TextField(
            key: ValueKey(name.name),
            controller: controller,
            decoration: InputDecoration(
              labelText: name.label,
              helperText:
                  inherited == null
                      ? null
                      : l10n.fromArticleMm(decimal(inherited)),
              suffixIcon:
                  controller.text.isEmpty
                      ? null
                      : IconButton(
                        tooltip: l10n.removeDimensionOverride,
                        onPressed: controller.clear,
                        icon: const Icon(Icons.restore),
                      ),
            ),
          ),
    );
  }

  @override
  Widget build(BuildContext context) => editorDialog(
    context,
    title:
        widget.isCable
            ? widget.wasExisting
                ? l10n.editCable
                : l10n.newCable
            : l10n.componentMaterial,
    error: error,
    errorKey: _errorKey,
    save: save,
    children: [
      if (!widget.isCable)
        DropdownButtonFormField<ComponentKind>(
          itemHeight: null,
          initialValue: kind,
          decoration: InputDecoration(labelText: l10n.kind),
          items: [
            DropdownMenuItem(
              value: ComponentKind.physical,
              child: Text(l10n.physicalDevice1Pc),
            ),
            DropdownMenuItem(
              value: ComponentKind.material,
              child: Text(l10n.materialQuantityLength),
            ),
          ],
          onChanged:
              widget.component?.electrical != null
                  ? null
                  : (v) => setState(() {
                    kind = v!;
                    articleId = null;
                  }),
        ),
      if (stripId != null) ...[
        DropdownButtonFormField<String>(
          itemHeight: null,
          key: ValueKey('strip-$stripId'),
          initialValue: stripId,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.terminalStripLabel),
          items: [
            for (final strip in _inventory.terminalStrips)
              DropdownMenuItem(
                value: strip.id,
                child: Text(_resolver.addresses.stripLabel(strip)),
              ),
          ],
          onChanged: (v) => setState(() => stripId = v),
        ),
        TextButton(
          onPressed: () => _editStrip(),
          child: Text(l10n.newTerminalStrip),
        ),
        TextButton(
          onPressed: () => _editStrip(_inventory.terminalStripById(stripId!)!),
          child: Text(l10n.editTerminalStripDesignation),
        ),
      ] else if (structured)
        StructureFields(
          controller: structure,
          manual: manual,
          onManualChanged:
              (aspect, on) => setState(() {
                if (on) {
                  manual.add(aspect);
                } else {
                  manual.remove(aspect);
                }
              }),
        )
      else
        TextButton(
          onPressed: () => setState(() => structured = true),
          child: Text(l10n.convertToStructuredDesignation),
        ),
      formField(
        widget.isCable
            ? l10n.cableDesignation
            : stripId == null
            ? l10n.designation
            : l10n.terminalNumber,
        fields[_Field.designation]!,
      ),
      ListenableBuilder(
        listenable: Listenable.merge([structure, fields[_Field.designation]!]),
        builder:
            (_, _) => Text(
              stripId != null
                  ? '${_resolver.addresses.stripLabel(_inventory.terminalStripById(stripId!)!)}:${value(_Field.designation)}'
                  : structured
                  ? ComponentReference(
                    context: structure.value,
                    localDesignation: value(_Field.designation),
                  ).full
                  : value(_Field.designation),
              key: const ValueKey('full-designation-preview'),
            ),
      ),
      if (kind == ComponentKind.physical && stripId == null) ...[
        CheckboxListTile(
          key: const ValueKey('designation-protected'),
          value: designationProtected,
          title: Text(l10n.designationProtected),
          onChanged: (v) => setState(() => designationProtected = v!),
        ),
        DropdownButtonFormField<String>(
          key: const ValueKey('designation-class'),
          isExpanded: true,
          initialValue: designationClass?.name ?? '',
          decoration: InputDecoration(labelText: l10n.designationClass),
          items: [
            DropdownMenuItem(
              value: '',
              child: Text(l10n.designationClassUnset),
            ),
            for (final item in DesignationProfile.classes)
              DropdownMenuItem(
                value: item.name,
                child: Text(item.text.render()),
              ),
          ],
          onChanged:
              (v) =>
                  designationClass =
                      v == null || v.isEmpty
                          ? null
                          : SymbolFunction.values.byName(v),
        ),
      ],
      formField(l10n.descriptionLabel, fields[_Field.descriptionLabel]!),
      DropdownButtonFormField<String>(
        itemHeight: null,
        key: ValueKey('article-$articleId-$kind'),
        initialValue: articleId ?? '',
        isExpanded: true,
        decoration: InputDecoration(labelText: l10n.articleLabel),
        items: [
          DropdownMenuItem(value: '', child: Text(l10n.unassignedArticle)),
          for (final a in _inventory.articles.where(
            (a) =>
                kind == ComponentKind.physical
                    ? a.unit == QuantityUnit.piece
                    : !widget.wasExisting && !widget.isCable || a.unit == unit,
          ))
            DropdownMenuItem(
              value: a.id,
              child: Text(
                '${a.name} · ${a.partNumber ?? l10n.noCode}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged:
            (v) => setState(() {
              articleId = optionalText(v!);
              if (articleId != null) {
                unit = _inventory.articleById(articleId!)!.unit;
              }
            }),
      ),
      if (kind == ComponentKind.material) ...[
        formField(
          widget.isCable ? l10n.cableLength : l10n.quantity,
          fields[_Field.quantity]!,
          hint: l10n.emptyQuantityHint,
        ),
        if (!widget.isCable)
          DropdownButtonFormField<QuantityUnit>(
            itemHeight: null,
            key: ValueKey(unit),
            initialValue: unit,
            decoration: InputDecoration(labelText: l10n.unit),
            items: [
              for (final u in QuantityUnit.values)
                DropdownMenuItem(value: u, child: Text(unitLabel(u))),
            ],
            onChanged:
                articleId != null ? null : (v) => setState(() => unit = v!),
          ),
      ],
      if (kind == ComponentKind.material &&
          unit == QuantityUnit.piece &&
          usage == ComponentUsage.installed)
        TextFormField(
          initialValue: holes,
          decoration: InputDecoration(labelText: l10n.cableGlandHoles),
          keyboardType: TextInputType.number,
          onChanged: (value) => holes = value,
        ),
      if (cable case final draft?) CableFields(draft),
      if (widget.isCable &&
          !widget.wasExisting &&
          line?.geometry?.shape == DrawingShape.line &&
          line?.lineEnds == null &&
          line?.cableId == null &&
          !markSheet.locked)
        CheckboxListTile(
          value: assignAcross,
          title: Text(l10n.cableMark),
          onChanged: (v) => setState(() => assignAcross = v ?? false),
        ),
      if (!widget.isCable)
        DropdownButtonFormField<ComponentUsage>(
          itemHeight: null,
          initialValue: usage,
          decoration: InputDecoration(labelText: l10n.usage),
          items: [
            DropdownMenuItem(
              value: ComponentUsage.installed,
              child: Text(l10n.installed),
            ),
            DropdownMenuItem(
              value: ComponentUsage.spare,
              child: Text(l10n.spare),
            ),
          ],
          onChanged: (v) => setState(() => usage = v!),
        ),
      DropdownButtonFormField<ProcurementSource>(
        itemHeight: null,
        initialValue: source,
        decoration: InputDecoration(labelText: l10n.availability),
        items: [
          DropdownMenuItem(
            value: ProcurementSource.purchase,
            child: Text(l10n.toPurchase),
          ),
          DropdownMenuItem(
            value: ProcurementSource.available,
            child: Text(l10n.available),
          ),
          DropdownMenuItem(
            value: ProcurementSource.included,
            child: Text(l10n.partOfAnotherComponent),
          ),
        ],
        onChanged: (v) => setState(() => source = v!),
      ),
      if (source == ProcurementSource.included)
        DropdownButtonFormField<String>(
          itemHeight: null,
          initialValue: included,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.includedInComponent),
          items: [
            for (final c in _inventory.components.where(
              (c) => c.id != widget.component?.id,
            ))
              DropdownMenuItem(
                value: c.id,
                child: Text(
                  c.cable != null
                      ? l10n.cableName(_resolver.fullDesignation(c))
                      : _resolver.fullDesignation(c).isEmpty
                      ? c.description
                      : _resolver.fullDesignation(c),
                ),
              ),
          ],
          onChanged: (v) => included = v,
        ),
      if (kind == ComponentKind.physical) ...[
        formField(l10n.location, fields[_Field.location]!),
        ..._dimensionFields(),
      ],
      formField(l10n.note, fields[_Field.note]!),
      if (!widget.isCable)
        Text(l10n.allOccurrencesShareTheDesignationAndArticle),
    ],
  );
}

Widget formField(
  String label,
  TextEditingController controller, {
  String? hint,
  ValueChanged<String>? onChanged,
}) => TextField(
  onChanged: onChanged,
  controller: controller,
  cursorOpacityAnimates: false,
  decoration: InputDecoration(labelText: label, hintText: hint),
);
Widget editorDialog(
  BuildContext context, {
  required String title,
  required List<Widget> children,
  String? error,
  Key? errorKey,
  required VoidCallback? save,
  String? saveLabel,
  Widget? secondaryAction,
}) => AlertDialog(
  title: Text(title),
  content: SizedBox(
    width: 540,
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final child in children)
            Padding(padding: const EdgeInsets.only(bottom: 14), child: child),
          if (error != null)
            Text(
              error,
              key: errorKey,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
  ),
  actions: [
    if (secondaryAction != null) secondaryAction,
    TextButton(
      onPressed: () => Navigator.pop(context),
      child: Text(l10n.cancel),
    ),
    FilledButton(onPressed: save, child: Text(saveLabel ?? l10n.save)),
  ],
);
