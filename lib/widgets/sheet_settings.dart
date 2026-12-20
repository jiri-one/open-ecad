import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../services/mounting_annotations.dart';
import 'inventory.dart';
import 'structure_fields.dart';
import 'frame_settings.dart';
import 'frame_settings_draft.dart';

export 'continuation_editor.dart' show editContinuation;

Future<void> editSheetSettings(
  BuildContext context,
  EditorController app,
) async {
  final sheet = app.sheet;
  final generation = app.documentGeneration;
  final guard = FrameEditGuard(app, sheetId: sheet.id);
  final frames = FrameSettingsDraft(app.project, sheetId: sheet.id);
  final structure = StructureFieldsController(sheet.structure);
  final fields = {
    for (final e
        in {
          l10n.sheetName: sheet.name,
          l10n.sheetNumber: sheet.number,
          l10n.documentCode: sheet.documentCode,
          l10n.reportTitle: sheet.report?.title ?? '',
          l10n.reportNote: sheet.report?.note ?? '',
        }.entries)
      e.key: TextEditingController(text: e.value),
  };
  var reportKind = sheet.report?.kind ?? BomReportKind.articles;
  var paper = sheet.paperSizeMm;
  Sheet proposedSheet(Sheet current) => current.copyWith(
    structure: structure.value,
    documentCode: fields[l10n.documentCode]!.text.trim(),
    name: fields[l10n.sheetName]!.text.trim(),
    number: fields[l10n.sheetNumber]!.text.trim(),
    paperSizeMm: paper,
    report:
        sheet.type == SheetType.billOfMaterials
            ? BomTableSpec(
              kind: reportKind,
              title: fields[l10n.reportTitle]!.text.trim(),
              note: fields[l10n.reportNote]!.text.trim(),
            )
            : null,
  );
  String? error;
  await showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: l10n.sheetProperties,
                error: error,
                children: [
                  formField(l10n.sheetName, fields[l10n.sheetName]!),
                  formField(l10n.sheetNumber, fields[l10n.sheetNumber]!),
                  StructureFields(controller: structure),
                  formField(l10n.documentCode, fields[l10n.documentCode]!),
                  ListenableBuilder(
                    listenable: Listenable.merge([structure, ...fields.values]),
                    builder:
                        (_, _) => Text(
                          fullPageDesignation(
                            sheet.copyWith(
                              structure: structure.value,
                              documentCode:
                                  fields[l10n.documentCode]!.text.trim(),
                              number: fields[l10n.sheetNumber]!.text.trim(),
                            ),
                          ),
                        ),
                  ),
                  Text(l10n.changingSheetStructureKeepsExistingPhysicalDevice),
                  DropdownButtonFormField<String>(
                    itemHeight: null,
                    initialValue:
                        paper.width == SizeMm.a4Landscape.width ? 'a4' : 'a3',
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
                        refresh(() => error = FrameEditGuard.staleMessage);
                        return;
                      }
                      final staged = FrameSettingsDraft(
                        frames.project.copyWith(
                          pages: [
                            for (final page in frames.project.pages)
                              page.id == sheet.id ? proposedSheet(page) : page,
                          ],
                        ),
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
                      itemHeight: null,
                      initialValue: reportKind,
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
                      ],
                      onChanged: (v) => reportKind = v!,
                    ),
                    formField(l10n.reportTitle, fields[l10n.reportTitle]!),
                    formField(l10n.reportNote, fields[l10n.reportNote]!),
                  ],
                ],
                save: () {
                  if (!guard.current ||
                      !app.isDocumentCurrent(generation) ||
                      app.project.sheetById(sheet.id) == null) {
                    refresh(() => error = FrameEditGuard.staleMessage);
                    return;
                  }
                  if (app.execute(
                    [
                      UpdateSheet(
                        proposedSheet(app.project.sheetById(sheet.id)!),
                      ),
                      ...frames.commands(),
                    ],
                    l10n.sheetPropertiesSaved,
                    expectedRevision: guard.project.revision,
                  )) {
                    Navigator.pop(ctx);
                  } else {
                    refresh(() => error = app.status);
                  }
                },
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
          l10n.surfaceWidthMm: decimal(app.activeLayout?.widthMm),
          l10n.surfaceHeightMm: decimal(app.activeLayout?.heightMm),
          l10n.scale1: decimal(view?.scaleDenominator ?? 5),
          l10n.originXMm: decimal(view?.originMm.x ?? 0),
          l10n.originYMm: decimal(view?.originMm.y ?? 0),
          l10n.viewportX: decimal(view?.viewport.x ?? content.x),
          l10n.viewportY: decimal(view?.viewport.y ?? content.y),
          l10n.viewportWidth: decimal(view?.viewport.width ?? content.width),
          l10n.viewportHeight: decimal(view?.viewport.height ?? content.height),
        }.entries)
      e.key: TextEditingController(text: e.value),
  };
  bool surfaceDimensions = view?.showSurfaceDimensions ?? true,
      componentDimensions = view?.showComponentDimensions ?? false;
  double n(String key) => double.parse(fields[key]!.text.replaceAll(',', '.'));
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
                          fields[l10n.surfaceWidthMm]!.text = decimal(
                            l?.widthMm,
                          );
                          fields[l10n.surfaceHeightMm]!.text = decimal(
                            l?.heightMm,
                          );
                        }),
                  ),
                  for (final f in fields.entries) formField(f.key, f.value),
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
                      width: n(l10n.surfaceWidthMm),
                      height: n(l10n.surfaceHeightMm),
                      scale: n(l10n.scale1),
                      origin: Vec2(n(l10n.originXMm), n(l10n.originYMm)),
                      viewport: RectUnits(
                        x: n(l10n.viewportX),
                        y: n(l10n.viewportY),
                        width: n(l10n.viewportWidth),
                        height: n(l10n.viewportHeight),
                      ),
                      surfaceDimensions: surfaceDimensions,
                      componentDimensions: componentDimensions,
                    )) {
                      Navigator.pop(ctx);
                    } else {
                      refresh(() => error = app.status);
                    }
                  } catch (e) {
                    refresh(() => error = '$e');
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
  final generation = app.documentGeneration;
  final yes = await showDialog<bool>(
    context: context,
    builder:
        (ctx) => AlertDialog(
          title: Text(l10n.deleteSheetWithDetails(fullPageDesignation(sheet))),
          content: Text(l10n.occurrencesAndWiresOnThisSheetWill),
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
  if (yes == true &&
      app.isDocumentCurrent(generation) &&
      app.project.sheetById(sheet.id) != null) {
    app.execute([DeleteSheet(sheet.id)], l10n.sheetRemovedComponentsRetained);
  }
}
