// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';

import '../app/workspace_controller.dart';
import '../l10n/language.dart';
import '../services/project_persistence.dart';

class WorkspaceStart extends StatefulWidget {
  const WorkspaceStart({
    super.key,
    required this.workspace,
    required this.onNew,
    required this.onOpen,
    required this.onRecovery,
  });

  final WorkspaceController workspace;
  final VoidCallback onNew, onOpen, onRecovery;

  @override
  State<WorkspaceStart> createState() => _WorkspaceStartState();
}

class _WorkspaceStartState extends State<WorkspaceStart> {
  late final _recent = _load();

  Future<List<SavedProjectSummary>> _load() async {
    final store = widget.workspace.persistence;
    final summaries = <SavedProjectSummary>[];
    for (final id in (await store.listRecoveryIds()).take(6)) {
      try {
        final summary = await store.loadProjectSummary(id);
        if (summary != null) summaries.add(summary);
      } catch (_) {
        // The full recovery dialog reports unreadable copies.
      }
    }
    return summaries;
  }

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  onPressed: widget.onNew,
                  icon: const Icon(Icons.add),
                  label: Text(l10n.newProject),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onOpen,
                  icon: const Icon(Icons.folder_open),
                  label: Text(l10n.openProjectLabel),
                ),
              ],
            ),
            if (widget.workspace.status case final status?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(status, textAlign: TextAlign.center),
              ),
            const SizedBox(height: 16),
            FutureBuilder(
              future: _recent,
              builder: (context, snapshot) {
                final projects = snapshot.data;
                if (projects == null || projects.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Divider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        l10n.recentProjects,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    for (final project in projects)
                      ListTile(
                        leading: const Icon(Icons.history),
                        title: Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          project.currentFile?.path ??
                              project.fileName ??
                              l10n.savedOnThisDevice,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap:
                            () => widget.workspace.restore(project.sessionId),
                      ),
                  ],
                );
              },
            ),
            TextButton(
              onPressed: widget.onRecovery,
              child: Text(l10n.localProjects),
            ),
          ],
        ),
      ),
    ),
  );
}
