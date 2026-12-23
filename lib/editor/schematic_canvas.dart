// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../l10n/language.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data' show Float32List;
import 'dart:ui' as ui;

import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart' show mapEquals, setEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'coordinate_dialog.dart';
import 'drawing_graphics.dart';
import 'drawing_grip_editor.dart';
import 'drawing_scene.dart';
import 'layout_diagnostics.dart';
import '../services/document_layout.dart';
import '../services/report_batch_native.dart'
    if (dart.library.js_interop) '../services/report_batch_browser.dart';
import '../services/drawing_text.dart';
import '../services/frame_layout.dart';
import 'drawing_cursor.dart';
import 'middle_button_double_click.dart';
import 'sheet_viewport.dart';
import 'view_history.dart';
import 'terminal_symbol_painter.dart';
import 'wire_hover_overlay.dart';
import 'canvas_hover_overlay.dart';
import '../services/device_hover_info.dart';
import '../services/wire_route_description.dart';
import '../services/wire_hover_info.dart';
import '../services/wire_strokes.dart';
import '../services/keyboard_shortcuts.dart';
import '../services/schematic_annotations.dart';
import '../services/schematic_placement.dart';
import '../services/pointer_warp.dart';
import '../services/schematic_clipboard.dart';
import 'spatial_index.dart';
import 'schematic_selection.dart';

part 'keyboard_cursor.dart';

enum CanvasMode {
  select,
  wire,
  continuation,
  corner,
  pan,
  place,
  drawLine,
  drawRectangle,
  drawText,
  drawEllipse,
  drawCircle,
  drawArc,
  drawSector,
  drawPolyline,
  drawPolygon,
  drawSpline,
  drawClosedSpline,
  drawHorizontalDimension,
  drawVerticalDimension,
  drawAlignedDimension,
}

extension DrawingMode on CanvasMode {
  DrawingShape? get shape => switch (this) {
    CanvasMode.drawLine => DrawingShape.line,
    CanvasMode.drawRectangle => DrawingShape.rectangle,
    CanvasMode.drawEllipse => DrawingShape.ellipse,
    CanvasMode.drawCircle => DrawingShape.circle,
    CanvasMode.drawArc => DrawingShape.arc,
    CanvasMode.drawSector => DrawingShape.sector,
    CanvasMode.drawPolyline => DrawingShape.polyline,
    CanvasMode.drawPolygon => DrawingShape.polygon,
    CanvasMode.drawSpline => DrawingShape.spline,
    CanvasMode.drawClosedSpline => DrawingShape.closedSpline,
    CanvasMode.drawHorizontalDimension => DrawingShape.horizontalDimension,
    CanvasMode.drawVerticalDimension => DrawingShape.verticalDimension,
    CanvasMode.drawAlignedDimension => DrawingShape.alignedDimension,
    _ => null,
  };

  bool get isDrawing => this == CanvasMode.drawText || shape != null;
  bool get multiplePoints =>
      shape?.isChain == true || shape?.minimumPoints == 3;

  String get drawingLabel => switch (this) {
    CanvasMode.drawLine => l10n.line,
    CanvasMode.drawRectangle => l10n.rectangle,
    CanvasMode.drawText => l10n.textTool,
    CanvasMode.drawEllipse => l10n.drawEllipse,
    CanvasMode.drawCircle => l10n.drawCircle,
    CanvasMode.drawArc => l10n.drawArc,
    CanvasMode.drawSector => l10n.drawSector,
    CanvasMode.drawPolyline => l10n.drawPolyline,
    CanvasMode.drawPolygon => l10n.drawPolygon,
    CanvasMode.drawSpline => l10n.drawSpline,
    CanvasMode.drawClosedSpline => l10n.drawClosedSpline,
    CanvasMode.drawHorizontalDimension => l10n.drawHorizontalDimension,
    CanvasMode.drawVerticalDimension => l10n.drawVerticalDimension,
    CanvasMode.drawAlignedDimension => l10n.drawAlignedDimension,
    _ => throw StateError(name),
  };

  String get drawingHint => switch (this) {
    CanvasMode.drawLine => l10n.lineDragBetweenTheEndpoints,
    CanvasMode.drawRectangle => l10n.rectangleDragToSize,
    CanvasMode.drawText => l10n.textClickInTheDrawingAndEdit,
    CanvasMode.drawCircle => l10n.drawCircleHint,
    CanvasMode.drawEllipse => l10n.drawEllipseHint,
    _ when shape!.isArc => l10n.drawArcHint,
    _ when shape!.isDimension => l10n.drawDimensionHint,
    _ => l10n.drawCurveHint,
  };
}

typedef SelectionMoveCallback =
    void Function({
      required Map<String, Vec2> devices,
      required Map<String, Vec2> graphics,
      required Map<String, Vec2> markers,
      required Map<String, Vec2> corners,
      required int quarterTurns,
      required ({EcadProject? project, Sheet sheet}) source,
    });

/// The canvas uses document colors explicitly, independent of the application UI.
class CanvasPalette {
  const CanvasPalette({
    required this.background,
    required this.paper,
    required this.ink,
    required this.muted,
    required this.grid,
    required this.selection,
    required this.wire,
    required this.sheetBorder,
    this.highContrast = false,
  });

  final Color background;
  final Color paper;
  final Color ink;
  final Color muted;
  final Color grid;
  final Color selection;
  final Color wire;
  final Color sheetBorder;
  final bool highContrast;
}

/// View state remains local to the canvas and is excluded from document history.
class SchematicViewportController extends ChangeNotifier {
  _SchematicCanvasState? _canvas;
  final _basePoints = <String, Vec2>{};
  double? _incrementMm;
  bool _gridUnits = false;
  final _cursorReading = ValueNotifier<_CursorReading?>(null);
  void reportMountingPoint(Sheet sheet, Vec2? point) {
    _cursorReading.value = (
      mountingSheet: sheet,
      point: point,
      keyboard: false,
      fromBase: false,
      gridMm: null,
      picking: false,
    );
  }

  Vec2? get keyboardPoint => _canvas?._keyboardPoint;
  Vec2? get basePoint => _basePoints[_canvas?.widget.sheet.id];
  bool get pickingBase => _canvas?._pickingBase ?? false;
  void toggleKeyboardCursor() => _canvas?._toggleKeyboardCursor();
  void pickBasePoint() => _canvas?._pickBase();
  void enterCoordinates() => _canvas?._enterCoordinates();
  void copyCoordinateSettings(SchematicViewportController other) {
    _incrementMm = other._incrementMm;
    _gridUnits = other._gridUnits;
  }

  void resetCoordinates() {
    _basePoints.clear();
    _canvas?._resetCursor();
  }

  final _transform = ValueNotifier<(Offset, double, Vec2?)>((
    Offset.zero,
    1,
    null,
  ));
  Listenable get transformChanges => _transform;

  final _history = ViewHistory();
  final _clock = Stopwatch()..start();
  SheetView? Function()? _externalView;
  ValueChanged<SheetView>? _externalRestore;
  SheetView? _pendingView;
  bool _muted = false;
  int _request = 0;
  bool _scheduled = false;

  SheetView? get currentView =>
      _pendingView ?? _externalView?.call() ?? _canvas?._currentView;
  void remember({bool continuous = false}) {
    if (_muted || _pendingView != null) return;
    final view = currentView;
    if (view == null) return;
    _history.record(view, continuous: continuous ? _clock.elapsed : null);
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (hasListeners) notifyListeners();
    });
  }

  void clearViews() {
    _request++;
    _pendingView = null;
    _history.clear();
  }

  bool canStep(bool forward, EcadProject project) => _history.canStep(
    forward,
    currentView,
    (id) => project.sheetById(id) != null,
  );

  void stepView(bool forward, EcadProject project, void Function(String) open) {
    final current = currentView;
    if (current == null || hasActiveGesture) return;
    final target = _history.step(
      forward,
      current,
      (id) => project.sheetById(id) != null,
    );
    if (target == null) return;
    final waitingForCanvas = _pendingView != null;
    final ticket = ++_request;
    _pendingView = target;
    open(target.sheetId);
    if (!waitingForCanvas &&
        current.sheetId == target.sheetId &&
        (_externalView?.call() ?? _canvas?._currentView)?.sheetId ==
            target.sheetId) {
      _restorePending(ticket);
    } else {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _restorePending(ticket),
      );
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void afterLayout(VoidCallback callback) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_canvas?._scene.pending ?? false) {
        afterLayout(callback);
      } else {
        callback();
      }
    });
  }

  void _restorePending(int ticket) {
    final target = _pendingView;
    if (ticket != _request || target == null) return;
    if (_canvas?._scene.pending ?? false) {
      afterLayout(() => _restorePending(ticket));
      return;
    }
    final attached = _externalView?.call() ?? _canvas?._currentView;
    if (attached == null && _externalRestore != null) return;
    _pendingView = null;
    if (attached?.sheetId != target.sheetId) return;
    if (_externalRestore != null) {
      _externalRestore!(target);
    } else {
      _canvas?._restoreView(target);
    }
    notifyListeners();
  }

  void reportLayoutReady(Object owner, String sheetId, {bool failed = false}) {
    if (_navigationOwner != owner || _pendingView?.sheetId != sheetId) return;
    if (failed) {
      _pendingView = null;
      return;
    }
    final ticket = _request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_navigationOwner == owner) _restorePending(ticket);
    });
  }

  void leaveSheet(String id) {
    if (currentView?.sheetId == id) remember();
    _request++;
    _pendingView = null;
  }

  @override
  void dispose() {
    clearViews();
    _cursorReading.dispose();
    _transform.dispose();
    super.dispose();
  }

  double _zoom = 1;
  int _visiblePrimitiveCount = 0;
  int _totalPrimitiveCount = 0;

  double get zoom => _externalZoom == null ? _canvas?._zoom ?? _zoom : _zoom;
  int get visiblePrimitiveCount => _visiblePrimitiveCount;
  int get totalPrimitiveCount => _totalPrimitiveCount;
  bool get hasActiveGesture =>
      (_externalHasActiveGesture?.call() ?? false) ||
      (_canvas?._hasActiveGesture ?? false);
  bool get canInteract => _canvas?._canInteract ?? false;
  String? get hoveredContinuationId => _canvas?._hoveredContinuation?.source;
  void followContinuation() => _canvas?._followContinuation();

  CornerOrientation? get junctionOrientation => _canvas?._junctionOrientation;
  Vec2? get continuationFocus => _canvas?._continuationFocus;
  Vec2? get deviceFocus => _canvas?._deviceFocus;
  Vec2? get pastePosition => _canvas?._pastePosition;
  void focus() => _canvas?._focus.requestFocus();
  void chooseOverlap() => _canvas?._chooseOverlap();
  void cancelGesture() {
    _canvas?._cancelActiveGesture();
    _externalDismissHover?.call();
  }

  bool rotateDrag(int steps) => _canvas?._rotateDrag(steps) ?? false;
  Offset workingPoint(Offset local) => _canvas?._workingPoint(local) ?? local;
  List<String> hitIds(Vec2 point) =>
      _canvas?._hits(_offset(point)).map((item) => item.id).toList() ??
      const [];
  Rect? selectionBounds(String id) => _canvas?._selection[id]?.bounds;
  Rect? get worldViewport => _canvas?._worldViewport;
  Offset? worldToLocal(Vec2 point) =>
      _canvas == null ? null : _offset(point) * _canvas!._zoom + _canvas!._pan;

  _SchematicCanvasState? _revealTarget(
    Object documentIdentity,
    String sheetId,
  ) {
    final canvas = _canvas;
    if (canvas == null ||
        canvas.widget.documentIdentity != documentIdentity ||
        canvas.widget.sheet.id != sheetId ||
        !canvas._canInteract ||
        ModalRoute.of(canvas.context)?.isCurrent != true ||
        FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<EditableText>() !=
            null) {
      return null;
    }
    return canvas;
  }

  bool revealDevice({
    required Object documentIdentity,
    required String sheetId,
    required String deviceId,
    required double zoom,
    bool record = true,
  }) {
    final canvas = _revealTarget(documentIdentity, sheetId);
    if (canvas == null) return false;
    final device = canvas._scene.devices[deviceId];
    if (device == null) return false;
    if (record) remember();
    canvas._revealPoint(device.position, zoom);
    return true;
  }

  bool revealWire({
    required Object documentIdentity,
    required String sheetId,
    required String wireId,
    required double zoom,
  }) {
    final canvas = _revealTarget(documentIdentity, sheetId);
    if (canvas == null) return false;
    var target = canvas._scene.conflicts[wireId];
    if (target == null) {
      final points = canvas._scene.wirePoints[wireId];
      if (points == null || points.isEmpty) return false;
      // A bounding box centre can be far from a bent wire.
      var centre = points.first;
      var longest = 0.0;
      for (var i = 1; i < points.length; i++) {
        final length = (points[i] - points[i - 1]).distanceSquared;
        if (length > longest) {
          longest = length;
          centre = (points[i] + points[i - 1]) / 2;
        }
      }
      target = Vec2(centre.dx, centre.dy);
    }
    remember();
    canvas._revealPoint(target, zoom, wireId: wireId);
    return true;
  }

  bool revealContinuation({
    required Object documentIdentity,
    required String sheetId,
    required String markerId,
    double? zoom,
  }) {
    final canvas = _revealTarget(documentIdentity, sheetId);
    if (canvas == null) return false;
    final marker = canvas._scene.markers[markerId];
    if (marker == null) return false;
    if (zoom == null &&
        !canvas._worldViewport.contains(_offset(marker.position))) {
      remember();
    }
    canvas._revealContinuation(marker, zoom: zoom);
    return true;
  }

  PointerWarpTarget? continuationPointerTarget({
    required Object documentIdentity,
    required String sheetId,
    required String markerId,
    required int revision,
  }) {
    final canvas = _canvas;
    if (canvas == null ||
        !canvas.mounted ||
        canvas.widget.documentIdentity != documentIdentity ||
        canvas.widget.sheet.id != sheetId ||
        canvas.widget.project?.revision != revision ||
        !canvas._canInteract ||
        !canvas._focus.hasPrimaryFocus ||
        ModalRoute.of(canvas.context)?.isCurrent != true) {
      return null;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return null;
    }
    final marker = canvas._scene.markers[markerId];
    final box = canvas.context.findRenderObject();
    if (marker == null || box is! RenderBox || !box.attached || !box.hasSize) {
      return null;
    }
    final local = worldToLocal(marker.position)!;
    if (!(Offset.zero & box.size).contains(local)) return null;
    RenderObject root = box;
    while (root.parent != null) {
      root = root.parent!;
    }
    final view = View.of(canvas.context);
    if (root is! RenderView || root.flutterView != view || root.child == null) {
      return null;
    }
    // RenderView's paint transform adds DPR; its child still uses view logical pixels.
    final target = PointerWarpTarget(
      position: box.localToGlobal(local, ancestor: root.child),
      viewId: view.viewId,
      devicePixelRatio: view.devicePixelRatio,
      physicalSize: view.physicalSize,
    );
    return target.valid ? target : null;
  }

  Object? _navigationOwner;
  VoidCallback? _externalFit;
  ValueChanged<double>? _externalZoom;
  bool Function()? _externalHasActiveGesture;
  VoidCallback? _externalDismissHover;
  void bindNavigation(
    Object owner, {
    required VoidCallback fit,
    required ValueChanged<double> zoom,
    SheetView? Function()? capture,
    ValueChanged<SheetView>? restore,
    bool Function()? hasActiveGesture,
    VoidCallback? dismissHover,
  }) {
    _navigationOwner = owner;
    _externalView = capture;
    _externalRestore = restore;
    _externalFit = fit;
    _externalZoom = zoom;
    _externalHasActiveGesture = hasActiveGesture;
    _externalDismissHover = dismissHover;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_navigationOwner == owner) _update(1, 0, 0);
    });
  }

  void unbindNavigation(Object owner) {
    if (_navigationOwner != owner) return;
    _navigationOwner = null;
    _externalView = null;
    _externalRestore = null;
    _externalFit = null;
    _externalZoom = null;
    _externalHasActiveGesture = null;
    _externalDismissHover = null;
  }

  void reportZoom(double zoom) => _update(zoom, 0, 0);

  void panBy(Offset pixels) {
    final canvas = _canvas;
    final view = canvas?._currentView;
    if (canvas == null || view == null || hasActiveGesture) return;
    remember(continuous: true);
    canvas._restoreView((
      sheetId: view.sheetId,
      page: view.page,
      zoom: view.zoom,
      center: view.center + pixels / view.zoom,
    ));
  }

  void zoomIn() {
    if (_externalZoom != null) {
      remember();
      _externalZoom!(1.2);
    } else {
      _canvas?._zoomAt(_canvas!._viewport.center(Offset.zero), 1.2);
    }
  }

  void zoomOut() {
    if (_externalZoom != null) {
      remember();
      _externalZoom!(1 / 1.2);
    } else {
      _canvas?._zoomAt(_canvas!._viewport.center(Offset.zero), 1 / 1.2);
    }
  }

  void fit({bool record = true}) {
    _muted = !record;
    try {
      if (_externalFit != null) {
        _externalFit!();
      } else {
        _canvas?._fit();
      }
    } finally {
      _muted = false;
    }
  }

  void reset() {
    if (_externalFit != null) {
      _externalFit!();
    } else {
      _canvas?._reset();
    }
  }

  void _update(double zoom, int visible, int total) {
    if (_zoom == zoom &&
        _visiblePrimitiveCount == visible &&
        _totalPrimitiveCount == total) {
      return;
    }
    _zoom = zoom;
    _visiblePrimitiveCount = visible;
    _totalPrimitiveCount = total;
    notifyListeners();
  }
}

/// A retained, culled schematic scene. Pointer movement never writes the model;
/// moving a selection produces one document edit when the drag finishes.
class SchematicCanvas extends StatefulWidget {
  const SchematicCanvas({
    super.key,
    required this.sheet,
    this.project,
    required this.selectedIds,
    required this.mode,
    required this.showGrid,
    required this.palette,
    required this.controller,
    required this.onSelectionChanged,
    required this.onMoveDevices,
    required this.onPlaceDevice,
    this.placingDevice,
    this.onMoveIntoWire,
    this.onMirror,
    this.onRestack,
    this.onEditLabel,
    this.onPlacementError,
    required this.onConnect,
    required this.onDeleteWire,
    this.onEditWire,
    this.onMakeWireManual,
    this.onMoveSelection,
    this.onMoveGraphics,
    this.onCreateGraphic,
    this.onUpdateGraphic,
    this.onEditDevice,
    this.onEditDrawingObject,
    this.onEditContinuation,
    this.onFollowContinuation,
    this.onFollowDevice,
    this.onPlaceContinuation,
    this.pastePreview,
    this.onPlacePaste,
    this.cornerOrientation = CornerOrientation.topLeft,
    this.onPlaceCorner,
    this.junctionKind = JunctionKind.corner,
    this.junctionId,
    this.alignJunction = true,
    this.onPreviewJunction,
    this.onPlaceJunction,
    this.documentIdentity,
    this.readOnly = false,
    this.shortcuts = const KeyboardShortcuts.defaults(),
  });

  final ClipboardPlacement? pastePreview;
  final ValueChanged<Vec2>? onPlacePaste;
  final Sheet sheet;
  final EcadProject? project;
  final Set<String> selectedIds;
  final CanvasMode mode;
  final CornerOrientation cornerOrientation;
  final ValueChanged<Vec2>? onPlaceCorner;
  final JunctionKind junctionKind;
  final String? junctionId;
  final bool alignJunction;
  final List<SchematicPreview> Function(Vec2)? onPreviewJunction;
  final ValueChanged<SchematicPreview>? onPlaceJunction;
  final Object? documentIdentity;
  final bool readOnly;
  final KeyboardShortcuts shortcuts;
  final bool showGrid;
  final CanvasPalette palette;
  final SchematicViewportController controller;
  final ValueChanged<Set<String>> onSelectionChanged;
  final ValueChanged<Map<String, Vec2>> onMoveDevices;
  final SelectionMoveCallback? onMoveSelection;
  final ValueChanged<Map<String, Vec2>>? onMoveGraphics;
  final ValueChanged<DrawingElement>? onCreateGraphic;
  final void Function(DrawingElement original, DrawingElement changed)?
  onUpdateGraphic;
  final ValueChanged<String>? onEditDevice;
  final void Function(String id, {required bool editText})? onEditDrawingObject;
  final ValueChanged<String>? onEditContinuation;
  final void Function(String, ContinuationTarget?)? onFollowContinuation;
  final void Function(String sourceId, DeviceOccurrence target)? onFollowDevice;
  final ValueChanged<Vec2>? onPlaceContinuation;
  final void Function(DeviceKind kind, Vec2 position) onPlaceDevice;
  final Device? placingDevice;
  final ValueChanged<SchematicPreview>? onMoveIntoWire;
  final VoidCallback? onMirror;
  final ValueChanged<bool>? onRestack;
  final ValueChanged<EcadCommand>? onEditLabel;
  final ValueChanged<LocalizedText>? onPlacementError;
  final void Function(WireEndpoint from, WireEndpoint to, List<Vec2> via)
  onConnect;
  final ValueChanged<String> onDeleteWire;
  final void Function(EcadProject, WireEdit)? onEditWire;
  final void Function(EcadProject, Wire)? onMakeWireManual;

  static const Size pageSize = Size(1100, 780);
  static const double gridSpacing = 10;

  @override
  State<SchematicCanvas> createState() => _SchematicCanvasState();
}

enum _DragKind { none, pan, move, marquee, draw }

class _SchematicCanvasState extends State<SchematicCanvas>
    with WidgetsBindingObserver {
  final FocusNode _focus = FocusNode(debugLabel: l10n.schematicCanvas);
  final DrawingImageCache _images = DrawingImageCache();
  late _Scene _scene;
  final _document = EditorDocument();
  BatchPause? _drawingBatch;

  void _updateScene([DrawingScene? drawings]) {
    _drawingBatch?.cancel();
    final batch = _drawingBatch = BatchPause();
    final project = widget.project, sheet = widget.sheet;
    bool current() => mounted && identical(_drawingBatch, batch);
    final waiting =
        project == null || sheet.devices.isEmpty && sheet.continuations.isEmpty
            ? null
            : prepareDrawing(
              project,
              sheet,
              current: current,
              yieldControl: batch.wait,
            );
    if (waiting == null) {
      _scene = _Scene(sheet, project, drawings: drawings);
    } else {
      final pending = _scene = _Scene.pending(sheet, project, drawings);
      unawaited(
        waiting.then((_) {
          if (!current() || !identical(pending, _scene)) return;
          setState(() {
            _scene = _Scene(sheet, project, drawings: pending.drawings);
            _updateFrame();
            _scheduleStats();
          });
        }),
      );
    }
    _updateFrame();
  }

  void _updateFrame() {
    final project = widget.project;
    if (project == null) {
      _document.dispose();
      return;
    }
    _scene.documentPage = _document.page(project, widget.sheet, () {
      if (mounted) setState(_updateFrame);
    });
  }

  _Scene? _pasteScene;
  Size _viewport = Size.zero;
  Offset _pan = Offset.zero;
  double _zoom = 1;
  bool _fitted = true;
  bool _temporaryPanPressed = false;
  LogicalKeyboardKey? _temporaryPanKey;
  bool _statsScheduled = false;
  int? _activePointer;
  _DragKind _drag = _DragKind.none;
  Offset? _pointerWorld;
  Offset? _lastPointerGlobal;
  Offset? _lastClickWorld;
  Offset? _downLocal;
  Offset? _downWorld;
  Offset? _panOrigin;
  Rect? _marquee;
  Set<String> _marqueeSelection = {};
  Set<String> _baseSelection = {};
  Map<String, Vec2> _moveOrigin = {};
  Map<String, Vec2> _previewPositions = {};
  MovePreview? _movePreview;
  PinSnap? _dragSnap;
  int _dragTurns = 0;
  _Scene? _turned;
  LogicalKeyboardKey? _nudgeKey;
  LogicalKeyboardKey? _heldArrow;
  Vec2? _keyboardPoint, _keyboardStart, _lastPoint;
  bool _pickingBase = false;
  DialogRoute<CoordinateEntry>? _entryRoute;
  bool get _typingCoordinates => _entryRoute != null;
  void _dismissEntry() {
    final route = _entryRoute;
    if (route == null) return;
    _entryRoute = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  void _changeCursor(VoidCallback change) => setState(change);
  void _resetCursor() {
    _dismissEntry();
    _hideCursor();
    _pickingBase = false;
    _lastPoint = null;
    _keyboardStart = null;
    _lastPointerGlobal = null;
  }

  SchematicPreview? _pendingSplit;
  SchematicLabel? _dragLabel;
  Vec2? _junctionPosition;
  List<SchematicPreview> _junctionChoices = const [];
  int _junctionChoice = 0;
  bool _choosingJunction = false;

  CornerOrientation? get _junctionOrientation {
    if (_junctionChoices.isEmpty ||
        !_choosingJunction && _pointerWorld == null) {
      return null;
    }
    final command = _junctionChoices[_junctionChoice].commands.single;
    return (command as InsertJunction).corner.orientation;
  }

  SchematicPreview? _junctionAt(Offset? world) {
    if (_choosingJunction) return _junctionChoices[_junctionChoice];
    if (world == null ||
        widget.readOnly ||
        widget.mode != CanvasMode.corner ||
        widget.junctionKind == JunctionKind.corner ||
        widget.pastePreview != null) {
      return null;
    }
    final at = _snap(world);
    if (_junctionPosition != at) {
      _junctionChoices = widget.onPreviewJunction?.call(at) ?? const [];
      _junctionChoice = 0;
      _junctionPosition = at;
    }
    return _junctionChoices.firstOrNull;
  }

  (Offset, Vec2?)? _placementInput;
  Device? _placement;
  MovePreview? _placementPreview;
  WireEndpoint? _wireStart;
  List<Vec2> _via = const [];
  final _hover = HoverFrame();
  WireEndpoint? _hoverPort;
  String? _hoverDevice;
  List<SelectionTarget> _choices = const [];
  bool _extendChoice = false;
  SelectionIndex? _previewIndex;
  Map<String, Vec2> _displayPositions(MovePreview? move) {
    final positions = move?.positions ?? _previewPositions;
    final graphics = _turned?.graphics;
    if (graphics == null || graphics.isEmpty) return positions;
    // Graphics rotate about their centre, so their stored origins shift too.
    return {
      ...positions,
      for (final entry in graphics.entries)
        if (positions[entry.key] case final position?)
          entry.key:
              entry.value.element.position +
              (position - _scene.graphics[entry.key]!.element.position),
    };
  }

  SelectionIndex get _selection =>
      _previewPositions.isEmpty && _gripVisual == null && _wireEdit == null
          ? _scene.selection
          : _previewIndex ??= _scene.selection.preview(
            _displayPositions(_selectionPreview),
            _selectionPreview,
            graphic: _gripVisual,
            rotated: _turned?.selection,
            sheet: widget.sheet,
          );
  WireSegmentDrag? _wireDrag;
  WireEdit? _wireEdit;
  String? _hoverWire;
  String? _hoverInfoDevice;
  Offset? _hoverLocal;
  double _panZoomStartScale = 1;
  DrawingElement? _drawingPreview;
  (DrawingElement, DrawingGrip)? _activeGrip;
  DrawingVisual? _gripVisual;
  void _clearGrip() {
    _gripVisual?.dispose();
    _gripVisual = null;
    _activeGrip = null;
    _previewIndex = null;
  }

  int _creationSerial = 0;
  (String, Offset, Duration)? _lastDeviceTap;
  String? _tapDevice;
  Vec2? _continuationFocus;
  Vec2? _deviceFocus;
  DeviceCrossReference? _hoverReference;
  DeviceCrossReference? _pressedReference;
  _ContinuationHit? _hoverContinuationLink, _pressedContinuationLink;
  ValueChanged<bool>? _overrideDrawingCursor;
  final _middleDoubleClick = MiddleButtonDoubleClick();
  bool _panZoomActive = false;
  bool get _hasPendingEdit =>
      _wireDrag != null ||
      _activeGrip != null ||
      _keyboardStart != null ||
      _drawingPoints.isNotEmpty ||
      _drag == _DragKind.draw ||
      _dragLabel != null ||
      _nudgeKey != null ||
      _pendingSplit != null ||
      _choosingJunction ||
      widget.mode == CanvasMode.corner && _activePointer != null ||
      _drag == _DragKind.move ||
      widget.mode == CanvasMode.place && _activePointer != null;
  bool get _hasActiveGesture =>
      _hasPendingEdit ||
      _pickingBase ||
      _activePointer != null ||
      _drag != _DragKind.none ||
      _wireStart != null ||
      _temporaryPanPressed ||
      _panZoomActive;
  bool get _canInspect =>
      !_scene.pending &&
      widget.mode == CanvasMode.select &&
      widget.pastePreview == null &&
      !_hasActiveGesture;
  bool get _canInteract => !widget.readOnly && _canInspect;

  Rect get _paperBounds {
    final bounds = SheetTransform(widget.sheet).paperBoundsUnits;
    return Rect.fromLTWH(bounds.x, bounds.y, bounds.width, bounds.height);
  }

  Size get _pageSize => _paperBounds.size;

  bool get _linkCursor =>
      _canInspect &&
      (_hoverReference != null || _hoverContinuationLink != null) &&
      HardwareKeyboard.instance.isControlPressed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_typingCoordinates &&
        ModalRoute.isCurrentOf(context) == false &&
        _hasPendingEdit) {
      _cancelGesture();
    }
    _overrideDrawingCursor = DrawingCursorRegion.systemCursorOverrideOf(
      context,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _hasPendingEdit) {
      setState(_cancelGesture);
    }
  }

  @override
  void didChangeViewFocus(ui.ViewFocusEvent event) {
    if (_hasPendingEdit &&
        event.viewId == View.of(context).viewId &&
        event.state == ui.ViewFocusState.unfocused) {
      setState(_cancelGesture);
    }
  }

  CanvasPalette get _canvasPalette {
    final palette = widget.palette;
    if (widget.sheet.sourcePage == null || palette.highContrast) return palette;
    return CanvasPalette(
      background: palette.background,
      paper: Colors.white,
      ink: const Color(0xff17212b),
      muted: const Color(0xff526276),
      grid: const Color(0xffbcc6cd),
      selection: palette.selection,
      wire: const Color(0xff26374d),
      sheetBorder: palette.sheetBorder,
    );
  }

  bool get _drawingTool => widget.mode.isDrawing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updateScene();
    _images.addListener(_imagesChanged);
    _updatePasteScene();
    widget.controller._canvas = this;
    _scheduleStats();
    FocusManager.instance.addListener(_dismissHover);
    HardwareKeyboard.instance.addHandler(_modifiersChanged);
  }

  void _updatePasteScene() {
    _pasteScene?.dispose();
    final preview = widget.pastePreview?.preview;
    _pasteScene = null;
    _images.update([
      ...widget.sheet.graphics,
      ...?preview?.pages.single.graphics,
    ]);
  }

  @override
  void didUpdateWidget(covariant SchematicCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _pointerTarget = null;
    if (oldWidget.sheet.id != widget.sheet.id ||
        !identical(oldWidget.documentIdentity, widget.documentIdentity) ||
        oldWidget.controller != widget.controller ||
        oldWidget.project?.id != widget.project?.id) {
      if (oldWidget.documentIdentity != widget.documentIdentity ||
          oldWidget.project?.id != widget.project?.id) {
        widget.controller._basePoints.clear();
      }
      _resetCursor();
      _lastClickWorld = null;
      _cancelGesture();
      _hoverDevice = null;
      _hoverPort = null;
    }

    if (!identical(oldWidget.pastePreview, widget.pastePreview) ||
        widget.pastePreview != null &&
            oldWidget.project?.documentLanguage !=
                widget.project?.documentLanguage) {
      if (_hasPendingEdit) _cancelGesture();
      _updatePasteScene();
      _lastDeviceTap = null;
      _clearHover();
    }

    if (!identical(oldWidget.sheet, widget.sheet) ||
        !identical(oldWidget.project, widget.project)) {
      _cancelGesture();
      _updateScene(_scene.drawings);
      _images.update(widget.sheet.graphics);
      if (oldWidget.sheet.width != widget.sheet.width ||
          oldWidget.sheet.height != widget.sheet.height ||
          oldWidget.sheet.paperSizeMm != widget.sheet.paperSizeMm) {
        _fit(rebuild: false);
      }
    }
    if (oldWidget.placingDevice != widget.placingDevice) {
      _placement = null;
      _placementPreview = null;
    }
    if (oldWidget.mode != widget.mode ||
        oldWidget.readOnly != widget.readOnly ||
        _wireDrag != null &&
            !setEquals(oldWidget.selectedIds, widget.selectedIds) &&
            widget.selectedIds.singleOrNull != _wireDrag!.wire.id ||
        (_dragLabel != null || _nudgeKey != null || _activeGrip != null) &&
            !setEquals(oldWidget.selectedIds, widget.selectedIds) ||
        _pendingSplit != null &&
            !setEquals(_previewPositions.keys.toSet(), widget.selectedIds) ||
        oldWidget.cornerOrientation != widget.cornerOrientation ||
        oldWidget.junctionKind != widget.junctionKind ||
        oldWidget.junctionId != widget.junctionId ||
        oldWidget.alignJunction != widget.alignJunction ||
        oldWidget.shortcuts != widget.shortcuts) {
      final pointer =
          oldWidget.mode == CanvasMode.corner &&
                  widget.mode == CanvasMode.corner &&
                  !_choosingJunction
              ? _pointerWorld
              : null;
      _cancelGesture();
      _pointerWorld = pointer;
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._canvas = null;
      widget.controller._canvas = this;
    }
    _scheduleStats();
  }

  @override
  void dispose() {
    _dismissEntry();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_modifiersChanged);
    FocusManager.instance.removeListener(_dismissHover);
    _cancelGesture();
    if (widget.controller._canvas == this) widget.controller._canvas = null;
    _hover.dispose();
    _focus.dispose();
    _drawingBatch?.cancel();
    _drawingBatch = null;
    _document.dispose();
    _scene.dispose();
    _pasteScene?.dispose();
    _images.dispose();
    super.dispose();
  }

  Vec2? get _pastePosition {
    if (widget.pastePreview == null) return null;
    if (_keyboardPoint case final p?) return p;
    return _pastePoint(
      _mouseWorld ?? _lastClickWorld ?? _toWorld(_viewport.center(Offset.zero)),
    );
  }

  Vec2 _pastePoint(Offset world) {
    final anchor = widget.pastePreview?.anchor ?? Vec2.zero;
    return anchor + _drawingPoint(world - _offset(anchor));
  }

  Device _placementAt(Offset world) {
    final input = (world, _keyboardPoint);
    if (_placement != null && _placementInput == input) return _placement!;
    _placementInput = input;
    final template = widget.placingDevice!;
    final raw = template.copyWith(position: Vec2(world.dx, world.dy));
    final point = _keyboardPoint ?? _scene.snap.snapPlacement(raw);
    if (_placement?.position != point) {
      _placement = raw.copyWith(position: point);
      _placementPreview = MovePreview.place(widget.sheet, _placement!);
    }
    return _placement!;
  }

  MovePreview? get _selectionPreview {
    if (_wireEdit case final edit?) return edit.preview;
    if (!_previewPositions.keys.any((id) => !_scene.graphics.containsKey(id))) {
      return null;
    }
    return _movePreview ??= MovePreview(
      widget.sheet,
      _previewPositions,
      quarterTurns: _dragTurns,
      offerInsertion:
          widget.selectedIds.length <= 1 &&
          widget.onMoveIntoWire != null &&
          widget.project != null,
    );
  }

  bool _blockedPreview(Device? placement, Wire? target) {
    if (placement != null) {
      return _scene.occupancy.blocksInsertion(
        symbolBounds(placement),
        into: target,
      );
    }
    final preview = widget.pastePreview, position = _pastePosition;
    if (preview != null && position != null) {
      return _scene.occupancy.blocksPaste(preview.previewAt(position));
    }
    return _previewPositions.isNotEmpty &&
        _scene.occupancy.blocksMove(
          _selectionPreview?.positions ?? _previewPositions,
          rotated: _turned?.layout?.bodies,
          into: target,
        );
  }

  String _connectionHint(MovePreview? move) {
    if (move == null) return '';
    return [
      if (move.removed.isNotEmpty)
        l10n.moveLostConnections(move.removed.length),
      if (move.added.isNotEmpty) l10n.moveNewConnections(move.added.length),
      if (move.insertion == null &&
          move.removed.any((wire) => !wire.isAutomatic))
        l10n.cornerWouldCutWire,
      if (move.unverified)
        widget.mode == CanvasMode.place
            ? l10n.routeCheckPending
            : l10n.moveUnverifiedRoute,
      if (move.problem case final problem?) problem.message,
    ].join('   ');
  }

  Widget _placementHint(
    BuildContext context,
    bool blocked, {
    bool inserting = false,
    String connections = '',
    PreviewState? state,
  }) {
    final colors = Theme.of(context).colorScheme;
    final rejected = blocked || state == PreviewState.rejected;
    final lines = [
      if (state == PreviewState.rejected)
        l10n.connectionChangeRejected
      else if (state == PreviewState.proposed)
        l10n.connectionsProposed,
      if (inserting && !rejected)
        widget.mode == CanvasMode.place
            ? l10n.clickToInsertIntoWire
            : l10n.moveIntoWire
      else if (blocked)
        l10n.occupiedChooseAClearPosition
      else if (widget.pastePreview != null)
        l10n.clickToInsertToCancel(
          widget.shortcuts.labelFor(EditorCommand.cancelTool),
        ),
      if (connections.isNotEmpty) connections,
    ];
    return Positioned(
      left: 12,
      top: 12,
      child: IgnorePointer(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.max(0, _viewport.width - 24),
          ),
          child: Card(
            color: rejected ? colors.errorContainer : null,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                key: ValueKey(
                  widget.pastePreview == null
                      ? 'move-preview'
                      : 'clipboard-preview',
                ),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in lines)
                    Text(
                      line,
                      style:
                          rejected
                              ? TextStyle(color: colors.onErrorContainer)
                              : null,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  _SchematicPainter? get _pastePainter {
    final preview = widget.pastePreview, position = _pastePosition;
    if (preview == null || position == null) return null;
    final placed = preview.previewAt(position);
    if (!identical(_pasteScene?.paste, placed)) {
      _pasteScene?.dispose();
      _pasteScene = _Scene(placed.incoming, placed.project, paste: placed);
    }
    return _SchematicPainter(
      scene: _pasteScene!,
      palette: _canvasPalette,
      pan: _pan,
      zoom: _zoom,
      showGrid: false,
      selectedIds: preview.selectedIds,
      previewPositions: const {},
      marquee: null,
      wireStart: null,
      wireMode: false,
      onSelectDevice: (_) {},
      images: _images,
      overlay: true,
    );
  }

  Offset _toWorld(Offset local) => (local - _pan) / _zoom;

  Offset? get _mouseWorld {
    final pointer = _lastPointerGlobal;
    if (pointer == null) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final local = box.globalToLocal(pointer);
    return box.size.contains(local) ? _toWorld(local) : null;
  }

  _PointerTarget? get _mouseTarget {
    final world = _mouseWorld;
    return world == null ? null : _targetAt(world);
  }

  _ContinuationHit? get _hoveredContinuation {
    final world = _mouseWorld;
    if (world == null) return null;
    final link = _continuationLinkAt(world);
    if (link != null) return link;
    final id = _deviceAt(world);
    return id != null && _scene.markers.containsKey(id)
        ? (source: id, target: null)
        : null;
  }

  void _followContinuation() {
    if (!_canInteract) return;
    final hovered = _hoveredContinuation;
    final id =
        hovered?.source ??
        widget.selectedIds.where(_scene.markers.containsKey).singleOrNull;
    if (id != null) widget.onFollowContinuation?.call(id, hovered?.target);
  }

  void _imagesChanged() {
    _scene.drawings.invalidatePicture();
    _pasteScene?.drawings.invalidatePicture();
    if (mounted) setState(() {});
  }

  Vec2 _drawingPoint(Offset point) =>
      widget.showGrid ? _snap(point) : Vec2(point.dx, point.dy);

  Vec2 _snap(Offset world) =>
      Vec2(world.dx, world.dy).snapped(SchematicCanvas.gridSpacing);

  Rect get _worldViewport => Rect.fromPoints(
    _toWorld(Offset.zero),
    _toWorld(_viewport.bottomRight(Offset.zero)),
  );

  void _scheduleStats() {
    if (_statsScheduled) return;
    _statsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _statsScheduled = false;
      if (!mounted || _scene.pending) return;
      final area = _worldViewport.inflate(60);
      final visible =
          _scene.index.query(area).length + _scene.drawings.query(area).length;
      final target = _mouseTarget;
      final mouse = target?.position;
      final (pan, zoom, _) = widget.controller._transform.value;
      final viewChanged = pan != _pan || zoom != _zoom;
      if (target != null &&
          _keyboardPoint == null &&
          (viewChanged || _pointerWorld != null) &&
          _updateToolPreview(target)) {
        _hover.refresh();
      }
      _reportCursor(mouse);
      widget.controller._transform.value = (_pan, _zoom, mouse);
      widget.controller._update(
        _zoom,
        visible,
        _scene.index.length + _scene.graphics.length,
      );
    });
  }

  SheetView? get _currentView =>
      _viewport.isEmpty
          ? null
          : (
            sheetId: widget.sheet.id,
            center: _toWorld(_viewport.center(Offset.zero)),
            zoom: _zoom,
            page: 0,
          );

  void _restoreView(SheetView view) {
    _clearHover();
    setState(() {
      _fitted = false;
      _zoom = view.zoom;
      _pan = _viewport.center(Offset.zero) - view.center * _zoom;
    });
    _scheduleStats();
  }

  void _fit({bool rebuild = true}) {
    if (rebuild && !_fitted) widget.controller.remember();
    _clearHover();
    if (_viewport.isEmpty) return;
    void update() {
      _fitted = true;
      _zoom = sheetFitScale(_viewport, _pageSize);
      _pan = Offset(
        (_viewport.width - _pageSize.width * _zoom) / 2 -
            _paperBounds.left * _zoom,
        (_viewport.height - _pageSize.height * _zoom) / 2 -
            _paperBounds.top * _zoom,
      );
    }

    if (rebuild) {
      setState(update);
    } else {
      update();
    }
    _scheduleStats();
  }

  void _revealContinuation(ContinuationMarker marker, {double? zoom}) {
    setState(() {
      _cancelGesture();
      if (zoom != null) _zoom = _clampZoom(zoom);
      final point = _offset(marker.position);
      if (zoom != null || !_worldViewport.contains(point)) {
        _fitted = false;
        _pan = _viewport.center(Offset.zero) - point * _zoom;
      }
      _continuationFocus = marker.position;
    });
    _focus.requestFocus();
    _scheduleStats();
  }

  void _revealPoint(Vec2 point, double zoom, {String? wireId}) {
    setState(() {
      _cancelGesture();
      _fitted = false;
      _zoom = _clampZoom(zoom);
      _pan = _viewport.center(Offset.zero) - _offset(point) * _zoom;
      if (wireId == null) _deviceFocus = point;
    });
    _focus.requestFocus();
    _scheduleStats();
  }

  void _reset() {
    widget.controller.remember();
    _clearHover();
    if (_viewport.isEmpty) return;
    setState(() {
      _fitted = false;
      _zoom = 1;
      _pan = Offset(
        (_viewport.width - _pageSize.width) / 2 - _paperBounds.left,
        (_viewport.height - _pageSize.height) / 2 - _paperBounds.top,
      );
    });
    _scheduleStats();
  }

  double _clampZoom(double zoom) {
    final fit = sheetFitScale(_viewport, _pageSize);
    return zoom.clamp(
      math.min(_zoom, math.min(.15, fit / 2)),
      math.max(_zoom, math.max(3.5, fit * 8)),
    );
  }

  void _zoomAt(Offset anchor, double factor, {bool continuous = false}) {
    _clearHover();
    final world = _toWorld(anchor);
    final next = _clampZoom(_zoom * factor);
    if (next == _zoom) {
      setState(_clearHover);
      return;
    }
    widget.controller.remember(continuous: continuous);
    setState(() {
      _fitted = false;
      _zoom = next;
      _pan = anchor - world * next;
    });
    _scheduleStats();
  }

  void _dismissHover() {
    if (mounted &&
        (_hoverLocal != null ||
            _hoverReference != null ||
            _hoverContinuationLink != null)) {
      _clearHover();
      _hover.refresh();
    }
  }

  void _clearHover() {
    _hover.cancel();
    _pointerTarget = null;
    _overrideDrawingCursor?.call(_keyboardPoint != null);
    _hoverReference = null;
    _hoverContinuationLink = null;
    _hoverWire = null;
    _hoverInfoDevice = null;
    _hoverLocal = null;
  }

  void _cancelActiveGesture() {
    if (_hasActiveGesture) setState(_cancelGesture);
  }

  void _cancelGesture() {
    _pickingBase = false;
    _keyboardStart = null;
    _heldArrow = null;
    _choices = const [];
    _dragLabel = null;
    _middleDoubleClick.reset();
    _placement = null;
    _placementPreview = null;
    _dragSnap = null;
    _pendingSplit = null;
    _junctionPosition = null;
    _junctionChoices = const [];
    _choosingJunction = false;
    _junctionChoice = 0;
    _nudgeKey = null;
    _pressedReference = null;
    _pressedContinuationLink = null;
    _deviceFocus = null;
    _continuationFocus = null;
    _panZoomActive = false;
    _lastDeviceTap = null;
    _tapDevice = null;
    _clearHover();
    _activePointer = null;
    _drag = _DragKind.none;
    _marquee = null;
    _marqueeSelection = {};
    _resetMove();
    _moveOrigin = {};
    _drawingPreview = null;
    _drawingPoints.clear();
    _clearGrip();
    _wireStart = null;
    _via = const [];
    _hoverPort = null;
    _baseSelection = {};
    _downLocal = null;
    _downWorld = null;
    _panOrigin = null;
    _pointerWorld = _keyboardPoint == null ? null : _offset(_keyboardPoint!);
    _hoverDevice = null;
    _temporaryPanPressed = false;
    _temporaryPanKey = null;
  }

  Set<WireEndpoint> _portsAt(Offset point) {
    final radius = 12 / _zoom;
    final hits = _Nearest<WireEndpoint>(radius);
    for (final target in _selection.nearby(
      Rect.fromCircle(center: point, radius: radius + 10),
    )) {
      final id = target.id;
      if (_scene.devices[id] case final device?) {
        if (device.mode == OccurrenceMode.reference) continue;
        for (final port in geometryFor(device).ports) {
          final position = _portPosition(device, port.id, _previewPositions);
          hits.add(
            widget.sheet.wiringPoint(
              TerminalRef(deviceId: id, portId: port.id),
            ),
            (position - point).distance,
          );
        }
      } else if (_scene.markers.containsKey(id)) {
        hits.add(
          ContinuationRef(markerId: id),
          (_offset(target.origin!) - point).distance,
        );
      } else if (_scene.corners[id] case final corner?) {
        final moved = corner.copyWith(position: target.origin);
        for (final portId in moved.arms) {
          hits.add(
            CornerRef(cornerId: id, portId: portId),
            (_offset(moved.portPosition(portId)!) - point).distance,
          );
        }
      }
    }
    return hits.items;
  }

  // Rounding to a pixel must not turn a wire drag into a device move.
  double get _wireEndTolerance => math.min(3, 1.5 / _zoom);

  List<SelectionTarget> _hits(Offset point) => _selection.hits(
    point,
    5 / _zoom,
    wireTolerance: 7 / _zoom,
    wireEndTolerance: _wireEndTolerance,
  );

  String? _deviceAt(Offset point) =>
      _hits(point)
          .where(
            (item) =>
                item.kind != SelectionKind.graphic &&
                item.kind != SelectionKind.wire,
          )
          .firstOrNull
          ?.id;

  bool _warningAt(SelectionTarget item, Offset point) =>
      item.warning != null &&
      (item.warning! - point).distance <= wireWarningRadius;

  Offset _workingPoint(Offset local) {
    final point = _targetAt(_toWorld(local)).point;
    return point == null ? local : _offset(point) * _zoom + _pan;
  }

  // The cursor overlay and the tool consume the same hit, in either callback order.
  _PointerTarget? _pointerTarget;

  _PointerTarget _targetAt(Offset world) {
    if (_drag == _DragKind.pan ||
        _temporaryPanPressed ||
        widget.readOnly && !_pickingBase) {
      return (
        world: world,
        zoom: _zoom,
        point: null,
        ports: const <WireEndpoint>{},
      );
    }
    final cached = _pointerTarget;
    if (cached != null && cached.world == world && cached.zoom == _zoom) {
      return cached;
    }
    Set<WireEndpoint> ports = const {};
    Vec2? point;
    if (_pickingBase) {
      point = _drawingPoint(world);
    } else if (widget.pastePreview != null) {
      point = _pastePoint(world);
    } else if (widget.mode == CanvasMode.wire) {
      ports = _portsAt(world);
      point =
          SheetRouting(widget.sheet).ports[ports.singleOrNull]?.point ??
          _snap(world);
    } else {
      point = switch (widget.mode) {
        final mode when mode.isDrawing => _graphicPoint(world),
        CanvasMode.place when widget.placingDevice != null =>
          _placementAt(world).position,
        CanvasMode.corner =>
          (_junctionAt(world)?.commands.single as InsertJunction?)
                  ?.corner
                  .position ??
              _snap(world),
        CanvasMode.continuation => _drawingPoint(world),
        _ => null,
      };
    }
    return _pointerTarget = (
      world: world,
      zoom: _zoom,
      point: point,
      ports: ports,
    );
  }

  Vec2 _graphicPoint(Offset point) {
    if (widget.mode == CanvasMode.drawText) return _drawingPoint(point);
    final radius = 10 / _zoom;
    final snap = _selection.snap(point, radius);
    return snap == null ? _drawingPoint(point) : Vec2(snap.dx, snap.dy);
  }

  String _nextGraphicId() =>
      'graphic_${DateTime.now().microsecondsSinceEpoch}_${_creationSerial++}';

  DrawingElement _drawingBetween(Vec2 a, Vec2 b) {
    if (widget.mode != CanvasMode.drawText) {
      return _shape(widget.mode.shape!, [a, b]);
    }
    return DrawingElement(
      id: _nextGraphicId(),
      kind: DrawingKind.text,
      position: a,
      width: 100,
      height: 18,
      text: l10n.textTool,
      fontSize: 14,
      fill: '#17212B',
    );
  }

  DrawingElement _shape(DrawingShape shape, List<Vec2> points) {
    final geometry =
        shape.isDimension
            ? DrawingGeometry(
              shape,
              points,
              scale: SheetTransform(widget.sheet).mmPerUnit,
              unit: 'mm',
            )
            : DrawingGeometry(shape, points);
    return drawingFromPoints(_nextGraphicId(), geometry).copyWith(
      layerId: widget.sheet.activeLayerId,
      lineJoin: shape.isChain ? StrokeJoin.round.index : StrokeJoin.miter.index,
    );
  }

  final _drawingPoints = <Vec2>[];

  bool _closesChain(DrawingShape shape, Vec2 point) =>
      shape.isClosed &&
      shape.isChain &&
      _drawingPoints.length >= shape.minimumPoints &&
      point == _drawingPoints.first;

  void _previewPoints([Vec2? cursor]) {
    final shape = widget.mode.shape!;
    final points = [
      ..._drawingPoints,
      if (cursor != null &&
          cursor != _drawingPoints.lastOrNull &&
          !_closesChain(shape, cursor))
        cursor,
    ];
    if (points.length < 2) {
      _drawingPreview = null;
    } else {
      _drawingPreview = _shape(
        points.length < shape.minimumPoints ||
                shape.isArc &&
                    !DrawingGeometry.validArc(
                      points.first,
                      points[1],
                      points.last,
                    )
            ? DrawingShape.polyline
            : shape,
        points,
      );
    }
  }

  void _finishPoints() {
    final shape = widget.mode.shape!;
    if (_drawingPoints.length < shape.minimumPoints) return;
    final drawing = _shape(shape, _drawingPoints);
    if (shape.isDimension) {
      final line = drawing.geometry!.dimensionLine;
      if (line.start.distanceTo(line.end) < 1e-8) return;
    }
    setState(() {
      _drawingPoints.clear();
      _drawingPreview = null;
    });
    widget.onCreateGraphic?.call(drawing);
  }

  void _addPoint(Vec2 point) {
    final shape = widget.mode.shape!;
    if (_closesChain(shape, point)) {
      _lastPoint = point;
      _finishPoints();
      return;
    }
    if (_drawingPoints.length >= ProjectLimits.maxPathSegments - 3) {
      widget.onPlacementError?.call(() => l10n.drawingTooManyPoints);
      return;
    }
    if (shape.isDimension && _drawingPoints.length == 1) {
      final first = _drawingPoints.first;
      if (shape == DrawingShape.horizontalDimension && point.x == first.x ||
          shape == DrawingShape.verticalDimension && point.y == first.y) {
        widget.onPlacementError?.call(() => l10n.drawingPositiveSize);
        return;
      }
    }
    if (shape.isArc &&
        (_drawingPoints.isNotEmpty && point == _drawingPoints.first ||
            _drawingPoints.length == 2 &&
                !DrawingGeometry.validArc(
                  _drawingPoints.first,
                  _drawingPoints.last,
                  point,
                ))) {
      widget.onPlacementError?.call(() => l10n.drawingArcDirection);
      return;
    }
    if (_drawingPoints.lastOrNull == point) return;
    setState(() {
      _lastPoint = point;
      _drawingPoints.add(point);
      _previewPoints();
    });
    if (!shape.isChain && _drawingPoints.length == 3) _finishPoints();
  }

  SchematicLabel? _labelAt(Offset point) {
    if (widget.mode != CanvasMode.select ||
        widget.readOnly ||
        widget.onEditLabel == null) {
      return null;
    }
    final hits = _scene.layout?.labels.query(
      Rect.fromCircle(center: point, radius: .01),
    );
    return hits
        ?.where(
          (l) =>
              l.bounds.contains(point) &&
              (l.part != LabelPart.caption &&
                      l.part != LabelPart.number &&
                      l.part != LabelPart.wireNumber &&
                      l.part != LabelPart.contactImage ||
                  _zoom >= .45 ||
                  widget.selectedIds.contains(l.owner)),
        )
        .lastOrNull;
  }

  Future<void> _canvasMenu(TapUpDetails event) async {
    if (widget.readOnly || widget.pastePreview != null) return;
    final mode = widget.mode;
    final world = _toWorld(event.localPosition);
    final label = _labelAt(world);
    final targets =
        mode == CanvasMode.select ? _hits(world) : const <SelectionTarget>[];
    final chosen = targets.where(
      (item) => widget.selectedIds.contains(item.id),
    );
    final id =
        label?.owner ?? chosen.firstOrNull?.id ?? targets.firstOrNull?.id;
    final wire =
        chosen.isEmpty && targets.where((t) => t.route != null).length > 1
            ? null
            : _scene.wires[id];
    final source = widget.project;
    final manual =
        source != null &&
        wire?.isAutomatic == true &&
        widget.onMakeWireManual != null;
    final straighten =
        source == null || wire == null || widget.onEditWire == null
            ? null
            : WireEdit.straighten(widget.sheet, wire);
    final restack =
        label == null &&
        id != null &&
        widget.onRestack != null &&
        _scene.wires[id]?.isAutomatic != true;
    final device = _scene.devices[id];
    final hidden =
        widget.onEditLabel != null &&
        device != null &&
        device.labels.pins.values.any((p) => p.hidden);
    final mirror =
        widget.onMirror != null &&
        (mode == CanvasMode.place || _scene.devices.containsKey(id));
    final reset = label?.hasAnchor(widget.sheet) ?? false;
    final cableLine =
        id != null &&
                source != null &&
                widget.onEditLabel != null &&
                !widget.sheet.protectedGraphics.contains(id) &&
                widget.sheet.graphicById(id)?.cableId != null
            ? widget.sheet.graphicById(id)
            : null;
    if (!manual &&
        cableLine == null &&
        straighten == null &&
        !restack &&
        !mirror &&
        !reset &&
        label?.part != LabelPart.pin &&
        !hidden) {
      return;
    }
    final scene = _scene;
    final selection = widget.selectedIds;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final action = await showMenu<Object>(
      context: context,
      position: RelativeRect.fromSize(
        overlay.globalToLocal(event.globalPosition) & Size.zero,
        overlay.size,
      ),
      items: [
        if (manual)
          PopupMenuItem(value: 'manual', child: Text(l10n.makeWireManual)),
        if (straighten != null)
          PopupMenuItem(value: 'straighten', child: Text(l10n.straightenWire)),
        if (restack) ...[
          PopupMenuItem(value: 'front', child: Text(l10n.bringToFront)),
          PopupMenuItem(value: 'back', child: Text(l10n.sendToBack)),
        ],
        if (mirror)
          PopupMenuItem(value: 'mirror', child: Text(l10n.mirrorSymbols)),
        if (hidden)
          PopupMenuItem(value: 'show', child: Text(l10n.showPinLabels)),
        if (reset) PopupMenuItem(value: 'reset', child: Text(l10n.resetLabel)),
        if (cableLine != null) ...[
          PopupMenuItem(
            value: 'alignCores',
            child: Text(l10n.alignCableLabels),
          ),
          if (cableLine.cableAnchors.isNotEmpty)
            PopupMenuItem(
              value: 'resetCores',
              child: Text(l10n.resetCableLabels),
            ),
        ],
        if (label?.part == LabelPart.pin) ...[
          PopupMenuItem(value: 'hide', child: Text(l10n.hidePinLabel)),
          const PopupMenuDivider(),
          PopupMenuItem(enabled: false, child: Text(l10n.pinLabelSide)),
          PopupMenuItem(value: 'auto', child: Text(l10n.autoLabelSide)),
          for (final side in PortSide.values)
            PopupMenuItem(
              value: side,
              child: Text(switch (side) {
                PortSide.left => l10n.left,
                PortSide.right => l10n.right,
                PortSide.top => l10n.top,
                PortSide.bottom => l10n.bottom,
              }),
            ),
        ],
      ],
    );
    if (!mounted ||
        scene != _scene ||
        widget.readOnly ||
        mode != widget.mode ||
        !setEquals(selection, widget.selectedIds)) {
      return;
    }
    if (action == 'manual' && wire != null) {
      widget.onMakeWireManual?.call(source!, wire);
    } else if (action == 'straighten' && straighten != null) {
      if (!selection.contains(wire!.id)) widget.onSelectionChanged({wire.id});
      widget.onEditWire?.call(source!, straighten);
    } else if ((action == 'front' || action == 'back') && id != null) {
      if (!selection.contains(id)) widget.onSelectionChanged({id});
      widget.onRestack?.call(action == 'front');
    } else if (action == 'mirror') {
      if (id != null && !selection.contains(id)) {
        widget.onSelectionChanged({id});
      }
      widget.onMirror?.call();
    } else if (action == 'show' && device != null) {
      widget.onEditLabel?.call(
        UpdateDevice(
          widget.sheet.id,
          device.copyWith(
            labels: device.labels.copyWith(
              pins: device.labels.pins.map(
                (id, pin) => MapEntry(id, pin.copyWith(hidden: false)),
              ),
            ),
          ),
        ),
      );
    } else if (cableLine != null &&
        (action == 'alignCores' || action == 'resetCores') &&
        identical(source, widget.project)) {
      try {
        final next =
            action == 'resetCores'
                ? cableLine.copyWith(cableAnchors: const {})
                : PrintedDocument(
                  source!,
                ).sheet(widget.sheet).alignCableLabels(cableLine.id);
        widget.onEditLabel?.call(UpdateGraphic(widget.sheet.id, next));
      } on EcadException catch (e) {
        widget.onPlacementError?.call(() => e.message);
      }
    } else if (label != null && action == 'reset') {
      widget.onEditLabel?.call(label.move(widget.sheet, null));
    } else if (label != null && action == 'hide') {
      widget.onEditLabel?.call(
        label.editPin(widget.sheet, (pin) => pin.copyWith(hidden: true)),
      );
    } else if (label != null && (action is PortSide || action == 'auto')) {
      final side =
          action is PortSide ? device!.transform.localSide(action) : null;
      final previous = device!.labels.pins[label.portId];
      if (previous?.side == side && previous?.anchor == null) return;
      widget.onEditLabel?.call(
        label.editPin(
          widget.sheet,
          (pin) => pin.copyWith(side: side, anchor: null),
        ),
      );
    }
  }

  void _wirePoint(Offset world, Vec2 point, {Set<WireEndpoint>? ports}) {
    final hits = ports ?? _portsAt(world);
    if (hits.length > 1 ||
        (hits.isEmpty &&
            _hits(world).where((t) => t.route != null).length > 1)) {
      setState(_cancelGesture);
      widget.onPlacementError?.call(
        () =>
            hits.isEmpty
                ? l10n.severalWiresMeetHereSelectATerminal
                : l10n.severalTerminalsShareThisPointChooseAnother,
      );
      return;
    }
    final port = hits.singleOrNull;
    if (port == null) {
      if (_wireStart == null) return;
      if (_via.length >= ProjectLimits.maxWaypoints) {
        widget.onPlacementError?.call(
          () => l10n.aWireCanHaveAtMostWaypoints(ProjectLimits.maxWaypoints),
        );
        return;
      }

      setState(() {
        _lastPoint = point;
        _hoverPort = null;
        _pointerWorld = _offset(point);
        if (_via.lastOrNull != point) _via = [..._via, point];
      });
      return;
    }
    if (_samePort(_wireStart, port)) return;
    final terminal = SheetRouting(widget.sheet).ports[port]!.point;
    _lastPoint = terminal;
    if (_keyboardPoint != null && _keyboardPoint != terminal) {
      _showCursor(terminal);
    }
    if (_wireStart == null) {
      setState(() {
        _wireStart = port;
        _pointerWorld = _offset(terminal);
        _hoverPort = port;
      });
    } else {
      widget.onConnect(_wireStart!, port, _via);
      setState(() {
        _wireStart = null;
        _via = const [];
      });
    }
  }

  void _pointerDown(PointerDownEvent event) {
    _hover.cancel();
    if (event.kind == PointerDeviceKind.mouse) {
      _lastPointerGlobal = event.position;
    }
    if (_activePointer != null) {
      _middleDoubleClick.reset();
      return;
    }
    if (_pendingSplit != null || _nudgeKey != null || _choosingJunction) {
      _cancelGesture();
    }
    if (_keyboardPoint != null) setState(_hideCursor);
    final world = _toWorld(event.localPosition);
    if (_pickingBase && event.buttons == kPrimaryMouseButton) {
      _focus.requestFocus();
      _pickBaseAt(world);
      return;
    }
    final target = _targetAt(world);
    final point = target.position;
    if (event.buttons == kPrimaryMouseButton &&
        !_temporaryPanPressed &&
        widget.mode != CanvasMode.pan) {
      _reportCursor(point);
      if (widget.mode == CanvasMode.select && widget.pastePreview == null) {
        _lastPoint = point;
      }
      if (_keyboardStart != null && _drawingTool) {
        _focus.requestFocus();
        _confirmDrawingPoint(point);
        return;
      }
    }
    _middleDoubleClick.down(event);
    final reference =
        _canInspect &&
                HardwareKeyboard.instance.isControlPressed &&
                event.buttons == kPrimaryMouseButton &&
                widget.onFollowDevice != null
            ? _referenceAt(world)
            : null;
    final continuationLink =
        _canInteract &&
                HardwareKeyboard.instance.isControlPressed &&
                event.buttons == kPrimaryMouseButton
            ? _continuationLinkAt(world)
            : null;
    _deviceFocus = null;
    _continuationFocus = null;
    _tapDevice = null;
    setState(_clearHover);
    _focus.requestFocus();
    _pointerWorld = world;
    _downLocal = event.localPosition;
    _downWorld = world;
    _activePointer = event.pointer;

    if (reference != null || continuationLink != null) {
      _pressedReference = reference;
      _pressedContinuationLink = continuationLink;
      return;
    }

    if (event.buttons & (kMiddleMouseButton | kSecondaryMouseButton) != 0 ||
        widget.mode == CanvasMode.pan ||
        _temporaryPanPressed) {
      setState(() {
        _drag = _DragKind.pan;
        _panOrigin = _pan;
      });
      return;
    }

    if (widget.pastePreview != null) return;

    if (!widget.readOnly && widget.mode == CanvasMode.place) return;

    if (!widget.readOnly && widget.mode == CanvasMode.corner) return;

    if (!widget.readOnly && widget.mode == CanvasMode.continuation) return;

    if (!widget.readOnly && widget.mode == CanvasMode.wire) {
      _wirePoint(world, point, ports: target.ports);
      return;
    }

    if (!widget.readOnly && _drawingTool) {
      if (widget.mode.multiplePoints) {
        _addPoint(point);
      } else if (widget.mode == CanvasMode.drawText) {
        _confirmDrawingPoint(point);
      } else {
        setState(() {
          _drag = _DragKind.draw;
          _downWorld = _offset(point);
          _drawingPreview = _drawingBetween(point, point);
        });
      }
      return;
    }

    if (!widget.readOnly &&
        widget.mode == CanvasMode.select &&
        widget.onUpdateGraphic != null &&
        !HardwareKeyboard.instance.isShiftPressed &&
        widget.selectedIds.length == 1) {
      final graphic = widget.sheet.graphicById(widget.selectedIds.single);
      if (graphic != null && widget.sheet.canEditLayer(graphic.layerId)) {
        for (final grip in graphic.grips(turnDistance: 24 / _zoom)) {
          if ((_offset(grip.position) - world).distance <= 6 / _zoom) {
            _activeGrip = (graphic, grip);
            _lastDeviceTap = null;
            return;
          }
        }
      }
    }
    final targets = _hits(world);
    final label = _labelAt(world);
    if (label != null && !targets.any((item) => item.id == label.owner)) {
      if (_selection[label.owner] case final owner?) targets.insert(0, owner);
    }
    final additive = HardwareKeyboard.instance.isShiftPressed;
    if (!additive &&
        label?.part != LabelPart.wireNumber &&
        !widget.readOnly &&
        widget.project != null &&
        widget.onEditWire != null) {
      final selected = widget.selectedIds.singleOrNull;
      var target =
          targets.singleOrNull ??
          targets.where((item) => item.id == selected).firstOrNull;
      if (target == null &&
          targets.any((item) => item.kind == SelectionKind.device) &&
          !targets.any(
            (item) =>
                item.origin != null && widget.selectedIds.contains(item.id),
          )) {
        final ends =
            targets
                .where((item) => item.hitWireEnd(world, _wireEndTolerance))
                .toList();
        if (ends.length > 1 ||
            ends.any((item) => widget.selectedIds.contains(item.id))) {
          _choices = targets;
          _extendChoice = false;
          _lastDeviceTap = null;
          return;
        }
        target = ends.singleOrNull;
      }
      final wire = _scene.wires[target?.id];
      if (wire != null &&
          (wire.id == selected || !widget.selectedIds.contains(wire.id))) {
        if (wire.id != selected && targets.length == 1) {
          widget.onSelectionChanged({wire.id});
        }
        if (targets.length > 1) {
          _choices = targets;
          _extendChoice = false;
        }
        _lastDeviceTap = null;
        if (!_warningAt(target!, world)) {
          _wireDrag = WireSegmentDrag.pick(
            widget.sheet,
            wire,
            Vec2(world.dx, world.dy),
          );
        }
        return;
      }
    }
    if (targets.length > 1) {
      _choices = targets;
      _extendChoice = additive;
      _lastDeviceTap = null;
      if (label != null) {
        _dragLabel = label;
      } else if (!additive && !widget.readOnly) {
        final movable = targets.where((item) => item.origin != null);
        if (movable.any((item) => widget.selectedIds.contains(item.id))) {
          _moveOrigin = _origins(widget.selectedIds);
        } else if (movable.singleOrNull case final owner?) {
          _moveOrigin = {owner.id: owner.origin!};
        }
        if (_moveOrigin.isNotEmpty) _drag = _DragKind.move;
      }
      return;
    }
    if (label != null) {
      _dragLabel = label;
      _lastDeviceTap = null;
      return;
    }
    if (targets.singleOrNull case final target?) {
      final id = target.id;
      if (additive && widget.selectedIds.contains(id)) {
        widget.onSelectionChanged({...widget.selectedIds}..remove(id));
        return;
      }
      final selection =
          widget.selectedIds.contains(id) || additive
              ? {...widget.selectedIds, id}
              : {id};
      if (!widget.selectedIds.contains(id)) {
        widget.onSelectionChanged(selection);
      }
      if (widget.readOnly) return;
      if (target.origin != null && !additive) _tapDevice = id;
      _moveOrigin = _origins(selection);
      if (_moveOrigin.isNotEmpty) _drag = _DragKind.move;
      return;
    }

    setState(() {
      _drag = _DragKind.marquee;
      _baseSelection = additive ? {...widget.selectedIds} : <String>{};
      _marqueeSelection = {..._baseSelection};
    });
    if (_baseSelection.isEmpty) widget.onSelectionChanged({});
  }

  Map<String, Vec2> _origins(Set<String> selection) => {
    for (final id in selection)
      if (_scene.selection[id]?.origin case final position?) id: position,
  };

  String _choiceLabel(SelectionTarget item) {
    final id = item.id;
    final name = switch (item.kind) {
      SelectionKind.device => l10n.device(_scene.label(_scene.devices[id]!)),
      SelectionKind.corner => junctionLabel(_scene.corners[id]),
      SelectionKind.continuation => l10n.continuation(
        _scene.resolver?.links[_scene.markers[id]?.linkId]?.label ?? '',
      ),
      SelectionKind.wire =>
        _scene.resolver == null
            ? l10n.wire
            : wireSelectionLabel(
              _scene.resolver!,
              widget.sheet,
              _scene.wires[id]!,
            ),
      SelectionKind.graphic => switch (_scene.graphics[id]!.element.kind) {
        DrawingKind.image => l10n.image,
        DrawingKind.path => l10n.path,
        DrawingKind.text => _scene.graphics[id]!.element.text,
      },
    };
    return '$name · $id';
  }

  void _chooseOverlap() {
    if (!_canInteract || _viewport.isEmpty) return;
    final view = _worldViewport;
    final box = context.findRenderObject() as RenderBox;
    void show(
      List<SelectionTarget> choices,
      Offset point, {
      bool exact = true,
    }) {
      _chooseTarget(
        choices,
        box.localToGlobal(point * _zoom + _pan),
        false,
        at: exact ? point : null,
      );
    }

    for (final point in [
      if (_keyboardPoint case final point?) _offset(point),
      if (_lastPointerGlobal case final pointer?)
        _toWorld(box.globalToLocal(pointer)),
      if (widget.selectedIds.singleOrNull case final id?)
        if (_selection[id] case final item?) item.bounds.center,
      view.center,
    ]) {
      if (!view.contains(point)) continue;
      final hits = _hits(point);
      if (hits.length > 1) return show(hits, point);
    }
    // A keyboard-only session may have neither a pointer nor a selection.
    final visible =
        _selection.nearby(view).where((item) => item.crosses(view)).toList()
          ..sort(
            (a, b) => _selection.order(b.id).compareTo(_selection.order(a.id)),
          );
    if (visible.isNotEmpty) show(visible, view.center, exact: false);
  }

  Future<void> _chooseTarget(
    List<SelectionTarget> choices,
    Offset global,
    bool extend, {
    required Offset? at,
  }) async {
    final scene = _scene;
    final mode = widget.mode;
    final original = {...widget.selectedIds};
    if (at != null && choices.where((t) => t.route != null).length > 1) {
      final warning = choices.any((item) => _warningAt(item, at));
      widget.onPlacementError?.call(
        () =>
            warning
                ? l10n.ambiguousWireWarning
                : l10n.severalWiresMeetHereSelectTheWire,
      );
    }
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final id = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(
        overlay.globalToLocal(global) & Size.zero,
        overlay.size,
      ),
      items: [
        for (final item in choices)
          PopupMenuItem(
            value: item.id,
            key: ValueKey('select-${item.id}'),
            child: Text(
              _choiceLabel(item),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
    if (!mounted ||
        id == null ||
        scene != _scene ||
        mode != widget.mode ||
        !setEquals(original, widget.selectedIds)) {
      return;
    }
    final selection = extend ? original : <String>{};
    if (!selection.remove(id)) selection.add(id);
    widget.onSelectionChanged(selection);
  }

  void _resetMove() {
    _wireDrag = null;
    _wireEdit = null;
    _previewPositions = {};
    _movePreview = null;
    _previewIndex = null;
    _dragTurns = 0;
    _turned?.dispose();
    _turned = null;
  }

  bool _rotateDrag(int steps) {
    if (_drag != _DragKind.move && _nudgeKey == null ||
        _moveOrigin.isEmpty ||
        widget.onMoveSelection == null ||
        widget.readOnly) {
      return false;
    }
    setState(() {
      _dragTurns = (_dragTurns + steps) % 4;
      _dragSnap = null;
      _turned?.dispose();
      _turned = null;
      if (_dragTurns != 0) {
        final selected = widget.sheet.copyWith(
          devices: [
            for (final id in _moveOrigin.keys)
              if (_scene.devices[id] case final d?) d,
          ],
          continuations: [
            for (final id in _moveOrigin.keys)
              if (_scene.markers[id] case final m?) m,
          ],
          corners: [
            for (final id in _moveOrigin.keys)
              if (_scene.corners[id] case final c?) c,
          ],
          graphics: [
            for (final id in _moveOrigin.keys)
              if (_scene.graphics[id] case final g?) g.element,
          ],
          wires: const [],
        );
        _turned = _Scene(
          moveSchematicSelection(
            selected,
            _moveOrigin,
            quarterTurns: _dragTurns,
          ),
          widget.project,
          baseline: _scene,
        );
      }
      if (_nudgeKey == null) {
        _updateDrag(_pointerWorld ?? _downWorld!, turned: true);
      } else {
        _movePreview = null;
        _previewIndex = null;
      }
    });
    return true;
  }

  void _updateDrag(Offset world, {bool turned = false}) {
    if (_choices.isNotEmpty &&
        _previewPositions.isEmpty &&
        !_moveOrigin.keys.any(widget.selectedIds.contains)) {
      widget.onSelectionChanged(_moveOrigin.keys.toSet());
    }
    final shift = world - _downWorld!;
    _dragSnap ??= PinSnap(
      widget.sheet,
      movingSheet: _turned?.sheet,
      grid: SchematicCanvas.gridSpacing,
      movingIds: _moveOrigin.keys.toSet(),
      wireIndex: _scene.wires,
    );
    final delta =
        !widget.showGrid && _moveOrigin.keys.any(_scene.graphics.containsKey)
            ? Vec2(shift.dx, shift.dy)
            : _dragSnap!.snapDelta(Vec2(shift.dx, shift.dy));
    final next = {
      for (final entry in _moveOrigin.entries)
        entry.key: Vec2(entry.value.x + delta.x, entry.value.y + delta.y),
    };
    if (turned || !mapEquals(next, _previewPositions)) {
      _previewPositions = next;
      _movePreview = null;
      _previewIndex = null;
    }
  }

  void _pointerMove(PointerMoveEvent event) {
    _middleDoubleClick.move(event);
    if (event.kind == PointerDeviceKind.mouse) {
      _lastPointerGlobal = event.position;
    }
    if (event.pointer != _activePointer) return;
    if ((_pressedReference != null || _pressedContinuationLink != null) &&
        (event.localPosition - _downLocal!).distance > 3) {
      _pressedReference = null;
      _pressedContinuationLink = null;
    }
    final world = _toWorld(event.localPosition);
    final target = _targetAt(world);
    _reportCursor(target.position);
    if (_drag == _DragKind.draw) {
      _updateToolPreview(target);
      _hover.refresh();
      return;
    }
    setState(() {
      _pointerWorld = world;
      if (_wireDrag case final drag?) {
        if ((event.localPosition - _downLocal!).distance < 3 &&
            _wireEdit == null) {
          return;
        }
        _wireEdit = drag.move(_drawingPoint(world - _downWorld!));
        if (_wireEdit != null && !widget.selectedIds.contains(drag.wire.id)) {
          widget.onSelectionChanged({drag.wire.id});
        }
        _previewIndex = null;
        return;
      }
      if (_activeGrip case (final original, final grip)) {
        final shift = world - _downWorld!;
        final delta =
            grip.kind == GripKind.turn
                ? Vec2(shift.dx, shift.dy)
                : _drawingPoint(shift);
        final changed = original.pullGrip(grip, grip.position + delta);
        final layer = widget.sheet.drawingLayer(changed.layerId);
        _gripVisual?.dispose();
        _drawingPreview = changed;
        _gripVisual = DrawingVisual(
          layer?.resolve(changed) ?? changed,
          language: widget.project?.documentLanguage,
        );
        _previewIndex = null;
        return;
      }
      switch (_drag) {
        case _DragKind.pan:
          if (_pan == _panOrigin) widget.controller.remember();
          _fitted = false;
          _pan = _panOrigin! + event.localPosition - _downLocal!;
        case _DragKind.move:
          if ((event.localPosition - _downLocal!).distance < 3 &&
              _previewPositions.isEmpty) {
            return;
          }
          _updateDrag(world);
        case _DragKind.marquee:
          if ((event.localPosition - _downLocal!).distance < 3) return;
          _marquee = Rect.fromPoints(_downWorld!, world);
          _marqueeSelection = {
            ..._baseSelection,
            ..._selection.window(_downWorld!, world),
          };
        case _DragKind.draw:
        case _DragKind.none:
          break;
      }
    });
    if (_drag == _DragKind.pan) _scheduleStats();
  }

  void _pointerUp(PointerEvent event) {
    if (event.kind == PointerDeviceKind.mouse) {
      _lastPointerGlobal = event.position;
    }
    if (event.pointer != _activePointer) return;
    if (event is PointerUpEvent &&
        _drag != _DragKind.pan &&
        (event.localPosition - _downLocal!).distance < 3) {
      _lastClickWorld = _toWorld(event.localPosition);
    }
    final fit = event is PointerUpEvent && _middleDoubleClick.up(event);
    final reference = _pressedReference;
    final continuationLink = _pressedContinuationLink;
    _pressedReference = null;
    _pressedContinuationLink = null;
    if (reference != null || continuationLink != null) {
      setState(() {
        _activePointer = null;
        _lastDeviceTap = null;
      });
      if (HardwareKeyboard.instance.isControlPressed &&
          event is PointerUpEvent &&
          (event.localPosition - _downLocal!).distance < 3) {
        if (reference != null &&
            identical(_referenceAt(_toWorld(event.localPosition)), reference)) {
          widget.onFollowDevice?.call(reference.sourceId, reference.target);
        } else if (continuationLink != null &&
            _continuationLinkAt(_toWorld(event.localPosition)) ==
                continuationLink) {
          widget.onFollowContinuation?.call(
            continuationLink.source,
            continuationLink.target,
          );
        }
      }
      return;
    }
    final click =
        !widget.readOnly &&
        _drag == _DragKind.none &&
        (event.localPosition - _downLocal!).distance < 3;
    String? editDevice;
    if (_tapDevice != null &&
        _drag == _DragKind.move &&
        _previewPositions.isEmpty &&
        (event.localPosition - _downLocal!).distance < 3) {
      final previous = _lastDeviceTap;
      if (previous != null &&
          previous.$1 == _tapDevice &&
          (event.localPosition - previous.$2).distance <= kDoubleTapSlop &&
          event.timeStamp - previous.$3 <= kDoubleTapTimeout) {
        editDevice = _tapDevice;
        _lastDeviceTap = null;
      } else {
        _lastDeviceTap = (_tapDevice!, event.localPosition, event.timeStamp);
      }
    } else {
      _lastDeviceTap = null;
    }
    _tapDevice = null;
    final choices = _choices;
    _choices = const [];
    if (_wireEdit case final edit?) {
      if (event is PointerUpEvent) {
        widget.onEditWire?.call(widget.project!, edit);
      }
    } else if (_activeGrip case (final original, _)) {
      final changed = _drawingPreview;
      _clearGrip();
      if (changed != null &&
          event is PointerUpEvent &&
          !identical(changed, original)) {
        widget.onUpdateGraphic?.call(original, changed);
      }
    } else if (choices.isNotEmpty &&
        event is PointerUpEvent &&
        _previewPositions.isEmpty &&
        (event.localPosition - _downLocal!).distance < 3) {
      _chooseTarget(choices, event.position, _extendChoice, at: _downWorld);
    } else if (_dragLabel case final label?) {
      if ((event.localPosition - _downLocal!).distance >= 3) {
        final delta = _toWorld(event.localPosition) - _downWorld!;
        widget.onEditLabel?.call(
          label.move(widget.sheet, label.bounds.center + delta),
        );
      } else if (HardwareKeyboard.instance.isShiftPressed) {
        final selection = {...widget.selectedIds};
        if (!selection.remove(label.owner)) selection.add(label.owner);
        widget.onSelectionChanged(selection);
      } else {
        widget.onSelectionChanged({label.owner});
      }
    } else if (_drag == _DragKind.move && _previewPositions.isNotEmpty) {
      final changed = <String, Vec2>{};
      for (final entry in _previewPositions.entries) {
        final original = _moveOrigin[entry.key]!;
        if (_dragTurns != 0 || entry.value != original) {
          changed[entry.key] = entry.value;
        }
      }
      if (changed.isNotEmpty) _finishMove(changed);
    } else if (_drag == _DragKind.marquee) {
      if ((event.localPosition - _downLocal!).distance >= 3) {
        widget.onSelectionChanged({
          ..._baseSelection,
          ..._selection.window(_downWorld!, _toWorld(event.localPosition)),
        });
      }
    } else if (_drag == _DragKind.draw &&
        _drawingPreview != null &&
        (widget.mode.shape?.isFrame != true ||
            _drawingPreview!.width > 0 && _drawingPreview!.height > 0) &&
        (_drawingPreview!.width + _drawingPreview!.height) * _zoom >= 3) {
      final drawing = _drawingPreview!;
      _lastPoint = drawing.toSheet(drawing.geometry!.points.last);
      widget.onCreateGraphic?.call(drawing);
    }
    setState(() {
      _activePointer = null;
      _dragLabel = null;
      _drag = _DragKind.none;
      _marquee = null;
      if (_pendingSplit == null) {
        _resetMove();
      }
      _dragSnap = null;
      _moveOrigin = {};
      if (_drawingPoints.isEmpty) _drawingPreview = null;
    });
    _scheduleStats();
    if (fit) _fit();
    if (click) {
      final world = _toWorld(event.localPosition);
      if (widget.pastePreview != null) {
        _placePoint(_pastePoint(world), widget.onPlacePaste);
      } else if (widget.mode == CanvasMode.corner) {
        _placeJunction(_snap(world));
      } else if (widget.mode == CanvasMode.continuation) {
        _placePoint(_drawingPoint(world), widget.onPlaceContinuation);
      } else if (widget.mode == CanvasMode.place &&
          widget.placingDevice != null) {
        _placeAt(world);
      }
    }
    if (editDevice != null) _editObject(editDevice, editText: true);
  }

  void _placePoint(Vec2 point, ValueChanged<Vec2>? place) {
    if (place == null) return;
    _lastPoint = point;
    place(point);
  }

  void _placeJunction(Vec2 point) {
    if (widget.junctionKind == JunctionKind.corner) {
      _placePoint(point, widget.onPlaceCorner);
      return;
    }
    final preview = _junctionAt(_offset(point));
    if (preview == null) return;
    _lastPoint = (preview.commands.single as InsertJunction).corner.position;
    if (_junctionChoices.length > 1) {
      setState(() => _choosingJunction = true);
    } else {
      widget.onPlaceJunction?.call(preview);
    }
  }

  void _placeAt(Offset world) {
    final placement = _placementAt(world);
    if (_blockedPreview(placement, _placementPreview?.insertion?.original)) {
      widget.onPlacementError?.call(() => occupiedMessage);
    } else {
      _pointerWorld = null;
      _lastPoint = placement.position;
      widget.onPlaceDevice(placement.kind!, placement.position);
    }
  }

  void _finishMove(Map<String, Vec2> changed) {
    final cut = _selectionPreview?.insertion;
    if (cut != null) {
      _offerSplit(changed.entries.single, cut.original);
      return;
    }
    final devices = <String, Vec2>{
      for (final entry in changed.entries)
        if (_scene.devices.containsKey(entry.key)) entry.key: entry.value,
    };
    final graphics = <String, Vec2>{
      for (final entry in changed.entries)
        if (_scene.graphics.containsKey(entry.key)) entry.key: entry.value,
    };
    final markers = {
      for (final e in changed.entries)
        if (_scene.markers.containsKey(e.key)) e.key: e.value,
    };
    if (widget.onMoveSelection != null) {
      widget.onMoveSelection!(
        source: (project: widget.project, sheet: widget.sheet),
        quarterTurns: _dragTurns,
        devices: devices,
        graphics: graphics,
        markers: markers,
        corners: {
          for (final e in changed.entries)
            if (_scene.corners.containsKey(e.key)) e.key: e.value,
        },
      );
    } else {
      if (devices.isNotEmpty) widget.onMoveDevices(devices);
      if (graphics.isNotEmpty) widget.onMoveGraphics?.call(graphics);
    }
  }

  void _offerSplit(MapEntry<String, Vec2> drop, Wire wire) {
    final project = widget.project!;
    final target = WireInsertion.moveTarget(
      project,
      widget.sheet.id,
      drop.key,
      drop.value,
      quarterTurns: _dragTurns,
    );
    if (target == null ||
        target.wireId != wire.id ||
        target.from != wire.from ||
        target.to != wire.to) {
      widget.onPlacementError?.call(() => Msg.wireCutChanged.render());
      return;
    }
    final preview = SchematicPreview(project, widget.sheet.id, [
      MoveIntoWire(target),
    ], checkPlacement: checkSchematicPlacement);
    if (preview.problem case final error?) {
      widget.onPlacementError?.call(() => error.message);
    } else {
      _pendingSplit = preview;
    }
  }

  Widget _cursorMarker(Vec2 point, IconData icon, String label, String key) {
    final local = _offset(point) * _zoom + _pan;
    return Positioned(
      left: local.dx - 13,
      top: local.dy - 13,
      child: IgnorePointer(
        child: Icon(
          icon,
          key: ValueKey(key),
          semanticLabel: label,
          size: 26,
          color: widget.palette.selection,
          shadows: [Shadow(color: widget.palette.paper, blurRadius: 3)],
        ),
      ),
    );
  }

  String _targetLabel(SchematicPreview preview) {
    final command = preview.commands.single as InsertJunction;
    final path = _scene.wirePoints[command.targets.keys.single]!;
    final point = command.corner.position;
    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      if (WireRouter.onSegment(Vec2(a.dx, a.dy), Vec2(b.dx, b.dy), point)) {
        return a.dy == b.dy ? l10n.horizontalWire : l10n.verticalWire;
      }
    }
    return command.targets.keys.single;
  }

  Widget _withCanvasControls(Widget drawing) {
    final canvas = GestureDetector(
      onSecondaryTapUp: _canvasMenu,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.buttons != kMiddleMouseButton) _pointerDown(event);
        },
        onPointerHover: _pointerHover,
        child: drawing,
      ),
    );
    final preview = _pendingConfirmation;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Keep hover and marquee announcements from rebuilding every object node.
        Semantics(container: true, explicitChildNodes: true, child: canvas),
        if (_scene.documentPage case final page? when !page.pending)
          Positioned(right: 8, bottom: 8, child: CanvasDiagnostics(page)),
        if (preview != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      if (_choosingJunction) ...[
                        Text(l10n.chooseJunctionTarget),
                        for (final (index, choice) in _junctionChoices.indexed)
                          ChoiceChip(
                            label: Text(_targetLabel(choice)),
                            selected: _junctionChoice == index,
                            onSelected:
                                (_) => setState(() => _junctionChoice = index),
                          ),
                      ] else
                        Text(l10n.confirmWireSplit),
                      TextButton(
                        onPressed: () => setState(_cancelGesture),
                        child: Text(l10n.cancel),
                      ),
                      FilledButton(
                        onPressed:
                            preview.problem != null
                                ? null
                                : () => _confirmPending(preview),
                        child: Text(
                          _choosingJunction
                              ? l10n.insertJunction
                              : l10n.splitWire,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _editGrip(String id, DrawingGrip grip) async {
    final scene = _scene;
    final original = widget.sheet.graphicById(id);
    if (!_canInteract ||
        original == null ||
        !widget.sheet.canEditLayer(original.layerId)) {
      return;
    }
    final changed = await editDrawingGrip(context, original, grip: grip);
    if (!mounted ||
        scene != _scene ||
        !_canInteract ||
        changed == null ||
        identical(original, changed)) {
      return;
    }
    widget.onUpdateGraphic?.call(original, changed);
  }

  void _editObject(String id, {bool editText = false}) {
    if (!_canInteract) return;
    if (_scene.markers.containsKey(id)) {
      widget.onEditContinuation?.call(id);
    } else if (_scene.devices.containsKey(id)) {
      widget.onEditDevice?.call(id);
    } else if (_scene.graphics.containsKey(id) ||
        _scene.corners.containsKey(id)) {
      widget.onEditDrawingObject?.call(id, editText: editText);
    }
  }

  void _pointerHover(PointerHoverEvent event) {
    _lastPointerGlobal = event.position;
    if (_keyboardPoint != null) {
      _hideCursor();
      _hover.refresh();
    }
    _hover.schedule(() => _updateHover(event.localPosition));
  }

  bool _updateToolPreview(_PointerTarget target) {
    if (_pickingBase || _choosingJunction || widget.readOnly) return false;
    final start =
        _drag == _DragKind.draw
            ? Vec2(_downWorld!.dx, _downWorld!.dy)
            : _keyboardStart;
    if (start != null) {
      _drawingPreview = _drawingBetween(start, target.position);
      return true;
    }
    if (_drawingPoints.isNotEmpty) {
      _previewPoints(target.position);
      return true;
    }
    if (widget.pastePreview == null &&
        widget.mode != CanvasMode.wire &&
        widget.mode != CanvasMode.corner &&
        widget.mode != CanvasMode.place) {
      return false;
    }
    final pointer =
        widget.mode == CanvasMode.wire
            ? _offset(target.position)
            : target.world;
    final port = target.ports.singleOrNull;
    if (pointer == _pointerWorld && _samePort(port, _hoverPort)) return false;
    _pointerWorld = pointer;
    _hoverPort = port;
    return true;
  }

  void _updateHover(Offset local) {
    final hadFocus = _continuationFocus != null || _deviceFocus != null;
    _continuationFocus = null;
    _deviceFocus = null;
    final world = _toWorld(local);
    final target = _targetAt(world);
    _reportCursor(target.position);
    final previewChanged = _updateToolPreview(target);
    if (_pickingBase || _keyboardStart != null || _drawingPoints.isNotEmpty) {
      if (hadFocus || previewChanged) _hover.refresh();
      return;
    }
    final hoverAllowed = _canInspect;
    final reference =
        hoverAllowed && widget.onFollowDevice != null
            ? _referenceAt(world)
            : null;
    final continuationLink = _canInteract ? _continuationLinkAt(world) : null;
    final hits =
        reference == null && hoverAllowed
            ? _hits(world)
            : const <SelectionTarget>[];
    final warning = hits.any((item) => _warningAt(item, world));
    final device =
        warning ? null : hits.where((t) => t.origin != null).firstOrNull?.id;
    final infoDevice = _scene.devices.containsKey(device) ? device : null;
    final wire =
        infoDevice == null
            ? hits.where((t) => t.route != null).singleOrNull?.id
            : null;
    final hoverLocal = wire != null || infoDevice != null ? local : null;
    if (!hadFocus &&
        !previewChanged &&
        wire == _hoverWire &&
        infoDevice == _hoverInfoDevice &&
        hoverLocal == _hoverLocal &&
        reference == _hoverReference &&
        continuationLink == _hoverContinuationLink &&
        device == _hoverDevice) {
      return;
    }
    _hoverWire = wire;
    _hoverReference = reference;
    _hoverContinuationLink = continuationLink;
    _hoverInfoDevice = infoDevice;
    _hoverLocal = hoverLocal;
    _hoverDevice = device;
    _overrideDrawingCursor?.call(_linkCursor);
    _hover.refresh();
  }

  void _pointerExit(PointerExitEvent event) {
    _clearHover();
    if (_keyboardPoint == null) _pointerWorld = null;
    _lastPointerGlobal = null;
    _reportCursor();
    _hoverDevice = null;
    _hoverPort = null;
    _hover.refresh();
  }

  DeviceCrossReference? _referenceAt(Offset world) {
    if (_scene.references.isEmpty) return null;
    final ids =
        _scene.index
            .query(Rect.fromCircle(center: world, radius: 1))
            .where((key) => key.startsWith('r:'))
            .map((key) => key.substring(2))
            .toList()
          ..sort(
            (a, b) => _scene.deviceOrder[b]!.compareTo(_scene.deviceOrder[a]!),
          );
    for (final id in ids) {
      if (_zoom < .45 && !widget.selectedIds.contains(id)) continue;
      for (final reference
          in _scene.references[id] ?? const <DeviceCrossReference>[]) {
        if (reference.bounds.contains(world)) return reference;
      }
    }
    return null;
  }

  _ContinuationHit? _continuationLinkAt(Offset world) {
    if (widget.onFollowContinuation == null) return null;
    for (final link in _scene.continuationReferences.values) {
      if (!link.referenceBounds.contains(world)) continue;
      for (final run in link.references) {
        if (run.contains(world)) {
          return (source: link.markerId, target: run.target);
        }
      }
    }
    for (final link in _scene.continuationReferences.values) {
      final marker = _scene.markers[link.markerId]!;
      if (continuationBounds(marker).inflate(4).contains(world) ||
          (_offset(marker.position) - world).distance <= 5) {
        return (source: link.markerId, target: null);
      }
    }
    return null;
  }

  bool _modifiersChanged(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.controlLeft ||
        event.logicalKey == LogicalKeyboardKey.controlRight) {
      if (mounted) _hover.refresh();
      _overrideDrawingCursor?.call(_linkCursor);
    }
    return false;
  }

  bool _nudge(KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent && key == _nudgeKey) {
      if (!event.synthesized && ModalRoute.isCurrentOf(context) != false) {
        _finishMove(_previewPositions);
      }
      setState(() {
        _nudgeKey = null;
        _moveOrigin = {};
        if (_pendingSplit == null) _cancelGesture();
      });
      return true;
    }
    final direction = _arrow(key);
    if (direction == null || _keyboardPoint != null || _pickingBase) {
      return false;
    }
    if (_drag == _DragKind.move || _nudgeKey != null && _nudgeKey != key) {
      return widget.shortcuts.commandFor(event) != EditorCommand.rotate &&
          !widget.shortcuts.reverseRotation(event);
    }
    final delta = direction * _coordinates.increment;
    final keys = HardwareKeyboard.instance;
    if (event.synthesized ||
        !_focus.hasPrimaryFocus ||
        ModalRoute.isCurrentOf(context) == false ||
        keys.isControlPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed ||
        keys.isAltPressed ||
        widget.shortcuts.commandFor(event) != null) {
      return false;
    }
    if (event is KeyDownEvent &&
        _canInteract &&
        widget.selectedIds.isNotEmpty) {
      final origins = _origins(widget.selectedIds);
      if (origins.isEmpty) return false;
      _moveOrigin = origins;
      _previewPositions = origins;
      _nudgeKey = key;
      _clearHover();
    } else if (event is! KeyRepeatEvent || _nudgeKey != key) {
      return false;
    }
    setState(() {
      _previewPositions = {
        for (final entry in _previewPositions.entries)
          entry.key: entry.value + delta,
      };
      _movePreview = null;
      _previewIndex = null;
    });
    return true;
  }

  SchematicPreview? get _pendingConfirmation =>
      _choosingJunction ? _junctionChoices[_junctionChoice] : _pendingSplit;

  void _confirmPending(SchematicPreview preview) {
    if (!identical(_pendingConfirmation, preview) || preview.problem != null) {
      return;
    }
    final confirm =
        _choosingJunction ? widget.onPlaceJunction : widget.onMoveIntoWire;
    setState(_cancelGesture);
    confirm?.call(preview);
  }

  // Moving focus to the choice bar would cancel the pending choice.
  bool _confirmationKey(KeyEvent event) {
    final preview = _pendingConfirmation;
    if (preview == null ||
        event is KeyUpEvent ||
        event.synthesized ||
        ModalRoute.isCurrentOf(context) == false) {
      return false;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (event is KeyDownEvent) _confirmPending(preview);
      return true;
    }
    if (!_choosingJunction) return _arrow(key) != null;
    final direction = _arrow(key);
    if (direction == null) return false;
    setState(() {
      _junctionChoice =
          (_junctionChoice + (direction.x + direction.y).sign.toInt()) %
          _junctionChoices.length;
    });
    return true;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_confirmationKey(event) || _handleCursor(event) || _nudge(event)) {
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent && event.logicalKey == _temporaryPanKey) {
      setState(() {
        _temporaryPanPressed = false;
        _temporaryPanKey = null;
      });
      _scheduleStats();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent || ModalRoute.isCurrentOf(context) == false) {
      return KeyEventResult.ignored;
    }
    if (!_pickingBase && _drawingPoints.isNotEmpty) {
      if (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter) {
        _finishPoints();
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.backspace) {
        setState(() {
          _drawingPoints.removeLast();
          _lastPoint = _drawingPoints.lastOrNull;
          _previewPoints();
        });
        return KeyEventResult.handled;
      }
    }
    final command = widget.shortcuts.commandFor(event);
    if ((_drag == _DragKind.move || _nudgeKey != null) && !event.synthesized) {
      final reverse =
          command == null && widget.shortcuts.reverseRotation(event);
      if ((command == EditorCommand.rotate || reverse) &&
          _rotateDrag(reverse ? -1 : 1)) {
        return KeyEventResult.handled;
      }
    }
    if (command == EditorCommand.temporaryPan) {
      setState(() {
        _clearHover();
        _temporaryPanPressed = true;
        _temporaryPanKey = event.logicalKey;
      });
      return KeyEventResult.handled;
    }
    if (command == EditorCommand.chooseOverlap) {
      _chooseOverlap();
      return KeyEventResult.handled;
    }
    if (command == EditorCommand.editProperties) {
      if (_canInteract && widget.selectedIds.length == 1) {
        _editObject(widget.selectedIds.single);
      }
      return KeyEventResult.handled;
    }
    if (command == EditorCommand.followContinuation) {
      _followContinuation();
      return KeyEventResult.handled;
    }
    if (command == EditorCommand.cancelTool) {
      setState(_cancelGesture);
      // The workspace also returns the active tool to selection.
      return KeyEventResult.ignored;
    }
    if (!widget.readOnly &&
        command == EditorCommand.deleteSelection &&
        widget.selectedIds.length == 1 &&
        _scene.wires.containsKey(widget.selectedIds.single)) {
      widget.onDeleteWire(widget.selectedIds.single);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  MouseCursor get _cursor {
    if (_wireDrag case final drag?) {
      return drag.vertical
          ? SystemMouseCursors.resizeLeftRight
          : SystemMouseCursors.resizeUpDown;
    }
    if (widget.pastePreview != null) return SystemMouseCursors.precise;
    if (_drag == _DragKind.pan) return SystemMouseCursors.grabbing;
    if (_linkCursor) {
      return SystemMouseCursors.click;
    }
    if (widget.mode == CanvasMode.pan || _temporaryPanPressed) {
      return SystemMouseCursors.grab;
    }
    if (!widget.readOnly &&
        (widget.mode == CanvasMode.corner ||
            widget.mode == CanvasMode.continuation ||
            widget.mode == CanvasMode.place ||
            widget.mode == CanvasMode.wire ||
            _drawingTool)) {
      return SystemMouseCursors.precise;
    }
    if (widget.readOnly && _hoverDevice != null) {
      return SystemMouseCursors.click;
    }
    if (_hoverDevice != null || _drag == _DragKind.move) {
      return SystemMouseCursors.move;
    }
    return SystemMouseCursors.precise;
  }

  @override
  Widget build(BuildContext context) {
    if (_scene.pending) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(
      builder: (context, constraints) {
        final nextSize = constraints.biggest;
        if (_viewport != nextSize) {
          _middleDoubleClick.reset();
          _clearHover();
          final previous = _viewport;
          _viewport = nextSize;
          if (_fitted) {
            _fit(rebuild: false);
          } else {
            _pan += Offset(
              (nextSize.width - previous.width) / 2,
              (nextSize.height - previous.height) / 2,
            );
            _scheduleStats();
          }
        }
        final selected =
            _drag == _DragKind.marquee ? _marqueeSelection : widget.selectedIds;
        final move = _selectionPreview;
        final drawing = _SchematicPainter(
          scene: _scene,
          turned: _turned,
          palette: _canvasPalette,
          images: _images,
          editingGraphic: _gripVisual?.element.id,
          showGrips:
              !widget.readOnly &&
              widget.mode == CanvasMode.select &&
              widget.onUpdateGraphic != null &&
              widget.pastePreview == null,
          pan: _pan,
          zoom: _zoom,
          showGrid: widget.showGrid,
          selectedIds: selected,
          committedSelection: widget.selectedIds,
          onEditGrip: _editGrip,
          previewPositions: _displayPositions(move),
          dragLabel: _dragLabel,
          labelDelta:
              _dragLabel != null && _pointerWorld != null
                  ? _pointerWorld! - _downWorld!
                  : Offset.zero,
          move: move,
          marquee: _marquee,
          previewWires:
              !widget.readOnly &&
              (widget.mode == CanvasMode.place ||
                  widget.mode == CanvasMode.corner &&
                      widget.junctionKind != JunctionKind.corner),
          wireStart: _wireStart,
          wireMode: !widget.readOnly && widget.mode == CanvasMode.wire,
          onSelectDevice: (id) => widget.onSelectionChanged({id}),
        );
        return ListenableBuilder(
          listenable: _hover,
          builder: _buildHover,
          child: Semantics(
            label: '${widget.sheet.type.label}, ${widget.sheet.name}',
            customSemanticsActions:
                _canInteract
                    ? {
                      CustomSemanticsAction(
                            label: l10n.chooseOverlappingObjects,
                          ):
                          _chooseOverlap,
                    }
                    : null,
            hint:
                widget.readOnly
                    ? l10n.readOnlyPreviewClickToSelectA(
                      widget.shortcuts.labelFor(EditorCommand.temporaryPan),
                    )
                    : l10n.doubleClickOrUseToEditThe(
                      widget.shortcuts.labelFor(EditorCommand.editProperties),
                      widget.shortcuts.labelFor(
                        EditorCommand.followContinuation,
                      ),
                      widget.shortcuts.labelFor(EditorCommand.fitSheet),
                      widget.shortcuts.labelFor(EditorCommand.temporaryPan),
                      widget.shortcuts.labelFor(EditorCommand.cancelTool),
                    ),
            child: Focus(
              focusNode: _focus,
              onKeyEvent: _onKey,
              onFocusChange: (focused) {
                if (!focused) {
                  _heldArrow = null;
                  setState(() {
                    if (!_typingCoordinates && _hasPendingEdit) {
                      _cancelGesture();
                    }
                    _clearHover();
                    _temporaryPanPressed = false;
                    _temporaryPanKey = null;
                  });
                }
              },
              child: Listener(
                onPointerDown: (event) {
                  if (event.buttons == kMiddleMouseButton) {
                    _pointerDown(event);
                  }
                },
                onPointerMove: _pointerMove,
                onPointerUp: _pointerUp,
                onPointerCancel: (_) {
                  if (mounted) setState(_cancelGesture);
                },
                onPointerSignal: (event) {
                  _middleDoubleClick.reset();
                  if (event is PointerScrollEvent) {
                    GestureBinding.instance.pointerSignalResolver.register(
                      event,
                      (resolved) {
                        final scroll = resolved as PointerScrollEvent;
                        _zoomAt(
                          scroll.localPosition,
                          math.exp(-scroll.scrollDelta.dy * 0.0015),
                          continuous: true,
                        );
                      },
                    );
                  }
                },
                onPointerPanZoomStart: (_) {
                  widget.controller.remember();
                  _middleDoubleClick.reset();
                  setState(() {
                    _clearHover();
                    _panZoomActive = true;
                  });
                  _panZoomStartScale = _zoom;
                },
                onPointerPanZoomEnd:
                    (_) => setState(() => _panZoomActive = false),
                onPointerPanZoomUpdate: (event) {
                  if (!mounted) return;
                  final factor =
                      _clampZoom(_panZoomStartScale * event.scale) / _zoom;
                  final anchor = event.localPosition;
                  final world = _toWorld(anchor);
                  setState(() {
                    _clearHover();
                    _fitted = false;
                    _zoom *= factor;
                    _pan = anchor - world * _zoom + event.panDelta;
                  });
                  _scheduleStats();
                },
                child: _withCanvasControls(
                  ListenableBuilder(
                    listenable: _hover,
                    builder:
                        (context, sheet) =>
                            _buildOverlay(context, drawing, sheet!),
                    child: RepaintBoundary(
                      key: const ValueKey('schematic-scene'),
                      child: CustomPaint(painter: drawing, isComplex: true),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHover(BuildContext context, Widget? child) {
    return CanvasHoverOverlay(
      contextIdentity: widget.documentIdentity ?? widget.controller,
      info:
          _hoverInfoDevice == null || _scene.resolver == null
              ? null
              : resolveDeviceHoverInfo(
                resolver: _scene.resolver!,
                sheetId: widget.sheet.id,
                deviceId: _hoverInfoDevice!,
              ),
      localPosition: _hoverLocal,
      maxWidth: 360,
      maxLines: 12,
      suppressed:
          widget.pastePreview != null ||
          widget.mode != CanvasMode.select ||
          _hasActiveGesture,
      child: WireHoverOverlay(
        contextIdentity: widget.documentIdentity ?? widget.controller,
        info:
            _hoverWire == null || _scene.resolver == null
                ? null
                : resolveWireRouteHoverInfo(
                  resolver: _scene.resolver!,
                  sheet: widget.sheet,
                  wireId: _hoverWire!,
                ),
        localPosition: _hoverLocal,
        active: _hoverLocal != null,
        suppressed:
            widget.pastePreview != null ||
            widget.mode != CanvasMode.select ||
            _hasActiveGesture,
        child: MouseRegion(
          cursor:
              _linkCursor
                  ? SystemMouseCursors.click
                  : DrawingCursorRegion.cursorOf(context, fallback: _cursor),
          onExit: _pointerExit,
          child: child,
        ),
      ),
    );
  }

  Widget _buildOverlay(
    BuildContext context,
    _SchematicPainter drawing,
    Widget sheet,
  ) {
    final placement =
        !_pickingBase &&
                !widget.readOnly &&
                widget.mode == CanvasMode.place &&
                widget.placingDevice != null &&
                _pointerWorld != null
            ? _placementAt(_pointerWorld!)
            : null;
    final move = placement != null ? _placementPreview : _selectionPreview;
    final target = move?.insertion?.original;
    final blocked = _blockedPreview(placement, target);
    final junction = _pickingBase ? null : _junctionAt(_pointerWorld);
    final connections =
        junction == null
            ? _connectionHint(move)
            : [
              if (junction.problem case final problem?)
                problem.message
              else if (junction.state == PreviewState.unverified)
                l10n.routeCheckPending
              else if (junction.added.isNotEmpty)
                l10n.moveNewConnections(junction.added.length),
            ].join('   ');
    final state =
        junction != null
            ? junction.state
            : move == null || connections.isEmpty && !blocked
            ? null
            : blocked ||
                move.problem != null ||
                _scene.nets?.accepts(move, placement: placement) == false
            ? PreviewState.rejected
            : move.unverified
            ? PreviewState.unverified
            : PreviewState.proposed;
    return Stack(
      fit: StackFit.expand,
      children: [
        sheet,
        if (drawing.previewWires)
          IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('schematic-wires'),
                painter: _PreviewWires(drawing, move, junction),
                isComplex: true,
              ),
            ),
          ),
        IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(
              key: const ValueKey('schematic-overlay'),
              foregroundPainter: _pastePainter,
              painter: _SchematicOverlay(
                drawing: drawing,
                drawingPreview: _drawingPreview,
                drawingPoints: List.of(_drawingPoints),
                junction: junction,
                placingCorner:
                    !_pickingBase &&
                            !widget.readOnly &&
                            widget.junctionKind == JunctionKind.corner &&
                            widget.mode == CanvasMode.corner
                        ? widget.cornerOrientation
                        : null,
                move: move,
                via: _via,
                hoverPort: _hoverPort,
                pointerWorld:
                    widget.mode == CanvasMode.corner &&
                            _keyboardPoint == null &&
                            _pointerWorld != null
                        ? _offset(_snap(_pointerWorld!))
                        : widget.mode == CanvasMode.corner || _wireStart != null
                        ? _pointerWorld
                        : null,
                placement: placement,
                placementBlocked: blocked,
                activeReference: _hoverReference,
                activeContinuationLink: _hoverContinuationLink?.source,
                activeContinuationTarget: _hoverContinuationLink?.target,
              ),
            ),
          ),
        ),
        if (widget.controller.basePoint case final base?)
          _cursorMarker(
            base,
            Icons.add_location_alt_outlined,
            l10n.cursorPointBase,
            'sheet-base-point',
          ),
        if (_keyboardPoint case final p?)
          _cursorMarker(
            p,
            Icons.gps_fixed,
            l10n.keyboardCursor,
            'keyboard-cursor',
          ),
        if (_pickingBase)
          Positioned(
            left: 8,
            bottom: 8,
            child: IgnorePointer(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(l10n.cursorBasePrompt),
                ),
              ),
            ),
          ),
        if (widget.pastePreview != null ||
            blocked ||
            connections.isNotEmpty ||
            target != null)
          _placementHint(
            context,
            blocked,
            inserting: target != null,
            connections: connections,
            state: state,
          ),
        if (_continuationFocus != null)
          Positioned(
            left: _continuationFocus!.x * _zoom + _pan.dx - 22,
            top: _continuationFocus!.y * _zoom + _pan.dy - 22,
            child: IgnorePointer(
              child: Semantics(
                label: l10n.continuationTargetDrawingFocus,
                child: Icon(
                  Icons.center_focus_strong,
                  key: const ValueKey('continuation-focus'),
                  size: 44,
                  color: widget.palette.selection,
                ),
              ),
            ),
          ),
        if (_deviceFocus != null)
          Positioned(
            left: _deviceFocus!.x * _zoom + _pan.dx - 22,
            top: _deviceFocus!.y * _zoom + _pan.dy - 22,
            child: IgnorePointer(
              child: Icon(
                Icons.center_focus_strong,
                key: const ValueKey('device-focus'),
                size: 44,
                color: widget.palette.selection,
              ),
            ),
          ),
      ],
    );
  }
}

class _Nearest<T> {
  _Nearest(this.distance);

  double distance;
  final items = <T>{};

  void add(T item, double d) {
    if (d > distance + AutoConnect.tolerance) return;
    if (d < distance - AutoConnect.tolerance) items.clear();
    items.add(item);
    distance = math.min(d, distance);
  }
}

bool _samePort(WireEndpoint? a, WireEndpoint? b) => a == b;

Offset _offset(Vec2 value) => Offset(value.x, value.y);
Offset _portPosition(
  Device device,
  String portId,
  Map<String, Vec2> positions,
) {
  final actual = worldPortPosition(device, portId);
  final preview = positions[device.id];
  return _offset(preview == null ? actual : actual + preview - device.position);
}

typedef _PointerTarget =
    ({Offset world, double zoom, Vec2? point, Set<WireEndpoint> ports});

extension on _PointerTarget {
  Vec2 get position => point ?? Vec2(world.dx, world.dy);
}

typedef _ContinuationHit = ({String source, ContinuationTarget? target});

class _Scene {
  _Scene.pending(this.sheet, this.project, DrawingScene? drawings)
    : drawings = drawings ?? DrawingScene(),
      baseline = null,
      paste = null,
      pending = true {
    nets = null;
  }
  final bool pending;

  _Scene(
    this.sheet,
    this.project, {
    DrawingScene? drawings,
    this.baseline,
    this.paste,
    String? drawingLanguage,
  }) : pending = false,
       drawings = drawings ?? DrawingScene() {
    this.drawings.update(
      sheet,
      language: drawingLanguage ?? project?.documentLanguage,
    );
    corners.addAll({for (final c in sheet.corners) c.id: c});
    for (final c in corners.values) {
      selection.addCorner(c, dot: sheet.teeDot);
      index.insert(
        'c:${c.id}',
        Rect.fromCenter(center: _offset(c.position), width: 24, height: 24),
      );
    }
    markers.addAll({for (final m in sheet.continuations) m.id: m});
    for (final m in markers.values) {
      selection.addMarker(m);
      index.insert('m:${m.id}', continuationBounds(m).inflate(4));
    }
    if (project != null) {
      for (final marker in sheet.continuations) {
        if (printed!.markers[marker.id]!.references.any(
          (line) => line.$2 != null,
        )) {
          continuationReferences[marker.id] = layout!.markerLabels[marker.id]!;
        }
      }
    }
    for (final (order, device) in sheet.devices.indexed) {
      devices[device.id] = device;
      deviceOrder[device.id] = order;
      selection.addDevice(
        device,
        resolver,
        graphics: layout?.symbolGraphics[device.id],
      );
      final bounds = symbolBounds(device).inflate(4);
      deviceBounds[device.id] = bounds;
      var visible = bounds.inflate(45);
      if (layout case final annotations?) {
        for (final area in annotations.texts(device.id)) {
          visible = visible.expandToInclude(area);
        }
      }
      index.insert('d:${device.id}', visible);
      if (layout case final annotations?) {
        final links =
            annotations.references[device.id] ?? const <DeviceCrossReference>[];
        if (links.isNotEmpty) {
          references[device.id] = links;
          index.insert(
            'r:${device.id}',
            links.map((l) => l.bounds).reduce((a, b) => a.expandToInclude(b)),
          );
        }
      }
    }
    nets =
        symbolsOnly || resolver == null || paste != null
            ? null
            : PreviewNets.forSheet(resolver!, sheet);
    if (symbolsOnly) return;
    final routeSheet = paste?.sheet ?? sheet;
    final jumps = WireJumps.forSheet(routeSheet);
    for (final wire in layout?.routes.keys ?? AutoConnect.wires(routeSheet)) {
      if (paste != null && !paste!.includesWire(wire)) continue;
      wires[wire.id] = wire;
      final route = SheetRouting(routeSheet).route(wire);
      final points = route.points.map(_offset).toList();
      wirePoints[wire.id] = points;
      selection.addWire(
        wire.id,
        points,
        route.conflict,
        strokes: jumps[wire.id],
      );
      if (selection[wire.id] == null) continue;
      var bounds = points.fold<Rect>(
        Rect.fromCircle(
          center: points.firstOrNull ?? _offset(route.conflict!),
          radius: 1,
        ),
        (rect, point) =>
            rect.expandToInclude(Rect.fromCircle(center: point, radius: 1)),
      );
      if (route.conflict case final point?) {
        conflicts[wire.id] = point;
        if (route.unverified) unverified.add(wire.id);
        bounds = bounds.expandToInclude(
          Rect.fromCircle(center: _offset(point), radius: 1),
        );
      }
      index.insert('w:${wire.id}', bounds.inflate(8));
    }
    if (paste == null) SheetRouting(sheet).prepareMovePreview();
  }

  final _Scene? baseline;
  final SchematicPastePreview? paste;
  bool get symbolsOnly => baseline != null;
  final Sheet sheet;
  final EcadProject? project;
  late final PreviewNets? nets;
  late final snap = PinSnap(sheet, grid: SchematicCanvas.gridSpacing);
  final Map<String, ContinuationMarker> markers = {};
  final _movementLabels = Expando<Map<String, ContinuationCrossReference>>();

  Map<String, ContinuationCrossReference> movedLabels(
    MovePreview? move,
    _Scene? turned,
  ) {
    if (move == null || markers.isEmpty || resolver == null) return const {};
    if (_movementLabels[move] case final labels?) return labels;
    final changed = {
      for (final MapEntry(key: id, value: position) in move.positions.entries)
        if ((turned?.markers[id] ?? markers[id]) case final marker?)
          id: marker.copyWith(position: position),
    };
    if (changed.isEmpty) return const {};
    return _movementLabels[move] = _continuations.labels(changed);
  }

  late final _continuations = ContinuationPreview(resolver!, sheet);
  final Map<String, ConnectionCorner> corners = {};
  late final printed =
      project == null ? null : PrintedDocument(project!).sheet(sheet);
  late final ProjectResolver? resolver =
      baseline?.resolver ??
      (project == null ? null : ProjectResolver(project!));
  ({(Rect, double, double) key, Float32List points})? grid;
  late final occupancy = SchematicOccupancy(sheet, resolver);
  late final layout =
      paste?.layout ??
      (resolver == null
          ? null
          : symbolsOnly
          ? SchematicLayout.symbols(resolver!, sheet)
          : SchematicLayout(resolver!, sheet));
  DocumentPage? documentPage;
  PreparedFrameLayout get frame => documentPage?.frame ?? _standaloneFrame;
  late final _standaloneFrame = prepareFrameLayout(
    PrintedDocument(_standaloneProject).sheet(sheet).frame(0).layout,
  );
  late final EcadProject _standaloneProject = EcadProject(
    id: 'canvas',
    name: '',
    pages: [sheet],
  );
  Component? component(Device d) => resolver?.components[d.componentId];
  String label(Device d) =>
      component(d) == null
          ? ''
          : resolver!.fullDesignation(component(d)!, functionId: d.functionId);
  String subtitle(Device d) => component(d)?.description ?? '';
  String portAddress(Device d, String id) =>
      resolver?.port(d, id)?.address ?? id;
  final Map<String, Device> devices = {};
  late final selection = SelectionIndex(graphics: drawings.selection);
  final Map<String, List<DeviceCrossReference>> references = {};
  final Map<String, ContinuationCrossReference> continuationReferences = {};
  final DrawingScene drawings;
  Map<String, DrawingVisual> get graphics => drawings.graphics;
  final Map<String, int> deviceOrder = {};
  final Map<String, Wire> wires = {};
  final Map<String, Rect> deviceBounds = {};
  final Map<String, List<Offset>> wirePoints = {};
  final Map<String, Vec2> conflicts = {};
  final Set<String> unverified = {};
  final SpatialIndex<String> index = SpatialIndex();

  void dispose() => drawings.dispose();
}

// Insertion and junction previews can replace existing routes and crossings.
class _PreviewWires extends CustomPainter {
  _PreviewWires(this.drawing, MovePreview? preview, SchematicPreview? junction)
    : move =
          preview != null &&
                  (preview.insertion != null ||
                      preview.removed.isNotEmpty ||
                      preview.changedRoutes.isNotEmpty)
              ? preview
              : null,
      draft = junction != null && junction.routes.isNotEmpty ? junction : null;

  final _SchematicPainter drawing;
  final MovePreview? move;
  final SchematicPreview? draft;

  @override
  void paint(Canvas canvas, Size size) {
    final zoom = drawing.zoom;
    final pan = drawing.pan;
    final visible = Rect.fromLTWH(
      -pan.dx / zoom,
      -pan.dy / zoom,
      size.width / zoom,
      size.height / zoom,
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(zoom);
    drawing._drawWires(
      canvas,
      visible,
      drawing.scene.index.query(visible.inflate(50)),
      move,
      draft,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PreviewWires oldDelegate) =>
      drawing != oldDelegate.drawing ||
      move != oldDelegate.move ||
      draft != oldDelegate.draft;
}

class _SchematicOverlay extends CustomPainter {
  _SchematicOverlay({
    required this.drawing,
    required this.move,
    required this.drawingPreview,
    required this.drawingPoints,
    required this.junction,
    required this.placingCorner,
    required this.via,
    required this.hoverPort,
    required this.pointerWorld,
    required this.placement,
    required this.placementBlocked,
    required this.activeReference,
    required this.activeContinuationLink,
    required this.activeContinuationTarget,
  });

  final _SchematicPainter drawing;
  final MovePreview? move;
  final DrawingElement? drawingPreview;
  final List<Vec2> drawingPoints;
  final SchematicPreview? junction;
  final CornerOrientation? placingCorner;
  final List<Vec2> via;
  final WireEndpoint? hoverPort;
  final Offset? pointerWorld;
  final Device? placement;
  final bool placementBlocked;
  final DeviceCrossReference? activeReference;
  final String? activeContinuationLink;
  final ContinuationTarget? activeContinuationTarget;

  @override
  void paint(Canvas canvas, Size size) {
    final scene = drawing.scene;
    final palette = drawing.palette;
    final zoom = drawing.zoom;
    final pan = drawing.pan;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(zoom);
    final draft = junction;
    void underline(Rect area) {
      canvas.drawLine(
        area.bottomLeft,
        area.bottomRight,
        Paint()
          ..color = palette.selection
          ..strokeWidth = 1 / zoom,
      );
    }

    if (activeReference case final reference?) {
      _label(
        canvas,
        reference.text,
        reference.bounds.topLeft,
        color: palette.selection,
        size: 8.5,
      );
      underline(reference.bounds);
    }
    if (scene.continuationReferences[activeContinuationLink] case final link?) {
      for (final run in link.references) {
        if (run.target == null ||
            activeContinuationTarget != null &&
                run.target != activeContinuationTarget) {
          continue;
        }
        canvas.save();
        canvas.translate(run.center.dx, run.center.dy);
        canvas.rotate(run.radians);
        underline(run.origin & run.size);
        canvas.restore();
      }
    }
    if (hoverPort case TerminalRef(
      :final deviceId,
      :final portId,
    ) when hoverPort != drawing.wireStart) {
      final device = scene.devices[deviceId]!;
      drawing._drawPort(
        canvas,
        _portPosition(device, portId, drawing.previewPositions),
        device,
        portId,
        true,
      );
    }
    if (drawingPreview case final preview?) {
      final layer = scene.sheet.drawingLayer(preview.layerId);
      final visual = DrawingVisual(
        layer?.resolve(preview) ?? preview,
        language: scene.project?.documentLanguage,
      );
      visual.paint(
        canvas,
        ink: palette.selection,
        paper: palette.paper,
        highContrast: true,
        displayScale: zoom,
        image: drawing.images.imageFor(visual.element),
      );
      if (drawing.selectedIds.contains(preview.id) && drawing.showGrips) {
        drawing._drawGrips(canvas, preview, Offset.zero);
      }
      visual.dispose();
    }

    for (final point in drawingPoints) {
      canvas.drawCircle(
        _offset(point),
        3 / zoom,
        Paint()..color = palette.selection,
      );
    }
    final wireStart = drawing.wireStart;
    if (wireStart != null && pointerWorld != null) {
      final route = SheetRouting.previewConnection(
        scene.sheet,
        wireStart,
        Vec2(pointerWorld!.dx, pointerWorld!.dy),
        to: hoverPort,
        via: via,
      );
      if (route.points.isNotEmpty) {
        final path = _pathFromPoints(route.points.map(_offset).toList());
        for (final point in via) {
          canvas.drawCircle(
            _offset(point),
            2.5 / zoom,
            Paint()..color = palette.selection,
          );
        }
        _drawDashedPath(
          canvas,
          path,
          Paint()
            ..color =
                route.unverified
                    ? const Color(0xffbf6500)
                    : route.conflict != null
                    ? const Color(0xffc62828)
                    : palette.selection
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
          dashLength: 6,
          gapLength: 4,
        );
      }
    }

    if (draft != null) {
      drawing._drawCorner(
        canvas,
        (draft.commands.single as InsertJunction).corner,
        true,
        rejected: draft.problem != null,
      );
    } else if (placingCorner != null && pointerWorld != null) {
      drawing._drawCorner(
        canvas,
        ConnectionCorner(
          id: 'preview',
          position: Vec2(pointerWorld!.dx, pointerWorld!.dy),
          orientation: placingCorner!,
        ),
        true,
      );
    }

    if (placement case final device?) {
      final snapped = device.position;
      final blocked = placementBlocked;
      final box = symbolBounds(device).inflate(2);
      final color = blocked ? const Color(0xffcf3939) : palette.selection;
      _drawDashedPath(
        canvas,
        Path()..addRect(box),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom,
      );
      if (!blocked) {
        canvas.save();
        canvas.translate(snapped.x, snapped.y);
        if (device.symbol case TerminalSymbolSpec(:final sides)) {
          paintTerminalSymbol(
            canvas,
            TerminalSymbolGeometry(
              sides: sides,
              quarterTurns: device.rotation ~/ 90,
              mirrored: device.mirrored,
            ),
            ink: color,
          );
        } else {
          _paintSymbol(
            canvas,
            orientSymbol(device.symbolDrawing.graphics, device.transform),
            color,
          );
        }
        canvas.restore();
      }
      _label(
        canvas,
        blocked
            ? l10n.occupied
            : move?.insertion == null
            ? l10n.clickToInsert
            : l10n.insertIntoWire,
        Offset(box.left, box.top - 15),
        color: color,
        size: 9,
        weight: FontWeight.w600,
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(_SchematicOverlay oldDelegate) =>
      drawing != oldDelegate.drawing ||
      move != oldDelegate.move ||
      drawingPreview != oldDelegate.drawingPreview ||
      junction != oldDelegate.junction ||
      placingCorner != oldDelegate.placingCorner ||
      hoverPort != oldDelegate.hoverPort ||
      pointerWorld != oldDelegate.pointerWorld ||
      placement != oldDelegate.placement ||
      placementBlocked != oldDelegate.placementBlocked ||
      activeReference != oldDelegate.activeReference ||
      activeContinuationLink != oldDelegate.activeContinuationLink ||
      activeContinuationTarget != oldDelegate.activeContinuationTarget;
}

enum _PreviewStroke { added, removed, unverified }

class _SchematicPainter extends CustomPainter {
  _SchematicPainter({
    required this.scene,
    required this.palette,
    required this.pan,
    required this.zoom,
    required this.showGrid,
    required this.selectedIds,
    this.committedSelection,
    this.onEditGrip,
    required this.previewPositions,
    this.turned,
    this.dragLabel,
    this.labelDelta = Offset.zero,
    this.move,
    required this.marquee,
    required this.wireStart,
    required this.wireMode,
    required this.onSelectDevice,
    required this.images,
    this.editingGraphic,
    this.showGrips = false,
    this.previewWires = false,
    this.overlay = false,
  }) : page = scene.documentPage,
       super(
         repaint: Listenable.merge([if (!overlay) scene.frame.repaint, images]),
       );

  final DocumentPage? page;
  final _Scene scene;
  final _Scene? turned;
  final CanvasPalette palette;
  final Offset pan;
  final double zoom;
  final bool showGrid;
  final Set<String> selectedIds;
  final Set<String>? committedSelection;
  final void Function(String, DrawingGrip)? onEditGrip;
  Set<String> get semanticSelection => committedSelection ?? selectedIds;
  final String language = Languages.current;
  final Map<String, Vec2> previewPositions;
  final SchematicLabel? dragLabel;
  final Offset labelDelta;
  Offset _labelShift(String owner, LabelPart part, [String? portId]) =>
      dragLabel?.owner == owner &&
              dragLabel?.part == part &&
              dragLabel?.portId == portId
          ? labelDelta
          : Offset.zero;
  final MovePreview? move;
  final Rect? marquee;
  final WireEndpoint? wireStart;
  final bool wireMode;
  final ValueChanged<String> onSelectDevice;
  final DrawingImageCache images;
  final String? editingGraphic;
  final bool showGrips;
  final bool previewWires;
  final bool overlay;

  @override
  void paint(Canvas canvas, Size size) {
    if (overlay) {
      canvas.saveLayer(
        Offset.zero & size,
        Paint()..color = const Color(0xbbffffff),
      );
    } else {
      canvas.drawRect(Offset.zero & size, Paint()..color = palette.background);
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(pan.dx, pan.dy);
    canvas.scale(zoom);
    final visibleRect = Rect.fromLTWH(
      -pan.dx / zoom,
      -pan.dy / zoom,
      size.width / zoom,
      size.height / zoom,
    );
    if (!overlay) _drawPage(canvas, visibleRect);

    final area = visibleRect.inflate(50);
    final visible = scene.index.query(area);
    for (final id in previewPositions.keys.where(scene.devices.containsKey)) {
      visible.add('d:$id');
    }
    scene.drawings.paint(
      canvas,
      area,
      ink: palette.ink,
      paper: palette.paper,
      highContrast: palette.highContrast,
      scale: zoom,
      images: images,
      positions: previewPositions,
      turned: turned?.graphics,
      previewId: editingGraphic,
    );
    final visibleDevices =
        visible
            .where((key) => key.startsWith('d:') || key.startsWith('r:'))
            .map((key) => key.substring(2))
            .toSet()
          ..addAll([
            if (dragLabel case final label?
                when scene.devices.containsKey(label.owner))
              label.owner,
          ]);
    final orderedDevices =
        visibleDevices.toList()..sort(
          (a, b) => scene.deviceOrder[a]!.compareTo(scene.deviceOrder[b]!),
        );
    for (final id in orderedDevices) {
      final source = turned?.devices.containsKey(id) == true ? turned! : scene;
      _drawDevice(canvas, source.devices[id]!, source);
    }

    if (scene.layout case final layout?) {
      for (final entry in layout.cableLabels.entries) {
        final (id, key) = entry.key;
        final label = entry.value;
        final position = previewPositions[id];
        final delta =
            position == null
                ? Offset.zero
                : _offset(position - scene.sheet.graphicById(id)!.position);
        _label(
          canvas,
          label.text,
          label.bounds.topLeft + delta + _labelShift(id, LabelPart.cable, key),
          color: selectedIds.contains(id) ? palette.selection : palette.ink,
          size: label.size,
          weight: label.bold ? FontWeight.w600 : FontWeight.w400,
        );
      }
    }
    final movedLabels = scene.movedLabels(move, turned);
    for (final id in scene.markers.keys) {
      final marker = turned?.markers[id] ?? scene.markers[id]!;
      final pos = _offset(previewPositions[marker.id] ?? marker.position);
      final selected = selectedIds.contains(marker.id);
      final color = selected ? palette.selection : palette.ink;
      canvas.save();
      final origin = pos + _offset(marker.symbolOrigin - marker.position);
      canvas.translate(origin.dx, origin.dy);
      canvas.rotate(marker.rotation * math.pi / 180);
      _paintSymbol(canvas, marker.definition.graphics, color);
      canvas.restore();
      canvas.drawCircle(pos, 3, Paint()..color = color);
      if (selected) {
        canvas.drawRect(
          continuationBounds(
            marker,
          ).shift(pos - _offset(marker.position)).inflate(4),
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke,
        );
      }
      final label =
          movedLabels[id] ??
          turned?.layout?.markerLabels[id] ??
          scene.layout?.markerLabels[marker.id];
      final delta =
          movedLabels.containsKey(id)
              ? Offset.zero
              : pos - _offset(marker.position);
      if (label != null) {
        for (final (runs, part) in [
          (label.names, LabelPart.name),
          (label.references, LabelPart.reference),
        ]) {
          final shift = delta + _labelShift(marker.id, part);
          for (final run in runs) {
            final center = run.center + shift;
            canvas.save();
            canvas.translate(center.dx, center.dy);
            canvas.rotate(run.radians);
            _label(
              canvas,
              run.text,
              run.origin,
              color: color,
              background: palette.paper,
            );
            canvas.restore();
          }
        }
      } else {
        _label(
          canvas,
          l10n.noTarget,
          pos + const Offset(14, -10),
          color: color,
        );
      }
    }
    for (final c in scene.corners.values) {
      final corner = (turned?.corners[c.id] ?? c).copyWith(
        position: previewPositions[c.id],
      );
      _drawCorner(canvas, corner, selectedIds.contains(c.id));
    }
    if (!previewWires) _drawWires(canvas, visibleRect, visible, move);
    // Selection affordances stay above the document without recoloring the
    // imported content, which would obscure the source line and fill styles.
    for (final id in selectedIds) {
      if (editingGraphic == id) continue;
      final visual = turned?.graphics[id] ?? scene.graphics[id];
      if (visual == null ||
          !previewPositions.containsKey(id) &&
              !area.overlaps(visual.searchBounds)) {
        continue;
      }
      final preview = previewPositions[id] ?? visual.element.position;
      final delta = _offset(preview) - _offset(visual.element.position);
      // Measuring every stroke here would undo the enclosure shortcut for a group.
      final bounds =
          selectedIds.length == 1 ? visual.inkBounds : visual.searchBounds;
      final box = bounds.shift(delta).inflate(3 / zoom);
      canvas.drawRect(
        box,
        Paint()
          ..color = palette.selection
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom,
      );
      if (selectedIds.length == 1 && showGrips) {
        _drawGrips(canvas, visual.element, delta);
      }
    }

    if (marquee != null) {
      if (!palette.highContrast) {
        canvas.drawRect(
          marquee!,
          Paint()..color = palette.selection.withValues(alpha: 0.055),
        );
      }
      _drawDashedPath(
        canvas,
        Path()..addRect(marquee!),
        Paint()
          ..color = palette.selection
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom,
        dashLength: 5 / zoom,
        gapLength: 3 / zoom,
      );
    }
    canvas.restore();
    if (overlay) canvas.restore();
  }

  void _drawWires(
    Canvas canvas,
    Rect visibleRect,
    Set<String> visible,
    MovePreview? move, [
    SchematicPreview? draft,
  ]) {
    final insertionWire = move?.insertion?.original.id;
    if (draft != null && draft.routes.isNotEmpty) {
      final jumps = WireJumps.forRoutes(scene.sheet, draft.routes);
      for (final MapEntry(key: wire, value: route) in draft.routes.entries) {
        final points = route.points.map(_offset).toList();
        if (route.unverified) {
          _drawPreviewStroke(
            canvas,
            points,
            visibleRect,
            _PreviewStroke.unverified,
          );
        } else {
          _drawWire(
            canvas,
            points,
            draft.added.contains(wire),
            strokes: jumps[wire.id],
            conflict: route.conflict,
          );
        }
      }
    } else {
      final jumps = WireJumps.forMove(scene.sheet, move);
      final orderedWires =
          visible
              .where((key) => key.startsWith('w:'))
              .map((key) => key.substring(2))
              .toList()
            ..sort(
              (a, b) =>
                  scene.selection.order(a).compareTo(scene.selection.order(b)),
            );
      for (final id in orderedWires) {
        if (id != insertionWire && move?.isReused(id) == false) continue;
        _drawWire(
          canvas,
          scene.wirePoints[id]!,
          selectedIds.contains(id) || id == insertionWire,
          strokes: jumps[id],
          conflict: scene.conflicts[id],
          unverified: scene.unverified.contains(id),
        );
      }
      if (move case final preview?) {
        _drawMoveWires(canvas, preview, visibleRect.inflate(12 / zoom), jumps);
      }
    }
    if (scene.layout case final layout?) {
      for (final entry in layout.wireNumbers.entries) {
        final selected = selectedIds.contains(entry.key);
        if (zoom < .45 && !selected) continue;
        final line = entry.value;
        final bounds = line.bounds.shift(
          _labelShift(entry.key, LabelPart.wireNumber),
        );
        if (!visibleRect.overlaps(bounds)) continue;
        _label(
          canvas,
          line.text,
          bounds.topLeft,
          color: selected ? palette.selection : palette.ink,
          size: line.size,
          weight: FontWeight.w400,
        );
      }
    }
  }

  void _drawCorner(
    Canvas canvas,
    ConnectionCorner corner,
    bool selected, {
    bool rejected = false,
  }) {
    final color =
        rejected
            ? const Color(0xffc62828)
            : selected
            ? palette.selection
            : palette.wire;
    for (final path in corner.paths) {
      canvas.drawPath(
        _pathFromPoints(path.map(_offset).toList()),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }
    final radius = corner.dotRadius(scene.sheet.teeDot);
    if (radius > 0) {
      canvas.drawCircle(
        _offset(corner.position),
        radius,
        Paint()..color = color,
      );
    }
    if (selected) {
      canvas.drawRect(
        Rect.fromCenter(
          center: _offset(corner.position),
          width: 26,
          height: 26,
        ),
        Paint()
          ..color = palette.selection
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom,
      );
    }
    if (wireMode) {
      for (final port in corner.arms) {
        canvas.drawCircle(
          _offset(corner.portPosition(port)!),
          3.5,
          Paint()
            ..color = palette.selection
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1 / zoom,
        );
      }
    }
  }

  void _drawPage(Canvas canvas, Rect visible) {
    final transform = SheetTransform(scene.sheet);
    final bounds = transform.paperBoundsUnits;
    final page = Rect.fromLTWH(bounds.x, bounds.y, bounds.width, bounds.height);
    if (!palette.highContrast) {
      canvas.drawRect(
        page.shift(const Offset(3, 4)),
        Paint()..color = palette.ink.withValues(alpha: 0.05),
      );
    }
    canvas.drawRect(page, Paint()..color = palette.paper);
    canvas.drawRect(
      page,
      Paint()
        ..color = palette.sheetBorder
        ..strokeWidth = 0.8
        ..style = PaintingStyle.stroke,
    );
    if (showGrid && scene.sheet.harnessId == null) {
      _drawGrid(canvas, visible.intersect(page));
    }
    for (final area in scene.sheet.structureAreas) {
      final rect = Rect.fromPoints(_offset(area.start), _offset(area.end));
      if (!visible.overlaps(rect)) continue;
      canvas.drawRect(
        rect,
        Paint()
          ..color = palette.selection.withValues(alpha: 0.6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom,
      );
      final title = TextPainter(
        text: TextSpan(
          text: area.structure.prefix,
          style: TextStyle(color: palette.selection, fontSize: 11),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: rect.width);
      title.paint(canvas, rect.topLeft - Offset(0, title.height));
      title.dispose();
    }
    canvas.save();
    canvas.translate(bounds.x, bounds.y);
    canvas.scale(1 / transform.mmPerUnit);
    paintFrameLayout(canvas, scene.frame, color: palette.ink);
    if (scene.documentPage case final page?
        when !page.pending && scene.sheet.harnessId != null) {
      page.drawing.paintNailboard(canvas, palette.ink);
    }
    canvas.restore();
  }

  void _drawGrid(Canvas canvas, Rect area) {
    if (area.isEmpty) return;
    var spacing = SchematicCanvas.gridSpacing;
    while (spacing * zoom < 7) {
      spacing *= 2;
    }
    final startX = (area.left / spacing).ceil() * spacing;
    final startY = (area.top / spacing).ceil() * spacing;
    final paint =
        Paint()
          ..color = palette.grid
          ..strokeWidth = (palette.highContrast ? 0.6 : 1.0) / zoom
          ..strokeCap = StrokeCap.round;
    final arm = palette.highContrast ? 1.5 / zoom : 0.0;
    final key = (area, spacing, arm);
    if (scene.grid?.key != key) {
      final columns = ((area.right - startX) / spacing).ceil();
      final rows = ((area.bottom - startY) / spacing).ceil();
      if (columns <= 0 || rows <= 0) return;
      final points = Float32List(
        columns * rows * (palette.highContrast ? 8 : 2),
      );
      var i = 0;
      for (var row = 0; row < rows; row++) {
        final y = startY + row * spacing;
        for (var column = 0; column < columns; column++) {
          final x = startX + column * spacing;
          points[i++] = x - arm;
          points[i++] = y;
          if (palette.highContrast) {
            points[i++] = x + arm;
            points[i++] = y;
            points[i++] = x;
            points[i++] = y - arm;
            points[i++] = x;
            points[i++] = y + arm;
          }
        }
      }
      scene.grid = (key: key, points: points);
    }
    canvas.drawRawPoints(
      palette.highContrast ? ui.PointMode.lines : ui.PointMode.points,
      scene.grid!.points,
      paint,
    );
  }

  void _drawGrips(Canvas canvas, DrawingElement graphic, Offset delta) {
    final paint =
        Paint()
          ..color = palette.selection
          ..strokeWidth = 1 / zoom;
    for (final grip in graphic.grips(turnDistance: 24 / zoom)) {
      final point = _offset(grip.position) + delta;
      if (grip.kind == GripKind.turn) {
        canvas.drawLine(
          point,
          point + _offset(Vec2(0, 24 / zoom).rotated(graphic.rotation)),
          paint,
        );
        canvas.drawCircle(point, 4 / zoom, paint);
      } else {
        canvas.drawRect(
          Rect.fromCenter(center: point, width: 7 / zoom, height: 7 / zoom),
          paint,
        );
      }
    }
  }

  void _drawMoveWires(
    Canvas canvas,
    MovePreview preview,
    Rect visible,
    JumpPreview jumps,
  ) {
    for (final MapEntry(key: wire, value: route) in preview.changedRoutes) {
      final points = route.points.map(_offset).toList();
      if (route.unverified) {
        _drawPreviewStroke(canvas, points, visible, _PreviewStroke.unverified);
      } else if (preview.added.contains(wire)) {
        for (final stroke in jumps[wire.id] ?? [route.points]) {
          _drawPreviewStroke(
            canvas,
            stroke.map(_offset).toList(),
            visible,
            _PreviewStroke.added,
          );
        }
      } else {
        _drawWire(
          canvas,
          points,
          selectedIds.contains(wire.id),
          strokes: jumps[wire.id],
          conflict: route.conflict,
        );
      }
    }
    for (final wire in preview.removed) {
      _drawPreviewStroke(
        canvas,
        scene.wirePoints[wire.id]!,
        visible,
        _PreviewStroke.removed,
      );
    }
  }

  void _drawPreviewStroke(
    Canvas canvas,
    List<Offset> points,
    Rect visible,
    _PreviewStroke kind,
  ) {
    if (points.isEmpty) return;
    final path = Path();
    Offset? center = visible.contains(points.first) ? points.first : null;
    var longest = 0.0;
    // Clipping before dashing bounds the work even for very long off-screen runs.
    Offset clip(Offset p) => Offset(
      p.dx.clamp(visible.left, visible.right),
      p.dy.clamp(visible.top, visible.bottom),
    );
    for (var i = 1; i < points.length; i++) {
      final start = points[i - 1], end = points[i];
      if (!Rect.fromPoints(start, end).inflate(1).overlaps(visible)) continue;
      final a = clip(start), b = clip(end);
      path
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
      final length = (a - b).distanceSquared;
      if (length > longest) {
        longest = length;
        center = (a + b) / 2;
      }
    }
    if (center == null) return;
    final paint =
        Paint()
          ..color =
              palette.highContrast
                  ? palette.ink
                  : switch (kind) {
                    _PreviewStroke.added => const Color(0xff008362),
                    _PreviewStroke.removed => const Color(0xffc62828),
                    _PreviewStroke.unverified => const Color(0xffbf6500),
                  }
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5 / zoom;
    if (kind == _PreviewStroke.added) {
      canvas.drawPath(path, paint);
    } else {
      final pending = kind == _PreviewStroke.unverified;
      _drawDashedPath(
        canvas,
        path,
        paint,
        dashLength: (pending ? 3 : 7) / zoom,
        gapLength: (pending ? 3 : 4) / zoom,
      );
      if (pending) return;
    }
    canvas.drawCircle(center, 7 / zoom, Paint()..color = palette.paper);
    paint.strokeWidth = 1.8 / zoom;
    canvas.drawCircle(center, 7 / zoom, paint);
    final dx = Offset(4 / zoom, 0), dy = Offset(0, 4 / zoom);
    canvas.drawLine(center - dx, center + dx, paint);
    if (kind == _PreviewStroke.added) {
      canvas.drawLine(center - dy, center + dy, paint);
    }
  }

  static final _strokePaths = Expando<Path>();
  static Path _jumpPath(List<List<Vec2>> strokes) {
    final path = Path();
    for (final stroke in strokes) {
      path.addPolygon(stroke.map(_offset).toList(), false);
    }
    return path;
  }

  void _drawWire(
    Canvas canvas,
    List<Offset> points,
    bool selected, {
    Vec2? conflict,
    List<List<Vec2>>? strokes,
    bool unverified = false,
  }) {
    final warning =
        unverified ? const Color(0xffbf6500) : const Color(0xffc62828);
    if (points.length < 2 && conflict == null) return;
    final path =
        strokes == null
            ? _pathFromPoints(points)
            : _strokePaths[strokes] ??= _jumpPath(strokes);
    if (selected && !palette.highContrast) {
      canvas.drawPath(
        path,
        Paint()
          ..color = palette.selection.withValues(alpha: 0.14)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 7 / zoom,
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..color =
            conflict != null
                ? warning
                : selected
                ? palette.selection
                : palette.wire
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 2 : 1.35
        ..strokeCap = StrokeCap.square
        ..strokeJoin = StrokeJoin.miter,
    );
    if (conflict != null) {
      final center = _offset(conflict);
      final outline =
          Paint()
            ..color = warning
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2;
      if (selected) {
        canvas.drawCircle(
          center,
          wireWarningRadius + 3 / zoom,
          Paint()
            ..color = palette.selection
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 / zoom,
        );
      }
      canvas.drawCircle(
        center,
        wireWarningRadius,
        Paint()..color = const Color(0xffffffff),
      );
      canvas.drawCircle(center, wireWarningRadius, outline);
      canvas.drawLine(
        center + const Offset(0, -4),
        center + const Offset(0, 1),
        outline,
      );
      canvas.drawLine(
        center + const Offset(0, 3),
        center + const Offset(0, 4),
        outline,
      );
    }
    if (selected && points.isNotEmpty) {
      for (final point in [points.first, points.last]) {
        canvas.drawCircle(point, 3 / zoom, Paint()..color = palette.selection);
      }
    }
  }

  void _drawDevice(Canvas canvas, Device device, _Scene scene) {
    final position = _offset(previewPositions[device.id] ?? device.position);
    final selected = selectedIds.contains(device.id);
    final definition = geometryFor(device);
    final annotations =
        scene.layout?.ports[device.id] ?? const <PortAnnotation>[];
    final originalBounds = scene.deviceBounds[device.id]!;
    final bounds = originalBounds.shift(position - _offset(device.position));
    if (selected && device.symbol is TerminalSymbolSpec) {
      canvas.drawCircle(
        position,
        TerminalSymbolGeometry.defaultRadius + 2,
        Paint()
          ..color = palette.selection
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom,
      );
    } else if (selected) {
      final selectionBounds = bounds.inflate(7);
      canvas.drawRect(
        selectionBounds,
        Paint()
          ..color = palette.selection
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 / zoom,
      );
      for (final corner in [
        selectionBounds.topLeft,
        selectionBounds.topRight,
        selectionBounds.bottomLeft,
        selectionBounds.bottomRight,
      ]) {
        final handle = Rect.fromCenter(
          center: corner,
          width: 4.5 / zoom,
          height: 4.5 / zoom,
        );
        canvas.drawRect(handle, Paint()..color = palette.paper);
        canvas.drawRect(
          handle,
          Paint()
            ..color = palette.selection
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1 / zoom,
        );
      }
    }

    canvas.save();
    canvas.translate(position.dx, position.dy);
    if (device.symbol case TerminalSymbolSpec(:final sides)) {
      paintTerminalSymbol(
        canvas,
        TerminalSymbolGeometry(
          sides: sides,
          quarterTurns: device.rotation ~/ 90,
          mirrored: device.mirrored,
        ),
        ink: selected ? palette.selection : palette.ink,
        paper: palette.paper,
      );
    } else if (device.kind != null) {
      _paintSymbol(
        canvas,
        scene.layout?.symbolGraphics[device.id] ??
            orientSymbol(
              scene.printed?.symbols[device.id]?.graphics ??
                  device.symbolDrawing.graphics,
              device.transform,
            ),
        selected ? palette.selection : palette.ink,
      );
    } else {
      canvas.rotate(device.rotation * math.pi / 180);
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset.zero,
          width: definition.width,
          height: definition.height,
        ),
        Paint()..color = palette.paper,
      );
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset.zero,
          width: definition.width,
          height: definition.height,
        ),
        Paint()
          ..color = palette.ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3,
      );
    }
    canvas.restore();

    // At overview scale these labels would be below five logical pixels.
    // Geometry remains visible and accessible; selecting a device restores its
    // full detail regardless of zoom.
    if (zoom >= 0.45 || selected) {
      final ink = selected ? palette.selection : palette.ink;
      final terminal = device.symbol is TerminalSymbolSpec;
      final layout = scene.layout ?? scene.occupancy.layout;
      final captions =
          layout.captionLines[device.id] ?? const <SchematicTextLine>[];
      final lines =
          terminal ? [...?layout.terminals[device.id], ...captions] : captions;
      for (final line in lines) {
        _label(
          canvas,
          line.text,
          line.bounds.topLeft +
              (position - _offset(device.position)) +
              _labelShift(
                device.id,
                terminal && !line.bold ? LabelPart.number : LabelPart.caption,
              ),
          color: line.bold || terminal ? ink : palette.muted,
          size: line.size,
          weight: line.bold ? FontWeight.w600 : FontWeight.w400,
        );
      }
      if (scene.layout?.contactImages[device.id] case final image?) {
        final shift =
            position -
            _offset(device.position) +
            _labelShift(device.id, LabelPart.contactImage);
        final origin = image.bounds.topLeft + shift;
        canvas.save();
        canvas.translate(origin.dx, origin.dy);
        _paintSymbol(canvas, image.graphics, ink);
        canvas.restore();
        for (final text in image.labels) {
          _label(
            canvas,
            text.text,
            text.bounds.topLeft + shift,
            color: ink,
            size: 8.5,
          );
        }
      }
      for (final reference
          in scene.references[device.id] ?? const <DeviceCrossReference>[]) {
        final rect = reference.bounds.shift(
          position -
              _offset(device.position) +
              _labelShift(
                device.id,
                reference.contactImage
                    ? LabelPart.contactImage
                    : LabelPart.caption,
              ),
        );
        _label(
          canvas,
          reference.text,
          rect.topLeft,
          color: palette.muted,
          size: 8.5,
        );
      }
    }

    for (final annotation in annotations) {
      _label(
        canvas,
        annotation.text,
        annotation.bounds.topLeft +
            _labelShift(device.id, LabelPart.pin, annotation.port.ref.portId) +
            const Offset(0, 1) +
            position -
            _offset(device.position),
        color: palette.ink,
        size: 9,
      );
    }
    for (final port in definition.ports) {
      final reference = TerminalRef(deviceId: device.id, portId: port.id);
      final point = _portPosition(device, port.id, previewPositions);
      final highlighted = _samePort(reference, wireStart);
      if (wireMode || selected || highlighted) {
        _drawPort(canvas, point, device, port.id, highlighted);
      } else if (zoom >= 0.45) {
        canvas.drawCircle(point, 1.8, Paint()..color = palette.wire);
      }
    }
  }

  void _drawPort(
    Canvas canvas,
    Offset point,
    Device device,
    String id,
    bool highlighted,
  ) {
    canvas.drawCircle(
      point,
      highlighted ? 5 / zoom : 2.8 / zoom,
      Paint()..color = palette.paper,
    );
    canvas.drawCircle(
      point,
      highlighted ? 5 / zoom : 2.8 / zoom,
      Paint()
        ..color = highlighted ? palette.selection : palette.muted
        ..style = PaintingStyle.stroke
        ..strokeWidth = (highlighted ? 1.5 : 1) / zoom,
    );
    if (highlighted) {
      _label(
        canvas,
        scene.portAddress(device, id),
        point + Offset(9 / zoom, -15 / zoom),
        color: palette.selection,
        background: palette.paper,
        size: 9 / zoom,
        weight: FontWeight.w500,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SchematicPainter oldDelegate) =>
      shouldRebuildSemantics(oldDelegate) ||
      page != oldDelegate.page ||
      palette != oldDelegate.palette ||
      showGrid != oldDelegate.showGrid ||
      wireMode != oldDelegate.wireMode ||
      wireStart != oldDelegate.wireStart ||
      previewWires != oldDelegate.previewWires ||
      editingGraphic != oldDelegate.editingGraphic ||
      turned != oldDelegate.turned ||
      dragLabel != oldDelegate.dragLabel ||
      labelDelta != oldDelegate.labelDelta ||
      move != oldDelegate.move ||
      marquee != oldDelegate.marquee ||
      !mapEquals(previewPositions, oldDelegate.previewPositions) ||
      !setEquals(selectedIds, oldDelegate.selectedIds);

  @override
  bool shouldRebuildSemantics(covariant _SchematicPainter oldDelegate) =>
      scene != oldDelegate.scene ||
      language != oldDelegate.language ||
      pan != oldDelegate.pan ||
      zoom != oldDelegate.zoom ||
      showGrips != oldDelegate.showGrips ||
      !setEquals(semanticSelection, oldDelegate.semanticSelection);

  @override
  SemanticsBuilderCallback get semanticsBuilder => (size) {
    final worldRect = Rect.fromLTWH(
      -pan.dx / zoom,
      -pan.dy / zoom,
      size.width / zoom,
      size.height / zoom,
    );
    final keys = scene.index.query(worldRect);
    final selected = scene.graphics[semanticSelection.singleOrNull]?.element;
    return [
      for (final key in keys)
        if (key.startsWith('d:'))
          _deviceSemantics(scene.devices[key.substring(2)]!),
      for (final id in scene.drawings.query(worldRect))
        if (scene.selection[id] != null) _graphicSemantics(scene.graphics[id]!),
      if (showGrips &&
          onEditGrip != null &&
          selected != null &&
          scene.selection[selected.id] != null)
        for (final (i, grip) in selected.grips(turnDistance: 24 / zoom).indexed)
          if (worldRect.inflate(8 / zoom).contains(_offset(grip.position)))
            CustomPainterSemantics(
              key: ValueKey((selected.id, i)),
              rect: Rect.fromCenter(
                center: _offset(grip.position) * zoom + pan,
                width: 16,
                height: 16,
              ),
              properties: SemanticsProperties(
                label: drawingGripLabel(selected, grip),
                button: true,
                hint: l10n.drawingGripAction,
                textDirection: TextDirection.ltr,
                onTap: () => onEditGrip!(selected.id, grip),
              ),
            ),
    ];
  };

  CustomPainterSemantics _graphicSemantics(DrawingVisual visual) {
    final graphic = visual.element;
    final bounds = visual.searchBounds;
    return CustomPainterSemantics(
      key: ValueKey(graphic.id),
      rect: Rect.fromLTRB(
        bounds.left * zoom + pan.dx,
        bounds.top * zoom + pan.dy,
        bounds.right * zoom + pan.dx,
        bounds.bottom * zoom + pan.dy,
      ),
      properties: SemanticsProperties(
        label: switch (graphic.kind) {
          DrawingKind.path => l10n.vectorDrawing,
          DrawingKind.text => graphic.text,
          DrawingKind.image => l10n.image,
        },
        hint: l10n.selectGraphicElement,
        button: true,
        selected: semanticSelection.contains(graphic.id),
        textDirection: TextDirection.ltr,
        onTap: () => onSelectDevice(graphic.id),
      ),
    );
  }

  CustomPainterSemantics _deviceSemantics(Device device) {
    final bounds = scene.deviceBounds[device.id]!;
    final rect = Rect.fromLTRB(
      bounds.left * zoom + pan.dx,
      bounds.top * zoom + pan.dy,
      bounds.right * zoom + pan.dx,
      bounds.bottom * zoom + pan.dy,
    );
    return CustomPainterSemantics(
      key: ValueKey(device.id),
      rect: rect,
      properties: SemanticsProperties(
        label:
            '${scene.label(device)}, '
            '${(device.kind == null ? l10n.genericBlock : schematicKindName(device.kind!))}'
            '${scene.subtitle(device).isEmpty ? '' : ', ${scene.subtitle(device)}'}',
        hint: l10n.selectDevice,
        button: true,
        selected: semanticSelection.contains(device.id),
        textDirection: TextDirection.ltr,
        onTap: () => onSelectDevice(device.id),
      ),
    );
  }
}

Path _pathFromPoints(List<Offset> points) {
  final path = Path();
  if (points.isEmpty) return path;
  path.moveTo(points.first.dx, points.first.dy);
  for (final point in points.skip(1)) {
    path.lineTo(point.dx, point.dy);
  }
  return path;
}

void _drawDashedPath(
  Canvas canvas,
  Path path,
  Paint paint, {
  double dashLength = 5,
  double gapLength = 3,
}) {
  for (final metric in path.computeMetrics()) {
    for (
      var offset = 0.0;
      offset < metric.length;
      offset += dashLength + gapLength
    ) {
      canvas.drawPath(
        metric.extractPath(
          offset,
          math.min(offset + dashLength, metric.length),
        ),
        paint,
      );
    }
  }
}

void _label(
  Canvas canvas,
  String text,
  Offset position, {
  required Color color,
  double size = 10,
  FontWeight weight = FontWeight.w400,
  double letterSpacing = 0,
  Color? background,
  double? maxWidth,
}) {
  final painter = _TextLayouts.get(text, color, size, weight, letterSpacing);
  if (maxWidth != null && painter.width > maxWidth) {
    canvas.save();
    canvas.translate(position.dx, position.dy);
    canvas.scale(maxWidth / painter.width);
    painter.paint(canvas, Offset.zero);
    canvas.restore();
    return;
  }
  if (background != null) {
    canvas.drawRect(
      (position & painter.size).inflate(2),
      Paint()..color = background,
    );
  }
  painter.paint(canvas, position);
}

/// Panning and zooming change placement, not text layout. Reusing bounded text
/// paragraphs avoids reshaping thousands of unchanged labels on every frame.
abstract final class _TextLayouts {
  static final _cache =
      <(String, Color, double, FontWeight, double), TextPainter>{};
  static const _capacity = 4096;

  static TextPainter get(
    String text,
    Color color,
    double size,
    FontWeight weight,
    double spacing,
  ) {
    final key = (text, color, size, weight, spacing);
    final existing = _cache.remove(key);
    if (existing != null) {
      _cache[key] = existing;
      return existing;
    }
    final painter = DrawingTextPainter(
      text,
      TextStyle(
        color: color,
        fontSize: size,
        fontWeight: weight,
        letterSpacing: spacing,
        height: 1.25,
      ),
    )..layout();
    _cache[key] = painter;
    if (_cache.length > _capacity) {
      _cache.remove(_cache.keys.first)!.dispose();
    }
    return painter;
  }
}

/// Compact symbol previews for the component library and the properties panel.
class SymbolPreview extends StatelessWidget {
  const SymbolPreview({
    super.key,
    required this.kind,
    required this.palette,
    this.size = 32,
    this.snapshot,
  });

  final DeviceKind kind;
  final CustomSymbol? snapshot;
  final CanvasPalette palette;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: snapshot?.name ?? schematicKindName(kind),
    image: true,
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _SymbolPreviewPainter(
          snapshot?.definition ?? definitionFor(kind),
          palette,
        ),
      ),
    ),
  );
}

class _SymbolPreviewPainter extends CustomPainter {
  const _SymbolPreviewPainter(this.definition, this.palette);

  final SymbolDefinition definition;
  final CanvasPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(
      size.width / (definition.width + 8),
      size.height / (definition.height + 8),
    );
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    _paintSymbol(
      canvas,
      definition.graphics,
      palette.ink,
      strokeWidth: (1 / scale).clamp(.9, 1.8),
    );
  }

  @override
  bool shouldRepaint(covariant _SymbolPreviewPainter oldDelegate) =>
      definition != oldDelegate.definition || palette != oldDelegate.palette;
}

void _paintSymbol(
  Canvas canvas,
  List<SymbolPrimitive> graphics,
  Color ink, {
  double strokeWidth = SymbolDefinition.strokeWidth,
}) {
  final stroke =
      Paint()
        ..color = ink
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
  final fill = Paint()..color = ink;
  for (final shape in graphics) {
    switch (shape) {
      case SymbolPath(:final points, :final closed, :final filled):
        if (points.length == 2) {
          canvas.drawLine(_offset(points.first), _offset(points.last), stroke);
          continue;
        }
        final path = Path()..moveTo(points.first.x, points.first.y);
        for (final p in points.skip(1)) {
          path.lineTo(p.x, p.y);
        }
        if (closed) path.close();
        if (filled) canvas.drawPath(path, fill);
        canvas.drawPath(path, stroke);
      case SymbolCircle(:final center, :final radius, :final filled):
        if (filled) canvas.drawCircle(_offset(center), radius, fill);
        canvas.drawCircle(_offset(center), radius, stroke);
      case SymbolText(
        :final position,
        :final text,
        :final size,
        :final centered,
      ):
        if (multilineSymbolRows(shape) case final rows?) {
          for (final row in rows) {
            _label(
              canvas,
              row.text,
              row.bounds.topLeft,
              color: ink,
              size: size,
            );
          }
          continue;
        }
        final painter = _TextLayouts.get(text, ink, size, FontWeight.w400, 0);
        painter.paint(
          canvas,
          Offset(
            position.x - (centered ? painter.width / 2 : 0),
            shape.baseline -
                painter.computeDistanceToActualBaseline(
                  TextBaseline.alphabetic,
                ),
          ),
        );
    }
  }
}
