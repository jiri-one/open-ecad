// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../widgets/custom_properties.dart';
import '../widgets/custom_symbols.dart';
import '../widgets/device_numbering.dart';
import '../widgets/electrical_links.dart';
import '../widgets/frame_settings.dart';
import '../widgets/harness_editor.dart';
import '../widgets/inventory.dart';
import '../widgets/linked_blocks.dart';
import '../widgets/mcp_dialog.dart';
import '../widgets/occurrence_dialog.dart';
import '../widgets/project_panel.dart';
import '../widgets/property_search.dart';
import '../widgets/reference_settings.dart';
import '../widgets/sheet_document_files.dart';
import '../widgets/sheet_organization.dart';
import '../widgets/sheet_settings.dart';
import '../widgets/single_line.dart';
import '../widgets/structure_tree.dart';
import '../widgets/templates.dart';
import '../widgets/terminal_strips.dart';
import '../widgets/unplaced_functions.dart';
import 'command_catalog.dart';

void addPanelCommands(
  CommandCatalog c,
  void Function(ProjectTab, [void Function(ProjectPanelState)?]) open,
  ProjectPanelState? panel,
) {
  final add = c.add;
  final app = c.app, context = c.context;
  final tooNarrow =
      MediaQuery.sizeOf(context).width < 950 ? l10n.commandWideWindow : null;
  for (final tab in ProjectTab.values) {
    add(
      l10n.showProjectAndLibrary,
      tab.label,
      () => open(tab),
      reason: tooNarrow,
      icon: Icons.tab,
    );
  }
  add(
    l10n.sheets,
    l10n.findSheetOrType,
    () => open(ProjectTab.sheets, (p) => p.sheetSearch.requestFocus()),
    reason: tooNarrow,
  );
  add(
    l10n.symbols,
    l10n.findSymbol,
    () => open(ProjectTab.symbols, (p) => p.symbolSearch.requestFocus()),
    reason: tooNarrow,
  );
  for (final (aspect, label) in [
    (StructureAspect.function, l10n.functionDesignation),
    (StructureAspect.location, l10n.locationDesignation),
    (StructureAspect.product, l10n.productDesignation),
  ]) {
    add(
      '${l10n.devices} → ${l10n.groupBy}',
      label,
      () => open(ProjectTab.devices, (p) => p.groupDevices(aspect)),
      reason: tooNarrow,
    );
    add('${l10n.sheets} → ${l10n.groupBy}', label, () {
      app.showDocumentOrder(false);
      c.workspace.setSheetNavigationAspect(app, aspect);
      open(ProjectTab.sheets);
    }, reason: tooNarrow);
  }
  for (final category in [null, ...SymbolCategory.values]) {
    add(
      l10n.symbols,
      category?.label ?? l10n.allCategories,
      () => open(ProjectTab.symbols, (p) => p.filterCategory(category)),
      reason: tooNarrow,
      keywords: l10n.allCategories,
    );
  }
  add(
    l10n.sheets,
    l10n.filterSheets,
    () => open(ProjectTab.sheets, (p) => p.editSheetFilter()),
    reason: tooNarrow,
    keywords: '${l10n.editSheetFilter} ${l10n.sheetFilter}',
  );
  add(
    l10n.sheets,
    l10n.clearSheetFilter,
    () => open(ProjectTab.sheets, (p) => p.clearSheetFilter()),
    reason:
        tooNarrow ??
        (panel?.sheetFilter.isActive == true ? null : l10n.commandNoFilter),
  );
  add(
    l10n.symbols,
    l10n.usedSymbolsOnly,
    () => open(ProjectTab.symbols, (p) => p.toggleUsed()),
    reason: tooNarrow,
  );
  for (final (poles, title, label) in [
    (null, l10n.allSymbols, l10n.all),
    (1, l10n.singlePoleSymbols, l10n.singlePoleFilter),
    (2, l10n.twoPoleSymbols, l10n.twoPoleFilter),
    (3, l10n.threePoleSymbols, l10n.threePoleFilter),
    (4, l10n.fourPoleSymbols, l10n.fourPoleFilter),
  ]) {
    add(
      l10n.symbols,
      title,
      () => open(ProjectTab.symbols, (p) => p.filterPoles(poles)),
      reason: tooNarrow,
      item: label,
    );
  }
  add(
    l10n.symbols,
    l10n.projectSymbols,
    () => showCustomSymbols(context, app),
    reason: c.editable,
    keywords:
        '${l10n.newProjectSymbol} ${l10n.editProjectSymbol} ${l10n.libraryLoad}',
    icon: Icons.library_books_outlined,
  );
  add(
    l10n.symbols,
    l10n.linkedBlocks,
    () => showLinkedBlocks(context, app),
    reason: c.openSheet ?? c.editable,
    icon: Icons.account_tree_outlined,
    keywords:
        '${l10n.editBlockDefinition} ${l10n.blockTemplateEditor} ${l10n.blockInstances} ${l10n.blockDetach}',
  );
  add(
    '${l10n.symbols} → ${l10n.linkedBlocks}',
    l10n.blockCapture,
    () => showLinkedBlocks(context, app, capture: true),
    reason: c.drawing ?? (app.selectedIds.isEmpty ? l10n.selectAnObject : null),
  );
  add(
    l10n.articles,
    l10n.newArticle,
    () => editArticle(context, app),
    reason: c.editable,
  );
  add(
    l10n.articles,
    l10n.articleFilter,
    () => open(ProjectTab.articles, (p) => p.articleFilter()),
    reason: tooNarrow,
  );
  add(
    l10n.articles,
    l10n.clearCriteria,
    () => open(ProjectTab.articles, (p) => p.articleFilter(clear: true)),
    reason:
        tooNarrow ??
        (panel?.hasArticleFilter == true ? null : l10n.commandNoFilter),
  );
  add(
    l10n.assistant,
    l10n.mcpTitle,
    () => showMcpConnection(context, app),
    icon: Icons.hub_outlined,
  );
  if (app.blockReviewId case final id?) {
    add(
      l10n.assistant,
      l10n.blockReviewText,
      () => showLinkedBlocks(context, app, reviewInstanceId: id),
    );
  }
  if (app.proposal != null) {
    final stale =
        app.proposalIsCurrent ? null : l10n.projectChangedEnterYourRequestAgain;
    add(
      l10n.assistant,
      app.showingProposal ? l10n.showOriginalSchematic : l10n.previewInDrawing,
      app.toggleProposalPreview,
      reason: c.busy ?? stale,
    );
    add(
      l10n.assistant,
      l10n.applyChanges,
      app.applyProposal,
      reason: c.busy ?? stale,
    );
    add(l10n.assistant, l10n.deferProposal, app.discardProposal);
  }
  if (app.mcpProposal case final proposal?) {
    add(
      l10n.assistant,
      l10n.mcpReview,
      () => showMcpReview(context, app, proposal),
    );
  }

  _devices(c);
  _sheets(c);
  _settings(c);
}

void _devices(CommandCatalog c) {
  final app = c.app, context = c.context;
  void entry(String title, VoidCallback run, IconData icon) =>
      c.add(l10n.devices, title, run, icon: icon, reason: c.editable);
  entry(
    l10n.newComponentMaterial,
    () => editComponent(context, app),
    Icons.add,
  );
  entry(
    l10n.newCable,
    () => editComponent(context, app, newCable: true),
    Icons.cable,
  );
  entry(
    Msg.newHarness.render(),
    () => showHarnessEditor(context, app),
    Icons.hub_outlined,
  );
  entry(
    l10n.renumberDevices,
    () => showDeviceNumbering(context, app),
    Icons.format_list_numbered,
  );
  entry(
    l10n.designationProfile,
    () => showDesignationProfile(context, app),
    Icons.settings_outlined,
  );
  entry(
    l10n.findProperties,
    () => showPropertySearch(context, app),
    Icons.search,
  );
  entry(
    l10n.customProperties,
    () => showCustomProperties(context, app),
    Icons.tune,
  );
  entry(
    l10n.compareLineViews,
    () => showLineViews(context, app),
    Icons.compare_arrows,
  );
  entry(
    l10n.terminalStrips,
    () => showTerminalStrips(context, app),
    Icons.view_week_outlined,
  );
  entry(
    l10n.electricalLinksTitle,
    () => showElectricalLinks(context, app),
    Icons.link,
  );
  entry(
    l10n.unplacedFunctions,
    () => showUnplacedFunctions(context, app),
    Icons.playlist_add,
  );
  for (final harness in app.project.harnesses) {
    entry(
      '${Msg.harness.render()} · ${harness.name}',
      () => showHarnessEditor(context, app, previous: harness),
      Icons.hub_outlined,
    );
  }
}

void _sheets(CommandCatalog c) {
  final add = c.add;
  final app = c.app, context = c.context;
  final menu = '${l10n.sheets} → ${l10n.project}';
  for (final order in [false, true]) {
    add(
      menu,
      order ? l10n.sheetOrder : l10n.sheetStructureOrder,
      () => app.showDocumentOrder(order),
    );
  }
  add(
    menu,
    l10n.attachSheetDocument,
    () => pickSheetDocument(app, c.workspace),
    reason: c.editable,
  );
  add(
    menu,
    l10n.sheetTemplates,
    () => sheetTemplatesDialog(context, app, c.workspace),
    reason: c.editable,
  );
  add(
    menu,
    l10n.newSheetSection,
    () => editSection(context, app),
    reason: c.editable,
  );
  add(
    menu,
    l10n.sheetNumbers,
    () => editSheetNumbering(context, app),
    reason: c.editable,
    keywords: '${l10n.sheetSeparator} ${l10n.renumberNow}',
  );
  add(
    menu,
    l10n.projectFramesAndFieldsLabel,
    () => editFrameSettings(context, app),
    reason: c.editable,
    keywords:
        '${l10n.titleBlock} ${l10n.titleBlockFields} ${l10n.editLayoutName}',
  );
  final section =
      app.project.sections
          .where((s) => s.id == app.sheet.sectionId)
          .firstOrNull;
  final sectionMenu = '${l10n.sheets} → ${l10n.sheetOrder}';
  final reason =
      c.openSheet ??
      c.editable ??
      (section == null ? l10n.commandSection : null);
  add(
    sectionMenu,
    l10n.addToSection,
    () => app.addSheet(sectionId: app.sheet.sectionId),
    reason: c.openSheet ?? c.editable,
  );
  add(
    sectionMenu,
    l10n.sectionProperties,
    () => editSection(context, app, section: section),
    reason: reason,
  );
  add(
    sectionMenu,
    l10n.moveSection,
    () => moveSectionDialog(context, app, section!),
    reason: reason,
  );
  add(
    sectionMenu,
    l10n.removeSection,
    () => removeSectionDialog(context, app, section!),
    reason: reason,
  );

  final device = app.selectedDevices.singleOrNull;
  final branch =
      device == null
          ? app.sheet.structure
          : app.resolver.contextFor(app.componentFor(device));
  final tree = device == null ? l10n.sheets : l10n.devices;
  if (branch.isEmpty) {
    add(
      tree,
      l10n.renameBranch,
      () {},
      reason: c.openSheet ?? l10n.commandNoBranch,
      keywords: l10n.moveStructureBranch,
    );
  }
  for (final aspect in StructureAspect.values) {
    final path = branch.paths[aspect.index];
    for (var i = 1; i <= path.length; i++) {
      final prefix = path.take(i).toList();
      add(
        '$tree → ${aspect.label(prefix)}',
        l10n.renameBranch,
        () => renameStructureBranchDialog(context, app, aspect, prefix),
        reason: c.openSheet ?? c.editable,
        keywords: l10n.moveStructureBranch,
      );
    }
  }
}

void _settings(CommandCatalog c) {
  final add = c.add;
  final app = c.app, context = c.context;
  final sheet = app.sheet;
  final settings = '${l10n.sheets} → ${l10n.numberPaperAndProperties}';
  void show(SheetSettingsSection section) =>
      editSheetSettings(context, app, section: section);
  final areas =
      c.writableSheet ??
      (app.project.analyses(sheet) ? null : l10n.openAnElectricalSheetFirst);
  add(
    settings,
    l10n.frameSheetStructure,
    () => show(SheetSettingsSection.structure),
    reason: c.writableSheet,
    keywords:
        '${l10n.functionDesignation} ${l10n.locationDesignation} ${l10n.productDesignation}',
  );
  add(
    settings,
    l10n.structureAreas,
    () => show(SheetSettingsSection.areas),
    reason: areas,
    keywords: '${l10n.addStructureArea} ${l10n.sheetProperties}',
    icon: Icons.select_all,
  );
  add(
    '$settings → ${l10n.structureAreas}',
    l10n.adoptStructure,
    () => show(SheetSettingsSection.adopt),
    reason: areas,
    icon: Icons.account_tree_outlined,
  );
  add(
    settings,
    l10n.paper,
    () => show(SheetSettingsSection.paper),
    reason: c.writableSheet,
    keywords: '${l10n.a3Landscape} ${l10n.a4Landscape}',
  );
  add(
    l10n.properties,
    l10n.referenceSettings,
    () => showReferenceSettings(
      context,
      app,
      source: app.selectedDevices.singleOrNull,
    ),
    reason: c.editable,
    keywords: l10n.captionSchemes,
  );
  add(
    l10n.properties,
    l10n.anotherComponentView,
    () => showOccurrenceDialog(context, app),
    reason: c.electrical,
  );

  final report = c.report ?? c.writableSheet;
  add(
    l10n.commandToolbar,
    l10n.reportProperties,
    () => show(SheetSettingsSection.report),
    reason: report,
    keywords: l10n.commandReports,
    icon: Icons.table_chart_outlined,
  );
  add(
    l10n.reportProperties,
    l10n.reportContent,
    () => show(SheetSettingsSection.report),
    reason: report,
    keywords: [
      l10n.commandReports,
      l10n.purchaseReport,
      l10n.partsBreakdown,
      for (final kind in BomReportKind.values)
        reportKindTitle(kind, Languages.current),
    ].join(' '),
  );
  add(
    l10n.reportProperties,
    l10n.reportTemplateEdit,
    () => show(SheetSettingsSection.template),
    reason: report,
    keywords:
        '${l10n.commandReports} ${l10n.reportTemplateColumns} ${l10n.reportTemplateRules}',
  );

  final mounting = c.mounting;
  add(
    l10n.commandToolbar,
    l10n.viewAndScale,
    () => editMountingView(context, app),
    reason:
        c.writableSheet ??
        (sheet.type == SheetType.cabinetLayout ? null : l10n.commandCabinet),
    keywords: l10n.configureMountingView,
  );
  add(
    l10n.commandToolbar,
    l10n.cabinetSetup,
    () => showCabinetSetup(context, app),
    reason: mounting,
    icon: Icons.straighten,
  );
  add(
    l10n.cabinetSetup,
    Msg.cabinetWiring.render(),
    () => showCabinetSetup(context, app, section: CabinetSection.wiring),
    reason: mounting,
    keywords: '${l10n.wireReserve} ${l10n.wireLoop}',
  );
  add(
    l10n.cabinetSetup,
    l10n.cabinetRailAdd,
    () => showCabinetSetup(context, app, section: CabinetSection.rail),
    reason: mounting,
    keywords: l10n.cabinetRailEdit,
  );
  add(
    l10n.cabinetSetup,
    l10n.cabinetZoneAdd,
    () => showCabinetSetup(context, app, section: CabinetSection.zone),
    reason: mounting,
    keywords: l10n.cabinetZoneEdit,
  );
  add(
    l10n.commandToolbar,
    l10n.cabinetMechanics,
    () => showCabinetMechanics(context, app),
    reason: mounting,
    icon: Icons.architecture,
    keywords: [
      l10n.mechanicalHole,
      l10n.mechanicalSlot,
      l10n.mechanicalBar,
      Msg.cableDuct.render(),
      l10n.mechanicalMeasure,
    ].join(' '),
  );
  add(
    l10n.cabinetMechanics,
    l10n.cabinetBreakdown,
    () => showCabinetMechanics(context, app, breakdown: true),
    reason: mounting,
    keywords: '${l10n.cabinetMassTotal} ${l10n.cabinetHeatTotal}',
  );
  add(
    l10n.commandToolbar,
    l10n.placeComponent,
    () => showMountPlacementDialog(context, app),
    reason: mounting,
  );
}
