// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';

class MenuCommand<T> {
  const MenuCommand(
    this.value,
    this.label, {
    this.reason,
    this.visible = true,
    this.checked,
    this.divider = false,
  });

  final T value;
  final String label;
  final String? reason;
  final bool visible, divider;
  final bool? checked;
}

List<PopupMenuEntry<T>> menuItems<T>(Iterable<MenuCommand<T>> commands) => [
  for (final command in commands)
    if (command.visible) ...[
      if (command.divider) const PopupMenuDivider(),
      if (command.checked case final checked?)
        CheckedPopupMenuItem<T>(
          value: command.value,
          checked: checked,
          enabled: command.reason == null,
          child: Text(command.label),
        )
      else
        PopupMenuItem<T>(
          value: command.value,
          enabled: command.reason == null,
          child: Text(command.label),
        ),
    ],
];
