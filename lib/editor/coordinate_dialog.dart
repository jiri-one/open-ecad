// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';

enum PointAction { apply, base, reset }

typedef CoordinateEntry =
    ({Vec2? point, double? incrementMm, bool gridUnits, PointAction action});

class CoordinateDialog extends StatefulWidget {
  const CoordinateDialog({
    super.key,
    required this.coordinates,
    required this.incrementMm,
    required this.gridUnits,
    required this.last,
    required this.pickingBase,
  });

  final SheetCoordinates coordinates;
  final double? incrementMm;
  final bool gridUnits;
  final Vec2? last;
  final bool pickingBase;

  @override
  State<CoordinateDialog> createState() => _CoordinateDialogState();
}

class _CoordinateDialogState extends State<CoordinateDialog> {
  late final step = TextEditingController(
    text:
        widget.incrementMm == null
            ? ''
            : localDecimal(widget.incrementMm.toString()),
  );
  final input = TextEditingController();
  late bool gridUnits = widget.gridUnits;
  String? pointError, stepError;

  @override
  void dispose() {
    input.dispose();
    step.dispose();
    super.dispose();
  }

  void _submit(PointAction action) {
    final coords = widget.coordinates;
    final length = step.text.trim();
    final mm = double.tryParse(length.replaceAll(',', '.'));
    final text = input.text.trim();
    final point = coords.parse(text, last: widget.last);
    setState(() {
      stepError =
          length.isNotEmpty && coords.stepUnits(mm) == null
              ? l10n.cursorBadIncrement
              : null;
      pointError =
          action != PointAction.reset &&
                  text.isNotEmpty &&
                  (point == null || !coords.contains(point))
              ? l10n.cursorBadPoint
              : null;
    });
    if (pointError != null || stepError != null) return;
    Navigator.pop<CoordinateEntry>(context, (
      point: point,
      incrementMm: mm,
      gridUnits: gridUnits,
      action: action,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final coords = widget.coordinates;
    final base = coords.base * coords.transform.mmPerUnit;
    final apply = widget.pickingBase ? PointAction.base : PointAction.apply;
    return AlertDialog(
      title: Text(l10n.coordinateEntry),
      scrollable: true,
      content: SizedBox(
        width: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.cursorBaseReading(
                SheetCoordinates.shown(base.x),
                SheetCoordinates.shown(base.y),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey('coordinate-point'),
              controller: input,
              autofocus: true,
              onSubmitted: (_) => _submit(apply),
              decoration: InputDecoration(
                labelText: l10n.cursorPointMm,
                errorText: pointError,
                errorMaxLines: 3,
              ),
            ),
            const SizedBox(height: 8),
            Text(l10n.cursorHelp),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('coordinate-step'),
              controller: step,
              onSubmitted: (_) => _submit(apply),
              decoration: InputDecoration(
                labelText: l10n.cursorIncrement,
                helperText: l10n.cursorStepHint,
                helperMaxLines: 2,
                errorText: stepError,
                errorMaxLines: 3,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: gridUnits,
              title: Text(l10n.cursorGridUnits),
              onChanged: (v) => setState(() => gridUnits = v!),
            ),
            Wrap(
              children: [
                if (!widget.pickingBase)
                  TextButton(
                    onPressed: () => _submit(PointAction.base),
                    child: Text(l10n.cursorBaseHere),
                  ),
                if (base != Vec2.zero)
                  TextButton(
                    onPressed: () => _submit(PointAction.reset),
                    child: Text(l10n.cursorBaseReset),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => _submit(apply),
          child: Text(widget.pickingBase ? l10n.cursorBaseHere : l10n.apply),
        ),
      ],
    );
  }
}
