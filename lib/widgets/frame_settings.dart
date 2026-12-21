// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../services/frame_layout.dart';
import '../services/document_layout.dart';
import '../services/frame_template_files.dart';
import 'frame_dialog.dart';
import 'frame_settings_draft.dart';
import 'frame_template_editor.dart';
import 'frame_template_preview.dart';

Future<FrameSettingsDraft?> editFrameSettings(
  BuildContext context,
  EditorController app, {
  String? sheetId,
  FrameSettingsDraft? draft,
  FrameEditGuard? guard,
  FrameTemplateFiles files = const FrameTemplateFiles(),
}) => showDialog<FrameSettingsDraft>(
  context: context,
  builder:
      (_) => FrameSettingsDialog(
        app: app,
        sheetId: sheetId,
        initialDraft: draft,
        guard: guard,
        files: files,
      ),
);

class FrameSettingsDialog extends StatefulWidget {
  const FrameSettingsDialog({
    super.key,
    required this.app,
    this.sheetId,
    this.initialDraft,
    this.guard,
    this.files = const FrameTemplateFiles(),
  });
  final EditorController app;
  final String? sheetId;
  final FrameSettingsDraft? initialDraft;
  final FrameEditGuard? guard;
  final FrameTemplateFiles files;
  @override
  State<FrameSettingsDialog> createState() => _FrameSettingsDialogState();
}

class _FrameSettingsDialogState extends State<FrameSettingsDialog> {
  late final guard =
      widget.guard ?? FrameEditGuard(widget.app, sheetId: widget.sheetId);
  late final draft = FrameSettingsDraft(
    widget.initialDraft?.project ?? guard.project,
    sheetId: widget.sheetId,
  );
  final customKey = TextEditingController();
  late final extraKeys = <String>{
    ...draft.fields.keys,
    ...draft.original.documentFields.keys,
  };
  late String? managedId =
      draft.selectedTemplate?.id ?? draft.templates.firstOrNull?.id;
  String? error;
  String? notice;
  bool busy = false;
  bool get fileOperationCurrent =>
      mounted && guard.current && (ModalRoute.of(context)?.isCurrent ?? false);
  FrameTemplate? get managed =>
      draft.templates.where((t) => t.id == managedId).firstOrNull;
  String? previewId;
  Sheet get previewSheet =>
      draft.project.sheetById(widget.sheetId ?? previewId ?? '') ??
      draft.project.pages.first;

  @override
  void dispose() {
    customKey.dispose();
    super.dispose();
  }

  void _save() {
    try {
      if (!guard.current) {
        throw FormatException(FrameEditGuard.staleMessage);
      }
      layoutDocument(draft.project).requireExportable();
      if (widget.initialDraft != null) {
        Navigator.pop(context, draft);
        return;
      }
      final commands = draft.commands();
      if (commands.isEmpty ||
          widget.app.executeEdit(
            commands,
            widget.sheetId == null
                ? () => l10n.projectFramesAndFieldsSaved
                : () => l10n.sheetFrameAndFieldsSaved,
            expectedRevision: guard.project.revision,
          )) {
        Navigator.pop(context, draft);
      } else {
        setState(() => error = widget.app.status);
      }
    } catch (e) {
      setState(() => error = frameError(e));
    }
  }

  Future<void> _edit(FrameTemplate template) async {
    final edited = await editFrameTemplate(
      context,
      template: template,
      project: draft.project,
      sheet: previewSheet,
      canCommit: () => mounted && guard.current,
      sharedUses: draft.uses(template.id),
      files: widget.files,
    );
    if (!mounted || edited == null) return;
    if (!guard.current) {
      setState(() => error = FrameEditGuard.staleMessage);
      return;
    }
    setState(() {
      draft.replace(edited);
      error = null;
    });
  }

  Future<void> _fileOperation(bool importing) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      if (importing) {
        final template = await widget.files.importTemplate(
          canCommit: () => fileOperationCurrent,
          documentLanguage: draft.documentLanguage,
        );
        if (!mounted) return;
        if (template != null) {
          setState(() {
            draft.templates.add(template);
            managedId = template.id;
            notice = l10n.templateLoadedAsANewDefinitionSelect;
          });
        }
      } else {
        final template = managed;
        if (template == null) return;
        final path = await widget.files.exportTemplate(
          template,
          canCommit: () => fileOperationCurrent,
        );
        if (!mounted) return;
        if (!guard.current) {
          throw FormatException(FrameEditGuard.staleMessage);
        }
        if (path != null) {
          setState(
            () =>
                notice = l10n.templateDefinitionExportedTheFileExcludesProject,
          );
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = frameError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _titleSource(SheetType type) {
    final ids = draft.choice.titles.byType;
    final id = ids[type];
    final selected =
        id != null
            ? 'template:$id'
            : ids.containsKey(type)
            ? 'none'
            : 'own';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DropdownButtonFormField<String>(
        key: ValueKey((type, selected)),
        isExpanded: true,
        initialValue: selected,
        decoration: InputDecoration(labelText: type.label),
        items: [
          DropdownMenuItem(value: 'own', child: Text(l10n.frameOwnTitle)),
          DropdownMenuItem(value: 'none', child: Text(l10n.frameNoTitle)),
          for (final template in draft.templates)
            DropdownMenuItem(
              value: 'template:${template.id}',
              child: Text(
                frameTemplateName(template),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) {
          if (v == null) return;
          setState(() {
            final next = Map.of(ids);
            if (v == 'own') {
              next.remove(type);
            } else {
              next[type] = v == 'none' ? null : v.substring(9);
            }
            draft.choice = draft.choice.copyWith(
              titles: FrameTitleSources(next),
            );
            previewId =
                draft.project.pages
                    .where((s) => s.type == type)
                    .firstOrNull
                    ?.id;
          });
        },
      ),
    );
  }

  Widget _selection() {
    final selection =
        draft.choice.mode == FrameMode.template
            ? 'template:${draft.choice.templateId}'
            : draft.choice.mode.name;
    final base =
        widget.sheetId != null && draft.choice.mode == FrameMode.inherit
            ? resolveSheetFrame(
              draft.project,
              previewSheet.copyWith(frame: const FrameChoice.inherit()),
            )
            : null;
    Widget part(
      String key,
      String label,
      bool? value,
      bool inherited,
      void Function(bool?) change,
    ) => DropdownButtonFormField<int>(
      itemHeight: null,
      key: ValueKey(
        'frame-part-$key-${value ?? 'inherit'}-${draft.choice.mode.name}',
      ),
      initialValue:
          value == null
              ? -1
              : value
              ? 1
              : 0,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(
          value: -1,
          child: Text(
            '${draft.choice.mode == FrameMode.inherit ? l10n.fromProject : l10n.labelDefault} (${inherited ? l10n.enabled : l10n.disabled})',
          ),
        ),
        DropdownMenuItem(value: 1, child: Text(l10n.labelOn)),
        DropdownMenuItem(value: 0, child: Text(l10n.off)),
      ],
      onChanged: (v) => setState(() => change(v == -1 ? null : v == 1)),
    );
    PreparedFrameLayout? frame;
    String? previewError;
    List<String> diagnostics = const [];
    try {
      final sheet =
          widget.sheetId == null
              ? previewSheet.copyWith(frame: const FrameChoice.inherit())
              : previewSheet;
      final candidate = draft.project.copyWith(
        pages: [
          for (final p in draft.project.pages) p.id == sheet.id ? sheet : p,
        ],
      );
      final page = previewDocumentFrames(
        candidate,
        source: draft.original,
      ).firstPageFor(sheet.id);
      frame = page.frame;
      diagnostics = page.diagnostics;
    } catch (e) {
      previewError = frameError(e);
    }
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 12),
      children: [
        if (widget.sheetId == null) ...[
          DropdownButtonFormField<String>(
            key: const ValueKey('document-language'),
            initialValue: draft.documentLanguage,
            decoration: InputDecoration(labelText: l10n.documentLanguage),
            items: [
              for (final language in Languages.supported)
                DropdownMenuItem(
                  value: language,
                  child: Text(translations(language).languageName),
                ),
            ],
            onChanged:
                (language) =>
                    setState(() => draft.documentLanguage = language!),
          ),
          const SizedBox(height: 12),
        ],
        DropdownButtonFormField<String>(
          itemHeight: null,
          key: ValueKey('frame-choice-$selection'),
          initialValue: selection,
          isExpanded: true,
          decoration: InputDecoration(
            labelText:
                widget.sheetId == null
                    ? l10n.defaultProjectFrame
                    : l10n.sheetFrame,
          ),
          items: [
            if (widget.sheetId != null)
              DropdownMenuItem(value: 'inherit', child: Text(l10n.fromProject)),
            DropdownMenuItem(value: 'none', child: Text(l10n.noFrame)),
            for (final t in draft.templates)
              DropdownMenuItem(
                value: 'template:${t.id}',
                child: Text(
                  frameTemplateName(t),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged:
              (v) => setState(() {
                draft.choice =
                    v == 'inherit'
                        ? const FrameChoice.inherit()
                        : v == 'none'
                        ? const FrameChoice.none()
                        : FrameChoice.template(
                          v!.substring(9),
                          titles: draft.choice.titles,
                        );
              }),
        ),
        const SizedBox(height: 14),
        if (draft.choice.mode != FrameMode.none) ...[
          if (draft.choice.mode == FrameMode.inherit &&
              draft.project.defaultFrame.mode == FrameMode.none)
            Text(l10n.theProjectHasNoFrameSelectA),
          part(
            'border',
            l10n.border,
            draft.choice.border,
            base?.border ?? (draft.choice.mode != FrameMode.inherit),
            (v) => draft.choice = draft.choice.copyWith(border: v),
          ),
          const SizedBox(height: 14),
          part(
            'title',
            l10n.titleBlock,
            draft.choice.titleBlock,
            base?.titleBlock ?? (draft.choice.mode != FrameMode.inherit),
            (v) => draft.choice = draft.choice.copyWith(titleBlock: v),
          ),
          const SizedBox(height: 14),
          part(
            'zones',
            l10n.coordinateZones,
            draft.choice.zones,
            base?.zones ?? (draft.choice.mode != FrameMode.inherit),
            (v) => draft.choice = draft.choice.copyWith(zones: v),
          ),
          if (widget.sheetId == null)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(l10n.frameTitlesByType),
              children: [
                for (final type in SheetType.values) _titleSource(type),
              ],
            ),
        ],
        const SizedBox(height: 12),
        if (draft.selectedTemplate case final template?) ...[
          Text(
            l10n.sharedTemplateSheetsUsingIt(
              frameTemplateName(template),
              draft.uses(template.id),
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: busy ? null : () => _edit(template),
                child: Text(l10n.editSharedTemplate),
              ),
              TextButton(
                key: const ValueKey('frame-independent-copy'),
                onPressed:
                    busy
                        ? null
                        : () => setState(() {
                          managedId = draft.copyForSelection(template).id;
                        }),
                child: Text(l10n.createAndUseAnIndependentCopy),
              ),
            ],
          ),
        ],
        Text(l10n.changingTheFrameKeepsTheDrawingPosition),
        SizedBox(
          height: 240,
          child:
              frame == null
                  ? Center(child: Text(previewError!))
                  : FrameTemplatePreview(frame: frame),
        ),
        if (frame != null && frame.overflowFieldIds.isNotEmpty)
          Text(
            l10n.someTextExceedsTheTitleBlockField,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        for (final diagnostic in diagnostics)
          Text(
            diagnostic,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Widget _metadata() => ListView(
    padding: const EdgeInsets.symmetric(vertical: 12),
    children: [
      Text(
        widget.sheetId == null
            ? l10n.projectValuesApplyToSheetsWithoutTheir
            : l10n.fromProjectInheritsAValueSuppressSaves,
      ),
      const SizedBox(height: 12),
      for (final key in {...frameDocumentLabels.keys, ...extraKeys})
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: _FrameDocumentRow(
            key: ValueKey('document-$key'),
            label: frameDocumentLabels[key] ?? l10n.customField(key),
            value: draft.fields[key],
            inherited:
                widget.sheetId == null
                    ? null
                    : draft.original.documentFields[key] ?? '',
            sheet: widget.sheetId != null,
            onChanged: (value) {
              setState(() {
                if (value == null) {
                  draft.fields.remove(key);
                } else {
                  draft.fields[key] = value;
                }
              });
            },
          ),
        ),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('frame-metadata-key'),
              controller: customKey,
              decoration: InputDecoration(
                labelText: l10n.newFieldKey,
                hintText: l10n.orderKeyHint,
              ),
            ),
          ),
          TextButton(
            onPressed: () {
              final key = customKey.text.trim();
              if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}$').hasMatch(key)) {
                setState(() => error = l10n.startTheKeyWithALetterUse);
                return;
              }
              setState(() {
                extraKeys.add(key);
                customKey.clear();
                error = null;
              });
            },
            child: Text(l10n.addField),
          ),
        ],
      ),
    ],
  );

  Widget _templates() => ListView(
    padding: const EdgeInsets.symmetric(vertical: 12),
    children: [
      Text(l10n.templatesAreStoredInTheProjectAnd),
      const SizedBox(height: 14),
      DropdownButtonFormField<String>(
        itemHeight: null,
        key: ValueKey('managed-template-$managedId'),
        initialValue: managedId,
        isExpanded: true,
        decoration: InputDecoration(labelText: l10n.selectedTemplate),
        items: [
          for (final t in draft.templates)
            DropdownMenuItem(
              value: t.id,
              child: Text(
                frameTemplateName(t),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: busy ? null : (v) => setState(() => managedId = v),
      ),
      const SizedBox(height: 8),
      if (managed case final template?) ...[
        Text(
          l10n.sheetsUsingIt(
            draft.uses(template.id),
            draft.project.defaultFrame.templateId == template.id
                ? l10n.defaultProjectTemplate
                : '',
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: busy ? null : () => _edit(template),
              child: Text(l10n.editLayoutName),
            ),
            OutlinedButton(
              key: const ValueKey('frame-duplicate'),
              onPressed:
                  busy
                      ? null
                      : () => setState(() {
                        final copy = template.copyWith(
                          id: newId('frame'),
                          name: draft.copyName(template),
                        );
                        draft.templates.add(copy);
                        managedId = copy.id;
                      }),
              child: Text(l10n.duplicate),
            ),
            OutlinedButton(
              key: const ValueKey('frame-delete-template'),
              onPressed:
                  busy
                      ? null
                      : () {
                        try {
                          draft.delete(template.id);
                          setState(() {
                            managedId = draft.templates.firstOrNull?.id;
                            error = null;
                          });
                        } catch (e) {
                          setState(() => error = frameError(e));
                        }
                      },
              child: Text(l10n.labelDelete),
            ),
            OutlinedButton(
              key: const ValueKey('frame-export'),
              onPressed: busy ? null : () => _fileOperation(false),
              child: Text(l10n.exportDefinition),
            ),
          ],
        ),
      ],
      const Divider(height: 32),
      Wrap(
        spacing: 8,
        children: [
          FilledButton.tonal(
            key: const ValueKey('frame-new-template'),
            onPressed:
                busy
                    ? null
                    : () => setState(() {
                      final next = FrameTemplate(
                        id: newId('frame'),
                        name: translations(draft.documentLanguage).newFrame,
                        titleBlock: FrameTitleBlock(widthMm: 180, heightMm: 36),
                      );
                      draft.templates.add(next);
                      managedId = next.id;
                    }),
            child: Text(l10n.newBlankTemplate),
          ),
          OutlinedButton(
            key: const ValueKey('frame-import'),
            onPressed: busy ? null : () => _fileOperation(true),
            child: Text(l10n.importDefinition),
          ),
        ],
      ),
      if (notice != null)
        Padding(padding: const EdgeInsets.only(top: 12), child: Text(notice!)),
    ],
  );

  @override
  Widget build(BuildContext context) => FrameDialog(
    title:
        widget.sheetId == null
            ? l10n.projectFramesAndFields
            : l10n.sheetFrameAndFields,
    error: error,
    busy: busy,
    onSave: _save,
    saveLabel: widget.initialDraft == null ? l10n.save : l10n.applyToDraft,
    child: DefaultTabController(
      length: 3,
      child: Column(
        children: [
          TabBar(
            tabs: [
              Tab(text: l10n.frameSelection),
              Tab(text: l10n.fields),
              Tab(text: l10n.templates),
            ],
          ),
          Expanded(
            child: AbsorbPointer(
              absorbing: busy,
              child: TabBarView(
                children: [_selection(), _metadata(), _templates()],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _FrameDocumentRow extends StatefulWidget {
  const _FrameDocumentRow({
    super.key,
    required this.label,
    required this.value,
    required this.inherited,
    required this.sheet,
    required this.onChanged,
  });
  final String label;
  final String? value, inherited;
  final bool sheet;
  final ValueChanged<String?> onChanged;
  @override
  State<_FrameDocumentRow> createState() => _FrameDocumentRowState();
}

class _FrameDocumentRowState extends State<_FrameDocumentRow> {
  late int mode =
      widget.value == null
          ? 0
          : widget.value!.isEmpty
          ? 1
          : 2;
  late final text = TextEditingController(text: widget.value ?? '');
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DropdownButtonFormField<int>(
        itemHeight: null,
        initialValue: mode,
        decoration: InputDecoration(labelText: widget.label),
        items: [
          DropdownMenuItem(
            value: 0,
            child: Text(widget.sheet ? l10n.fromProject : l10n.unspecified),
          ),
          DropdownMenuItem(value: 1, child: Text(l10n.suppressEmptyText)),
          DropdownMenuItem(value: 2, child: Text(l10n.customValue)),
        ],
        onChanged:
            (v) => setState(() {
              mode = v!;
              widget.onChanged(
                mode == 0
                    ? null
                    : mode == 1
                    ? ''
                    : text.text,
              );
            }),
      ),
      if (mode == 2)
        TextField(
          controller: text,
          maxLength: FrameLimits.text,
          decoration: InputDecoration(labelText: l10n.value, counterText: ''),
          onChanged: widget.onChanged,
        ),
      if (mode == 0 && widget.sheet)
        Text(
          l10n.fromProjectWithDetails(
            widget.inherited!.isEmpty ? l10n.empty : widget.inherited!,
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ],
  );
}
