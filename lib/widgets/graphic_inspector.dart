// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/property_draft.dart';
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

class _GraphicDraft extends PropertyDraft {
  _GraphicDraft(EditorController app, this.graphic)
    : super(app, app.activeSheetId, graphic.id);
  final DrawingElement graphic;

  @override
  bool get current =>
      app.activeSheetId == sheetId &&
      identical(app.sheet.graphicById(objectId), graphic);

  DrawingGeometry? get geometry => graphic.geometry;
  bool get isDimension => geometry?.shape.isDimension == true;
  bool get hasRadius =>
      geometry?.shape.isArc == true || geometry?.shape == DrawingShape.circle;
  double get radius => geometry!.points[0].distanceTo(geometry!.points[1]);
  late bool smooth = geometry?.shape.isCurve ?? false;
  late int startArrow = geometry?.startArrow.index ?? 0;
  late int endArrow = geometry?.endArrow.index ?? 0;
  late int cap = graphic.lineCap;
  late int join = graphic.lineJoin;
  late int precision = geometry?.precision ?? 1;

  late final originalText = <_Field, String>{
    _Field.x: localDecimal('${graphic.position.x}'),
    _Field.y: localDecimal('${graphic.position.y}'),
    _Field.width: localDecimal('${graphic.width}'),
    _Field.height: localDecimal('${graphic.height}'),
    _Field.rotation: localDecimal('${graphic.rotation}'),
    _Field.lineWidth: localDecimal('${graphic.strokeWidth}'),
    _Field.strokeColour: graphic.stroke ?? '',
    _Field.fillColour: graphic.fill ?? '',
    _Field.textTool: graphic.text,
    _Field.fontSize: localDecimal('${graphic.fontSize}'),
    _Field.opacity: localDecimal('${graphic.opacity}'),
    _Field.scale: localDecimal('${geometry?.scale ?? 1}'),
    _Field.unit: geometry?.unit ?? '',
    _Field.caption: geometry?.label ?? '',
    if (hasRadius) _Field.radius: localDecimal('$radius'),
  };
  late final fields = originalText.map(
    (key, text) => MapEntry(key, TextEditingController(text: text)),
  );
  late bool bold = graphic.bold;
  late String layerId = graphic.layerId;
  late final originalPattern =
      StrokePattern.values
          .where((p) => p.dash.join(',') == graphic.dash.join(','))
          .firstOrNull;
  late StrokePattern? pattern = originalPattern;

  @override
  bool get changed =>
      fields.entries.any((e) => e.value.text != originalText[e.key]) ||
      bold != graphic.bold ||
      layerId != graphic.layerId ||
      pattern != originalPattern ||
      smooth != (geometry?.shape.isCurve ?? false) ||
      startArrow != (geometry?.startArrow.index ?? 0) ||
      endArrow != (geometry?.endArrow.index ?? 0) ||
      cap != graphic.lineCap ||
      join != graphic.lineJoin ||
      precision != (geometry?.precision ?? 1);

  @override
  void resetFields() {
    for (final entry in fields.entries) {
      entry.value.text = originalText[entry.key]!;
    }
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
  }

  @override
  bool commit() {
    double number(_Field key) => parseDecimal(fields[key]!.text);

    String? color(_Field key) {
      final value = fields[key]!.text.trim();
      if (value.isEmpty) return null;
      if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) {
        throw LocalizedFormatException(() => l10n.enterAColourAsRrggbbOrClear);
      }
      return value;
    }

    final old = graphic;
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
    return app.updateGraphic(changed, original: old);
  }
}

class _GraphicInspectorState extends State<GraphicInspector> {
  late final draft = PropertyDraft.attach(
    widget.controller,
    widget.controller.activeSheetId,
    widget.graphic.id,
    () => _GraphicDraft(widget.controller, widget.graphic),
  );
  List<String> get arrows => [
    l10n.arrowNone,
    l10n.arrowOpen,
    l10n.arrowClosed,
    l10n.arrowFilled,
  ];

  @override
  void dispose() {
    draft.detach();
    super.dispose();
  }

  void save() => setState(() => draft.apply());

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
      controller: draft.fields[key],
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
    if (widget.graphic.kind != DrawingKind.path || draft.isDimension) {
      return children;
    }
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
        if (draft.isDimension) ...[
          field(
            _Field.caption,
            hint: draft.geometry!.dimensionText(
              widget.controller.project.documentLanguage,
            ),
          ),
          field(_Field.scale),
          field(_Field.unit),
          choice(l10n.dimensionPrecision, draft.precision, [
            for (var i = 0; i <= 6; i++) '$i',
          ], (v) => draft.precision = v),
        ],
        if (widget.graphic.kind == DrawingKind.text || draft.isDimension) ...[
          field(_Field.fontSize),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.bold),
            value: draft.bold,
            onChanged: (value) => setState(() => draft.bold = value ?? false),
          ),
        ],
        if (draft.isDimension ||
            draft.geometry?.shape.isChain == true ||
            draft.geometry?.shape.isArc == true)
          OutlinedButton(
            key: const ValueKey('edit-drawing-points'),
            onPressed: () async {
              final original = widget.graphic;
              final next = await editDrawingGrip(
                context,
                original,
                grip:
                    draft.isDimension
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
                  setState(() => draft.error = widget.controller.statusText);
                }
              }
            },
            child: Text(
              draft.isDimension
                  ? l10n.editDimensionLine
                  : draft.geometry!.shape.isArc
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
            if (draft.hasRadius)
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
          widget.controller.sheet.drawingLayer(draft.layerId)?.name ??
              l10n.baseDrawingLayer,
          [
            layerPicker(
              widget.controller.sheet.drawingLayers,
              draft.layerId,
              (id) => setState(() => draft.layerId = id),
            ),
            const SizedBox(height: 14),
            if (widget.graphic.kind == DrawingKind.path) ...[
              if (draft.geometry?.shape.isChain == true)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.smoothCurve),
                  value: draft.smooth,
                  onChanged: (v) => setState(() => draft.smooth = v ?? false),
                ),
              patternPicker(
                draft.pattern,
                (p) => setState(() => draft.pattern = p),
                allowInherit: false,
              ),
              const SizedBox(height: 14),
              field(_Field.lineWidth),
              field(_Field.strokeColour, hint: '#000000'),
              if (draft.geometry?.shape.acceptsArrows == true) ...[
                choice(
                  l10n.arrowStart,
                  draft.startArrow,
                  arrows,
                  (v) => draft.startArrow = v,
                ),
                choice(
                  l10n.arrowEnd,
                  draft.endArrow,
                  arrows,
                  (v) => draft.endArrow = v,
                ),
              ],
              choice(l10n.lineCapStyle, draft.cap, [
                l10n.capButt,
                l10n.styleRound,
                l10n.capSquare,
              ], (v) => draft.cap = v),
              choice(l10n.lineJoinStyle, draft.join, [
                l10n.joinMiter,
                l10n.styleRound,
                l10n.joinBevel,
              ], (v) => draft.join = v),
            ],
            field(_Field.opacity),
            if (widget.graphic.kind != DrawingKind.image && !draft.isDimension)
              field(_Field.fillColour, hint: '#000000'),
          ],
        ),
        if (draft.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(draft.error!(), style: const TextStyle(fontSize: 14)),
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
