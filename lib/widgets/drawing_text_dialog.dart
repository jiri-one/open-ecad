// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/export_fonts.dart';
import '../l10n/language.dart';

Future<DrawingElement?> editDrawingText(
  BuildContext context,
  DrawingElement graphic, {
  required bool inserting,
}) async {
  var draft = inserting ? '' : graphic.text;
  final text = await showDialog<String>(
    context: context,
    builder: (context) {
      void apply() {
        if (draft.trim().isNotEmpty) Navigator.of(context).pop(draft);
      }

      return AlertDialog(
        title: Text(l10n.textTool),
        content: SizedBox(
          width: 400,
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.enter): apply,
              const SingleActivator(LogicalKeyboardKey.numpadEnter): apply,
            },
            child: TextFormField(
              key: const ValueKey('drawing-text'),
              autofocus: true,
              initialValue: draft,
              minLines: 2,
              maxLines: 8,
              inputFormatters: [
                LengthLimitingTextInputFormatter(ProjectLimits.maxDrawingText),
              ],
              decoration: InputDecoration(
                labelText: l10n.textTool,
                helperText: l10n.drawingTextHint,
              ),
              onChanged: (value) => draft = value,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          FilledButton(onPressed: apply, child: Text(l10n.apply)),
        ],
      );
    },
  );
  if (text == null || !inserting && text == graphic.text) return null;
  final painter = TextPainter(
    text: TextSpan(
      text: printedText(text),
      style: TextStyle(
        fontFamily: 'NotoSans',
        fontFamilyFallback: ExportFonts.fallback,
        fontFeatures: ExportFonts.features,
        fontSize: graphic.fontSize,
        fontWeight: graphic.bold ? FontWeight.w600 : FontWeight.w400,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final size = painter.size;
  painter.dispose();
  if (size.isEmpty) return null;
  return graphic.copyWith(text: text, width: size.width, height: size.height);
}
