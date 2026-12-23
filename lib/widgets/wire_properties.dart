// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';

Future<void> showWireProperties(
  BuildContext context,
  FrameEditGuard guard,
  Wire wire,
) {
  return showDialog<void>(
    context: context,
    builder: (_) => _Properties(guard, wire),
  );
}

class _Properties extends StatefulWidget {
  const _Properties(this.guard, this.wire);
  final FrameEditGuard guard;
  final Wire wire;

  @override
  State<_Properties> createState() => _PropertiesState();
}

class _PropertiesState extends State<_Properties> {
  final form = GlobalKey<FormState>();
  late final resolver = ProjectResolver(widget.guard.project);
  late String section = localDecimal(
    widget.wire.crossSectionMm2?.toString() ?? '',
  );
  late String color = widget.wire.colorCode ?? '';
  late String category = widget.wire.wireClass ?? '';
  WireProperties? properties;
  String? failure;

  EditorController get app => widget.guard.app;
  bool get current =>
      widget.guard.current &&
      app.activeSheetId == widget.guard.sheetId &&
      app.selectedIds.singleOrNull == widget.wire.id;
  bool get editable =>
      !widget.wire.isAutomatic &&
      !app.readOnly &&
      !app.showingProposal &&
      !app.sheet.locked;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    final index = WirePropertyIndex(widget.guard.project);
    await Future<void>.delayed(Duration.zero);
    if (!mounted || !widget.guard.current) return;
    final clock = Stopwatch()..start();
    for (final _ in index.prepare(sheetId: widget.guard.sheetId)) {
      if (clock.elapsedMicroseconds < 4000) continue;
      await Future<void>.delayed(Duration.zero);
      if (!mounted || !widget.guard.current) return;
      clock.reset();
    }
    setState(
      () =>
          properties = index.ofWire(
            widget.wire.id,
            sheetId: widget.guard.sheetId,
          ),
    );
  }

  double? get size => double.tryParse(section.trim().replaceAll(',', '.'));

  String? _label(String text) => text.trim().isEmpty ? null : text.trim();

  void _save() {
    if (!current) {
      setState(() {});
      return;
    }
    if (!editable || !form.currentState!.validate()) return;
    final updated = widget.wire.copyWith(
      crossSectionMm2: section.trim().isEmpty ? null : size,
      colorCode: _label(color),
      wireClass: _label(category),
    );
    if (app.executeEdit(
      [UpdateWire(widget.guard.sheetId!, updated)],
      () => l10n.wirePropertiesChanged,
      expectedRevision: widget.guard.project.revision,
    )) {
      Navigator.pop(context);
    } else {
      setState(() => failure = app.status);
    }
  }

  Widget _value<T extends Object>(String title, WireValue<T>? field) {
    String format(T value) =>
        value is double ? localDecimal(value.toString()) : value.toString();
    String from(WireSource<T> source) => l10n.wireConnectedValue(
      format(source.value),
      fullPageDesignation(resolver.sheets[source.sheetId]!),
      source.sheetId,
      source.wireId,
    );
    final value = switch (field?.origin) {
      null => l10n.wireUnspecified,
      WireOrigin.local => l10n.wireLocalValue(format(field!.source.value)),
      WireOrigin.connected || WireOrigin.conflict => from(field!.source),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelLarge),
          if (field?.origin == WireOrigin.conflict) Text(l10n.wireNoAgreement),
          Text(value),
          if (field?.conflict case final other?)
            Text(
              l10n.wireConflictingValue(from(other)),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }

  // Flutter's single-line formatter strips LF before the validator can reject a paste.
  Widget _input(
    String label,
    String value,
    ValueChanged<String> change,
    String? Function(String?) validate, {
    TextInputType keyboard = TextInputType.text,
  }) => TextFormField(
    initialValue: value,
    minLines: 1,
    maxLines: 2,
    keyboardType: keyboard,
    textInputAction: TextInputAction.done,
    decoration: InputDecoration(errorMaxLines: 4, labelText: label),
    onChanged: change,
    validator: validate,
  );

  Widget _content(WireProperties values) => Form(
    key: form,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.wireCurrentValues,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        _value(l10n.wireSection, values.crossSectionMm2),
        _value(l10n.wireColourCode, values.colorCode),
        _value(l10n.wireClass, values.wireClass),
        if (editable) ...[
          const Divider(height: 24),
          Text(l10n.wireLocalHint),
          const SizedBox(height: 14),
          _input(l10n.wireSection, section, (v) => section = v, (_) {
            final n = size;
            if (section.trim().isEmpty ||
                (n != null && n > 0 && n <= ProjectLimits.maxCoordinate)) {
              return null;
            }
            return Msg.invalidWireCrossSection.render();
          }, keyboard: const TextInputType.numberWithOptions(decimal: true)),
          const SizedBox(height: 12),
          _input(
            l10n.wireColourCode,
            color,
            (v) => color = v,
            (_) =>
                Wire.validLabel(_label(color), ProjectLimits.maxWireColor)
                    ? null
                    : Msg.invalidWireColor.render(),
          ),
          const SizedBox(height: 12),
          _input(
            l10n.wireClass,
            category,
            (v) => category = v,
            (_) =>
                Wire.validLabel(_label(category), ProjectLimits.maxWireClass)
                    ? null
                    : Msg.invalidWireClass.render(),
          ),
          if (failure case final message?)
            Text(
              message,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) {
      final ready = current && properties != null;
      return AlertDialog(
        title: Text(l10n.wireProperties),
        scrollable: true,
        content: SizedBox(
          width: 460,
          child:
              !current
                  ? Text(FrameEditGuard.staleMessage)
                  : ready
                  ? _content(properties!)
                  : const LinearProgressIndicator(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(ready && editable ? l10n.cancel : l10n.close),
          ),
          if (ready && editable)
            FilledButton(onPressed: _save, child: Text(l10n.apply)),
        ],
      );
    },
  );
}
