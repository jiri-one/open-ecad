// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';
import 'inventory.dart' show editorDialog;

Future<void> editSheetProfile(
  BuildContext context,
  EditorController doc,
  Sheet sheet,
) {
  final guard = FrameEditGuard(doc, sheetId: sheet.id);
  final profiles = <String, SheetProfile>{
    for (final profile in doc.project.sheetProfiles)
      if (profile.base == sheet.type) profile.id: profile,
  };
  final base = sheet.type.name;
  final fresh = newId('profile');
  var key = sheet.profileId.isEmpty ? base : sheet.profileId;
  var name = '';
  var analysed = false, graphics = false, remove = false;
  String? error;
  void select(String id) {
    key = id;
    final original = profiles[key];
    name = original?.name ?? (key == base ? sheet.type.label : '');
    analysed = original?.analysed ?? sheet.type.electrical;
    graphics = original?.graphicsOnly ?? false;
    remove = false;
    error = null;
  }

  select(key);
  return showDialog<void>(
    context: context,
    builder:
        (ctx) => StatefulBuilder(
          builder:
              (ctx, refresh) => editorDialog(
                ctx,
                title: l10n.editSheetProfile,
                error: error,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: key,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l10n.sheetTypeLabel),
                    items: [
                      DropdownMenuItem(
                        value: base,
                        child: Text(profiles[base]?.name ?? sheet.type.label),
                      ),
                      for (final profile in profiles.values)
                        if (profile.id != base)
                          DropdownMenuItem(
                            value: profile.id,
                            child: Text(profile.name),
                          ),
                      DropdownMenuItem(
                        value: fresh,
                        child: Text(l10n.sheetProfileNew),
                      ),
                    ],
                    onChanged: (v) => refresh(() => select(v!)),
                  ),
                  TextFormField(
                    key: ValueKey(key),
                    initialValue: name,
                    enabled: !remove,
                    decoration: InputDecoration(
                      labelText: l10n.sheetProfileTitle,
                      helperText: l10n.sheetType(sheet.type.label),
                    ),
                    onChanged: (v) => name = v,
                  ),
                  if (sheet.type.electrical) ...[
                    CheckboxListTile(
                      value: analysed,
                      title: Text(l10n.sheetProfileAnalysis),
                      onChanged:
                          remove || graphics
                              ? null
                              : (v) => refresh(() => analysed = v!),
                    ),
                    CheckboxListTile(
                      value: graphics,
                      title: Text(l10n.sheetProfileGraphics),
                      onChanged:
                          remove
                              ? null
                              : (v) => refresh(() {
                                graphics = v!;
                                if (graphics) analysed = false;
                              }),
                    ),
                  ],
                  Text(l10n.sheetProfileScope),
                  if (profiles.containsKey(key))
                    CheckboxListTile(
                      value: remove,
                      title: Text(l10n.sheetProfileRemove),
                      onChanged: (v) => refresh(() => remove = v!),
                    ),
                ],
                save: () {
                  if (!guard.current) {
                    refresh(() => error = FrameEditGuard.staleMessage);
                    return;
                  }
                  final old = profiles[key];
                  final id = key == base ? '' : key;
                  final changed =
                      name.trim() != (old?.name ?? sheet.type.label) ||
                      analysed != (old?.analysed ?? sheet.type.electrical) ||
                      graphics != (old?.graphicsOnly ?? false);
                  final commands = <EcadCommand>[
                    if (remove)
                      DeleteSheetProfile(key)
                    else ...[
                      if (changed || key == fresh)
                        DefineSheetProfile(
                          SheetProfile(
                            id: key,
                            name: name.trim(),
                            base: sheet.type,
                            analysed: analysed,
                            graphicsOnly: graphics,
                          ),
                        ),
                      if (sheet.profileId != id)
                        AssignSheetProfile(sheet.id, id),
                    ],
                  ];
                  if (commands.isEmpty ||
                      doc.executeEdit(
                        commands,
                        () => l10n.sheetProfileChanged,
                      )) {
                    Navigator.pop(ctx);
                  } else {
                    refresh(() => error = doc.status);
                  }
                },
              ),
        ),
  );
}
