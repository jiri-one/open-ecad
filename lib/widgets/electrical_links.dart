// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controller.dart';
import '../l10n/language.dart';
import 'frame_settings_draft.dart';

Future<void> showElectricalLinks(BuildContext context, EditorController app) =>
    showDialog<void>(context: context, builder: (_) => _LinksDialog(app));

class _LinksDialog extends StatefulWidget {
  const _LinksDialog(this.app);
  final EditorController app;
  @override
  State<_LinksDialog> createState() => _LinksDialogState();
}

String _kind(BridgeKind kind) => switch (kind) {
  BridgeKind.plugIn => l10n.bridgePlugIn,
  BridgeKind.saddle => l10n.bridgeSaddle,
  BridgeKind.wire => l10n.bridgeWire,
  BridgeKind.busbar => l10n.bridgeBusbar,
};

class _LinksDialogState extends State<_LinksDialog> {
  EditorController get app => widget.app;
  late FrameEditGuard guard;
  late LinkReport report;
  LinkIndex get links => report.links;
  late Map<BridgeEnd, String> levels;
  BridgeEnd? a, b;
  BridgeKind kind = BridgeKind.plugIn;
  String? plug, socket;
  bool connectors = false;
  String? failure;

  @override
  void initState() {
    super.initState();
    _load();
    connectors = levels.isEmpty && links.connectors.isNotEmpty;
  }

  void _load() {
    guard = FrameEditGuard(app, sheetId: app.activeSheetId);
    report = LinkReport(guard.project);
    levels = {
      for (final row in TerminalStripIndex(guard.project).layouts)
        for (final body in row.bodies)
          for (final level in body.levels)
            BridgeEnd(body.id, level.node.id): links.resolver.fullDesignation(
              body.component,
              functionId: level.function.id,
            ),
    };
    a ??= levels.keys.firstOrNull;
    b ??= _otherLevels.keys.firstOrNull;
    plug ??= _side(DeviceKind.plugM).keys.firstOrNull;
    socket ??=
        links.counterpart(plug ?? '')?.id ??
        _side(DeviceKind.plugF).keys.firstOrNull;
    failure = null;
  }

  Map<String, String> _side(DeviceKind kind) => {
    for (final c in links.connectors.values)
      if (c.kind == kind) c.id: links.resolver.fullDesignation(c.component),
  };
  Map<BridgeEnd, String> get _otherLevels {
    String? strip(BridgeEnd? end) =>
        links.resolver.components[end?.componentId]?.terminal?.stripId;
    final id = strip(a);
    return {
      for (final e in levels.entries)
        if (e.key.componentId != a?.componentId && strip(e.key) == id)
          e.key: e.value,
    };
  }

  void _apply(EcadCommand command) {
    if (!guard.current ||
        app.showingProposal ||
        app.readOnly ||
        app.activeSheetId != guard.sheetId) {
      setState(() => failure = FrameEditGuard.staleMessage);
      return;
    }
    if (app.executeEdit(
      [command],
      () => l10n.linksSaved,
      expectedRevision: guard.project.revision,
    )) {
      setState(_load);
    } else {
      setState(() => failure = app.status);
    }
  }

  Widget _choice<T extends Object>(
    String label,
    T? value,
    Map<T, String> values,
    ValueChanged<T> update,
  ) => SizedBox(
    width: 194,
    child: DropdownButtonFormField<T>(
      key: ValueKey((label, value)),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final v in values.entries)
          DropdownMenuItem(
            value: v.key,
            child: Text(v.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged:
          values.isEmpty
              ? null
              : (v) {
                if (v != null) setState(() => update(v));
              },
    ),
  );

  Widget _header(bool paired) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(paired ? l10n.connectorGuidance : l10n.bridgeGuidance),
      const SizedBox(height: 14),
      Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children:
            paired
                ? [
                  _choice(l10n.selectPlug, plug, _side(DeviceKind.plugM), (v) {
                    plug = v;
                    socket = links.counterpart(v)?.id ?? socket;
                  }),
                  _choice(
                    l10n.selectSocket,
                    socket,
                    _side(DeviceKind.plugF),
                    (v) => socket = v,
                  ),
                  FilledButton(
                    key: const ValueKey('pair-connectors'),
                    onPressed:
                        plug == null ||
                                socket == null ||
                                links.counterpart(plug!)?.id == socket
                            ? null
                            : () => _apply(
                              PairConnectors(ConnectorPair(plug!, socket!)),
                            ),
                    child: Text(l10n.joinConnectors),
                  ),
                ]
                : [
                  _choice(l10n.firstBridgeEnd, a, levels, (v) {
                    a = v;
                    b = _otherLevels.keys.firstOrNull;
                  }),
                  _choice(l10n.secondBridgeEnd, b, _otherLevels, (v) => b = v),
                  _choice(l10n.bridgeKind, kind, {
                    for (final k in BridgeKind.values) k: _kind(k),
                  }, (v) => kind = v),
                  FilledButton(
                    key: const ValueKey('add-bridge'),
                    onPressed:
                        a == null ||
                                b == null ||
                                links.contacts.joins(
                                  a!.terminalId,
                                  b!.terminalId,
                                )
                            ? null
                            : () => _apply(
                              AddTerminalBridge(
                                TerminalBridge(a!, b!, kind: kind),
                              ),
                            ),
                    child: Text(l10n.addBridge),
                  ),
                ],
      ),
      if (paired && links.connectors.isEmpty) Text(l10n.noConnectorPins),
      const Divider(height: 24),
    ],
  );

  Widget _contact(String id, String text) {
    final checks = report.checks;
    final name = checks.potentials.atTerminal(id)?.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text([text, if (name != null) name].join(' · ')),
        if (checks.protective(id))
          Text(
            Msg.verifyProtectiveContact(text).render(),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (checks.incompatible(id))
          Text(
            checks.incompatibility(id).render(),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Widget _edge(BridgeChain chain, int i) {
    final edge = chain.bridges[i];
    final left = chain.ends[i], right = chain.ends[i + 1];
    final name =
        '${l10n.bridgeChain(chain.number)} · ${_kind(edge.kind)} · ${levels[left]} ↔ ${levels[right]}';
    return Row(
      children: [
        Expanded(child: _contact(left.terminalId, name)),
        if (i + 1 < chain.bridges.length &&
            edge.kind == chain.bridges[i + 1].kind)
          IconButton(
            tooltip: l10n.skipBridgeEnd(levels[right]!),
            onPressed: () => _apply(BypassBridgeMember(right)),
            icon: const Icon(Icons.skip_next),
          ),
        IconButton(
          tooltip: l10n.breakBridge,
          onPressed: () => _apply(RemoveTerminalBridge(edge)),
          icon: const Icon(Icons.link_off),
        ),
      ],
    );
  }

  Widget _connector(Connector c) {
    final other = links.counterpart(c.id);
    String label(Connector item) =>
        links.resolver.fullDesignation(item.component);
    return Row(
      children: [
        Expanded(
          child: Text(
            [
              definitionFor(c.kind).label,
              [label(c), if (other != null) label(other)].join(' ↔ '),
            ].join(' · '),
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (c.pins.length > 1)
          IconButton(
            tooltip: l10n.sortConnectorPins,
            onPressed: () => _apply(c.sorted()),
            icon: const Icon(Icons.sort_by_alpha),
          ),
        if (other != null)
          IconButton(
            tooltip: l10n.releaseConnector,
            onPressed: () => _apply(UnpairConnector(c.id)),
            icon: const Icon(Icons.link_off),
          ),
      ],
    );
  }

  Widget _pin(Connector c, int i) {
    final t = c.pins[i].terminal;
    final mate = links.counterpart(c.id);
    final name = t.designation;
    final detail = [
      name,
      l10n.pinEnds(report.wireEnds(t.id)),
      if (mate != null && mate.pin(name) == null)
        Msg.missingConnectorPin(name).render(),
    ].join(' · ');
    return Row(
      children: [
        const SizedBox(width: 16),
        Expanded(child: _contact(t.id, detail)),
        if (c.pins.length > 1) ...[
          IconButton(
            tooltip: l10n.pinEarlier,
            onPressed:
                i == 0
                    ? null
                    : () =>
                        _apply(c.moveBefore(t.id, c.pins[i - 1].terminal.id)),
            icon: const Icon(Icons.arrow_upward),
          ),
          IconButton(
            tooltip: l10n.pinLater,
            onPressed:
                i == c.pins.length - 1
                    ? null
                    : () => _apply(
                      c.moveBefore(
                        t.id,
                        i + 2 < c.pins.length
                            ? c.pins[i + 2].terminal.id
                            : null,
                      ),
                    ),
            icon: const Icon(Icons.arrow_downward),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget Function()>[
      () => _header(connectors),
      if (connectors)
        for (final c in links.connectors.values) ...[
          () => _connector(c),
          for (var i = 0; i < c.pins.length; i++) () => _pin(c, i),
          () => const Divider(),
        ]
      else
        for (final chain in links.chains)
          for (var i = 0; i < chain.bridges.length; i++) () => _edge(chain, i),
    ];
    return Dialog(
      child: SizedBox(
        width: 900,
        height: 620,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.electricalLinksTitle,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                children: [
                  ChoiceChip(
                    label: Text(l10n.terminalBridges),
                    selected: !connectors,
                    onSelected: (_) => setState(() => connectors = false),
                  ),
                  ChoiceChip(
                    label: Text(l10n.connectorPairs),
                    selected: connectors,
                    onSelected: (_) => setState(() => connectors = true),
                  ),
                ],
              ),
              if (failure case final message?)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  key: ValueKey(connectors),
                  itemCount: rows.length,
                  itemBuilder: (_, i) => rows[i](),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
