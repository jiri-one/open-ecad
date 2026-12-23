// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/theme.dart';
import '../app/workspace_controller.dart';
import '../app/typography.dart';
import '../l10n/language.dart';
import '../services/live_findings.dart';
import 'components.dart';
import 'diagnostic_text.dart';
import 'inventory.dart';

IconData _icon(DiagnosticSeverity severity) => switch (severity) {
  DiagnosticSeverity.error => Icons.error_outline,
  DiagnosticSeverity.warning => Icons.warning_amber_outlined,
  DiagnosticSeverity.info => Icons.info_outline,
};

class FindingsStatus extends StatelessWidget {
  const FindingsStatus({super.key, required this.app});
  final EditorController app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.findings,
    builder: (context, _) {
      final result = app.findings.last;
      final checking = app.findings.current == null;
      final label =
          checking
              ? l10n.checkingProject
              : result!.failure?.render() ??
                  l10n.errorsWarnings(result.errors, result.warnings, '');
      return Tooltip(
        message: '${l10n.projectValidation} · $label',
        child: InkWell(
          key: const ValueKey('findings-status'),
          onTap: app.showDiagnostics,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (checking) const Icon(Icons.schedule, size: 13),
                for (final (severity, count) in [
                  (DiagnosticSeverity.error, result?.errors),
                  (DiagnosticSeverity.warning, result?.warnings),
                ]) ...[
                  const SizedBox(width: 4),
                  Icon(_icon(severity), size: 15),
                  const SizedBox(width: 3),
                  Text(
                    result?.failure != null ? '!' : count?.toString() ?? '–',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class FindingsPanel extends StatefulWidget {
  const FindingsPanel({super.key, required this.app, required this.workspace});
  final WorkspaceController workspace;
  final EditorController app;

  @override
  State<FindingsPanel> createState() => _FindingsPanelState();
}

class _FindingsPanelState extends State<FindingsPanel> {
  EditorController get app => widget.app;
  DiagnosticSeverity? _severity;
  bool _onlyCurrentSheet = false;
  (FindingsResult, String?, DiagnosticSeverity?)? _filter;
  List<int>? _indices;
  late ProjectResolver _resolver;

  @override
  Widget build(BuildContext context) {
    final colors = EcadColors.of(context);
    return SizedBox(
      height: 118 + 2 * interfaceRowHeight(context, minimum: 34, fontSize: 13),
      child: Material(
        color: colors.panel,
        shape: Border(top: BorderSide(color: colors.border)),
        child: ListenableBuilder(
          listenable: app.findings,
          builder: (context, _) {
            final result = app.findings.current;
            final valid = result != null && result.failure == null;
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              if (widget.workspace.multipleProjects) ...[
                                Text(
                                  widget.workspace.projectTitle(app),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(width: 16),
                              ],
                              Text(
                                valid
                                    ? l10n.projectValidationWithDetails(
                                      result.items.length,
                                    )
                                    : l10n.projectValidation,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 16),
                              if (valid)
                                Text(
                                  result.resolved == null
                                      ? l10n.comparisonUnavailable
                                      : l10n.resolvedFindings(result.resolved!),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      EcadIconButton(
                        icon: Icons.close,
                        label: l10n.closeValidation,
                        onPressed: app.hideDiagnostics,
                        size: 25,
                        iconSize: 16,
                      ),
                    ],
                  ),
                ),
                if (valid) _filters(result),
                const Divider(height: 1),
                Expanded(
                  child:
                      result == null
                          ? Center(child: Text(l10n.checkingProject))
                          : result.failure != null
                          ? Center(child: Text(result.failure!.render()))
                          : _list(result, colors),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _toggleSheet() => setState(() => _onlyCurrentSheet = !_onlyCurrentSheet);

  Widget _filters(FindingsResult result) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Row(
      children: [
        Semantics(
          label: l10n.findingSeverity,
          child: Row(
            children: [
              for (final (value, label) in [
                (null, l10n.all),
                (
                  DiagnosticSeverity.error,
                  '${l10n.findingErrors} ${result.errors}',
                ),
                (
                  DiagnosticSeverity.warning,
                  '${l10n.findingWarnings} ${result.warnings}',
                ),
                (DiagnosticSeverity.info, '${l10n.findingInfo} ${result.info}'),
              ])
                Semantics(
                  selected: _severity == value,
                  child: TextButton(
                    key: ValueKey('findings-${value?.name ?? 'all'}'),
                    style: TextButton.styleFrom(
                      backgroundColor:
                          _severity == value
                              ? EcadColors.of(context).accent
                              : null,
                      foregroundColor:
                          _severity == value
                              ? EcadColors.of(context).onAccent
                              : EcadColors.of(context).foreground,
                      textStyle: const TextStyle(fontSize: 12),
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => setState(() => _severity = value),
                    child: Text(label),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        MergeSemantics(
          key: const ValueKey('findings-sheet'),
          child: Semantics(
            checked: _onlyCurrentSheet,
            child: InkWell(
              onTap: _toggleSheet,
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: ExcludeFocus(
                      child: Checkbox(
                        value: _onlyCurrentSheet,
                        visualDensity: VisualDensity.compact,
                        onChanged: (_) => _toggleSheet(),
                      ),
                    ),
                  ),
                  Text(
                    l10n.onlyCurrentSheet,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _list(FindingsResult result, EcadColors colors) {
    final items = result.items;
    if (items.isEmpty) {
      return Center(child: Text(l10n.projectStructureIsValidValidationDoesNot));
    }
    final sheet = _onlyCurrentSheet ? app.activeSheetId : null;
    final filter = (result, sheet, _severity);
    if (_filter != filter) {
      if (_filter?.$1 != result) _resolver = app.resolver;
      _filter = filter;
      _indices =
          sheet == null && _severity == null
              ? null
              : [
                for (final (i, item) in items.indexed)
                  if ((sheet == null || item.sheetId == sheet) &&
                      (_severity == null || item.severity == _severity))
                    i,
              ];
    }
    if (_indices?.isEmpty == true) {
      return Center(child: Text(l10n.noQueryResults));
    }
    return ListView.builder(
      key: const ValueKey('diagnostics-list'),
      itemCount: _indices?.length ?? items.length,
      itemBuilder: (context, index) {
        final i = _indices?[index] ?? index;
        final issue = items[i];
        return ListTile(
          key: ValueKey('finding-$i'),
          dense: true,
          minLeadingWidth: 18,
          leading: Icon(
            _icon(issue.severity),
            size: 16,
            semanticLabel: switch (issue.severity) {
              DiagnosticSeverity.warning => l10n.findingWarning,
              DiagnosticSeverity.error => l10n.findingError,
              DiagnosticSeverity.info => l10n.findingInfo,
            },
          ),
          title: Text(
            findingLabel(_resolver, issue)(),
            style: const TextStyle(fontSize: 13),
          ),
          trailing:
              result.introduced.contains(i)
                  ? DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.accent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        l10n.newFinding,
                        style: TextStyle(color: colors.onAccent, fontSize: 12),
                      ),
                    ),
                  )
                  : null,
          onTap:
              app.showingProposal || app.readOnly
                  ? null
                  : () {
                    if (app.findings.current == result) _navigate(issue);
                  },
        );
      },
    );
  }

  void _navigate(ProjectFinding issue) {
    if (app.viewport.hasActiveGesture || app.showingProposal) return;
    final sheet = issue.sheetId;
    final marker = issue.key.markerId, wire = issue.wireId;
    if (sheet != null) {
      FocusManager.instance.primaryFocus?.unfocus();
      app.cancelTool();
      final target = issue.deviceId != null || marker != null || wire != null;
      widget.workspace.openSheet(app, sheet, fitViewport: !target);
      if (!target) {
        app.select({});
        return;
      }
      app.setPanel(SidePanel.properties);
      if (issue.deviceId case final device?) {
        app.navigateToDevice(sheet, device);
        return;
      }
      final project = app.project;
      final zoom = app.viewport.zoom;
      final item = marker ?? wire;
      app.select({if (item != null) item});
      app.viewport.afterLayout(() {
        if (!mounted ||
            !identical(app.project, project) ||
            app.activeSheetId != sheet ||
            app.selectedIds.singleOrNull != item) {
          return;
        }
        if (marker != null) {
          app.viewport.revealContinuation(
            documentIdentity: app,
            sheetId: sheet,
            markerId: marker,
            zoom: zoom,
          );
        } else if (wire != null) {
          app.viewport.revealWire(
            documentIdentity: app,
            sheetId: sheet,
            wireId: wire,
            zoom: zoom,
          );
        }
      });
    } else if (_resolver.components[issue.componentId] case final component?) {
      editComponent(context, app, component: component);
    } else if (_resolver.articles[issue.key.articleId] case final article?) {
      editArticle(context, app, article: article);
    }
  }
}
