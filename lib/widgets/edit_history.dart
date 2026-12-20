// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../services/keyboard_shortcuts.dart';

Future<void> showEditHistoryDialog({
  required BuildContext context,
  required List<EditHistoryEntry> undoHistory,
  required List<EditHistoryEntry> redoHistory,
  required ValueChanged<int> onUndoSteps,
  required ValueChanged<int> onRedoSteps,
  int historyLimit = 100,
  KeyboardShortcuts shortcuts = const KeyboardShortcuts.defaults(),
}) {
  final undo = List<EditHistoryEntry>.unmodifiable(undoHistory);
  final redo = List<EditHistoryEntry>.unmodifiable(redoHistory);
  var chosen = false;
  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      void choose(int count, ValueChanged<int> callback) {
        if (chosen) return;
        chosen = true;
        Navigator.of(dialogContext).pop();
        callback(count);
      }

      return AlertDialog(
        constraints: const BoxConstraints(maxWidth: 840),
        title: Text(l10n.editHistory),
        content: SizedBox(
          width: 760,
          height: MediaQuery.sizeOf(dialogContext).height * .65,
          child: EditHistoryView(
            undoHistory: undo,
            redoHistory: redo,
            historyLimit: historyLimit,
            shortcuts: shortcuts,
            onUndoSteps: (count) => choose(count, onUndoSteps),
            onRedoSteps: (count) => choose(count, onRedoSteps),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.close),
          ),
        ],
      );
    },
  );
}

class EditHistoryView extends StatelessWidget {
  const EditHistoryView({
    super.key,
    required this.undoHistory,
    required this.redoHistory,
    this.onUndoSteps,
    this.onRedoSteps,
    this.historyLimit = 100,
    this.shortcuts = const KeyboardShortcuts.defaults(),
  });

  final List<EditHistoryEntry> undoHistory;
  final List<EditHistoryEntry> redoHistory;
  final ValueChanged<int>? onUndoSteps;
  final ValueChanged<int>? onRedoSteps;
  final int historyLimit;
  final KeyboardShortcuts shortcuts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state =
        undoHistory.isNotEmpty
            ? l10n.after(_label(undoHistory.first))
            : redoHistory.isNotEmpty
            ? l10n.oldestAvailableState
            : l10n.noEditsRecordedInThisSessionYet;
    return ListView(
      key: const ValueKey('edit-history-scroll'),
      primary: false,
      children: [
        Card(
          margin: EdgeInsets.zero,
          color: theme.colorScheme.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.currentState, style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(state),
                const SizedBox(height: 4),
                Text(l10n.undoRedo(undoHistory.length, redoHistory.length)),
              ],
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text(l10n.theNearestStepIsAtTheTop),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final undo = _HistorySection(
              undo: true,
              shortcut:
                  shortcuts
                      .bindings(EditorCommand.undo)
                      .firstOrNull
                      ?.label
                      .replaceAll(' ', '+') ??
                  '',
              entries: undoHistory,
              onSteps: onUndoSteps,
            );
            final redo = _HistorySection(
              undo: false,
              shortcut:
                  shortcuts
                      .bindings(EditorCommand.redo)
                      .firstOrNull
                      ?.label
                      .replaceAll(' ', '+') ??
                  '',
              entries: redoHistory,
              onSteps: onRedoSteps,
            );
            if (constraints.maxWidth >= 600) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: undo),
                  const SizedBox(width: 16),
                  Expanded(child: redo),
                ],
              );
            }
            return Column(children: [undo, const SizedBox(height: 16), redo]);
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            l10n.editLimitForThisSessionOlderSteps(historyLimit),
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

class _HistorySection extends StatefulWidget {
  const _HistorySection({
    required this.undo,
    required this.entries,
    required this.onSteps,
    required this.shortcut,
  });

  final bool undo;
  final String shortcut;
  final List<EditHistoryEntry> entries;
  final ValueChanged<int>? onSteps;

  @override
  State<_HistorySection> createState() => _HistorySectionState();
}

class _HistorySectionState extends State<_HistorySection> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final undo = widget.undo;
    final entries = widget.entries;
    final onSteps = widget.onSteps;
    final empty = undo ? l10n.nothingToUndo : l10n.nothingToRedo;
    final verb = undo ? l10n.undo : l10n.redo;
    final shortcut = widget.shortcut.isEmpty ? '' : ' (${widget.shortcut})';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                undo ? l10n.actionsToUndo : l10n.actionsToRedo,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip:
                  entries.isEmpty
                      ? '$empty$shortcut'
                      : '$verb: ${_label(entries.first)}$shortcut',
              onPressed:
                  entries.isEmpty || onSteps == null
                      ? null
                      : () => onSteps(entries.first.steps),
              icon: Icon(undo ? Icons.undo : Icons.redo),
            ),
          ],
        ),
        if (entries.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(empty),
          )
        else
          SizedBox(
            height: 280,
            child: Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              child: ListView.builder(
                key: ValueKey(undo ? 'edit-history-undo' : 'edit-history-redo'),
                controller: _scrollController,
                primary: false,
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final steps = entry.steps;
                  final action = switch (steps) {
                    1 => l10n.thisStep(verb),
                    >= 2 && <= 4 => l10n.theseSteps(verb, steps),
                    _ => l10n.theseStepsWithDetails(verb, steps),
                  };
                  return ListTile(
                    enabled: onSteps != null,
                    title: Text(_label(entry)),
                    subtitle: Text(action),
                    onTap: onSteps == null ? null : () => onSteps(steps),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

String _label(EditHistoryEntry entry) =>
    entry.label.trim().isEmpty ? l10n.untitledEdit : entry.label;
