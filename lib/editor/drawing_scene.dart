// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';

import 'drawing_graphics.dart';
import 'schematic_selection.dart';
import 'spatial_index.dart';

class DrawingScene {
  final graphics = <String, DrawingVisual>{};
  final selection = SelectionIndex();
  final _sources = <String, (DrawingElement, DrawingLayer?)>{};
  final _order = <String, int>{};
  final _index = SpatialIndex<String>();
  Rect? _area;
  List<String> _visible = const [];
  Picture? _picture;
  (Color, Color, bool, double, String?)? _style;

  void update(Sheet sheet) {
    final old = _sources.keys.toSet();
    for (final (order, element)
        in sheet.visibleGraphics(resolveStyles: false).indexed) {
      final id = element.id;
      old.remove(id);
      final layer = sheet.drawingLayer(element.layerId);
      final source = (element, layer);
      if (_sources[id] != source) {
        selection.removeGraphic(id);
        graphics[id]?.dispose();
        final visual = DrawingVisual(layer?.resolve(element) ?? element);
        graphics[id] = visual;
        _sources[id] = source;
        _index.insert(id, visual.searchBounds);
        if (layer?.editable ?? true) selection.addGraphic(visual);
        _area = null;
      }
      if (_order[id] != order) _area = null;
      _order[id] = order;
      selection.reorderGraphic(id, order);
    }
    for (final id in old) {
      _sources.remove(id);
      graphics.remove(id)!.dispose();
      selection.removeGraphic(id);
      _index.remove(id);
      _order.remove(id);
      _area = null;
    }
    if (_area == null) invalidatePicture();
  }

  Set<String> query(Rect area) => _index.query(area);

  void paint(
    Canvas canvas,
    Rect area, {
    required Color ink,
    required Color paper,
    required bool highContrast,
    required double scale,
    required DrawingImageCache images,
    required Map<String, Vec2> positions,
    String? previewId,
  }) {
    if (graphics.isEmpty) return;
    if (area != _area) {
      _area = area;
      _visible = query(area).toList()..sort(_compare);
      invalidatePicture();
    }
    final hidden = graphics.containsKey(previewId) ? previewId : null;
    void draw(Canvas target, Iterable<String> ids) {
      for (final id in ids) {
        if (id == hidden) continue;
        final visual = graphics[id]!;
        visual.paint(
          target,
          ink: ink,
          paper: paper,
          highContrast: highContrast,
          displayScale: scale,
          position: positions[id],
          image: images.imageFor(visual.element),
        );
      }
    }

    final moving = positions.keys.where(graphics.containsKey);
    if (moving.isNotEmpty) {
      // Moving objects keep their position in the layer stack.
      draw(canvas, {..._visible, ...moving}.toList()..sort(_compare));
      return;
    }
    final style = (ink, paper, highContrast, scale, hidden);
    if (_picture == null || _style != style) {
      invalidatePicture();
      final recorder = PictureRecorder();
      draw(Canvas(recorder, area), _visible);
      _picture = recorder.endRecording();
      _style = style;
    }
    canvas.drawPicture(_picture!);
  }

  int _compare(String a, String b) => _order[a]!.compareTo(_order[b]!);

  void invalidatePicture() {
    _picture?.dispose();
    _picture = null;
  }

  void dispose() {
    invalidatePicture();
    for (final visual in graphics.values) {
      visual.dispose();
    }
  }
}
