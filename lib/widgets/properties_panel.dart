// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import '../app/property_draft.dart';
import '../services/keyboard_shortcuts.dart';
import '../services/wire_hover_info.dart';
import '../app/theme.dart';
import '../editor/schematic_canvas.dart';
import 'graphic_inspector.dart';
import 'sheet_types.dart';
import 'inventory.dart';
import 'occurrence_dialog.dart';
import 'component_operations.dart';
import 'sheet_settings.dart';
import 'terminal_editor.dart';
import 'symbol_replacement.dart';
import 'continuation_editor.dart';
import 'wire_numbering.dart';
import 'wire_properties.dart';
import 'frame_settings_draft.dart';
import 'reference_settings.dart';

Future<void> showDeviceProperties(
  BuildContext context,
  EditorController owner,
  String deviceId, {
  FrameEditGuard? commandTarget,
}) {
  final guard = commandTarget ?? FrameEditGuard(owner, bindToSelection: false);
  final sheetId = owner.sheet.id;
  return showDialog<void>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text(l10n.deviceProperties),
          content: SizedBox(
            width: 540,
            height: 620,
            child: ListenableBuilder(
              listenable: owner,
              builder: (context, _) {
                final device =
                    owner.isDocumentCurrent(guard.generation)
                        ? owner.project.sheetById(sheetId)?.deviceById(deviceId)
                        : null;
                if (device == null) {
                  return Text(l10n.originalDeviceIsNoLongerOpen);
                }
                return _DeviceInspector(
                  key: ValueKey((deviceId, owner.project.revision)),
                  device: device,
                  controller: owner,
                  sheetId: sheetId,
                  guard: guard,
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.close),
            ),
          ],
        ),
  );
}

class PropertiesPanel extends StatelessWidget {
  const PropertiesPanel({
    super.key,
    required this.controller,
    this.onEditContinuation,
    this.onAddContinuation,
    this.onAddContinuationPeer,
    this.onFollowContinuation,
    this.shortcuts = const KeyboardShortcuts.defaults(),
  });
  final EditorController controller;
  final KeyboardShortcuts shortcuts;
  final ValueChanged<String>? onEditContinuation, onAddContinuationPeer;
  final VoidCallback? onAddContinuation;
  final void Function(String, ContinuationTarget?)? onFollowContinuation;
  @override
  Widget build(BuildContext context) {
    final selected = controller.selectedDevices;
    final graphics = controller.selectedGraphics;
    final wires = controller.selectedWires;
    final markers = controller.selectedMarkers;
    final corners = controller.selectedCorners;
    final selectionCount =
        selected.length +
        graphics.length +
        wires.length +
        markers.length +
        corners.length;
    final c = EcadColors.of(context);
    if (selectionCount == markers.length && markers.length > 1) {
      return ListView(
        padding: const EdgeInsets.all(18),
        children: [
          ContinuationStyleFields(
            markers: markers,
            onChanged: ({flow, side, along}) {
              final commands = continuationStyleCommands(
                controller.sheet,
                markers.map((m) => m.id),
                flow: flow,
                side: side,
                along: along,
              );
              if (commands.isNotEmpty) {
                controller.executeEdit(
                  commands,
                  () => l10n.continuationUpdated,
                );
              }
            },
          ),
          OutlinedButton(
            onPressed: controller.deleteSelection,
            child: Text(l10n.removeMarker),
          ),
        ],
      );
    }
    if (selectionCount == 1 && markers.isNotEmpty) {
      final marker = markers.single;
      final targets = ContinuationIndex(
        controller.project,
      ).targets(sheetId: controller.sheet.id, markerId: marker.id);
      return ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            controller.project.continuationLinkById(marker.linkId)?.label ??
                l10n.missingNet,
          ),
          Text(l10n.net(marker.linkId)),
          OutlinedButton(
            onPressed:
                () =>
                    onEditContinuation != null
                        ? onEditContinuation!(marker.id)
                        : editContinuation(context, controller, marker: marker),
            child: Text(l10n.editContinuationLabel),
          ),
          OutlinedButton(
            onPressed:
                onFollowContinuation == null
                    ? null
                    : () => onFollowContinuation!(marker.id, null),
            child: Text(
              l10n.goToCounterpartWithDetails(
                shortcuts.labelFor(EditorCommand.followContinuation).isEmpty
                    ? ''
                    : ' · ${shortcuts.labelFor(EditorCommand.followContinuation)}',
              ),
            ),
          ),
          OutlinedButton(
            onPressed:
                onAddContinuationPeer == null
                    ? null
                    : () => onAddContinuationPeer!(marker.id),
            child: Text(l10n.anotherMarkerOnThisNet),
          ),
          if (targets.isEmpty) Text(l10n.noCounterpartAddAnotherMarkerToThis),
          for (final target in targets)
            ContinuationTargetTile(
              target: target,
              onTap:
                  onFollowContinuation == null
                      ? null
                      : () => onFollowContinuation!(marker.id, target),
            ),
          OutlinedButton(
            onPressed: controller.deleteSelection,
            child: Text(l10n.removeMarker),
          ),
        ],
      );
    }
    if (controller.selectedPlacements.length == 1) {
      return _MountingInspector(
        key: ValueKey(
          '${controller.documentSessionId}-${controller.project.revision}-${controller.selectedPlacements.single.id}',
        ),
        controller: controller,
        placement: controller.selectedPlacements.single,
      );
    }
    if (selectionCount == 0) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const SizedBox(height: 20),
          const Icon(Icons.touch_app_outlined, size: 32),
          const SizedBox(height: 16),
          Text(
            l10n.selectAnObject,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Text(
            l10n.clickADeviceOrGraphicToOpen,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: c.muted, height: 1.35),
          ),
          const SizedBox(height: 28),
          const Divider(),
          const SizedBox(height: 20),
          Text(
            l10n.currentSheet,
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          _info(l10n.name, controller.sheet.name),
          _info(l10n.devices, '${controller.sheet.devices.length}'),
          _info(l10n.wires, '${AutoConnect.wires(controller.sheet).length}'),
          _info(l10n.graphics, '${controller.sheet.graphics.length}'),
          _info(l10n.grid, l10n.gridSpacing),
          OutlinedButton(
            onPressed:
                controller.readOnly || controller.showingProposal
                    ? null
                    : () =>
                        controller.toggleSheetLock(controller.activeSheetId),
            child: Text(
              controller.sheet.locked ? l10n.unlockSheet : l10n.sheetLocked,
            ),
          ),
          OutlinedButton(
            onPressed: () => editSheetSettings(context, controller),
            child: Text(l10n.numberPaperAndSheetProperties),
          ),
          OutlinedButton(
            onPressed:
                controller.readOnly || controller.showingProposal
                    ? null
                    : () => showReferenceSettings(context, controller),
            child: Text(l10n.referenceSettings),
          ),
          if (controller.sheet.type == SheetType.cabinetLayout) ...[
            OutlinedButton(
              onPressed: () => editMountingView(context, controller),
              child: Text(l10n.configureMountingView),
            ),
            if (controller.activeLayout != null)
              OutlinedButton(
                onPressed: () => showCabinetSetup(context, controller),
                child: Text(l10n.cabinetSetup),
              ),
            if (controller.activeLayout != null)
              OutlinedButton(
                onPressed: () => showCabinetMechanics(context, controller),
                child: Text(l10n.cabinetMechanics),
              ),
            OutlinedButton(
              onPressed: () => showMountPlacementDialog(context, controller),
              child: Text(l10n.placeComponent),
            ),
          ],
          if (electricalSheet(controller.sheet)) ...[
            OutlinedButton(
              onPressed: () => showOccurrenceDialog(context, controller),
              child: Text(l10n.anotherComponentView),
            ),
            OutlinedButton(
              onPressed: onAddContinuation ?? controller.setContinuationTool,
              child: Text(l10n.insertContinuation),
            ),
          ],
          const SizedBox(height: 10),
          Text(l10n.sheetTypeName, style: TextStyle(fontSize: 13)),
          const SizedBox(height: 8),
          SheetTypeSelector(
            value: controller.sheet.type,
            onChanged:
                controller.showingProposal ? null : controller.setSheetType,
          ),
          const SizedBox(height: 20),
          Text(
            l10n.shiftClickExtendsTheSelectionDragAcross,
            style: TextStyle(fontSize: 13, height: 1.35, color: c.muted),
          ),
        ],
      );
    }
    if (selectionCount == 1 && wires.isNotEmpty) {
      final wire = wires.single;
      final source = controller.project;
      final blocked = controller.showingProposal || controller.readOnly;
      return _WireDetails(
        controller: controller,
        wire: wire,
        children: [
          Text(wireSelectionLabel(controller.resolver, controller.sheet, wire)),
          const SizedBox(height: 12),
          Text(Msg.selectWireEnds.render()),
          if (wire.isAutomatic) ...[
            Text(l10n.anAutomaticConnectionCannotBeDeletedAs),
            OutlinedButton(
              onPressed:
                  blocked
                      ? null
                      : () => controller.makeWireManual(source, wire),
              child: Text(l10n.makeWireManual),
            ),
          ] else ...[
            Text(l10n.dragWireSegment),
            if (WireEdit.straighten(controller.sheet, wire) case final edit?)
              OutlinedButton(
                onPressed:
                    blocked ? null : () => controller.editWire(source, edit),
                child: Text(l10n.straightenWire),
              ),
            OutlinedButton(
              onPressed: blocked ? null : () => controller.deleteWire(wire.id),
              child: Text(l10n.removeWire),
            ),
          ],
        ],
      );
    }
    if (selectionCount > 1 || corners.isNotEmpty) {
      return ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
            l10n.selectedObjects(selectionCount),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed:
                    selectionCount == wires.length
                        ? null
                        : controller.rotateSelection,
                icon: const Icon(Icons.rotate_right, size: 16),
                label: Text(l10n.rotate),
              ),
              OutlinedButton.icon(
                onPressed:
                    selectionCount == wires.length
                        ? null
                        : controller.duplicateSelection,
                icon: const Icon(Icons.copy_outlined, size: 16),
                label: Text(l10n.duplicate),
              ),
            ],
          ),
          if (selectionCount == selected.length)
            ReplaceSymbolButton(controller: controller, devices: selected),
          const SizedBox(height: 20),
          for (final device in selected.take(100))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: SymbolPreview(
                kind: device.kind ?? DeviceKind.terminal,
                snapshot: device.snapshot,
                palette: c.canvasPalette,
                size: 28,
              ),
              title: Text(
                controller.resolver.fullDesignation(
                  controller.componentFor(device),
                  functionId: device.functionId,
                ),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                device.kind == null
                    ? l10n.genericBlock
                    : device.symbolDrawing.label,
                style: const TextStyle(fontSize: 12),
              ),
              onTap: () => controller.select({device.id}),
            ),
          for (final graphic in graphics.take(100))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                graphic.kind == DrawingKind.text
                    ? Icons.text_fields
                    : Icons.draw_outlined,
                size: 22,
              ),
              title: Text(
                graphic.kind == DrawingKind.text
                    ? graphic.text
                    : graphicKindLabel(graphic.kind),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => controller.select({graphic.id}),
            ),
          for (final marker in markers.take(100))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                l10n.continuation(
                  controller.project
                          .continuationLinkById(marker.linkId)
                          ?.label ??
                      l10n.missingNet,
                ),
              ),
              onTap: () => controller.select({marker.id}),
            ),
          for (final corner in corners.take(100))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(junctionLabel(corner)),
              onTap: () => controller.select({corner.id}),
            ),
          for (final wire in wires.take(100))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                wireSelectionLabel(controller.resolver, controller.sheet, wire),
              ),
              onTap: () => controller.select({wire.id}),
            ),
          if ([
            selected,
            graphics,
            wires,
            markers,
            corners,
          ].any((items) => items.length > 100))
            Text(l10n.showingTheFirst100ObjectsOfEach),
        ],
      );
    }
    if (graphics.isNotEmpty) {
      return GraphicInspector(
        key: ValueKey(
          '${controller.documentSessionId}-${graphics.single.id}-${controller.project.revision}',
        ),
        graphic: graphics.single,
        controller: controller,
      );
    }
    return _DeviceInspector(
      key: ValueKey(
        '${controller.documentSessionId}-${selected.single.id}-${controller.project.revision}',
      ),
      device: selected.single,
      controller: controller,
      sheetId: controller.sheet.id,
    );
  }

  Widget _info(String title, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        SizedBox(
          width: 80,
          child: Text(title, style: const TextStyle(fontSize: 13)),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

class _WireDetails extends StatelessWidget {
  const _WireDetails({
    required this.controller,
    required this.wire,
    required this.children,
  });
  final EditorController controller;
  final Wire wire;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final sheet = controller.sheet;
    final guard = FrameEditGuard(controller, sheetId: sheet.id);
    final local =
        controller.project.analyses(sheet) ? PhysicalConnections(sheet) : null;
    final path = local?.ofWire(wire.id);
    final targets =
        local?.targets(wire.id).toList() ?? const <PhysicalTarget>[];
    final entries = [
      ...children,
      OutlinedButton(
        onPressed: () => showWireProperties(context, guard, wire),
        child: Text(l10n.wireProperties),
      ),
      if (path != null) ...[
        if (PotentialIndex(controller.project).ofWire(wire) case final p?) ...[
          const SizedBox(height: 16),
          Text(l10n.potential, style: Theme.of(context).textTheme.titleSmall),
          if (p.conflict case final other?)
            Text(
              Msg.potentialConflict(p.source.name, other.name).render(),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final source in [
            p.source,
            if (p.conflict case final other?) other,
          ])
            Text(_sourceLabel(source)),
          if (p.distance > 0) Text(l10n.potentialPassages(p.distance)),
        ],
        const SizedBox(height: 16),
        if (controller.project.wireNumbers != null)
          if (WireNumbering(controller.project).bindingFor(wire.id)
              case final binding?)
            Text(
              '${Msg.reportWireNumber.render()} · ${binding.number} · ${(binding.fixed ? Msg.reportNumberFixed : Msg.reportNumberAssigned).render()}',
            ),
        OutlinedButton(
          onPressed: () => showWireNumbering(context, controller, path),
          child: Text(l10n.wireNumberPreview),
        ),
        const SizedBox(height: 12),
        Text(l10n.localWireEnds, style: Theme.of(context).textTheme.titleSmall),
        if (path.closed)
          Text(l10n.closedWireLoop)
        else
          for (final side in WireSide.values)
            if (!targets.any((t) => t.side == side))
              Text(_label(side, l10n.routeWithoutAConnectedDeviceTerminal)),
      ],
    ];
    return ListView.builder(
      padding: const EdgeInsets.all(18),
      itemCount: entries.length + targets.length,
      itemBuilder: (context, index) {
        if (index < entries.length) return entries[index];
        final target = targets[index - entries.length];
        final info = describeWireHoverEndpoint(
          resolver: controller.resolver,
          sheet: sheet,
          endpoint: target.endpoint,
        );
        final title = Text(_label(target.side, info.label));
        if (target.endpoint case ContinuationRef(:final markerId)) {
          final marker = sheet.continuationById(markerId);
          if (marker == null) return title;
          final destination = ContinuationTarget(sheet: sheet, marker: marker);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: title,
            subtitle: Text(
              '${fullPageDesignation(sheet)} · ${continuationLocation(destination)}',
            ),
            onTap:
                controller.showingProposal
                    ? null
                    : () {
                      if (controller.viewport.hasActiveGesture ||
                          !identical(sheet, controller.sheet) ||
                          controller.selectedIds.singleOrNull != wire.id) {
                        return;
                      }
                      controller.select({markerId});
                      controller.viewport.revealContinuation(
                        documentIdentity: controller,
                        sheetId: sheet.id,
                        markerId: markerId,
                      );
                    },
          );
        }
        return title;
      },
    );
  }

  String _sourceLabel(PotentialSource source) {
    final sheet = controller.resolver.sheets[source.sheetId]!;
    return [
      source.name,
      if (source.protective) l10n.protectiveConductor,
      if (source.scope.isNotEmpty)
        '${l10n.continuationScope} · ${source.scope}',
      l10n.potentialSource(fullPageDesignation(sheet), source.markerId),
    ].join(' · ');
  }

  String _label(WireSide side, String value) =>
      side == WireSide.from ? l10n.labelFrom(value) : l10n.to(value);
}

class _DeviceInspector extends StatefulWidget {
  const _DeviceInspector({
    super.key,
    required this.device,
    required this.controller,
    required this.sheetId,
    this.guard,
  });
  final FrameEditGuard? guard;
  final Device device;
  final EditorController controller;
  final String sheetId;
  @override
  State<_DeviceInspector> createState() => _DeviceInspectorState();
}

class _DeviceDraft extends PositionDraft {
  _DeviceDraft(EditorController app, String sheetId, this.device)
    : component = app.componentFor(device),
      automaticImage = app.resolver.automaticImageFor(device),
      super(app, sheetId, device.id);

  final Device device;
  final Component component;
  @override
  bool get current =>
      identical(app.project.sheetById(sheetId)?.deviceById(objectId), device) &&
      identical(app.project.componentById(component.id), component) &&
      app.resolver.automaticImageFor(device) == automaticImage;

  late int level = component.electrical!.functionById(device.functionId)!.level;
  late final initialDesignation =
      component.reference?.localDesignation ??
      component.terminal?.number ??
      component.designation ??
      '';
  late final designation = TextEditingController(text: initialDesignation);
  late final description = TextEditingController(text: component.description);
  late ContactImageSettings? image = device.labels.contactImage;
  late final imageX = coordinate(device.labels.imageAnchor?.x);
  late final imageY = coordinate(device.labels.imageAnchor?.y);
  final bool automaticImage;
  bool get manualImage => imageX.text.isNotEmpty || imageY.text.isNotEmpty;

  void resetImagePosition() {
    imageX.clear();
    imageY.clear();
  }

  late bool hideStripLabel = switch (device.symbol) {
    TerminalSymbolSpec s => s.hideStripLabel,
    _ => false,
  };
  late final x = coordinate(device.position.x);
  late final y = coordinate(device.position.y);

  @override
  void resetFields() {
    super.resetFields();
    designation.text = initialDesignation;
    description.text = component.description;
  }

  @override
  void dispose() {
    designation.dispose();
    description.dispose();
    super.dispose();
  }

  @override
  bool get changed {
    final saved = device.labels.contactImage;
    final function = component.electrical!.functionById(device.functionId)!;
    return designation.text != initialDesignation ||
        level != function.level ||
        image?.form != saved?.form ||
        image?.place != saved?.place ||
        (image != null || automaticImage) &&
            (!coordinateUnchanged(imageX) || !coordinateUnchanged(imageY)) ||
        description.text != component.description ||
        !coordinateUnchanged(x) ||
        !coordinateUnchanged(y) ||
        device.symbol is TerminalSymbolSpec &&
            hideStripLabel !=
                (device.symbol as TerminalSymbolSpec).hideStripLabel;
  }

  @override
  bool commit() {
    final labels = device.labels;
    final next = device.copyWith(
      labels:
          image == null && !automaticImage
              ? labels.copyWith(contactImage: null)
              : labels.positionImage(
                image,
                manualImage
                    ? Vec2(parseDecimal(imageX.text), parseDecimal(imageY.text))
                    : null,
              ),
      symbol: switch (device.symbol) {
        TerminalSymbolSpec s => s.copyWith(hideStripLabel: hideStripLabel),
        _ => null,
      },
      position: Vec2(parseDecimal(x.text), parseDecimal(y.text)),
    );
    final updated =
        component.terminal == null
            ? component
            : component.withTerminalLevel(device.functionId, level);
    return app.confirmBlockEdit(
      [
        UpdateComponent(
          updated.copyWith(
            designation:
                component.reference == null && component.terminal == null
                    ? designation.text.trim()
                    : component.legacyDesignation,
            reference: component.reference?.copyWith(
              localDesignation: designation.text,
            ),
            terminal: component.terminal?.copyWith(
              number: designation.text.trim(),
            ),
            description: description.text.trim(),
          ),
        ),
        UpdateDevice(sheetId, next),
      ],
      () => l10n.propertiesUpdated,
      expectedRevision: app.project.revision,
      afterReviewed: discard,
    );
  }
}

class _DeviceInspectorState extends State<_DeviceInspector> {
  late final draft = PropertyDraft.attach(
    widget.controller,
    widget.sheetId,
    widget.device.id,
    () => _DeviceDraft(widget.controller, widget.sheetId, widget.device),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    draft.setLanguage(Localizations.localeOf(context).languageCode);
  }

  @override
  void dispose() {
    draft.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.controller, device = widget.device;
    final component = draft.component;
    final function = component.electrical!.functionById(device.functionId)!;
    final resolver = app.resolver;
    final contacts = resolver.contactRows(device);
    final main = resolver.mainOccurrence(component.id);
    final mountingRow =
        app.bom.components
            .where(
              (r) =>
                  r.component.id == component.id &&
                  r.placementId != null &&
                  r.mountingSheetIds.isNotEmpty,
            )
            .firstOrNull;
    bool ready(LocalizedText message) {
      if (!draft.changed) return true;
      setState(() => draft.error = message);
      return false;
    }

    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Text(
          resolver.fullDesignation(component, functionId: device.functionId),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(function.name),
        if (device.symbol is BuiltinSymbolSpec &&
            device.symbolDrawing.label != function.name)
          Text(l10n.drawnWithSymbol(device.symbolDrawing.label)),
        Text(
          resolver.isMainFunction(device)
              ? l10n.mainFunction
              : l10n.auxiliaryFunction,
          key: const ValueKey('device-function-role'),
        ),
        if (main != null &&
            main.device.id != device.id &&
            main.device.functionId == device.functionId)
          TextButton(
            onPressed: () {
              if (ModalRoute.of(context) is DialogRoute) Navigator.pop(context);
              app.navigateToDevice(main.sheet.id, main.device.id);
            },
            child: Text(
              l10n.mainOccurrenceAt(occurrenceAddress(resolver, main)),
            ),
          ),
        if (!device.isMainFunction)
          OutlinedButton(
            key: const ValueKey('set-main-function'),
            onPressed: () => app.setMainFunction(widget.sheetId, device.id),
            child: Text(l10n.setAsMainFunction),
          ),
        Text(
          l10n.onThisSheet(
            resolver.relativeDesignation(
              component,
              app.project.sheetById(widget.sheetId)!.structure,
              functionId: device.functionId,
            ),
          ),
        ),
        const SizedBox(height: 16),
        formField(
          component.terminal == null ? l10n.designation : l10n.terminalNumber,
          draft.designation,
        ),
        if (component.terminal != null) ...[
          DropdownButtonFormField<int>(
            key: const ValueKey('terminal-level'),
            initialValue: draft.level,
            decoration: InputDecoration(labelText: l10n.terminalLevelLabel),
            items: [
              for (var n = 1; n <= TerminalAssignment.maxLevel; n++)
                DropdownMenuItem(
                  value: n,
                  enabled:
                      !component.electrical!.functions.any(
                        (f) => f.id != function.id && f.level == n,
                      ),
                  child: Text(l10n.terminalLevelName(n)),
                ),
            ],
            onChanged: (n) => setState(() => draft.level = n!),
          ),
          if (device.symbol is TerminalSymbolSpec)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l10n.hideTerminalStripDesignation),
              subtitle: Text(l10n.forThisTerminalAtTheStartOf),
              value: draft.hideStripLabel,
              onChanged:
                  (value) => setState(() => draft.hideStripLabel = value!),
            ),
          if (app.activeSheetId == widget.sheetId)
            OutlinedButton(
              onPressed: () {
                if (!ready(
                  () => l10n.applyPropertyChangesBeforeChoosingATerminal,
                )) {
                  return;
                }
                if (ModalRoute.of(context) is DialogRoute) {
                  Navigator.pop(context);
                }
                final strip = component.terminal!.stripId;
                app.cancelTool();
                app.select({
                  for (final member in app.sheet.devices)
                    if (resolver
                            .components[member.componentId]
                            ?.terminal
                            ?.stripId ==
                        strip)
                      member.id,
                });
              },
              child: Text(l10n.selectTerminalStripOnSheet),
            ),
        ],
        const SizedBox(height: 12),
        formField(l10n.descriptionLabel, draft.description),
        const SizedBox(height: 12),
        formField(l10n.xPosition, draft.x),
        const SizedBox(height: 12),
        formField(l10n.yPosition, draft.y),
        OutlinedButton(
          onPressed:
              app.readOnly || app.showingProposal
                  ? null
                  : () {
                    if (ready(() => l10n.applyBeforeReferenceSettings)) {
                      showReferenceSettings(context, app, source: device);
                    }
                  },
          child: Text(l10n.referenceSettings),
        ),
        if (contacts.isNotEmpty || device.labels.contactImage != null)
          CheckboxListTile(
            key: const ValueKey('contact-image'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              draft.automaticImage
                  ? l10n.customContactImage
                  : l10n.contactImage,
            ),
            value: draft.image != null,
            onChanged:
                (enabled) => setState(() {
                  draft.image =
                      enabled!
                          ? device.labels.contactImage ??
                              const ContactImageSettings()
                          : null;
                }),
          ),
        if (draft.image case final settings?) ...[
          DropdownButtonFormField<ContactImageForm>(
            key: const ValueKey('contact-image-form'),
            initialValue: settings.form,
            isExpanded: true,
            decoration: InputDecoration(labelText: l10n.contactImageForm),
            items: [
              DropdownMenuItem(
                value: ContactImageForm.mirror,
                child: Text(l10n.contactImageMirror),
              ),
              DropdownMenuItem(
                value: ContactImageForm.cross,
                child: Text(l10n.contactImageCross),
              ),
            ],
            onChanged:
                (form) =>
                    setState(() => draft.image = settings.copyWith(form: form)),
          ),
          CheckboxListTile(
            key: const ValueKey('contact-image-bottom'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(l10n.contactImageBottom),
            value: settings.place == ContactImagePlace.bottom,
            onChanged:
                (bottom) => setState(() {
                  draft.image = settings.copyWith(
                    place:
                        bottom!
                            ? ContactImagePlace.bottom
                            : ContactImagePlace.symbol,
                  );
                  draft.resetImagePosition();
                }),
          ),
        ],
        if (draft.image != null ||
            draft.automaticImage && contacts.isNotEmpty) ...[
          for (final (label, controller) in [
            (l10n.contactImageOffsetX, draft.imageX),
            (l10n.contactImageOffsetY, draft.imageY),
          ]) ...[
            const SizedBox(height: 12),
            formField(
              label,
              controller,
              hint: l10n.contactImageAutomatic,
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (draft.manualImage)
            TextButton(
              onPressed: () => setState(draft.resetImagePosition),
              child: Text(l10n.contactImageReset),
            ),
        ],
        if (draft.error case final message?) Text(message()),
        const SizedBox(height: 16),
        FilledButton(
          onPressed:
              () => setState(() {
                if (widget.guard?.active == false) {
                  draft.error = () => l10n.commandTargetChanged;
                  return;
                }
                draft.apply();
              }),
          child: Text(l10n.applyProperties),
        ),
        if (app.activeSheetId == widget.sheetId &&
            device.symbol is BuiltinSymbolSpec)
          ReplaceSymbolButton(
            controller: app,
            devices: [device],
            beforeOpen: () => ready(() => l10n.applyBeforeReplacing),
          ),
        OutlinedButton(
          onPressed:
              () => editPorts(context, app, device, target: widget.guard),
          child: Text(l10n.functionBlockAndTerminals),
        ),
        if (device.symbol is TerminalSymbolSpec)
          OutlinedButton(
            onPressed: () async {
              final ok = await editTerminalDirections(
                context,
                app,
                device,
                widget.sheetId,
              );
              if (mounted && ok == false) {
                setState(() => draft.error = app.statusText);
              }
            },
            child: Text(l10n.terminalDirections14),
          ),
        OutlinedButton(
          onPressed:
              () => editComponent(
                context,
                app,
                component: component,
                target: widget.guard,
              ),
          child: Text(l10n.componentArticleAndAvailability),
        ),
        OutlinedButton(
          onPressed: () {
            if (ready(() => l10n.applyBeforeArticleChange)) {
              replaceArticle(context, app, component);
            }
          },
          child: Text(
            component.articleId == null
                ? l10n.articleAssign
                : l10n.articleReplace,
          ),
        ),
        if (component.articleId case final id?)
          TextButton(
            onPressed:
                () => editArticle(
                  context,
                  app,
                  article: app.project.articleById(id),
                ),
            child: Text(l10n.editAssignedArticle),
          ),
        OutlinedButton(
          onPressed: () => showOccurrenceDialog(context, app, replace: device),
          child: Text(l10n.assignToAnotherComponentFunction),
        ),
        if (component.terminal == null)
          OutlinedButton(
            onPressed:
                () => showFunctionTransfer(
                  context,
                  app,
                  component,
                  functionId: function.id,
                ),
            child: Text(l10n.transferFunction),
          ),
        if (mountingRow != null)
          OutlinedButton(
            onPressed: () => navigateToMounting(context, app, mountingRow),
            child: Text(l10n.chooseMountingView),
          ),
        OutlinedButton(
          onPressed:
              () => showOccurrenceDialog(
                context,
                app,
                component: component,
                sheetId: widget.sheetId,
              ),
          child: Text(l10n.anotherViewOfThisComponent),
        ),
        for (final port in resolver.ports(device))
          ListTile(
            dense: true,
            title: Text('${port.label} · ${port.signal}'),
            subtitle: Text(
              port.connectable ? l10n.wiringTerminal : l10n.referenceTerminal,
            ),
          ),
        for (final occurrence in resolver.otherOccurrences(device))
          TextButton(
            onPressed: () {
              if (ModalRoute.of(context) is DialogRoute) Navigator.pop(context);
              app.navigateToDevice(occurrence.sheet.id, occurrence.device.id);
            },
            child: Text(
              l10n.occurrenceDetails(
                resolver.isMainFunction(occurrence.device)
                    ? l10n.main
                    : l10n.auxiliary,
                [
                  fullPageDesignation(occurrence.sheet),
                  if (resolver.occurrenceZone(occurrence) case final address?)
                    address.label,
                ].join(' · '),
                occurrence.sheet.name,
                decimal(occurrence.device.position.x),
                decimal(occurrence.device.position.y),
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed:
              () => app.executeEdit([
                UpdateDevice(
                  widget.sheetId,
                  device.copyWith(rotation: (device.rotation + 90) % 360),
                ),
              ], () => l10n.occurrenceRotated),
          icon: const Icon(Icons.rotate_right),
          label: Text(l10n.rotate90),
        ),
        OutlinedButton.icon(
          onPressed:
              () => app.executeEdit([
                DeleteDevices(widget.sheetId, {device.id}),
              ], () => l10n.occurrenceRemoved),
          icon: const Icon(Icons.delete_outline),
          label: Text(l10n.removeOccurrenceOnly),
        ),
      ],
    );
  }
}

class _MountingInspector extends StatefulWidget {
  const _MountingInspector({
    super.key,
    required this.controller,
    required this.placement,
  });
  final EditorController controller;
  final MountingPlacement placement;
  @override
  State<_MountingInspector> createState() => _MountingInspectorState();
}

class _MountingDraft extends PositionDraft {
  _MountingDraft(EditorController app, this.placement)
    : layoutId = app.activeLayout!.id,
      super(app, app.activeSheetId, placement.id);

  final String layoutId;
  final MountingPlacement placement;
  late final x = coordinate(placement.centerMm.x);
  late final y = coordinate(placement.centerMm.y);

  @override
  bool get current =>
      app.activeSheetId == sheetId &&
      app.activeLayout?.id == layoutId &&
      app.activeLayout!.placements.any((p) => identical(p, placement));
  @override
  bool get changed => !coordinateUnchanged(x) || !coordinateUnchanged(y);

  @override
  bool commit() => app.updatePlacement(
    placement.copyWith(
      centerMm: Vec2(parseDecimal(x.text), parseDecimal(y.text)),
    ),
  );
}

class _MountingInspectorState extends State<_MountingInspector> {
  late final draft = PropertyDraft.attach(
    widget.controller,
    widget.controller.activeSheetId,
    widget.placement.id,
    () => _MountingDraft(widget.controller, widget.placement),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    draft.setLanguage(Localizations.localeOf(context).languageCode);
  }

  @override
  void dispose() {
    draft.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.controller, p = widget.placement;
    final c = app.project.componentById(p.componentId)!;
    final size = app.resolver.dimensionsFor(c);
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Text(
          app.resolver.fullDesignation(c),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          l10n.mountingPositionMm(
            decimal(size.width),
            decimal(size.height),
            p.rotation.toInt(),
          ),
        ),
        const SizedBox(height: 14),
        formField(l10n.centreXMm, draft.x),
        const SizedBox(height: 14),
        formField(l10n.centreYMm, draft.y),
        if (draft.error case final message?) Text(message()),
        FilledButton(
          onPressed: () => setState(() => draft.apply()),
          child: Text(l10n.applyPosition),
        ),
        OutlinedButton(
          onPressed: app.rotateSelection,
          child: Text(l10n.rotate90),
        ),
        OutlinedButton(
          onPressed: () => showMountPlacementDialog(context, app, placement: p),
          child: Text(l10n.cabinetRequirements),
        ),
        OutlinedButton(
          onPressed: () => editComponent(context, app, component: c),
          child: Text(l10n.componentAndDimensions),
        ),
        if (app.resolver.canNavigateToComponent(c.id))
          OutlinedButton(
            onPressed: () => navigateToComponent(context, app, c.id),
            child: Text(l10n.chooseSchematicOccurrence),
          ),
        OutlinedButton(
          onPressed: app.deleteSelection,
          child: Text(l10n.removePhysicalPlacement),
        ),
        Text(l10n.allViewsOfThisMountingSurfaceShare),
      ],
    );
  }
}
