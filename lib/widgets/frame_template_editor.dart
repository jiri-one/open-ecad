// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../services/frame_layout.dart';
import '../services/frame_template_files.dart';
import '../services/document_layout.dart';
import 'frame_dialog.dart';
import 'frame_settings_draft.dart';
import 'frame_template_preview.dart';

Future<FrameTemplate?> editFrameTemplate(
  BuildContext context, {
  required FrameTemplate template,
  required EcadProject project,
  required Sheet sheet,
  required bool Function() canCommit,
  int sharedUses = 0,
  FrameTemplateFiles files = const FrameTemplateFiles(),
}) => showDialog<FrameTemplate>(
  context: context,
  builder:
      (_) => FrameTemplateEditor(
        template: template,
        project: project,
        sheet: sheet,
        canCommit: canCommit,
        sharedUses: sharedUses,
        files: files,
      ),
);

class FrameTemplateEditor extends StatefulWidget {
  const FrameTemplateEditor({
    super.key,
    required this.template,
    required this.project,
    required this.sheet,
    required this.canCommit,
    this.sharedUses = 0,
    this.files = const FrameTemplateFiles(),
  });
  final FrameTemplate template;
  final EcadProject project;
  final Sheet sheet;
  final bool Function() canCommit;
  final int sharedUses;
  final FrameTemplateFiles files;

  @override
  State<FrameTemplateEditor> createState() => _FrameTemplateEditorState();
}

class _FrameTemplateEditorState extends State<FrameTemplateEditor> {
  late FrameTemplate draft = widget.template;
  late final name = TextEditingController(text: frameTemplateName(draft));
  final text = TextEditingController();
  final customBinding = TextEditingController();
  final invalidNumbers = <String>{};
  final numericText = <String, String>{};
  String? selected;
  String? error;
  bool detail = true;
  bool pickingLogo = false;
  SizeMm? paper;

  FrameField? get field =>
      draft.titleBlock.fields.where((f) => f.id == selected).firstOrNull;

  @override
  void initState() {
    super.initState();
    _select(draft.titleBlock.fields.firstOrNull?.id);
  }

  @override
  void dispose() {
    name.dispose();
    text.dispose();
    customBinding.dispose();
    super.dispose();
  }

  void _select(String? id) {
    selected = id;
    text.text = field?.text ?? '';
  }

  void _change(FrameTemplate value) => setState(() {
    draft = value;
    error = null;
  });
  void _field(FrameField value) => _change(
    draft.copyWith(
      titleBlock: draft.titleBlock.copyWith(
        fields: [
          for (final f in draft.titleBlock.fields) f.id == value.id ? value : f,
        ],
      ),
    ),
  );

  void _move(String id, Vec2 delta) {
    final f = draft.titleBlock.fields.firstWhere((f) => f.id == id);
    _field(f.copyWith(rectMm: _moved('field-$id', f.rectMm, delta)));
  }

  RectMm _moved(String key, RectMm r, Vec2 delta) {
    final x = (r.x + delta.x).clamp(
      0.0,
      math.max(0.0, draft.titleBlock.widthMm - r.width),
    );
    final y = (r.y + delta.y).clamp(
      0.0,
      math.max(0.0, draft.titleBlock.heightMm - r.height),
    );
    for (final axis in ['x', 'y']) {
      numericText.remove('$key-$axis');
      invalidNumbers.remove('$key-$axis');
    }
    return r.copyWith(x: x.toDouble(), y: y.toDouble());
  }

  Widget _number(
    String key,
    String label,
    num value,
    ValueChanged<double> changed, {
    bool integer = false,
  }) => SizedBox(
    width: 145,
    child: _FrameNumberInput(
      key: ValueKey(key),
      label: label,
      value: value.toDouble(),
      rawValue: numericText[key],
      onText: (source) => numericText[key] = source,
      integer: integer,
      onChanged: changed,
      onValidity: (valid) {
        if (valid) {
          invalidNumbers.remove(key);
        } else {
          invalidNumbers.add(key);
        }
      },
    ),
  );

  Widget _numbers(List<Widget> children) =>
      Wrap(spacing: 12, runSpacing: 12, children: children);
  Widget _section(String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Text(label, style: Theme.of(context).textTheme.titleSmall),
  );
  Widget _scroll(List<Widget> children) => SingleChildScrollView(
    padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  RectMm get _logoSlot {
    final b = draft.titleBlock;
    if (b.logoRectMm case final box?) return box;
    final w = math.min(28.0, b.widthMm * .75),
        h = math.min(8.0, b.heightMm * .75);
    return RectMm(
      x: math.max(0, b.widthMm - w - 2),
      y: math.min(2, b.heightMm - h),
      width: w,
      height: h,
    );
  }

  void _logo(FrameLogo? image, {RectMm? fromProject}) {
    if (image == null && fromProject == null) {
      invalidNumbers.removeWhere((name) => name.startsWith('logo-'));
      numericText.removeWhere((name, _) => name.startsWith('logo-'));
    }
    _change(
      draft.copyWith(
        titleBlock: draft.titleBlock.copyWith(
          logo: image,
          projectLogoRectMm: fromProject,
        ),
      ),
    );
  }

  Future<void> _pickLogo() async {
    setState(() => pickingLogo = true);
    try {
      final image = await widget.files.importLogo(
        _logoSlot,
        canCommit:
            () =>
                mounted &&
                widget.canCommit() &&
                ModalRoute.of(context)?.isCurrent == true,
      );
      if (!mounted || image == null) return;
      _logo(image);
    } catch (e) {
      if (mounted) setState(() => error = frameError(e));
    } finally {
      if (mounted) setState(() => pickingLogo = false);
    }
  }

  void _moveLogo(RectMm box) {
    final image = draft.titleBlock.logo;
    _logo(image?.withRect(box), fromProject: image == null ? box : null);
  }

  Widget _dimensions() {
    final m = draft.marginsMm, z = draft.zones, b = draft.titleBlock;
    return _scroll([
      TextField(
        key: const ValueKey('frame-template-name'),
        controller: name,
        decoration: InputDecoration(labelText: l10n.templateName),
        onChanged: (v) => _change(draft.copyWith(name: v)),
      ),
      _section(l10n.paperMarginsMm),
      _numbers([
        _number(
          'margin-left',
          l10n.left,
          m.left,
          (v) => _change(draft.copyWith(marginsMm: m.copyWith(left: v))),
        ),
        _number(
          'margin-right',
          l10n.right,
          m.right,
          (v) => _change(draft.copyWith(marginsMm: m.copyWith(right: v))),
        ),
        _number(
          'margin-top',
          l10n.top,
          m.top,
          (v) => _change(draft.copyWith(marginsMm: m.copyWith(top: v))),
        ),
        _number(
          'margin-bottom',
          l10n.bottom,
          m.bottom,
          (v) => _change(draft.copyWith(marginsMm: m.copyWith(bottom: v))),
        ),
        _number(
          'content-padding',
          l10n.drawingClearance,
          draft.contentPaddingMm,
          (v) => _change(draft.copyWith(contentPaddingMm: v)),
        ),
        _number(
          'stroke-width',
          l10n.lineThickness,
          draft.strokeWidthMm,
          (v) => _change(draft.copyWith(strokeWidthMm: v)),
        ),
      ]),
      _section(l10n.bottomRightTitleBlockMm),
      _numbers([
        _number(
          'title-width',
          l10n.width,
          b.widthMm,
          (v) => _change(draft.copyWith(titleBlock: b.copyWith(widthMm: v))),
        ),
        _number(
          'title-height',
          l10n.height,
          b.heightMm,
          (v) => _change(draft.copyWith(titleBlock: b.copyWith(heightMm: v))),
        ),
      ]),
      _section(l10n.frameLogo),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: pickingLogo ? null : _pickLogo,
            child: Text(l10n.frameLogoFile),
          ),
          if (widget.project.defaultFrame.templateId != draft.id &&
              b.projectLogoRectMm == null)
            TextButton(
              onPressed:
                  pickingLogo
                      ? null
                      : () => _logo(null, fromProject: _logoSlot),
              child: Text(l10n.frameLogoDefault),
            ),
          if (b.logoRectMm != null)
            TextButton(
              onPressed: pickingLogo ? null : () => _logo(null),
              child: Text(l10n.frameLogoRemove),
            ),
        ],
      ),
      if (b.projectLogoRectMm != null &&
          (widget.project.defaultFrame.templateId == null ||
              widget.project
                      .frameTemplateById(
                        widget.project.defaultFrame.templateId!,
                      )
                      ?.titleBlock
                      .logo ==
                  null))
        Text(l10n.frameLogoMissing),
      if (b.logoRectMm case final r?) ...[
        const SizedBox(height: 12),
        _numbers([
          _number('logo-x', 'X', r.x, (v) => _moveLogo(r.copyWith(x: v))),
          _number('logo-y', 'Y', r.y, (v) => _moveLogo(r.copyWith(y: v))),
          _number(
            'logo-width',
            l10n.width,
            r.width,
            (v) => _moveLogo(r.copyWith(width: v)),
          ),
          _number(
            'logo-height',
            l10n.height,
            r.height,
            (v) => _moveLogo(r.copyWith(height: v)),
          ),
        ]),
      ],
      _section(l10n.coordinateZones),
      DropdownButtonFormField<FramePitch>(
        key: const ValueKey('frame-pitch'),
        decoration: InputDecoration(labelText: l10n.frameGridPitch),
        initialValue: z.pitch,
        isExpanded: true,
        items: [
          for (final pitch in FramePitch.values)
            DropdownMenuItem(
              value: pitch,
              child: Text(
                pitch == FramePitch.custom
                    ? l10n.frameGridCustom
                    : l10n.framePitchMm(pitch.mm),
              ),
            ),
        ],
        onChanged: (pitch) {
          if (pitch != FramePitch.custom) {
            for (final id in ['zones-columns', 'zones-rows']) {
              invalidNumbers.remove(id);
              numericText.remove(id);
            }
          }
          _change(draft.copyWith(zones: z.copyWith(pitch: pitch)));
        },
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<FrameNumbering>(
        key: const ValueKey('frame-numbering'),
        decoration: InputDecoration(labelText: l10n.frameColumnNumbering),
        initialValue: z.numbering,
        isExpanded: true,
        items: [
          for (final mode in FrameNumbering.values)
            DropdownMenuItem(
              value: mode,
              child: Text(switch (mode) {
                FrameNumbering.sheet => l10n.frameBySheet,
                FrameNumbering.project => l10n.frameByProject,
                FrameNumbering.function => l10n.frameByFunction,
                FrameNumbering.location => l10n.frameByLocation,
                FrameNumbering.product => l10n.frameByProduct,
              }),
            ),
        ],
        onChanged:
            (mode) =>
                _change(draft.copyWith(zones: z.copyWith(numbering: mode))),
      ),
      const SizedBox(height: 12),
      _numbers([
        if (z.pitch == FramePitch.custom)
          _number(
            'zones-columns',
            l10n.columnCount,
            z.columns,
            (v) =>
                _change(draft.copyWith(zones: z.copyWith(columns: v.toInt()))),
            integer: true,
          ),
        if (z.pitch == FramePitch.custom)
          _number(
            'zones-rows',
            l10n.rowCount,
            z.rows,
            (v) => _change(draft.copyWith(zones: z.copyWith(rows: v.toInt()))),
            integer: true,
          ),
        _number(
          'zones-band',
          l10n.bandMm,
          z.bandMm,
          (v) => _change(draft.copyWith(zones: z.copyWith(bandMm: v))),
        ),
        _number(
          'zones-tick',
          l10n.tickMm,
          z.tickMm,
          (v) => _change(draft.copyWith(zones: z.copyWith(tickMm: v))),
        ),
        _number(
          'zones-font',
          l10n.fontMm,
          z.fontSizeMm,
          (v) => _change(draft.copyWith(zones: z.copyWith(fontSizeMm: v))),
        ),
      ]),
    ]);
  }

  void _insert(String binding) {
    final selection = text.selection;
    final start = selection.isValid ? selection.start : text.text.length;
    final end = selection.isValid ? selection.end : start;
    final token = '{{$binding}}';
    final next = text.text.replaceRange(start, end, token);
    text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    if (field case final f?) _field(f.copyWith(text: next));
  }

  Widget _fields() {
    final f = field;
    String? bindingError;
    if (f != null) {
      try {
        validateFrameText(f.text);
      } catch (e) {
        bindingError = frameError(e);
      }
    }
    return _scroll([
      Text(l10n.clickAFieldInThePreviewOr),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        itemHeight: null,
        key: ValueKey('field-picker-$selected'),
        initialValue: selected,
        isExpanded: true,
        decoration: InputDecoration(labelText: l10n.titleBlockFields),
        items: [
          for (var i = 0; i < draft.titleBlock.fields.length; i++)
            DropdownMenuItem(
              value: draft.titleBlock.fields[i].id,
              child: Text(
                '${i + 1}. ${draft.titleBlock.fields[i].text.isEmpty ? l10n.emptyField : draft.titleBlock.fields[i].text}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) => setState(() => _select(v)),
      ),
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            key: const ValueKey('frame-add-field'),
            onPressed: () {
              final next = FrameField(
                id: newId('field'),
                rectMm: RectMm(
                  x: 1,
                  y: 1,
                  width: math.max(
                    .1,
                    math.min(40, draft.titleBlock.widthMm - 2),
                  ),
                  height: math.max(
                    .1,
                    math.min(8, draft.titleBlock.heightMm - 2),
                  ),
                ),
                text: l10n.newField,
              );
              setState(() {
                draft = draft.copyWith(
                  titleBlock: draft.titleBlock.copyWith(
                    fields: [...draft.titleBlock.fields, next],
                  ),
                );
                _select(next.id);
              });
            },
            icon: const Icon(Icons.add),
            label: Text(l10n.addFieldLabel),
          ),
          TextButton.icon(
            onPressed:
                f == null
                    ? null
                    : () => setState(() {
                      invalidNumbers.removeWhere(
                        (key) => key.startsWith('field-${f.id}-'),
                      );
                      numericText.removeWhere(
                        (key, _) => key.startsWith('field-${f.id}-'),
                      );
                      draft = draft.copyWith(
                        titleBlock: draft.titleBlock.copyWith(
                          fields:
                              draft.titleBlock.fields
                                  .where((v) => v.id != f.id)
                                  .toList(),
                        ),
                      );
                      _select(draft.titleBlock.fields.firstOrNull?.id);
                    }),
            icon: const Icon(Icons.delete_outline),
            label: Text(l10n.removeField),
          ),
        ],
      ),
      if (f != null) ...[
        TextField(
          key: const ValueKey('frame-field-text'),
          controller: text,
          minLines: 2,
          maxLines: 5,
          decoration: InputDecoration(
            labelText: l10n.textAndBindings,
            errorText: bindingError,
          ),
          onChanged: (v) => _field(f.copyWith(text: v)),
        ),
        PopupMenuButton<String>(
          tooltip: l10n.insertFieldIntoText,
          onSelected: _insert,
          itemBuilder:
              (_) => [
                for (final e in _bindingLabels.entries)
                  PopupMenuItem(value: e.key, child: Text(e.value)),
                for (final e in frameDocumentLabels.entries)
                  PopupMenuItem(
                    value: 'document.${e.key}',
                    child: Text(e.value),
                  ),
                for (final key in {
                  ...widget.project.documentFields.keys,
                  ...widget.sheet.documentFields.keys,
                }.where((k) => !frameDocumentLabels.containsKey(k)))
                  PopupMenuItem(
                    value: 'document.$key',
                    child: Text(l10n.customField(key)),
                  ),
              ],
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                Icon(Icons.add_link),
                SizedBox(width: 8),
                Text(l10n.insertField),
              ],
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('frame-custom-binding'),
                controller: customBinding,
                decoration: InputDecoration(
                  labelText: l10n.customFieldKey,
                  hintText: l10n.orderKeyHint,
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.insertCustomField,
              onPressed: () {
                final key = customBinding.text.trim();
                try {
                  if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,63}$').hasMatch(key)) {
                    throw FormatException(l10n.startTheKeyWithALetterUse);
                  }
                  validateFrameText('{{document.$key}}');
                  _insert('document.$key');
                } catch (e) {
                  setState(() => error = frameError(e));
                }
              },
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        _section(l10n.fieldPositionAndSizeMm),
        _numbers([
          _number(
            'field-${f.id}-x',
            'X',
            f.rectMm.x,
            (v) => _field(f.copyWith(rectMm: f.rectMm.copyWith(x: v))),
          ),
          _number(
            'field-${f.id}-y',
            'Y',
            f.rectMm.y,
            (v) => _field(f.copyWith(rectMm: f.rectMm.copyWith(y: v))),
          ),
          _number(
            'field-${f.id}-width',
            l10n.fieldWidth,
            f.rectMm.width,
            (v) => _field(f.copyWith(rectMm: f.rectMm.copyWith(width: v))),
          ),
          _number(
            'field-${f.id}-height',
            l10n.fieldHeight,
            f.rectMm.height,
            (v) => _field(f.copyWith(rectMm: f.rectMm.copyWith(height: v))),
          ),
          _number(
            'field-${f.id}-font',
            l10n.font,
            f.fontSizeMm,
            (v) => _field(f.copyWith(fontSizeMm: v)),
          ),
          _number(
            'field-${f.id}-min-font',
            l10n.minimumFontSize,
            f.minFontSizeMm,
            (v) => _field(f.copyWith(minFontSizeMm: v)),
          ),
        ]),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.bold),
          value: f.bold,
          onChanged: (v) => _field(f.copyWith(bold: v)),
        ),
        DropdownButtonFormField<FrameTextAlign>(
          itemHeight: null,
          isExpanded: true,
          key: ValueKey('align-${f.id}-${f.align}'),
          initialValue: f.align,
          decoration: InputDecoration(labelText: l10n.alignment),
          items: [
            DropdownMenuItem(
              value: FrameTextAlign.left,
              child: Text(l10n.leftLabel),
            ),
            DropdownMenuItem(
              value: FrameTextAlign.center,
              child: Text(l10n.centre),
            ),
            DropdownMenuItem(
              value: FrameTextAlign.right,
              child: Text(l10n.rightLabel),
            ),
          ],
          onChanged: (v) => _field(f.copyWith(align: v)),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<FrameTextOverflow>(
          itemHeight: null,
          isExpanded: true,
          key: ValueKey('overflow-${f.id}-${f.overflow}'),
          initialValue: f.overflow,
          decoration: InputDecoration(labelText: l10n.longText),
          items: [
            DropdownMenuItem(
              value: FrameTextOverflow.shrink,
              child: Text(
                l10n.shrinkToMinimumFontSize,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            DropdownMenuItem(
              value: FrameTextOverflow.wrap,
              child: Text(
                l10n.wrapAcrossLines,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          onChanged: (v) => _field(f.copyWith(overflow: v)),
        ),
      ],
    ]);
  }

  Widget _lines() => _scroll([
    Text(l10n.titleBlockDividerEndpointsAreInMm),
    TextButton.icon(
      key: const ValueKey('frame-add-line'),
      onPressed:
          () => _change(
            draft.copyWith(
              titleBlock: draft.titleBlock.copyWith(
                lines: [
                  ...draft.titleBlock.lines,
                  FrameLine(
                    Vec2(0, draft.titleBlock.heightMm / 2),
                    Vec2(
                      draft.titleBlock.widthMm,
                      draft.titleBlock.heightMm / 2,
                    ),
                  ),
                ],
              ),
            ),
          ),
      icon: const Icon(Icons.add),
      label: Text(l10n.addDivider),
    ),
    for (var i = 0; i < draft.titleBlock.lines.length; i++) ...[
      Row(
        children: [
          Expanded(child: _section(l10n.divider(i + 1))),
          IconButton(
            tooltip: l10n.removeDivider(i + 1),
            onPressed: () {
              invalidNumbers.removeWhere((key) => key.startsWith('line-'));
              numericText.removeWhere((key, _) => key.startsWith('line-'));
              _change(
                draft.copyWith(
                  titleBlock: draft.titleBlock.copyWith(
                    lines: [...draft.titleBlock.lines]..removeAt(i),
                  ),
                ),
              );
            },
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      _numbers([
        _number(
          'line-$i-x1',
          l10n.startX,
          draft.titleBlock.lines[i].from.x,
          (v) => _line(i, from: Vec2(v, draft.titleBlock.lines[i].from.y)),
        ),
        _number(
          'line-$i-y1',
          l10n.startY,
          draft.titleBlock.lines[i].from.y,
          (v) => _line(i, from: Vec2(draft.titleBlock.lines[i].from.x, v)),
        ),
        _number(
          'line-$i-x2',
          l10n.endX,
          draft.titleBlock.lines[i].to.x,
          (v) => _line(i, to: Vec2(v, draft.titleBlock.lines[i].to.y)),
        ),
        _number(
          'line-$i-y2',
          l10n.endY,
          draft.titleBlock.lines[i].to.y,
          (v) => _line(i, to: Vec2(draft.titleBlock.lines[i].to.x, v)),
        ),
      ]),
    ],
  ]);

  void _line(int index, {Vec2? from, Vec2? to}) => _change(
    draft.copyWith(
      titleBlock: draft.titleBlock.copyWith(
        lines: [
          for (var i = 0; i < draft.titleBlock.lines.length; i++)
            i == index
                ? draft.titleBlock.lines[i].copyWith(from: from, to: to)
                : draft.titleBlock.lines[i],
        ],
      ),
    ),
  );

  EcadProject _candidate() => widget.project.copyWith(
    frameTemplates: [
      for (final template in widget.project.frameTemplates)
        if (template.id != draft.id) template,
      draft,
    ],
  );

  PreparedFrameLayout _prepare() {
    draft.validate();
    final effective = resolveSheetFrame(widget.project, widget.sheet);
    final candidate = _candidate().copyWith(
      pages: [
        for (final sheet in widget.project.pages)
          if (sheet.id == widget.sheet.id)
            sheet.copyWith(
              frame: FrameChoice.template(
                draft.id,
                border: effective?.border,
                titleBlock: effective?.titleBlock,
                zones: effective?.zones,
              ),
              paperSizeMm: paper ?? sheet.paperSizeMm,
            )
          else
            sheet,
      ],
    );
    final page = previewDocumentFrames(
      candidate,
      source: widget.project,
    ).firstPageFor(widget.sheet.id);
    if (page.layoutError case final message?) {
      throw FormatException(message);
    }
    return page.frame;
  }

  void _save() {
    try {
      if (!widget.canCommit()) {
        throw FormatException(FrameEditGuard.staleMessage);
      }
      if (invalidNumbers.isNotEmpty) {
        throw FormatException(l10n.enterValidNumbersInAllPendingFields);
      }
      draft = draft.copyWith(name: name.text.trim());
      layoutDocument(_candidate()).requireExportable();
      Navigator.pop(context, draft);
    } catch (e) {
      setState(() => error = frameError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    PreparedFrameLayout? prepared;
    String? previewError;
    try {
      prepared = _prepare();
    } catch (e) {
      previewError = frameError(e);
    }
    final controls = DefaultTabController(
      length: 3,
      child: Column(
        children: [
          TabBar(
            tabs: [
              Tab(text: l10n.frame),
              Tab(text: l10n.field),
              Tab(text: l10n.lines),
            ],
          ),
          Expanded(
            child: TabBarView(children: [_dimensions(), _fields(), _lines()]),
          ),
        ],
      ),
    );
    final preview = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              label: Text(l10n.titleBlockDetail),
              selected: detail,
              onSelected: (v) => setState(() => detail = v),
            ),
            PopupMenuButton<SizeMm>(
              tooltip: l10n.previewPaper,
              onSelected: (v) => setState(() => paper = v),
              itemBuilder:
                  (_) => [
                    PopupMenuItem(
                      value: SizeMm.a3Landscape,
                      child: Text(l10n.a3Landscape),
                    ),
                    PopupMenuItem(
                      value: SizeMm.a4Landscape,
                      child: Text(l10n.a4Landscape),
                    ),
                  ],
              child: Text(
                l10n.previewPaperMm(
                  (paper ?? widget.sheet.paperSizeMm).width,
                  (paper ?? widget.sheet.paperSizeMm).height,
                ),
              ),
            ),
          ],
        ),
        Expanded(
          child:
              prepared == null
                  ? Center(
                    child: Text(
                      previewError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  )
                  : FrameTemplatePreview(
                    frame: prepared,
                    selectedFieldId: selected,
                    detail: detail,
                    onSelect: (v) => setState(() => _select(v)),
                    onMove: _move,
                    onMoveLogo:
                        (delta) => _moveLogo(_moved('logo', _logoSlot, delta)),
                  ),
        ),
        if (prepared != null && prepared.overflowFieldIds.isNotEmpty)
          Text(
            l10n.fieldsWithOverflowingTextRedOutlineEnlarge(
              prepared.overflowFieldIds.length,
            ),
            key: const ValueKey('frame-overflow'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        Text(
          l10n.framePreviewWithoutTheSheetDrawingGrey,
          style: TextStyle(fontSize: 14),
        ),
      ],
    );
    return FrameDialog(
      title: l10n.editFrameTemplate,
      width: 1180,
      onSave: _save,
      busy: pickingLogo,
      error: error,
      saveLabel: l10n.applyToDraft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.sharedTemplateSheetsUsingItChangesAre(widget.sharedUses)),
          const SizedBox(height: 8),
          Expanded(
            child: LayoutBuilder(
              builder:
                  (_, box) =>
                      box.maxWidth >= 760
                          ? Row(
                            children: [
                              SizedBox(width: 340, child: controls),
                              const VerticalDivider(width: 24),
                              Expanded(child: preview),
                            ],
                          )
                          : Column(
                            children: [
                              SizedBox(
                                height: math.min(200, box.maxHeight * .4),
                                child: preview,
                              ),
                              const Divider(),
                              Expanded(child: controls),
                            ],
                          ),
            ),
          ),
        ],
      ),
    );
  }
}

Map<String, String> get _bindingLabels => <String, String>{
  'project.name': l10n.projectName,
  'project.description': l10n.projectDescription,
  'project.sheetCount': l10n.frameSheetCount,
  'sheet.previous': l10n.previousSheet,
  'sheet.next': l10n.nextSheet,
  'sheet.structure': l10n.frameSheetStructure,
  'frame.firstColumn': l10n.frameFirstColumn,
  'frame.lastColumn': l10n.frameLastColumn,
  'frame.columnCount': l10n.columnCount,
  'frame.rowCount': l10n.rowCount,
  'sheet.name': l10n.sheetName,
  'sheet.number': l10n.sheetNumber,
  'sheet.designation': l10n.fullSheetDesignation,
  'sheet.documentCode': l10n.sheetDocumentCode,
  'sheet.type': l10n.sheetTypeName,
  'caption.project': l10n.projectCaption,
  'caption.sheet': l10n.sheetCaption,
  'page.number': l10n.physicalPageDesignation,
  'page.index': l10n.pageIndexInDocument,
  'page.count': l10n.documentPageCount,
  'page.inSheet': l10n.pageIndexInSheet,
  'page.sheetCount': l10n.sheetPageCount,
  'view.scale': l10n.mountingViewScale,
};

class _FrameNumberInput extends StatefulWidget {
  const _FrameNumberInput({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.onValidity,
    required this.onText,
    this.rawValue,
    this.integer = false,
  });
  final String label;
  final double value;
  final bool integer;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool> onValidity;
  final ValueChanged<String> onText;
  final String? rawValue;
  @override
  State<_FrameNumberInput> createState() => _FrameNumberInputState();
}

class _FrameNumberInputState extends State<_FrameNumberInput> {
  late final controller = TextEditingController(
    text: widget.rawValue ?? _format(widget.value),
  );
  late bool valid = _parse(controller.text) != null;
  double? _parse(String source) {
    final value = double.tryParse(source.replaceAll(',', '.'));
    return value != null &&
            value.isFinite &&
            (!widget.integer || value == value.roundToDouble())
        ? value
        : null;
  }

  String _format(double v) => localDecimal(
    v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(3),
  );
  @override
  void didUpdateWidget(covariant _FrameNumberInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.rawValue == null && oldWidget.rawValue != null) ||
        (widget.value != oldWidget.value &&
            double.tryParse(controller.text.replaceAll(',', '.')) !=
                widget.value)) {
      controller.text = _format(widget.value);
      valid = true;
      widget.onValidity(true);
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    decoration: InputDecoration(
      labelText: widget.label,
      errorText:
          valid
              ? null
              : widget.integer
              ? l10n.integer
              : l10n.validNumber,
    ),
    keyboardType: const TextInputType.numberWithOptions(
      decimal: true,
      signed: true,
    ),
    onChanged: (source) {
      final value = double.tryParse(source.replaceAll(',', '.'));
      final ok =
          value != null &&
          value.isFinite &&
          (!widget.integer || value == value.roundToDouble());
      setState(() => valid = ok);
      widget.onText(source);
      widget.onValidity(ok);
      if (ok) widget.onChanged(value);
    },
  );
}
