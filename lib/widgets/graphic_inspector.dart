// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../editor/drawing_grip_editor.dart';
import 'drawing_layers_dialog.dart';
import 'linked_blocks.dart' show reviewDrawingChanges;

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
  scale,
  unit,
  caption,
  fontSize,
  opacity,
  radius,
  textTool;

  String get label => switch (this) {
    _Field.scale => l10n.dimensionScale,
    _Field.unit => l10n.unit,
    _Field.caption => l10n.dimensionOverride,
    _Field.fontSize => l10n.graphicFontSize,
    _Field.opacity => l10n.graphicOpacity,
    _Field.radius => l10n.graphicRadius,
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
  DrawingGeometry? get geometry => widget.graphic.geometry;
  bool get isDimension => geometry?.shape.isDimension == true;
  bool get hasRadius =>
      geometry?.shape.isArc == true || geometry?.shape == DrawingShape.circle;
  double get radius => geometry!.points[0].distanceTo(geometry!.points[1]);
  late bool smooth = geometry?.shape.isCurve ?? false;
  late int startArrow = geometry?.startArrow.index ?? 0;
  late int endArrow = geometry?.endArrow.index ?? 0;
  List<String> get arrows => [
    l10n.arrowNone,
    l10n.arrowOpen,
    l10n.arrowClosed,
    l10n.arrowFilled,
  ];
  late int cap = widget.graphic.lineCap;
  late int join = widget.graphic.lineJoin;
  late int precision = geometry?.precision ?? 1;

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
    _Field.fontSize: TextEditingController(
      text: localDecimal('${widget.graphic.fontSize}'),
    ),
    _Field.opacity: TextEditingController(
      text: localDecimal('${widget.graphic.opacity}'),
    ),
    _Field.scale: TextEditingController(
      text: localDecimal('${geometry?.scale ?? 1}'),
    ),
    _Field.unit: TextEditingController(text: geometry?.unit),
    _Field.caption: TextEditingController(text: geometry?.label),
    if (hasRadius)
      _Field.radius: TextEditingController(text: localDecimal('$radius')),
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
      var width = number(_Field.width);
      var height = number(_Field.height);
      final size = number(_Field.fontSize);
      if (width < 0 || height < 0 || size <= 0) {
        throw LocalizedFormatException(() => l10n.drawingPositiveSize);
      }
      if (old.kind == DrawingKind.text && size != old.fontSize) {
        if (width == old.width) width *= size / old.fontSize;
        if (height == old.height) height *= size / old.fontSize;
      }
      var changed = old
          .resized(width, height)
          .copyWith(
            lineCap: cap,
            lineJoin: join,
            opacity: number(_Field.opacity),
            fontSize: size,
            position: Vec2(number(_Field.x), number(_Field.y)),
            rotation: number(_Field.rotation),
            strokeWidth: number(_Field.lineWidth),
            stroke: color(_Field.strokeColour),
            fill: color(_Field.fillColour),
            text: fields[_Field.textTool]!.text,
            bold: bold,
            layerId: layerId,
            dash: pattern?.dash,
          );
      if (changed.geometry case final g?) {
        if (isDimension) {
          changed = changed.copyWith(
            geometry: g.copyWith(
              scale: number(_Field.scale),
              unit: fields[_Field.unit]!.text.trim(),
              precision: precision,
              label: fields[_Field.caption]!.text,
            ),
          );
        } else if (hasRadius) {
          final next = number(_Field.radius);
          if (next <= 0 || radius <= 0) {
            throw LocalizedFormatException(() => l10n.drawingPositiveSize);
          }
          if (next != radius) {
            final center = g.points.first;
            changed = changed.reshaped(
              g.map((p) => center + (p - center) * (next / radius)),
            );
          }
        } else if (g.shape.isChain && g.shape.isCurve != smooth) {
          final next =
              g.shape.isClosed
                  ? (smooth ? DrawingShape.closedSpline : DrawingShape.polygon)
                  : (smooth ? DrawingShape.spline : DrawingShape.polyline);
          changed = changed.reshaped(g.copyWith(shape: next));
        }
      }
      final shape = changed.geometry;
      if (shape != null && shape.shape.acceptsArrows) {
        changed = changed.copyWith(
          geometry: shape.copyWith(
            startArrow: DrawingArrow.values[startArrow],
            endArrow: DrawingArrow.values[endArrow],
          ),
        );
      }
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

  Widget choice(
    String label,
    int current,
    List<String> options,
    ValueChanged<int> update,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: DropdownButtonFormField<int>(
      initialValue: current,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final (i, name) in options.indexed)
          DropdownMenuItem(value: i, child: Text(name)),
      ],
      onChanged: (v) {
        if (v != null) setState(() => update(v));
      },
    ),
  );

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

  Iterable<Widget> section(String title, String value, List<Widget> children) {
    if (widget.graphic.kind != DrawingKind.path || isDimension) return children;
    return [
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(value, overflow: TextOverflow.ellipsis),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        childrenPadding: const EdgeInsets.only(top: 10),
        children: children,
      ),
      const SizedBox(height: 12),
    ];
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
        if (widget.graphic.kind == DrawingKind.text) ...[
          field(_Field.textTool, lines: 4),
        ],
        if (isDimension) ...[
          field(
            _Field.caption,
            hint: geometry!.dimensionText(
              widget.controller.project.documentLanguage,
            ),
          ),
          field(_Field.scale),
          field(_Field.unit),
          choice(l10n.dimensionPrecision, precision, [
            for (var i = 0; i <= 6; i++) '$i',
          ], (v) => precision = v),
        ],
        if (widget.graphic.kind == DrawingKind.text || isDimension) ...[
          field(_Field.fontSize),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.bold),
            value: bold,
            onChanged: (value) => setState(() => bold = value ?? false),
          ),
        ],
        if (isDimension ||
            geometry?.shape.isChain == true ||
            geometry?.shape.isArc == true)
          OutlinedButton(
            key: const ValueKey('edit-drawing-points'),
            onPressed: () async {
              final original = widget.graphic;
              final next = await editDrawingGrip(
                context,
                original,
                grip:
                    isDimension
                        ? original.grips().firstWhere(
                          (g) => g.kind == GripKind.point && g.index == 2,
                        )
                        : null,
              );
              if (mounted && next != null && !identical(next, original)) {
                if (!widget.controller.updateGraphic(
                  next,
                  original: original,
                )) {
                  setState(() => error = widget.controller.statusText);
                }
              }
            },
            child: Text(
              isDimension
                  ? l10n.editDimensionLine
                  : geometry!.shape.isArc
                  ? l10n.drawingAngles
                  : l10n.drawingPoints,
            ),
          ),
        ...section(
          l10n.drawingPlacement,
          localDecimal(
            '${widget.graphic.position.x.toStringAsFixed(1)} · ${widget.graphic.position.y.toStringAsFixed(1)}  ·  ${widget.graphic.width.toStringAsFixed(1)} × ${widget.graphic.height.toStringAsFixed(1)}',
          ),
          [
            Row(
              children: [
                Expanded(child: field(_Field.x)),
                const SizedBox(width: 12),
                Expanded(child: field(_Field.y)),
              ],
            ),
            if (hasRadius)
              field(_Field.radius)
            else
              Row(
                children: [
                  Expanded(child: field(_Field.width)),
                  const SizedBox(width: 12),
                  Expanded(child: field(_Field.height)),
                ],
              ),
            field(_Field.rotation),
          ],
        ),
        ...section(
          l10n.drawingAppearance,
          widget.controller.sheet.drawingLayer(layerId)?.name ??
              l10n.baseDrawingLayer,
          [
            layerPicker(
              widget.controller.sheet.drawingLayers,
              layerId,
              (id) => setState(() => layerId = id),
            ),
            const SizedBox(height: 14),
            if (widget.graphic.kind == DrawingKind.path) ...[
              if (geometry?.shape.isChain == true)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.smoothCurve),
                  value: smooth,
                  onChanged: (v) => setState(() => smooth = v ?? false),
                ),
              patternPicker(
                pattern,
                (p) => setState(() => pattern = p),
                allowInherit: false,
              ),
              const SizedBox(height: 14),
              field(_Field.lineWidth),
              field(_Field.strokeColour, hint: '#000000'),
              if (geometry?.shape.acceptsArrows == true) ...[
                choice(
                  l10n.arrowStart,
                  startArrow,
                  arrows,
                  (v) => startArrow = v,
                ),
                choice(l10n.arrowEnd, endArrow, arrows, (v) => endArrow = v),
              ],
              choice(l10n.lineCapStyle, cap, [
                l10n.capButt,
                l10n.styleRound,
                l10n.capSquare,
              ], (v) => cap = v),
              choice(l10n.lineJoinStyle, join, [
                l10n.joinMiter,
                l10n.styleRound,
                l10n.joinBevel,
              ], (v) => join = v),
            ],
            field(_Field.opacity),
            if (widget.graphic.kind != DrawingKind.image && !isDimension)
              field(_Field.fillColour, hint: '#000000'),
          ],
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(error!(), style: const TextStyle(fontSize: 14)),
          ),
        FilledButton(onPressed: save, child: Text(l10n.applyProperties)),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed:
              () => widget.controller.deleteSelection(
                review: reviewDrawingChanges(context, widget.controller),
              ),
          icon: const Icon(Icons.delete_outline),
          label: Text(l10n.removeGraphics),
        ),
      ],
    ),
  );
}
