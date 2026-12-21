import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import 'device_numbering.dart';
import 'property_search.dart';
import 'sheet_types.dart';
import 'occurrence_dialog.dart';
import 'structure_fields.dart';
import 'structure_tree.dart';
import 'terminal_editor.dart';

String unitLabel(QuantityUnit unit) =>
    unit == QuantityUnit.piece ? l10n.pieces : 'm';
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

class InventoryPanel extends StatefulWidget {
  const InventoryPanel({super.key, required this.app, this.articles = false});
  final EditorController app;
  final bool articles;
  @override
  State<InventoryPanel> createState() => _InventoryPanelState();
}

class _InventoryPanelState extends State<InventoryPanel> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final bom = app.bom;
    bool matches(String text) =>
        foldForSearch(text).contains(foldForSearch(query));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: TextField(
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
              if (!widget.articles)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: OutlinedButton.icon(
                    onPressed: () => showDeviceNumbering(context, app),
                    icon: const Icon(Icons.format_list_numbered, size: 16),
                    label: Text(l10n.renumberDevices),
                  ),
                ),
              if (!widget.articles)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: OutlinedButton.icon(
                    onPressed: () => showPropertySearch(context, app),
                    icon: const Icon(Icons.search, size: 16),
                    label: Text(l10n.findProperties),
                  ),
                ),
              ...(widget.articles
                  ? [
                    for (final article in app.project.articles.where(
                      (a) => matches(
                        '${a.name} ${a.manufacturer} ${a.partNumber}',
                      ),
                    ))
                      ListTile(
                        dense: true,
                        title: Text(article.name),
                        subtitle: Text(
                          '${article.manufacturer ?? l10n.manufacturerUnspecified} · ${article.partNumber ?? l10n.codeUnspecified} · ${unitLabel(article.unit)}',
                        ),
                        onTap:
                            () => editArticle(context, app, article: article),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'copy') {
                              editArticle(
                                context,
                                app,
                                article: article.copyWith(
                                  id: newId('article'),
                                  name: l10n.articleCopy(article.name),
                                ),
                              );
                            }
                            if (v == 'assign') {
                              assignArticle(context, app, article);
                            }
                            if (v == 'delete') {
                              if (app.project.components.any(
                                (c) => c.articleId == article.id,
                              )) {
                                app.reportLocalized(
                                  () =>
                                      l10n.articleAssignedToAComponentUnassignBefore,
                                );
                                return;
                              }
                              app.executeEdit([
                                DeleteArticle(article.id),
                              ], () => l10n.articleRemoved);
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
                      ),
                    if (app.project.articles.isEmpty)
                      Padding(
                        padding: EdgeInsets.all(16),
                        child: Text(
                          l10n.articlesFormAProductCatalogueAssignThem,
                        ),
                      ),
                  ]
                  : [
                    StructureTree<ComponentRow>(
                      items:
                          bom.components
                              .where(
                                (r) => matches(
                                  '${app.resolver.fullDesignation(r.component)} ${r.component.description} ${r.article?.name ?? ''}',
                                ),
                              )
                              .toList(),
                      contextFor: (r) => app.resolver.contextFor(r.component),
                      compare: (a, b) {
                        final left = app.resolver.fullDesignation(a.component),
                            right = app.resolver.fullDesignation(b.component);
                        final n = naturalCompare(left, right);
                        return n != 0
                            ? n
                            : left != right
                            ? left.compareTo(right)
                            : a.component.id.compareTo(b.component.id);
                      },
                      onRename:
                          (aspect, path) => renameStructureBranchDialog(
                            context,
                            app,
                            aspect,
                            path,
                          ),
                      leaf:
                          (row) => ExpansionTile(
                            key: PageStorageKey(
                              '${app.documentSessionId}-${row.component.id}',
                            ),
                            dense: true,
                            title: ListTile(
                              dense: true,
                              title: Text(
                                app.resolver
                                        .fullDesignation(row.component)
                                        .isEmpty
                                    ? row.article?.name ??
                                        l10n.undesignatedMaterial
                                    : app.resolver.fullDesignation(
                                      row.component,
                                    ),
                              ),
                              subtitle: Text(
                                row.component.auxiliaryOnly
                                    ? l10n.auxiliaryFunction
                                    : '${row.article?.name ?? l10n.missingArticle}\n${decimal(row.component.quantity.amount ?? l10n.unspecifiedLabel)} ${unitLabel(row.component.quantity.unit)} · ${row.component.usage == ComponentUsage.spare ? l10n.spareUsage : l10n.installedUsage} · ${row.hasRepresentation ? l10n.occurrences(row.occurrences.length) : l10n.noOccurrencesLabel}${row.article != null && (row.article!.manufacturer == null || row.article!.partNumber == null) ? l10n.incompleteArticle : ''}',
                              ),
                              onTap:
                                  () => editComponent(
                                    context,
                                    app,
                                    component: row.component,
                                  ),
                              trailing: PopupMenuButton<String>(
                                onSelected: (v) {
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
                                  if (v == 'copy') {
                                    final copy = app
                                        .duplicateInventoryComponent(
                                          row.component,
                                        );
                                    if (copy == null) return;
                                    editComponent(
                                      context,
                                      app,
                                      component: copy,
                                    );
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
                                    app.executeEdit([
                                      DeleteComponent(row.component.id),
                                    ], () => l10n.componentRemoved);
                                  }
                                  if (v.startsWith('goto:')) {
                                    final id = v.substring(5);
                                    app.setSheet(id);
                                  }
                                },
                                itemBuilder:
                                    (_) => [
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
                                          child: Text(
                                            l10n.placeInMountingLayout,
                                          ),
                                        ),
                                      ],
                                      for (final id in {
                                        ...row.occurrences.map(
                                          (o) => o.sheetId,
                                        ),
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
                                          l10n.newPhysicalComponentBasedOnThis,
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text(l10n.deleteUnusedComponent),
                                      ),
                                    ],
                              ),
                            ),
                            children: [
                              for (final occurrence in row.occurrences)
                                ListTile(
                                  dense: true,
                                  title: Text(
                                    fullPageDesignation(
                                      app.project.sheetById(
                                        occurrence.sheetId,
                                      )!,
                                    ),
                                  ),
                                  subtitle: Text(
                                    app.project
                                        .sheetById(occurrence.sheetId)!
                                        .name,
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
                        child: Text(
                          l10n.createAPhysicalDeviceOrMaterialSymbols,
                        ),
                      ),
                  ]),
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
  String? error;
  String value(_Field key) => fields[key]!.text.trim();
  @override
  void dispose() {
    for (final f in fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  void save() {
    try {
      if (value(_Field.articleName).isEmpty) {
        throw FormatException(l10n.enterArticleName);
      }
      if (!widget.app.isDocumentCurrent(widget.generation)) {
        throw FormatException(l10n.originalProjectIsNoLongerOpen);
      }
      if (widget.wasExisting &&
          widget.app.project.articleById(widget.article!.id) == null) {
        throw FormatException(l10n.originalArticleNoLongerExists);
      }
      final article = Article(
        id: widget.article?.id ?? newId('article'),
        name: value(_Field.articleName),
        unit: unit,
        manufacturer: optionalText(value(_Field.manufacturerLabel)),
        partNumber: optionalText(value(_Field.partNumber)),
        specification: value(_Field.specification),
        dimensionsMm: DimensionsMm(
          width: dimension(value(_Field.widthMm)),
          height: dimension(value(_Field.heightMm)),
          depth: dimension(value(_Field.depthMm)),
        ),
        note: value(_Field.note),
        sourceUrl: optionalText(value(_Field.sourceUrl)),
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
        decoration: InputDecoration(labelText: l10n.unit),
        items: [
          for (final u in QuantityUnit.values)
            DropdownMenuItem(value: u, child: Text(unitLabel(u))),
        ],
        onChanged: (v) => setState(() => unit = v!),
      ),
      Text(l10n.blankDimensionsRemainUnknownChangesAffectAll),
    ],
  );
}

Future<void> editComponent(
  BuildContext context,
  EditorController app, {
  Component? component,
}) {
  final initialContext =
      component == null ? app.sheet.structure : const StructureContext.empty();
  final wasExisting =
      component != null && app.project.componentById(component.id) != null;
  return showDocumentEditorDialog(
    context,
    app,
    (generation) => _ComponentDialog(
      app,
      component,
      generation,
      initialContext,
      wasExisting,
    ),
  );
}

class _ComponentDialog extends StatefulWidget {
  const _ComponentDialog(
    this.app,
    this.component,
    this.generation,
    this.initialContext,
    this.wasExisting,
  );
  final EditorController app;
  final Component? component;
  final int generation;
  final StructureContext initialContext;
  final bool wasExisting;
  @override
  State<_ComponentDialog> createState() => _ComponentDialogState();
}

class _ComponentDialogState extends State<_ComponentDialog> {
  late final structure = StructureFieldsController(
    widget.component?.reference?.context ?? widget.initialContext,
  );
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
                (widget.component == null ? '1' : ''),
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
  late ComponentKind kind = widget.component?.kind ?? ComponentKind.physical;
  late QuantityUnit unit =
      widget.component?.quantity.unit ?? QuantityUnit.piece;
  late ComponentUsage usage =
      widget.component?.usage ?? ComponentUsage.installed;
  late ProcurementSource source =
      widget.component?.procurement.source ?? ProcurementSource.purchase;
  late String? included = widget.component?.procurement.includedInComponentId;
  late String? articleId = widget.component?.articleId;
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

  void save() {
    try {
      if (!widget.app.isDocumentCurrent(widget.generation)) {
        throw FormatException(l10n.originalProjectIsNoLongerOpen);
      }
      final current =
          widget.component == null
              ? null
              : widget.app.project.componentById(widget.component!.id);
      if (widget.wasExisting && current == null) {
        throw FormatException(l10n.originalComponentNoLongerExists);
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
        kind: kind,
        designation:
            structured || stripId != null
                ? widget.component?.legacyDesignation
                : optionalText(value(_Field.designation)),
        reference:
            structured &&
                    stripId == null &&
                    value(_Field.designation).isNotEmpty
                ? ComponentReference(
                  context: structure.value,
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
      if (widget.app.saveComponent(component)) {
        Navigator.pop(context);
      } else {
        setState(() => error = widget.app.status);
      }
    } catch (e) {
      setState(() => error = errorText(e));
    }
  }

  Iterable<Widget> _dimensionFields() sync* {
    final id = articleId;
    final size =
        id == null ? null : widget.app.project.articleById(id)?.dimensionsMm;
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
    title: l10n.componentMaterial,
    error: error,
    save: save,
    children: [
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
            for (final strip in widget.app.project.terminalStrips)
              DropdownMenuItem(
                value: strip.id,
                child: Text(strip.reference.full),
              ),
          ],
          onChanged: (v) => setState(() => stripId = v),
        ),
        TextButton(
          onPressed: () async {
            final id = await editTerminalStrip(context, widget.app);
            if (mounted && id != null) setState(() => stripId = id);
          },
          child: Text(l10n.newTerminalStrip),
        ),
        TextButton(
          onPressed: () async {
            await editTerminalStrip(
              context,
              widget.app,
              strip: widget.app.project.terminalStripById(stripId!),
            );
            if (mounted) setState(() {});
          },
          child: Text(l10n.editTerminalStripDesignation),
        ),
      ] else if (structured)
        StructureFields(controller: structure)
      else
        TextButton(
          onPressed: () => setState(() => structured = true),
          child: Text(l10n.convertToStructuredDesignation),
        ),
      formField(
        stripId == null ? l10n.designation : l10n.terminalNumber,
        fields[_Field.designation]!,
      ),
      ListenableBuilder(
        listenable: Listenable.merge([structure, fields[_Field.designation]!]),
        builder:
            (_, _) => Text(
              stripId != null
                  ? '${widget.app.project.terminalStripById(stripId!)?.reference.full}:${value(_Field.designation)}'
                  : structured
                  ? ComponentReference(
                    context: structure.value,
                    localDesignation: value(_Field.designation),
                  ).full
                  : value(_Field.designation),
              key: const ValueKey('full-designation-preview'),
            ),
      ),
      formField(l10n.descriptionLabel, fields[_Field.descriptionLabel]!),
      DropdownButtonFormField<String>(
        itemHeight: null,
        key: ValueKey('article-$articleId-$kind'),
        initialValue: articleId ?? '',
        isExpanded: true,
        decoration: InputDecoration(labelText: l10n.articleLabel),
        items: [
          DropdownMenuItem(value: '', child: Text(l10n.unassignedArticle)),
          for (final a in widget.app.project.articles.where(
            (a) =>
                kind == ComponentKind.material || a.unit == QuantityUnit.piece,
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
                unit = widget.app.project.articleById(articleId!)!.unit;
              }
            }),
      ),
      if (kind == ComponentKind.material) ...[
        formField(
          l10n.quantity,
          fields[_Field.quantity]!,
          hint: l10n.emptyQuantityHint,
        ),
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
            for (final c in widget.app.project.components.where(
              (c) => c.id != widget.component?.id,
            ))
              DropdownMenuItem(
                value: c.id,
                child: Text(
                  widget.app.resolver.fullDesignation(c).isEmpty
                      ? c.description
                      : widget.app.resolver.fullDesignation(c),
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
  required VoidCallback save,
  String? saveLabel,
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
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
  ),
  actions: [
    TextButton(
      onPressed: () => Navigator.pop(context),
      child: Text(l10n.cancel),
    ),
    FilledButton(onPressed: save, child: Text(saveLabel ?? l10n.save)),
  ],
);

Future<void> assignArticle(
  BuildContext context,
  EditorController app,
  Article article,
) async {
  final generation = app.documentGeneration;
  String? id;
  String? error;
  await showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: l10n.assign(article.name),
                children: [
                  DropdownButtonFormField<String>(
                    itemHeight: null,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.component),
                    items: [
                      for (final c in app.project.components.where(
                        (c) => c.quantity.unit == article.unit,
                      ))
                        DropdownMenuItem(
                          value: c.id,
                          child: Text(
                            app.resolver.fullDesignation(c).isEmpty
                                ? c.description
                                : app.resolver.fullDesignation(c),
                          ),
                        ),
                    ],
                    onChanged: (v) => id = v,
                  ),
                ],
                error: error,
                save: () {
                  if (!app.isDocumentCurrent(generation)) {
                    refresh(() => error = l10n.originalProjectIsNoLongerOpen);
                    return;
                  }
                  final component = app.project.componentById(id ?? '');
                  if (component == null ||
                      app.project.articleById(article.id) == null) {
                    refresh(
                      () => error = l10n.chooseAnExistingComponentAndArticle,
                    );
                    return;
                  }
                  if (app.saveComponent(
                    component.copyWith(articleId: article.id),
                  )) {
                    Navigator.pop(ctx);
                  } else {
                    refresh(() => error = app.status);
                  }
                },
              ),
        ),
  );
}
