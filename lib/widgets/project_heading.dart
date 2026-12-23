// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';
import '../app/workspace_controller.dart';

class ProjectHeading extends StatelessWidget {
  const ProjectHeading(this.workspace, {super.key});

  final WorkspaceController workspace;

  @override
  Widget build(BuildContext context) {
    final doc = workspace.active;
    final colors = EcadColors.of(context);
    return Tooltip(
      message:
          doc.currentFile?.path ?? doc.fileName ?? workspace.projectTitle(doc),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: colors.subtle,
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: Row(
          children: [
            Icon(Icons.folder_open, size: 16, color: colors.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    doc.project.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  if (workspace.projectQualifier(doc) case final detail?)
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
