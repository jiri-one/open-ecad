// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import 'drawing_layers_dialog.dart';

String graphicKindLabel(DrawingKind kind) => switch (kind) {
  DrawingKind.path => l10n.vectorGraphics,
  DrawingKind.text => l10n.textTool,
  DrawingKind.image => l10n.image,
};

class GraphicInspector extends StatefulWidget {
  const GraphicInspector({
    super.key,
    required this.graphic,
    required this.controller,
  });
  final DrawingElement graphic;
  final EditorController controller;

  @override
  State<GraphicInspector> createState() => _GraphicInspectorState();
}

enum _Field {
  x,
  y,
  width,
  height,
  rotation,
  lineWidth,
  strokeColour,
  fillColour,
  textTool;

  String get label => switch (this) {
    _Field.x => 'X',
    _Field.y => 'Y',
    _Field.width => l10n.width,
    _Field.height => l10n.height,
    _Field.rotation => l10n.rotation,
    _Field.lineWidth => l10n.lineWidth,
    _Field.strokeColour => l10n.strokeColour,
    _Field.fillColour => l10n.fillColour,
    _Field.textTool => l10n.textTool,
  };
}

class _GraphicInspectorState extends State<GraphicInspector> {
  late final fields = <_Field, TextEditingController>{
    _Field.x: TextEditingController(
      text: localDecimal('${widget.graphic.position.x}'),
    ),
    _Field.y: TextEditingController(
      text: localDecimal('${widget.graphic.position.y}'),
    ),
    _Field.width: TextEditingController(
      text: localDecimal('${widget.graphic.width}'),
    ),
    _Field.height: TextEditingController(
      text: localDecimal('${widget.graphic.height}'),
    ),
    _Field.rotation: TextEditingController(
      text: localDecimal('${widget.graphic.rotation}'),
    ),
    _Field.lineWidth: TextEditingController(
      text: localDecimal('${widget.graphic.strokeWidth}'),
    ),
    _Field.strokeColour: TextEditingController(
      text: widget.graphic.stroke ?? '',
    ),
    _Field.fillColour: TextEditingController(text: widget.graphic.fill ?? ''),
    _Field.textTool: TextEditingController(text: widget.graphic.text),
  };
  late bool bold = widget.graphic.bold;
  late String layerId = widget.graphic.layerId;
  late StrokePattern? pattern =
      StrokePattern.values
          .where((p) => p.dash.join(',') == widget.graphic.dash.join(','))
          .firstOrNull;
  LocalizedText? error;

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  void save() {
    try {
      double number(_Field key) => parseDecimal(fields[key]!.text);

      String? color(_Field key) {
        final value = fields[key]!.text.trim();
        if (value.isEmpty) return null;
        if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
          throw LocalizedFormatException(
            () => l10n.enterAColourAsRrggbbOrClear,
          );
        }
        return value;
      }

      final old = widget.graphic;
      final width = number(_Field.width);
      final height = number(_Field.height);
      final sx = old.width == 0 ? 1.0 : width / old.width;
      final sy = old.height == 0 ? 1.0 : height / old.height;
      final changed = old.copyWith(
        position: Vec2(number(_Field.x), number(_Field.y)),
        width: width,
        height: height,
        rotation: number(_Field.rotation),
        path:
            old.path
                .map(
                  (segment) => PathSegment(
                    verb: segment.verb,
                    points:
                        segment.points
                            .map((p) => Vec2(p.x * sx, p.y * sy))
                            .toList(),
                  ),
                )
                .toList(),
        strokeWidth: number(_Field.lineWidth),
        stroke: color(_Field.strokeColour),
        fill: color(_Field.fillColour),
        text: fields[_Field.textTool]!.text,
        bold: bold,
        layerId: layerId,
        dash: pattern?.dash,
      );
      requireValidDrawingElement(changed);
      if (!widget.controller.updateGraphic(changed, original: old)) {
        setState(() => error = widget.controller.statusText);
      }
    } on FormatException catch (e) {
      setState(() => error = () => e.message);
    } on EcadException catch (e) {
      setState(() => error = () => e.message);
    }
  }

  Widget field(_Field key, {int lines = 1, String? hint}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: fields[key],
      enabled:
          !(widget.graphic.kind == DrawingKind.path &&
              ((key == _Field.width && widget.graphic.width == 0) ||
                  (key == _Field.height && widget.graphic.height == 0))),
      minLines: lines,
      maxLines: lines,
      cursorOpacityAnimates: false,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(labelText: key.label, hintText: hint),
      onSubmitted: lines == 1 ? (_) => save() : null,
    ),
  );

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      Text(
        graphicKindLabel(widget.graphic.kind),
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      Text(
        l10n.graphicObjectWithoutElectricalTerminals,
        style: TextStyle(fontSize: 13),
      ),
      const SizedBox(height: 18),
      layerPicker(
        widget.controller.sheet.drawingLayers,
        layerId,
        (id) => setState(() => layerId = id),
      ),
      const SizedBox(height: 14),
      if (widget.graphic.kind == DrawingKind.text) ...[
        field(_Field.textTool, lines: 4),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.bold),
          value: bold,
          onChanged: (value) => setState(() => bold = value ?? false),
        ),
      ],
      Row(
        children: [
          Expanded(child: field(_Field.x)),
          const SizedBox(width: 12),
          Expanded(child: field(_Field.y)),
        ],
      ),
      Row(
        children: [
          Expanded(child: field(_Field.width)),
          const SizedBox(width: 12),
          Expanded(child: field(_Field.height)),
        ],
      ),
      field(_Field.rotation),
      if (widget.graphic.kind == DrawingKind.path) ...[
        patternPicker(
          pattern,
          (p) => setState(() => pattern = p),
          allowInherit: false,
        ),
        const SizedBox(height: 14),
        field(_Field.lineWidth),
        field(_Field.strokeColour, hint: '#000000'),
      ],
      if (widget.graphic.kind != DrawingKind.image)
        field(_Field.fillColour, hint: '#000000'),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(error!(), style: const TextStyle(fontSize: 14)),
        ),
      FilledButton(onPressed: save, child: Text(l10n.applyProperties)),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        onPressed: widget.controller.deleteSelection,
        icon: const Icon(Icons.delete_outline),
        label: Text(l10n.removeGraphics),
      ),
    ],
  );
}
