// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../editor/schematic_canvas.dart';
import '../l10n/language.dart';
import '../widgets/article_details.dart' show chooseArticle;
import '../widgets/component_operations.dart';
import '../widgets/frame_settings_draft.dart';
import '../widgets/inventory.dart';
import '../widgets/occurrence_dialog.dart';
import '../widgets/properties_panel.dart';
import '../widgets/symbol_replacement.dart';
import '../widgets/terminal_editor.dart';
import '../widgets/wire_numbering.dart';
import '../widgets/wire_properties.dart';
import 'command_catalog.dart';

void addSelectionCommands(CommandCatalog c) {
  final app = c.app, context = c.context;
  final add = c.add;
  final selected = c.openSheet == null && app.selectedIds.length == 1;
  final device = selected ? app.selectedDevices.singleOrNull : null;
  final placement = selected ? app.selectedPlacements.singleOrNull : null;
  final graphic = selected ? app.selectedGraphics.singleOrNull : null;
  final componentId =
      device?.componentId ?? placement?.componentId ?? graphic?.cableId;
  final component =
      componentId == null ? null : app.project.componentById(componentId);
  final selection =
      c.openSheet ??
      c.editable ??
      (app.mode != CanvasMode.select ||
              app.viewport.hasActiveGesture ||
              app.pastePreview != null
          ? l10n.commandFinishTool
          : null);
  final edit = c.writableSheet ?? selection;
  final properties = l10n.properties;
  final missing = edit ?? (device == null ? l10n.commandSelectDevice : null);
  final terminal =
      missing ??
      (device?.symbol is TerminalSymbolSpec && component?.terminal != null
          ? null
          : l10n.commandSelectTerminal);

  add(
    properties,
    l10n.deviceProperties,
    () =>
        showDeviceProperties(context, app, device!.id, commandTarget: c.target),
    reason: missing,
    keywords:
        '${l10n.designation} ${l10n.descriptionLabel} ${l10n.contactImage}',
  );
  if (device != null) {
    final resolver = app.resolver;
    final main = resolver.mainOccurrence(device.componentId);
    if (main != null &&
        main.device.id != device.id &&
        main.device.functionId == device.functionId) {
      add(
        properties,
        l10n.mainOccurrenceAt(occurrenceAddress(resolver, main)),
        () => app.navigateToDevice(main.sheet.id, main.device.id),
        reason: selection,
      );
    }
    for (final other in resolver.otherOccurrences(device)) {
      add(
        properties,
        l10n.occurrenceDetails(
          resolver.isMainFunction(other.device) ? l10n.main : l10n.auxiliary,
          occurrenceAddress(resolver, other),
          other.sheet.name,
          decimal(other.device.position.x),
          decimal(other.device.position.y),
        ),
        () => app.navigateToDevice(other.sheet.id, other.device.id),
        reason: selection,
      );
    }
  }
  add(
    properties,
    l10n.setAsMainFunction,
    () => app.setMainFunction(app.activeSheetId, device!.id),
    reason: missing ?? (device!.isMainFunction ? l10n.mainFunction : null),
  );
  add(
    properties,
    l10n.functionBlockAndTerminals,
    () => editPorts(context, app, device!),
    reason: missing,
  );
  add(
    properties,
    l10n.terminalDirections14,
    () => editTerminalDirections(context, app, device!, app.activeSheetId),
    reason: terminal,
  );
  add(properties, l10n.selectTerminalStripOnSheet, () {
    final strip = component!.terminal!.stripId;
    final resolver = app.resolver;
    app.cancelTool();
    app.select({
      for (final d in app.sheet.devices)
        if (resolver.components[d.componentId]?.terminal?.stripId == strip)
          d.id,
    });
  }, reason: terminal);
  add(
    properties,
    l10n.assignToAnotherComponentFunction,
    () => showOccurrenceDialog(context, app, replace: device),
    reason: missing,
  );
  add(
    properties,
    l10n.componentArticleAndAvailability,
    () => editComponent(context, app, component: component),
    reason: selection ?? (component == null ? l10n.commandSelectDevice : null),
    keywords: l10n.componentAndDimensions,
  );
  add(
    properties,
    l10n.editAssignedArticle,
    () => editArticle(
      context,
      app,
      article: app.project.articleById(component!.articleId!),
    ),
    reason:
        selection ??
        (component?.articleId == null ? l10n.commandSelectArticle : null),
  );
  add(
    properties,
    l10n.removeOccurrenceOnly,
    app.deleteSelection,
    reason: missing,
  );
  add(
    properties,
    l10n.cabinetRequirements,
    () => showMountPlacementDialog(context, app, placement: placement),
    reason: edit ?? (placement == null ? l10n.commandSelectPlacement : null),
  );
  add(
    properties,
    l10n.removePhysicalPlacement,
    app.deleteSelection,
    reason: edit ?? (placement == null ? l10n.commandSelectPlacement : null),
  );
  add(
    properties,
    l10n.removeMarker,
    app.deleteSelection,
    reason:
        edit ??
        (app.selectedMarkers.isEmpty ||
                app.selectedMarkers.length != app.selectedIds.length
            ? l10n.commandSelectMarker
            : null),
  );
  final ids = app.selectedDevices.map((d) => d.id).toList();
  final choices =
      ids.isNotEmpty && ids.length == app.selectedIds.length
          ? symbolReplacements(app.sheet, ids, project: app.project)
          : const <SymbolDefinition>[];
  add(
    properties,
    l10n.replaceSymbols,
    () => chooseReplacement(context, app, ids, choices),
    reason: edit ?? (choices.isEmpty ? l10n.commandSelectDevice : null),
  );

  final wire = selected ? app.selectedWires.singleOrNull : null;
  final wireReason = edit ?? (wire == null ? l10n.commandSelectWire : null);
  add(
    properties,
    l10n.wireProperties,
    () => showWireProperties(
      context,
      FrameEditGuard(app, sheetId: app.activeSheetId),
      wire!,
    ),
    reason: wireReason,
  );
  add(
    properties,
    l10n.removeWire,
    () => app.deleteWire(wire!.id),
    reason:
        wireReason ?? (wire!.isAutomatic ? l10n.commandSelectManualWire : null),
  );
  if (wire != null && app.project.analyses(app.sheet)) {
    add(
      properties,
      l10n.wireNumberPreview,
      () => showWireNumbering(
        context,
        app,
        PhysicalConnections(app.sheet).ofWire(wire.id),
      ),
      reason: wireReason,
    );
  }
  _canvas(c, edit);
  _inventory(c, componentId, selection);
}

void _canvas(CommandCatalog c, String? reason) {
  final menu = '${l10n.commandSelection} → ${l10n.commandMenu}';
  final available = <String>{};
  for (final action in c.app.viewport.selectionMenu()) {
    if (action.title == l10n.mirrorSymbols) continue;
    final group = action.group;
    available.add(action.title);
    if (group?.endsWith(l10n.pinLabelSide) == true) {
      available.add(l10n.pinLabelSide);
    }
    c.add(
      group == null ? menu : '$menu → $group',
      action.title,
      action.run,
      reason: reason,
    );
  }
  for (final (name, hint) in [
    (l10n.bringToFront, l10n.selectAnObject),
    (l10n.sendToBack, l10n.selectAnObject),
    (l10n.makeWireManual, l10n.commandSelectAutoWire),
    (l10n.straightenWire, l10n.commandSelectManualWire),
    (l10n.showPinLabels, l10n.commandNoHidden),
    (l10n.resetLabel, l10n.commandNoAnchor),
    (l10n.hidePinLabel, l10n.commandNoLabels),
    (l10n.pinLabelSide, l10n.commandNoLabels),
    (l10n.alignCableLabels, l10n.commandSelectCable),
    (l10n.resetCableLabels, l10n.commandNoAnchor),
  ]) {
    if (!available.contains(name)) {
      c.add(menu, name, () {}, reason: reason ?? hint);
    }
  }
}

void _inventory(CommandCatalog c, String? id, String? selection) {
  final app = c.app, context = c.context;
  final project = app.project;
  final rows = app.readOnly ? const <ComponentRow>[] : app.bom.components;
  final row = id == null || app.readOnly ? null : app.bom.componentsById[id];
  final guard = c.target;
  final resolver = app.resolver;
  final destinations = <String, List<ComponentRow>>{};
  if (row == null) {
    for (final item in rows) {
      for (final sheetId in componentSheetIds(item)) {
        (destinations[sheetId] ??= []).add(item);
      }
    }
  }
  for (final action in componentMenu(
    app,
    row,
    destinations: destinations.keys,
  )) {
    final value = action.value;
    final cable = value == 'cores' || value == 'mark' || value == 'copyCable';
    final pick = row == null || value == 'delete' || cable && !action.visible;
    final candidates =
        value.startsWith('goto:')
            ? destinations[value.substring(5)]
            : pick
            ? rows.where((item) {
              if (value == 'delete') {
                final id = item.component.id;
                return resolver.occurrencesOf(id).isEmpty &&
                    !resolver.componentInUse(id);
              }
              return hasComponentAction(app, item, value);
            })
            : null;
    final navigation =
        value == 'navigate' || value == 'mounting' || value.startsWith('goto:');
    final reason = switch (value) {
      'article' ||
      'replace' when project.articles.isEmpty => l10n.commandNoArticle,
      _ when candidates?.isEmpty == true =>
        value == 'delete'
            ? l10n.commandNoUnused
            : cable
            ? l10n.commandNoCable
            : l10n.commandNoComponent,
      'mounting' when row != null && !action.visible =>
        row.placementId == null
            ? l10n.commandNoMounting
            : l10n.mountingViewNotConfigured,
      'mark'
          when app.selectedGraphics.singleOrNull?.geometry?.shape !=
              DrawingShape.line =>
        l10n.cableMarkHint,
      _ when !pick && !action.visible => l10n.commandSelectDevice,
      'mount' => c.mounting,
      'mark' || 'show' => c.electrical,
      _ when navigation => null,
      _ => c.writableSheet,
    };
    c.add(
      l10n.devices,
      action.label,
      () async {
        var target = row;
        if (candidates != null) {
          target = await chooseInventoryItem(
            context,
            action.label,
            candidates.toList(),
            (r) => Text(
              [
                resolver.fullDesignation(r.component),
                r.component.description,
                r.article?.name ?? '',
              ].where((text) => text.isNotEmpty).join(' · '),
              key: ValueKey(('choose-component', r.component.id)),
            ),
          );
        }
        if (target == null || !context.mounted || !guard.check(context)) return;
        runComponentAction(context, app, target, value);
      },
      reason:
          (navigation && c.openSheet != null ? c.editable : selection) ??
          reason,
      keywords: value == 'show' ? l10n.anotherViewOfThisComponent : '',
    );
  }

  for (final action in articleMenu()) {
    c.add(
      l10n.articles,
      action.label,
      () async {
        final article = await chooseArticle(context, project, null);
        if (article != null && context.mounted && guard.check(context)) {
          runArticleAction(context, app, article, action.value);
        }
      },
      reason:
          c.editable ??
          (project.articles.isEmpty ? l10n.commandNoArticle : null),
    );
  }
}
