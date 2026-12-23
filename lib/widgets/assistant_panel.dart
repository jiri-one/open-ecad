import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../app/controller.dart';
import '../app/theme.dart';
import 'components.dart';
import 'inventory.dart';
import 'linked_blocks.dart';
import 'mcp_dialog.dart';

enum AssistantSuggestion {
  motor,
  terminal,
  validation;

  String get title => switch (this) {
    motor => l10n.addAMotorBranch,
    terminal => l10n.insertTerminalLabel,
    validation => l10n.validateProjectLabel,
  };

  String get detail => switch (this) {
    motor => l10n.circuitBreakerContactorAndMotor,
    terminal => l10n.deviceOnTheCurrentSheet,
    validation => l10n.designationsAndElectricalConnections,
  };

  IconData get icon => switch (this) {
    motor => Icons.account_tree_outlined,
    terminal => Icons.add_box_outlined,
    validation => Icons.fact_check_outlined,
  };

  void run(EditorController app) => app.sendPrompt(title);
}

class AssistantPanel extends StatefulWidget {
  const AssistantPanel({
    super.key,
    required this.controller,
    required this.onSettings,
    required this.inputFocus,
  });
  final EditorController controller;
  final VoidCallback onSettings;
  final FocusNode inputFocus;
  @override
  State<AssistantPanel> createState() => _AssistantPanelState();
}

class _AssistantPanelState extends State<AssistantPanel> {
  late final TextEditingController input = TextEditingController(
    text: widget.controller.assistantDraft,
  )..addListener(() => widget.controller.assistantDraft = input.text);
  final scroll = ScrollController();
  int messageCount = 0;
  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  void send() {
    final text = input.text.trim();
    if (text.isEmpty || widget.controller.busy) return;
    if (widget.controller.mcpProposal == null) input.clear();
    widget.controller.sendPrompt(text);
  }

  @override
  Widget build(BuildContext context) {
    final c = EcadColors.of(context);
    final app = widget.controller;
    if (messageCount != app.conversation.length) {
      messageCount = app.conversation.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scroll.hasClients) {
          scroll.jumpTo(scroll.position.maxScrollExtent);
        }
      });
    }
    return LayoutBuilder(
      builder:
          (context, bounds) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
                child: Row(
                  children: [
                    Icon(
                      app.useOllama
                          ? Icons.hub_outlined
                          : Icons.terminal_outlined,
                      size: 14,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        app.assistantLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    EcadIconButton(
                      icon: Icons.link,
                      selected: app.mcp != null,
                      label: l10n.mcpTitle,
                      onPressed: () => showMcpConnection(context, app),
                      size: 26,
                      iconSize: 16,
                    ),
                    EcadIconButton(
                      icon: Icons.tune,
                      label: l10n.aiConnectionSettings,
                      onPressed: widget.onSettings,
                      size: 26,
                      iconSize: 16,
                    ),
                  ],
                ),
              ),
              if (app.mcp?.client != null && app.mcp?.session == null)
                TextButton(
                  onPressed: () => showMcpConnection(context, app),
                  child: Text(l10n.mcpTitle),
                ),
              if (app.mcpProposal case final pending?)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: FilledButton.tonalIcon(
                    onPressed: () => showMcpReview(context, app, pending),
                    icon: const Icon(Icons.preview_outlined, size: 16),
                    label: Text(l10n.mcpReview),
                  ),
                ),
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  children: [
                    if (app.conversation.isEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        l10n.fromIdeaToDrawing,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        app.useOllama
                            ? l10n.describeTheChangeTheConfiguredModelWill
                            : l10n.startWithACommandYouCanReview,
                        style: TextStyle(
                          fontSize: 14,
                          color: c.muted,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final suggestion in AssistantSuggestion.values)
                        _suggestion(context, suggestion),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          border: Border.all(color: c.border),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          app.useOllama
                              ? l10n.yourRequestAndCurrentProjectWillBe
                              : l10n
                                  .localModeSupportsSelectedCommandsConnectYour,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: c.muted,
                          ),
                        ),
                      ),
                    ],
                    for (final entry in app.conversation)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  entry.isUser
                                      ? Icons.person_outline
                                      : Icons.auto_awesome_outlined,
                                  size: 13,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    entry.isUser
                                        ? l10n.you
                                        : (entry.detail ?? l10n.assistantRole)
                                            .toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      letterSpacing: 0.8,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              entry.text,
                              style: const TextStyle(
                                fontSize: 14,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (app.busy)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          children: [
                            Icon(Icons.hourglass_top, size: 16),
                            SizedBox(width: 9),
                            Expanded(child: Text(l10n.preparingProposal)),
                          ],
                        ),
                      ),
                    if (app.blockReviewId case final id?)
                      TextButton(
                        onPressed: () {
                          if (app.blockReviewId == id) {
                            showLinkedBlocks(
                              context,
                              app,
                              reviewInstanceId: id,
                            );
                          }
                        },
                        child: Text(l10n.blockReviewText),
                      ),
                    if (app.proposal != null) _proposal(context),
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: bounds.maxHeight * .5),
                child: SingleChildScrollView(child: _composer(c, app)),
              ),
            ],
          ),
    );
  }

  Widget _composer(EcadColors c, EditorController app) => Container(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
    decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            border: Border.all(color: c.foreground),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            children: [
              Focus(
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.enter &&
                      !HardwareKeyboard.instance.isShiftPressed) {
                    send();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  controller: input,
                  focusNode: widget.inputFocus,
                  minLines: 2,
                  maxLines: 5,
                  cursorOpacityAnimates: false,
                  style: const TextStyle(fontSize: 14, height: 1.35),
                  decoration: InputDecoration(
                    hintText: l10n.whatWouldYouLikeToChangeIn,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.all(12),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 6, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.assistantSheet(
                          fullPageDesignation(app.sheet),
                          app.selectedIds.isEmpty
                              ? ''
                              : l10n.selected(app.selectedIds.length),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.muted),
                      ),
                    ),
                    EcadIconButton(
                      icon: Icons.arrow_upward,
                      label: l10n.sendCommand,
                      onPressed: app.busy ? null : send,
                      selected: true,
                      size: 30,
                      iconSize: 18,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.enterToSendShiftEnterForA,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: c.muted),
        ),
      ],
    ),
  );

  Widget _suggestion(BuildContext context, AssistantSuggestion suggestion) {
    final c = EcadColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: OutlinedButton(
        onPressed: () => suggestion.run(widget.controller),
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(12)),
        child: Row(
          children: [
            Icon(suggestion.icon, size: 17),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    suggestion.title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    suggestion.detail,
                    style: TextStyle(fontSize: 12, color: c.muted),
                  ),
                ],
              ),
            ),
            const Icon(Icons.north_east, size: 13),
          ],
        ),
      ),
    );
  }

  Widget _proposal(BuildContext context) {
    final app = widget.controller;
    final pending = app.proposal!;
    final resolver = ProjectResolver(app.proposalPreview ?? app.project);
    final c = EcadColors.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: c.foreground),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.difference_outlined, size: 17),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  pending.label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            l10n.changesOneHistoryStep(pending.commands.length),
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 10),
          for (final command in pending.commands.take(8))
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text(
                '• ${_commandLabel(command, resolver)}',
                style: const TextStyle(fontSize: 12, height: 1.35),
              ),
            ),
          if (pending.commands.length > 8)
            Text(
              l10n.andMore(pending.commands.length - 8),
              style: const TextStyle(fontSize: 12),
            ),
          const SizedBox(height: 12),
          if (app.proposalPreview != null &&
              pending.commands.any(
                (c) => c is LinkBlock || c is UpdateSheet,
              )) ...[
            Text(l10n.blockBom),
            ...materialChanges(app.project, app.proposalPreview!),
          ],
          if (!app.proposalIsCurrent)
            Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text(
                l10n.projectChangedEnterYourRequestAgain,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          if (app.proposalIsCurrent)
            OutlinedButton.icon(
              onPressed: app.toggleProposalPreview,
              icon: Icon(
                app.showingProposal
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 15,
              ),
              label: Text(
                app.showingProposal
                    ? l10n.showOriginalSchematic
                    : l10n.previewInDrawing,
              ),
            ),
          const SizedBox(height: 6),
          FilledButton.icon(
            onPressed: app.proposalIsCurrent ? app.applyProposal : null,
            icon: const Icon(Icons.check, size: 16),
            label: Text(l10n.applyChanges),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: app.discardProposal,
            child: Text(l10n.deferProposal),
          ),
        ],
      ),
    );
  }

  String _commandLabel(
    EcadCommand command,
    ProjectResolver resolver,
  ) => switch (command) {
    AddDevice(:final device) => l10n.insertOccurrence(
      device.kind == null ? l10n.genericBlock : device.symbolDrawing.label,
    ),
    UpdateDevice() => l10n.editOccurrence,
    UpdateDevices() => l10n.editDevices,
    ReplaceSymbols() => l10n.symbolReplaced,
    AddWire() => l10n.connectPoints,
    DeleteWire() => l10n.removeWire,
    AddSheet(:final sheet) => l10n.addSheetWithDetails(sheet.name),
    DeleteDevices() => l10n.removeSelectedDevices,
    MoveDevices() => l10n.moveDevicesLabel,
    AddGraphics() => l10n.insertGraphics,
    RefreshLineView() => l10n.lineRefresh,
    UpdateGraphic() => l10n.editGraphics,
    UpdateGraphics() => l10n.editGraphics,
    MoveGraphics() => l10n.moveGraphics,
    DeleteGraphics() => l10n.removeGraphics,
    RenameSheet(:final name) => l10n.renameSheetTo(name),
    SetSheetType(:final sheetType) => l10n.changeSheetType(sheetType.label),
    AddComponent(:final component) => l10n.newComponent(
      resolver.fullDesignation(component),
    ),
    UpdateComponent(:final component) => l10n.editComponent(
      resolver.fullDesignation(component),
    ),
    AddTerminalStrip(:final strip) => l10n.terminalStrip(strip.reference.full),
    UpdateTerminalStrip(:final strip) => l10n.editTerminalStrip(
      strip.reference.full,
    ),
    AddContinuationMarker() => l10n.insertContinuationLabel,
    AddContinuationLink() => l10n.createContinuationNet,
    RenameProject(:final name) => l10n.renameProjectTo(name),
    _ => l10n.editProject,
  };
}
