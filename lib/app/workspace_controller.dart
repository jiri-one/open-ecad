import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:flutter/foundation.dart';
import '../services/sheet_navigation.dart';
import '../services/pdf_frame_import.dart';
import '../services/project_import.dart';
import '../services/project_persistence.dart';
import '../services/provider_settings.dart';
import 'controller.dart';
import 'theme.dart';

class SheetTab {
  const SheetTab(this.sessionId, this.sheetId);
  final String sessionId, sheetId;
  @override
  bool operator ==(Object other) =>
      other is SheetTab &&
      other.sessionId == sessionId &&
      other.sheetId == sheetId;
  @override
  int get hashCode => Object.hash(sessionId, sheetId);
}

class WorkspaceController extends ChangeNotifier {
  WorkspaceController(EditorController initial)
    : persistence = initial.persistence,
      _importer = initial.importer.source {
    add(initial, owned: false);
  }

  final ProjectPersistence persistence;
  final ProjectImportService _importer;
  EcadAppearance _appearance = EcadAppearance.paper;
  AiProviderSettings _aiSettings = const AiProviderSettings();
  bool _useOllama = false;
  LocalizedText? _status;
  bool _disposed = false;
  final List<EditorController> _documents = [];
  final List<SheetTab> _tabs = [];
  final Set<EditorController> _owned = {};
  final _assistantDrafts = <String, String>{};
  final Map<EditorController, VoidCallback> _listeners = {};
  final Map<EditorController, SheetTab> _lastSheets = {};
  final Map<EditorController, StructureAspect> _sheetNavigationAspects = {};
  EditorController? _active;
  SheetTab? activeTab;
  int navigationGeneration = 0;
  int _openRequest = 0;
  EditorController? get activeOrNull => _active;
  EditorController get active => _active!;
  EcadAppearance get appearance => _active?.appearance ?? _appearance;
  String? get status => _active?.status ?? _status?.call();
  bool get multipleProjects => _documents.length > 1;
  List<EditorController> get documents => List.unmodifiable(_documents);
  List<SheetTab> get tabs => List.unmodifiable(_tabs);
  EditorController? document(String sessionId) =>
      _documents.where((d) => d.documentSessionId == sessionId).firstOrNull;

  String? projectQualifier(EditorController doc) {
    final peers = _documents.where((d) => d.project.name == doc.project.name);
    if (peers.length < 2) return null;
    String? file(EditorController d) =>
        (d.fileName ?? d.currentFile?.path)?.split(RegExp(r'[/\\]')).last;
    final name = file(doc);
    if (name != null && !peers.any((d) => d != doc && file(d) == name)) {
      return name;
    }
    return '#${_documents.indexOf(doc) + 1}';
  }

  String projectTitle(EditorController doc) => [
    doc.project.name,
    if (projectQualifier(doc) case final detail?) detail,
  ].join(' · ');

  void reportLocalized(LocalizedText render) {
    if (_disposed) return;
    if (_active case final doc?) {
      doc.reportLocalized(render);
    } else {
      _status = render;
      notifyListeners();
    }
  }

  void setAppearance(EcadAppearance value) {
    if (_active case final doc?) {
      doc.setAppearance(value);
    } else {
      _appearance = value;
      notifyListeners();
      EditorController.saveAppearance(value);
    }
  }

  void add(EditorController document, {bool owned = true}) {
    if (_documents.contains(document)) {
      openSheet(document, document.activeSheetId);
      return;
    }
    _documents.add(document);
    document.workspaceNavigation = () => navigationGeneration;
    if (_assistantDrafts.remove(document.documentSessionId) case final text?) {
      document.assistantDraft = text;
    }
    if (owned) _owned.add(document);
    void changed({bool reopen = false}) {
      final next = SheetTab(document.documentSessionId, document.activeSheetId);
      final previous = _lastSheets[document];
      _tabs.removeWhere(
        (t) => this.document(t.sessionId)?.project.sheetById(t.sheetId) == null,
      );
      if (next != previous || reopen) {
        _lastSheets[document] = next;
        if (!_tabs.contains(next)) _tabs.add(next);
        if (document == _active) {
          navigationGeneration++;
          activeTab = next;
        }
      }
      notifyListeners();
    }

    document.onRevealCurrentSheet = () {
      if (_active == document && activeTab == null) changed(reopen: true);
    };
    _listeners[document] = changed;
    document.addListener(changed);
    openSheet(document, document.activeSheetId);
    document.enableAutosave();
  }

  void openSheet(
    EditorController document,
    String sheetId, {
    bool fitViewport = true,
    bool newTab = true,
  }) {
    if (!_documents.contains(document) ||
        document.project.sheetById(sheetId) == null) {
      return;
    }
    if (_active != document ||
        activeTab != SheetTab(document.documentSessionId, sheetId)) {
      navigationGeneration++;
    }
    final tab = SheetTab(document.documentSessionId, sheetId);
    if (!_tabs.contains(tab)) {
      final current = activeTab == null ? -1 : _tabs.indexOf(activeTab!);
      if (!newTab && current >= 0) {
        _tabs[current] = tab;
      } else {
        _tabs.add(tab);
      }
    }
    if (_active case final previous? when previous != document) {
      document.viewport.copyCoordinateSettings(previous.viewport);
    }
    _status = null;
    _active = document;
    activeTab = tab;
    _lastSheets[document] = tab;
    document.setSheet(sheetId, fitViewport: fitViewport);
    notifyListeners();
  }

  void setSheetNavigationAspect(EditorController doc, StructureAspect aspect) {
    if (!_documents.contains(doc) || sheetNavigationAspect(doc) == aspect) {
      return;
    }
    _sheetNavigationAspects[doc] = aspect;
    notifyListeners();
  }

  StructureAspect sheetNavigationAspect(EditorController doc) =>
      _sheetNavigationAspects[doc] ?? StructureAspect.function;

  Sheet? adjacentSheet(int delta) {
    if (activeTab == null) return null;
    final sheets =
        active.documentOrder
            ? active.project.pages
            : orderedSheets(
              active.project.pages,
              first: sheetNavigationAspect(active),
            );
    final index = sheets.indexWhere((s) => s.id == active.activeSheetId);
    final target = index + delta;
    return index < 0 || target < 0 || target >= sheets.length
        ? null
        : sheets[target];
  }

  void navigateSheet(int delta) {
    final target = adjacentSheet(delta);
    if (target != null) openSheet(active, target.id, newTab: false);
  }

  void activate(SheetTab tab) {
    final doc = document(tab.sessionId);
    if (doc != null) openSheet(doc, tab.sheetId);
  }

  void closeTab(SheetTab tab) {
    final index = _tabs.indexOf(tab);
    if (index < 0) return;
    _tabs.removeAt(index);
    if (activeTab == tab) {
      navigationGeneration++;
      activeTab = null;
      if (_tabs.isNotEmpty) activate(_tabs[index.clamp(0, _tabs.length - 1)]);
    }
    notifyListeners();
  }

  Future<bool> closeDocument(
    EditorController doc, {
    bool discardChanges = false,
  }) async {
    if (!_documents.contains(doc) ||
        doc.ioBusy ||
        doc.pendingProperties.isNotEmpty) {
      return false;
    }
    final generation = doc.documentGeneration;
    if ((!discardChanges && !await doc.flushWorkingCopy()) ||
        _disposed ||
        !_documents.contains(doc) ||
        !doc.isDocumentCurrent(generation) ||
        (!discardChanges && !doc.changesSaved) ||
        doc.pendingProperties.isNotEmpty ||
        doc.ioBusy) {
      return false;
    }
    if (doc.assistantDraft.isNotEmpty) {
      _assistantDrafts[doc.documentSessionId] = doc.assistantDraft;
    }
    _tabs.removeWhere((t) => t.sessionId == doc.documentSessionId);
    doc.onRevealCurrentSheet = null;
    doc.removeListener(_listeners.remove(doc)!);
    doc.workspaceNavigation = null;
    _lastSheets.remove(doc);
    _sheetNavigationAspects.remove(doc);
    _documents.remove(doc);
    _owned.remove(doc);
    if (_active == doc) {
      navigationGeneration++;
      activeTab = null;
      if (_tabs.isNotEmpty) {
        activate(_tabs.last);
      } else if (_documents.isNotEmpty) {
        _documents.last.viewport.copyCoordinateSettings(doc.viewport);
        _active = _documents.last;
      } else {
        _appearance = doc.appearance;
        _aiSettings = doc.aiSettings;
        _useOllama = doc.useOllama;
        _active = null;
      }
    }
    final closing = doc.mcp?.close();
    doc.dispose();
    notifyListeners();
    if (closing != null) await closing;
    return true;
  }

  Future<bool> exportProjectCopy({EditorController? document}) {
    final doc = document ?? _active;
    if (_disposed || doc == null || !_documents.contains(doc)) {
      return Future.value(false);
    }
    return doc.exportProjectCopy(
      protectedPaths:
          () => {
            for (final other in _documents)
              if (other.currentFile != null) other.currentFile!.path,
          },
    );
  }

  Future<bool> open({
    String? path,
    bool importPdf = false,
    PdfImportReview? reviewPdf,
  }) async {
    final owner = _active;
    final generation = owner?.documentGeneration;
    final revision = owner?.project.revision;
    final navigation = navigationGeneration;
    final statusGeneration = owner?.statusGeneration;
    final request = ++_openRequest;
    bool sameOwner() =>
        !_disposed &&
        request == _openRequest &&
        _active == owner &&
        (owner == null || owner.isDocumentCurrent(generation!));
    bool current() =>
        sameOwner() &&
        owner?.project.revision == revision &&
        navigationGeneration == navigation;
    void reportCancelledImport() {
      if (owner != null &&
          sameOwner() &&
          owner.statusGeneration == statusGeneration) {
        owner.reportLocalized(
          () => l10n.pdfImportCancelledBecauseTheDocumentOr,
        );
      }
    }

    final candidate = _createDocument(
      importer:
          importPdf && reviewPdf != null
              ? _importer.reviewNextImport(
                reviewPdf,
                isCurrent: current,
                reusableTemplates: owner?.project.frameTemplates ?? const [],
              )
              : null,
    );
    final opened = await candidate.openProject(
      path: path,
      importPdf: importPdf,
    );
    if ((importPdf || owner == null) && !current() ||
        owner != null && !_documents.contains(owner)) {
      candidate.dispose();
      if (importPdf) reportCancelledImport();
      return false;
    }
    if (!opened) {
      if (sameOwner()) reportLocalized(candidate.statusText);
      candidate.dispose();
      return false;
    }
    return _adopt(candidate);
  }

  Future<bool> restore(String sessionId) async {
    final existing = document(sessionId);
    if (existing != null) {
      openSheet(existing, existing.activeSheetId);
      return true;
    }
    final owner = _active;
    final candidate = _createDocument();
    final restored = await candidate.restoreWorkingCopy(sessionId);
    if (!restored || owner != null && !_documents.contains(owner)) {
      if (!restored && owner == _active) reportLocalized(candidate.statusText);
      candidate.dispose();
      return false;
    }
    return _adopt(candidate, restoring: true);
  }

  bool _adopt(EditorController candidate, {bool restoring = false}) {
    if (_disposed) {
      candidate.dispose();
      return false;
    }
    final canonical = candidate.currentFile?.path;
    final existing =
        _documents
            .where(
              (d) =>
                  d.documentSessionId == candidate.documentSessionId ||
                  (canonical != null &&
                      d.currentFile != null &&
                      candidate.persistence.fileSessionId(
                            d.currentFile!.path,
                          ) ==
                          candidate.persistence.fileSessionId(canonical)),
            )
            .firstOrNull;
    if (existing != null) {
      final pendingRecovery =
          restoring &&
          existing.documentSessionId != candidate.documentSessionId &&
          candidate.dirty;
      candidate.dispose();
      openSheet(existing, existing.activeSheetId);
      if (pendingRecovery) {
        existing.reportLocalized(
          () => l10n.localChangesWereNotRestoredBecauseThe,
        );
        return false;
      }
    } else {
      add(candidate);
    }
    return true;
  }

  EditorController _createDocument({
    EcadProject? project,
    bool demo = false,
    ProjectImportService? importer,
  }) {
    final doc = EditorController(
      initialProject: project,
      startEmpty: !demo,
      autosaveEnabled: false,
      persistence: persistence,
      importer: importer ?? _importer,
    );
    doc.appearance = appearance;
    doc.aiSettings = _active?.aiSettings ?? _aiSettings;
    doc.useOllama = _active?.useOllama ?? _useOllama;
    return doc;
  }

  void createFromTemplate(
    EcadProject template,
    String name,
    Map<String, String> values,
  ) {
    final project = ProjectTemplates.instantiate(
      template,
      name,
      values: values,
    );
    add(_createDocument(project: project));
  }

  void create({bool demo = false}) => add(_createDocument(demo: demo));

  @override
  void dispose() {
    _disposed = true;
    for (final doc in _documents) {
      doc.onRevealCurrentSheet = null;
      doc.removeListener(_listeners[doc]!);
      doc.workspaceNavigation = null;
      if (_owned.contains(doc)) doc.dispose();
    }
    super.dispose();
  }
}
