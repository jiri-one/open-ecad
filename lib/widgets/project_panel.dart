import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../app/workspace_controller.dart';
import '../services/keyboard_shortcuts.dart';
import 'components.dart';
import 'inventory.dart';
import 'sheet_navigator.dart';
import 'sheet_filter.dart';
import 'sheet_filter_dialog.dart';
import 'sheet_types.dart';
import 'terminal_editor.dart';
import '../app/theme.dart';
import '../app/typography.dart';
import '../editor/schematic_canvas.dart';

String _searchText(SymbolDefinition symbol) {
  final poles = symbol.poles;
  return foldForSearch(
    [
      for (final language in Languages.supported) ...[
        symbol.labelFor(language),
        symbol.category.labelFor(language),
      ],
      symbol.kind.key,
      if (poles != null) '${poles}P',
      if (poles == 1)
        for (final language in Languages.supported)
          translations(language).label1phSinglePole,
      if (poles == 3)
        for (final language in Languages.supported)
          translations(language).label3phThreePole,
    ].join(' '),
  );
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
  State<ProjectPanel> createState() => _ProjectPanelState();
}

class _ProjectPanelState extends State<ProjectPanel> {
  String search = '';
  int? _poleFilter;
  SymbolCategory? _category;
  static final _searchIndex = {
    for (final d in SymbolCatalog.definitions) d.kind: _searchText(d),
  };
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
      length: 4,
      animationDuration: Duration.zero,
      child: Builder(
        builder: (context) {
          final tabs = DefaultTabController.of(context);
          return Material(
            color: c.panel,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: tabHeight,
                  child: TabBar(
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
                      for (final label in [
                        l10n.sheets,
                        l10n.symbols,
                        l10n.devices,
                        l10n.articles,
                      ])
                        Tab(text: label, height: tabHeight - 2),
                    ],
                  ),
                ),
                Expanded(
                  child: ListenableBuilder(
                    listenable: tabs,
                    builder:
                        (context, _) => switch (tabs.index) {
                          0 => _buildSheets(app),
                          1 => _buildLibrary(app, c),
                          2 => InventoryPanel(app: app),
                          _ => InventoryPanel(app: app, articles: true),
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

  Future<void> _editSheetFilter() async {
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

  void _clearSheetFilter() {
    sheetSearchController.clear();
    _setSheetFilter(SheetFilter.empty);
  }

  Widget _buildSheets(EditorController app) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(10),
        child: TextField(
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
                    onPressed: _clearSheetFilter,
                    icon: const Icon(Icons.close, size: 18),
                  ),
                IconButton(
                  key: const ValueKey('sheet-filter-button'),
                  tooltip:
                      sheetFilter.isActive
                          ? l10n.editSheetFilter
                          : l10n.filterSheets,
                  onPressed: _editSheetFilter,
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
    final terms = foldForSearch(search.trim()).split(RegExp(r'\s+'));
    final groups = <SymbolCategory, List<DeviceKind>>{};
    for (final d in SymbolCatalog.definitions) {
      if (_category != null && d.category != _category) continue;
      if (_poleFilter != null && d.poles != _poleFilter) continue;
      if (!terms.every(_searchIndex[d.kind]!.contains)) continue;
      (groups[d.category] ??= []).add(d.kind);
    }
    final sections = <Object>[
      for (final group in groups.entries) ...[group.key.label, ...group.value],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            controller: searchController,
            onChanged: (value) => setState(() => search = value),
            cursorOpacityAnimates: false,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration(
              hintText: l10n.findSymbol,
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
            onChanged: (value) => setState(() => _category = value),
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
                label: Text('1f'),
                tooltip: l10n.singlePoleSymbols,
              ),
              ButtonSegment(
                value: 3,
                label: Text('3f'),
                tooltip: l10n.threePoleSymbols,
              ),
            ],
            selected: {_poleFilter},
            onSelectionChanged: (value) {
              setState(() => _poleFilter = value.single);
              if (_poleFilter != null &&
                  app.mode == CanvasMode.place &&
                  (app.placingKind == null ||
                      definitionFor(app.placingKind!).poles != _poleFilter)) {
                app.cancelTool();
              }
            },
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
                        search.isEmpty &&
                                _poleFilter == null &&
                                _category == null
                            ? const PageStorageKey('device-library')
                            : ValueKey((search, _poleFilter, _category)),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: sections.length + 1,
                    itemBuilder: (context, index) {
                      if (index == sections.length) return _libraryHelp(c);
                      final row = sections[index];
                      return row is DeviceKind
                          ? _libraryTile(app, c, row)
                          : SectionCaption(row as String);
                    },
                  ),
        ),
      ],
    );
  }

  Widget _libraryTile(EditorController app, EcadColors c, DeviceKind kind) {
    final definition = SymbolCatalog.definitionFor(kind);
    final active = app.mode == CanvasMode.place && app.placingKind == kind;
    return Tooltip(
      message: l10n.insertWithDetails(definition.label),
      child: Semantics(
        button: true,
        selected: active,
        child: InkWell(
          onTap:
              kind == DeviceKind.terminal
                  ? () => chooseTerminalTool(context, app)
                  : () => app.setMode(CanvasMode.place, kind: kind),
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
                      Text(
                        '${definition.isLogical ? '' : '${definition.prefix} · '}${definition.ports.length} ${switch (definition.ports.length) {
                          1 => l10n.connectionPoint,
                          < 5 => l10n.connectionPoints,
                          _ => l10n.connectionPointsLabel,
                        }}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
