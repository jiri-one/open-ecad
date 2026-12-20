// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:material_ui/material_ui.dart';

import '../services/drawing_cursor_settings.dart';

Future<void> showDrawingCursorDialog(
  BuildContext context, {
  required DrawingCursorPreferences preferences,
}) => showDialog<void>(
  context: context,
  builder: (context) => DrawingCursorDialog(preferences: preferences),
);

class DrawingCursorDialog extends StatefulWidget {
  const DrawingCursorDialog({super.key, required this.preferences});
  final DrawingCursorPreferences preferences;

  @override
  State<DrawingCursorDialog> createState() => _DrawingCursorDialogState();
}

class _DrawingCursorDialogState extends State<DrawingCursorDialog> {
  late DrawingCursorSettings _draft = widget.preferences.value;
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.preferences.save(_draft);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = l10n.couldNotSaveSettingsTryAgain;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(l10n.drawingCursorLabel),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.customCrosshairInTheDrawingArea),
                value: _draft.enabled,
                onChanged:
                    _saving
                        ? null
                        : (value) => setState(() {
                          _draft = _draft.copyWith(enabled: value);
                        }),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.fullCrosshair),
                value: _draft.fullCrosshair,
                onChanged:
                    _saving || !_draft.enabled
                        ? null
                        : (value) => setState(() {
                          _draft = _draft.copyWith(fullCrosshair: value);
                        }),
              ),
              Text(l10n.pixelSizeStaysConstantWhenZooming),
              const SizedBox(height: 16),
              Text(l10n.armLengthPx(_draft.armLength.toStringAsFixed(0))),
              Slider(
                key: const ValueKey('drawing-cursor-arm-length'),
                value: _draft.armLength,
                min: DrawingCursorSettings.minArmLength,
                max: DrawingCursorSettings.maxArmLength,
                divisions: 28,
                label: '${_draft.armLength.toStringAsFixed(0)} px',
                onChanged:
                    _saving
                        ? null
                        : (value) => setState(() {
                          _draft = _draft.copyWith(armLength: value);
                        }),
              ),
              Text(
                l10n.thicknessPx(
                  localDecimal(_draft.strokeWidth.toStringAsFixed(1)),
                ),
              ),
              Slider(
                key: const ValueKey('drawing-cursor-stroke-width'),
                value: _draft.strokeWidth,
                min: DrawingCursorSettings.minStrokeWidth,
                max: DrawingCursorSettings.maxStrokeWidth,
                divisions: 5,
                label:
                    '${localDecimal(_draft.strokeWidth.toStringAsFixed(1))} px',
                onChanged:
                    _saving
                        ? null
                        : (value) => setState(() {
                          _draft = _draft.copyWith(strokeWidth: value);
                        }),
              ),
              DropdownButtonFormField<DrawingCursorColor>(
                itemHeight: null,
                key: ValueKey(_draft.color),
                initialValue: _draft.color,
                isExpanded: true,
                decoration: InputDecoration(labelText: l10n.crosshairColour),
                selectedItemBuilder:
                    (_) => [
                      for (final color in DrawingCursorColor.values)
                        Text(
                          _colorLabel(color),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                items: [
                  for (final color in DrawingCursorColor.values)
                    DropdownMenuItem(
                      value: color,
                      child: Text(_colorLabel(color)),
                    ),
                ],
                onChanged:
                    _saving
                        ? null
                        : (value) => setState(() {
                          if (value != null) {
                            _draft = _draft.copyWith(color: value);
                          }
                        }),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed:
              _saving
                  ? null
                  : () => setState(() {
                    _draft = DrawingCursorSettings.defaults;
                    _error = null;
                  }),
          child: Text(l10n.labelDefault),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _saving ? null : _save, child: Text(l10n.save)),
      ],
    ),
  );
}

String _colorLabel(DrawingCursorColor color) => switch (color) {
  DrawingCursorColor.automatic => l10n.automaticBasedOnBackground,
  DrawingCursorColor.black => l10n.black,
  DrawingCursorColor.white => l10n.white,
  DrawingCursorColor.red => l10n.red,
  DrawingCursorColor.cyan => l10n.turquoise,
};
