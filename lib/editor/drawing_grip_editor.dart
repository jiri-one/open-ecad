// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math' as math;

import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';

String drawingGripLabel(DrawingElement element, DrawingGrip grip) {
  final shape = element.geometry?.shape;
  return switch (grip.kind) {
    GripKind.turn => l10n.drawingTurnGrip,
    GripKind.radius => l10n.drawingRadiusGrip,
    GripKind.point when shape?.isArc == true =>
      grip.index == 1 ? l10n.drawingStartGrip : l10n.drawingEndGrip,
    GripKind.point when shape?.isDimension == true && grip.index == 2 =>
      l10n.drawingOffsetGrip,
    GripKind.point => l10n.drawingPointGrip(grip.index + 1),
    GripKind.edge => [
      l10n.drawingSizeGrip,
      if (grip.x != 0) grip.x < 0 ? l10n.left : l10n.right,
      if (grip.y != 0) grip.y < 0 ? l10n.top : l10n.bottom,
    ].join(' · '),
  };
}

Future<DrawingElement?> editDrawingGrip(
  BuildContext context,
  DrawingElement element, {
  DrawingGrip? grip,
}) {
  final geometry = element.geometry;
  final arc =
      geometry?.shape.isArc == true &&
      (grip == null || grip.kind == GripKind.point);
  final title =
      grip != null
          ? drawingGripLabel(element, grip)
          : arc
          ? l10n.drawingAngles
          : l10n.drawingPoints;
  final edits = <String, String>{};
  LocalizedText? error;

  Vec2 offset(int index) => geometry!.points[index] - geometry.points.first;
  double angle(int index) {
    final v = offset(index);
    return (math.atan2(v.y, v.x) * 180 / math.pi + element.rotation) % 360;
  }

  double number(String key, double initial) =>
      edits.containsKey(key) ? parseDecimal(edits[key]!) : initial;
  Vec2 coordinate(int i, Vec2 point) =>
      Vec2(number('point-$i-x', point.x), number('point-$i-y', point.y));

  DrawingElement result() {
    if (edits.isEmpty) return element;
    if (arc) {
      final center = geometry!.points.first;
      final points = [center];
      for (final i in [1, 2]) {
        final original = angle(i);
        final delta =
            number(i == 1 ? 'arc-start' : 'arc-end', original) - original;
        points.add(
          delta % 360 == 0
              ? geometry.points[i]
              : center + offset(i).rotated(delta % 360),
        );
      }
      if (!DrawingGeometry.validArc(center, points[1], points[2])) {
        throw LocalizedFormatException(() => l10n.drawingArcDirection);
      }
      if (points[1] == geometry.points[1] && points[2] == geometry.points[2]) {
        return element;
      }
      return element.reshaped(geometry.copyWith(points: points));
    }
    if (grip != null) {
      if (grip.kind == GripKind.turn) {
        return element.turned(number('rotation', element.rotation));
      }
      if (grip.kind == GripKind.radius) {
        final radius = number('radius', offset(1).length);
        if (radius <= 0) {
          throw LocalizedFormatException(() => l10n.drawingPositiveSize);
        }
        if (radius == offset(1).length) return element;
        return element.pullGrip(
          grip,
          element.toSheet(geometry!.points.first + Vec2(radius, 0)),
        );
      }
      return element.pullGrip(grip, coordinate(grip.index, grip.position));
    }
    final points = [...geometry!.points];
    var changed = false;
    for (var i = 0; i < points.length; i++) {
      final previous = element.toSheet(points[i]);
      final next = coordinate(i, previous);
      if (next == previous) continue;
      points[i] = (next - element.position).rotated(-element.rotation);
      changed = true;
    }
    if (!changed) return element;
    if (points.every((p) => p == points.first)) {
      throw LocalizedFormatException(() => l10n.drawingPositiveSize);
    }
    return element.reshaped(geometry.copyWith(points: points));
  }

  Widget field(String name, String label, double value) => TextFormField(
    key: ValueKey(name),
    decoration: InputDecoration(labelText: label),
    initialValue: edits[name] ?? localDecimal('$value'),
    onChanged: (s) => edits[name] = s,
  );
  Widget row(int i, Vec2 p) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Expanded(child: field('point-$i-x', 'X ${i + 1}', p.x)),
        const SizedBox(width: 12),
        Expanded(child: field('point-$i-y', 'Y ${i + 1}', p.y)),
      ],
    ),
  );

  return showDialog<DrawingElement>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, refresh) {
            void apply() {
              try {
                final value = result();
                requireValidDrawingElement(value);
                Navigator.pop(context, value);
              } on FormatException catch (e) {
                refresh(() => error = () => e.message);
              } on EcadException catch (e) {
                refresh(() => error = () => e.message);
              }
            }

            return AlertDialog(
              scrollable: true,
              title: Text(title),
              content: SizedBox(
                width: 390,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (arc) ...[
                      field('arc-start', l10n.drawingAngleStart, angle(1)),
                      const SizedBox(height: 12),
                      field('arc-end', l10n.drawingAngleEnd, angle(2)),
                    ] else if (grip == null)
                      SizedBox(
                        height: math.min(
                          math.min(
                            360.0,
                            MediaQuery.sizeOf(context).height * .45,
                          ),
                          geometry!.points.length * 82.0,
                        ),
                        child: ListView.builder(
                          itemCount: geometry.points.length,
                          itemBuilder:
                              (_, i) =>
                                  row(i, element.toSheet(geometry.points[i])),
                        ),
                      )
                    else if (grip.kind == GripKind.turn)
                      field('rotation', l10n.rotation, element.rotation)
                    else if (grip.kind == GripKind.radius)
                      field('radius', l10n.graphicRadius, offset(1).length)
                    else
                      row(grip.index, grip.position),
                    if (error != null)
                      Text(
                        error!(),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                FilledButton(onPressed: apply, child: Text(l10n.save)),
              ],
            );
          },
        ),
  );
}
