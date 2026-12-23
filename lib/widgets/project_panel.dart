// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../app/workspace_controller.dart';
import '../services/keyboard_shortcuts.dart';
import 'components.dart';
import 'frame_settings_draft.dart';
import 'project_heading.dart';
import 'inventory.dart';
import 'sheet_navigator.dart';
import 'sheet_filter.dart';
import 'sheet_filter_dialog.dart';
import 'symbol_search.dart';
import 'custom_symbols.dart';
import 'linked_blocks.dart';
import 'terminal_editor.dart';
import '../app/theme.dart';
import '../app/typography.dart';
import '../editor/schematic_canvas.dart';

enum ProjectTab {
  sheets,
  symbols,
  devices,
  articles;

  String get label => switch (this) {
    sheets => l10n.sheets,
    symbols => l10n.symbols,
    devices => l10n.devices,
    articles => l10n.articles,
  };
}

class ProjectPanel extends StatefulWidget {
  const ProjectPanel({
    super.key,
    required this.controller,
    required this.onRenameSheet,
    required this.onAddSheet,
    this.workspace,
    this.onCloseProject,
    this.shortcuts = const KeyboardShortcuts.defaults(),
  });
  final EditorController controller;
  final KeyboardShortcuts shortcuts;
  final WorkspaceController? workspace;
  final ValueChanged<EditorController>? onCloseProject;
  final VoidCallback onRenameSheet;
  final VoidCallback onAddSheet;
  @override
  State<ProjectPanel> createState() => ProjectPanelState();
}

class ProjectPanelState extends State<ProjectPanel> {
  final _tabs = GlobalKey();
  final _articles = GlobalKey<InventoryPanelState>();

  void show(ProjectTab tab) {
    DefaultTabController.of(_tabs.currentContext!).index = tab.index;
  }

  void articleFilter({bool clear = false}) {
    final guard = FrameEditGuard(widget.controller);
    final messenger = ScaffoldMessenger.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final articles = _articles.currentState;
      if (mounted && guard.current && articles != null) {
        articles.articleFilter(clear: clear);
      } else if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              mounted ? l10n.commandTargetChanged : l10n.commandWideWindow,
            ),
          ),
        );
      }
    });
  }

  bool get hasArticleFilter => _articles.currentState?.hasFilter ?? false;

  void toggleUsed() => setState(() => _usedOnly = !_usedOnly);

  void filterPoles(int? poles) {
    final app = widget.controller;
    setState(() => _poleFilter = poles);
    if (poles != null &&
        app.mode == CanvasMode.place &&
        (app.placingKind == null ||
            definitionFor(app.placingKind!).poles != poles)) {
      app.cancelTool();
    }
  }

  final symbolSearch = FocusNode();
  final sheetSearch = FocusNode();
  StructureAspect _group = StructureAspect.function;

  void groupDevices(StructureAspect aspect) => setState(() => _group = aspect);
  void filterCategory(SymbolCategory? value) =>
      setState(() => _category = value);

  String search = '';
  int? _poleFilter;
  SymbolCategory? _category;
  bool _usedOnly = false;
  final searchController = TextEditingController();
  final sheetSearchController = TextEditingController();
  ValueNotifier<SheetFilter>? _filterState;
  bool _changingQuery = false;

  Object get _filterOwner => widget.workspace ?? widget.controller;
  SheetFilter get sheetFilter => _filterState?.value ?? SheetFilter.empty;

  void _bindSheetFilter() {
    _filterState?.removeListener(_filterChanged);
    final bucket = PageStorage.maybeOf(context);
    final key = ('sheet-filter', _filterOwner);
    final saved = bucket?.readState(context, identifier: key);
    final state =
        saved is ValueNotifier<SheetFilter>
            ? saved
            : ValueNotifier(SheetFilter.empty);
    bucket?.writeState(context, state, identifier: key);
    _filterState = state;
    sheetSearchController.text = state.value.query;
    state.addListener(_filterChanged);
  }

  void _filterChanged() {
    if (!mounted) return;
    final query = sheetFilter.query;
    if (!_changingQuery && sheetSearchController.text != query) {
      sheetSearchController.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filterState == null) _bindSheetFilter();
  }

  @override
  void didUpdateWidget(covariant ProjectPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace ?? oldWidget.controller, _filterOwner)) {
      _bindSheetFilter();
    }
  }

  void _setSheetFilter(SheetFilter filter, {bool fromQuery = false}) {
    _changingQuery = fromQuery;
    try {
      _filterState!.value = filter;
    } finally {
      _changingQuery = false;
    }
  }

  @override
  void dispose() {
    _filterState?.removeListener(_filterChanged);
    symbolSearch.dispose();
    sheetSearch.dispose();
    searchController.dispose();
    sheetSearchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EcadColors.of(context);
    final app = widget.controller;
    final tabHeight = interfaceRowHeight(context, minimum: 46);
    return DefaultTabController(
      length: ProjectTab.values.length,
      animationDuration: Duration.zero,
      child: Builder(
        builder: (context) {
          final tabs = DefaultTabController.of(context);
          return Material(
            color: c.panel,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.workspace case final workspace?
                    when workspace.multipleProjects)
                  ProjectHeading(workspace),
                SizedBox(
                  height: tabHeight,
                  child: TabBar(
                    key: _tabs,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    labelColor: c.foreground,
                    unselectedLabelColor: c.muted,
                    labelStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    unselectedLabelStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                    ),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                    indicatorColor: c.foreground,
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: c.border,
                    tabs: [
                      for (final tab in ProjectTab.values)
                        Tab(text: tab.label, height: tabHeight - 2),
                    ],
                  ),
                ),
                Expanded(
                  child: ListenableBuilder(
                    listenable: tabs,
                    builder:
                        (context, _) => switch (ProjectTab.values[tabs.index]) {
                          ProjectTab.sheets => _buildSheets(app),
                          ProjectTab.symbols => _buildLibrary(app, c),
                          ProjectTab.devices => InventoryPanel(
                            app: app,
                            workspace: widget.workspace,
                            group: _group,
                            onGroupChanged: groupDevices,
                          ),
                          ProjectTab.articles => InventoryPanel(
                            key: _articles,
                            app: app,
                            workspace: widget.workspace,
                            articles: true,
                          ),
                        },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> editSheetFilter() async {
    final state = _filterState!;
    final workspace = widget.workspace;
    final controller = widget.controller;
    final result = await showSheetFilterDialog(
      context,
      initial: state.value,
      changes: workspace ?? controller,
      sheets:
          () => (workspace?.documents ?? [controller]).expand(
            (doc) => doc.project.pages,
          ),
    );
    if (result != null) state.value = result;
  }

  void clearSheetFilter() {
    sheetSearchController.clear();
    _setSheetFilter(SheetFilter.empty);
  }

  Widget _buildSheets(EditorController app) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(10),
        child: TextField(
          focusNode: sheetSearch,
          controller: sheetSearchController,
          decoration: InputDecoration(
            hintText: l10n.findSheetOrType,
            prefixIcon: const Icon(Icons.search),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (sheetFilter.isActive)
                  IconButton(
                    tooltip: l10n.clearSheetFilter,
                    onPressed: clearSheetFilter,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                IconButton(
                  key: const ValueKey('sheet-filter-button'),
                  tooltip:
                      sheetFilter.isActive
                          ? l10n.editSheetFilter
                          : l10n.filterSheets,
                  onPressed: editSheetFilter,
                  isSelected: sheetFilter.isActive,
                  selectedIcon: const Icon(Icons.filter_alt, size: 20),
                  icon: const Icon(Icons.filter_alt_outlined, size: 20),
                ),
              ],
            ),
          ),
          onChanged:
              (v) => _setSheetFilter(sheetFilter.withQuery(v), fromQuery: true),
        ),
      ),
      Expanded(
        child: SheetNavigator(
          controller: app,
          workspace: widget.workspace,
          filter: sheetFilter,
          onAddSheet: widget.onAddSheet,
          onRenameSheet: widget.onRenameSheet,
          onCloseProject: widget.onCloseProject,
        ),
      ),
    ],
  );

  Widget _buildLibrary(EditorController app, EcadColors c) {
    final usage = SymbolCatalog.usage(app.project);
    final groups = <SymbolCategory, List<SymbolDefinition>>{};
    final custom = <String, int>{};
    if (app.project.customSymbols.isNotEmpty) {
      for (final page in app.project.pages) {
        for (final device in page.devices) {
          if (device.snapshot case final s?) {
            custom.update(s.key, (v) => v + 1, ifAbsent: () => 1);
          }
        }
      }
    }
    int? count(SymbolDefinition d) =>
        d.snapshot == null ? usage[d.kind] : custom[d.key];
    for (final d in searchSymbols(app.project.symbols, search)) {
      if (_category != null && d.category != _category) continue;
      if (_poleFilter != null && d.poles != _poleFilter) continue;
      if (_usedOnly && count(d) == null) continue;
      (groups[d.category] ??= []).add(d);
    }
    final sections = <Object>[
      for (final group in groups.entries) ...[group.key.label, ...group.value],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final font = MediaQuery.textScalerOf(context).scale(14);
            Widget action(String label, IconData icon, VoidCallback open) {
              final glyph = Icon(icon, size: 18);
              if (box.maxWidth < 44 + 8 * font) {
                return IconButton(tooltip: label, icon: glyph, onPressed: open);
              }
              return Tooltip(
                message: label,
                child: TextButton.icon(
                  onPressed: open,
                  icon: glyph,
                  label: Text(label),
                ),
              );
            }

            return Wrap(
              alignment: WrapAlignment.spaceEvenly,
              children: [
                action(
                  l10n.projectSymbols,
                  Icons.library_books_outlined,
                  () => showCustomSymbols(context, app),
                ),
                action(
                  l10n.linkedBlocks,
                  Icons.account_tree_outlined,
                  () => showLinkedBlocks(context, app),
                ),
              ],
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: TextField(
            focusNode: symbolSearch,
            controller: searchController,
            onChanged: (value) => setState(() => search = value),
            cursorOpacityAnimates: false,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: l10n.findSymbol,
              suffixIcon: IconButton(
                tooltip: l10n.usedSymbolsOnly,
                isSelected: _usedOnly,
                icon: const Icon(Icons.filter_alt_outlined, size: 18),
                selectedIcon: const Icon(Icons.filter_alt, size: 18),
                onPressed: toggleUsed,
              ),
              prefixIcon: Icon(Icons.search, size: 17),
              contentPadding: EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 10,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: DropdownButton<SymbolCategory?>(
            isExpanded: true,
            isDense: true,
            value: _category,
            hint: Text(l10n.allCategories),
            items: [
              DropdownMenuItem(child: Text(l10n.allCategories)),
              for (final category in SymbolCategory.values)
                DropdownMenuItem(
                  value: category,
                  child: Text(category.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: filterCategory,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SegmentedButton<int?>(
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              padding: EdgeInsets.zero,
              selectedBackgroundColor: c.accent,
              selectedForegroundColor: c.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
            ),
            segments: [
              ButtonSegment(
                value: null,
                label: Text(l10n.all),
                tooltip: l10n.allSymbols,
              ),
              ButtonSegment(
                value: 1,
                label: Text(l10n.singlePoleFilter),
                tooltip: l10n.singlePoleSymbols,
              ),
              ButtonSegment(
                value: 2,
                label: Text(l10n.twoPoleFilter),
                tooltip: l10n.twoPoleSymbols,
              ),
              ButtonSegment(
                value: 3,
                label: Text(l10n.threePoleFilter),
                tooltip: l10n.threePoleSymbols,
              ),
              ButtonSegment(
                value: 4,
                label: Text(l10n.fourPoleFilter),
                tooltip: l10n.fourPoleSymbols,
              ),
            ],
            selected: {_poleFilter},
            onSelectionChanged: (value) => filterPoles(value.single),
          ),
        ),
        Expanded(
          child:
              sections.isEmpty
                  ? Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(l10n.noMatchingSymbol),
                  )
                  : ListView.builder(
                    key:
                        !_usedOnly &&
                                search.isEmpty &&
                                _poleFilter == null &&
                                _category == null
                            ? const PageStorageKey('device-library')
                            : ValueKey((
                              search,
                              _poleFilter,
                              _category,
                              _usedOnly,
                            )),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: sections.length + 1,
                    itemBuilder: (context, index) {
                      if (index == sections.length) return _libraryHelp(c);
                      final row = sections[index];
                      return row is SymbolDefinition
                          ? _libraryTile(app, c, row, count(row))
                          : SectionCaption(row as String);
                    },
                  ),
        ),
      ],
    );
  }

  Widget _libraryTile(
    EditorController app,
    EcadColors c,
    SymbolDefinition definition,
    int? count,
  ) {
    final kind = definition.kind;
    final active =
        app.mode == CanvasMode.place &&
        app.placingKind == kind &&
        app.placingSymbol?.key == definition.snapshot?.key;
    return Tooltip(
      message: l10n.insertWithDetails(definition.label),
      child: Semantics(
        button: true,
        selected: active,
        child: InkWell(
          onTap:
              kind == DeviceKind.terminal
                  ? () => chooseTerminalTool(context, app)
                  : () => app.setMode(
                    CanvasMode.place,
                    kind: kind,
                    snapshot: definition.snapshot,
                  ),
          borderRadius: BorderRadius.circular(4),
          child: Container(
            constraints: const BoxConstraints(minHeight: 51),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            margin: const EdgeInsets.only(bottom: 3),
            decoration: BoxDecoration(
              color: active ? c.subtle : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: active ? c.foreground : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 34,
                  child: SymbolPreview(
                    kind: kind,
                    snapshot: definition.snapshot,
                    palette: c.canvasPalette,
                    size: 30,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        definition.label,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Tooltip(
                        message: definition.function.text.render(),
                        child: Text(
                          '${definition.isLogical ? '' : '${definition.prefix} · '}${l10n.connectionPointCount(definition.ports.length)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                      ),
                      if (count != null)
                        Text(
                          l10n.symbolOccurrences(count),
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                    ],
                  ),
                ),
                if (definition.poles case final poles?)
                  Text(
                    '${poles}P',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                else
                  const Icon(Icons.add, size: 14),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _libraryHelp(EcadColors c) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.keyboard_outlined, size: 16),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            l10n.aSymbolCreatesANewPhysicalComponent(
              widget.shortcuts.labelFor(EditorCommand.cancelTool),
            ),
            style: TextStyle(fontSize: 12, color: c.muted, height: 1.35),
          ),
        ),
      ],
    ),
  );
}
