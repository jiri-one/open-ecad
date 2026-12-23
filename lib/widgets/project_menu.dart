// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/workspace_controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';

class ProjectMenuGuard {
  ProjectMenuGuard(
    BuildContext context,
    EditorController? owner,
    this.workspace,
  ) : messenger = ScaffoldMessenger.maybeOf(context),
      document =
          owner == null
              ? null
              : FrameEditGuard(owner, sheetId: owner.activeSheetId),
      navigation = workspace?.navigationGeneration;

  final ScaffoldMessengerState? messenger;
  final FrameEditGuard? document;
  final WorkspaceController? workspace;
  final int? navigation;

  bool accepts(bool sameTarget) {
    final guard = document;
    if (sameTarget &&
        workspace?.navigationGeneration == navigation &&
        (guard == null ||
            guard.current && guard.app.activeSheetId == guard.sheetId)) {
      return true;
    }
    warn();
    return false;
  }

  void warn() {
    if (messenger?.mounted == true) {
      messenger!.showSnackBar(SnackBar(content: Text(l10n.menuContextChanged)));
    }
  }
}

class ProjectMenuButton<T> extends StatefulWidget {
  const ProjectMenuButton({
    super.key,
    required this.itemBuilder,
    required this.onSelected,
    this.controller,
    this.workspace,
    this.target,
    this.initialValue,
    this.enabled = true,
    this.tooltip,
    this.icon,
    this.child,
    this.padding = const EdgeInsets.all(8),
    this.offset = Offset.zero,
    this.constraints,
  });

  final EditorController? controller;
  final WorkspaceController? workspace;
  final Object? target;
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;
  final T? initialValue;
  final bool enabled;
  final String? tooltip;
  final Widget? icon, child;
  final EdgeInsetsGeometry padding;
  final Offset offset;
  final BoxConstraints? constraints;

  @override
  State<ProjectMenuButton<T>> createState() => _ProjectMenuButtonState<T>();
}

class _ProjectMenuButtonState<T> extends State<ProjectMenuButton<T>> {
  // Completing an autosave can rebuild the button while its menu is open.
  ProjectMenuGuard? _guard;
  Object? _target;

  @override
  void dispose() {
    // Flutter drops the selection callback if the original row disappears.
    final pending = _guard;
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => pending.warn());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    enabled: widget.enabled,
    initialValue: widget.initialValue,
    tooltip: widget.tooltip,
    padding: widget.padding,
    offset: widget.offset,
    constraints: widget.constraints,
    icon: widget.icon,
    onOpened: () {
      _guard = ProjectMenuGuard(context, widget.controller, widget.workspace);
      _target = widget.target;
    },
    onCanceled: () => _guard = null,
    onSelected: (action) {
      final guard = _guard!;
      _guard = null;
      if (guard.accepts(
        guard.document?.app == widget.controller && _target == widget.target,
      )) {
        widget.onSelected(action);
      }
    },
    itemBuilder: widget.itemBuilder,
    child: widget.child,
  );
}

Future<T?> showProjectMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<PopupMenuEntry<T>> items,
  EditorController? controller,
  WorkspaceController? workspace,
  bool Function()? isCurrent,
}) async {
  final guard = ProjectMenuGuard(context, controller, workspace);
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final action = await showMenu<T>(
    context: context,
    position: RelativeRect.fromSize(
      overlay.globalToLocal(globalPosition) & Size.zero,
      overlay.size,
    ),
    items: items,
  );
  if (action == null ||
      !guard.accepts(context.mounted && (isCurrent?.call() ?? true))) {
    return null;
  }
  return action;
}
