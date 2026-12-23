import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../services/mounting_annotations.dart';
import '../services/document_layout.dart';
import 'inventory.dart';
import 'dialog_section.dart';
import 'structure_fields.dart';
import 'structure_areas.dart';
import 'frame_settings.dart';
import 'report_template_editor.dart';
import 'frame_settings_draft.dart';

export 'continuation_editor.dart' show editContinuation;

enum _Field {
  sheetName,
  sheetNumber,
  documentCode,
  reportTitle,
  reportNote,
  surfaceWidthMm,
  surfaceHeightMm,
  scale1,
  originXMm,
  originYMm,
  viewportX,
  viewportY,
  viewportWidth,
  viewportHeight;

  String get label => switch (this) {
    _Field.sheetName => l10n.sheetName,
    _Field.sheetNumber => l10n.sheetNumber,
    _Field.documentCode => l10n.documentCode,
    _Field.reportTitle => l10n.reportTitle,
    _Field.reportNote => l10n.reportNote,
    _Field.surfaceWidthMm => l10n.surfaceWidthMm,
    _Field.surfaceHeightMm => l10n.surfaceHeightMm,
    _Field.scale1 => l10n.scale1,
    _Field.originXMm => l10n.originXMm,
    _Field.originYMm => l10n.originYMm,
    _Field.viewportX => l10n.viewportX,
    _Field.viewportY => l10n.viewportY,
    _Field.viewportWidth => l10n.viewportWidth,
    _Field.viewportHeight => l10n.viewportHeight,
  };
}

enum SheetSettingsSection { structure, areas, adopt, paper, report, template }

Future<void> editSheetSettings(
  BuildContext context,
  EditorController app, {
  SheetSettingsSection? section,
}) async {
  final target = section == null ? null : revealDialogSection();
  Key? anchor(SheetSettingsSection part) => part == section ? target : null;
  final sheet = app.sheet;
  final generation = app.documentGeneration;
  final guard = FrameEditGuard(app, sheetId: sheet.id);
  final frames = FrameSettingsDraft(app.project, sheetId: sheet.id);
  final structure = StructureFieldsController(sheet.structure);
  var areas = sheet.structureAreas;
  final fields = {
    for (final e
        in {
          _Field.sheetName: sheet.name,
          _Field.sheetNumber: sheet.number,
          _Field.documentCode: sheet.documentCode,
          _Field.reportTitle: sheet.report?.title ?? '',
          _Field.reportNote: sheet.report?.note ?? '',
        }.entries)
      e.key: TextEditingController(text: e.value),
  };
  var nameEdited = false;
  var report = sheet.report ?? const BomTableSpec(kind: BomReportKind.articles);
  var paper = sheet.paperSizeMm;
  Sheet proposedSheet(Sheet current) => current.copyWith(
    structure: structure.value,
    structureAreas: areas,
    documentCode: fields[_Field.documentCode]!.text.trim(),
    name: nameEdited ? fields[_Field.sheetName]!.text.trim() : null,
    number: fields[_Field.sheetNumber]!.text.trim(),
    paperSizeMm: paper,
    report:
        sheet.type == SheetType.billOfMaterials
            ? report.copyWith(
              title: fields[_Field.reportTitle]!.text.trim(),
              note: fields[_Field.reportNote]!.text.trim(),
            )
            : null,
  );
  EcadProject proposedProject() {
    final project = frames.project;
    return project.copyWith(
      pages: [
        for (final page in project.pages)
          page.id == sheet.id ? proposedSheet(page) : page,
      ],
    );
  }

  String? error;
  var preparing = false;
  Future<void> save(
    BuildContext ctx,
    StateSetter refresh, [
    ApplyStructureSuggestions? adoption,
  ]) async {
    if (!guard.current ||
        !app.isDocumentCurrent(generation) ||
        app.project.sheetById(sheet.id) == null) {
      refresh(() => error = FrameEditGuard.staleMessage);
      return;
    }
    final commands = <EcadCommand>[
      UpdateSheet(proposedSheet(app.project.sheetById(sheet.id)!)),
      ...frames.commands(),
      if (adoption != null) adoption,
    ];
    if (sheet.report != null) {
      try {
        final draft = proposedProject();
        if (needsReportBatches(draft)) {
          refresh(() => preparing = true);
        }
        await prepareEditedReport(draft, draft.sheetById(sheet.id)!);
      } on Exception catch (e) {
        if (ctx.mounted) {
          refresh(() {
            preparing = false;
            error = errorText(e);
          });
        }
        return;
      }
      if (!ctx.mounted || ModalRoute.of(ctx)?.isCurrent != true) {
        return;
      }
      preparing = false;
      if (!guard.current || !app.isDocumentCurrent(generation)) {
        refresh(() => error = FrameEditGuard.staleMessage);
        return;
      }
    }
    if (app.executeEdit(
      commands,
      () => l10n.sheetPropertiesSaved,
      expectedRevision: guard.project.revision,
    )) {
      Navigator.pop(ctx);
    } else {
      refresh(() => error = app.status);
    }
  }

  await showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: l10n.sheetProperties,
                error: error,
                children:
                    preparing
                        ? [const LinearProgressIndicator()]
                        : [
                          formField(
                            l10n.sheetName,
                            fields[_Field.sheetName]!,
                            onChanged: (_) => nameEdited = true,
                          ),
                          formField(
                            l10n.sheetNumber,
                            fields[_Field.sheetNumber]!,
                          ),
                          StructureFields(
                            key: anchor(SheetSettingsSection.structure),
                            controller: structure,
                          ),
                          formField(
                            l10n.documentCode,
                            fields[_Field.documentCode]!,
                          ),
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              structure,
                              ...fields.values,
                            ]),
                            builder:
                                (_, _) => Text(
                                  fullPageDesignation(
                                    sheet.copyWith(
                                      structure: structure.value,
                                      documentCode:
                                          fields[_Field.documentCode]!.text
                                              .trim(),
                                      number:
                                          fields[_Field.sheetNumber]!.text
                                              .trim(),
                                    ),
                                  ),
                                ),
                          ),
                          Text(
                            l10n.changingSheetStructureKeepsExistingPhysicalDevice,
                          ),
                          if (app.project.analyses(sheet)) ...[
                            Text(
                              l10n.structureAreas,
                              key: anchor(SheetSettingsSection.areas),
                              style: Theme.of(ctx).textTheme.titleMedium,
                            ),
                            StructureAreaEditor(
                              sheet,
                              areas,
                              (list) => refresh(() => areas = list),
                            ),
                            OutlinedButton(
                              key: anchor(SheetSettingsSection.adopt),
                              onPressed: () async {
                                final command = await confirmStructure(
                                  ctx,
                                  guard.project,
                                  proposedSheet(sheet),
                                );
                                if (ctx.mounted && command != null) {
                                  await save(ctx, refresh, command);
                                }
                              },
                              child: Text(l10n.adoptStructure),
                            ),
                          ],
                          DropdownButtonFormField<String>(
                            key: anchor(SheetSettingsSection.paper),
                            itemHeight: null,
                            initialValue:
                                paper.width == SizeMm.a4Landscape.width
                                    ? 'a4'
                                    : 'a3',
                            decoration: InputDecoration(labelText: l10n.paper),
                            items: [
                              DropdownMenuItem(
                                value: 'a3',
                                child: Text(l10n.a3Landscape),
                              ),
                              DropdownMenuItem(
                                value: 'a4',
                                child: Text(l10n.a4Landscape),
                              ),
                            ],
                            onChanged:
                                (v) =>
                                    paper =
                                        v == 'a3'
                                            ? SizeMm.a3Landscape
                                            : SizeMm.a4Landscape,
                          ),
                          TextButton.icon(
                            icon: const Icon(Icons.border_outer),
                            label: Text(l10n.sheetFrameAndFieldsLabel),
                            onPressed: () async {
                              if (!guard.current) {
                                refresh(
                                  () => error = FrameEditGuard.staleMessage,
                                );
                                return;
                              }
                              final staged = FrameSettingsDraft(
                                proposedProject(),
                                sheetId: sheet.id,
                              );
                              final edited = await editFrameSettings(
                                ctx,
                                app,
                                sheetId: sheet.id,
                                draft: staged,
                                guard: guard,
                              );
                              if (!ctx.mounted || edited == null) return;
                              refresh(() {
                                frames.templates
                                  ..clear()
                                  ..addAll(edited.templates);
                                frames.choice = edited.choice;
                                frames.fields
                                  ..clear()
                                  ..addAll(edited.fields);
                              });
                            },
                          ),
                          if (sheet.type == SheetType.billOfMaterials) ...[
                            DropdownButtonFormField<BomReportKind>(
                              key: anchor(SheetSettingsSection.report),
                              itemHeight: null,
                              isExpanded: true,
                              initialValue: report.kind,
                              decoration: InputDecoration(
                                labelText: l10n.reportContent,
                              ),
                              items: [
                                DropdownMenuItem(
                                  value: BomReportKind.articles,
                                  child: Text(l10n.billOfMaterialsByArticle),
                                ),
                                DropdownMenuItem(
                                  value: BomReportKind.components,
                                  child: Text(l10n.componentAndOccurrenceList),
                                ),
                                DropdownMenuItem(
                                  value: BomReportKind.breakdown,
                                  child: Text(l10n.partsBreakdown),
                                ),
                                DropdownMenuItem(
                                  value: BomReportKind.purchase,
                                  child: Text(l10n.purchaseReport),
                                ),
                                for (final kind in BomReportKind.wiringReports)
                                  DropdownMenuItem(
                                    value: kind,
                                    child: Text(
                                      reportKindTitle(kind, Languages.current),
                                    ),
                                  ),
                              ],
                              onChanged:
                                  (v) => refresh(() {
                                    report = report.copyWith(kind: v!);
                                  }),
                            ),
                            if (report.kind == BomReportKind.purchase)
                              CheckboxListTile(
                                value: report.showPrices,
                                title: Text(l10n.showPurchasePrices),
                                subtitle: Text(l10n.purchasePriceHint),
                                onChanged:
                                    (v) => refresh(
                                      () =>
                                          report = report.copyWith(
                                            showPrices: v!,
                                          ),
                                    ),
                              ),
                            OutlinedButton.icon(
                              key: anchor(SheetSettingsSection.template),
                              onPressed: () async {
                                final draft = proposedProject();
                                final result = await showDialog<BomTableSpec>(
                                  context: ctx,
                                  builder:
                                      (_) => ReportTemplateEditor(
                                        project: draft,
                                        sheetId: sheet.id,
                                        spec:
                                            draft.sheetById(sheet.id)!.report!,
                                      ),
                                );
                                if (ctx.mounted && result != null) {
                                  refresh(() => report = result);
                                }
                              },
                              icon: const Icon(Icons.view_column_outlined),
                              label: Text(l10n.reportTemplateEdit),
                            ),
                            formField(
                              l10n.reportTitle,
                              fields[_Field.reportTitle]!,
                            ),
                            formField(
                              l10n.reportNote,
                              fields[_Field.reportNote]!,
                            ),
                          ],
                        ],
                save: preparing ? null : () => save(ctx, refresh),
              ),
        ),
  );
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    structure.dispose();
    for (final f in fields.values) {
      f.dispose();
    }
  });
}

Future<void> editMountingView(
  BuildContext context,
  EditorController app,
) async {
  final sheet = app.sheet;
  final guard = FrameEditGuard(app, sheetId: sheet.id);
  final view = app.sheet.mountingView;
  final content = defaultMountingViewport(app.project, sheet);
  String? layoutId = view?.layoutId;
  final fields = {
    for (final e
        in {
          _Field.surfaceWidthMm: decimal(app.activeLayout?.widthMm),
          _Field.surfaceHeightMm: decimal(app.activeLayout?.heightMm),
          _Field.scale1: decimal(view?.scaleDenominator ?? 5),
          _Field.originXMm: decimal(view?.originMm.x ?? 0),
          _Field.originYMm: decimal(view?.originMm.y ?? 0),
          _Field.viewportX: decimal(view?.viewport.x ?? content.x),
          _Field.viewportY: decimal(view?.viewport.y ?? content.y),
          _Field.viewportWidth: decimal(view?.viewport.width ?? content.width),
          _Field.viewportHeight: decimal(
            view?.viewport.height ?? content.height,
          ),
        }.entries)
      e.key: TextEditingController(text: e.value),
  };
  var projection = view?.projection ?? MountingProjection.front;
  var showMeasures = view?.showMeasures ?? true;
  bool surfaceDimensions = view?.showSurfaceDimensions ?? true,
      componentDimensions = view?.showComponentDimensions ?? false;
  double n(_Field key) => parseDecimal(fields[key]!.text);
  String? error;
  await showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: l10n.mountingViewInMm,
                error: error,
                children: [
                  DropdownButtonFormField<String>(
                    itemHeight: null,
                    initialValue: layoutId ?? '',
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: l10n.sharedMountingSurface,
                    ),
                    items: [
                      DropdownMenuItem(value: '', child: Text(l10n.newSurface)),
                      for (final l in app.project.mountingLayouts)
                        DropdownMenuItem(value: l.id, child: Text(l.name)),
                    ],
                    onChanged:
                        (v) => refresh(() {
                          layoutId = optionalText(v!);
                          final l = app.project.mountingLayoutById(v);
                          fields[_Field.surfaceWidthMm]!.text = decimal(
                            l?.widthMm,
                          );
                          fields[_Field.surfaceHeightMm]!.text = decimal(
                            l?.heightMm,
                          );
                        }),
                  ),
                  DropdownButtonFormField<MountingProjection>(
                    initialValue: projection,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.viewDirection),
                    items: [
                      for (final option in MountingProjection.values)
                        DropdownMenuItem(
                          value: option,
                          child: Text(option.label.render()),
                        ),
                    ],
                    onChanged: (v) => refresh(() => projection = v!),
                  ),
                  for (final f in fields.entries)
                    formField(f.key.label, f.value),
                  CheckboxListTile(
                    value: showMeasures,
                    onChanged: (v) => refresh(() => showMeasures = v!),
                    title: Text(l10n.showMountingMeasures),
                  ),
                  CheckboxListTile(
                    value: surfaceDimensions,
                    onChanged: (v) => refresh(() => surfaceDimensions = v!),
                    title: Text(l10n.mountingSurfaceDimensions),
                  ),
                  CheckboxListTile(
                    value: componentDimensions,
                    onChanged: (v) => refresh(() => componentDimensions = v!),
                    title: Text(l10n.componentDimensions),
                  ),
                  Text(l10n.viewsOfTheSameSurfaceSharePositions),
                ],
                save: () {
                  try {
                    if (!guard.current || app.activeSheetId != sheet.id) {
                      throw FormatException(FrameEditGuard.staleMessage);
                    }
                    if (app.configureMounting(
                      layout: app.project.mountingLayoutById(layoutId ?? ''),
                      width: n(_Field.surfaceWidthMm),
                      height: n(_Field.surfaceHeightMm),
                      scale: n(_Field.scale1),
                      origin: Vec2(n(_Field.originXMm), n(_Field.originYMm)),
                      viewport: RectUnits(
                        x: n(_Field.viewportX),
                        y: n(_Field.viewportY),
                        width: n(_Field.viewportWidth),
                        height: n(_Field.viewportHeight),
                      ),
                      projection: projection,
                      showMeasures: showMeasures,
                      surfaceDimensions: surfaceDimensions,
                      componentDimensions: componentDimensions,
                    )) {
                      Navigator.pop(ctx);
                    } else {
                      refresh(() => error = app.status);
                    }
                  } catch (e) {
                    refresh(() => error = errorText(e));
                  }
                },
              ),
        ),
  );
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    for (final f in fields.values) {
      f.dispose();
    }
  });
}

Future<void> confirmDeleteSheet(
  BuildContext context,
  EditorController app,
) async {
  final sheet = app.sheet;
  final guard = FrameEditGuard(app, sheetId: sheet.id);
  final yes = await showDialog<bool>(
    context: context,
    builder:
        (ctx) => AlertDialog(
          title: Text(l10n.deleteSheetWithDetails(fullPageDesignation(sheet))),
          content: Text(
            sheet.document == null
                ? l10n.occurrencesAndWiresOnThisSheetWill
                : l10n.deleteSheetDocumentWarning,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.deleteSheetLabel),
            ),
          ],
        ),
  );
  if (yes == true && context.mounted && guard.check(context)) {
    app.confirmBlockEdit([
      DeleteSheet(sheet.id),
    ], () => l10n.sheetRemovedComponentsRetained);
  }
}
