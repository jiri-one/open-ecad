import '../l10n/language.dart';
import 'dart:async';
import 'dart:convert';

import 'package:ecad_core/ecad_core.dart';
import 'package:ecad_core/mcp.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../services/assistant_preview.dart';
import '../services/schematic_clipboard.dart';
import '../services/schematic_placement.dart';
import '../services/mounting_annotations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../editor/schematic_canvas.dart';
import '../widgets/diagnostic_text.dart';
import '../services/document_session.dart';
import '../services/live_findings.dart';
import '../services/ecad_services.dart';
import '../services/project_import.dart';
import '../services/project_storage.dart' show WorkingCopyGuard;
import 'theme.dart';
import 'property_draft.dart';

enum SelectionArrangement {
  left,
  right,
  top,
  bottom,
  horizontal,
  vertical;

  bool get distribute => this == horizontal || this == vertical;
  bool get xAxis => this == left || this == right || this == horizontal;
  String get label => switch (this) {
    left => l10n.alignSelectionLeft,
    right => l10n.alignSelectionRight,
    top => l10n.alignSelectionTop,
    bottom => l10n.alignSelectionBottom,
    horizontal => l10n.distributeHorizontally,
    vertical => l10n.distributeVertically,
  };
}

enum _SaveState {
  saving,
  saved,
  noChanges,
  saveError,
  savedToFile,
  savedLocally,
}

enum _SaveFeedback {
  opened,
  restored,
  error,
  saved,
  restoredWithConflict,
  openedAfterRecoveryError,
}

class _SaveIssue {
  _SaveIssue(this.cause, {this.local = false});
  final Object cause;
  final bool local;
  final _language = Languages.current;

  String get detail {
    if (_language != Languages.current &&
        (cause is FormatException || cause is StateError) &&
        cause is! LocalizedFormatException &&
        cause is! LocalizedStateError) {
      return Msg.fileError.render();
    }
    return errorText(cause);
  }

  String get message =>
      local ? l10n.couldNotSaveLocalCopy(detail) : l10n.autosaveFailed(detail);
}

enum SidePanel { assistant, properties }

class ConversationEntry {
  ConversationEntry(String text, {this.isUser = false, String? detail})
    : _text = (() => text),
      _detail = detail == null ? null : (() => detail);
  const ConversationEntry.localized(this._text, {LocalizedText? detail})
    : _detail = detail,
      isUser = false;
  ConversationEntry.local(AssistantReply reply)
    : this.localized(() => reply.text, detail: () => l10n.localCommands);

  final LocalizedText _text;
  final LocalizedText? _detail;
  final bool isUser;
  String get text => _text();
  String? get detail => _detail?.call();
}

typedef _PlacementSeed =
    ({Device device, Component component, TerminalStrip? strip});

typedef _DevicePlacement =
    ({
      Device device,
      Wire? target,
      TerminalStrip? strip,
      LocalizedText label,
      List<EcadCommand> commands,
    });

typedef BlockEditReview =
    void Function(List<BlockTextEffect> effects, VoidCallback apply);

class EditorController extends ChangeNotifier {
  EditorController({
    EcadProject? initialProject,
    ProjectPersistence? persistence,
    AssistantService? assistant,
    ProjectImportService? importer,
    bool startEmpty = false,
    bool autosaveEnabled = true,
  }) : persistence = persistence ?? ProjectPersistence(),
       assistant = assistant ?? AssistantService(),
       importer = importer ?? ProjectImportService(),
       _restoreAutosave = initialProject == null,
       _autosaveEnabled = autosaveEnabled,
       _persistable = initialProject != null || !startEmpty {
    _session = DocumentSession(
      initialProject ?? (startEmpty ? _emptyProject() : DemoProject.create()),
      persistence: this.persistence,
    );
    findings = LiveFindings(
      project,
      hasActiveGesture: () => viewport.hasActiveGesture,
    );
    activeSheetId = project.pages.first.id;
    _documentOrder = project.sections.isNotEmpty;
    showGrid = project.pages.first.sourcePage == null;
    if (!_persistable || readOnly) _saveState = _SaveState.noChanges;
    diagnosticsVisible = readOnly;
  }

  static EcadProject _emptyProject() => EcadProject(
    id: newId('project'),
    name: Msg.newProject.render(),
    automaticName: true,
    pages: [
      Sheet(
        id: newId('sheet'),
        name: Msg.firstSchematic.render(),
        nameSource: SheetNameSource.firstSchematic,
        number: '01',
        paperSizeMm: SizeMm.a4Landscape,
      ),
    ],
  );

  late final DocumentSession _session;
  final bool _restoreAutosave;
  bool _autosaveEnabled;
  bool _persistable;
  bool _initializing = false;
  bool _startupFailed = false;
  Object? lastOpenError;
  bool get canRememberStartup => !_startupFailed && !readOnly;
  bool get readOnly => _engine.readOnly;
  bool get initializing => _initializing;
  _SaveIssue? _autosaveFailure;
  _SaveIssue? _checkpointFailure;
  bool _recoveredConflict = false;
  final _saveGuard = WorkingCopyGuard();
  int? _interruptedRecovery;
  ProjectEngine get _engine => _session.engine;
  final ProjectPersistence persistence;
  final AssistantService assistant;
  late final exporter = ProjectExportService(persistence: persistence);
  final ProjectImportService importer;
  final SchematicViewportController viewport = SchematicViewportController();
  Future<bool>? _autosaving;
  EcadProject? _autosavedProject;
  bool _disposed = false;
  int _requestId = 0;
  int get _documentGeneration => _session.generation;
  String activeSheetId = '';
  Set<String> selectedIds = {};
  EcadAppearance appearance = EcadAppearance.paper;
  CanvasMode mode = CanvasMode.select;
  DeviceKind? placingKind;
  CustomSymbol? placingSymbol;
  double _placementRotation = 0;
  bool _placementMirrored = false;
  String? placingContinuationLinkId;
  String? placingContinuationPairGroup;
  ContinuationGlyph placingContinuationGlyph = ContinuationGlyph.arrow;
  String placingContinuationLabel = '';
  Set<PortSide> terminalSides = const {PortSide.top, PortSide.bottom};
  String? _terminalStripId;
  CornerOrientation cornerOrientation = CornerOrientation.topLeft;
  JunctionKind junctionKind = JunctionKind.corner;
  bool _alignJunction = true;
  String _junctionId = newId('corner');
  String get junctionId => _junctionId;
  bool get alignJunction => _alignJunction;
  bool showGrid = true;
  bool _documentOrder = false;
  bool get documentOrder => _documentOrder;
  void showDocumentOrder(bool value) {
    if (_documentOrder == value) return;
    _documentOrder = value;
    notifyListeners();
  }

  SidePanel sidePanel = SidePanel.assistant;
  bool busy = false;
  bool ioBusy = false;
  bool useOllama = false;
  LocalizedText _status = () => l10n.ready;
  int _statusGeneration = 0;
  bool _reportingSaveError = false;
  String get status => _status();
  LocalizedText get statusText => _status;
  set statusText(LocalizedText render) => _setStatus(render);
  int get statusGeneration => _statusGeneration;

  void _reportSave(_SaveFeedback feedback) {
    _setStatus(
      () => switch (feedback) {
        _SaveFeedback.opened => l10n.projectOpened,
        _SaveFeedback.restored => recoveryWarning ?? l10n.localProjectOpened,
        _SaveFeedback.error => autosaveError ?? autosaveStatus,
        _SaveFeedback.saved => l10n.autosaved,
        _SaveFeedback.restoredWithConflict => _conflictMessage,
        _SaveFeedback.openedAfterRecoveryError => l10n.openedAfterRecoveryError,
      },
    );
    _reportingSaveError = feedback == _SaveFeedback.error;
  }

  void _setStatus(LocalizedText render) {
    _reportingSaveError = false;
    _status = render;
    _statusGeneration++;
  }

  String? get fileName => _session.fileName;
  DocumentFileHandle? get currentFile => _session.currentFile;
  String get documentSessionId => _session.sessionId;
  int get documentGeneration => _documentGeneration;
  int Function()? workspaceNavigation;
  bool isDocumentCurrent(int generation) => _isCurrentDocument(generation);
  int? get savedRevision => _session.savedRevision;
  _SaveState _saveState = _SaveState.saving;
  String get autosaveStatus => switch (_saveState) {
    _SaveState.saving => l10n.saving,
    _SaveState.saved => l10n.saved,
    _SaveState.noChanges => l10n.noChanges,
    _SaveState.saveError => l10n.saveError,
    _SaveState.savedToFile => l10n.savedToFile,
    _SaveState.savedLocally => l10n.savedLocally,
  };
  String? get autosaveError => _autosaveFailure?.message;
  bool get offerSaveCopy => switch (_autosaveFailure?.cause) {
    EcadException(code: 'file_lock_unavailable' || 'file_lock_timeout') => true,
    _ => false,
  };
  String? get recoveryWarning => switch (_interruptedRecovery) {
    final int revision => l10n.interruptedRecovery(revision),
    null => null,
  };
  String get _conflictMessage =>
      l10n.restoredWithConflict(l10n.file, l10n.continueWithLocalProject);

  String? get autosaveWarning {
    if (_recoveredConflict) return _conflictMessage;
    final failure = _checkpointFailure;
    return failure == null
        ? null
        : l10n.savedToFileLocalCopyFailed(failure.detail);
  }

  void _clearSaveIssues() {
    _checkpointFailure = null;
    _recoveredConflict = false;
    _autosaveFailure = null;
  }

  bool get canContinueLocally =>
      (currentFile != null && dirty && autosaveWarning != null) ||
      (autosaveError != null &&
          (currentFile != null ||
              _autosaveFailure?.cause is ProjectStorageConflict));
  AiProviderSettings aiSettings = const AiProviderSettings();
  McpHost? _mcp;
  McpHost? get mcp => _mcp;
  McpProposal? get mcpProposal => _mcp?.session?.pending;
  bool get mcpBusy =>
      _disposed ||
      _initializing ||
      readOnly ||
      ioBusy ||
      busy ||
      proposal != null ||
      showingProposal ||
      pastePreview != null ||
      viewport.hasActiveGesture ||
      (mode != CanvasMode.select && mode != CanvasMode.pan);

  Future<void> startMcp() async {
    if (!McpHost.supported || _mcp != null || mcpBusy) return;
    final generation = _documentGeneration;
    final engine = _engine;
    late final McpHost host;
    int? hint;
    void changed() {
      if (_disposed || !identical(host, _mcp)) return;
      if (host.closed) _mcp = null;
      if (!_reportingSaveError && mcpProposal != null) {
        _setStatus(() => l10n.mcpReview);
        hint = _statusGeneration;
      } else if (hint == _statusGeneration) {
        _setStatus(() => l10n.ready);
      }
      notifyListeners();
    }

    host = McpHost(
      changed: changed,
      createSession:
          () => McpSession(
            current: () => engine.project,
            busy: () => !_isCurrentDocument(generation) || mcpBusy,
            changed: changed,
            placement: const EditorPlacement(),
            checkPlacement: checkSchematicPlacement,
          ),
    );
    _mcp = host;
    notifyListeners();
    try {
      await host.start();
    } catch (_) {
      if (!_isCurrentDocument(generation)) return;
      _setStatus(() => l10n.mcpUnavailable);
      notifyListeners();
    }
  }

  void _detachMcp() {
    final host = _mcp;
    _mcp = null;
    host?.close();
  }

  bool applyMcp(McpProposal pending) =>
      _mcp?.session?.approve(
        pending,
        () => executeEdit(
          pending.plan.commands,
          () => l10n.mcpEdit,
          expectedRevision: pending.before.revision,
        ),
      ) ??
      false;

  AssistantProposal? proposal;
  ({String id, int generation, int revision})? _blockReview;
  String? get blockReviewId {
    final review = _blockReview;
    if (review == null ||
        !isDocumentCurrent(review.generation) ||
        review.revision != project.revision) {
      return null;
    }
    return review.id;
  }

  void _offerBlockReview(String id) {
    _blockReview = (
      id: id,
      generation: documentGeneration,
      revision: project.revision,
    );
  }

  EcadProject? _proposalPreview;
  EcadProject? get proposalPreview => _proposalPreview;
  bool showingProposal = false;
  bool _applyingProposal = false;
  final propertyDrafts = <PropertyDraft>{};
  Iterable<PropertyDraft> get pendingProperties =>
      propertyDrafts.where((draft) => draft.changed);

  void _clearPropertyDrafts() {
    for (final draft in propertyDrafts.toList()) {
      draft.discard();
    }
  }

  String assistantDraft = '';
  final List<ConversationEntry> conversation = [];
  late final LiveFindings findings;
  List<ProjectFinding> get diagnostics => findings.current?.items ?? const [];
  bool diagnosticsVisible = false;

  EcadProject get project => _engine.project;
  Sheet get sheet => project.pages.firstWhere(
    (p) => p.id == activeSheetId,
    orElse: () => project.pages.first,
  );
  EcadProject get displayProject =>
      showingProposal && proposalIsCurrent
          ? (_proposalPreview ?? project)
          : project;
  Sheet get displaySheet =>
      showingProposal && proposalIsCurrent
          ? (_proposalPreview?.pages.firstWhere(
                (p) => p.id == activeSheetId,
                orElse: () => sheet,
              ) ??
              sheet)
          : sheet;
  List<EditHistoryEntry> get undoHistory => _engine.undoHistory;
  List<EditHistoryEntry> get redoHistory => _engine.redoHistory;
  int get historyLimit => _engine.historyLimit;
  String? get undoLabel => _engine.undoLabel;
  String? get redoLabel => _engine.redoLabel;
  bool get canUndo => _engine.canUndo;
  bool get canRedo => _engine.canRedo;
  bool get dirty => _session.dirty;
  bool get changesSaved =>
      readOnly ||
      !_persistable ||
      (identical(_autosavedProject, project) && autosaveError == null);
  bool get proposalIsCurrent =>
      proposal != null && proposal!.baseRevision == project.revision;
  List<Device> get selectedDevices =>
      sheet.devices.where((d) => selectedIds.contains(d.id)).toList();
  List<DrawingElement> get selectedGraphics =>
      sheet.graphics.where((g) => selectedIds.contains(g.id)).toList();
  List<Wire> get selectedWires =>
      selectedIds.isEmpty
          ? const []
          : AutoConnect.wires(
            sheet,
          ).where((w) => selectedIds.contains(w.id)).toList();
  List<ConnectionCorner> get selectedCorners =>
      sheet.corners.where((c) => selectedIds.contains(c.id)).toList();

  String get assistantLabel =>
      useOllama ? aiSettings.model : l10n.localCommands;

  Future<void> initialize({
    String? startupProjectPath,
    String? startupError,
  }) async {
    if (_disposed || _initializing) return;
    _initializing = true;
    notifyListeners();
    try {
      final generation = _documentGeneration;
      final revision = project.revision;
      try {
        final preferences = await SharedPreferences.getInstance();
        final theme = preferences.getString('open_ecad.appearance');
        appearance = EcadAppearance.values.firstWhere(
          (m) => m.name == theme,
          orElse: () => EcadAppearance.paper,
        );
        aiSettings =
            await persistence.loadAiSettings() ?? const AiProviderSettings();
      } catch (_) {
        // Preferences must not prevent an explicit file from opening.
      }
      if (!_isCurrentDocument(generation) || project.revision != revision) {
        return;
      }
      try {
        final result = await _session.initialize(
          startupProjectPath: startupProjectPath,
          startupError: startupError,
          restoreAutosave: _restoreAutosave,
        );
        if (_isCurrentDocument(generation + 1)) {
          _showLoadedProject(result);
        }
      } catch (error) {
        if (!_isCurrentDocument(generation) || project.revision != revision) {
          return;
        }
        lastOpenError = error;
        _startupFailed = true;
        _persistable = !_restoreAutosave;
        if (!_persistable) _saveState = _SaveState.noChanges;
        _setStatus(
          () =>
              startupProjectPath != null || startupError != null
                  ? l10n.couldNotOpenAtStartup(
                    startupProjectPath == null ||
                            errorText(error).contains(startupProjectPath)
                        ? ''
                        : ': $startupProjectPath',
                    errorText(error),
                  )
                  : l10n.couldNotRecoverTheWorkingCopy(errorText(error)),
        );
      }
    } finally {
      _initializing = false;
      if (!_disposed) {
        if (_persistable && !changesSaved) _scheduleAutosave();
        notifyListeners();
      }
    }
  }

  Future<void> setAppearance(EcadAppearance value) {
    appearance = value;
    notifyListeners();
    return saveAppearance(value);
  }

  static Future<void> saveAppearance(EcadAppearance value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('open_ecad.appearance', value.name);
    } catch (_) {
      /* A theme change is usable even if preferences are unavailable. */
    }
  }

  void setPanel(SidePanel panel) {
    sidePanel = panel;
    notifyListeners();
  }

  void select(Set<String> ids) {
    selectedIds =
        sheet.mountingView == null
            ? ids.difference(sheet.protectedGraphics)
            : ids.intersection(_selectableIds);
    notifyListeners();
  }

  Set<String> get _selectableIds => {
    for (final d in sheet.devices) d.id,
    for (final g in sheet.graphics)
      if (sheet.canEditLayer(g.layerId)) g.id,
    for (final m in sheet.continuations) m.id,
    for (final c in sheet.corners) c.id,
    for (final w in AutoConnect.wires(sheet)) w.id,
    for (final p in _visiblePlacements) p.id,
  };

  void selectAll() => select(_selectableIds);

  bool get canSelectAll => _selectableIds.isNotEmpty;

  void restackSelection(bool front) {
    var changed = false;
    List<T> ordered<T>(List<T> items, String Function(T) id) {
      final below = <T>[], above = <T>[];
      for (final item in items) {
        if (selectedIds.contains(id(item)) == front) {
          above.add(item);
        } else {
          if (above.isNotEmpty) changed = true;
          below.add(item);
        }
      }
      return [...below, ...above];
    }

    final result = sheet.copyWith(
      devices: ordered(sheet.devices, (d) => d.id),
      graphics: ordered(sheet.graphics, (g) => g.id),
      continuations: ordered(sheet.continuations, (m) => m.id),
      corners: ordered(sheet.corners, (c) => c.id),
      wires: ordered(sheet.wires, (w) => w.id),
    );
    if (changed) {
      executeEdit([UpdateSheet(result)], () => l10n.drawingOrderChanged);
    }
  }

  void setMode(CanvasMode value, {DeviceKind? kind, CustomSymbol? snapshot}) {
    cancelClipboardPreview();
    if (value == CanvasMode.place &&
        kind != null &&
        definitionFor(kind).isLogical) {
      final definition = definitionFor(kind);
      setContinuationTool(
        glyph: definition.glyph,
        label: definition.defaultLabel,
      );
      return;
    }
    showingProposal = false;
    mode = value;
    placingKind = kind;
    placingSymbol = snapshot;
    _placementRotation = 0;
    _placementMirrored = false;
    if (value != CanvasMode.continuation) {
      placingContinuationLinkId = null;
      placingContinuationPairGroup = null;
      placingContinuationGlyph = ContinuationGlyph.arrow;
      placingContinuationLabel = '';
    }
    _setStatus(
      () => switch (value) {
        CanvasMode.select => l10n.selectShiftAddsToTheSelection,
        CanvasMode.corner =>
          junctionKind == JunctionKind.corner
              ? l10n.connectionCornerClickTheGridUseRotate(
                cornerOrientation.glyph,
              )
              : l10n.placeJunction,
        CanvasMode.wire => l10n.wireSelectTerminalsClickBetweenThemTo,
        CanvasMode.continuation => l10n.continuationClickAPositionInTheDrawing,
        CanvasMode.pan => l10n.panDragTheDrawing,
        CanvasMode.place => l10n.clickInTheDrawing(
          snapshot?.name ?? SymbolCatalog.definitionFor(kind!).label,
        ),
        _ => value.drawingHint,
      },
    );
    notifyListeners();
  }

  void cancelTool() {
    viewport.cancelGesture();
    setMode(CanvasMode.select);
  }

  void setContinuationTool({
    String? linkId,
    String? pairGroup,
    ContinuationGlyph glyph = ContinuationGlyph.arrow,
    String label = '',
  }) {
    if (linkId != null && project.continuationLinkById(linkId) == null) return;
    placingContinuationLinkId = linkId;
    placingContinuationPairGroup = pairGroup;
    placingContinuationGlyph = glyph;
    placingContinuationLabel = label;
    setMode(CanvasMode.continuation);
  }

  void reportStatus(String message) => reportLocalized(() => message);

  void reportLocalized(LocalizedText render) {
    if (_disposed) return;
    _setStatus(render);
    notifyListeners();
  }

  void toggleGrid() {
    showGrid = !showGrid;
    notifyListeners();
  }

  void stepView({bool forward = false}) {
    if (ioBusy || showingProposal || viewport.hasActiveGesture) return;
    viewport.stepView(
      forward,
      project,
      (id) => setSheet(id, fitViewport: false, recordView: false),
    );
  }

  VoidCallback? onRevealCurrentSheet;

  void setSheet(String id, {bool fitViewport = true, bool recordView = true}) {
    if (project.sheetById(id) == null) return;
    cancelClipboardPreview();
    if (activeSheetId == id) {
      onRevealCurrentSheet?.call();
      return;
    }
    if (recordView) viewport.leaveSheet(activeSheetId);
    viewport.cancelGesture();
    if (busy) {
      conversation.add(
        ConversationEntry.localized(
          () => l10n.switchingSheetsCancelledYourRequestEnterIt,
          detail: () => l10n.proposalDiscarded,
        ),
      );
    }
    _requestId++;
    busy = false;
    proposal = null;
    _proposalPreview = null;
    showingProposal = false;
    activeSheetId = id;
    _terminalStripId = null;
    selectedIds = {};
    mode = CanvasMode.select;
    placingKind = null;
    placingSymbol = null;
    placingContinuationLinkId = null;
    placingContinuationPairGroup = null;
    placingContinuationGlyph = ContinuationGlyph.arrow;
    placingContinuationLabel = '';
    notifyListeners();
    if (fitViewport) viewport.fit(record: false);
  }

  bool execute(
    List<EcadCommand> commands,
    String label, {
    int? expectedRevision,
  }) => executeEdit(commands, () => label, expectedRevision: expectedRevision);

  Future<WireNumberApproval?> Function(WireNumberReview)? reviewNumbers;
  bool _reviewingNumbers = false;

  Future<void> _reviewNumbers(
    WireNumberReview review,
    void Function(WireNumberApproval) apply,
  ) async {
    final request = reviewNumbers;
    if (request == null || _reviewingNumbers) {
      reportLocalized(() => review.message);
      return;
    }
    final generation = documentGeneration;
    final sheetId = activeSheetId;
    _reviewingNumbers = true;
    try {
      final approval = await request(review);
      if (approval == null || !isDocumentCurrent(generation)) return;
      if (!identical(review.before, project) || activeSheetId != sheetId) {
        reportLocalized(() => l10n.numberingOutdated);
        return;
      }
      apply(approval);
    } finally {
      _reviewingNumbers = false;
    }
  }

  BlockTextConfirmation _confirmFields(EcadProject source) => (effect) {
    if (!identical(effect.project, source) || _applyingProposal) {
      throw staleBlock;
    }
    return effect.confirm();
  };

  bool confirmBlockEdit(
    List<EcadCommand> commands,
    LocalizedText label, {
    int? expectedRevision,
    WireNumberTransfer? cutNumbers,
    WireNumberTransfer? pasteNumbers,
    VoidCallback? afterReviewed,
  }) {
    final source = project;
    return _executeEdit(
      commands,
      label,
      expectedRevision: expectedRevision ?? source.revision,
      confirmBlockText: _confirmFields(source),
      cutNumbers: cutNumbers,
      pasteNumbers: pasteNumbers,
      afterReviewed: afterReviewed,
    );
  }

  bool executeEdit(
    List<EcadCommand> commands,
    LocalizedText label, {
    int? expectedRevision,
  }) => _executeEdit(commands, label, expectedRevision: expectedRevision);

  bool _executeEdit(
    List<EcadCommand> commands,
    LocalizedText label, {
    int? expectedRevision,
    BlockTextConfirmation? confirmBlockText,
    WireNumberApproval? wireApproval,
    WireNumberTransfer? cutNumbers,
    WireNumberTransfer? pasteNumbers,
    VoidCallback? afterReviewed,
  }) {
    if (_disposed) return false;
    if (showingProposal && !_applyingProposal) {
      _setStatus(() => l10n.closeThePreviewOrApplyTheProposed);
      notifyListeners();
      return false;
    }
    try {
      final before = project;
      _engine.execute(
        commands,
        renderLabel: label,
        expectedRevision: expectedRevision,
        wireApproval: wireApproval,
        cutNumbers: cutNumbers,
        pasteNumbers: pasteNumbers,
        confirmBlockText: _applyingProposal ? null : confirmBlockText,
        validateCandidate:
            (candidate) => checkSchematicPlacement(before, candidate, commands),
      );
      if (identical(before, project)) return true;
      _setStatus(label);
      _changed();
      return true;
    } on WireNumberReview catch (review) {
      unawaited(
        _reviewNumbers(review, (approval) {
          if (_executeEdit(
            commands,
            label,
            expectedRevision: review.before.revision,
            confirmBlockText: confirmBlockText,
            wireApproval: approval,
            cutNumbers: cutNumbers,
            pasteNumbers: pasteNumbers,
          )) {
            afterReviewed?.call();
          }
        }),
      );
      return false;
    } catch (error) {
      _setStatus(() => errorText(error));
      notifyListeners();
      return false;
    }
  }

  void _changed() {
    _mcp?.session?.invalidate();
    if (placingSymbol case final symbol?
        when !symbol.same(project.customSymbol(symbol.key))) {
      placingSymbol = null;
      placingKind = null;
      mode = CanvasMode.select;
    }
    _placementSeed = null;
    _startupFailed = false;
    lastOpenError = null;
    _persistable = true;
    cancelClipboardPreview();
    showingProposal = false;
    if (!project.pages.any((p) => p.id == activeSheetId)) {
      setSheet(project.pages.first.id);
    }
    if (selectedIds.isNotEmpty) {
      selectedIds = selectedIds.intersection(_selectableIds);
    }
    findings.update(project);
    _scheduleAutosave();
    notifyListeners();
  }

  void _scheduleAutosave() {
    if (!_persistable || _initializing || changesSaved) return;
    _clearSaveIssues();
    _saveState = _SaveState.saving;
    if (_autosaveEnabled) unawaited(flushWorkingCopy());
  }

  void enableAutosave() {
    _autosaveEnabled = true;
    if (!_initializing && !changesSaved) _scheduleAutosave();
  }

  Future<bool> flushWorkingCopy() {
    if (_disposed) return Future.value(false);
    if (!changesSaved) _saveGuard.pending(documentSessionId, project.revision);
    final pending = _autosaving;
    if (pending != null) return pending;
    if (changesSaved) return Future.value(true);
    final generation = _documentGeneration;
    late final Future<bool> saving;
    saving = Future<bool>.microtask(() => _autosave(generation)).whenComplete(
      () {
        if (identical(_autosaving, saving)) {
          _autosaving = null;
          if (changesSaved) _saveGuard.clear();
          if (!_disposed) notifyListeners();
        }
      },
    );
    _autosaving = saving;
    return saving;
  }

  Future<bool> retryAutosave() {
    if (_disposed) return Future.value(false);
    _autosavedProject = null;
    _clearSaveIssues();
    final saving = flushWorkingCopy();
    notifyListeners();
    return saving;
  }

  Future<bool> _autosave(int generation) async {
    if (!_isCurrentDocument(generation)) return false;
    _saveState = _SaveState.saving;
    _autosaveFailure = null;
    while (_isCurrentDocument(generation)) {
      final revision = project.revision;
      try {
        final result = await _session.autosave();
        if (!_isCurrentDocument(generation) ||
            result != DocumentIoResult.saved) {
          return false;
        }
      } catch (error) {
        if (!_isCurrentDocument(generation)) return false;
        if (revision != project.revision) continue;
        _saveState = _SaveState.saveError;
        _autosaveFailure = _SaveIssue(error);
        _reportSave(_SaveFeedback.error);
        return false;
      }
      if (revision != project.revision || dirty) continue;
      _autosavedProject = project;
      final warning = _session.checkpointWarning;
      _checkpointFailure = warning == null ? null : _SaveIssue(warning);
      _saveState =
          warning != null
              ? _SaveState.savedToFile
              : currentFile == null
              ? _SaveState.savedLocally
              : _SaveState.saved;
      if (_reportingSaveError) {
        _reportSave(_SaveFeedback.saved);
      }
      return true;
    }
    return false;
  }

  void undo() => _history(false, _confirmFields(project));
  void redo() => _history(true, _confirmFields(project));

  void _history(bool redo, BlockTextConfirmation? confirm) {
    cancelClipboardPreview(notify: true);
    if (showingProposal) return;
    if (redo
        ? _engine.redo(confirmBlockText: confirm)
        : _engine.undo(confirmBlockText: confirm)) {
      _setStatus(() => redo ? l10n.changeRedone : l10n.changeUndone);
      _changed();
    }
  }

  bool undoSteps(int count, {required int expectedRevision}) =>
      _historySteps(count, expectedRevision: expectedRevision, redo: false);

  bool redoSteps(int count, {required int expectedRevision}) =>
      _historySteps(count, expectedRevision: expectedRevision, redo: true);

  bool _historySteps(
    int count, {
    required int expectedRevision,
    required bool redo,
  }) {
    if (_disposed || showingProposal) return false;
    cancelClipboardPreview();
    try {
      if (redo) {
        _engine.redoSteps(
          count,
          expectedRevision: expectedRevision,
          confirmBlockText: _confirmFields(project),
        );
      } else {
        _engine.undoSteps(
          count,
          expectedRevision: expectedRevision,
          confirmBlockText: _confirmFields(project),
        );
      }
      _setStatus(
        () => l10n.historyStepCount(redo ? l10n.redone : l10n.undone, count),
      );
      _changed();
      return true;
    } on EcadException catch (error) {
      reportLocalized(
        () =>
            error.code == 'invalid_history_count'
                ? l10n.stepCountExceedsTheAvailableHistory
                : error.message,
      );
      return false;
    }
  }

  void moveDevices(Map<String, Vec2> positions) => executeEdit([
    MoveDevices(activeSheetId, positions),
  ], () => l10n.moveDevices);

  void moveSelection({
    required Map<String, Vec2> devices,
    required Map<String, Vec2> graphics,
    Map<String, Vec2> markers = const {},
    Map<String, Vec2> corners = const {},
    int quarterTurns = 0,
    ({EcadProject? project, Sheet sheet})? source,
  }) {
    final original = sheet;
    if (source != null &&
        (!identical(source.sheet, original) ||
            source.project != null && !identical(source.project, project))) {
      return;
    }
    quarterTurns %= 4;
    final ids = original.devices.map((d) => d.id).toSet();
    if (devices.keys.any((id) => !ids.contains(id))) {
      executeEdit([
        MoveDevices(original.id, devices),
      ], () => l10n.moveSelection);
      return;
    }
    if (graphics.isNotEmpty) {
      final known = original.graphics.map((g) => g.id).toSet();
      if (graphics.keys.any((id) => !known.contains(id))) {
        executeEdit([
          MoveGraphics(original.id, graphics),
        ], () => l10n.moveSelection);
        return;
      }
    }
    final commands = <EcadCommand>[
      if (devices.isNotEmpty ||
          markers.isNotEmpty ||
          corners.isNotEmpty ||
          quarterTurns != 0 && graphics.isNotEmpty)
        UpdateSheet(
          moveSchematicSelection(
            original,
            {...devices, ...markers, ...corners, ...graphics},
            quarterTurns: quarterTurns,
            project: project,
          ),
        )
      else if (graphics.isNotEmpty)
        MoveGraphics(original.id, graphics),
    ];
    if (commands.isNotEmpty) {
      _commitPreview(
        SchematicPreview(
          project,
          original.id,
          commands,
          checkPlacement: checkSchematicPlacement,
        ),
        () =>
            quarterTurns == 0
                ? l10n.moveSelection
                : l10n.moveAndRotateSelection,
      );
    }
  }

  Map<String, Vec2> get _selectedOrigins => {
    for (final d in selectedDevices) d.id: d.position,
    for (final m in selectedMarkers) m.id: m.position,
    for (final c in selectedCorners) c.id: c.position,
    for (final g in selectedGraphics) g.id: g.position,
  };

  int get movableCount => _selectedOrigins.length;

  void arrangeSelection(SelectionArrangement action) {
    if (viewport.hasActiveGesture ||
        mode != CanvasMode.select ||
        pastePreview != null ||
        showingProposal ||
        ioBusy) {
      return;
    }
    final origins = _selectedOrigins;
    if (origins.length < (action.distribute ? 3 : 2)) return;
    double axis(String id) => action.xAxis ? origins[id]!.x : origins[id]!.y;
    final ids =
        origins.keys.toList()..sort((a, b) {
          final order = axis(a).compareTo(axis(b));
          return order == 0 ? a.compareTo(b) : order;
        });
    final low = axis(ids.first), high = axis(ids.last);
    final far =
        action == SelectionArrangement.right ||
        action == SelectionArrangement.bottom;
    final moved = <String, Vec2>{};
    for (final (i, id) in ids.indexed) {
      if (action.distribute && (i == 0 || i == ids.length - 1)) continue;
      final target =
          action.distribute
              ? low + (high - low) * i / (ids.length - 1)
              : far
              ? high
              : low;
      if (axis(id) == target) continue;
      final p = origins[id]!;
      moved[id] = action.xAxis ? Vec2(target, p.y) : Vec2(p.x, target);
    }
    if (moved.isEmpty) return;
    _commitPreview(
      SchematicPreview(project, sheet.id, [
        UpdateSheet(moveSchematicSelection(sheet, moved, project: project)),
      ], checkPlacement: checkSchematicPlacement),
      () => action.label,
    );
  }

  void confirmWireMove(SchematicPreview preview) {
    final command = preview.commands.single;
    if (command is! MoveIntoWire ||
        command.target.sheetId != activeSheetId ||
        mode != CanvasMode.select ||
        selectedIds.singleOrNull != command.target.deviceId) {
      return;
    }
    _commitPreview(preview, () => l10n.moveIntoWire);
  }

  void _commitPreview(
    SchematicPreview preview,
    LocalizedText label, {
    WireNumberApproval? wireApproval,
    VoidCallback? onCommitted,
  }) {
    if (_disposed || showingProposal) return;
    try {
      final before = project;
      preview.commit(_engine, renderLabel: label, wireApproval: wireApproval);
      if (!identical(before, project)) {
        _setStatus(label);
        _changed();
      }
      onCommitted?.call();
    } on WireNumberReview catch (review) {
      unawaited(
        _reviewNumbers(review, (approval) {
          _commitPreview(
            preview,
            label,
            wireApproval: approval,
            onCommitted: onCommitted,
          );
        }),
      );
    } on EcadException catch (error) {
      reportLocalized(() => error.message);
    }
  }

  int _drawingRequest = 0;

  bool _reviewDrawingEdit(
    List<EcadCommand> commands,
    LocalizedText label,
    BlockEditReview? review, {
    required LocalizedText notApplied,
    VoidCallback? retry,
  }) {
    final request = ++_drawingRequest;
    if (review == null || sheet.blocks.isEmpty) {
      return executeEdit(commands, label, expectedRevision: project.revision);
    }
    final source = project;
    final generation = documentGeneration;
    final target = activeSheetId;
    bool active() =>
        request == _drawingRequest &&
        isDocumentCurrent(generation) &&
        activeSheetId == target &&
        !showingProposal &&
        !_applyingProposal;
    bool current() => active() && identical(source, project);

    Future<void> prepare() async {
      try {
        final preview = await prepareDrawingEdit(
          source,
          commands,
          cancelled: () => !current(),
        );
        if (!current()) throw staleBlock;
        if (preview.effects.isEmpty) {
          executeEdit(
            preview.commands,
            label,
            expectedRevision: source.revision,
          );
          return;
        }
        review(preview.effects, () {
          if (!current()) {
            reportLocalized(notApplied);
            return;
          }
          confirmBlockEdit(
            preview.commands,
            label,
            expectedRevision: source.revision,
          );
        });
      } on EcadException catch (error) {
        if (current()) {
          reportLocalized(() => error.message);
        } else if (active() && retry != null) {
          retry();
        } else if (isDocumentCurrent(generation)) {
          reportLocalized(notApplied);
        }
      }
    }

    unawaited(prepare());
    return false;
  }

  bool applyDrawingLayers(
    Sheet original,
    List<DrawingLayer> layers,
    String active, {
    BlockEditReview? review,
  }) {
    if (!identical(original, sheet)) {
      reportLocalized(() => l10n.staleGraphic);
      return false;
    }
    final previous = jsonEncode(original.drawingLayers);
    if (active == original.activeLayerId && jsonEncode(layers) == previous) {
      return true;
    }
    final ids = {for (final layer in layers) layer.id, ''};
    final updated = original.copyWith(
      drawingLayers: layers,
      activeLayerId: active,
      graphics: [
        for (final g in original.graphics)
          ids.contains(g.layerId) ? g : g.copyWith(layerId: ''),
      ],
    );
    return _reviewDrawingEdit(
      [UpdateSheet(updated)],
      () => l10n.drawingLayers,
      review,
      notApplied: () => l10n.drawingLayersNotApplied,
      retry: () {
        final latest = sheet;
        if (latest.activeLayerId != original.activeLayerId ||
            jsonEncode(latest.drawingLayers) != previous) {
          reportLocalized(() => l10n.drawingLayersNotApplied);
          return;
        }
        applyDrawingLayers(
          latest,
          updated.drawingLayers,
          active,
          review: review,
        );
      },
    );
  }

  void createGraphic(DrawingElement graphic, {bool repeatText = false}) {
    if (executeEdit([
      AddGraphics(activeSheetId, [
        graphic.copyWith(layerId: sheet.activeLayerId),
      ]),
    ], () => l10n.graphicsInserted)) {
      selectedIds = {graphic.id};
      sidePanel = SidePanel.properties;
      setMode(repeatText ? CanvasMode.drawText : CanvasMode.select);
    }
  }

  bool updateGraphic(DrawingElement graphic, {DrawingElement? original}) {
    final current = sheet.graphicById(graphic.id);
    if (original != null && !identical(current, original)) {
      reportLocalized(() => l10n.staleGraphic);
      return false;
    }
    if (current != null &&
        current.rotation != graphic.rotation &&
        (graphic.rotation - current.rotation) % 360 == 0) {
      graphic = graphic.copyWith(rotation: current.rotation);
    }
    if (current != null && jsonEncode(current) == jsonEncode(graphic)) {
      return true;
    }
    return confirmBlockEdit([
      UpdateGraphic(activeSheetId, graphic),
    ], () => l10n.graphicPropertiesUpdated);
  }

  (Object, _PlacementSeed)? _placementSeed;

  Device? get placingDevice {
    final kind = placingKind;
    if (mode != CanvasMode.place || kind == null) return null;
    return _seedFor(kind).device;
  }

  String? get placingDesignation {
    if (mode != CanvasMode.place || placingKind == null) return null;
    final seed = _seedFor(placingKind!);
    return seed.strip == null
        ? seed.component.designation
        : '${seed.strip!.reference.full}:${seed.component.terminal!.number}';
  }

  _PlacementSeed _seedFor(DeviceKind kind) {
    final placing = mode == CanvasMode.place && placingKind == kind;
    final snapshot = placing ? placingSymbol : null;
    final rotation = placing ? _placementRotation : 0.0;
    final mirrored = placing && _placementMirrored;
    final key = (
      project,
      sheet,
      kind,
      snapshot,
      rotation,
      mirrored,
      terminalSides,
      _terminalStripId,
    );
    final cached = _placementSeed;
    if (cached != null && cached.$1 == key) return cached.$2;
    const position = Vec2.zero;
    final definition = definitionFor(kind);
    final existing = insertionStrip;
    final strip =
        definition.isTerminal ? existing ?? _newStrip(_terminalStripId) : null;
    final seed =
        strip == null
            ? nextSchematicDevice(
              project,
              sheet,
              kind,
              position,
              snapshot: snapshot,
            )
            : createTerminalComponent(
              kind: kind,
              componentId: newId('component'),
              deviceId: newId('device'),
              stripId: strip.id,
              number: nextTerminalNumber(project, strip),
              position: position,
              sides: terminalSides,
              snapshot: snapshot,
            );
    final result = (
      device: seed.device.copyWith(rotation: rotation, mirrored: mirrored),
      component: seed.component,
      strip: strip,
    );
    _placementSeed = (key, result);
    return result;
  }

  _DevicePlacement _prepareDevice(
    DeviceKind kind,
    Vec2 position, {
    bool exact = false,
  }) {
    final seed = _seedFor(kind);
    final snapshot = seed.device.snapshot;
    final definition = snapshot?.definition ?? definitionFor(kind);
    final strip = seed.strip;
    final raw = seed.device.copyWith(position: position);
    final point =
        exact
            ? position
            : PinSnap(
              sheet,
              grid: SchematicCanvas.gridSpacing,
            ).snapPlacement(raw);
    final device = raw.copyWith(position: point);
    final target = WireInsertion(sheet).at(device);
    final commands = [
      if (snapshot != null &&
          !snapshot.same(project.customSymbol(snapshot.key)))
        InstallSymbol(snapshot),
      if (strip != null && insertionStrip == null) AddTerminalStrip(strip),
      AddComponent(seed.component),
      if (target == null)
        AddDevice(sheet.id, device)
      else
        InsertIntoWire(
          sheet.id,
          from: target.from,
          to: target.to,
          device: device,
        ),
    ];
    final stripReference = strip?.reference.full;
    final number = seed.component.terminal?.number;
    final intoWire = target != null;
    String label() {
      final inserted =
          stripReference == null
              ? l10n.insertedSymbol(definition.label.toLowerCase())
              : l10n.terminalInserted(stripReference, number!);
      return intoWire ? l10n.insertOnWire(inserted) : inserted;
    }

    return (
      device: device,
      target: target,
      strip: strip,
      label: label,
      commands: commands,
    );
  }

  Wire? previewWireInsertion(DeviceKind kind, Vec2 position) {
    try {
      final placement = _prepareDevice(kind, position);
      if (placement.target == null) return null;
      final preview = SchematicPreview(
        project,
        sheet.id,
        placement.commands,
        checkPlacement: checkSchematicPlacement,
      );
      if (preview.problem != null) return null;
      return placement.target;
    } on EcadException {
      return null;
    }
  }

  void placeDevice(DeviceKind kind, Vec2 position, {bool exact = false}) {
    if (definitionFor(kind).isLogical) {
      setMode(CanvasMode.place, kind: kind);
      return;
    }
    try {
      final placement = _prepareDevice(kind, position, exact: exact);
      final preview = SchematicPreview(
        project,
        sheet.id,
        placement.commands,
        checkPlacement: checkSchematicPlacement,
      );
      _commitPreview(
        preview,
        placement.label,
        onCommitted: () {
          if (placement.strip case final strip?) _terminalStripId = strip.id;
          selectedIds = {placement.device.id};
          sidePanel = SidePanel.properties;
          notifyListeners();
        },
      );
    } on EcadException catch (error) {
      reportLocalized(() => error.message);
    }
  }

  void setCornerTool(CornerOrientation orientation) {
    cornerOrientation = orientation;
    setJunctionTool(JunctionKind.corner);
  }

  void setJunctionTool(JunctionKind kind) {
    junctionKind = kind;
    _alignJunction = true;
    _junctionId = newId('corner');
    setMode(CanvasMode.corner);
  }

  List<SchematicPreview> prepareJunction(Vec2 position) {
    final node = ConnectionCorner(
      id: _junctionId,
      position: position.snapped(SchematicCanvas.gridSpacing),
      kind: junctionKind,
      orientation: cornerOrientation,
    );
    final placement = JunctionPlacement(project, sheet.id, node);
    return [
      for (final command in placement.choices(align: _alignJunction))
        SchematicPreview(project, sheet.id, [
          command,
        ], checkPlacement: checkSchematicPlacement),
    ];
  }

  void confirmJunction(SchematicPreview preview) {
    final command = preview.commands.single;
    if (command is! InsertJunction ||
        mode != CanvasMode.corner ||
        command.sheetId != activeSheetId ||
        command.corner.kind != junctionKind ||
        command.corner.id != _junctionId ||
        !_alignJunction && command.corner.orientation != cornerOrientation) {
      reportLocalized(() => Msg.schematicPreviewChanged.render());
      return;
    }
    _commitPreview(
      preview,
      () => l10n.junctionInserted,
      onCommitted: () {
        selectedIds = {command.corner.id};
        _junctionId = newId('corner');
        notifyListeners();
      },
    );
  }

  TerminalStrip? get _defaultStrip =>
      project.terminalStrips
          .where((s) => s.reference.context == sheet.structure)
          .firstOrNull;

  TerminalStrip? get insertionStrip {
    final id = _terminalStripId;
    return id == null ? _defaultStrip : project.terminalStripById(id);
  }

  ComponentReference get _nextStripReference => ComponentReference(
    context: sheet.structure,
    manual: const [],
    localDesignation: nextLocalDesignation(project, sheet.structure, 'X'),
  );
  String get nextStripDesignation => _nextStripReference.full;

  TerminalStrip _newStrip([String? id]) =>
      TerminalStrip(id: id ?? newId('strip'), reference: _nextStripReference);

  void setTerminalTool(Set<PortSide> sides, {required TerminalStrip? strip}) {
    terminalSides = Set.unmodifiable(sides);
    // A pending ID distinguishes a new strip from the sheet default.
    _terminalStripId = strip?.id ?? newId('strip');
    setMode(CanvasMode.place, kind: DeviceKind.terminal);
  }

  void placeTerminal(Vec2 position, {DeviceKind kind = DeviceKind.terminal}) =>
      placeDevice(kind, position);

  void placeCorner(Vec2 position, {bool exact = false}) {
    if (junctionKind != JunctionKind.corner) {
      final choices = prepareJunction(position);
      if (choices.length == 1) {
        confirmJunction(choices.single);
      } else {
        reportLocalized(() => l10n.chooseJunctionTarget);
      }
      return;
    }
    final corner = ConnectionCorner(
      id: newId('corner'),
      position:
          exact ? position : position.snapped(SchematicCanvas.gridSpacing),
      orientation: cornerOrientation,
    );
    if (executeEdit([
      AddConnectionCorner(sheet.id, corner),
    ], () => l10n.connectionCornerInserted)) {
      selectedIds = {corner.id};
      notifyListeners();
    }
  }

  void connect(
    WireEndpoint from,
    WireEndpoint to, [
    List<Vec2> via = const [],
  ]) {
    executeEdit([
      Connect(activeSheetId, from: from, to: to, via: via),
    ], () => l10n.wireConnected);
  }

  void editWire(EcadProject source, WireEdit edit) {
    if (!identical(source, project) || !identical(edit.sheet, sheet)) {
      reportLocalized(() => Msg.schematicPreviewChanged.render());
      return;
    }
    if (identical(edit.wire, edit.original)) return;
    _commitPreview(
      SchematicPreview(project, sheet.id, [UpdateWire(sheet.id, edit.wire)]),
      () =>
          edit.wire.waypoints.isEmpty
              ? l10n.wireStraightened
              : l10n.wireReshaped,
    );
  }

  void makeWireManual(EcadProject source, Wire wire) {
    if (!identical(source, project) ||
        !AutoConnect.automaticWires(sheet).contains(wire)) {
      reportLocalized(() => Msg.schematicPreviewChanged.render());
      return;
    }
    final command = Connect.fromAutomatic(project, sheet, wire);
    _commitPreview(
      SchematicPreview(project, sheet.id, [command]),
      () => l10n.wireMadeManual,
      onCommitted: () => select({command.wire.id}),
    );
  }

  void deleteWire(String id) {
    if (!sheet.wires.any((w) => w.id == id)) {
      _setStatus(() => l10n.anAutomaticConnectionCannotBeDeletedAs);
      notifyListeners();
      return;
    }
    executeEdit([DeleteWire(activeSheetId, id)], () => l10n.wireRemoved);
  }

  List<EcadCommand> _selectionDeletion() {
    final placed = selectedPlacements.toSet();
    final devices = selectedDevices.map((d) => d.id).toSet();
    final graphics = selectedGraphics.map((g) => g.id).toSet();
    final corners = selectedCorners.map((c) => c.id).toSet();
    final markers = selectedMarkers.map((m) => m.id).toSet();
    final wires = {
      for (final w in sheet.wires)
        if (selectedIds.contains(w.id)) w.id,
    };
    return <EcadCommand>[
      if (wires.isNotEmpty || corners.isNotEmpty || markers.isNotEmpty)
        DeleteWiring(
          sheet.id,
          wireIds: wires,
          cornerIds: corners,
          markerIds: markers,
        ),
      if (placed.isNotEmpty)
        UpdateMountingLayout(
          activeLayout!.copyWith(
            placements:
                activeLayout!.placements
                    .where((p) => !placed.contains(p))
                    .toList(),
          ),
        ),
      if (devices.isNotEmpty) DeleteDevices(activeSheetId, devices),
      if (graphics.isNotEmpty) DeleteGraphics(activeSheetId, graphics),
    ];
  }

  void deleteSelection({BlockEditReview? review}) {
    if (selectedIds.isEmpty) return;
    final commands = _selectionDeletion();
    if (commands.isNotEmpty) {
      _reviewDrawingEdit(
        commands,
        () => l10n.selectionRemoved,
        review,
        notApplied: () => l10n.selectionRemovalNotApplied,
      );
    } else if (AutoConnect.automaticWires(
      sheet,
    ).any((w) => selectedIds.contains(w.id))) {
      _setStatus(() => l10n.anAutomaticConnectionCannotBeDeletedAs);
      notifyListeners();
    }
  }

  bool get canMirror =>
      !showingProposal &&
      !ioBusy &&
      (mode == CanvasMode.place ||
          pastePreview != null ||
          mode == CanvasMode.select &&
              (selectedDevices.isNotEmpty ||
                  selectedIds.isNotEmpty &&
                      sheet.selectedBlocks(selectedIds).isNotEmpty));

  void _transformPaste(ClipboardPlacement paste, SymbolTransform transform) {
    final ClipboardPlacement next;
    try {
      next = _pastePreview = paste.transformed(transform);
    } on EcadException catch (error) {
      reportLocalized(() => error.message);
      return;
    }
    if (next.isBlock) {
      _setStatus(
        () =>
            next.validOrientation
                ? l10n.pasteSelectionMoveToPositionClickTo
                : Msg.blockWiringChanged.render(),
      );
    }
    notifyListeners();
  }

  void mirrorSelection() {
    if (!canMirror) return;
    if (pastePreview case final paste?) {
      _transformPaste(paste, const SymbolTransform(mirrored: true));
    } else if (mode == CanvasMode.place) {
      _placementMirrored = !_placementMirrored;
      notifyListeners();
    } else {
      final command =
          sheet.blocks.isEmpty
              ? MirrorDevices(activeSheetId, selectedDevices.map((d) => d.id))
              : UpdateSheet(
                moveSchematicSelection(sheet, _selectedOrigins, mirrored: true),
              );
      _commitPreview(
        SchematicPreview(project, activeSheetId, [
          command,
        ], checkPlacement: checkSchematicPlacement),
        () => l10n.symbolsMirrored,
      );
    }
  }

  bool get canRotate =>
      mode == CanvasMode.place ||
      mode == CanvasMode.corner ||
      pastePreview != null ||
      (selectedIds.isNotEmpty &&
          (movableCount > 0 || selectedPlacements.isNotEmpty));

  void rotateSelection({bool reverse = false}) {
    final steps = reverse ? -1 : 1;
    if (viewport.rotateDrag(steps) || viewport.hasActiveGesture || !canRotate) {
      return;
    }
    final turn = SymbolTransform(rotation: steps * 90.0);
    if (pastePreview case final paste?) {
      _transformPaste(paste, turn);
      return;
    }
    if (mode == CanvasMode.place) {
      _placementRotation = turn.angle(_placementRotation);
      notifyListeners();
      return;
    }
    if (mode == CanvasMode.corner) {
      cornerOrientation = (viewport.junctionOrientation ?? cornerOrientation)
          .turned(steps);
      _alignJunction = false;
      setMode(CanvasMode.corner);
      return;
    }
    final origins = _selectedOrigins;
    final placed = selectedPlacements.toSet();
    final commands = <EcadCommand>[
      if (origins.isNotEmpty)
        UpdateSheet(
          moveSchematicSelection(
            sheet,
            origins,
            quarterTurns: steps,
            project: project,
          ),
        ),
      if (placed.isNotEmpty)
        UpdateMountingLayout(
          activeLayout!.copyWith(
            placements: [
              for (final p in activeLayout!.placements)
                placed.contains(p)
                    ? p.copyWith(rotation: turn.angle(p.rotation))
                    : p,
            ],
          ),
        ),
    ];
    if (commands.isNotEmpty) {
      executeEdit(commands, () => l10n.selectionRotated90);
    }
  }

  bool updateDevice(Device device, {String? sheetId}) => executeEdit([
    UpdateDevice(sheetId ?? activeSheetId, device),
  ], () => l10n.devicePropertiesUpdated);

  bool setMainFunction(String sheetId, String deviceId) => executeEdit([
    SetMainFunction(sheetId, deviceId),
  ], () => l10n.mainDeviceFunctionChanged);

  void navigateToEndpoint(String sheetId, WireEndpoint ref) {
    if (showingProposal || viewport.hasActiveGesture) return;
    if (ref is TerminalRef) return navigateToDevice(sheetId, ref.deviceId);
    final target = project.sheetById(sheetId);
    if (target == null || resolver.nodeFor(target, ref) == null) return;
    final snapshot = project;
    final zoom = viewport.zoom;
    setSheet(sheetId, fitViewport: ref is! ContinuationRef);
    select({ref.ownerId});
    if (ref is! ContinuationRef) return;
    viewport.afterLayout(() {
      if (_disposed ||
          !identical(snapshot, project) ||
          activeSheetId != sheetId ||
          selectedIds.singleOrNull != ref.markerId) {
        return;
      }
      viewport.revealContinuation(
        documentIdentity: this,
        sheetId: sheetId,
        markerId: ref.markerId,
        zoom: zoom,
      );
    });
  }

  void navigateToDevice(String sheetId, String deviceId) {
    if (showingProposal || viewport.hasActiveGesture) return;
    final destination = project.sheetById(sheetId)?.deviceById(deviceId);
    if (destination == null) return;
    final generation = documentGeneration;
    final revision = project.revision;
    final zoom = viewport.zoom;
    final sameSheet = sheetId == activeSheetId;
    setSheet(sheetId, fitViewport: false);
    select({deviceId});
    viewport.afterLayout(() {
      if (_disposed ||
          !isDocumentCurrent(generation) ||
          project.revision != revision ||
          activeSheetId != sheetId ||
          selectedIds.length != 1 ||
          !selectedIds.contains(deviceId)) {
        return;
      }
      if (viewport.revealDevice(
        documentIdentity: this,
        sheetId: sheetId,
        deviceId: deviceId,
        zoom: zoom,
        record: sameSheet,
      )) {
        final page = fullPageDesignation(sheet);
        final designation = resolver.fullDesignation(
          componentFor(destination),
          functionId: destination.functionId,
        );
        reportLocalized(
          () => l10n.targetXY(
            page,
            designation,
            localDecimal(destination.position.x.toString()),
            localDecimal(destination.position.y.toString()),
          ),
        );
      }
    });
  }

  void renameProject(String name) {
    if (name.trim().isNotEmpty) {
      executeEdit([RenameProject(name.trim())], () => l10n.projectRenamed);
    }
  }

  void renameSheet(String name, {String? sheetId}) {
    final page = project.sheetById(sheetId ?? activeSheetId);
    final value = name.trim();
    if (page == null || value.isEmpty || value == page.name) return;
    executeEdit([RenameSheet(page.id, value)], () => l10n.sheetRenamed);
  }

  void setSheetType(SheetType type) {
    if (sheet.type == type ||
        sheet.harnessId != null ||
        type == SheetType.nailboard) {
      return;
    }
    executeEdit([
      UpdateSheet(
        sheet.copyWith(
          type: type,
          report:
              type == SheetType.billOfMaterials
                  ? const BomTableSpec(kind: BomReportKind.articles)
                  : null,
        ),
      ),
    ], () => l10n.sheetType(type.label));
  }

  void addSheet({
    SheetType type = SheetType.multiLine,
    String? name,
    bool formStarter = false,
    bool subpage = false,
    String? sectionId,
  }) {
    if (type == SheetType.nailboard) type = SheetType.multiLine;
    final template =
        sectionId == null ? sheet : sheet.copyWith(sectionId: sectionId);
    String number;
    try {
      number = nextPageNumber(project, template, subpage: subpage);
    } on EcadException catch (error) {
      reportLocalized(() => error.message);
      return;
    }
    final customName = name?.trim() ?? '';
    var page = Sheet(
      id: newId('sheet'),
      name:
          customName.isEmpty
              ? defaultSheetName(type, project.documentLanguage)
              : customName,
      nameSource:
          customName.isEmpty
              ? SheetNameSource.sheetType
              : SheetNameSource.custom,
      number: number,
      sectionId: template.sectionId,
      structure: sheet.structure,
      documentCode: sheet.documentCode,
      type: type,
      paperSizeMm: SizeMm.a4Landscape,
      report:
          type == SheetType.billOfMaterials
              ? const BomTableSpec(kind: BomReportKind.articles)
              : null,
    );
    final frame = resolveSheetFrame(project, page);
    SizeMm? paper;
    for (final candidate in [
      SizeMm.a4Landscape,
      SizeMm.a3Landscape,
      ...project.pages.map((existing) => existing.paperSizeMm),
    ]) {
      try {
        layoutFrameGeometry(candidate, frame);
        paper = candidate;
        break;
      } on EcadException catch (error) {
        if (error.code != 'invalid_frame_layout') rethrow;
      }
    }
    if (paper == null) {
      reportLocalized(() => l10n.theProjectFrameDoesNotFitThe);
      return;
    }
    page = page.copyWith(paperSizeMm: paper);
    if (formStarter && type == SheetType.form) {
      page = page.copyWith(
        graphics: SheetTemplates.blankForm(
          language: project.documentLanguage,
          contentBounds: frameContentUnits(
            page,
            layoutFrameGeometry(
              page.paperSizeMm,
              resolveSheetFrame(project, page),
            ),
          ),
        ),
      );
    }
    _insertSheet(
      [AddSheet(page)],
      page,
      () => l10n.newSheetAdded(type.label),
      after: subpage ? lastInSheetFamily(project, sheet).id : null,
    );
  }

  final String _clipboardInstanceId = newId('clipboard-owner');
  int _clipboardRequest = 0;
  String? _pendingCut;
  WireNumberTransfer? _pendingNumbers;
  String? _lastFragment;
  final _pastedIds = <String, Set<String>>{};
  bool _movingCut = false;
  ClipboardPlacement? _pastePreview;
  bool Function()? _pasteCurrent;
  ClipboardPlacement? get pastePreview =>
      (_pasteCurrent?.call() ?? false) ? _pastePreview : null;

  void beginLinkedBlock(LinkedPlacement placement) {
    final original = project;
    final id = activeSheetId;
    final generation = documentGeneration;
    setMode(CanvasMode.select);
    final request = _clipboardRequest;
    _pasteCurrent =
        () =>
            isDocumentCurrent(generation) &&
            identical(project, original) &&
            request == _clipboardRequest &&
            id == activeSheetId &&
            mode == CanvasMode.select &&
            !showingProposal;
    _pastePreview = ClipboardPlacement.linked(placement, sheet);
    reportLocalized(() => l10n.pasteSelectionMoveToPositionClickTo);
  }

  void cancelClipboardPreview({bool notify = false}) {
    _clipboardRequest++;
    _pastePreview = null;
    _movingCut = false;
    _pasteCurrent = null;
    if (notify && !_disposed) notifyListeners();
  }

  Future<void> copySelectionToClipboard({
    bool Function()? isActive,
    bool cut = false,
  }) async {
    if (cut && sheet.locked) {
      reportLocalized(lockedSheetError(sheet).text.render);
      return;
    }
    if (readOnly ||
        showingProposal ||
        ioBusy ||
        mode != CanvasMode.select ||
        viewport.hasActiveGesture ||
        pastePreview != null) {
      return;
    }
    final generation = documentGeneration, revision = project.revision;
    final sheetId = activeSheetId;
    final selection = {...selectedIds};
    final request = ++_clipboardRequest;
    bool current() =>
        request == _clipboardRequest &&
        !showingProposal &&
        !ioBusy &&
        mode == CanvasMode.select &&
        !viewport.hasActiveGesture &&
        setEquals(selection, selectedIds) &&
        isDocumentCurrent(generation) &&
        project.revision == revision &&
        activeSheetId == sheetId &&
        (isActive?.call() ?? true);
    try {
      final fragment = SchematicFragment.capture(
        cut: cut,
        project: project,
        sheet: sheet,
        selectedIds: selectedIds,
        sessionId: documentSessionId,
        instanceId: _clipboardInstanceId,
        generation: generation,
      );
      if (cut) {
        final ids = fragment.objectIds;
        if (AutoConnect.wires(sheet).any(
          (w) =>
              selection.contains(w.id) &&
              (!ids.contains(w.from.ownerId) || !ids.contains(w.to.ownerId)),
        )) {
          reportLocalized(() => l10n.cutWireEnds);
          return;
        }
      }
      final text = fragment.encode();
      await Clipboard.setData(ClipboardData(text: text));
      if (!current()) return;
      _pendingCut = null;
      _pendingNumbers = null;
      if (!cut) {
        reportLocalized(() => l10n.selectionCopiedToClipboard);
      } else {
        final transfer = WireNumberTransfer.capture(
          project,
          fragment.objectIds,
          fragment.moveId,
        );
        void keepCut() {
          _pendingCut = transfer == null ? text : null;
        }

        if (confirmBlockEdit(
          [
            for (final b in fragment.sheet.blocks) DetachBlock(sheet.id, b.id),
            ...fragment.cutConnections(project),
            ..._selectionDeletion(),
          ],
          () => l10n.selectionCut,
          expectedRevision: revision,
          cutNumbers: transfer,
          afterReviewed: keepCut,
        )) {
          keepCut();
        }
      }
    } catch (error) {
      if (current()) {
        reportLocalized(() => l10n.copyFailed(_clipboardError(error)));
      }
    }
  }

  Future<void> beginClipboardPaste({
    Future<Map<String, String>?> Function(EcadProject)? resolveCables,
    Future<Map<String, String>?> Function(PropertyTransfer)? resolveProperties,
    bool Function()? isActive,
    bool inPlace = false,
    bool asBlock = false,
  }) async {
    if (sheet.locked) {
      reportLocalized(lockedSheetError(sheet).text.render);
      return;
    }
    if (readOnly ||
        showingProposal ||
        ioBusy ||
        mode != CanvasMode.select ||
        viewport.hasActiveGesture) {
      return;
    }
    cancelClipboardPreview();
    final request = _clipboardRequest;
    final generation = documentGeneration, revision = project.revision;
    final sessionId = documentSessionId, sheetId = activeSheetId;
    bool current() =>
        request == _clipboardRequest &&
        isDocumentCurrent(generation) &&
        documentSessionId == sessionId &&
        project.revision == revision &&
        activeSheetId == sheetId &&
        !showingProposal &&
        !ioBusy &&
        mode == CanvasMode.select &&
        (isActive?.call() ?? true);
    notifyListeners();
    try {
      final content = await Clipboard.getData(Clipboard.kTextPlain);
      if (!current() || viewport.hasActiveGesture) return;
      final fragment = SchematicFragment.decode(content?.text ?? '');
      final local = fragment.belongsTo(
        sessionId,
        _clipboardInstanceId,
        generation,
      );
      final properties = fragment.transferTo(
        project,
        sheet,
        sameDocument: local,
      );
      var mapping = const <String, String>{};
      if (properties.requiresMapping && resolveProperties != null) {
        final choice = await resolveProperties(properties);
        if (!current() || choice == null) return;
        mapping = choice;
      }
      if (asBlock) {
        final block = fragment.independentBlock(
          project,
          sheet,
          sameDocument: local,
          propertyMapping: mapping,
        );
        _pasteCurrent = current;
        _pastePreview = block;
        reportLocalized(() => l10n.pasteSelectionMoveToPositionClickTo);
        return;
      }
      final originalIds = fragment.objectIds;
      final transfer =
          fragment.cut
              ? WireNumberTransfer.resume(project, fragment.moveId)
              : null;
      final move =
          (transfer != null ||
              local &&
                  _pendingCut != null &&
                  fragment.encode() == _pendingCut) &&
          fragment.data.components.every(
            (c) => project.componentById(c.id) != null,
          ) &&
          fragment.data.continuationLinks.every(
            (l) => project.continuationLinkById(l.id) != null,
          ) &&
          !project.pages.any(
            (page) =>
                page.devices.any((d) => originalIds.contains(d.id)) ||
                page.graphics.any((g) => originalIds.contains(g.id)) ||
                page.wires.any((w) => originalIds.contains(w.id)) ||
                page.corners.any((c) => originalIds.contains(c.id)) ||
                page.continuations.any((m) => originalIds.contains(m.id)),
          );
      var cableTargets = const <String, String>{};
      if (!local &&
          !asBlock &&
          resolveCables != null &&
          fragment.data.mountingLayouts.isEmpty &&
          fragment.data.components.any((c) => c.cable != null)) {
        final chosen = await resolveCables(fragment.data);
        if (!current() || chosen == null) return;
        cableTargets = chosen;
      }
      final placement = fragment.prepare(
        cableTargets: cableTargets,
        propertyMapping: mapping,
        move: move,
        project: project,
        target: sheet,
        sessionId: sessionId,
        instanceId: _clipboardInstanceId,
        generation: generation,
      );
      if (!current()) return;
      if (placement.isMounting) {
        if (executeEdit(
          placement.commandsAt(placement.anchor),
          () => l10n.pasteFromClipboard,
          expectedRevision: revision,
        )) {
          select(placement.selectedIds);
        }
        return;
      }
      if (_lastFragment != fragment.sheet.id) {
        _lastFragment = fragment.sheet.id;
        _pastedIds.clear();
      }
      final previous = _pastedIds[sheetId];
      if (previous != null) previous.retainAll(_selectableIds);
      final firstOnAnotherSheet =
          (!local || fragment.sourceSheetId != sheetId) &&
          (previous == null || previous.isEmpty);
      _movingCut = move;
      _pendingNumbers = move ? transfer : null;
      _pasteCurrent = current;
      _pastePreview = placement;
      if (inPlace || firstOnAnotherSheet) {
        if (placement.previewAt(placement.anchor).fitsDrawingArea) {
          if (placeClipboard(placement.anchor)) return;
          if (inPlace || !current()) {
            cancelClipboardPreview(notify: true);
            return;
          }
        } else if (inPlace) {
          cancelClipboardPreview();
          reportLocalized(() => l10n.copyOutsideSheet);
          return;
        }
      }
      reportLocalized(() => l10n.pasteSelectionMoveToPositionClickTo);
    } catch (error) {
      if (current()) {
        reportLocalized(() => l10n.pasteFailed(_clipboardError(error)));
      }
    }
  }

  bool placeClipboard(Vec2 position) {
    final placement = pastePreview;
    if (placement == null) {
      cancelClipboardPreview(notify: true);
      return false;
    }
    final moving = _movingCut;
    final revision = project.revision;
    try {
      final commands = placement.commandsAt(position);
      void finishPaste() {
        if (moving) {
          _pendingCut = null;
          _pendingNumbers = null;
        }
        if (!placement.isBlock) {
          (_pastedIds[activeSheetId] ??= {}).addAll(placement.selectedIds);
        }
        select(placement.selectedIds);
      }

      if (confirmBlockEdit(
        commands,
        () =>
            placement.link != null
                ? l10n.blockPlace
                : placement.isBlock
                ? l10n.pasteIndependentBlock
                : l10n.pasteFromClipboard,
        expectedRevision: revision,
        pasteNumbers: moving ? _pendingNumbers : null,
        afterReviewed: finishPaste,
      )) {
        finishPaste();
        return true;
      }
    } catch (error) {
      if (error is! EcadException || error.code != 'block_wiring_changed') {
        cancelClipboardPreview();
      }
      reportLocalized(() => l10n.pasteFailed(_clipboardError(error)));
    }
    return false;
  }

  String _clipboardError(Object error) => switch (error) {
    FormatException e => e.message,
    EcadException e => e.message,
    _ => l10n.systemClipboardUnavailable,
  };

  void duplicateSelection({({int count, Vec2 step})? multiple}) {
    if (sheet.locked) {
      reportLocalized(lockedSheetError(sheet).text.render);
      return;
    }
    if (selectedIds.isEmpty ||
        showingProposal ||
        ioBusy ||
        viewport.hasActiveGesture ||
        pastePreview != null) {
      return;
    }
    try {
      if (multiple == null) {
        confirmBlockEdit(
          duplicateSchematicSelection(project, sheet, selectedIds),
          () => l10n.selectionDuplicated,
        );
      } else {
        final batch = multipleSchematicCopies(
          project,
          sheet,
          selectedIds,
          multiple.count,
          multiple.step,
        );
        if (confirmBlockEdit(
          batch.commands,
          () => l10n.multipleCopiesCreated,
        )) {
          select(batch.selectedIds);
        }
      }
    } on FormatException catch (error) {
      reportLocalized(() => error.message);
    } on EcadException catch (error) {
      reportLocalized(() => error.message);
    }
  }

  ProjectResolver get resolver => ProjectResolver(project);
  EcadProject? _bomSnapshot;
  BomProjection? _bom;
  BomProjection get bom {
    if (!identical(_bomSnapshot, project)) {
      _bomSnapshot = project;
      _bom = buildBom(project);
    }
    return _bom!;
  }

  Component componentFor(Device device) =>
      project.componentById(device.componentId)!;
  MountingLayout? get activeLayout =>
      sheet.mountingView == null
          ? null
          : project.mountingLayoutById(sheet.mountingView!.layoutId);
  Iterable<MountingPlacement> get _visiblePlacements sync* {
    final layout = activeLayout;
    if (layout == null || sheet.mountingView!.projection.holesOnly) return;
    for (final p in layout.placements) {
      final bounds = resolver.mountingBounds(p);
      if (bounds != null && visibleInMountingView(bounds, sheet)) yield p;
    }
  }

  List<MountingPlacement> get selectedPlacements =>
      _visiblePlacements.where((p) => selectedIds.contains(p.id)).toList();
  List<ContinuationMarker> get selectedMarkers =>
      sheet.continuations.where((m) => selectedIds.contains(m.id)).toList();

  String nextSheetNumber() => nextPageNumber(project, sheet);

  bool saveArticle(Article article) => executeEdit([
    if (project.articleById(article.id) == null)
      AddArticle(article)
    else
      UpdateArticle(article),
  ], () => l10n.articleSaved);
  bool saveComponent(Component component) => confirmBlockEdit([
    if (project.componentById(component.id) == null)
      AddComponent(component)
    else
      UpdateComponent(component),
  ], () => l10n.componentSaved);

  Component? duplicateInventoryComponent(Component source) {
    final terminals = {
      for (final t in source.electrical?.terminals ?? <ComponentTerminal>[])
        t.id: newId('terminal'),
    };
    final electrical = source.electrical;
    final prefix =
        RegExp(r'^[A-Za-z]+')
            .firstMatch(
              source.reference?.localDesignation ??
                  (source.designation ?? 'A').replaceFirst(RegExp(r'^-'), ''),
            )
            ?.group(0) ??
        'A';
    final commands = <EcadCommand>[];
    TerminalAssignment? terminal;
    if (source.terminal case final original?) {
      var strip = project.terminalStripById(original.stripId);
      if (strip?.reference.context != sheet.structure) strip = _defaultStrip;
      if (strip == null) {
        strip = _newStrip();
        commands.add(AddTerminalStrip(strip));
      }
      terminal = original.copyWith(
        order: null,
        stripId: strip.id,
        number: LocalDesignationSequence(project).takeTerminal(
          strip,
          levels: source.electrical!.functions.map((f) => f.level),
        ),
      );
    }
    final copy = source.copyWith(
      id: newId('component'),
      designationProtected: false,
      designation: null,
      reference:
          terminal == null && source.designation != null
              ? ComponentReference(
                context: sheet.structure,
                manual: const [],
                localDesignation: nextLocalDesignation(
                  project,
                  sheet.structure,
                  project.designationProfile.prefix(
                    source.designationClass,
                    prefix,
                  ),
                ),
              )
              : null,
      terminal: terminal,
      electrical:
          electrical == null
              ? null
              : ElectricalModel(
                terminals: [
                  for (final t in electrical.terminals)
                    t.copyWith(id: terminals[t.id]),
                ],
                functions: [
                  for (final f in electrical.functions)
                    f.copyWith(
                      id: newId('function'),
                      terminalIds:
                          f.terminalIds.map((id) => terminals[id]!).toList(),
                    ),
                ],
              ),
    );
    commands.add(AddComponent(copy));
    return executeEdit(commands, () => l10n.newPhysicalComponentCreated)
        ? copy
        : null;
  }

  bool updateSheet(Sheet value) =>
      executeEdit([UpdateSheet(value)], () => l10n.sheetPropertiesSaved);

  bool renameStructureBranch(
    StructureAspect aspect,
    List<String> prefix,
    List<String> replacement, {
    int? expectedRevision,
  }) => executeEdit(
    [RenameStructureBranch(aspect, prefix, replacement)],
    () => l10n.structureBranchRenamed,
    expectedRevision: expectedRevision,
  );

  void deleteSheet() => confirmBlockEdit([
    DeleteSheet(sheet.id),
  ], () => l10n.sheetRemovedComponentsRetained);

  void toggleSheetLock(String id) {
    final page = project.sheetById(id);
    if (page == null) return;
    if (!executeEdit(
      [SetSheetLocked(id, !page.locked)],
      () => l10n.sheetLockChanged,
      expectedRevision: project.revision,
    )) {
      return;
    }
    if (id == activeSheetId && !page.locked) cancelTool();
    final designation = fullPageDesignation(page);
    reportLocalized(
      () =>
          page.locked
              ? l10n.sheetUnlockedStatus(designation)
              : l10n.sheetLockedStatus(designation),
    );
  }

  bool _insertSheet(
    List<EcadCommand> edits,
    Sheet page,
    LocalizedText label, {
    String? after,
  }) {
    final ids = project.pages.map((s) => s.id).toList();
    var index = after == null ? ids.length : ids.indexOf(after) + 1;
    if (after == null && project.sections.isNotEmpty) {
      final order = [
        '',
        for (final section in SheetOrganizer(project).tree.ordered) section.id,
      ];
      final ranks = {for (final (i, id) in order.indexed) id: i};
      final rank = ranks[page.sectionId]!;
      final next = project.pages.indexWhere((p) => ranks[p.sectionId]! > rank);
      if (next >= 0) index = next;
    }
    if (!confirmBlockEdit([
      ...edits,
      if (index < ids.length) ReorderSheets(ids..insert(index, page.id)),
    ], label)) {
      return false;
    }
    if (after != null) _documentOrder = true;
    setSheet(page.id);
    return true;
  }

  bool attachDocument(SheetDocument document, {String? replaceId}) {
    final current = replaceId == null ? null : project.sheetById(replaceId);
    if (current?.document != null) {
      final page = current!;
      return executeEdit([
        UpdateSheet(
          page.copyWith(
            name:
                page.name == page.document!.title ? document.title : page.name,
            document: document,
            graphics: [document.caption(page.graphics.single.id)],
          ),
        ),
      ], () => l10n.sheetDocumentReplaced);
    }
    try {
      final page = Sheet(
        id: newId('sheet'),
        name: document.title,
        number: nextPageNumber(project, sheet),
        sectionId: sheet.sectionId,
        structure: sheet.structure,
        documentCode: sheet.documentCode,
        type: SheetType.form,
        document: document,
        graphics: [document.caption(newId('graphic'))],
        frame: const FrameChoice.none(),
      );
      return _insertSheet(
        [AddSheet(page)],
        page,
        () => l10n.sheetDocumentAdded,
        after: sheet.id,
      );
    } on EcadException catch (e) {
      reportLocalized(() => e.message);
      return false;
    }
  }

  bool saveSheetTemplate(String id, String name) {
    final source = project.sheetById(id);
    if (source == null || source.harnessId != null) return false;
    return confirmBlockEdit([
      AddSheetTemplate(SheetTemplates.capture(project, source, name)),
    ], () => l10n.sheetTemplateSaved);
  }

  bool deleteSheetTemplate(String id) => confirmBlockEdit([
    DeleteSheetTemplate(id),
  ], () => l10n.sheetTemplateDeleted);

  bool get canReceiveSheet =>
      !readOnly &&
      !ioBusy &&
      !showingProposal &&
      !viewport.hasActiveGesture &&
      pastePreview == null;

  bool copySheetFrom(
    EcadProject origin,
    String sheetId, {
    Map<String, String> cableTargets = const {},
    Map<String, String> propertyMapping = const {},
  }) {
    final source = origin.sheetById(sheetId);
    if (source == null ||
        source.type == SheetType.cabinetLayout ||
        source.harnessId != null ||
        !canReceiveSheet) {
      return false;
    }
    try {
      return _insertTemplate(
        SheetTemplates.capture(origin, source, source.name),
        propertyMapping: propertyMapping,
        sourceNumber: SheetOrganizer(origin).tree.localNumber(source),
        cableTargets: cableTargets,
      );
    } on Exception catch (error) {
      reportLocalized(() => errorText(error));
      return false;
    }
  }

  bool insertSheetTemplate(
    SheetTemplate template, {
    Map<String, String> propertyMapping = const {},
  }) => _insertTemplate(template, propertyMapping: propertyMapping);

  bool _insertTemplate(
    SheetTemplate template, {
    Map<String, String> cableTargets = const {},
    String? sourceNumber,
    Map<String, String> propertyMapping = const {},
  }) {
    try {
      requireValidProject(template.content);
      final source = template.sheet;
      final commands = <EcadCommand>[];
      String includeFrame(FrameTemplate frame) {
        final existing = project.frameTemplateById(frame.id);
        if (existing == null) {
          commands.add(AddFrameTemplate(frame));
          return frame.id;
        }
        if (identical(existing, frame)) return existing.id;
        final resolved = copyFrameDefinition(frame, project.documentLanguage);
        final definitions = {
          jsonEncode(frame),
          if (resolved.name != frame.name)
            jsonEncode(resolved.copyWith(id: frame.id)),
        };
        for (final item in project.frameTemplates) {
          if (definitions.contains(jsonEncode(item.copyWith(id: frame.id)))) {
            return item.id;
          }
        }
        commands.add(AddFrameTemplate(resolved));
        return resolved.id;
      }

      final scoped = source.copyWith(sectionId: sheet.sectionId);
      final target = scoped.copyWith(
        id: newId('sheet'),
        profileId: SheetTemplates.copyProfile(project, template, commands),
        frame: SheetTemplates.copyFrame(template.content, source, includeFrame),
        number: nextPageNumber(project, scoped, preferred: sourceNumber),
      );
      commands.addAll(
        SheetTemplates.copyContents(
          project,
          source,
          target,
          origin: template.content,
          cableTargets: cableTargets,
          sameDocument: sourceNumber == null,
          propertyMapping: propertyMapping,
        ),
      );
      final inserted = _insertSheet(
        commands,
        target,
        () =>
            sourceNumber == null
                ? l10n.sheetTemplateInserted
                : l10n.sheetCopiedToProject,
        after: sheet.id,
      );
      if (inserted && sourceNumber != null) {
        _reportCopiedDesignations(template.content);
      }
      return inserted;
    } on Exception catch (error) {
      reportLocalized(() => errorText(error));
      return false;
    }
  }

  void _reportCopiedDesignations(EcadProject original) {
    final previous = ProjectResolver(original), current = resolver;
    final changes = <String>{};
    for (final (i, device) in original.pages.single.devices.indexed) {
      final from = previous.fullDesignation(
        previous.components[device.componentId]!,
      );
      final to = current.fullDesignation(
        current.components[sheet.devices[i].componentId]!,
      );
      if (from != to) changes.add('$from → $to');
      if (changes.length > 3) break;
    }
    if (changes.isNotEmpty) {
      final text = [...changes.take(3), if (changes.length > 3) '…'].join(', ');
      reportLocalized(() => l10n.copiedSheetDesignations(text));
    }
  }

  bool duplicateSheet({String? sheetId}) {
    final source = project.sheetById(sheetId ?? activeSheetId);
    if (source == null) return false;
    try {
      final page = source.copyWith(
        id: newId('sheet'),
        number: nextPageNumber(project, source),
        locked: false,
      );
      return _insertSheet(
        SheetTemplates.copyContents(project, source, page),
        page,
        () => l10n.sheetDuplicated,
        after: source.id,
      );
    } on Exception catch (error) {
      reportLocalized(() => errorText(error));
      return false;
    }
  }

  bool arrangeSheets(
    ArrangeSheets Function(SheetOrganizer) build,
    LocalizedText label,
  ) {
    try {
      final command = build(SheetOrganizer(project));
      if (!command.changes(project)) return false;
      if (!executeEdit([command], label)) return false;
      showDocumentOrder(true);
      return true;
    } on EcadException catch (error) {
      reportLocalized(() => error.message);
      return false;
    }
  }

  bool moveSheet(String id, {String? before, String? sectionId}) {
    final source = project.sheetById(id);
    if (source == null || before == id || source.locked) return false;
    final target =
        sectionId ??
        (before == null
            ? source.sectionId
            : project.sheetById(before)?.sectionId);
    if (target == null) return false;
    return arrangeSheets(
      (o) => o.movePage(id, target, before: before),
      () => l10n.sheetOrderChanged,
    );
  }

  void reorderSheet(int delta) {
    final pages = project.pages;
    final index = pages.indexOf(sheet);
    final next = index + delta;
    if (next < 0 || next >= pages.length) return;
    final target = next > index ? next + 1 : next;
    moveSheet(
      sheet.id,
      before: target == pages.length ? null : pages[target].id,
    );
  }

  bool addOccurrence(
    Component component, {
    String? functionId,
    DeviceKind? kind,
    Map<String, String>? bindings,
    Set<String>? blockTerminals,
    Vec2? position,
    OccurrenceMode mode = OccurrenceMode.wiring,
    String? sheetId,
  }) {
    final sheet = project.sheetById(sheetId ?? activeSheetId);
    final currentComponent = project.componentById(component.id);
    if (sheet == null || currentComponent == null) return false;
    component = currentComponent;
    if (kind != null && definitionFor(kind).isLogical) return false;
    if (component.terminal != null) {
      if (kind != null && !definitionFor(kind).isTerminal) {
        _setStatus(() => l10n.aTerminalHasOneConductiveFunctionUse);
        notifyListeners();
        return false;
      }
      functionId ??= component.electrical!.functions.first.id;
      kind ??=
          project.pages
              .expand((s) => s.devices)
              .where(
                (d) =>
                    d.componentId == component.id && d.functionId == functionId,
              )
              .firstOrNull
              ?.kind ??
          component.electrical!.functionById(functionId)?.symbolKind ??
          DeviceKind.terminal;
      if (project.pages.any(
        (s) =>
            project.analyses(s) &&
            s.devices.any(
              (d) =>
                  d.componentId == component.id &&
                  d.functionId == functionId &&
                  d.mode == OccurrenceMode.wiring,
            ),
      )) {
        mode = OccurrenceMode.reference;
      }
    }
    if (kind != null &&
        definitionFor(kind).isTerminal &&
        component.terminal == null) {
      _setStatus(() => l10n.useTheTerminalToolForAFeed);
      notifyListeners();
      return false;
    }
    final electrical = component.electrical ?? ElectricalModel();
    final commands = <EcadCommand>[];
    SymbolSpec symbol;
    if (functionId == null) {
      if (kind == null) {
        final function = ComponentFunction.fromSymbol(
          id: newId('function'),
          kind: null,
        );
        functionId = function.id;
        commands.add(
          UpdateComponent(
            component.copyWith(
              electrical: electrical.copyWith(
                functions: [...electrical.functions, function],
              ),
            ),
          ),
        );
        symbol = PortBlockSpec(width: 160, height: 120);
      } else {
        final seed = createBuiltinComponent(
          componentId: component.id,
          deviceId: newId('device'),
          kind: kind,
          designation: component.designation!,
          position: position ?? Vec2.zero,
        );
        functionId = seed.device.functionId;
        final connector = Connector.of(component);
        if (connector != null && connector.kind == kind) {
          commands.add(connector.insertPin(seed.component.electrical!));
        } else {
          final occupied =
              electrical.terminals
                  .map((t) => referenceKey(t.designation))
                  .toSet();
          final terminals =
              seed.component.electrical!.terminals.map((t) {
                var label = t.designation;
                for (var n = 2; occupied.contains(referenceKey(label)); n++) {
                  label = '${t.designation}.$n';
                }
                occupied.add(referenceKey(label));
                return t.copyWith(designation: label);
              }).toList();
          commands.add(
            UpdateComponent(
              component.copyWith(
                electrical: electrical.copyWith(
                  terminals: [...electrical.terminals, ...terminals],
                  functions: [
                    ...electrical.functions,
                    ...seed.component.electrical!.functions,
                  ],
                ),
              ),
            ),
          );
        }
        symbol = seed.device.symbol;
      }
    } else {
      final function = electrical.functionById(functionId);
      if (function == null) {
        _setStatus(() => l10n.theOriginalElectricalFunctionNoLongerExists);
        notifyListeners();
        return false;
      }
      if (kind == DeviceKind.terminal) {
        if (function.terminalIds.length != 1) return false;
        symbol = TerminalSymbolSpec(
          terminalId: function.terminalIds.single,
          sides: terminalSides,
        );
      } else if (kind == null) {
        final ids =
            function.terminalIds
                .where((id) => blockTerminals?.contains(id) ?? true)
                .toList();
        if (blockTerminals != null &&
            (blockTerminals.length != ids.length ||
                ids.isEmpty && function.terminalIds.isNotEmpty)) {
          _setStatus(() => Msg.invalidBlockSelection.render());
          notifyListeners();
          return false;
        }
        symbol = PortBlockSpec(
          width: 160,
          height: (ids.length * 28.0 + 28).clamp(120, 1200),
          ports: [
            for (final (i, id) in ids.indexed)
              BlockPort(
                id: newId('port'),
                terminalId: id,
                side: PortSide.left,
                fraction: (i + 1) / (ids.length + 1),
              ),
          ],
        );
      } else {
        final definition = definitionFor(kind);
        final ports = definition.ports;
        if ((definition.isFeedthrough ? 1 : ports.length) !=
            function.terminalIds.length) {
          _setStatus(() => l10n.theTerminalCountDoesNotMatchThe);
          notifyListeners();
          return false;
        }
        try {
          symbol = occurrenceSymbol(function, kind, bindings);
        } on EcadException catch (error) {
          _setStatus(() => error.message);
          notifyListeners();
          return false;
        }
      }
    }
    var device = Device(
      id: newId('device'),
      componentId: component.id,
      functionId: functionId,
      symbol: symbol,
      position: position?.snapped(SchematicCanvas.gridSpacing) ?? Vec2.zero,
      mode: mode,
    );
    if (position == null) {
      final updated =
          commands.whereType<UpdateComponent>().firstOrNull?.component;
      final current =
          updated == null
              ? resolver
              : ProjectResolver(
                project.copyWith(
                  components: [
                    for (final c in project.components)
                      c.id == updated.id ? updated : c,
                  ],
                ),
              );
      Vec2? free;
      try {
        free = SchematicOccupancy(
          sheet,
          current,
        ).freeOccurrencePosition(device);
      } on EcadException catch (error) {
        reportLocalized(() => error.message);
        return false;
      }
      if (free == null) {
        reportLocalized(() => noSpaceMessage);
        return false;
      }
      device = device.copyWith(position: free);
    }
    if (!executeEdit([
      ...commands,
      AddDevice(sheet.id, device),
    ], () => l10n.anotherComponentViewInserted)) {
      return false;
    }
    if (sheet.id == activeSheetId) {
      select({device.id});
      setPanel(SidePanel.properties);
    }
    return true;
  }

  bool addContinuation({
    required Vec2 position,
    required String label,
    String? linkId,
    ContinuationGlyph glyph = ContinuationGlyph.arrow,
    PortSide direction = PortSide.left,
  }) {
    final marker = ContinuationMarker(
      id: newId('marker'),
      linkId: linkId ?? newId('link'),
      position: position,
      glyph: glyph,
      direction: direction,
    );
    try {
      if (!executeEdit(
        continuationEditCommands(
          project,
          sheetId: sheet.id,
          marker: marker,
          isNewMarker: true,
          label: label,
          createLink: linkId == null,
        ),
        () => l10n.continuationInserted,
      )) {
        return false;
      }
    } on EcadException catch (error) {
      reportLocalized(() => error.message);
      return false;
    }
    select({marker.id});
    return true;
  }

  bool configureMounting({
    MountingLayout? layout,
    required double width,
    required double height,
    required double scale,
    Vec2 origin = Vec2.zero,
    RectUnits? viewport,
    bool surfaceDimensions = true,
    bool componentDimensions = false,
    MountingProjection? projection,
    bool? showMeasures,
  }) {
    final next =
        layout?.copyWith(widthMm: width, heightMm: height) ??
        MountingLayout(
          id: newId('layout'),
          name: sheet.name,
          widthMm: width,
          heightMm: height,
        );
    return executeEdit([
      if (layout == null)
        AddMountingLayout(next)
      else if (layout.widthMm != width || layout.heightMm != height)
        UpdateMountingLayout(next),
      UpdateSheet(
        sheet.copyWith(
          mountingView: MountingView(
            layoutId: next.id,
            originMm: origin,
            viewport:
                viewport ??
                sheet.mountingView?.viewport ??
                defaultMountingViewport(
                  project,
                  sheet,
                  surfaceDimensions: surfaceDimensions,
                ),
            scaleDenominator: scale,
            projection:
                projection ??
                sheet.mountingView?.projection ??
                MountingProjection.front,
            showMeasures:
                showMeasures ?? sheet.mountingView?.showMeasures ?? true,
            showSurfaceDimensions: surfaceDimensions,
            showComponentDimensions: componentDimensions,
          ),
        ),
      ),
    ], () => l10n.mountingViewSaved);
  }

  bool placeComponent(String componentId, Vec2 centerMm) => addPlacement(
    MountingPlacement(
      id: newId('placement'),
      componentId: componentId,
      centerMm: centerMm,
    ),
  );

  bool addPlacement(MountingPlacement placement) {
    final layout = activeLayout;
    if (layout == null) return false;
    if (!executeEdit([
      UpdateMountingLayout(
        layout.copyWith(placements: [...layout.placements, placement]),
      ),
    ], () => l10n.componentPlacedInMm)) {
      return false;
    }
    select({placement.id});
    setPanel(SidePanel.properties);
    return true;
  }

  bool updatePlacement(MountingPlacement placement) {
    final layout = activeLayout;
    if (layout == null) return false;
    return executeEdit([
      UpdateMountingLayout(
        layout.copyWith(
          placements: [
            for (final p in layout.placements)
              p.id == placement.id ? placement : p,
          ],
        ),
      ),
    ], () => l10n.mountingPositionUpdated);
  }

  bool _showLoadedProject(DocumentIoResult result) {
    final feedback = switch (result) {
      DocumentIoResult.opened => _SaveFeedback.opened,
      DocumentIoResult.restored => _SaveFeedback.restored,
      DocumentIoResult.restoredWithConflict =>
        _SaveFeedback.restoredWithConflict,
      DocumentIoResult.openedAfterRecoveryError =>
        _SaveFeedback.openedAfterRecoveryError,
      _ => null,
    };
    if (feedback == null) return false;
    _resetDocumentView();
    if (result == DocumentIoResult.restored &&
        _saveGuard.mayBeOutdated(documentSessionId, project.revision)) {
      _interruptedRecovery = project.revision;
    }
    _reportSave(feedback);
    if (result == DocumentIoResult.restoredWithConflict) {
      _autosavedProject = project;
      _saveState = _SaveState.savedLocally;
      _recoveredConflict = true;
    }
    _scheduleAutosave();
    return true;
  }

  void _resetDocumentView() {
    _detachMcp();
    _saveGuard.clear();
    _interruptedRecovery = null;
    viewport.resetCoordinates();
    viewport.clearViews();
    _startupFailed = false;
    lastOpenError = null;
    _persistable = true;
    _clearSaveIssues();
    cancelClipboardPreview();
    _pendingCut = null;
    _pendingNumbers = null;
    _lastFragment = null;
    _pastedIds.clear();
    _autosaving = null;
    _autosavedProject = null;
    _saveState = readOnly ? _SaveState.noChanges : _SaveState.saving;
    _requestId++;
    activeSheetId = project.pages.first.id;
    _terminalStripId = null;
    selectedIds = {};
    _documentOrder = project.sections.isNotEmpty;
    showGrid = project.pages.first.sourcePage == null;
    mode = CanvasMode.select;
    placingKind = null;
    placingSymbol = null;
    proposal = null;
    placingContinuationLinkId = null;
    placingContinuationPairGroup = null;
    placingContinuationGlyph = ContinuationGlyph.arrow;
    placingContinuationLabel = '';
    _proposalPreview = null;
    showingProposal = false;
    _clearPropertyDrafts();
    assistantDraft = '';
    conversation.clear();
    findings.update(project, reset: true);
    diagnosticsVisible = readOnly;
    busy = false;
  }

  void newProject({bool demo = false}) {
    _session.replace(demo ? DemoProject.create() : _emptyProject());
    _resetDocumentView();
    _setStatus(() => demo ? l10n.exampleProjectOpened : l10n.newProjectCreated);
    _changed();
    viewport.fit(record: false);
  }

  Future<bool> openProject({bool importPdf = false, String? path}) async {
    if (_disposed || ioBusy) return false;
    final generation = _documentGeneration;
    ioBusy = true;
    notifyListeners();
    try {
      final result = await _session.open(
        path: path,
        importProject: importPdf ? importer.importPdf : null,
      );
      if (result != DocumentIoResult.opened) {
        if (_isCurrentDocument(generation)) {
          _setStatus(
            () =>
                result == DocumentIoResult.canceled
                    ? l10n.openCancelled
                    : l10n.openingPostponedBecauseTheProjectChangedDuring,
          );
        }
        return false;
      }
      if (!_isCurrentDocument(generation + 1)) return false;
      _resetDocumentView();
      if (importPdf && importer.warningMessages.isNotEmpty) {
        final warnings = List.of(importer.warningMessages);
        conversation.add(
          ConversationEntry.localized(
            () => warnings.map((render) => render()).join('\n\n'),
            detail: () => l10n.pdfImportReport,
          ),
        );
        sidePanel = SidePanel.assistant;
      }
      final pages = project.pages.length;
      _setStatus(
        () =>
            importPdf
                ? l10n.pdfConvertedSheetsGraphicsWithoutElectricalConnections(
                  pages,
                )
                : l10n.projectOpened,
      );
      _changed();
      viewport.fit(record: false);
      return true;
    } catch (error) {
      if (_isCurrentDocument(generation)) {
        lastOpenError = error;
        _setStatus(() => l10n.openFailed(errorText(error)));
      }
      return false;
    } finally {
      ioBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> restoreWorkingCopy(String sessionId) async {
    if (_disposed || ioBusy) return false;
    final generation = _documentGeneration;
    ioBusy = true;
    notifyListeners();
    try {
      final result = await _session.restore(recoveryId: sessionId);
      if (!_isCurrentDocument(generation + 1) || !_showLoadedProject(result)) {
        return false;
      }
      viewport.fit(record: false);
      return true;
    } catch (error) {
      if (_isCurrentDocument(generation)) {
        _setStatus(() => l10n.recoveryFailed(errorText(error)));
      }
      return false;
    } finally {
      ioBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> continueLocally() async {
    final generation = _documentGeneration;
    while (_autosaving != null) {
      await _autosaving;
    }
    if (!_isCurrentDocument(generation) || ioBusy || !canContinueLocally) {
      return false;
    }
    ioBusy = true;
    notifyListeners();
    try {
      if (!await _session.continueLocally(
        storageConflict: _autosaveFailure?.cause is ProjectStorageConflict,
      )) {
        return false;
      }
      _detachMcp();
      _autosavedProject = project;
      _saveGuard.clear();
      _clearSaveIssues();
      _saveState = _SaveState.savedLocally;
      _setStatus(() => l10n.projectSavedOnThisDevice);
      return true;
    } catch (error) {
      if (_isCurrentDocument(generation)) {
        _autosaveFailure = _SaveIssue(error, local: true);
        _reportSave(_SaveFeedback.error);
      }
      return false;
    } finally {
      ioBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> exportProjectCopy({
    Iterable<String> Function()? protectedPaths,
  }) async {
    if (_disposed || ioBusy) return false;
    final generation = _documentGeneration;
    ioBusy = true;
    notifyListeners();
    try {
      final result = await _session.exportCopy(protectedPaths: protectedPaths);
      if (!_isCurrentDocument(generation)) return false;
      _setStatus(
        () =>
            result == DocumentIoResult.saved
                ? l10n.projectCopyCreated
                : l10n.copyCancelled,
      );
      return result == DocumentIoResult.saved;
    } catch (error) {
      if (_isCurrentDocument(generation)) {
        _setStatus(() => l10n.couldNotCreateCopy(errorText(error)));
      }
      return false;
    } finally {
      ioBusy = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<List<CoreText>> exportProject({
    required bool pdf,
    required ExportOptions options,
  }) => _export(
    pdf ? 'PDF' : 'SVG',
    () => pdf ? l10n.preparingPdf : l10n.preparingSvg,
    (onWarning) =>
        pdf
            ? exporter.savePdf(project, options: options, onWarning: onWarning)
            : exporter.saveSvg(project, options: options, onWarning: onWarning),
  );

  bool get canExportReport => !readOnly && !ioBusy && sheet.report != null;

  Future<void> exportReportCsv() async {
    if (!canExportReport) return;
    final snapshot = project;
    final sheetId = sheet.id;
    await _export(
      'CSV',
      () => l10n.preparingCsv,
      (_) => exporter.saveCsv(snapshot, sheetId: sheetId),
    );
  }

  Future<List<CoreText>> _export(
    String format,
    LocalizedText preparing,
    Future<String?> Function(void Function(CoreText)) save,
  ) async {
    if (_disposed || ioBusy) return const [];
    final generation = _documentGeneration;
    final warnings = <CoreText>[];
    ioBusy = true;
    _setStatus(preparing);
    notifyListeners();
    try {
      final path = await save(warnings.add);
      if (_isCurrentDocument(generation)) {
        _setStatus(
          () =>
              path == null ? l10n.exportCancelled : l10n.exportComplete(format),
        );
        if (path != null) return warnings;
      }
    } catch (error) {
      if (_isCurrentDocument(generation)) {
        _setStatus(() => l10n.exportFailed(errorText(error)));
      }
    } finally {
      ioBusy = false;
      if (!_disposed) notifyListeners();
    }
    return const [];
  }

  void showDiagnostics() {
    diagnosticsVisible = true;
    notifyListeners();
  }

  Future<void> validate() async {
    final source = project;
    final status = statusGeneration;
    showDiagnostics();
    await findings.refresh();
    if (_disposed ||
        !identical(source, project) ||
        statusGeneration != status) {
      return;
    }
    if (findings.current?.failure case final failure?) {
      reportLocalized(() => failure.render());
      return;
    }
    final counts = _diagnosticCounts();
    _setStatus(
      diagnostics.isEmpty
          ? () => l10n.projectStructureIsValid
          : () => l10n.validation(counts()),
    );
    notifyListeners();
  }

  void hideDiagnostics() {
    diagnosticsVisible = false;
    notifyListeners();
  }

  LocalizedText _diagnosticCounts() {
    final FindingsResult(:errors, :warnings, :info) = findings.current!;
    return () => l10n.errorsWarnings(
      errors,
      warnings,
      info == 0 ? '' : l10n.infoCount(info),
    );
  }

  LocalizedText _validationMessage() {
    if (findings.current?.failure case final failure?) {
      return () => failure.render();
    }
    final counts = _diagnosticCounts();
    final lookup = resolver;
    final entries = [
      for (final item in diagnostics.take(6)) findingLabel(lookup, item),
    ];
    final more = diagnostics.length - entries.length;
    return () => [
      l10n.validationComplete(counts()),
      for (final entry in entries) '• ${entry()}',
      if (more > 0) l10n.moreResultsInTheValidationPanel(more),
      l10n.validationChecksDocumentStructureAndConnectionsIt,
    ].join('\n');
  }

  bool _isCurrentDocument(int generation) =>
      !_disposed && generation == _documentGeneration;

  Future<void> configureAi(
    AiProviderSettings settings, {
    required bool enabled,
  }) async {
    settings.validate();
    aiSettings = settings;
    useOllama = enabled;
    notifyListeners();
    try {
      await persistence.saveAiSettings(settings);
    } catch (_) {
      _setStatus(() => l10n.settingsActiveForThisSession);
      if (!_disposed) notifyListeners();
    }
  }

  Future<AssistantProposal?> _localProposal(String prompt, int request) async {
    final snapshot = project;
    final steps = assistant.proposeSteps(
      prompt,
      project: snapshot,
      sheetId: activeSheetId,
      selectedDeviceIds: selectedDevices.map((d) => d.id).toSet(),
    );
    final clock = Stopwatch();
    for (final step in steps) {
      if (step != null) return step;
      if (clock.isRunning && clock.elapsedMicroseconds < 4000) continue;
      await Future<void>.delayed(Duration.zero);
      if (_disposed || request != _requestId || !identical(snapshot, project)) {
        return null;
      }
      clock
        ..reset()
        ..start();
    }
    return null;
  }

  Future<void> sendPrompt(String input) async {
    final prompt = input.trim();
    if (_disposed || prompt.isEmpty || busy) return;
    if (mcpProposal != null) {
      _setStatus(() => l10n.mcpReviewFirst);
      notifyListeners();
      return;
    }
    final request = ++_requestId;
    final requestSettings = aiSettings;
    _blockReview = null;
    conversation.add(ConversationEntry(prompt, isUser: true));
    final preview = useOllama ? null : AssistantService.parsePreview(input);
    if (preview == null) {
      proposal = null;
      _proposalPreview = null;
      showingProposal = false;
    }
    busy = true;
    sidePanel = SidePanel.assistant;
    notifyListeners();
    try {
      if (preview != null) {
        final revision = project.revision;
        var data = await preview.runInEditor(
          project,
          activeSheetId,
          selectedDevices.map((d) => d.id).toSet(),
        );
        if (_disposed || request != _requestId) return;
        if (project.revision != revision) {
          data = AssistantPreview.failure(
            project,
            EcadException(
              Msg.revisionMismatch(revision, project.revision),
              code: 'stale_revision',
            ),
          );
        }
        if (data case {
          'valid': false,
          'code': 'block_text_conflict',
          'confirmation': {'kind': 'block_text', 'instanceId': final String id},
        }) {
          _offerBlockReview(id);
        }
        final text = jsonEncode(data);
        conversation.add(
          ConversationEntry.localized(
            () => text,
            detail: () => l10n.localCommands,
          ),
        );
        return;
      }
      final result =
          useOllama
              ? await assistant.proposeWithOllama(
                prompt,
                project: project,
                sheetId: activeSheetId,
                selectedDeviceIds: selectedDevices.map((d) => d.id).toSet(),
                settings: requestSettings,
              )
              : await _localProposal(prompt, request);
      if (_disposed || request != _requestId) return;
      if (result == null || result.baseRevision != project.revision) {
        conversation.add(
          ConversationEntry.localized(
            () => l10n.theProjectChangedDuringPreparationRepeatThe,
            detail: () => l10n.proposalDiscarded,
          ),
        );
        _setStatus(() => l10n.proposalDeferredBecauseTheProjectChanged);
        return;
      }
      if (result.action == AssistantAction.undo ||
          result.action == AssistantAction.redo) {
        _history(result.action == AssistantAction.redo, null);
      }
      if (result.action == AssistantAction.validate) {
        final source = project;
        await validate();
        if (_disposed || request != _requestId || !identical(source, project)) {
          return;
        }
        conversation.add(
          ConversationEntry.localized(
            _validationMessage(),
            detail: () => l10n.projectValidation,
          ),
        );
        return;
      }
      if (result.reviewInstanceId case final id?) _offerBlockReview(id);
      proposal = result.commands.isNotEmpty ? result : null;
      _proposalPreview = proposalIsCurrent ? result.preview(project) : null;
      showingProposal = _proposalPreview != null;
      conversation.add(
        result.source == AssistantSource.ollama
            ? ConversationEntry(result.message, detail: requestSettings.model)
            : ConversationEntry.local(result.reply),
      );
      _setStatus(
        proposal == null
            ? () => l10n.commandProcessed
            : () => l10n.proposalReadyForReview,
      );
    } catch (error) {
      if (!_disposed && request == _requestId) {
        final model = useOllama ? requestSettings.model : null;
        conversation.add(
          ConversationEntry.localized(
            () => l10n.couldNotProcessCommand(errorText(error)),
            detail: () => model ?? l10n.localCommands,
          ),
        );
        _setStatus(() => l10n.assistantRequestFailed);
      }
    } finally {
      if (!_disposed && request == _requestId) {
        busy = false;
        notifyListeners();
      }
    }
  }

  void applyProposal() {
    final pending = proposal;
    if (pending == null) return;
    _applyingProposal = true;
    final label = pending.renderLabel;
    final applied = executeEdit(
      pending.commands,
      label,
      expectedRevision: pending.baseRevision,
    );
    _applyingProposal = false;
    if (applied) {
      conversation.add(
        ConversationEntry.localized(
          () => l10n.assistantApplied(label()),
          detail: () => l10n.projectUpdated,
        ),
      );
      proposal = null;
      _proposalPreview = null;
      showingProposal = false;
      notifyListeners();
    }
  }

  void discardProposal() {
    proposal = null;
    _proposalPreview = null;
    showingProposal = false;
    _setStatus(() => l10n.proposalDeferred);
    notifyListeners();
  }

  void toggleProposalPreview() {
    if (!proposalIsCurrent) return;
    showingProposal = !showingProposal;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _clearPropertyDrafts();
    _detachMcp();
    _saveGuard.dispose();
    _session.dispose();
    _requestId++;
    findings.dispose();
    viewport.dispose();
    super.dispose();
  }
}
