// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../app/theme.dart';
import '../editor/mounting_canvas.dart';
import '../editor/schematic_canvas.dart';
import '../l10n/language.dart';
import '../services/wire_hover_info.dart';
import 'diagnostic_text.dart';
import 'report_view.dart';

Future<void> showMcpConnection(BuildContext context, EditorController app) =>
    showDialog<void>(
      context: context,
      builder:
          (context) => ListenableBuilder(
            listenable: app,
            builder: (context, _) {
              final host = app.mcp;
              final paired = host?.session != null;
              final incoming = host?.client != null && !paired;
              return AlertDialog(
                scrollable: true,
                title: Text(l10n.mcpTitle),
                content: SizedBox(
                  width: 460,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!McpHost.supported)
                        Text(l10n.mcpDesktop)
                      else ...[
                        Text(
                          l10n.mcpDocument(app.project.name, app.project.id),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: 12),
                        Text(l10n.mcpAccess),
                        const SizedBox(height: 12),
                        if (host?.code case final code?) ...[
                          SelectableText(
                            defaultTargetPlatform == TargetPlatform.windows
                                ? l10n.mcpWindowsCommand
                                : l10n.mcpSourceCommand,
                          ),
                          const SizedBox(height: 12),
                          Text(l10n.mcpCode),
                          const SizedBox(height: 12),
                          SelectableText(
                            code,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                        if (host?.client case final client?)
                          Text(l10n.mcpClient(client, host!.pid!)),
                        if (paired && app.mcpProposal == null)
                          Text(l10n.mcpWait),
                        if (app.mcpBusy) Text(l10n.mcpBusy),
                      ],
                    ],
                  ),
                ),
                actions: [
                  if (host != null)
                    TextButton(
                      onPressed: host.close,
                      child: Text(paired ? l10n.mcpDisconnect : l10n.cancel),
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.close),
                  ),
                  if (McpHost.supported && host == null)
                    FilledButton(
                      onPressed: app.mcpBusy ? null : app.startMcp,
                      child: Text(l10n.mcpPair),
                    ),
                  if (incoming)
                    FilledButton(
                      onPressed: app.mcpBusy ? null : host!.confirm,
                      child: Text(l10n.mcpConnect),
                    ),
                  if (app.mcpProposal case final pending?)
                    FilledButton(
                      onPressed: () => showMcpReview(context, app, pending),
                      child: Text(l10n.mcpReview),
                    ),
                ],
              );
            },
          ),
    );

Future<void> showMcpReview(
  BuildContext context,
  EditorController app,
  McpProposal proposal,
) => showDialog<void>(context: context, builder: (_) => _Review(app, proposal));

class _Review extends StatefulWidget {
  const _Review(this.app, this.proposal);
  final EditorController app;
  final McpProposal proposal;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  final viewport = SchematicViewportController();
  late final proposal = widget.proposal;
  late final before = _Labels(proposal.before, proposal.preview.sheetId);
  late final after = _Labels(
    proposal.after,
    proposal.affected
            .where((a) => a.type == 'nailboard' && a.change == 'created')
            .firstOrNull
            ?.id ??
        proposal.preview.sheetId,
  );
  late final deleted =
      proposal.affected.where((a) => a.change == 'deleted').length;
  late final wires =
      proposal.affected
          .where((a) => a.type == 'wire' || a.type == 'automaticWire')
          .length;
  bool original = false;

  @override
  void dispose() {
    viewport.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.app,
    builder: (context, _) {
      final app = widget.app;
      final host = app.mcp;
      if (host == null || !identical(app.mcpProposal, proposal)) {
        return AlertDialog(
          content: Text(l10n.mcpStale),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.close),
            ),
          ],
        );
      }
      final sheet = after.sheet;
      final delta = proposal.preview.delta;
      final theme = Theme.of(context);
      return Dialog(
        child: SizedBox(
          width: 1080,
          height: 720,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.mcpReview, style: theme.textTheme.titleLarge),
                Text(l10n.mcpClient(host.client!, host.pid!)),
                Text(
                  l10n.mcpRevision(
                    '${fullPageDesignation(sheet)} · ${sheet.name}',
                    proposal.before.revision,
                    proposal.requestId,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const Divider(),
                Text(
                  l10n.mcpTotals(proposal.affected.length, deleted, wires),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: deleted > 0 ? theme.colorScheme.error : null,
                  ),
                ),
                Text(
                  delta.comparable
                      ? l10n.mcpFindings(
                        delta.introduced.length,
                        delta.resolved.length,
                        delta.persisting.length,
                      )
                      : l10n.mcpUncompared,
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: LayoutBuilder(
                    builder:
                        (_, bounds) => Flex(
                          direction:
                              bounds.maxWidth > 680
                                  ? Axis.horizontal
                                  : Axis.vertical,
                          children: [
                            Expanded(flex: 3, child: _drawing(context)),
                            const SizedBox(width: 14, height: 8),
                            Expanded(flex: 2, child: _details()),
                          ],
                        ),
                  ),
                ),
                if (app.mcpBusy) Text(l10n.mcpBusy),
                const SizedBox(height: 12),
                OverflowBar(
                  spacing: 8,
                  alignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l10n.close),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        host.session?.reject(proposal);
                        Navigator.pop(context);
                      },
                      child: Text(l10n.mcpReject),
                    ),
                    FilledButton(
                      onPressed:
                          app.mcpBusy || original
                              ? null
                              : () {
                                if (app.applyMcp(proposal)) {
                                  Navigator.pop(context);
                                }
                              },
                      child: Text(l10n.applyChanges),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget _drawing(BuildContext context) {
    final view = original ? before : after;
    final mounting = view.sheet.mountingView != null;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                original ? l10n.mcpBefore : l10n.mcpAfter,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            TextButton(
              onPressed: () => setState(() => original = !original),
              child: Text(original ? l10n.mcpAfter : l10n.mcpBefore),
            ),
            if (!mounting && view.sheet.report == null) ...[
              IconButton(
                tooltip: l10n.zoomOut,
                onPressed: viewport.zoomOut,
                icon: const Icon(Icons.zoom_out),
              ),
              IconButton(
                tooltip: l10n.zoomIn,
                onPressed: viewport.zoomIn,
                icon: const Icon(Icons.zoom_in),
              ),
              IconButton(
                tooltip: l10n.fitSheet,
                onPressed: viewport.fit,
                icon: const Icon(Icons.fit_screen),
              ),
            ],
          ],
        ),
        Expanded(
          child:
              mounting
                  ? MountingPreview(
                    resolver: view.resolver,
                    sheet: view.sheet,
                    palette: EcadColors.of(context).canvasPalette,
                  )
                  : view.sheet.report != null
                  ? ReportPreview(
                    key: ObjectKey(view.project),
                    project: view.project,
                    sheetId: view.sheet.id,
                  )
                  : SchematicCanvas(
                    sheet: view.sheet,
                    project: view.project,
                    selectedIds: const {},
                    mode: CanvasMode.pan,
                    showGrid: false,
                    readOnly: true,
                    palette: EcadColors.of(context).canvasPalette,
                    controller: viewport,
                    onSelectionChanged: (_) {},
                    onMoveDevices: (_) {},
                    onPlaceDevice: (_, _) {},
                    onConnect: (_, _, _) {},
                    onDeleteWire: (_) {},
                  ),
        ),
      ],
    );
  }

  Widget _details() {
    final changes = proposal.plan.netChanges;
    final delta = proposal.preview.delta;
    return ListView.builder(
      primary: false,
      itemCount:
          changes.length +
          proposal.affected.length +
          delta.introduced.length +
          delta.resolved.length +
          delta.uncompared.length,
      itemBuilder: (context, index) {
        final row = _row(index);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(row.$1, style: Theme.of(context).textTheme.titleSmall),
              if (row.$2.isNotEmpty) Text(row.$2),
            ],
          ),
        );
      },
    );
  }

  (String, String) _row(int i) {
    final nets = proposal.plan.netChanges;
    if (i < nets.length) return (nets[i](), '');
    i -= nets.length;
    final delta = proposal.preview.delta;
    if (i < delta.introduced.length) {
      return (l10n.mcpNew, findingLabel(after.resolver, delta.introduced[i])());
    }
    i -= delta.introduced.length;
    if (i < delta.resolved.length) {
      return (
        l10n.mcpResolved,
        findingLabel(before.resolver, delta.resolved[i])(),
      );
    }
    i -= delta.resolved.length;
    if (i < delta.uncompared.length) {
      final finding = delta.uncompared[i];
      return (
        finding.side == FindingSide.before ? l10n.mcpBefore : l10n.mcpAfter,
        diagnosticText(
          finding.side == FindingSide.before ? before.project : after.project,
          finding.diagnostic,
        ),
      );
    }
    final item = proposal.affected[i - delta.uncompared.length];
    final verb = switch (item.change) {
      'created' => l10n.mcpCreated,
      'deleted' => l10n.mcpDeleted,
      _ => l10n.mcpUpdated,
    };
    final type = switch (item.type) {
      'component' => l10n.component,
      'harness' => Msg.harness.render(),
      'nailboard' => Msg.nailboard.render(),
      'duct' => Msg.cableDuct.render(),
      'cabinetWiring' => Msg.cabinetWiring.render(),
      'report' => Msg.reportTemplate.render(),
      'device' => l10n.mcpDevice,
      'terminal' => l10n.terminal,
      'function' => l10n.mcpFunction,
      'strip' => l10n.mcpStrip,
      'link' => l10n.mcpLink,
      'continuation' => l10n.mcpMarker,
      'automaticWire' => l10n.mcpAutomatic,
      _ => l10n.wire,
    };
    final names = {
      if (item.change != 'created') before.describe(item),
      if (item.change != 'deleted') after.describe(item),
    }..remove('');
    if (item.type == 'component') {
      for (final change in proposal.plan.commands
          .whereType<WriteProperty>()
          .where((c) => c.target.objectId == item.id)) {
        String value(_Labels side) {
          final reading = PropertyTable(
            side.resolver,
          ).read(change.propertyId, change.target);
          final text = reading.display(Languages.current);
          return text == null
              ? l10n.propertyNotSet
              : text.isEmpty
              ? l10n.propertyEmpty
              : text;
        }

        final spec = before.project.propertyBook.specs[change.propertyId]!;
        names.add(
          '${spec.name} · ${value(before)} → ${value(after)} · ${change.value == null ? l10n.propertyReset : l10n.propertyExact}',
        );
      }
    }
    return ('$verb · $type', [...names, item.id].join(' · '));
  }
}

class _Labels {
  _Labels(this.project, String sheetId) : sheet = project.sheetById(sheetId)!;
  final EcadProject project;
  final Sheet sheet;
  late final resolver = ProjectResolver(project);
  late final wires = {
    for (final wire in AutoConnect.wires(sheet)) wire.id: wire,
  };
  late final devices = {for (final device in sheet.devices) device.id: device};

  late final parts = {
    for (final component in project.components)
      if (component.electrical case final electrical?) ...{
        for (final terminal in electrical.terminals)
          terminal.id: (component, terminal.designation),
        for (final function in electrical.functions)
          function.id: (component, function.name),
      },
  };

  String describe(AffectedObject item) {
    if (item.type == 'nailboard') {
      final page = project.sheetById(item.id)!;
      return '${fullPageDesignation(page)} · ${project.harnessById(page.harnessId!)!.name}';
    }
    if (item.type == 'harness') {
      final h = project.harnessById(item.id)!;
      final view = HarnessIndex(project).topology(h);
      return [
        h.name,
        for (final w in h.wires)
          [w.wireId, if (w.minimumMm > 0) '≥ ${w.minimumMm} mm'].join(' '),
        for (final b in h.branches)
          [
            '${b.name} · ${view.lengthOf(b)} mm',
            if (view.routeLength(b) != null)
              (b.useRoute ? Msg.harnessFromRoute : Msg.harnessManual).render(),
            for (final part in b.parts)
              [
                part.kind.label.render(),
                resolver.articles[part.articleId]!.name,
                if (part.count > 1) '× ${part.count}',
                if (part.wireId case final id?) id,
              ].join(' '),
          ].join(' · '),
      ].join('\n');
    }
    if (sheet.mountingView case final view?) {
      final layout = resolver.layouts[view.layoutId]!;
      String number(double value) =>
          Languages.decimal(value.toString(), Languages.current);
      if (item.type == 'cabinetWiring') {
        final settings = layout.wiring;
        return [
          switch (settings.hinge) {
            DoorHinge.none => l10n.fixedPanel,
            DoorHinge.left => l10n.leftDoor,
            DoorHinge.right => l10n.rightDoor,
          },
          '${l10n.wireReserve} ${number(settings.reserveMm)}',
          '${l10n.wireLoop} ${number(settings.loopMm)}',
        ].join(' · ');
      }
      if (item.type == 'duct') {
        final d = layout.ducts.firstWhere((d) => d.id == item.id);
        return [
          d.name,
          resolver.fullDesignation(resolver.components[d.materialComponentId]!),
          'X ${number(d.startMm.x)} Y ${number(d.startMm.y)}',
          d.vertical ? l10n.cabinetRailVertical : l10n.cabinetRailHorizontal,
          '${number(d.lengthMm)} mm',
          '${l10n.ductLimit} ${number(d.limitPercent)}',
        ].join(' · ');
      }
    }
    if (item.type == 'report') {
      return sheet.report!
          .visibleColumns(project)
          .map((c) => c.title(project.documentLanguage))
          .join(' · ');
    }
    if (item.type == 'terminal' || item.type == 'function') {
      if (parts[item.id] case (final component, final part)) {
        return [resolver.fullDesignation(component), part].join(' · ');
      }
    }
    if (item.type == 'wire' || item.type == 'automaticWire') {
      final wire = wires[item.id];
      if (wire == null) return '';
      String label(WireEndpoint endpoint) =>
          describeWireHoverEndpoint(
            resolver: resolver,
            sheet: sheet,
            endpoint: endpoint,
          ).label;
      return '${label(wire.from)} → ${label(wire.to)}';
    }
    final device = devices[item.id];
    final component = resolver.components[device?.componentId ?? item.id];
    return component == null
        ? ''
        : resolver.fullDesignation(component, functionId: device?.functionId);
  }
}
