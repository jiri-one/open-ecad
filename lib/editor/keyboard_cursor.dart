// SPDX-License-Identifier: GPL-3.0-or-later
part of 'schematic_canvas.dart';

typedef _CursorReading =
    ({
      Sheet? mountingSheet,
      Vec2? point,
      bool keyboard,
      bool fromBase,
      double? gridMm,
      bool picking,
    });

class CoordinateControls extends StatelessWidget {
  const CoordinateControls({
    super.key,
    required this.viewport,
    required this.shortcuts,
    required this.compact,
    this.mountingSheet,
  });

  final SchematicViewportController viewport;
  final KeyboardShortcuts shortcuts;
  final bool compact;
  final Sheet? mountingSheet;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: viewport._cursorReading,
    builder: (context, reading, _) {
      final point =
          reading?.mountingSheet == mountingSheet ? reading?.point : null;
      String hint(EditorCommand command) => [
        command.label,
        if (shortcuts.labelFor(command).isNotEmpty) shortcuts.labelFor(command),
      ].join(' · ');
      final prefix = reading?.fromBase == true ? 'Δ ' : '';
      final grid = reading?.gridMm;
      final text =
          point == null
              ? 'X –  Y –'
              : prefix +
                  l10n.cursorPositionReading(
                    SheetCoordinates.shown(point.x),
                    SheetCoordinates.shown(point.y),
                    grid == null ? '' : '× ${SheetCoordinates.shown(grid)} ',
                  );
      if (mountingSheet != null) {
        return Text(
          text,
          style: const TextStyle(fontSize: 12),
          overflow: TextOverflow.ellipsis,
          maxLines: 1,
        );
      }
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip:
                '${hint(EditorCommand.keyboardCursor)}\n${l10n.cursorKeyHelp}',
            constraints: const BoxConstraints.tightFor(width: 30, height: 28),
            padding: EdgeInsets.zero,
            iconSize: 17,
            isSelected: reading?.keyboard == true,
            selectedIcon: const Icon(Icons.gps_fixed),
            icon: const Icon(Icons.gps_not_fixed),
            onPressed: () {
              viewport.focus();
              viewport.toggleKeyboardCursor();
            },
          ),
          Flexible(
            child: Tooltip(
              message:
                  '${hint(EditorCommand.coordinateEntry)}\n${hint(EditorCommand.pickBasePoint)}\n$text',
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  reading?.picking == true
                      ? Icons.my_location
                      : Icons.pin_outlined,
                  size: 16,
                ),
                label: Text(
                  compact && point != null
                      ? '$prefix${SheetCoordinates.shown(point.x, decimals: 1)} / ${SheetCoordinates.shown(point.y, decimals: 1)}${grid != null ? ' ×' : ''}'
                      : text,
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
                onPressed: viewport.enterCoordinates,
              ),
            ),
          ),
        ],
      );
    },
  );
}

extension _CursorInput on _SchematicCanvasState {
  SheetCoordinates get _coordinates => SheetCoordinates(
    widget.sheet,
    grid: SchematicCanvas.gridSpacing,
    base: widget.controller._basePoints[widget.sheet.id] ?? Vec2.zero,
    incrementMm: widget.controller._incrementMm,
  );

  bool get _acceptsPoints =>
      !(widget.readOnly && widget.mode == CanvasMode.pan) &&
      !_viewport.isEmpty &&
      _activePointer == null &&
      _drag == _DragKind.none &&
      _pendingSplit == null &&
      !_choosingJunction &&
      _nudgeKey == null &&
      !_temporaryPanPressed &&
      !_panZoomActive &&
      !_typingCoordinates &&
      ModalRoute.isCurrentOf(context) != false;

  void _reportCursor([Vec2? hover]) {
    final viewport = widget.controller;
    final coords = _coordinates;
    final point = _keyboardPoint ?? hover;
    viewport._cursorReading.value = (
      mountingSheet: null,
      point:
          point == null
              ? null
              : coords.relative(point, gridUnits: viewport._gridUnits),
      keyboard: _keyboardPoint != null,
      fromBase: coords.base != Vec2.zero,
      gridMm:
          viewport._gridUnits ? coords.grid * coords.transform.mmPerUnit : null,
      picking: _pickingBase,
    );
  }

  Vec2? get _mousePoint {
    final pointer = _lastPointerGlobal;
    if (pointer == null) return null;
    final box = context.findRenderObject() as RenderBox;
    final local = box.globalToLocal(pointer);
    if (!box.size.contains(local)) return null;
    final world = _toWorld(local);
    return _targetAt(world).point ?? Vec2(world.dx, world.dy);
  }

  void _toggleKeyboardCursor() {
    if (!_acceptsPoints) return;
    if (_keyboardPoint != null) {
      _changeCursor(_hideCursor);
      _reportCursor(_mousePoint);
    } else {
      _showCursor(_coordinates.start(pointer: _mousePoint, last: _lastPoint));
    }
  }

  void _hideCursor() {
    _pointerTarget = null;
    _keyboardPoint = null;
    _heldArrow = null;
    _pointerWorld = null;
    _hoverPort = null;
    _overrideDrawingCursor?.call(false);
  }

  void _pickBase() {
    if (!_acceptsPoints) return;
    _focus.requestFocus();
    _changeCursor(() {
      _pickingBase = !_pickingBase;
      _clearHover();
    });
    _reportCursor();
  }

  void _pickBaseAt(Offset world) {
    final point = _drawingPoint(world);
    if (_coordinates.contains(point)) _setBase(point);
  }

  void _setBase(Vec2 value) {
    final points = widget.controller._basePoints;
    if (value == Vec2.zero) {
      points.remove(widget.sheet.id);
    } else {
      points[widget.sheet.id] = value;
    }
    _changeCursor(() {
      _pickingBase = false;
      _pointerTarget = null;
    });
    _reportCursor(value);
  }

  Future<void> _enterCoordinates() async {
    if (!_acceptsPoints) return;
    final scene = _scene, mode = widget.mode, viewport = widget.controller;
    final coordinates = _coordinates;
    final last = _lastPoint, pickingBase = _pickingBase;
    final identity = widget.documentIdentity;
    final route =
        _entryRoute = DialogRoute<CoordinateEntry>(
          context: context,
          builder:
              (_) => CoordinateDialog(
                coordinates: coordinates,
                incrementMm: viewport._incrementMm,
                gridUnits: viewport._gridUnits,
                last: last,
                pickingBase: pickingBase,
              ),
        );
    final result = await Navigator.of(context, rootNavigator: true).push(route);
    if (_entryRoute != route) return;
    _entryRoute = null;
    if (!mounted ||
        viewport._canvas != this ||
        identity != widget.documentIdentity ||
        _scene != scene ||
        widget.mode != mode ||
        !_acceptsPoints) {
      return;
    }
    if (result == null) return;
    _focus.requestFocus();
    viewport._incrementMm = result.incrementMm;
    viewport._gridUnits = result.gridUnits;
    final point = result.point;
    switch (result.action) {
      case PointAction.reset:
        _setBase(Vec2.zero);
      case PointAction.base:
        if (point == null) {
          if (!_pickingBase) _pickBase();
        } else {
          _setBase(point);
          _showCursor(point);
        }
      case PointAction.apply:
        if (point != null) {
          _showCursor(point);
          _confirmCursor(point);
        } else {
          if (_drawingPoints.isNotEmpty && widget.mode.shape?.isChain == true) {
            _finishPoints();
          }
          _reportCursor(_mousePoint);
        }
    }
  }

  bool _handleCursor(KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent) {
      if (_heldArrow == key) _heldArrow = null;
      return false;
    }
    if (event.synthesized || !_focus.hasPrimaryFocus || !_acceptsPoints) {
      return false;
    }
    final command = widget.shortcuts.commandFor(event);
    if (command != null) {
      if (event is! KeyDownEvent) return false;
      switch (command) {
        case EditorCommand.coordinateEntry:
          _enterCoordinates();
        case EditorCommand.keyboardCursor:
          _toggleKeyboardCursor();
        case EditorCommand.pickBasePoint:
          _pickBase();
        case EditorCommand.cancelTool when _pickingBase:
          _pickBase();
        case EditorCommand.cancelTool
            when _wireStart != null && _keyboardPoint != null:
          _changeCursor(_cancelGesture);
        case EditorCommand.cancelTool when _drawingPoints.isNotEmpty:
          _changeCursor(() {
            _drawingPoints.clear();
            _drawingPreview = null;
          });
        case EditorCommand.cancelTool when _keyboardStart != null:
          _changeCursor(() {
            _keyboardStart = null;
            _drawingPreview = null;
          });
        default:
          return false;
      }
      return true;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return false;
    }
    if (event is KeyDownEvent &&
        !keys.isShiftPressed &&
        (key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter)) {
      if (_keyboardPoint case final point?) {
        _confirmCursor(point);
        return true;
      }
      if (_pickingBase) {
        if (_mousePoint case final mouse?) _pickBaseAt(_offset(mouse));
        return true;
      }
      if (_pastePosition case final position?) {
        _placePoint(position, widget.onPlacePaste);
        return true;
      }
      return false;
    }
    final dir = _arrow(key);
    if (dir == null || event is KeyRepeatEvent && _heldArrow != key) {
      return false;
    }
    final jump = keys.isShiftPressed;
    if (!jump &&
        !_pickingBase &&
        _keyboardPoint == null &&
        _canInteract &&
        widget.selectedIds.isNotEmpty) {
      return false;
    }
    _heldArrow = key;
    final coords = _coordinates;
    final at =
        _keyboardPoint ?? coords.start(pointer: _mousePoint, last: _lastPoint);
    _showCursor(
      jump ? coords.jump(at, dir, _scene.cursorPoints) : coords.step(at, dir),
    );
    return true;
  }

  void _showCursor(Vec2 point) {
    _changeCursor(() {
      _keyboardPoint = point;
      _clearHover();
      _pointerWorld = _offset(point);
      _hoverPort =
          widget.mode == CanvasMode.wire
              ? _portsAt(_pointerWorld!).singleOrNull
              : null;
      if (_drawingPoints.isNotEmpty && !_pickingBase) _previewPoints(point);
      if (!_pickingBase && _keyboardStart != null) {
        final start = _keyboardStart!;
        _drawingPreview = _drawingBetween(start, point);
      }
      final local = _offset(point) * _zoom + _pan;
      final margin = math.min(24.0, _viewport.shortestSide / 2);
      final visible = Offset(
        local.dx.clamp(margin, _viewport.width - margin),
        local.dy.clamp(margin, _viewport.height - margin),
      );
      if (visible != local) {
        _pan += visible - local;
        _fitted = false;
        _scheduleStats();
      }
    });
    _reportCursor();
  }

  void _confirmCursor(Vec2 point) {
    if (_pickingBase) {
      _setBase(point);
      return;
    }
    final world = _offset(point);
    if (widget.mode == CanvasMode.select && widget.pastePreview == null) {
      final hits = _hits(world);
      final label = _labelAt(world);
      if (label != null && !hits.any((t) => t.id == label.owner)) {
        if (_selection[label.owner] case final owner?) hits.insert(0, owner);
      }
      if (hits.length > 1) {
        final box = context.findRenderObject() as RenderBox;
        _chooseTarget(
          hits,
          box.localToGlobal(world * _zoom + _pan),
          false,
          at: world,
        );
      } else {
        widget.onSelectionChanged({if (hits.isNotEmpty) hits.first.id});
      }
      _lastPoint = point;
      return;
    }
    if (widget.readOnly || widget.mode == CanvasMode.pan) return;
    if (widget.pastePreview != null) {
      _placePoint(point, widget.onPlacePaste);
    } else if (widget.mode == CanvasMode.wire) {
      _wirePoint(world, point);
    } else if (widget.mode == CanvasMode.corner) {
      _placeJunction(point);
    } else if (widget.mode == CanvasMode.continuation) {
      _placePoint(point, widget.onPlaceContinuation);
    } else if (widget.mode == CanvasMode.place &&
        widget.placingDevice != null) {
      _placeAt(world);
    } else if (_drawingTool) {
      _confirmDrawingPoint(point);
    }
  }

  void _confirmDrawingPoint(Vec2 point) {
    if (widget.mode.multiplePoints) {
      if (widget.mode.shape!.isChain && _drawingPoints.lastOrNull == point) {
        _finishPoints();
      } else {
        _addPoint(point);
      }
      return;
    }
    if (widget.mode == CanvasMode.drawText) {
      _lastPoint = point;
      widget.onCreateGraphic?.call(_drawingBetween(point, point));
      return;
    }
    final start = _keyboardStart;
    if (start == null) {
      _lastPoint = point;
      _changeCursor(() => _keyboardStart = point);
      return;
    }
    if (start == point ||
        widget.mode.shape!.isFrame &&
            (start.x == point.x || start.y == point.y)) {
      widget.onPlacementError?.call(() => l10n.drawingPositiveSize);
      return;
    }
    final item = _drawingBetween(start, point);
    _lastPoint = point;
    _changeCursor(() {
      _keyboardStart = null;
      _drawingPreview = null;
    });
    widget.onCreateGraphic?.call(item);
  }
}

Vec2? _arrow(LogicalKeyboardKey key) => switch (key) {
  LogicalKeyboardKey.arrowLeft => const Vec2(-1, 0),
  LogicalKeyboardKey.arrowRight => const Vec2(1, 0),
  LogicalKeyboardKey.arrowUp => const Vec2(0, -1),
  LogicalKeyboardKey.arrowDown => const Vec2(0, 1),
  _ => null,
};

extension _JumpPoints on _Scene {
  Iterable<Vec2> get cursorPoints sync* {
    for (final d in devices.values) {
      yield d.position;
    }
    for (final m in markers.values) {
      yield m.position;
    }
    for (final c in corners.values) {
      yield c.position;
    }
    for (final port in SheetRouting(sheet).ports.values) {
      yield port.point;
    }
    for (final route in wirePoints.values) {
      for (final point in route) {
        yield Vec2(point.dx, point.dy);
      }
    }
    for (final visual in graphics.values) {
      final g = visual.element;
      if (g.geometry case final geometry?) {
        yield* geometry.points.map(g.toSheet);
      } else if (g.kind == DrawingKind.path) {
        for (final s in g.path) {
          if (s.points.isNotEmpty) {
            yield g.toSheet(s.points.last);
          }
        }
      } else {
        yield g.position;
      }
    }
  }
}
