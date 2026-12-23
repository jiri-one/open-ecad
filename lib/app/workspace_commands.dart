// SPDX-License-Identifier: GPL-3.0-or-later
part of 'workspace.dart';

extension _WorkspaceCommands on _EditorWorkspaceState {
  Future<void> _searchCommands() async {
    final catalog = CommandCatalog(context, workspace, keyboardShortcuts.value);
    final owner = catalog.guard.document?.app;
    final mode = owner?.mode;
    final preview = owner?.showingProposal;
    final proposal = owner?.proposal;
    final busy = owner?.ioBusy;
    final paste = owner?.pastePreview;
    _commonCommands(catalog, owner);
    if (owner != null) {
      final marker =
          owner.viewport.hoveredContinuationId ??
          owner.selectedMarkers.singleOrNull?.id;
      _projectCommands(catalog);
      _toolCommands(catalog, marker);
      _navigationCommands(catalog);
      addPanelCommands(catalog, _openPanel, _projectPanel.currentState);
      addSelectionCommands(catalog);
    }

    final command = await showCommandPalette(context, catalog.commands);
    if (command == null) return;
    if (catalog.guard.accepts(
      mounted &&
          workspace.activeOrNull == owner &&
          owner?.mode == mode &&
          owner?.showingProposal == preview &&
          owner?.proposal == proposal &&
          owner?.ioBusy == busy &&
          owner?.pastePreview == paste,
    )) {
      command.run();
    }
  }

  void _commonCommands(CommandCatalog c, EditorController? owner) {
    final add = c.add;
    add(l10n.file, l10n.newProject, newProject, icon: Icons.note_add_outlined);
    add(
      l10n.file,
      l10n.openProjectLabel,
      openProject,
      icon: Icons.folder_open_outlined,
      key: EditorCommand.openProject,
      reason: owner?.ioBusy == true ? l10n.commandBusy : null,
    );
    add(
      l10n.file,
      owner == null ? l10n.recentProjects : l10n.localProjects,
      _showRecovery,
      item: l10n.localProjects,
      keywords: l10n.recentProjects,
    );
    final settings = l10n.applicationSettings;
    add(
      settings,
      l10n.interfacePreferencesMenu,
      () => _settingsAction('typography'),
      icon: Icons.translate,
    );
    add(
      settings,
      l10n.keyboardShortcuts,
      () => _settingsAction('keyboard'),
      icon: Icons.keyboard_outlined,
    );
    add(
      settings,
      l10n.drawingCursor,
      () => _settingsAction('cursor'),
      icon: Icons.mouse_outlined,
    );
    for (final theme in EcadAppearance.values) {
      add(
        settings,
        l10n.theme(theme.label),
        () => _settingsAction(theme.name),
        item: theme.label,
        icon: Icons.contrast,
      );
    }
    if (owner == null) return;
    final editor = c.openSheet ?? c.editable;
    add(
      settings,
      l10n.showGrid,
      () => _settingsAction('grid'),
      reason: c.openSheet,
      icon: Icons.grid_on,
    );
    add(
      settings,
      l10n.wireNumberPreview,
      () => _settingsAction('wireSeries'),
      reason: editor,
      keywords: l10n.wireNumberSettings,
    );
    final book = owner.project.wireNumbers;
    final locked =
        book == null ? null : WireNumbering(owner.project).visibilityLockedBy;
    add(
      settings,
      l10n.wireShowNumbers,
      () => _settingsAction('wireNumbers'),
      reason:
          editor ??
          (book == null
              ? l10n.commandWireSeries
              : locked == null
              ? null
              : lockedSheetError(locked).message),
    );
    add(
      settings,
      l10n.wireEndMove,
      () => _settingsAction('endWireMove'),
      reason:
          editor ??
          (book?.pendingMoves.isNotEmpty == true
              ? null
              : l10n.commandNoReservedNumbers),
    );
  }

  void _projectCommands(CommandCatalog c) {
    final guard = c.target;
    final add = c.add;
    final file = l10n.file;
    add(file, l10n.projectTemplates, () => _fileAction('fromTemplate'));
    add(file, l10n.importPdfAsGraphics, importPdf, reason: c.busy);
    add(
      file,
      l10n.createProjectCopy,
      workspace.exportProjectCopy,
      key: EditorCommand.exportProjectCopy,
      reason: c.editable,
    );
    if (app.canContinueLocally) {
      add(file, l10n.continueWithLocalProject, () => _fileAction('useLocal'));
    }
    add(
      file,
      l10n.saveProjectTemplate,
      () => _fileAction('saveTemplate'),
      reason: c.editable,
    );
    add(
      file,
      l10n.renameProject,
      () => renameProject(guard: guard),
      reason: c.editable,
    );
    add(file, l10n.closeActiveProject, () => closeProject(app), reason: c.busy);
    if (workspace.multipleProjects) {
      add(file, l10n.closeAllProjects, closeAllProjects, reason: c.busy);
    }
    add(
      '${l10n.sheets} → ${l10n.project}',
      l10n.closeProject,
      () => closeProject(app),
      reason: c.busy,
    );
    add(
      file,
      l10n.exportPdf,
      () => _fileAction('pdf'),
      item: l10n.exportPdfLabel,
      icon: Icons.picture_as_pdf_outlined,
      reason: c.editable,
      keywords: l10n.exportPrintMode,
    );
    add(
      file,
      l10n.exportSvg,
      () => _fileAction('svg'),
      item: l10n.exportSvgLabel,
      icon: Icons.image_outlined,
      reason: c.editable,
    );
    add(
      file,
      l10n.exportReportCsv,
      app.exportReportCsv,
      icon: Icons.table_chart_outlined,
      reason: c.report ?? c.editable,
      keywords: l10n.commandReports,
    );
    add(file, l10n.validateProject, validate, icon: Icons.fact_check_outlined);
    add(file, l10n.openExampleProject, () => _fileAction('demo'));
    add(
      file,
      l10n.commandsLabel,
      commandPalette,
      key: EditorCommand.commandPalette,
      keywords: '${l10n.searchCommands} ${l10n.commandSearchKeywords}',
      icon: Icons.search,
    );
    add(
      l10n.commandToolbar,
      l10n.controlsAndKeyboardShortcuts,
      () => showHelpDialog(context, shortcuts: keyboardShortcuts.value),
      icon: Icons.help_outline,
    );

    add(
      l10n.sheets,
      l10n.addSheet,
      () => addSheet(null, guard),
      item: l10n.addSheetLabel,
      reason: c.editable,
      icon: Icons.note_add_outlined,
    );
    for (final type in SheetType.values.where(
      (t) => t != SheetType.nailboard,
    )) {
      add(
        '${l10n.sheets} → ${l10n.addSheetLabel}',
        l10n.newSheetWithDetails(type.label),
        () => addSheet(type, guard),
        item: type.label,
        keywords: type == SheetType.billOfMaterials ? l10n.commandReports : '',
        reason: c.editable,
        icon: sheetTypeIcon(type),
      );
    }

    final actions = SheetActions(
      app,
      app.sheet,
      workspace,
      () => renameSheet(guard: guard),
    );
    final menu = '${l10n.sheets} → ${l10n.commandMenu}';
    for (final entry in actions.commands(includeUnavailable: true)) {
      final action = entry.value;
      final navigation =
          action == 'open' || action == 'newTab' || action == 'closeTab';
      final lock = action == 'lock' || action == 'unlock';
      final settings = action == 'settings';
      final title =
          settings
              ? l10n.sheetProperties
              : entry.checked != null
              ? l10n.currentSheetType(entry.label)
              : entry.label;
      add(
        menu,
        title,
        () => actions.select(context, action),
        item: entry.label,
        icon:
            lock
                ? (action == 'lock' ? Icons.lock_outline : Icons.lock_open)
                : Icons.description_outlined,
        reason:
            navigation
                ? c.busy ?? entry.reason
                : c.openSheet ?? c.editable ?? entry.reason,
        keywords:
            lock
                ? l10n.commandLockKeywords
                : settings
                ? l10n.numberPaperAndSheetProperties
                : '',
      );
    }

    add(
      l10n.commandToolbar,
      l10n.showProjectAndLibrary,
      _toggleProject,
      availability: c.projectPanelReason,
    );
    add(
      l10n.commandToolbar,
      l10n.showProperties,
      _showProperties,
      availability: c.inspectorReason,
      reason: c.openSheet ?? c.editable,
      icon: Icons.tune,
    );
    add(
      l10n.commandToolbar,
      l10n.showAssistant,
      focusAssistant,
      availability: c.inspectorReason,
      reason: c.openSheet ?? c.editable,
      keywords: l10n.enterAssistantCommand,
      key: EditorCommand.focusAssistant,
    );
    for (final suggestion in AssistantSuggestion.values) {
      add(
        l10n.assistant,
        suggestion.title,
        () {
          _showAssistant();
          suggestion.run(app);
        },
        icon: suggestion.icon,
        availability: c.inspectorReason,
        reason:
            c.openSheet ??
            c.editable ??
            (app.busy ? l10n.commandBusy : null) ??
            (app.mcpProposal != null ? l10n.mcpReviewFirst : null) ??
            (app.proposalIsCurrent ? l10n.proposalReadyForReview : null) ??
            (suggestion == AssistantSuggestion.validation
                ? null
                : c.electrical),
        keywords: switch (suggestion) {
          AssistantSuggestion.motor => l10n.motorBranch,
          AssistantSuggestion.terminal => l10n.terminal,
          AssistantSuggestion.validation => l10n.projectValidation,
        },
      );
    }
    add(
      l10n.assistant,
      l10n.aiConnectionSettings,
      () => showAiSettings(context, app),
      icon: Icons.settings_outlined,
    );
    add(l10n.commandToolbar, l10n.projectValidation, app.showDiagnostics);
    if (app.diagnosticsVisible) {
      add(l10n.projectValidation, l10n.closeValidation, app.hideDiagnostics);
    }
  }

  void _toolCommands(CommandCatalog c, String? marker) {
    final add = c.add;
    final gesture =
        app.viewport.hasActiveGesture ? l10n.commandFinishTool : null;
    final editor = c.openSheet ?? c.editable;
    final active = editor ?? gesture;
    final editing = l10n.editing,
        electrical = l10n.electrical,
        drawing = l10n.drawingLabel;
    final draw = c.drawing ?? gesture;
    final wire = c.electrical ?? gesture;
    final edit = c.writableSheet ?? gesture;
    final selection = app.selectedIds.isEmpty ? l10n.selectAnObject : null;
    final selectMode =
        app.mode != CanvasMode.select || app.pastePreview != null
            ? l10n.commandFinishTool
            : null;
    final selected = edit ?? selectMode ?? selection;
    final mount = app.sheet.mountingView != null;

    for (final group in _ToolGroup.values) {
      add(
        l10n.toolGroup,
        group.label,
        () => _toolAction(group),
        icon: group.icon,
        reason:
            active ??
            (app.sheet.report != null || app.sheet.harnessId != null || mount
                ? l10n.commandDrawing
                : null),
      );
    }
    add(
      l10n.commandToolbar,
      l10n.labelSelect,
      () => app.setMode(CanvasMode.select),
      key: EditorCommand.selectTool,
      icon: Icons.near_me_outlined,
      keywords: l10n.selectDevices,
      reason: active,
    );
    add(
      l10n.commandToolbar,
      l10n.pan,
      () => app.setMode(CanvasMode.pan),
      key: EditorCommand.panTool,
      icon: Icons.pan_tool_outlined,
      reason: active,
    );
    add(
      l10n.tools,
      l10n.cancelCurrentAction,
      app.cancelTool,
      key: EditorCommand.cancelTool,
      reason: c.openSheet,
    );
    add(
      electrical,
      l10n.wire,
      () => _toolAction(CanvasMode.wire),
      key: EditorCommand.wireTool,
      icon: Icons.polyline_outlined,
      keywords: l10n.connectDevicesWithAWire,
      reason: wire,
    );
    add(electrical, l10n.insertContinuation, startContinuation, reason: wire);
    add(
      electrical,
      l10n.goToMatchingContinuation,
      () => followContinuation(marker!),
      key: EditorCommand.followContinuation,
      item: l10n.goToCounterpart,
      reason:
          active ??
          selectMode ??
          (marker == null ? l10n.commandSelectMarker : null),
    );
    add(
      electrical,
      l10n.insertTerminal,
      () => _toolAction('terminal'),
      item: l10n.terminal14Directions,
      reason: wire,
      keywords: l10n.insertFeedThroughTerminal,
    );
    for (final orientation in CornerOrientation.values) {
      add(
        electrical,
        l10n.connectionCorner(orientation.glyph),
        () => _selectJunction(orientation),
        reason: wire,
      );
    }
    add(
      electrical,
      l10n.teeJunction,
      () => _selectJunction(JunctionKind.tee),
      reason: wire,
    );
    add(
      electrical,
      l10n.conductingCross,
      () => _selectJunction(JunctionKind.cross),
      reason: wire,
    );
    add(
      electrical,
      l10n.crossingStyle,
      () => _selectJunction('crossingStyle'),
      reason: wire,
    );
    add(
      drawing,
      l10n.drawingLayers,
      () => _toolAction('layers'),
      reason: draw,
      icon: Icons.layers_outlined,
    );
    for (final m in _EditorWorkspaceState._shapeTools) {
      add(drawing, m.drawingLabel, () => _toolAction(m), reason: draw);
    }
    for (final (mode, key) in const [
      (CanvasMode.drawLine, EditorCommand.lineTool),
      (CanvasMode.drawRectangle, EditorCommand.rectangleTool),
      (CanvasMode.drawText, EditorCommand.textTool),
    ]) {
      add(drawing, key.label, () => _toolAction(mode), key: key, reason: draw);
    }
    add(
      editing,
      l10n.undo,
      undoEdit,
      key: EditorCommand.undo,
      icon: Icons.undo,
      keywords: l10n.undoLastChange(app.undoLabel ?? ''),
      reason: editor ?? (app.canUndo ? null : l10n.commandNoUndo),
    );
    add(
      editing,
      l10n.redo,
      redoEdit,
      key: EditorCommand.redo,
      icon: Icons.redo,
      keywords: l10n.redoChange(app.redoLabel ?? ''),
      reason: editor ?? (app.canRedo ? null : l10n.commandNoRedo),
    );
    add(
      editing,
      l10n.editHistory,
      editHistory,
      icon: Icons.history,
      reason: editor,
    );
    add(
      editing,
      l10n.selectAll,
      app.selectAll,
      key: EditorCommand.selectAll,
      reason: active ?? (app.canSelectAll ? null : l10n.commandNoVisibleObject),
    );
    add(
      editing,
      l10n.rotateSelection,
      app.rotateSelection,
      key: EditorCommand.rotate,
      icon: Icons.rotate_right,
      keywords: l10n.rotate90,
      reason: edit ?? (app.canRotate ? null : l10n.commandNoRotation),
    );
    add(
      editing,
      l10n.mirrorSymbols,
      app.mirrorSelection,
      key: EditorCommand.mirror,
      icon: Icons.flip,
      reason: edit ?? (app.canMirror ? null : l10n.commandSelectDevice),
    );
    add(
      editing,
      l10n.duplicateSelection,
      app.duplicateSelection,
      key: EditorCommand.duplicate,
      reason: selected,
    );
    add(
      editing,
      l10n.multipleCopies,
      multipleCopies,
      key: EditorCommand.multipleCopies,
      reason: selected,
    );
    add(
      editing,
      l10n.cutSelection,
      () => copySelection(cut: true),
      key: EditorCommand.cut,
      icon: Icons.content_cut,
      reason: selected ?? (mount ? l10n.commandDrawing : null),
    );
    add(
      editing,
      l10n.copySelection,
      copySelection,
      key: EditorCommand.copy,
      icon: Icons.content_copy,
      reason: active ?? selectMode ?? (mount ? null : selection),
    );
    add(
      editing,
      l10n.pasteFromClipboardLabel,
      pasteSelection,
      key: EditorCommand.paste,
      icon: Icons.content_paste,
      reason: edit ?? selectMode,
    );
    add(
      editing,
      l10n.pasteInPlace,
      () => pasteSelection(inPlace: true),
      key: EditorCommand.pasteInPlace,
      icon: Icons.content_paste_go,
      reason: edit ?? selectMode,
    );
    add(
      editing,
      l10n.pasteIndependentBlock,
      () => pasteSelection(asBlock: true),
      reason: draw ?? selectMode,
    );
    add(
      editing,
      l10n.deleteSelection,
      () => _toolAction('delete'),
      key: EditorCommand.deleteSelection,
      icon: Icons.delete_outline,
      reason: selected,
    );
    add(
      editing,
      l10n.selectionProperties,
      () =>
          marker == null
              ? editSelectedDevice(commandTarget: c.target)
              : editContinuationMarker(marker),
      item: l10n.editSelectedObject,
      key: EditorCommand.editProperties,
      icon: Icons.edit_outlined,
      reason:
          edit ??
          selectMode ??
          (marker != null || _canEditSelection
              ? null
              : l10n.commandNoSelection),
    );
    add(
      l10n.properties,
      l10n.editContinuationLabel,
      () => editContinuationMarker(marker!),
      reason:
          edit ??
          selectMode ??
          (marker == null ? l10n.commandSelectMarker : null),
    );
    add(
      l10n.properties,
      l10n.anotherMarkerOnThisNet,
      () => placeContinuationPeer(marker!),
      reason:
          edit ??
          selectMode ??
          (marker == null ? l10n.commandSelectMarker : null),
    );
    final movable = app.movableCount;
    for (final action in SelectionArrangement.values) {
      add(
        editing,
        action.label,
        () => app.arrangeSelection(action),
        reason:
            draw ??
            selectMode ??
            (action.distribute && movable < 3
                ? l10n.commandSelectThree
                : movable < 2
                ? l10n.commandSelectTwo
                : null),
      );
    }

    for (final symbol in app.project.symbols) {
      if (symbol.kind == DeviceKind.terminal) continue;
      add(
        l10n.symbols,
        l10n.insertWithDetails(symbol.label),
        () => app.setMode(
          CanvasMode.place,
          kind: symbol.kind,
          snapshot: symbol.snapshot,
        ),
        item: symbol.label,
        reason: wire,
        icon: Icons.add_box_outlined,
        keywords:
            '${symbol.category.label} ${symbol.function.text.render()} ${symbol.key}',
      );
    }
  }

  void _navigationCommands(CommandCatalog c) {
    final add = c.add;
    final active =
        c.openSheet ??
        c.busy ??
        (app.viewport.hasActiveGesture ? l10n.commandFinishTool : null);
    final viewport = app.viewport;
    for (final forward in [false, true]) {
      final step = viewport.reportPage(forward);
      add(
        l10n.commandReports,
        forward ? l10n.nextReportPage : l10n.previousReportPage,
        () => step!(),
        reason:
            active ??
            c.report ??
            (step == null ? l10n.commandNoReportPage : null),
      );
      final key =
          forward ? EditorCommand.nextSheet : EditorCommand.previousSheet;
      final delta = forward ? 1 : -1;
      add(
        l10n.commandToolbar,
        key.label,
        () => workspace.navigateSheet(delta),
        key: key,
        reason:
            active ??
            (workspace.adjacentSheet(delta) == null
                ? l10n.commandNoSheet
                : null),
      );
      add(
        l10n.commandToolbar,
        forward ? l10n.nextView : l10n.previousView,
        () => app.stepView(forward: forward),
        reason:
            active ??
            (app.showingProposal
                ? l10n.commandPreview
                : viewport.canStep(forward, app.project)
                ? null
                : l10n.commandNoView),
      );
    }
    add(
      l10n.navigation,
      l10n.fitSheetToWindow,
      viewport.fit,
      key: EditorCommand.fitSheet,
      item: l10n.fitSheet,
      icon: Icons.fit_screen,
      reason: active,
    );
    add(l10n.navigation, l10n.zoomIn, viewport.zoomIn, reason: active);
    add(l10n.navigation, l10n.zoomOut, viewport.zoomOut, reason: active);
    for (final (key, action) in [
      (EditorCommand.keyboardCursor, viewport.toggleKeyboardCursor),
      (EditorCommand.coordinateEntry, viewport.enterCoordinates),
      (EditorCommand.pickBasePoint, viewport.pickBasePoint),
      (EditorCommand.chooseOverlap, viewport.chooseOverlap),
    ]) {
      add(
        l10n.navigation,
        key.label,
        action,
        key: key,
        reason: active ?? c.drawing,
        availability: () {
          if (key == EditorCommand.chooseOverlap) {
            if (!viewport.canInteract) return l10n.commandFinishTool;
            return viewport.canChooseOverlap
                ? null
                : l10n.commandNoVisibleObject;
          }
          return viewport.acceptsPoints ? null : l10n.commandFinishTool;
        },
      );
    }
  }
}
