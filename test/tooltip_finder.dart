import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// find.byTooltip falls back to the deprecated SDK Tooltip for tooltips that
// exclude themselves from semantics, as EcadIconButton does.
Finder findTooltip(Pattern message, {bool skipOffstage = true}) =>
    find.byWidgetPredicate((widget) {
      if (widget is! Tooltip) return false;
      final text = widget.message ?? widget.richMessage?.toPlainText() ?? '';
      return message is RegExp ? message.hasMatch(text) : text == message;
    }, skipOffstage: skipOffstage);
