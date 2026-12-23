import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'drawing_graphics.dart';
import 'layout_diagnostics.dart';
import '../services/cabinet_guides.dart';
import '../services/document_layout.dart';
import '../services/frame_layout.dart';
import '../app/theme.dart';
import 'drawing_cursor.dart';
import 'middle_button_double_click.dart';
import 'sheet_viewport.dart';
import 'canvas_hover_overlay.dart';
import 'schematic_canvas.dart' show CanvasMode, CanvasPalette;
import '../services/device_hover_info.dart';
import '../services/drawing_cursor_settings.dart';
import '../services/mounting_annotations.dart';
import '../app/controller.dart';
import '../app/navigation_press.dart';
import '../widgets/inventory.dart';
import '../widgets/component_operations.dart';
import '../widgets/sheet_settings.dart';
import '../widgets/occurrence_dialog.dart';
import '../widgets/diagnostic_text.dart';

class MountingCanvas extends StatefulWidget {
  const MountingCanvas({
    super.key,
    required this.app,
    this.showControls = true,
    this.isNavigationCurrent,
    this.cursorSettings = DrawingCursorSettings.defaults,
  });
  final DrawingCursorSettings cursorSettings;
  final EditorController app;
  final bool showControls;
  final bool Function()? isNavigationCurrent;
  @override
  State<MountingCanvas> createState() => _MountingCanvasState();
}

bool _contains(RectUnits box, Vec2 point) =>
    point.x >= box.x &&
    point.x <= box.x + box.width &&
    point.y >= box.y &&
    point.y <= box.y + box.height;

class _MountingDrag {
  _MountingDrag(this.layout, this.start, {this.body, this.rail})
    : assert((body == null) != (rail == null)),
      preview = layout;

  final MountingLayout layout;
  final Vec2 start;
  final MountingPlacement? body;
  final DinRail? rail;
  MountingLayout preview;
  MountingPlacement? moved;
  UpdateMountingLayout? shift;
  Vec2? snappedGrab;

  void update(Vec2 point) {
    final delta = point - start;
    if (rail case final r?) {
      final target =
          r.startMm + Vec2(delta.x.roundToDouble(), delta.y.roundToDouble());
      final command = UpdateMountingLayout(
        layout.copyWith(
          rails: [
            for (final item in layout.rails)
              if (item == r) item.copyWith(startMm: target) else item,
          ],
        ),
      );
      snappedGrab = start + (target - r.startMm);
      shift = command;
      preview = command.resolve(layout);
      return;
    }
    final pos = body!.centerMm + delta;
    final rounded = Vec2(pos.x.roundToDouble(), pos.y.roundToDouble());
    final axis = layout.rails.where((r) => r.id == body!.railId).firstOrNull;
    final target = axis == null ? rounded : axis.point(axis.offsetOf(rounded));
    final next = body!.copyWith(centerMm: target);
    snappedGrab = start + (target - body!.centerMm);
    moved = next;
    preview = layout.copyWith(
      placements: [
        for (final item in layout.placements)
          if (item == body) next else item,
      ],
    );
  }

  void commit(EditorController app) {
    if (!identical(layout, app.activeLayout)) return;
    if (shift case final command?) {
      app.executeEdit([command], () => l10n.cabinetMoveDone);
    } else if (moved case final item?) {
      app.updatePlacement(item);
    }
  }
}

class _MountingCanvasState extends State<MountingCanvas> {
  final _document = EditorDocument();
  _MountingDrag? moving;
  final _activePointers = <int>{};
  final _middleDoubleClick = MiddleButtonDoubleClick();
  var transformation = SheetViewportController();
  final images = DrawingImageCache();
  EcadProject? diagnosticSnapshot;
  Sheet? _preparedSheet;
  bool _preparing = false;
  Future<void> _prepare(EcadProject project, Sheet sheet) async {
    _preparedSheet = sheet;
    _preparing = true;
    final batched = needsMountingBatches(project);
    final timer = Stopwatch()..start();
    var paused = false;
    Iterable<void> work() sync* {
      yield* prepareProjectValidation(project);
      if (sheet.mountingView != null) {
        for (final _ in CabinetGuides.prepare(_resolver!, sheet)) {
          yield null;
        }
      }
    }

    for (final _ in work()) {
      if (!batched || timer.elapsedMilliseconds < 6) continue;
      paused = true;
      await Future<void>.delayed(Duration.zero);
      if (!mounted ||
          !identical(widget.app.project, project) ||
          !identical(widget.app.sheet, sheet)) {
        return;
      }
      timer.reset();
    }
    diagnostics = validateProject(project);
    _preparing = false;
    if (paused) setState(() {});
  }

  List<Diagnostic> diagnostics = [];
  DocumentPage? _warningPage;
  late Iterable<String> _messages;
  Offset? doubleTapPosition;
  final _surfaceKey = GlobalKey();
  final _cursorKey = GlobalKey();
  final _hoverFrame = HoverFrame();
  DeviceHoverInfo? _hoverInfo;
  Offset? _hoverLocal;
  Object? _hoverContext;
  Size? _hoverViewport;
  ProjectResolver? _resolver;
  String? _hoveredLink;
  bool _navigationConsumed = false, _navigationMoved = false;
  ({
    String placementId,
    String componentId,
    Offset position,
    int pointer,
    NavigationPress guard,
  })?
  _pressedNavigation;
  double _surfaceScale = 1;
  Offset get _paperOrigin {
    final p = SheetTransform(widget.app.sheet).paperBoundsUnits;
    return Offset(p.x, p.y);
  }

  List<MountingAnnotation> _annotations = const [];
  CabinetGuides? _guides;
  ValueChanged<bool>? _overrideDrawingCursor;

  bool get _linkCursor =>
      _hoveredLink != null &&
      _hoverAllowed &&
      HardwareKeyboard.instance.isControlPressed;

  bool _modifiersChanged(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.controlLeft ||
        event.logicalKey == LogicalKeyboardKey.controlRight) {
      if (mounted) _hoverFrame.refresh();
      _overrideDrawingCursor?.call(_linkCursor);
    }
    return false;
  }

  ({Vec2 mm, MountingPlacement? body, MountingPlacement? link})? _hitAt(
    Offset global,
  ) {
    final app = widget.app;
    if (app.showingProposal ||
        app.mode != CanvasMode.select ||
        app.pastePreview != null) {
      return null;
    }
    final surface = _surfaceKey.currentContext?.findRenderObject();
    if (surface is! RenderBox || !surface.hasSize) return null;
    final local = surface.globalToLocal(global);
    if (!surface.size.contains(local)) return null;
    final point = local / _surfaceScale + _paperOrigin;
    final view = app.sheet.mountingView;
    final layout = app.activeLayout;
    if (view == null ||
        view.projection.holesOnly ||
        layout == null ||
        !Rect.fromLTWH(
          view.viewport.x,
          view.viewport.y,
          view.viewport.width,
          view.viewport.height,
        ).contains(point)) {
      return null;
    }
    final transform = MountingTransform(app.sheet, view);
    final mm = transform.toMountingMm(Vec2(point.dx, point.dy));
    final labels = {
      for (final a in _annotations)
        if (a.bounds.contains(point)) a.placementId,
    };
    MountingPlacement? hit, link;
    var found = false;
    for (final placement in layout.placements.reversed) {
      final component = _resolver!.components[placement.componentId];
      if (component == null) continue;
      final dimensions = _resolver!.dimensionsFor(component);
      final relative = (mm - placement.centerMm).rotated(-placement.rotation);
      final body =
          dimensions.width != null &&
          dimensions.height != null &&
          relative.x.abs() <= dimensions.width! / 2 &&
          relative.y.abs() <= dimensions.height! / 2;
      if (!found && (body || labels.contains(placement.id))) {
        found = true;
        if (_resolver!.canNavigateToComponent(component.id)) link = placement;
      }
      if (body) {
        hit = placement;
        break;
      }
    }
    return (mm: mm, body: hit, link: link);
  }

  Offset _workingPoint(Offset local) {
    final point = moving?.snappedGrab;
    final sheet = widget.app.sheet;
    final view = sheet.mountingView;
    final cursor = _cursorKey.currentContext?.findRenderObject();
    final surface = _surfaceKey.currentContext?.findRenderObject();
    if (point == null ||
        view == null ||
        cursor is! RenderBox ||
        surface is! RenderBox) {
      return local;
    }
    final target = MountingTransform(sheet, view).toSheet(point);
    final pixel = (Offset(target.x, target.y) - _paperOrigin) * _surfaceScale;
    return cursor.globalToLocal(surface.localToGlobal(pixel));
  }

  bool get _hoverAllowed =>
      widget.app.mode == CanvasMode.select &&
      widget.app.pastePreview == null &&
      !widget.app.showingProposal &&
      _activePointers.isEmpty &&
      moving == null;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_modifiersChanged);
    transformation.addListener(_zoomChanged);
    _bindNavigation();
    FocusManager.instance.addListener(_dismissHover);
    images.addListener(_imageChanged);
    images.update(widget.app.sheet.visibleGraphics());
  }

  void _imageChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant MountingCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.app, widget.app)) {
      _pressedNavigation?.guard.dispose();
      _pressedNavigation = null;
      oldWidget.app.viewport.unbindNavigation(this);
      _bindNavigation();
      _activePointers.clear();
      _middleDoubleClick.reset();
      moving = null;
      _clearHover();
    }
    images.update(widget.app.sheet.visibleGraphics());
  }

  @override
  void dispose() {
    _hoverFrame.dispose();
    _document.dispose();
    _pressedNavigation?.guard.dispose();
    HardwareKeyboard.instance.removeHandler(_modifiersChanged);
    FocusManager.instance.removeListener(_dismissHover);
    widget.app.viewport.unbindNavigation(this);
    transformation.removeListener(_zoomChanged);
    images.removeListener(_imageChanged);
    images.dispose();
    transformation.dispose();
    super.dispose();
  }

  void _bindNavigation() {
    widget.app.viewport.bindNavigation(
      this,
      hasActiveGesture: () => _activePointers.isNotEmpty || moving != null,
      dismissHover: _dismissHover,
      capture: () => transformation.capture(widget.app.activeSheetId),
      restore: (view) {
        transformation.restore(view);
      },
      fit: _fit,
      zoom: (factor) {
        final current = transformation.value.getMaxScaleOnAxis();
        final next = (current * factor).clamp(.5, 8.0);
        transformation.value =
            transformation.value.clone()
              ..scaleByDouble(next / current, next / current, 1, 1);
      },
    );
  }

  void _fit() {
    if (!transformation.value.isIdentity()) widget.app.viewport.remember();
    // Replace the viewer/controller pair so its old fling cannot overwrite fit.
    final previous = transformation;
    previous.removeListener(_zoomChanged);
    transformation = SheetViewportController()..addListener(_zoomChanged);
    _zoomChanged();
    WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
  }

  void _zoomChanged() {
    if (transformation.layingOut) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.app.viewport.reportZoom(
            transformation.value.getMaxScaleOnAxis(),
          );
        }
      });
      return;
    }
    if (transformation.value.isIdentity()) {
      setState(_clearHover);
    } else {
      _dismissHover();
    }
    widget.app.viewport.reportZoom(transformation.value.getMaxScaleOnAxis());
  }

  void _clearHover() {
    _hoverFrame.cancel();
    _hoverInfo = null;
    _hoverLocal = null;
    _hoveredLink = null;
    _overrideDrawingCursor?.call(false);
  }

  void _dismissHover() {
    if (!mounted) return;
    _hoverFrame.cancel();
    widget.app.viewport.reportMountingPoint(widget.app.sheet, null);
    if (_hoverLocal != null || _hoveredLink != null) {
      _clearHover();
      _hoverFrame.refresh();
    }
  }

  void _pointerStarted(PointerEvent event) {
    _pressedNavigation?.guard.dispose();
    _pressedNavigation = null;
    final link =
        event is PointerDownEvent &&
                event.buttons == kPrimaryMouseButton &&
                _hoverAllowed &&
                HardwareKeyboard.instance.isControlPressed
            ? _hitAt(event.position)?.link
            : null;
    _navigationConsumed = link != null;
    _navigationMoved = false;
    if (link != null) {
      FocusScope.of(context).unfocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
    }
    _pressedNavigation =
        link == null
            ? null
            : (
              placementId: link.id,
              componentId: link.componentId,
              position: event.position,
              pointer: event.pointer,
              guard: NavigationPress(
                widget.app,
                context,
                isActive: widget.isNavigationCurrent,
              ),
            );
    setState(() {
      if (event is PointerDownEvent) {
        _middleDoubleClick.down(event);
      } else {
        _middleDoubleClick.reset();
      }
      _activePointers.add(event.pointer);
      _clearHover();
    });
  }

  void _pointerEnded(PointerEvent event) {
    if (!mounted) return;
    widget.app.viewport.reportMountingPoint(widget.app.sheet, null);
    final pressed = _pressedNavigation;
    final current = pressed?.guard.current ?? false;
    if (pressed?.pointer == event.pointer) {
      pressed?.guard.dispose();
      _pressedNavigation = null;
    }
    setState(() {
      _activePointers.remove(event.pointer);
      _clearHover();
      if (event is PointerUpEvent && _middleDoubleClick.up(event)) {
        _fit();
      } else if (event is! PointerUpEvent) {
        _middleDoubleClick.reset();
      }
    });
    final app = widget.app;
    if (pressed != null &&
        current &&
        identical(app, pressed.guard.owner) &&
        pressed.pointer == event.pointer &&
        event is PointerUpEvent &&
        HardwareKeyboard.instance.isControlPressed &&
        !_navigationMoved &&
        (event.position - pressed.position).distance < 3 &&
        _hitAt(event.position)?.link?.id == pressed.placementId) {
      navigateToComponent(context, app, pressed.componentId);
    }
  }

  void _hover(PointerHoverEvent event) {
    if (!_hoverAllowed) return;
    final target = _hitAt(event.position);
    final hit = target?.body;
    widget.app.viewport.reportMountingPoint(widget.app.sheet, target?.mm);
    final info =
        hit == null
            ? null
            : resolveMountingHoverInfo(
              resolver: _resolver!,
              sheetId: widget.app.sheet.id,
              placementId: hit.id,
            );
    final position = info == null ? null : event.localPosition;
    if (_hoverInfo?.targetIdentity == info?.targetIdentity &&
        _hoverLocal == position &&
        _hoveredLink == target?.link?.id) {
      return;
    }
    _hoverInfo = info;
    _hoverLocal = position;
    _hoveredLink = target?.link?.id;
    _overrideDrawingCursor?.call(_linkCursor);
    _hoverFrame.refresh();
  }

  Widget _buildHover(BuildContext context, Widget? child) {
    _overrideDrawingCursor = DrawingCursorRegion.systemCursorOverrideOf(
      context,
    );
    return CanvasHoverOverlay(
      contextIdentity: widget.app,
      info: _hoverInfo,
      localPosition: _hoverLocal,
      suppressed: !_hoverAllowed,
      maxWidth: 360,
      maxLines: 12,
      child: MouseRegion(
        onExit: (_) => _dismissHover(),
        cursor:
            _linkCursor
                ? SystemMouseCursors.click
                : DrawingCursorRegion.cursorOf(
                  context,
                  fallback:
                      widget.app.mode == CanvasMode.pan
                          ? SystemMouseCursors.grab
                          : moving != null
                          ? SystemMouseCursors.move
                          : SystemMouseCursors.precise,
                ),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app, layout = app.activeLayout;
    if (!identical(diagnosticSnapshot, app.project)) {
      _middleDoubleClick.reset();
      diagnosticSnapshot = app.project;
      _guides = null;
      moving = null;
      _resolver = ProjectResolver(app.project);
      _clearHover();
      _preparedSheet = null;
    }
    if (!identical(_preparedSheet, app.sheet)) _prepare(app.project, app.sheet);
    if (_preparing) return const Center(child: CircularProgressIndicator());
    final hoverContext = (
      app,
      app.documentSessionId,
      app.documentGeneration,
      app.sheet.id,
      app.mode,
      app.showingProposal,
      app.pastePreview,
    );
    if (_hoverContext != hoverContext) {
      _middleDoubleClick.reset();
      _hoverContext = hoverContext;
      _guides = null;
      moving = null;
      _clearHover();
    }
    final sheet = app.sheet;
    final documentPage = _document.page(app.project, sheet, () {
      if (mounted) setState(() {});
    });
    if (!identical(documentPage, _warningPage)) {
      _warningPage = documentPage;
      final warnings = {
        ...documentPage.warnings,
        if (layout != null)
          ...diagnostics.where((d) => d.layoutId == layout.id),
      };
      final project = app.project;
      // The tooltip can use existing warnings before requesting the full print audit.
      _messages = warnings
          .map((warning) => diagnosticText(project, warning))
          .followedBy(documentPage.layoutMessages);
    }
    final bounds = SheetTransform(sheet).paperBoundsUnits;
    final palette = EcadColors.forAppearance(app.appearance).canvasPalette;
    final view =
        sheet.mountingView ??
        MountingView(
          layoutId: '',
          viewport: frameContentUnits(
            sheet,
            documentPage.frame.source.geometry,
          ),
        );
    final transform = MountingTransform(sheet, view);
    if (layout != null) {
      _guides ??= documentPage.guides;
    }
    return Column(
      children: [
        if (widget.showControls || layout == null || _messages.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Wrap(
              spacing: 10,
              children: [
                Text(
                  layout == null
                      ? l10n.mountingViewNotConfigured
                      : l10n.mountingScaleCaption(
                        layout.name,
                        decimal(view.scaleDenominator),
                      ),
                ),
                TextButton(
                  onPressed: () => editMountingView(context, app),
                  child: Text(
                    layout == null
                        ? l10n.configureMountingView
                        : l10n.viewAndScale,
                  ),
                ),
                if (layout != null)
                  TextButton(
                    onPressed: () => showCabinetSetup(context, app),
                    child: Text(l10n.cabinetSetup),
                  ),
                if (layout != null)
                  TextButton(
                    onPressed: () => showCabinetMechanics(context, app),
                    child: Text(l10n.cabinetMechanics),
                  ),
                TextButton(
                  onPressed:
                      layout == null
                          ? null
                          : () => showMountPlacementDialog(context, app),
                  child: Text(l10n.placeComponent),
                ),
                TextButton(onPressed: _fit, child: Text(l10n.fitSheet)),
                LayoutDiagnostics(_messages),
              ],
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (_hoverViewport != constraints.biggest) {
                _middleDoubleClick.reset();
                _hoverViewport = constraints.biggest;
                _clearHover();
              }
              final scale = transformation.layout(
                constraints.biggest,
                Size(bounds.width, bounds.height),
              );
              _surfaceScale = scale;
              final guides =
                  moving == null ? _guides : _guides?.forDrag(moving!.preview);
              _annotations = guides?.annotations ?? const [];

              Vec2 mm(Offset local) => transform.toMountingMm(
                Vec2(local.dx / scale + bounds.x, local.dy / scale + bounds.y),
              );
              MountingPlacement? hitTest(Vec2 point) {
                if (layout == null ||
                    view.projection.holesOnly ||
                    !_contains(view.viewport, transform.toSheet(point))) {
                  return null;
                }
                for (final p in layout.placements.reversed) {
                  final box = _resolver!.mountingBounds(p);
                  if (box != null && _contains(box, point)) return p;
                }
                return null;
              }

              void beginDrag(Vec2 point) {
                if (layout == null ||
                    view.projection.holesOnly ||
                    sheet.locked ||
                    app.showingProposal ||
                    app.mode != CanvasMode.select ||
                    app.pastePreview != null ||
                    !_contains(view.viewport, transform.toSheet(point))) {
                  return;
                }
                final hit = hitTest(point);
                if (hit != null) {
                  setState(
                    () => moving = _MountingDrag(layout, point, body: hit),
                  );
                  app.select({hit.id});
                  return;
                }
                for (final rail in layout.rails.reversed) {
                  if (!_contains(rail.bounds, point)) continue;
                  setState(
                    () => moving = _MountingDrag(layout, point, rail: rail),
                  );
                  return;
                }
              }

              return DrawingCursorRegion(
                key: _cursorKey,
                settings: widget.cursorSettings,
                backgroundColor: palette.paper,
                resetKey: (app.documentSessionId, app.sheet.id),
                workingPoint: _workingPoint,
                viewport: transformation,
                child: ListenableBuilder(
                  listenable: _hoverFrame,
                  builder: _buildHover,
                  child: Listener(
                    onPointerDown: _pointerStarted,
                    onPointerMove: (event) {
                      _middleDoubleClick.move(event);
                      if (_pressedNavigation != null &&
                          (event.position - _pressedNavigation!.position)
                                  .distance >=
                              3) {
                        _navigationMoved = true;
                      }
                    },
                    onPointerUp: _pointerEnded,
                    onPointerCancel: _pointerEnded,
                    onPointerPanZoomStart: _pointerStarted,
                    onPointerPanZoomEnd: _pointerEnded,
                    onPointerSignal: (_) {
                      _middleDoubleClick.reset();
                      _dismissHover();
                    },
                    onPointerHover: (event) {
                      if (layout != null) {
                        _hoverFrame.schedule(() => _hover(event));
                      }
                    },
                    child: InteractiveViewer(
                      onInteractionStart:
                          (_) => widget.app.viewport.remember(continuous: true),
                      key: ObjectKey(transformation),
                      transformationController: transformation,
                      minScale: .5,
                      maxScale: 8,
                      boundaryMargin: const EdgeInsets.all(double.infinity),
                      panEnabled: moving == null,
                      child: Center(
                        child: OverflowBox(
                          minWidth: bounds.width * scale,
                          maxWidth: bounds.width * scale,
                          minHeight: bounds.height * scale,
                          maxHeight: bounds.height * scale,
                          child: GestureDetector(
                            key: _surfaceKey,
                            dragStartBehavior: DragStartBehavior.down,
                            onDoubleTapDown:
                                (e) => doubleTapPosition = e.localPosition,
                            onDoubleTap: () {
                              if (!mounted ||
                                  _navigationConsumed ||
                                  app.showingProposal ||
                                  doubleTapPosition == null) {
                                return;
                              }
                              final hit = hitTest(mm(doubleTapPosition!));
                              if (hit == null) return;
                              app.select({hit.id});
                              editComponent(
                                context,
                                app,
                                component: app.project.componentById(
                                  hit.componentId,
                                ),
                              );
                            },
                            onTapDown: (e) {
                              if (!mounted || _navigationConsumed) {
                                return;
                              }
                              final hit = hitTest(mm(e.localPosition));
                              app.select(hit == null ? {} : {hit.id});
                              if (hit != null) {
                                app.setPanel(SidePanel.properties);
                              }
                            },
                            onPanStart: (e) {
                              if (!mounted || _navigationConsumed) {
                                return;
                              }
                              beginDrag(mm(e.localPosition));
                            },
                            onPanUpdate: (e) {
                              if (!mounted || _navigationConsumed) {
                                return;
                              }
                              if (moving case final drag?) {
                                setState(
                                  () => drag.update(mm(e.localPosition)),
                                );
                                app.viewport.reportMountingPoint(
                                  sheet,
                                  drag.snappedGrab,
                                );
                              } else {
                                transformation.value =
                                    transformation.value.clone()
                                      ..translateByDouble(
                                        e.delta.dx,
                                        e.delta.dy,
                                        0,
                                        1,
                                      );
                              }
                            },
                            onPanEnd: (_) {
                              if (!mounted) return;
                              if (!_navigationConsumed &&
                                  identical(app.sheet, sheet) &&
                                  identical(diagnosticSnapshot, app.project)) {
                                moving?.commit(app);
                              }
                              setState(() => moving = null);
                            },
                            onPanCancel: () {
                              if (mounted) {
                                setState(() => moving = null);
                              }
                            },
                            child: Stack(
                              fit: StackFit.passthrough,
                              children: [
                                RepaintBoundary(
                                  child: CustomPaint(
                                    key: const ValueKey('mounting-surface'),
                                    size: Size(
                                      bounds.width * scale,
                                      bounds.height * scale,
                                    ),
                                    painter: _MountingPainter(
                                      app,
                                      scale,
                                      guides,
                                      images,
                                      documentPage.frame,
                                    ),
                                    isComplex: true,
                                  ),
                                ),
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child: RepaintBoundary(
                                      child: ListenableBuilder(
                                        listenable: _hoverFrame,
                                        builder:
                                            (context, _) => CustomPaint(
                                              painter: _MountingHighlight(
                                                scale,
                                                _paperOrigin,
                                                _annotations,
                                                _hoveredLink,
                                                palette,
                                              ),
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MountingHighlight extends CustomPainter {
  _MountingHighlight(
    this.scale,
    this.origin,
    this.annotations,
    this.activeLink,
    this.palette,
  );
  final double scale;
  final Offset origin;
  final List<MountingAnnotation> annotations;
  final String? activeLink;
  final CanvasPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (activeLink == null) return;
    canvas.save();
    canvas.scale(scale);
    canvas.translate(-origin.dx, -origin.dy);
    paintMountingAnnotations(
      canvas,
      [
        for (final label in annotations)
          if (label.placementId == activeLink) label,
      ],
      activePlacementId: activeLink,
      ink: palette.ink,
      paper: palette.paper,
      muted: palette.muted,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MountingHighlight oldDelegate) =>
      activeLink != oldDelegate.activeLink ||
      scale != oldDelegate.scale ||
      origin != oldDelegate.origin ||
      annotations != oldDelegate.annotations ||
      palette != oldDelegate.palette;
}

class _MountingPainter extends CustomPainter {
  _MountingPainter(
    EditorController app,
    this.scale,
    this.guides,
    this.images,
    this.frame,
  ) : sheet = app.sheet,
      resolver = app.resolver,
      appearance = app.appearance,
      showGrid = app.showGrid,
      selectedIds = app.selectedIds,
      super(repaint: Listenable.merge([frame.repaint, images]));
  final PreparedFrameLayout frame;
  final DrawingImageCache images;
  final Sheet sheet;
  final EcadAppearance appearance;
  final bool showGrid;
  final Set<String> selectedIds;
  final ProjectResolver resolver;
  final double scale;
  final CabinetGuides? guides;
  MountingLayout? get layout => guides?.layout;
  void text(Canvas canvas, String text, Offset at, {double size = 11}) {
    final p = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: EcadColors.forAppearance(appearance).canvasPalette.ink,
          fontSize: size,
          fontFamily: 'NotoSans',
          height: 1.25,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    p.paint(canvas, at);
    p.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final view = sheet.mountingView, guides = this.guides;
    final layout = guides?.layout;
    final paper = SheetTransform(sheet),
        palette = EcadColors.forAppearance(appearance).canvasPalette;
    final bounds = paper.paperBoundsUnits;
    canvas.scale(scale);
    canvas.translate(-bounds.x, -bounds.y);
    canvas.drawRect(
      Rect.fromLTWH(bounds.x, bounds.y, bounds.width, bounds.height),
      Paint()..color = palette.paper,
    );
    canvas.save();
    canvas.translate(bounds.x, bounds.y);
    canvas.scale(1 / paper.mmPerUnit);
    paintFrameLayout(canvas, frame, color: palette.ink);
    canvas.restore();
    for (final graphic in sheet.visibleGraphics()) {
      final visual = DrawingVisual(
        graphic,
        language: resolver.project.documentLanguage,
      );
      visual.paint(
        canvas,
        ink: palette.ink,
        paper: palette.paper,
        highContrast: palette.highContrast,
        displayScale: scale,
        image: images.imageFor(graphic),
      );
      visual.dispose();
    }
    if (view == null || layout == null || guides == null) return;
    _paintMounting(
      canvas,
      sheet,
      guides,
      resolver,
      palette,
      showGrid: showGrid,
      selectedIds: selectedIds,
    );
    final vp = view.viewport;
    if (view.showSurfaceDimensions) {
      text(
        canvas,
        mountingSurfaceCaption(
          layout,
          resolver.project.documentLanguage,
          view.projection,
        ),
        Offset(vp.x, vp.y + vp.height + mountingCaptionGap),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MountingPainter oldDelegate) =>
      sheet != oldDelegate.sheet ||
      resolver.project != oldDelegate.resolver.project ||
      frame != oldDelegate.frame ||
      appearance != oldDelegate.appearance ||
      scale != oldDelegate.scale ||
      guides != oldDelegate.guides ||
      selectedIds != oldDelegate.selectedIds ||
      showGrid != oldDelegate.showGrid;
}

void _paintMounting(
  Canvas canvas,
  Sheet sheet,
  CabinetGuides guides,
  ProjectResolver resolver,
  CanvasPalette palette, {
  bool showGrid = false,
  Set<String> selectedIds = const {},
}) {
  final view = sheet.mountingView!, layout = guides.layout;
  final t = MountingTransform(sheet, view), u = t.unitsPerMm;
  Offset point(Vec2 mm) {
    final p = t.toSheet(mm);
    return Offset(p.x, p.y);
  }

  final vp = view.viewport;
  canvas.save();
  canvas.clipRect(guides.printWindow);
  final corner = t.surfaceOrigin(layout);
  final origin = Offset(corner.x, corner.y);
  canvas.drawRect(
    Rect.fromLTWH(
      origin.dx,
      origin.dy,
      layout.widthMm * u,
      layout.heightMm * u,
    ),
    Paint()
      ..color = palette.muted
      ..style = PaintingStyle.stroke,
  );
  if (showGrid && !view.projection.holesOnly) {
    final first = (view.originMm.x / 50).ceil() * 50.0;
    final last = view.originMm.x + vp.width / u;
    for (
      var x = first < 0 ? 0.0 : first;
      x <= layout.widthMm && x <= last;
      x += 50
    ) {
      canvas.drawLine(
        point(Vec2(x, 0)),
        point(Vec2(x, layout.heightMm)),
        Paint()..color = palette.grid,
      );
    }
  }
  canvas.restore();
  guides.paint(canvas, palette.ink, palette.muted, entries: false);
  canvas
    ..save()
    ..clipRect(guides.printWindow);
  for (final p in guides.visible) {
    final dimensions = resolver.dimensionsFor(
      resolver.components[p.componentId]!,
    );
    final pos = point(p.centerMm);
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(p.rotation * 3.141592653589793 / 180);
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: dimensions.width! * u,
      height: dimensions.height! * u,
    );
    canvas.drawRect(rect, Paint()..color = palette.paper);
    canvas.drawRect(
      rect,
      Paint()
        ..color = (selectedIds.contains(p.id) ? palette.selection : palette.ink)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    canvas.restore();
  }
  canvas.restore();
  paintMountingAnnotations(
    canvas,
    guides.annotations,
    ink: palette.ink,
    paper: palette.paper,
    muted: palette.muted,
  );
  guides.paint(canvas, palette.ink, palette.muted, entries: true);
  guides.paintLabels(canvas, palette.ink, palette.muted, outside: true);
}

class MountingPreview extends StatelessWidget {
  const MountingPreview({
    super.key,
    required this.resolver,
    required this.sheet,
    required this.palette,
  });
  final ProjectResolver resolver;
  final Sheet sheet;
  final CanvasPalette palette;

  @override
  Widget build(BuildContext context) {
    final window = sheet.mountingView!.viewport;
    return InteractiveViewer(
      maxScale: 12,
      child: FittedBox(
        child: CustomPaint(
          size: Size(window.width, window.height),
          painter: _PreviewPainter(resolver, sheet, palette),
        ),
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.resolver, this.sheet, this.palette)
    : guides = CabinetGuides.forSheet(resolver, sheet);
  final ProjectResolver resolver;
  final Sheet sheet;
  final CanvasPalette palette;
  final CabinetGuides guides;
  @override
  void paint(Canvas canvas, Size size) {
    final window = sheet.mountingView!.viewport;
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(palette.paper, BlendMode.srcOver);
    canvas.translate(-window.x, -window.y);
    _paintMounting(canvas, sheet, guides, resolver, palette);
  }

  @override
  bool shouldRepaint(_PreviewPainter oldDelegate) =>
      oldDelegate.guides != guides || oldDelegate.palette != palette;
}
