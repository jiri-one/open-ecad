// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../services/keyboard_shortcuts.dart';
import '../widgets/components.dart';
import 'theme.dart';

class PaletteCommand {
  PaletteCommand(
    String menu,
    this.title,
    this.run, {
    String? item,
    this.reason,
    this.icon = Icons.arrow_forward,
    this.shortcut = '',
    String keywords = '',
  }) : path = '$menu → ${item ?? title}',
       _item = item == null ? null : foldForSearch(item),
       _index = foldForSearch('$title $menu ${item ?? ''} $keywords $shortcut');

  final String title, path, shortcut;
  final String? reason;
  final IconData icon;
  final VoidCallback run;
  final String _index;
  final String? _item;
  late final _name = foldForSearch(title);
  late final _path = foldForSearch('$title $path');

  bool get enabled => reason == null;
}

class CommandSearchButton extends StatelessWidget {
  const CommandSearchButton({
    super.key,
    required this.shortcuts,
    required this.onPressed,
    required this.maxWidth,
  });

  final KeyboardShortcuts shortcuts;
  final VoidCallback onPressed;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final colors = EcadColors.of(context);
    final shortcut =
        shortcuts.bindings(EditorCommand.commandPalette).firstOrNull;
    final label = [
      l10n.searchCommands,
      if (shortcut != null) '(${shortcut.label.replaceAll(' ', '+')})',
    ].join(' ');
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(5),
          child: Container(
            constraints: BoxConstraints(maxWidth: maxWidth, minHeight: 30),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: colors.border),
              color: colors.subtle,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.search, size: 17),
                const SizedBox(width: 6),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label, style: const TextStyle(fontSize: 13)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<PaletteCommand?> showCommandPalette(
  BuildContext context,
  List<PaletteCommand> commands,
) => showDialog<PaletteCommand>(
  context: context,
  builder: (_) => CommandPalette(commands),
);

class CommandPalette extends StatefulWidget {
  const CommandPalette(this.commands, {super.key});
  final List<PaletteCommand> commands;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  String query = '';

  bool _inOrder(String name, List<String> words) {
    var start = 0;
    for (final word in words) {
      final index = name.indexOf(word, start);
      if (index < 0) return false;
      start = index + word.length;
    }
    return true;
  }

  List<PaletteCommand> _results() {
    if (query.isEmpty) return widget.commands;
    final words = query.split(RegExp(r'[\s+→]+'));
    final exact = <PaletteCommand>[], prefixes = <PaletteCommand>[];
    final ordered = <PaletteCommand>[], names = <PaletteCommand>[];
    final unavailable = <PaletteCommand>[], paths = <PaletteCommand>[];
    final other = <PaletteCommand>[], disabled = <PaletteCommand>[];
    for (final command in widget.commands) {
      if (!words.every(command._index.contains)) continue;
      final matches = command._name == query || command._item == query;
      if (!command.enabled) {
        (matches ? unavailable : disabled).add(command);
      } else if (matches) {
        exact.add(command);
      } else if (command._name.startsWith(query) ||
          command._item?.startsWith(query) == true) {
        prefixes.add(command);
      } else if (_inOrder(command._name, words)) {
        ordered.add(command);
      } else if (words.every(command._name.contains)) {
        names.add(command);
      } else if (words.every(command._path.contains)) {
        paths.add(command);
      } else {
        other.add(command);
      }
    }
    return [
      ...exact,
      ...prefixes,
      ...ordered,
      ...names,
      ...unavailable,
      ...paths,
      ...other,
      ...disabled,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final results = _results();
    final colors = EcadColors.of(context);
    final disabled = colors.dark ? Colors.grey.shade400 : Colors.grey.shade700;
    return Dialog(
      child: SizedBox(
        width: 650,
        height: 520,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                autofocus: true,
                cursorOpacityAnimates: false,
                onChanged:
                    (value) =>
                        setState(() => query = foldForSearch(value.trim())),
                onEditingComplete: () {},
                onSubmitted: (_) {
                  final first = _results().firstOrNull;
                  if (first != null && first.enabled) {
                    Navigator.pop(context, first);
                  }
                },
                decoration: InputDecoration(
                  hintText: l10n.searchCommands,
                  prefixIcon: const Icon(Icons.search, size: 20),
                ),
              ),
            ),
            const Divider(),
            Expanded(
              child:
                  results.isEmpty
                      ? Center(child: Text(l10n.noMatchingCommand))
                      : ListView.builder(
                        key: ValueKey(query),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        itemCount: results.length,
                        itemBuilder: (context, index) {
                          final command = results[index];
                          final color = command.enabled ? null : disabled;
                          return ListTile(
                            dense: true,
                            enabled: command.enabled,
                            leading: Icon(command.icon, size: 18, color: color),
                            title: Text(
                              command.title,
                              style: TextStyle(fontSize: 14, color: color),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  command.path,
                                  style: TextStyle(color: color),
                                ),
                                if (command.reason case final reason?)
                                  Text(
                                    reason,
                                    style: TextStyle(color: colors.muted),
                                  ),
                              ],
                            ),
                            trailing:
                                command.shortcut.isEmpty
                                    ? null
                                    : ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 170,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Keycap(command.shortcut),
                                      ),
                                    ),
                            onTap:
                                command.enabled
                                    ? () => Navigator.pop(context, command)
                                    : null,
                          );
                        },
                      ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                l10n.enterRunsTheFirstResultEscCloses,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
