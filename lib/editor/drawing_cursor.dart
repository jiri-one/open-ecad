// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../services/drawing_cursor_settings.dart';

class HoverFrame extends ChangeNotifier {
  void refresh() => notifyListeners();

  @override
  void dispose() {
    cancel();
    super.dispose();
  }

  int? _id;
  VoidCallback? _latest;

  void schedule(VoidCallback callback) {
    _latest = callback;
    _id ??= WidgetsBinding.instance.scheduleFrameCallback((_) {
      _id = null;
      final latest = _latest;
      _latest = null;
      latest?.call();
    });
  }

  void cancel() {
    if (_id case final id?) {
      WidgetsBinding.instance.cancelFrameCallbackWithId(id);
    }
    _id = null;
    _latest = null;
  }
}

class DrawingCursorRegion extends StatefulWidget {
  const DrawingCursorRegion({
    super.key,
    required this.settings,
    required this.backgroundColor,
    required this.child,
    this.active = true,
    this.resetKey,
    this.workingPoint,
    this.viewport,
  });

  final DrawingCursorSettings settings;
  final Color backgroundColor;
  final Widget child;
  final bool active;
  final Object? resetKey;
  final Offset Function(Offset)? workingPoint;
  final Listenable? viewport;

  // A descendant MouseRegion otherwise overrides the wrapper's cursor.
  static MouseCursor cursorOf(
    BuildContext context, {
    required MouseCursor fallback,
  }) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<_DrawingCursorScope>();
    return scope?.active == true ? SystemMouseCursors.none : fallback;
  }

  static ValueChanged<bool>? systemCursorOverrideOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_DrawingCursorScope>()
          ?.overrideSystemCursor;

  @override
  State<DrawingCursorRegion> createState() => _DrawingCursorRegionState();
}

class _DrawingCursorRegionState extends State<DrawingCursorRegion>
    with WidgetsBindingObserver {
  final _frame = HoverFrame();
  final _position = ValueNotifier<Offset?>(null);
  final _systemCursor = ValueNotifier<bool>(false);
  bool _active = false, _inside = false, _appActive = true, _viewFocused = true;
  int? _device;
  Offset? _local;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.viewport?.addListener(_refresh);
  }

  @override
  void didUpdateWidget(covariant DrawingCursorRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewport != widget.viewport) {
      oldWidget.viewport?.removeListener(_refresh);
      widget.viewport?.addListener(_refresh);
    }
    if (oldWidget.resetKey != widget.resetKey) _clear();
    if (oldWidget.settings.enabled != widget.settings.enabled ||
        oldWidget.workingPoint != widget.workingPoint) {
      _refresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    setState(() {
      _appActive = state == AppLifecycleState.resumed;
      _clear();
    });
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (!mounted || event.viewId != View.of(context).viewId) return;
    setState(() {
      _viewFocused = event.state == ViewFocusState.focused;
      _clear();
    });
  }

  void _clear() {
    _frame.cancel();
    _inside = false;
    _device = null;
    _local = null;
    _position.value = null;
    _overrideSystemCursor(false);
  }

  void _overrideSystemCursor(bool value) {
    if (mounted) _systemCursor.value = value;
  }

  void _track(PointerEvent event, {bool hitTested = false}) {
    if (!mounted || !_active || event.kind != PointerDeviceKind.mouse) return;
    if (hitTested) _inside = true;
    if (!_inside) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null ||
        !box.hasSize ||
        !(Offset.zero & box.size).contains(event.localPosition)) {
      _clear();
      return;
    }
    _device = event.device;
    _local = event.localPosition;
    if (widget.workingPoint == null) {
      _refresh();
    } else {
      _frame.schedule(_refresh);
    }
  }

  void _refresh() {
    final local = _local;
    if (local == null || !mounted) return;
    final point = widget.workingPoint?.call(local) ?? local;
    _position.value =
        widget.settings.enabled || (point - local).distanceSquared > 1e-8
            ? point
            : null;
  }

  void _exit(PointerEvent event) {
    if (mounted && event.device == _device) _clear();
  }

  @override
  void dispose() {
    _frame.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.viewport?.removeListener(_refresh);
    _position.dispose();
    _systemCursor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _active =
        widget.active &&
        (widget.settings.enabled || widget.workingPoint != null) &&
        _appActive &&
        _viewFocused &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (!_active) _clear();
    final custom = _active && widget.settings.enabled;
    return _DrawingCursorScope(
      active: custom,
      overrideSystemCursor: _overrideSystemCursor,
      child: MouseRegion(
        cursor: custom ? SystemMouseCursors.none : MouseCursor.defer,
        onEnter: (event) => _track(event, hitTested: true),
        onHover: (event) => _track(event, hitTested: true),
        onExit: _exit,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) => _track(event, hitTested: true),
          onPointerMove: _track,
          onPointerUp: _track,
          onPointerCancel: _exit,
          child: Stack(
            children: [
              widget.child,
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: const ValueKey('drawing-cursor-overlay'),
                      painter: _DrawingCursorPainter(
                        position: _position,
                        systemCursor: _systemCursor,
                        settings: widget.settings,
                        background: widget.backgroundColor,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DrawingCursorScope extends InheritedWidget {
  const _DrawingCursorScope({
    required this.active,
    required this.overrideSystemCursor,
    required super.child,
  });
  final bool active;
  final ValueChanged<bool> overrideSystemCursor;

  @override
  bool updateShouldNotify(_DrawingCursorScope oldWidget) =>
      active != oldWidget.active;
}

class _DrawingCursorPainter extends CustomPainter {
  _DrawingCursorPainter({
    required this.position,
    required this.systemCursor,
    required this.settings,
    required this.background,
  }) : super(repaint: Listenable.merge([position, systemCursor]));

  final ValueNotifier<Offset?> position;
  final ValueNotifier<bool> systemCursor;
  final DrawingCursorSettings settings;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    final point = position.value;
    if (point == null || systemCursor.value) return;
    if (!settings.enabled) {
      final ring =
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = Colors.white;
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      canvas.drawCircle(point, 4, ring);
      canvas.drawCircle(
        point,
        4,
        ring
          ..strokeWidth = 1.5
          ..color = const Color(0xff005bbb),
      );
      canvas.restore();
      return;
    }
    final color = switch (settings.color) {
      DrawingCursorColor.automatic =>
        background.computeLuminance() > 0.179 ? Colors.black : Colors.white,
      DrawingCursorColor.black => Colors.black,
      DrawingCursorColor.white => Colors.white,
      DrawingCursorColor.red => const Color(0xFFD32F2F),
      DrawingCursorColor.cyan => const Color(0xFF00B8D4),
    };
    final paint =
        Paint()
          ..color = color
          ..strokeWidth = settings.strokeWidth
          ..strokeCap = StrokeCap.butt;
    final horizontal = Offset(settings.armLength, 0);
    final vertical = Offset(0, settings.armLength);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (settings.fullCrosshair) {
      canvas.drawLine(Offset(0, point.dy), Offset(size.width, point.dy), paint);
      canvas.drawLine(
        Offset(point.dx, 0),
        Offset(point.dx, size.height),
        paint,
      );
    } else {
      canvas.drawLine(point - horizontal, point + horizontal, paint);
      canvas.drawLine(point - vertical, point + vertical, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DrawingCursorPainter oldDelegate) =>
      position != oldDelegate.position ||
      systemCursor != oldDelegate.systemCursor ||
      settings != oldDelegate.settings ||
      background != oldDelegate.background;
}
