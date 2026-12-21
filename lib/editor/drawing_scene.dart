// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui';

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show setEquals;

import 'drawing_graphics.dart';
import 'schematic_selection.dart';
import 'spatial_index.dart';

class DrawingScene {
  final graphics = <String, DrawingVisual>{};
  final selection = SelectionIndex();
  final _sources = <String, (DrawingElement, DrawingLayer?, String?)>{};
  final _order = <String, int>{};
  final _index = SpatialIndex<String>();
  Rect? _area;
  List<String> _visible = const [];
  Set<String> _moving = const {};
  final _runs = <({Picture? picture, String? moving})>[];
  (Color, Color, bool, double, String?)? _style;

  void update(Sheet sheet, {String? language}) {
    final old = _sources.keys.toSet();
    for (final (order, element)
        in sheet.visibleGraphics(resolveStyles: false).indexed) {
      final id = element.id;
      old.remove(id);
      final layer = sheet.drawingLayer(element.layerId);
      final locale =
          element.geometry?.shape.isDimension == true
              ? language ?? Languages.current
              : null;
      final source = (element, layer, locale);
      if (_sources[id] != source) {
        selection.removeGraphic(id);
        graphics[id]?.dispose();
        final visual = DrawingVisual(
          layer?.resolve(element) ?? element,
          language: locale,
        );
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
    Map<String, DrawingVisual>? turned,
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
        final visual = turned?[id] ?? graphics[id]!;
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

    final moving =
        positions.isEmpty
            ? const <String>{}
            : positions.keys.where(graphics.containsKey).toSet();
    final style = (ink, paper, highContrast, scale, hidden);
    if (_style != style || !setEquals(_moving, moving)) {
      invalidatePicture();
      _style = style;
      _moving = moving;
      final order =
          moving.isEmpty
              ? _visible
              : ({..._visible, ...moving}.toList()..sort(_compare));
      // Retain the spans between moving objects to preserve their stacking order.
      var start = 0;
      for (var i = 0; i <= order.length; i++) {
        if (i < order.length && !moving.contains(order[i])) continue;
        Picture? picture;
        if (i > start) {
          final recorder = PictureRecorder();
          draw(Canvas(recorder, area), order.getRange(start, i));
          picture = recorder.endRecording();
        }
        _runs.add((
          picture: picture,
          moving: i < order.length ? order[i] : null,
        ));
        start = i + 1;
      }
    }
    for (final run in _runs) {
      if (run.picture case final picture?) canvas.drawPicture(picture);
      if (run.moving case final id?) draw(canvas, [id]);
    }
  }

  int _compare(String a, String b) => _order[a]!.compareTo(_order[b]!);

  void invalidatePicture() {
    for (final run in _runs) {
      run.picture?.dispose();
    }
    _runs.clear();
    _style = null;
    _moving = const {};
  }

  void dispose() {
    invalidatePicture();
    for (final visual in graphics.values) {
      visual.dispose();
    }
  }
}
