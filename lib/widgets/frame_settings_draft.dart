// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';

class FrameEditGuard {
  FrameEditGuard(this.app, {this.sheetId, this.bindToSelection = true})
    : generation = app.documentGeneration,
      sessionId = app.documentSessionId,
      navigation = app.workspaceNavigation?.call(),
      activeSheet = app.activeSheetId,
      selection = app.selectedIds.toSet(),
      project = app.project;

  final EditorController app;
  final bool bindToSelection;
  final int generation;
  final String sessionId;
  final int? navigation;
  final String activeSheet;
  final Set<String> selection;
  final String? sheetId;
  final EcadProject project;

  bool get active =>
      app.isDocumentCurrent(generation) &&
      app.documentSessionId == sessionId &&
      (!bindToSelection ||
          app.workspaceNavigation?.call() == navigation &&
              app.activeSheetId == activeSheet &&
              setEquals(app.selectedIds, selection));

  bool get current =>
      active &&
      app.project.id == project.id &&
      app.project.revision == project.revision &&
      identical(app.project, project) &&
      (sheetId == null || app.project.sheetById(sheetId!) != null);

  bool check(BuildContext context) {
    if (!context.mounted) return false;
    if (current) return true;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(l10n.commandTargetChanged)));
    return false;
  }

  static String get staleMessage => l10n.projectOrSheetChangedCloseThisDialog;
}

class FrameSettingsDraft {
  FrameSettingsDraft(this.original, {this.sheetId})
    : documentLanguage = original.documentLanguage,
      templates = [...original.frameTemplates],
      choice =
          sheetId == null
              ? original.defaultFrame
              : original.sheetById(sheetId)!.frame,
      fields = Map.of(
        sheetId == null
            ? original.documentFields
            : original.sheetById(sheetId)!.documentFields,
      );

  final EcadProject original;
  final String? sheetId;
  final List<FrameTemplate> templates;
  String documentLanguage;
  FrameChoice choice;
  final Map<String, String> fields;

  EcadProject get project => original.copyWith(
    documentLanguage: documentLanguage,
    frameTemplates: templates,
    defaultFrame: sheetId == null ? choice : original.defaultFrame,
    documentFields: sheetId == null ? fields : original.documentFields,
    pages: [
      for (final sheet in original.pages)
        if (sheet.id == sheetId)
          sheet.copyWith(frame: choice, documentFields: fields)
        else
          sheet,
    ],
  );

  FrameTemplate? get selectedTemplate {
    final selection =
        choice.mode == FrameMode.inherit ? original.defaultFrame : choice;
    return templates.where((t) => t.id == selection.templateId).firstOrNull;
  }

  int uses(String id) {
    final candidate = project;
    return candidate.pages.where((s) {
      final resolved = resolveSheetFrame(candidate, s);
      return resolved?.template.id == id ||
          resolved?.titleBlock == true && resolved?.titleSource?.id == id;
    }).length;
  }

  void replace(FrameTemplate template) {
    templates[templates.indexWhere((t) => t.id == template.id)] = template;
  }

  String copyName(FrameTemplate source) => translations(
    documentLanguage,
  ).templateCopy(frameTemplateName(source, language: documentLanguage));

  FrameTemplate copyForSelection(FrameTemplate source) {
    final inherited = choice.mode == FrameMode.inherit;
    final defaults = original.defaultFrame;
    final candidate = project;
    final effective =
        sheetId == null
            ? null
            : resolveSheetFrame(candidate, candidate.sheetById(sheetId!)!);
    final block = effective?.titleSource?.titleBlock ?? source.titleBlock;
    final rect = block.projectLogoRectMm;
    final copy = source.copyWith(
      titleBlock:
          sheetId != null && rect != null
              ? block.copyWith(
                logo: effective?.projectLogo?.withRect(rect),
                projectLogoRectMm: null,
              )
              : block,
      id: newId('frame'),
      name: copyName(source),
    );
    templates.add(copy);
    choice = FrameChoice.template(
      copy.id,
      titles: sheetId == null ? choice.titles : const FrameTitleSources.empty(),
      border: choice.border ?? (inherited ? defaults.border : null) ?? true,
      titleBlock:
          effective?.titleBlock ??
          choice.titleBlock ??
          (inherited ? defaults.titleBlock : null) ??
          true,
      zones: choice.zones ?? (inherited ? defaults.zones : null) ?? true,
    );
    return copy;
  }

  void delete(String id) {
    final candidate = project;
    bool references(FrameChoice choice) =>
        choice.templateId == id || choice.titles.byType.containsValue(id);
    if (references(candidate.defaultFrame) ||
        candidate.pages.any((s) => references(s.frame))) {
      throw FormatException(l10n.templateInUseChangeTheProjectDefault);
    }
    templates.removeWhere((t) => t.id == id);
  }

  List<EcadCommand> commands() {
    bool differs(Object a, Object b) => jsonEncode(a) != jsonEncode(b);
    return [
      for (final template in templates)
        if (original.frameTemplateById(template.id) == null)
          AddFrameTemplate(template)
        else if (differs(
          original.frameTemplateById(template.id)!.toJson(),
          template.toJson(),
        ))
          UpdateFrameTemplate(template),
      for (final template in original.frameTemplates)
        if (!templates.any((t) => t.id == template.id))
          DeleteFrameTemplate(template.id),
      if (sheetId == null) ...[
        if (documentLanguage != original.documentLanguage)
          SetDocumentLanguage(documentLanguage),
        if (differs(choice.toJson(), original.defaultFrame.toJson()))
          SetProjectFrame(choice),
        if (differs(fields, original.documentFields))
          SetProjectDocumentFields(fields),
      ] else ...[
        if (differs(
          choice.toJson(),
          original.sheetById(sheetId!)!.frame.toJson(),
        ))
          SetSheetFrame(sheetId!, choice),
        if (differs(fields, original.sheetById(sheetId!)!.documentFields))
          SetSheetDocumentFields(sheetId!, fields),
      ],
    ];
  }
}

Map<String, String> get frameDocumentLabels => <String, String>{
  'documentNumber': l10n.documentNumber,
  'drawingRevision': l10n.drawingRevision,
  'issueDate': l10n.issueDate,
  'drawnBy': l10n.drawnBy,
  'checkedBy': l10n.checkedBy,
  'approvedBy': l10n.approvedBy,
  'company': l10n.company,
  'customer': l10n.customer,
};

String frameError(Object error) {
  if (error is FormatException) return error.message;
  if (error is EcadException) {
    return switch (error.code) {
      'invalid_frame_binding' => l10n.invalidTextBindingUseTheFieldMenu,
      'invalid_frame_layout' => l10n.frameDoesNotFitThePaperCheck,
      'invalid_frame_template' =>
        l10n.invalidTemplateCheckDimensionsDividersAndFields,
      'invalid_document_fields' => l10n.invalidDocumentFieldsKeysMustStartWith,
      'limit_exceeded' => l10n.tooManyItemsOrTooMuchText,
      _ => l10n.couldNotApplySettingsCheckTheValues(error.code),
    };
  }
  return l10n.operationFailed(errorText(error));
}
