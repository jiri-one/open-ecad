// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../services/interface_preferences.dart';

Future<void> showInterfaceSettingsDialog(
  BuildContext context, {
  required InterfacePreferences preferences,
}) async {
  try {
    await showDialog<void>(
      context: context,
      builder: (_) => InterfaceSettingsDialog(preferences: preferences),
    );
  } finally {
    preferences.preview(null);
  }
}

class InterfaceSettingsDialog extends StatefulWidget {
  const InterfaceSettingsDialog({super.key, required this.preferences});
  final InterfacePreferences preferences;

  @override
  State<InterfaceSettingsDialog> createState() =>
      _InterfaceSettingsDialogState();
}

class _InterfaceSettingsDialogState extends State<InterfaceSettingsDialog> {
  String _language = '';
  double _draft = 1;
  bool _loading = true, _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await widget.preferences.load();
      if (!mounted) return;
      setState(() {
        _draft = widget.preferences.scale;
        _language = widget.preferences.language ?? '';
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = l10n.couldNotLoadSettingsTryReopeningThe;
      });
    }
  }

  void _preview(double value) {
    setState(() => _draft = value);
    widget.preferences.preview(value);
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.preferences.save(
        _draft,
        language:
            (_language == (widget.preferences.language ?? ''))
                ? null
                : _language,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = l10n.couldNotSaveSettingsTryAgain;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(l10n.interfaceLanguageAndFont),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_loading)
              DropdownButtonFormField<String>(
                key: const ValueKey('interface-language'),
                initialValue: _language,
                decoration: InputDecoration(labelText: l10n.language),
                items: [
                  DropdownMenuItem(value: '', child: Text(l10n.systemLanguage)),
                  for (final language in Languages.supported)
                    DropdownMenuItem(
                      value: language,
                      child: Text(translations(language).languageName),
                    ),
                ],
                onChanged:
                    _saving
                        ? null
                        : (value) => setState(() => _language = value!),
              ),
            const SizedBox(height: 16),
            Text(l10n.defaultSizeFollowsSystemSettingsYouCan),
            const SizedBox(height: 16),
            Text(l10n.fontMagnification((_draft * 100).round())),
            Slider(
              key: const ValueKey('interface-text-scale'),
              value: _draft,
              min: InterfacePreferences.minScale,
              max: InterfacePreferences.maxScale,
              divisions: 20,
              label: '${(_draft * 100).round()} %',
              onChanged: _loading || _saving ? null : _preview,
            ),
            Text(l10n.pumpSupplyExample),
            const SizedBox(height: 12),
            Text(l10n.appliesToAllProjectsDrawingScaleAnd),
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
      actions: [
        TextButton(
          onPressed: _loading || _saving ? null : () => _preview(1),
          child: Text(l10n.systemDefault),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _loading || _saving ? null : _save,
          child: Text(l10n.save),
        ),
      ],
    ),
  );
}
