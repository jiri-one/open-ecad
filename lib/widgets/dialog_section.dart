// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';

GlobalKey revealDialogSection() {
  final key = GlobalKey();
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final target = key.currentContext;
    if (target != null) Scrollable.ensureVisible(target, alignment: .15);
  });
  return key;
}
