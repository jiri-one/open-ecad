// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';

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

class _GraphicInspectorState extends State<GraphicInspector> {
  late final fields = <String, TextEditingController>{
    'X': TextEditingController(
      text: localDecimal('${widget.graphic.position.x}'),
    ),
    'Y': TextEditingController(
      text: localDecimal('${widget.graphic.position.y}'),
    ),
    l10n.width: TextEditingController(
      text: localDecimal('${widget.graphic.width}'),
    ),
    l10n.height: TextEditingController(
      text: localDecimal('${widget.graphic.height}'),
    ),
    l10n.rotation: TextEditingController(
      text: localDecimal('${widget.graphic.rotation}'),
    ),
    l10n.lineWidth: TextEditingController(
      text: localDecimal('${widget.graphic.strokeWidth}'),
    ),
    l10n.strokeColour: TextEditingController(text: widget.graphic.stroke ?? ''),
    l10n.fillColour: TextEditingController(text: widget.graphic.fill ?? ''),
    l10n.textTool: TextEditingController(text: widget.graphic.text),
  };
  late bool bold = widget.graphic.bold;
  String? error;

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  void save() {
    try {
      double number(String key) {
        final value = double.tryParse(fields[key]!.text.replaceAll(',', '.'));
        if (value == null || !value.isFinite) {
          throw FormatException(l10n.enterValidNumbers);
        }
        return value;
      }

      String? color(String key) {
        final value = fields[key]!.text.trim();
        if (value.isEmpty) return null;
        if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
          throw FormatException(l10n.enterAColourAsRrggbbOrClear);
        }
        return value;
      }

      final old = widget.graphic;
      final width = number(l10n.width);
      final height = number(l10n.height);
      final sx = old.width == 0 ? 1.0 : width / old.width;
      final sy = old.height == 0 ? 1.0 : height / old.height;
      final changed = old.copyWith(
        position: Vec2(number('X'), number('Y')),
        width: width,
        height: height,
        rotation: number(l10n.rotation),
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
        strokeWidth: number(l10n.lineWidth),
        stroke: color(l10n.strokeColour),
        fill: color(l10n.fillColour),
        text: fields[l10n.textTool]!.text,
        bold: bold,
      );
      requireValidDrawingElement(changed);
      if (!widget.controller.updateGraphic(changed)) {
        setState(() => error = widget.controller.status);
      }
    } on FormatException catch (e) {
      setState(() => error = e.message);
    } on EcadException catch (e) {
      setState(() => error = e.message);
    }
  }

  Widget field(String label, {int lines = 1, String? hint}) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextField(
      controller: fields[label],
      enabled:
          !(widget.graphic.kind == DrawingKind.path &&
              ((label == l10n.width && widget.graphic.width == 0) ||
                  (label == l10n.height && widget.graphic.height == 0))),
      minLines: lines,
      maxLines: lines,
      cursorOpacityAnimates: false,
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(labelText: label, hintText: hint),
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
      const SizedBox(height: 24),
      if (widget.graphic.kind == DrawingKind.text) ...[
        field(l10n.textTool, lines: 4),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.bold),
          value: bold,
          onChanged: (value) => setState(() => bold = value ?? false),
        ),
      ],
      Row(
        children: [
          Expanded(child: field('X')),
          const SizedBox(width: 12),
          Expanded(child: field('Y')),
        ],
      ),
      Row(
        children: [
          Expanded(child: field(l10n.width)),
          const SizedBox(width: 12),
          Expanded(child: field(l10n.height)),
        ],
      ),
      field(l10n.rotation),
      if (widget.graphic.kind == DrawingKind.path) ...[
        field(l10n.lineWidth),
        field(l10n.strokeColour, hint: '#000000'),
      ],
      if (widget.graphic.kind != DrawingKind.image)
        field(l10n.fillColour, hint: '#000000'),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(error!, style: const TextStyle(fontSize: 14)),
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
