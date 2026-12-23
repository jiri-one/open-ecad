import '../l10n/language.dart';
import '../l10n/generated/app_localizations.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';
import '../editor/schematic_canvas.dart';
import '../editor/drawing_cursor.dart';
import '../services/drawing_cursor_settings.dart';
import '../services/interface_preferences.dart';
import '../services/system_typography.dart';
import '../services/keyboard_shortcuts.dart';
import '../services/pointer_warp.dart';
import '../services/desktop_window.dart';
import '../widgets/drawing_cursor_dialog.dart';
import '../widgets/drawing_layers_dialog.dart';
import '../widgets/drawing_text_dialog.dart';
import '../widgets/interface_settings_dialog.dart';
import '../widgets/keyboard_shortcuts_dialog.dart';
import '../widgets/sheet_context_menu.dart';
import '../widgets/sheet_settings.dart';
import '../widgets/wire_numbering.dart';
import '../widgets/templates.dart';
import '../editor/mounting_canvas.dart';
import '../widgets/report_view.dart';
import '../widgets/recovery_dialog.dart';
import '../widgets/pdf_frame_import_dialog.dart';
import '../widgets/inventory.dart';
import '../widgets/frame_settings_draft.dart';
import '../widgets/cable_cores.dart';
import '../widgets/harness_editor.dart';
import '../widgets/property_mapping.dart';
import '../widgets/linked_blocks.dart' show reviewDrawingChanges;
import '../widgets/findings_panel.dart';
import '../widgets/terminal_editor.dart';
import '../widgets/continuation_editor.dart';
import '../widgets/continuation_picker.dart';
import '../widgets/edit_history.dart';
import '../widgets/occurrence_dialog.dart'
    show
        electricalSheet,
        showCabinetSetup,
        showCabinetMechanics,
        showMountPlacementDialog;
import 'continuation_context.dart';
import 'workspace_controller.dart';
import '../widgets/assistant_panel.dart';
import '../widgets/components.dart';
import '../widgets/export_dialog.dart';
import '../widgets/project_panel.dart';
import '../widgets/project_menu.dart';
import '../widgets/project_heading.dart';
import '../widgets/workspace_panels.dart';
import '../widgets/workspace_start.dart';
import '../widgets/properties_panel.dart';
import '../widgets/sheet_types.dart';
import 'command_catalog.dart';
import 'command_palette.dart';
import 'panel_commands.dart';
import 'selection_commands.dart';
import 'controller.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'typography.dart';

part 'workspace_commands.dart';

class OpenEcadApp extends StatefulWidget {
  const OpenEcadApp({super.key, required this.controller});
  final EditorController controller;
  @override
  State<OpenEcadApp> createState() => _OpenEcadAppState();
}

class _OpenEcadAppState extends State<OpenEcadApp> with WindowListener {
  late final workspace = WorkspaceController(widget.controller);
  final interfacePreferences = InterfacePreferences();
  final systemTypography = SystemTypographyService();
  late final changes = Listenable.merge([
    workspace,
    interfacePreferences,
    systemTypography,
  ]);

  @override
  void initState() {
    super.initState();
    if (DesktopWindow.enabled) windowManager.addListener(this);
    interfacePreferences.load().catchError((Object _) {});
    systemTypography.load().catchError((Object _) {});
  }

  @override
  void dispose() {
    if (DesktopWindow.enabled) windowManager.removeListener(this);
    interfacePreferences.dispose();
    systemTypography.dispose();
    workspace.dispose();
    super.dispose();
  }

  @override
  Future<void> onWindowClose() async {
    if (workspace.activeOrNull?.initializing == true) {
      await windowManager.destroy();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: changes,
    builder:
        (context, _) => MaterialApp(
          title: 'Open ECAD',
          locale: appLocale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          debugShowCheckedModeBanner: false,
          theme: buildEcadTheme(
            workspace.appearance,
            fontFamily: systemTypography.value.fontFamily,
          ),
          themeAnimationDuration: Duration.zero,
          scrollBehavior: const _EditorScrollBehavior(),
          builder:
              (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: InterfaceTextScaler(
                    system: MediaQuery.textScalerOf(context),
                    fontSize: systemTypography.value.fontSize ?? 14,
                    magnification: interfacePreferences.effectiveScale,
                    gtkFontScale: systemTypography.value.fontScale,
                  ),
                ),
                child: InterfacePreferencesScope(
                  preferences: interfacePreferences,
                  child: DesktopWindowFrame(child: child!),
                ),
              ),
          home:
              workspace.activeOrNull?.initializing == true
                  ? Scaffold(
                    body: Column(
                      children: [
                        DesktopWindow.dragArea(
                          const Row(
                            children: [Spacer(), DesktopWindowControls()],
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.hourglass_top, size: 32),
                                SizedBox(height: 16),
                                Text(l10n.openingProject),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                  : EditorWorkspace(workspace: workspace),
        ),
  );
}

class _EditorScrollBehavior extends MaterialScrollBehavior {
  const _EditorScrollBehavior();
  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class EditorWorkspace extends StatefulWidget {
  const EditorWorkspace({super.key, this.controller, this.workspace})
    : assert(controller != null || workspace != null);
  final EditorController? controller;
  final WorkspaceController? workspace;
  @override
  State<EditorWorkspace> createState() => _EditorWorkspaceState();
}

enum _ToolGroup {
  electrical(Icons.electrical_services),
  drawing(Icons.draw_outlined),
  editing(Icons.edit_outlined);

  const _ToolGroup(this.icon);
  String get label => switch (this) {
    electrical => l10n.electrical,
    drawing => l10n.drawingLabel,
    editing => l10n.editing,
  };
  final IconData icon;
}

class _EditorWorkspaceState extends State<EditorWorkspace> with WindowListener {
  final _resizingPanels = ValueNotifier(false);
  _ToolGroup toolGroup = _ToolGroup.electrical;
  CanvasMode? _lastMode;
  final _activeTabKey = GlobalKey();
  SheetTab? _lastVisibleTab;
  final drawingCursor = DrawingCursorPreferences();
  final keyboardShortcuts = KeyboardShortcutPreferences();
  final _workspaceFocus = FocusNode();
  int? _focusedNavigation;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addLateKeyEventHandler(_onScopeKey);
    if (DesktopWindow.enabled) windowManager.addListener(this);
    drawingCursor.addListener(_preferencesChanged);
    drawingCursor.load().catchError((Object _) {});
    keyboardShortcuts.addListener(_preferencesChanged);
    keyboardShortcuts.load().catchError((Object _) {});
  }

  void _preferencesChanged() {
    if (mounted) setState(() {});
  }

  final promptFocus = FocusNode(debugLabel: l10n.assistantInput);
  bool showProject = true, showAssistant = true;
  late final localWorkspace =
      widget.workspace == null ? WorkspaceController(widget.controller!) : null;
  WorkspaceController get workspace => widget.workspace ?? localWorkspace!;
  EditorController get app => workspace.active;
  @override
  void dispose() {
    FocusManager.instance.removeLateKeyEventHandler(_onScopeKey);
    _workspaceFocus.dispose();
    _resizingPanels.dispose();
    if (DesktopWindow.enabled) windowManager.removeListener(this);
    drawingCursor.removeListener(_preferencesChanged);
    drawingCursor.dispose();
    keyboardShortcuts.removeListener(_preferencesChanged);
    keyboardShortcuts.dispose();
    localWorkspace?.dispose();
    promptFocus.dispose();
    super.dispose();
  }

  bool _closingWindow = false;

  @override
  Future<void> onWindowClose() async {
    if (_closingWindow || ModalRoute.of(context)?.isCurrent != true) return;
    _closingWindow = true;
    try {
      final documents = workspace.documents;
      final startup = workspace.activeOrNull;
      final generations = {
        for (final doc in documents) doc: doc.documentGeneration,
      };
      final discarded = <EditorController, EcadProject>{};
      if (documents.any((doc) => doc.ioBusy)) {
        app.reportLocalized(() => l10n.aFileOperationIsInProgressClose);
        return;
      }
      for (final doc in documents) {
        if (!await _resolveProperties(doc)) return;
      }
      final saved = await Future.wait(
        documents.map((doc) => doc.flushWorkingCopy()),
      );
      if (!mounted) return;
      for (var i = 0; i < documents.length; i++) {
        if (saved[i]) continue;
        final doc = documents[i];
        if (!workspace.documents.contains(doc) ||
            !doc.isDocumentCurrent(generations[doc]!) ||
            doc.autosaveError == null) {
          return;
        }
        workspace.openSheet(doc, doc.activeSheetId);
        if (!await confirmDiscardAfterSaveError(
          context,
          doc,
          exportCopy: () => workspace.exportProjectCopy(document: doc),
        )) {
          return;
        }
        discarded[doc] = doc.project;
      }
      bool ready() =>
          mounted &&
          workspace.documents.length == documents.length &&
          documents.every(
            (doc) =>
                workspace.documents.contains(doc) &&
                doc.isDocumentCurrent(generations[doc]!) &&
                !doc.ioBusy &&
                doc.pendingProperties.isEmpty &&
                (doc.changesSaved || identical(doc.project, discarded[doc])),
          );
      if (!ready()) return;
      if (startup != null && startup.canRememberStartup) {
        await startup.persistence.rememberStartupProject(
          startup.documentSessionId,
          filePath: startup.currentFile?.path,
        );
      }
      if (!ready()) return;
      await Future.wait([
        for (final doc in documents)
          if (doc.mcp case final host?) host.close(),
      ]);
      if (!ready() || documents.any((doc) => doc.mcp != null)) return;
      await windowManager.destroy();
    } catch (error) {
      if (mounted) {
        workspace.reportLocalized(
          () => l10n.couldNotCloseTheWindow(errorText(error)),
        );
      }
    } finally {
      _closingWindow = false;
    }
  }

  // The double-tap recognizer would delay activation on the first click.
  final _tabInterval = WidgetsBinding.instance.samplingClock.stopwatch();
  SheetTab? _lastTabTap;
  void activateTab(SheetTab tab) {
    final twice =
        _lastTabTap == tab &&
        _tabInterval.elapsed < const Duration(milliseconds: 350);
    _lastTabTap = twice ? null : tab;
    _tabInterval
      ..reset()
      ..start();
    workspace.activate(tab);
    if (twice && workspace.activeTab == tab) renameSheet();
  }

  void _showAssistant() {
    setState(() => showAssistant = true);
    app.setPanel(SidePanel.assistant);
  }

  void focusAssistant() {
    _continuationNavigationRequest++;
    _showAssistant();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) promptFocus.requestFocus();
    });
  }

  void editSelectedDevice({FrameEditGuard? commandTarget}) {
    _continuationNavigationRequest++;
    final owner = app;
    if (owner.showingProposal ||
        owner.pastePreview != null ||
        owner.mode != CanvasMode.select ||
        owner.viewport.hasActiveGesture) {
      return;
    }
    if (owner.selectedMarkers.length == 1 && owner.selectedIds.length == 1) {
      editContinuationMarker(owner.selectedMarkers.single.id);
    } else if (owner.selectedDevices.length == 1) {
      showDeviceProperties(
        context,
        owner,
        owner.selectedDevices.single.id,
        commandTarget: commandTarget,
      );
    } else if (owner.selectedIds.length == 1 &&
        (owner.selectedGraphics.length == 1 ||
            owner.sheet.corners.any((c) => owner.selectedIds.contains(c.id)))) {
      editDrawingObject(owner.selectedIds.single);
    } else if (owner.selectedPlacements.length == 1) {
      editComponent(
        context,
        owner,
        component: owner.project.componentById(
          owner.selectedPlacements.single.componentId,
        ),
      );
    }
  }

  Future<void> _createGraphic(DrawingElement graphic) async {
    if (graphic.kind != DrawingKind.text) {
      app.createGraphic(graphic);
      return;
    }
    await _editText(graphic, inserting: true);
  }

  Future<void> _editText(
    DrawingElement graphic, {
    required bool inserting,
  }) async {
    final owner = app, sheet = app.sheet;
    final changed = await editDrawingText(
      context,
      graphic,
      inserting: inserting,
    );
    if (!mounted || !identical(workspace.activeOrNull, owner)) return;
    if (changed != null) {
      if (!identical(owner.sheet, sheet)) {
        owner.reportLocalized(() => l10n.staleGraphic);
        return;
      }
      if (inserting) {
        owner.createGraphic(changed, repeatText: true);
      } else {
        owner.updateGraphic(changed, original: graphic);
      }
    }
    owner.viewport.focus();
  }

  Future<void> editDrawingObject(String id, {bool editText = false}) async {
    _continuationNavigationRequest++;
    if (!app.viewport.canInteract) return;
    final guard = continuationContext();
    final owner = guard.owner;
    if (owner.sheet.graphicById(id) case final graphic?) {
      if (!owner.sheet.canEditLayer(graphic.layerId)) return;
      owner.select({id});
      if (editText && graphic.kind == DrawingKind.text) {
        await _editText(graphic, inserting: false);
        return;
      }
      setState(() => showAssistant = true);
      owner.setPanel(SidePanel.properties);
      return;
    }
    final corner = owner.sheet.corners.where((c) => c.id == id).firstOrNull;
    if (corner == null) return;
    final edited = await showCornerEditor(context, corner);
    if (edited == null) return;
    if (!guard.current) {
      continuationStale();
      return;
    }
    if (edited.orientation != corner.orientation) {
      owner.executeEdit(
        [UpdateConnectionCorner(guard.sheetId, edited)],
        () => l10n.connectionCornerUpdated,
        expectedRevision: guard.revision,
      );
    }
  }

  ContinuationContext continuationContext({String? markerId}) {
    final owner = app;
    final navigation = workspace.navigationGeneration;
    return ContinuationContext(
      owner,
      markerId: markerId,
      isActive:
          () =>
              mounted &&
              workspace.navigationGeneration == navigation &&
              workspace.activeOrNull == owner &&
              workspace.document(owner.documentSessionId) == owner &&
              workspace.activeTab ==
                  SheetTab(owner.documentSessionId, owner.activeSheetId),
    );
  }

  void editContinuationMarker(String id) {
    _continuationNavigationRequest++;
    if (!app.viewport.canInteract) return;
    final guard = continuationContext(markerId: id);
    final marker = guard.occurrence?.marker;
    if (marker == null) return;
    editContinuation(
      context,
      guard.owner,
      marker: marker,
      isActive: () => guard.current,
      onNavigate: (target) => followContinuation(id, target: target),
    );
  }

  void placeContinuation(Vec2 position) {
    final guard = continuationContext();
    if (!guard.current || app.showingProposal) return;
    editContinuation(
      context,
      guard.owner,
      position: position,
      initialLinkId: guard.owner.placingContinuationLinkId,
      initialPairGroup: guard.owner.placingContinuationPairGroup,
      initialGlyph: guard.owner.placingContinuationGlyph,
      initialLabel: guard.owner.placingContinuationLabel,
      isActive: () => guard.current,
    );
  }

  void startContinuation() {
    if (app.viewport.hasActiveGesture ||
        !electricalSheet(app.sheet) ||
        app.showingProposal) {
      return;
    }
    app.setContinuationTool();
  }

  Future<void> placeContinuationPeer(String markerId) async {
    if (!app.viewport.canInteract) return;
    final guard = continuationContext(markerId: markerId);
    final marker = guard.occurrence?.marker;
    if (marker == null) return;
    final sheetId = await showContinuationSheetPicker(
      context,
      project: guard.owner.project,
      isCurrent: () => guard.current,
    );
    if (sheetId == null) return;
    if (!guard.current) {
      continuationStale();
      return;
    }
    workspace.openSheet(guard.owner, sheetId);
    guard.owner.setContinuationTool(
      linkId: marker.linkId,
      pairGroup: marker.pairGroup,
      glyph: marker.glyph,
    );
  }

  void continuationStale() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.theOriginalProjectSheetOrLinkChanged)),
    );
  }

  int _continuationNavigationRequest = 0;

  Future<void> followContinuation(
    String markerId, {
    ContinuationTarget? target,
  }) async {
    if (!app.viewport.canInteract) return;
    final request = ++_continuationNavigationRequest;
    final guard = continuationContext(markerId: markerId);
    if (!guard.current) return;
    final owner = guard.owner;
    final targets = ContinuationIndex(
      owner.project,
    ).targets(sheetId: guard.sheetId, markerId: markerId);
    if (targets.isEmpty) {
      owner.reportLocalized(
        () => l10n.noMatchingContinuationAddAnotherMarkerTo,
      );
      return;
    }
    var chosen = target;
    if (chosen == null && targets.length == 1) chosen = targets.single;
    chosen ??= await showContinuationTargetPicker(
      context,
      targets: targets,
      linkLabels: {
        for (final link in owner.project.continuationLinks) link.id: link.label,
      },
      isCurrent:
          () => request == _continuationNavigationRequest && guard.current,
    );
    if (chosen == null) return;
    if (request != _continuationNavigationRequest ||
        !guard.current ||
        !owner.viewport.canInteract ||
        !targets.any(
          (t) =>
              t.sheet.id == chosen!.sheet.id && t.marker.id == chosen.marker.id,
        )) {
      continuationStale();
      return;
    }
    final destination = chosen;
    final zoom = owner.viewport.zoom;
    final changedSheet = destination.sheet.id != guard.sheetId;
    workspace.openSheet(owner, destination.sheet.id, fitViewport: false);
    owner.select({destination.marker.id});
    final arrival = continuationContext(markerId: destination.marker.id);
    var statusGeneration = owner.statusGeneration;
    bool current() =>
        request == _continuationNavigationRequest &&
        owner.statusGeneration == statusGeneration &&
        arrival.current &&
        owner.selectedIds.length == 1 &&
        owner.selectedIds.contains(destination.marker.id);
    owner.viewport.afterLayout(() {
      if (!current()) return;
      if (owner.viewport.revealContinuation(
        documentIdentity: owner,
        sheetId: destination.sheet.id,
        markerId: destination.marker.id,
        zoom: changedSheet ? zoom : null,
      )) {
        owner.reportLocalized(
          () => l10n.targetDrawingFocus(
            fullPageDesignation(destination.sheet),
            continuationLocation(destination),
          ),
        );
        statusGeneration = owner.statusGeneration;
        // Reveal changes pan, layout and focus; only the following frame can supply the target.
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!current()) return;
          final target = owner.viewport.continuationPointerTarget(
            documentIdentity: owner,
            sheetId: destination.sheet.id,
            markerId: destination.marker.id,
            revision: arrival.revision,
          );
          if (target == null) return;
          final moved = await PointerWarp.move(target);
          if (!current()) return;
          final now = owner.viewport.continuationPointerTarget(
            documentIdentity: owner,
            sheetId: destination.sheet.id,
            markerId: destination.marker.id,
            revision: arrival.revision,
          );
          if (now == null ||
              now.viewId != target.viewId ||
              now.position != target.position ||
              now.physicalSize != target.physicalSize ||
              now.devicePixelRatio != target.devicePixelRatio) {
            return;
          }
          owner.reportLocalized(
            () => l10n.target(
              fullPageDesignation(destination.sheet),
              continuationLocation(destination),
              moved
                  ? l10n.mousePointerOnTarget
                  : l10n.drawingFocusPointerMovementUnconfirmed,
            ),
          );
        });
      }
    });
  }

  void followSelectedContinuation() => app.viewport.followContinuation();

  int _recoveryVersion = 0;
  Future<void> _showRecovery() async {
    await showRecoveryDialog(context, workspace);
    if (mounted && workspace.activeOrNull == null) {
      setState(() => _recoveryVersion++);
    }
  }

  Future<void> openProject() => workspace.open();
  Future<void> importPdf() => workspace.open(
    importPdf: true,
    reviewPdf:
        (request) =>
            mounted
                ? showPdfFrameImportDialog(context, request)
                : Future.value(null),
  );
  Future<void> newProject({bool demo = false}) async =>
      workspace.create(demo: demo);

  Future<void> closeAllProjects() async {
    final documents = workspace.documents;
    for (final doc in documents) {
      if (!await _resolveProperties(doc)) return;
    }
    for (final doc in documents.reversed) {
      await _saveAndCloseProject(doc);
      if (!mounted || workspace.documents.contains(doc)) return;
    }
  }

  Future<bool> _resolveProperties(EditorController doc) async {
    for (final draft in doc.pendingProperties.toList()) {
      if (!mounted || !workspace.documents.contains(doc)) return false;
      final project = doc.project;
      final sheet = project.sheetById(draft.sheetId);
      workspace.openSheet(doc, sheet?.id ?? doc.activeSheetId);
      if (sheet != null && draft.current) {
        doc.select({draft.objectId});
        doc.setPanel(SidePanel.properties);
        setState(() => showAssistant = true);
      }
      final choice = await showDialog<bool>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: Text(l10n.unappliedProperties),
              content: Text(
                l10n.closeWithProperties(
                  workspace.projectTitle(doc),
                  sheet == null ? draft.sheetId : fullPageDesignation(sheet),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(l10n.discard),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(l10n.apply),
                ),
              ],
            ),
      );
      if (!mounted || choice == null) return false;
      if (workspace.activeOrNull != doc ||
          !identical(doc.project, project) ||
          !doc.propertyDrafts.contains(draft)) {
        workspace.reportLocalized(() => l10n.staleProperties);
        return false;
      }
      if (!choice) {
        draft.discard();
        doc.select({});
      } else if (!draft.apply()) {
        doc.reportLocalized(draft.error!);
        return false;
      }
    }
    return mounted &&
        workspace.documents.contains(doc) &&
        doc.pendingProperties.isEmpty;
  }

  Future<void> closeProject(EditorController doc) async {
    if (!await _resolveProperties(doc)) return;
    await _saveAndCloseProject(doc);
  }

  Future<void> _saveAndCloseProject(EditorController doc) async {
    if (await workspace.closeDocument(doc) ||
        !mounted ||
        !workspace.documents.contains(doc)) {
      return;
    }
    workspace.openSheet(doc, doc.activeSheetId);
    if (doc.ioBusy) {
      doc.reportLocalized(() => l10n.aFileOperationIsInProgressCloseLabel);
      return;
    }
    if (doc.autosaveError == null) return;
    if (await confirmDiscardAfterSaveError(
      context,
      doc,
      exportCopy: () => workspace.exportProjectCopy(document: doc),
    )) {
      await workspace.closeDocument(doc, discardChanges: true);
    }
  }

  Future<void> renameProject({FrameEditGuard? guard}) async {
    final owner = app, sessionId = app.documentSessionId;
    final name = await editNameDialog(
      context,
      title: l10n.projectName,
      value: owner.project.name,
    );
    if (name != null &&
        mounted &&
        (guard?.check(context) ?? true) &&
        workspace.document(sessionId) == owner) {
      owner.renameProject(name);
    }
  }

  Future<void> renameSheet({FrameEditGuard? guard}) async {
    final owner = app, sessionId = app.documentSessionId;
    final sheet = owner.sheet;
    final name = await editNameDialog(
      context,
      title: l10n.sheetName,
      value: sheet.name,
    );
    if (name != null &&
        mounted &&
        (guard?.check(context) ?? true) &&
        workspace.document(sessionId) == owner &&
        owner.project.sheetById(sheet.id) != null) {
      owner.renameSheet(name, sheetId: sheet.id);
    }
  }

  Future<void> addSheet([SheetType? type, FrameEditGuard? guard]) async {
    final owner = app, sessionId = app.documentSessionId;
    final request = await showNewSheetDialog(
      context,
      initialType: type ?? owner.sheet.type,
      documentLanguage: owner.project.documentLanguage,
    );
    if (request != null &&
        mounted &&
        (guard?.check(context) ?? true) &&
        workspace.document(sessionId) == owner) {
      owner.addSheet(
        type: request.type,
        name: request.name,
        formStarter: request.formStarter,
      );
    }
  }

  void validate() {
    app.validate();
  }

  final _projectPanel = GlobalKey<ProjectPanelState>();

  void _openPanel(ProjectTab tab, [void Function(ProjectPanelState)? action]) {
    final guard = FrameEditGuard(app);
    setState(() => showProject = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !guard.check(context)) return;
      final panel = _projectPanel.currentState;
      if (panel == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.commandWideWindow)));
        return;
      }
      panel.show(tab);
      action?.call(panel);
    });
  }

  void _showProperties() {
    setState(() => showAssistant = true);
    app.setPanel(SidePanel.properties);
  }

  void _toggleProject() => setState(() => showProject = !showProject);

  void commandPalette() => _searchCommands();

  void undoEdit() {
    _continuationNavigationRequest++;
    app.undo();
  }

  void redoEdit() {
    _continuationNavigationRequest++;
    app.redo();
  }

  void editHistory() {
    _continuationNavigationRequest++;
    app.cancelClipboardPreview(notify: true);
    final guard = continuationContext();
    final owner = guard.owner;
    void apply(int count, {required bool redo}) {
      if (!guard.current || owner.showingProposal) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.thisHistoryIsOutOfDateOpen)),
          );
        }
        return;
      }
      _continuationNavigationRequest++;
      if (redo) {
        owner.redoSteps(count, expectedRevision: guard.revision);
      } else {
        owner.undoSteps(count, expectedRevision: guard.revision);
      }
    }

    showEditHistoryDialog(
      context: context,
      undoHistory: owner.undoHistory,
      redoHistory: owner.redoHistory,
      historyLimit: owner.historyLimit,
      shortcuts: keyboardShortcuts.value,
      onUndoSteps: (count) => apply(count, redo: false),
      onRedoSteps: (count) => apply(count, redo: true),
    );
  }

  bool get _editingText =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  bool _nativeTextShortcut(KeyEvent event) {
    var matches = false;
    context.visitAncestorElements((element) {
      final widget = element.widget;
      if (widget is DefaultTextEditingShortcuts) return false;
      if (widget is Shortcuts &&
          widget.shortcuts.keys.any(
            (activator) => activator.accepts(event, HardwareKeyboard.instance),
          )) {
        matches = true;
        return false;
      }
      return true;
    });
    return matches;
  }

  Future<void> multipleCopies() async {
    if (app.selectedIds.isEmpty ||
        app.pastePreview != null ||
        app.ioBusy ||
        app.viewport.hasActiveGesture ||
        app.showingProposal) {
      return;
    }
    final guard = continuationContext();
    final ids = {...app.selectedIds};
    final options = await showMultipleCopies(context);
    if (options == null || !mounted) return;
    if (!guard.current || !setEquals(ids, app.selectedIds)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(Msg.schematicPreviewChanged.render())),
      );
      return;
    }
    guard.owner.duplicateSelection(multiple: options);
  }

  void copySelection({bool cut = false}) {
    final guard = continuationContext();
    guard.owner.copySelectionToClipboard(
      cut: cut,
      isActive: () => guard.current && ModalRoute.isCurrentOf(context) != false,
    );
  }

  void pasteSelection({bool inPlace = false, bool asBlock = false}) {
    app.viewport.focus();
    final guard = continuationContext();
    guard.owner.beginClipboardPaste(
      resolveCables:
          (fragment) =>
              chooseCableTargets(context, fragment, guard.owner.project),
      resolveProperties: (transfer) => mapProperties(context, transfer),
      inPlace: inPlace,
      asBlock: asBlock,
      isActive:
          () =>
              guard.current &&
              ModalRoute.isCurrentOf(context) != false &&
              !_editingText,
    );
  }

  static const _globalCommands = {
    EditorCommand.commandPalette,
    EditorCommand.openProject,
    EditorCommand.exportProjectCopy,
    EditorCommand.focusAssistant,
  };

  bool _isAncestorScope(FocusNode node) =>
      node is FocusScopeNode && _workspaceFocus.ancestors.contains(node);

  KeyEventResult _onScopeKey(KeyEvent event) {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || !_isAncestorScope(focus)) {
      return KeyEventResult.ignored;
    }
    return _onKey(focus, event);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final shortcuts = keyboardShortcuts.value;
    final binding = shortcuts.commandFor(event);
    final reverse = binding == null && shortcuts.reverseRotation(event);
    final command = reverse ? EditorCommand.rotate : binding;
    if (node != _workspaceFocus && !_globalCommands.contains(command)) {
      return KeyEventResult.ignored;
    }
    if (command != EditorCommand.followContinuation) {
      _continuationNavigationRequest++;
    }
    if (command == null || ModalRoute.isCurrentOf(context) == false) {
      return KeyEventResult.ignored;
    }
    if (workspace.activeOrNull?.readOnly == true &&
        command != EditorCommand.commandPalette &&
        command != EditorCommand.openProject) {
      return KeyEventResult.ignored;
    }
    if (workspace.activeTab == null &&
        command != EditorCommand.openProject &&
        command != EditorCommand.commandPalette &&
        !(workspace.activeOrNull != null &&
            command == EditorCommand.exportProjectCopy)) {
      return KeyEventResult.ignored;
    }
    if (_editingText) {
      final keyboard = HardwareKeyboard.instance;
      // Native text editing keeps its standard chords even after remapping.
      if (!command.allowWhileEditingText ||
          !(keyboard.isControlPressed || keyboard.isMetaPressed) ||
          _nativeTextShortcut(event)) {
        return KeyEventResult.ignored;
      }
    }
    switch (command) {
      case EditorCommand.exportProjectCopy:
        workspace.exportProjectCopy();
      case EditorCommand.openProject:
        openProject();
      case EditorCommand.commandPalette:
        commandPalette();
      case EditorCommand.focusAssistant:
        focusAssistant();
      case EditorCommand.editProperties:
        editSelectedDevice();
      case EditorCommand.keyboardCursor:
        app.viewport.toggleKeyboardCursor();
      case EditorCommand.coordinateEntry:
        app.viewport.enterCoordinates();
      case EditorCommand.pickBasePoint:
        app.viewport.pickBasePoint();
      case EditorCommand.chooseOverlap:
        app.viewport.chooseOverlap();
      case EditorCommand.cut:
      case EditorCommand.copy:
      case EditorCommand.pasteInPlace:
      case EditorCommand.paste:
        if (app.mode != CanvasMode.select ||
            app.viewport.hasActiveGesture ||
            app.ioBusy) {
          return KeyEventResult.ignored;
        }
        if (command == EditorCommand.cut || command == EditorCommand.copy) {
          copySelection(cut: command == EditorCommand.cut);
        } else {
          pasteSelection(inPlace: command == EditorCommand.pasteInPlace);
        }
      case EditorCommand.multipleCopies:
        multipleCopies();
      case EditorCommand.undo:
        undoEdit();
      case EditorCommand.redo:
        redoEdit();
      case EditorCommand.duplicate:
        app.duplicateSelection();
      case EditorCommand.selectAll:
        app.selectAll();
      case EditorCommand.cancelTool:
        app.cancelTool();
      case EditorCommand.temporaryPan:
        return KeyEventResult.ignored;
      default:
        if (app.viewport.hasActiveGesture || app.ioBusy) {
          return KeyEventResult.ignored;
        }
        switch (command) {
          case EditorCommand.selectTool:
            app.setMode(CanvasMode.select);
          case EditorCommand.lineTool:
            app.setMode(CanvasMode.drawLine);
          case EditorCommand.rectangleTool:
            app.setMode(CanvasMode.drawRectangle);
          case EditorCommand.textTool:
            app.setMode(CanvasMode.drawText);
          case EditorCommand.wireTool:
            app.setMode(CanvasMode.wire);
          case EditorCommand.panTool:
            app.setMode(CanvasMode.pan);
          case EditorCommand.followContinuation:
            followSelectedContinuation();
          case EditorCommand.fitSheet:
            app.viewport.fit();
          case EditorCommand.rotate:
            app.rotateSelection(reverse: reverse);
          case EditorCommand.mirror:
            app.mirrorSelection();
          case EditorCommand.deleteSelection:
            app.deleteSelection(review: reviewDrawingChanges(context, app));
          case EditorCommand.previousSheet:
            workspace.navigateSheet(-1);
          case EditorCommand.nextSheet:
            workspace.navigateSheet(1);
          default:
            return KeyEventResult.ignored;
        }
    }
    return KeyEventResult.handled;
  }

  String actionLabel(String label, EditorCommand command) {
    final shortcut = keyboardShortcuts.value.labelFor(command);
    return shortcut.isEmpty ? label : '$label · $shortcut';
  }

  @override
  Widget build(BuildContext context) {
    final c = EcadColors.of(context);
    return PrimaryScrollController.none(
      child:
          localWorkspace == null
              ? _buildWorkspace(c)
              : ListenableBuilder(
                listenable: workspace,
                builder: (_, _) => _buildWorkspace(c),
              ),
    );
  }

  void _restoreDrawingFocus() {
    if (ModalRoute.isCurrentOf(context) == false) {
      _focusedNavigation = null;
      return;
    }
    final navigation = workspace.navigationGeneration;
    if (_focusedNavigation == navigation) return;
    _focusedNavigation = navigation;
    // The new sheet's canvas attaches during this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          workspace.navigationGeneration != navigation ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      final focus = FocusManager.instance.primaryFocus;
      if (focus != null &&
          focus != _workspaceFocus &&
          !_isAncestorScope(focus)) {
        return;
      }
      workspace.activeOrNull?.viewport.focus(fallback: _workspaceFocus);
    });
  }

  Widget _buildWorkspace(EcadColors c) {
    _restoreDrawingFocus();
    if (workspace.activeOrNull == null) {
      return Focus(
        focusNode: _workspaceFocus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                _projectBar(c),
                Expanded(
                  child: WorkspaceStart(
                    key: ValueKey(_recoveryVersion),
                    workspace: workspace,
                    onNew: newProject,
                    onOpen: openProject,
                    onRecovery: _showRecovery,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final canvasOwner = app;
    final canvasGeneration = canvasOwner.documentGeneration;
    final canvasSheetId = canvasOwner.sheet.id;
    final canvasRevision = canvasOwner.project.revision;
    final navigationGeneration = workspace.navigationGeneration;

    bool canvasContextCurrent() =>
        mounted &&
        workspace.activeOrNull == canvasOwner &&
        workspace.navigationGeneration == navigationGeneration &&
        canvasOwner.isDocumentCurrent(canvasGeneration) &&
        canvasOwner.project.revision == canvasRevision &&
        canvasOwner.activeSheetId == canvasSheetId;

    canvasOwner.reviewNumbers = (review) async {
      if (!canvasContextCurrent()) return null;
      final guard = FrameEditGuard(canvasOwner);
      final approval = await reviewWireNumbers(context, review);
      if (approval == null || !mounted || !guard.check(context)) return null;
      return approval;
    };

    void followDevice(String sourceId, DeviceOccurrence target) {
      if (!canvasContextCurrent()) return;
      final source = canvasOwner.project
          .sheetById(canvasSheetId)
          ?.deviceById(sourceId);
      final destination = canvasOwner.project
          .sheetById(target.sheet.id)
          ?.deviceById(target.device.id);
      if (source == null ||
          destination == null ||
          source.id == destination.id ||
          source.componentId != destination.componentId) {
        return;
      }
      canvasOwner.navigateToDevice(target.sheet.id, target.device.id);
    }

    return Listener(
      onPointerDown: (_) => _continuationNavigationRequest++,
      child: Focus(
        focusNode: _workspaceFocus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          body: SafeArea(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final compact = bounds.maxWidth < 1120;
                return ValueListenableBuilder(
                  valueListenable: _resizingPanels,
                  child: Column(
                    children: [
                      _commandBar(c, bounds.maxWidth),
                      Expanded(
                        child: WorkspacePanels(
                          onResizeActiveChanged: (active) {
                            if (mounted) _resizingPanels.value = active;
                          },
                          showProject: showProject,
                          showInspector:
                              showAssistant &&
                              !app.readOnly &&
                              workspace.activeTab != null,
                          project: ProjectPanel(
                            key: _projectPanel,
                            controller: app,
                            workspace: workspace,
                            onCloseProject: closeProject,
                            onRenameSheet: renameSheet,
                            onAddSheet: addSheet,
                            shortcuts: keyboardShortcuts.value,
                          ),
                          editor: Column(
                            children: [
                              Expanded(
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child:
                                          workspace.activeTab == null
                                              ? _emptyCanvas(canvasOwner)
                                              : app.readOnly
                                              ? Center(
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      l10n.missingSymbolsReadOnly,
                                                    ),
                                                    TextButton(
                                                      onPressed: app.validate,
                                                      child: Text(
                                                        l10n.validateProject,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              )
                                              : app.sheet.type ==
                                                  SheetType.billOfMaterials
                                              ? ReportView(
                                                key: ValueKey(
                                                  SheetTab(
                                                    app.documentSessionId,
                                                    app.sheet.id,
                                                  ),
                                                ),
                                                app: app,
                                                showControls: false,
                                                isNavigationCurrent:
                                                    canvasContextCurrent,
                                              )
                                              : app.sheet.type ==
                                                      SheetType.cabinetLayout &&
                                                  (app.sheet.mountingView !=
                                                          null ||
                                                      app
                                                          .sheet
                                                          .graphics
                                                          .isEmpty)
                                              ? MountingCanvas(
                                                key: ValueKey(
                                                  SheetTab(
                                                    app.documentSessionId,
                                                    app.sheet.id,
                                                  ),
                                                ),
                                                app: app,
                                                showControls: false,
                                                isNavigationCurrent:
                                                    canvasContextCurrent,
                                                cursorSettings:
                                                    drawingCursor.value,
                                              )
                                              : DrawingCursorRegion(
                                                viewport:
                                                    app
                                                        .viewport
                                                        .transformChanges,
                                                workingPoint:
                                                    app.viewport.workingPoint,
                                                settings: drawingCursor.value,
                                                backgroundColor:
                                                    c.canvasPalette.background,
                                                resetKey: (
                                                  app.documentSessionId,
                                                  app.sheet.id,
                                                  app.mode,
                                                ),
                                                child: SchematicCanvas(
                                                  key: ValueKey(
                                                    SheetTab(
                                                      app.documentSessionId,
                                                      app.sheet.id,
                                                    ),
                                                  ),
                                                  documentIdentity: app,
                                                  project: app.displayProject,
                                                  sheet: app.displaySheet,
                                                  readOnly:
                                                      app.showingProposal ||
                                                      app.sheet.locked ||
                                                      app.sheet.document !=
                                                          null,
                                                  selectedIds: app.selectedIds,
                                                  mode: app.mode,
                                                  cornerOrientation:
                                                      app.cornerOrientation,
                                                  onPlaceCorner:
                                                      (p) => app.placeCorner(
                                                        p,
                                                        exact: true,
                                                      ),
                                                  junctionKind:
                                                      app.junctionKind,
                                                  junctionId: app.junctionId,
                                                  alignJunction:
                                                      app.alignJunction,
                                                  onPreviewJunction:
                                                      app.prepareJunction,
                                                  onPlaceJunction:
                                                      app.confirmJunction,
                                                  showGrid: app.showGrid,
                                                  palette: c.canvasPalette,
                                                  controller: app.viewport,
                                                  shortcuts:
                                                      keyboardShortcuts.value,
                                                  onSelectionChanged: (ids) {
                                                    if (!app.showingProposal) {
                                                      app.select(ids);
                                                      if (ids.isNotEmpty) {
                                                        app.setPanel(
                                                          SidePanel.properties,
                                                        );
                                                      }
                                                    }
                                                  },
                                                  onMoveDevices:
                                                      app.moveDevices,
                                                  onMoveSelection:
                                                      app.moveSelection,
                                                  onCreateGraphic:
                                                      _createGraphic,
                                                  onUpdateGraphic:
                                                      (original, changed) =>
                                                          app.updateGraphic(
                                                            changed,
                                                            original: original,
                                                          ),
                                                  onPlaceDevice:
                                                      (kind, p) =>
                                                          app.placeDevice(
                                                            kind,
                                                            p,
                                                            exact: true,
                                                          ),
                                                  onPlacementError:
                                                      app.reportLocalized,
                                                  placingDevice:
                                                      app.placingDevice,
                                                  onMoveIntoWire:
                                                      app.confirmWireMove,
                                                  onMirror: app.mirrorSelection,
                                                  onRestack:
                                                      app.restackSelection,
                                                  onEditLabel:
                                                      (
                                                        command,
                                                      ) => app.executeEdit(
                                                        [command],
                                                        () => l10n.labelChanged,
                                                      ),
                                                  onConnect: app.connect,
                                                  onDeleteWire: app.deleteWire,
                                                  onEditWire: app.editWire,
                                                  onMakeWireManual:
                                                      app.makeWireManual,
                                                  onEditDevice:
                                                      (id) =>
                                                          showDeviceProperties(
                                                            context,
                                                            app,
                                                            id,
                                                          ),
                                                  onEditDrawingObject:
                                                      editDrawingObject,
                                                  onFollowDevice:
                                                      app.showingProposal
                                                          ? null
                                                          : followDevice,
                                                  onEditContinuation:
                                                      editContinuationMarker,
                                                  onFollowContinuation: (
                                                    id,
                                                    target,
                                                  ) {
                                                    if (canvasContextCurrent()) {
                                                      followContinuation(
                                                        id,
                                                        target: target,
                                                      );
                                                    }
                                                  },
                                                  onPlaceContinuation:
                                                      placeContinuation,
                                                  pastePreview:
                                                      app.pastePreview,
                                                  onPlacePaste:
                                                      app.placeClipboard,
                                                ),
                                              ),
                                    ),
                                    if (workspace.activeTab != null &&
                                        app.sheet.locked)
                                      Positioned(
                                        top: 10,
                                        left: 10,
                                        right: 10,
                                        child: Align(
                                          alignment: Alignment.topLeft,
                                          child: _lockBadge(canvasOwner, c),
                                        ),
                                      ),
                                    if (workspace.activeTab != null &&
                                        app.showingProposal)
                                      Positioned(
                                        right: 16,
                                        top: 16,
                                        child: Container(
                                          padding: const EdgeInsets.fromLTRB(
                                            10,
                                            3,
                                            3,
                                            3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.accent,
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.visibility_outlined,
                                                color: c.onAccent,
                                                size: 14,
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                l10n.proposalPreview,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  letterSpacing: 0.6,
                                                  color: c.onAccent,
                                                ),
                                              ),
                                              const SizedBox(width: 5),
                                              IconButton(
                                                onPressed:
                                                    app.toggleProposalPreview,
                                                tooltip:
                                                    l10n.showOriginalSchematic,
                                                icon: Icon(
                                                  Icons.close,
                                                  color: c.onAccent,
                                                  size: 15,
                                                ),
                                                constraints:
                                                    const BoxConstraints.tightFor(
                                                      width: 28,
                                                      height: 26,
                                                    ),
                                                padding: EdgeInsets.zero,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    if (workspace.activeTab != null &&
                                        (app.mode == CanvasMode.corner ||
                                            app.mode == CanvasMode.place ||
                                            app.mode == CanvasMode.wire ||
                                            app.mode.multiplePoints))
                                      Positioned(
                                        left: 16,
                                        bottom: 16,
                                        child: Container(
                                          constraints: const BoxConstraints(
                                            maxWidth: 250,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: c.accent,
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Text(
                                            _toolHint,
                                            key: const ValueKey(
                                              'active-tool-hint',
                                            ),
                                            style: TextStyle(
                                              color: c.onAccent,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (app.diagnosticsVisible)
                                FindingsPanel(
                                  key: ValueKey(app.documentSessionId),
                                  app: app,
                                  workspace: workspace,
                                ),
                            ],
                          ),
                          inspector: Material(
                            color: c.panel,
                            child: Column(
                              children: [
                                if (workspace.multipleProjects)
                                  ProjectHeading(workspace),
                                Container(
                                  decoration: BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(color: c.border),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      PanelTab(
                                        label: l10n.assistant,
                                        icon: Icons.auto_awesome_outlined,
                                        selected:
                                            app.sidePanel ==
                                            SidePanel.assistant,
                                        onTap:
                                            () => app.setPanel(
                                              SidePanel.assistant,
                                            ),
                                      ),
                                      PanelTab(
                                        label: l10n.properties,
                                        icon: Icons.tune,
                                        selected:
                                            app.sidePanel ==
                                            SidePanel.properties,
                                        count: app.selectedIds.length,
                                        onTap:
                                            () => app.setPanel(
                                              SidePanel.properties,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: IndexedStack(
                                    index: app.sidePanel.index,
                                    children: [
                                      AssistantPanel(
                                        key: ValueKey(app.documentSessionId),
                                        controller: app,
                                        onSettings:
                                            () => showAiSettings(context, app),
                                        inputFocus: promptFocus,
                                      ),
                                      PropertiesPanel(
                                        controller: app,
                                        shortcuts: keyboardShortcuts.value,
                                        onEditContinuation:
                                            editContinuationMarker,
                                        onAddContinuation: startContinuation,
                                        onAddContinuationPeer:
                                            placeContinuationPeer,
                                        onFollowContinuation:
                                            (id, target) => followContinuation(
                                              id,
                                              target: target,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      RepaintBoundary(
                        child: _statusBar(
                          c,
                          compact ||
                              MediaQuery.textScalerOf(context).scale(12) > 18,
                        ),
                      ),
                    ],
                  ),
                  builder:
                      (context, active, child) => Stack(
                        fit: StackFit.expand,
                        children: [
                          child!,
                          if (active)
                            const Positioned.fill(
                              child: MouseRegion(
                                cursor: SystemMouseCursors.resizeLeftRight,
                                child: ColoredBox(color: Colors.transparent),
                              ),
                            ),
                        ],
                      ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyCanvas(EditorController doc) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.openASheetFromTheProjectTree, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => workspace.openSheet(doc, doc.activeSheetId),
            icon: const Icon(Icons.description_outlined),
            label: Text(
              '${l10n.openSheet} ${fullPageDesignation(doc.sheet)} · ${doc.sheet.name}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _lockBadge(EditorController doc, EcadColors c) {
    final sheet = doc.sheet;
    return Material(
      color: c.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: c.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Wrap(
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            const Icon(Icons.lock_outline, size: 16),
            Text(
              l10n.sheetIsLocked,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (!doc.readOnly && !doc.showingProposal)
              TextButton(
                onPressed: () {
                  if (doc.project.sheetById(sheet.id)?.locked == true) {
                    doc.toggleSheetLock(sheet.id);
                  }
                },
                child: Text(l10n.unlock),
              ),
          ],
        ),
      ),
    );
  }

  Widget _projectBar(EcadColors c) => Container(
    height: interfaceRowHeight(context),
    decoration: BoxDecoration(
      color: c.panel,
      border: Border(bottom: BorderSide(color: c.border)),
    ),
    child: Row(
      children: [
        const SizedBox(width: 4),
        _fileMenu(),
        Expanded(
          child: DesktopWindow.dragArea(
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                workspace.activeOrNull == null
                    ? l10n.noOpenProject
                    : workspace.projectTitle(app),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
        if (workspace.activeOrNull != null) ...[
          if (!app.readOnly)
            _barButton(Icons.add, l10n.addSheetLabel, addSheet),
          _barButton(
            Icons.vertical_split_outlined,
            l10n.showProjectAndLibrary,
            () => setState(() => showProject = !showProject),
            selected: showProject,
          ),
        ],
        _settingsMenu(),
        const DesktopWindowControls(),
      ],
    ),
  );

  Widget _commandBar(EcadColors c, double width) {
    if (workspace.activeTab == null) {
      _lastVisibleTab = null;
      return _projectBar(c);
    }
    final mounting =
        app.sheet.type == SheetType.cabinetLayout &&
        (app.sheet.mountingView != null || app.sheet.graphics.isEmpty);
    final report = app.sheet.type == SheetType.billOfMaterials;
    if (_lastMode != app.mode) {
      _lastMode = app.mode;
      toolGroup = switch (app.mode) {
        final mode when mode.isDrawing => _ToolGroup.drawing,
        CanvasMode.wire ||
        CanvasMode.continuation ||
        CanvasMode.corner ||
        CanvasMode.place => _ToolGroup.electrical,
        _ => toolGroup,
      };
    }
    if (_lastVisibleTab != workspace.activeTab) {
      _lastVisibleTab = workspace.activeTab;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final tabContext = _activeTabKey.currentContext;
        if (mounted && tabContext != null) {
          for (final policy in [
            ScrollPositionAlignmentPolicy.keepVisibleAtStart,
            ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ]) {
            Scrollable.ensureVisible(tabContext, alignmentPolicy: policy);
          }
        }
      });
    }
    if (app.readOnly) {
      return SizedBox(
        height: interfaceRowHeight(context),
        child: Row(
          children: [
            _fileMenu(),
            Expanded(child: _sheetTabs(c)),
            _settingsMenu(),
            const DesktopWindowControls(),
          ],
        ),
      );
    }
    return Container(
      key: const ValueKey('workspace-command-bar'),
      height: interfaceRowHeight(context),
      decoration: BoxDecoration(
        color: c.panel,
        border: Border(bottom: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          const SizedBox(width: 4),
          _fileMenu(),
          if (width >= 680) ...[
            _barButton(
              Icons.undo,
              '${actionLabel(l10n.undo, EditorCommand.undo)}${app.undoLabel == null ? '' : '\n${app.undoLabel}'}',
              app.canUndo ? undoEdit : null,
            ),
            _barButton(
              Icons.redo,
              '${actionLabel(l10n.redo, EditorCommand.redo)}${app.redoLabel == null ? '' : '\n${app.redoLabel}'}',
              app.canRedo ? redoEdit : null,
            ),
            _barButton(Icons.history, l10n.editHistory, editHistory),
          ],
          _toolbarDivider(c),
          _tool(
            Icons.near_me_outlined,
            l10n.labelSelect,
            EditorCommand.selectTool,
            CanvasMode.select,
          ),
          if (width >= 680)
            _tool(
              Icons.pan_tool_outlined,
              l10n.pan,
              EditorCommand.panTool,
              CanvasMode.pan,
            ),
          if (mounting) ...[
            _barButton(
              Icons.view_quilt_outlined,
              l10n.viewAndScale,
              () => editMountingView(context, app),
            ),
            if (app.activeLayout != null)
              _barButton(
                Icons.straighten,
                l10n.cabinetSetup,
                () => showCabinetSetup(context, app),
              ),
            if (app.activeLayout != null)
              _barButton(
                Icons.architecture,
                l10n.cabinetMechanics,
                () => showCabinetMechanics(context, app),
              ),
            _barButton(
              Icons.add_box_outlined,
              l10n.placeComponent,
              () => showMountPlacementDialog(context, app),
            ),
          ] else if (app.sheet.harnessId case final id?)
            _barButton(
              Icons.hub_outlined,
              Msg.harness.render(),
              () => showHarnessEditor(
                context,
                app,
                previous: app.project.harnessById(id),
              ),
            )
          else if (report)
            _barButton(
              Icons.table_chart_outlined,
              l10n.reportProperties,
              () => editSheetSettings(context, app),
            )
          else ...[
            _toolGroupMenu(
              showLabel:
                  width >= 1280 ||
                  (width >= 900 &&
                      !DesktopWindow.enabled &&
                      MediaQuery.textScalerOf(context).scale(13) <= 20),
            ),
            if (width >= (DesktopWindow.enabled ? 1240 : 1120))
              ..._groupTools(),
          ],
          _toolbarDivider(c),
          Expanded(child: _sheetTabs(c)),
          if (DesktopWindow.enabled)
            DesktopWindow.dragArea(const SizedBox(width: 24, height: 40)),
          _barButton(
            Icons.content_paste,
            actionLabel(l10n.pasteFromClipboardLabel, EditorCommand.paste),
            pasteSelection,
          ),
          _barButton(
            Icons.vertical_split_outlined,
            l10n.showProjectAndLibrary,
            _toggleProject,
            selected: showProject,
          ),
          _barButton(
            Icons.tune,
            l10n.showProperties,
            _showProperties,
            selected: showAssistant && app.sidePanel == SidePanel.properties,
          ),
          _barButton(Icons.auto_awesome_outlined, l10n.showAssistant, () {
            if (showAssistant && app.sidePanel == SidePanel.assistant) {
              setState(() => showAssistant = false);
            } else {
              _showAssistant();
            }
          }, selected: showAssistant && app.sidePanel == SidePanel.assistant),
          _settingsMenu(),
          if (width >= 680)
            _barButton(
              Icons.help_outline,
              l10n.controlsAndKeyboardShortcuts,
              () => showHelpDialog(context, shortcuts: keyboardShortcuts.value),
            ),
          const DesktopWindowControls(),
          const SizedBox(width: 4),
        ],
      ),
    );
  }

  void _fileAction(String value) {
    switch (value) {
      case 'new':
        newProject();
      case 'fromTemplate':
        projectTemplatesDialog(context, workspace);
      case 'saveTemplate':
        saveTemplateDialog(context, app);
      case 'demo':
        newProject(demo: true);
      case 'open':
        openProject();
      case 'recovery':
        _showRecovery();
      case 'importPdf':
        importPdf();
      case 'useLocal':
        app.continueLocally();
      case 'copyProject':
        workspace.exportProjectCopy();
      case 'rename':
        renameProject();
      case 'close':
        closeProject(app);
      case 'closeAll':
        closeAllProjects();
      case 'pdf':
        showExportDialog(context, app, pdf: true);
      case 'svg':
        showExportDialog(context, app, pdf: false);
      case 'csv':
        app.exportReportCsv();
      case 'validate':
        validate();
      case 'commands':
        commandPalette();
    }
  }

  Widget _fileMenu() => ProjectMenuButton<String>(
    controller: workspace.activeOrNull,
    workspace: workspace,
    tooltip: l10n.file,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 280),
    offset: const Offset(0, 40),
    onSelected: _fileAction,
    itemBuilder:
        (_) => [
          if (workspace.activeOrNull != null) ...[
            PopupMenuItem<String>(
              enabled: false,
              child: Tooltip(
                message: app.fileName ?? l10n.projectOnThisDevice,
                child: Text(
                  workspace.projectTitle(app),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const PopupMenuDivider(),
          ],
          PopupMenuItem(value: 'new', child: Text(l10n.newProject)),
          PopupMenuItem(
            value: 'fromTemplate',
            child: Text(l10n.projectTemplates),
          ),
          PopupMenuItem(
            value: 'open',
            enabled: workspace.activeOrNull?.ioBusy != true,
            child: Text(
              actionLabel(l10n.openProjectLabel, EditorCommand.openProject),
            ),
          ),
          PopupMenuItem(value: 'recovery', child: Text(l10n.localProjects)),
          PopupMenuItem(
            value: 'importPdf',
            enabled: workspace.activeOrNull?.ioBusy != true,
            child: Text(l10n.importPdfAsGraphics),
          ),
          if (workspace.activeOrNull != null) ...[
            PopupMenuItem(
              value: 'copyProject',
              enabled: !app.ioBusy && !app.readOnly,
              child: Text(
                actionLabel(
                  l10n.createProjectCopy,
                  EditorCommand.exportProjectCopy,
                ),
              ),
            ),
            if (app.canContinueLocally)
              PopupMenuItem(
                value: 'useLocal',
                child: Text(l10n.continueWithLocalProject),
              ),
            PopupMenuItem(
              value: 'saveTemplate',
              enabled: !app.ioBusy && !app.showingProposal && !app.readOnly,
              child: Text(l10n.saveProjectTemplate),
            ),
            if (!app.readOnly)
              PopupMenuItem(value: 'rename', child: Text(l10n.renameProject)),
            PopupMenuItem(value: 'close', child: Text(l10n.closeActiveProject)),
            if (workspace.multipleProjects)
              PopupMenuItem(
                value: 'closeAll',
                child: Text(l10n.closeAllProjects),
              ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'pdf',
              enabled: !app.ioBusy && !app.readOnly,
              child: Text(l10n.exportPdfLabel),
            ),
            PopupMenuItem(
              value: 'svg',
              enabled: !app.ioBusy && !app.readOnly,
              child: Text(l10n.exportSvgLabel),
            ),
            PopupMenuItem(
              value: 'csv',
              enabled: workspace.activeTab != null && app.canExportReport,
              child: Text(l10n.exportReportCsv),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(value: 'validate', child: Text(l10n.validateProject)),
            if (!app.readOnly && workspace.activeTab != null)
              PopupMenuItem(
                value: 'commands',
                child: Text(
                  actionLabel(l10n.commandsLabel, EditorCommand.commandPalette),
                ),
              ),
          ],
          PopupMenuItem(value: 'demo', child: Text(l10n.openExampleProject)),
        ],
    child: const SizedBox(
      width: 32,
      height: 36,
      child: Center(child: BrandMark(size: 21)),
    ),
  );

  static final _shapeTools = CanvasMode.values.where(
    (m) =>
        m.shape != null &&
        m != CanvasMode.drawLine &&
        m != CanvasMode.drawRectangle,
  );

  List<PopupMenuEntry<Object>> _junctionMenu() => [
    for (final orientation in CornerOrientation.values)
      PopupMenuItem(
        value: orientation,
        child: Text(l10n.connectionCorner(orientation.glyph)),
      ),
    PopupMenuItem(value: JunctionKind.tee, child: Text(l10n.teeJunction)),
    PopupMenuItem(value: JunctionKind.cross, child: Text(l10n.conductingCross)),
    const PopupMenuDivider(),
    PopupMenuItem(value: 'crossingStyle', child: Text(l10n.crossingStyle)),
  ];

  Future<void> _selectJunction(Object value) async {
    if (value is CornerOrientation) {
      app.setCornerTool(value);
    } else if (value is JunctionKind) {
      app.setJunctionTool(value);
    } else if (value == 'crossingStyle') {
      final guard = continuationContext();
      final edited = await showCrossingStyle(context, guard.owner.sheet);
      if (edited == null || !mounted) return;
      if (!guard.current) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(Msg.schematicPreviewChanged.render())),
        );
        return;
      }
      guard.owner.executeEdit(
        [UpdateSheet(edited)],
        () => l10n.crossingStyle,
        expectedRevision: guard.revision,
      );
    }
  }

  void _toolAction(Object value) {
    if (value is _ToolGroup) {
      setState(() => toolGroup = value);
    } else if (value is SelectionArrangement) {
      app.arrangeSelection(value);
    } else if (value is CanvasMode) {
      app.setMode(value);
    } else if (value is CornerOrientation ||
        value is JunctionKind ||
        value == 'crossingStyle') {
      _selectJunction(value);
    } else {
      switch (value) {
        case 'layers':
          showDrawingLayers(context, app);
        case 'terminal':
          chooseTerminalTool(context, app);
        case 'continuation':
          startContinuation();
        case 'follow':
          followSelectedContinuation();
        case 'rotate':
          app.rotateSelection();
        case 'mirror':
          app.mirrorSelection();
        case 'duplicate':
          app.duplicateSelection();
        case 'cut':
          copySelection(cut: true);
        case 'pasteInPlace':
          pasteSelection(inPlace: true);
        case 'pasteIndependentBlock':
          pasteSelection(asBlock: true);
        case 'multipleCopies':
          multipleCopies();
        case 'copy':
          copySelection();
        case 'paste':
          pasteSelection();
        case 'delete':
          app.deleteSelection(review: reviewDrawingChanges(context, app));
        case 'edit':
          editSelectedDevice();
        case 'history':
          editHistory();
      }
    }
  }

  Widget _toolGroupMenu({bool showLabel = true}) => ProjectMenuButton<Object>(
    controller: workspace.activeOrNull,
    workspace: workspace,
    tooltip: l10n.toolGroup,
    padding: EdgeInsets.zero,
    offset: const Offset(0, 36),
    onSelected: _toolAction,
    itemBuilder:
        (_) => [
          for (final group in _ToolGroup.values)
            CheckedPopupMenuItem(
              value: group,
              checked: toolGroup == group,
              child: Text(group.label),
            ),
          const PopupMenuDivider(),
          if (toolGroup == _ToolGroup.electrical) ...[
            PopupMenuItem(
              value: CanvasMode.wire,
              child: Text(actionLabel(l10n.wire, EditorCommand.wireTool)),
            ),
            PopupMenuItem(
              value: 'continuation',
              enabled: electricalSheet(app.sheet),
              child: Text(l10n.insertContinuation),
            ),
            PopupMenuItem(value: 'follow', child: Text(l10n.goToCounterpart)),
            PopupMenuItem(
              value: 'terminal',
              child: Text(l10n.terminal14Directions),
            ),
            ..._junctionMenu(),
          ],
          if (toolGroup == _ToolGroup.drawing) ...[
            PopupMenuItem(value: 'layers', child: Text(l10n.drawingLayers)),
            for (final m in _shapeTools)
              PopupMenuItem(value: m, child: Text(m.drawingLabel)),
            PopupMenuItem(
              value: CanvasMode.drawLine,
              child: Text(actionLabel(l10n.line, EditorCommand.lineTool)),
            ),
            PopupMenuItem(
              value: CanvasMode.drawRectangle,
              child: Text(
                actionLabel(l10n.rectangle, EditorCommand.rectangleTool),
              ),
            ),
            PopupMenuItem(
              value: CanvasMode.drawText,
              child: Text(actionLabel(l10n.textTool, EditorCommand.textTool)),
            ),
          ],
          if (toolGroup == _ToolGroup.editing) ...[
            PopupMenuItem(
              value: 'rotate',
              enabled: app.canRotate,
              child: Text(
                actionLabel(l10n.rotateSelection, EditorCommand.rotate),
              ),
            ),
            PopupMenuItem(
              value: 'mirror',
              enabled: app.canMirror,
              child: Text(
                actionLabel(l10n.mirrorSymbols, EditorCommand.mirror),
              ),
            ),
            PopupMenuItem(
              value: 'duplicate',
              enabled: app.selectedIds.isNotEmpty,
              child: Text(
                actionLabel(l10n.duplicateSelection, EditorCommand.duplicate),
              ),
            ),
            PopupMenuItem(
              value: 'multipleCopies',
              enabled: app.selectedIds.isNotEmpty,
              child: Text(
                actionLabel(l10n.multipleCopies, EditorCommand.multipleCopies),
              ),
            ),
            PopupMenuItem(
              value: 'cut',
              enabled:
                  app.selectedIds.isNotEmpty && app.sheet.mountingView == null,
              child: Text(actionLabel(l10n.cutSelection, EditorCommand.cut)),
            ),
            PopupMenuItem(
              value: 'copy',
              enabled:
                  app.selectedIds.isNotEmpty || app.sheet.mountingView != null,
              child: Text(actionLabel(l10n.copySelection, EditorCommand.copy)),
            ),
            PopupMenuItem(
              value: 'paste',
              child: Text(
                actionLabel(l10n.pasteFromClipboardLabel, EditorCommand.paste),
              ),
            ),
            PopupMenuItem(
              value: 'pasteInPlace',
              child: Text(
                actionLabel(l10n.pasteInPlace, EditorCommand.pasteInPlace),
              ),
            ),
            PopupMenuItem(
              value: 'pasteIndependentBlock',
              child: Text(l10n.pasteIndependentBlock),
            ),
            PopupMenuItem(
              value: 'delete',
              enabled: app.selectedIds.isNotEmpty,
              child: Text(
                actionLabel(
                  l10n.deleteSelection,
                  EditorCommand.deleteSelection,
                ),
              ),
            ),
            PopupMenuItem(
              value: 'edit',
              enabled: _canEditSelection,
              child: Text(
                actionLabel(
                  l10n.editSelectedObject,
                  EditorCommand.editProperties,
                ),
              ),
            ),
            PopupMenuItem(value: 'history', child: Text(l10n.editHistory)),
            if (app.mode == CanvasMode.select && app.selectedIds.length >= 2)
              ..._arrangementMenu(app.movableCount),
          ],
        ],
    child: Container(
      constraints: const BoxConstraints(minHeight: 30),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(toolGroup.icon, size: 15),
          if (showLabel) ...[
            const SizedBox(width: 5),
            Text(toolGroup.label, style: const TextStyle(fontSize: 13)),
          ],
          const SizedBox(width: 3),
          const Icon(Icons.expand_more, size: 14),
        ],
      ),
    ),
  );

  List<PopupMenuEntry<Object>> _arrangementMenu(int count) => [
    if (count >= 2) ...[
      const PopupMenuDivider(),
      for (final action in SelectionArrangement.values)
        PopupMenuItem(
          value: action,
          enabled: !action.distribute || count >= 3,
          child: Text(action.label),
        ),
    ],
  ];

  bool get _canEditSelection =>
      !app.showingProposal &&
      (app.selectedDevices.length == 1 ||
          app.selectedPlacements.length == 1 ||
          (app.selectedIds.length == 1 &&
              (app.selectedMarkers.length == 1 ||
                  app.selectedGraphics.length == 1 ||
                  app.sheet.corners.any(
                    (c) => app.selectedIds.contains(c.id),
                  ))));

  List<Widget> _groupTools() => switch (toolGroup) {
    _ToolGroup.electrical => [
      _tool(
        Icons.polyline_outlined,
        l10n.wire,
        EditorCommand.wireTool,
        CanvasMode.wire,
      ),
      _barButton(
        Icons.arrow_forward,
        l10n.insertContinuation,
        electricalSheet(app.sheet) ? startContinuation : null,
        selected: app.mode == CanvasMode.continuation,
      ),
      _barButton(
        Icons.subdirectory_arrow_right,
        actionLabel(l10n.goToCounterpart, EditorCommand.followContinuation),
        followSelectedContinuation,
      ),
      _barButton(
        Icons.radio_button_unchecked,
        l10n.terminal14Directions,
        () => chooseTerminalTool(context, app),
        selected:
            app.mode == CanvasMode.place &&
            app.placingKind == DeviceKind.terminal,
      ),
      SizedBox(
        width: 30,
        height: 30,
        child: ProjectMenuButton<Object>(
          controller: workspace.activeOrNull,
          workspace: workspace,
          tooltip: l10n.connectionCornerLabel,
          padding: EdgeInsets.zero,
          icon: Icon(
            Icons.turn_right,
            size: 18,
            color:
                app.mode == CanvasMode.corner
                    ? EcadColors.of(context).accent
                    : null,
          ),
          onSelected: _selectJunction,
          itemBuilder: (_) => _junctionMenu(),
        ),
      ),
    ],
    _ToolGroup.drawing => [
      ProjectMenuButton<CanvasMode>(
        controller: workspace.activeOrNull,
        workspace: workspace,
        key: const ValueKey('shape-tools'),
        tooltip: l10n.moreDrawingShapes,
        icon: const Icon(Icons.category_outlined),
        onSelected: app.setMode,
        itemBuilder:
            (_) => [
              for (final m in _shapeTools)
                CheckedPopupMenuItem(
                  value: m,
                  checked: app.mode == m,
                  child: Text(m.drawingLabel),
                ),
            ],
      ),
      _barButton(
        Icons.layers_outlined,
        l10n.drawingLayers,
        () => showDrawingLayers(context, app),
      ),
      _tool(
        Icons.horizontal_rule,
        l10n.line,
        EditorCommand.lineTool,
        CanvasMode.drawLine,
      ),
      _tool(
        Icons.crop_square,
        l10n.rectangle,
        EditorCommand.rectangleTool,
        CanvasMode.drawRectangle,
      ),
      _tool(
        Icons.text_fields,
        l10n.textTool,
        EditorCommand.textTool,
        CanvasMode.drawText,
      ),
    ],
    _ToolGroup.editing => [
      _barButton(
        Icons.rotate_right,
        actionLabel(l10n.rotateSelection, EditorCommand.rotate),
        app.canRotate ? app.rotateSelection : null,
      ),
      _barButton(
        Icons.flip,
        actionLabel(l10n.mirrorSymbols, EditorCommand.mirror),
        app.canMirror ? app.mirrorSelection : null,
      ),
      _barButton(
        Icons.copy_all_outlined,
        actionLabel(l10n.duplicateSelection, EditorCommand.duplicate),
        app.selectedIds.isEmpty ? null : app.duplicateSelection,
      ),
      _barButton(
        Icons.content_copy,
        actionLabel(l10n.copySelection, EditorCommand.copy),
        app.selectedIds.isEmpty && app.sheet.mountingView == null
            ? null
            : copySelection,
      ),
      _barButton(
        Icons.delete_outline,
        actionLabel(l10n.deleteSelection, EditorCommand.deleteSelection),
        app.selectedIds.isEmpty
            ? null
            : () =>
                app.deleteSelection(review: reviewDrawingChanges(context, app)),
      ),
      _barButton(
        Icons.edit_outlined,
        actionLabel(l10n.editSelectedObject, EditorCommand.editProperties),
        _canEditSelection ? editSelectedDevice : null,
      ),
    ],
  };

  CheckedPopupMenuItem<String> _wireVisibilityItem(WireNumberBook book) {
    final locked = WireNumbering(app.project).visibilityLockedBy;
    return CheckedPopupMenuItem(
      value: 'wireNumbers',
      checked: book.visible,
      enabled: !app.readOnly && locked == null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.wireShowNumbers),
          if (locked != null)
            Text(
              lockedSheetError(locked).message,
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  void _settingsAction(String value) {
    switch (value) {
      case 'typography':
        final preferences = InterfacePreferencesScope.maybeOf(context);
        if (preferences != null) {
          showInterfaceSettingsDialog(context, preferences: preferences);
        }
      case 'keyboard':
        showKeyboardShortcutsDialog(context, preferences: keyboardShortcuts);
      case 'cursor':
        showDrawingCursorDialog(context, preferences: drawingCursor);
      case 'grid':
        app.toggleGrid();
      case 'wireSeries':
        showWireNumbering(context, app, null);
      case 'endWireMove':
        app.executeEdit([const EndWireMove()], () => l10n.wireEndMove);
      case 'wireNumbers':
        if (app.project.wireNumbers case final book?) {
          app.executeEdit([
            SetWireNumberVisibility(!book.visible),
          ], () => l10n.wireShowNumbers);
        }
      default:
        workspace.setAppearance(EcadAppearance.values.byName(value));
    }
  }

  Widget _settingsMenu() {
    final width = MediaQuery.sizeOf(context).width;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CommandSearchButton(
          shortcuts: keyboardShortcuts.value,
          onPressed: commandPalette,
          maxWidth:
              width >= 1120
                  ? 230
                  : width >= 900
                  ? 190
                  : 145,
        ),
        _settingsPopup(),
      ],
    );
  }

  Widget _settingsPopup() => SizedBox(
    width: 30,
    height: 30,
    child: ProjectMenuButton<String>(
      controller: workspace.activeOrNull,
      workspace: workspace,
      tooltip: l10n.applicationSettings,
      padding: EdgeInsets.zero,
      icon: const Icon(Icons.settings_outlined, size: 18),
      onSelected: _settingsAction,
      itemBuilder:
          (_) => [
            PopupMenuItem(
              value: 'typography',
              child: Text(l10n.interfacePreferencesMenu),
            ),
            PopupMenuItem(
              value: 'keyboard',
              child: Text(l10n.keyboardShortcuts),
            ),
            PopupMenuItem(value: 'cursor', child: Text(l10n.drawingCursor)),
            if (workspace.activeTab != null) ...[
              CheckedPopupMenuItem(
                value: 'grid',
                checked: app.showGrid,
                child: Text(l10n.showGrid),
              ),
              if (!app.readOnly)
                PopupMenuItem(
                  value: 'wireSeries',
                  child: Text(l10n.wireNumberPreview),
                ),
              if (app.project.wireNumbers case final book?)
                _wireVisibilityItem(book),
              if (!app.readOnly &&
                  app.project.wireNumbers?.pendingMoves.isNotEmpty == true)
                PopupMenuItem(
                  value: 'endWireMove',
                  child: Text(l10n.wireEndMove),
                ),
            ],
            const PopupMenuDivider(),
            for (final appearance in EcadAppearance.values)
              CheckedPopupMenuItem(
                value: appearance.name,
                checked: workspace.appearance == appearance,
                child: Text(appearance.label),
              ),
          ],
    ),
  );

  Widget _toolbarDivider(EcadColors c) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: SizedBox(
      height: 18,
      child: VerticalDivider(width: 1, color: c.border),
    ),
  );

  Widget _barButton(
    IconData icon,
    String label,
    VoidCallback? action, {
    bool selected = false,
  }) => EcadIconButton(
    icon: icon,
    label: label,
    onPressed: action,
    selected: selected,
    size: 30,
    iconSize: 17,
  );

  Widget _tool(
    IconData icon,
    String name,
    EditorCommand command,
    CanvasMode mode,
  ) => _barButton(
    icon,
    actionLabel(name, command),
    () => app.setMode(mode),
    selected: app.mode == mode,
  );

  Widget _sheetTabs(EcadColors c) =>
      LayoutBuilder(builder: (_, box) => _tabStrip(c, box.maxWidth));

  Widget _tabStrip(EcadColors c, double width) => SizedBox(
    height: interfaceRowHeight(context) - 1,
    child: Row(
      children: [
        if (width >= 280)
          ListenableBuilder(
            listenable: app.viewport,
            builder:
                (_, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final forward in [false, true])
                      _pageButton(
                        forward ? Icons.arrow_forward : Icons.arrow_back,
                        forward ? l10n.nextView : l10n.previousView,
                        app.ioBusy ||
                                app.showingProposal ||
                                !app.viewport.canStep(forward, app.project)
                            ? null
                            : () => app.stepView(forward: forward),
                      ),
                  ],
                ),
          ),
        if (width >= 175) ...[
          _pageButton(
            Icons.chevron_left,
            actionLabel(l10n.previousSheet, EditorCommand.previousSheet),
            workspace.adjacentSheet(-1) == null || app.ioBusy
                ? null
                : () {
                  if (!app.viewport.hasActiveGesture && !app.ioBusy) {
                    workspace.navigateSheet(-1);
                  }
                },
          ),
          _pageButton(
            Icons.chevron_right,
            actionLabel(l10n.nextSheet, EditorCommand.nextSheet),
            workspace.adjacentSheet(1) == null || app.ioBusy
                ? null
                : () {
                  if (!app.viewport.hasActiveGesture && !app.ioBusy) {
                    workspace.navigateSheet(1);
                  }
                },
          ),
        ],
        Expanded(
          child: LayoutBuilder(
            builder:
                (context, bounds) => SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: bounds.maxWidth),
                    child: IntrinsicWidth(
                      child: Row(
                        children: [
                          for (final tab in workspace.tabs) _sheetTab(tab, c),
                          Expanded(
                            child: DesktopWindow.dragArea(
                              const SizedBox(height: 39),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
          ),
        ),
        if (width >= 60) _barButton(Icons.add, l10n.addSheetLabel, addSheet),
      ],
    ),
  );

  Widget _sheetTab(SheetTab tab, EcadColors c) {
    final doc = workspace.document(tab.sessionId)!;
    final sheet = doc.project.sheetById(tab.sheetId)!;
    final number = fullPageDesignation(sheet);
    final project = workspace.projectQualifier(doc) ?? doc.project.name;
    final title = '${workspace.projectTitle(doc)} · $number ${sheet.name}';
    final label =
        workspace.multipleProjects
            ? '$number · $project · ${sheet.name}'
            : '$number ${sheet.name}';
    final selected = workspace.activeTab == tab;
    final ink = selected ? c.onAccent : c.foreground;
    return SheetContextMenu(
      key: selected ? _activeTabKey : null,
      controller: doc,
      sheet: sheet,
      workspace: workspace,
      onRenameSheet: renameSheet,
      child: Container(
        width: 210,
        height: interfaceRowHeight(context) - 1,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: selected ? c.accent : c.border, width: 2),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message: title,
                child: Material(
                  color: selected ? c.accent : Colors.transparent,
                  child: InkWell(
                    onTap: () => activateTab(tab),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Row(
                        children: [
                          if (sheet.locked) ...[
                            Icon(
                              Icons.lock_outline,
                              color: ink,
                              size: 15,
                              semanticLabel: l10n.sheetIsLocked,
                            ),
                            const SizedBox(width: 5),
                          ],
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ink,
                                fontSize: 13,
                                fontWeight:
                                    selected
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            EcadIconButton(
              icon: Icons.close,
              label: l10n.closeTab(number),
              onPressed: () => workspace.closeTab(tab),
              size: 26,
              iconSize: 13,
            ),
          ],
        ),
      ),
    );
  }

  Widget _pageButton(IconData icon, String label, VoidCallback? action) =>
      IconButton(
        tooltip: label,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
        visualDensity: VisualDensity.compact,
        onPressed: action,
        icon: Icon(icon, size: 17),
      );

  Widget _zoomControls(EcadColors c) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      EcadIconButton(
        icon: Icons.remove,
        label: l10n.zoomOut,
        onPressed: app.viewport.zoomOut,
        size: 25,
        iconSize: 16,
      ),
      ListenableBuilder(
        listenable: app.viewport,
        builder:
            (_, _) => ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 45),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  '${(app.viewport.zoom * 100).round()} %',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
      ),
      EcadIconButton(
        icon: Icons.add,
        label: l10n.zoomIn,
        onPressed: app.viewport.zoomIn,
        size: 25,
        iconSize: 16,
      ),
      EcadIconButton(
        icon: Icons.fit_screen,
        label: actionLabel(l10n.fitSheet, EditorCommand.fitSheet),
        onPressed: app.viewport.fit,
        size: 25,
        iconSize: 16,
      ),
    ],
  );

  String get _toolHint {
    if (app.mode.isDrawing) return app.mode.drawingHint;
    final cancel = keyboardShortcuts.value.labelFor(EditorCommand.cancelTool);
    if (app.mode == CanvasMode.wire) {
      return [
        l10n.clickTheFirstAndSecondConnectionPoints,
        if (cancel.isNotEmpty)
          actionLabel(l10n.cancelCurrentAction, EditorCommand.cancelTool),
      ].join(' · ');
    }
    return [
      if (app.placingDesignation case final designation?) designation,
      actionLabel(l10n.rotate, EditorCommand.rotate),
      if (app.mode == CanvasMode.place)
        actionLabel(l10n.mirrorSymbols, EditorCommand.mirror),
      if (cancel.isNotEmpty) l10n.clickInTheDrawingEndsInsertion(cancel),
    ].join(' · ');
  }

  Widget _statusBar(EcadColors c, bool compact) => Container(
    key: const ValueKey('workspace-status-bar'),
    height: interfaceRowHeight(context, minimum: 30, fontSize: 12, padding: 6),
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: BoxDecoration(
      color: c.panel,
      border: Border(top: BorderSide(color: c.border)),
    ),
    child: Row(
      children: [
        if (app.recoveryWarning case final warning?)
          Tooltip(
            message: warning,
            child: Icon(
              Icons.warning_amber_outlined,
              size: 16,
              color: Theme.of(context).colorScheme.error,
            ),
          )
        else
          Icon(app.ioBusy ? Icons.hourglass_top : Icons.check, size: 12),
        const SizedBox(width: 6),
        Expanded(
          child: Tooltip(
            message: app.status,
            child: Text(
              app.status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ),
        FindingsStatus(app: app),
        if (workspace.activeTab != null &&
            app.sheet.type != SheetType.billOfMaterials &&
            app.sheet.harnessId == null &&
            !(app.sheet.type == SheetType.cabinetLayout &&
                app.sheet.mountingView == null &&
                app.sheet.graphics.isEmpty))
          Flexible(
            child: CoordinateControls(
              mountingSheet: app.sheet.mountingView == null ? null : app.sheet,
              viewport: app.viewport,
              shortcuts: keyboardShortcuts.value,
              compact: compact,
            ),
          ),
        if (workspace.activeTab != null) ...[
          if (app.sheet.sourcePage != null) ...[
            const SizedBox(width: 8),
            Tooltip(
              message: l10n.pdfGraphicsObjectsElectricalConnectionsNotRestored(
                app.sheet.graphics.length,
              ),
              child: Icon(Icons.info_outline, size: 14, color: c.muted),
            ),
          ],
          const SizedBox(width: 12),
          Tooltip(
            message: app.sheet.type.label,
            child: Text(
              fullPageDesignation(app.sheet),
              style: const TextStyle(fontSize: 12),
            ),
          ),
          if (!compact && !app.readOnly) ...[
            const SizedBox(width: 12),
            Text(
              app.sheet.graphics.isEmpty
                  ? l10n.devicesWires(
                    app.sheet.devices.length,
                    AutoConnect.wires(app.sheet).length,
                  )
                  : l10n.graphicObjectsSelected(
                    app.sheet.graphics.length,
                    app.selectedIds.length,
                  ),
              style: const TextStyle(fontSize: 12),
            ),
            const SizedBox(width: 12),
          ],
        ],
        Tooltip(
          message:
              app.autosaveError ??
              app.autosaveWarning ??
              '${app.autosaveStatus}${app.fileName == null ? '' : '\n${app.fileName}'}',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                switch ((
                  app.autosaveError,
                  app.autosaveWarning,
                  app.changesSaved,
                )) {
                  (String(), _, _) => Icons.error_outline,
                  (_, String(), _) => Icons.warning_amber_outlined,
                  (_, _, true) => Icons.check,
                  _ => Icons.sync,
                },
                size: 14,
                color:
                    app.autosaveError != null || app.autosaveWarning != null
                        ? Theme.of(context).colorScheme.error
                        : c.muted,
              ),
              if (!compact) ...[
                const SizedBox(width: 4),
                Text(
                  app.autosaveStatus,
                  style: TextStyle(fontSize: 12, color: c.muted),
                ),
              ],
            ],
          ),
        ),
        if (app.offerSaveCopy)
          IconButton(
            tooltip: l10n.createProjectCopy,
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: app.ioBusy ? null : () => workspace.exportProjectCopy(),
            icon: const Icon(Icons.copy_outlined),
          ),
        if (app.autosaveError != null || app.autosaveWarning != null)
          IconButton(
            tooltip: l10n.retryAutosave,
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            onPressed: app.retryAutosave,
            icon: const Icon(Icons.refresh),
          ),
        if (workspace.activeTab != null) ...[
          const SizedBox(width: 8),
          _zoomControls(c),
        ],
      ],
    ),
  );
}
