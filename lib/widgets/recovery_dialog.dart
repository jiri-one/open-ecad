import '../l10n/language.dart';
import 'package:material_ui/material_ui.dart';
import '../app/workspace_controller.dart';
import '../services/project_persistence.dart';

Future<void> showRecoveryDialog(
  BuildContext context,
  WorkspaceController workspace,
) async {
  final selected = await showDialog<String>(
    context: context,
    builder: (_) => _RecoveryDialog(workspace),
  );
  if (selected != null && context.mounted) await workspace.restore(selected);
}

class _RecoveryDialog extends StatefulWidget {
  const _RecoveryDialog(this.workspace);
  final WorkspaceController workspace;
  @override
  State<_RecoveryDialog> createState() => _RecoveryDialogState();
}

class _RecoveryDialogState extends State<_RecoveryDialog> {
  ProjectPersistence get persistence => widget.workspace.active.persistence;
  late var copies = _load();
  String? error;

  Future<List<({String id, SavedProjectSummary? summary, String? error})>>
  _load() async {
    final result =
        <({String id, SavedProjectSummary? summary, String? error})>[];
    for (final id in await persistence.listRecoveryIds()) {
      try {
        result.add((
          id: id,
          summary: await persistence.loadProjectSummary(id),
          error: null,
        ));
      } catch (error) {
        result.add((id: id, summary: null, error: errorText(error)));
      }
    }
    return result;
  }

  Future<void> remove(SavedProjectSummary summary) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(l10n.deleteLocalProject(summary.name)),
            content: SingleChildScrollView(
              child: Text(
                summary.currentFile == null
                    ? l10n.theProjectAndItsLocalChangesWill
                    : l10n.theLocalCopyAndItsChangesWill,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.labelDelete),
              ),
            ],
          ),
    );
    if (confirmed != true || !mounted) return;
    if (widget.workspace.document(summary.sessionId) != null) {
      setState(() => error = l10n.closeTheOpenProjectFirst);
      return;
    }
    try {
      await persistence.removeWorkingCopy(
        summary.sessionId,
        expectedToken: summary.storageToken,
      );
      if (!mounted) return;
      setState(() {
        error = null;
        copies = _load();
      });
    } catch (failure) {
      if (mounted) {
        setState(
          () =>
              error =
                  failure is ProjectStorageConflict
                      ? l10n.projectChangedRefreshTheListAndTry
                      : l10n.couldNotDeleteProjectWithDetails(
                        errorText(failure),
                      ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        Expanded(child: Text(l10n.localProjectsLabel)),
        IconButton(
          tooltip: l10n.refreshList,
          onPressed:
              () => setState(() {
                error = null;
                copies = _load();
              }),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    content: SizedBox(
      width: 600,
      height: 360,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (error != null)
            Text(error!, maxLines: 4, overflow: TextOverflow.ellipsis),
          Expanded(
            child: FutureBuilder(
              future: copies,
              builder: (context, snapshot) {
                if (snapshot.hasError) return Text(errorText(snapshot.error!));
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final rows = snapshot.data!;
                if (rows.isEmpty) {
                  return Text(l10n.noLocallySavedProjectsYet);
                }
                return ListView(
                  children: [
                    Text(l10n.selectAProjectToReopenItDelete),
                    for (final row in rows)
                      ListTile(
                        title: Text(
                          row.summary?.name ?? l10n.projectUnavailable,
                        ),
                        subtitle: Text(
                          row.error ??
                              '${row.summary?.currentFile?.path ?? l10n.savedOnThisDevice}${row.summary?.hasPendingFileChanges == true ? l10n.localChangesWaitingToBeWrittenTo : ''}',
                        ),
                        trailing:
                            row.summary == null
                                ? null
                                : IconButton(
                                  tooltip:
                                      widget.workspace.document(row.id) == null
                                          ? l10n.deleteLocalProjectLabel
                                          : l10n.closeTheOpenProjectFirstLabel,
                                  onPressed:
                                      widget.workspace.document(row.id) != null
                                          ? null
                                          : () => remove(row.summary!),
                                  icon: const Icon(Icons.delete_outline),
                                ),
                        onTap:
                            row.summary == null
                                ? null
                                : () => Navigator.pop(context, row.id),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.close),
      ),
    ],
  );
}
