// SPDX-License-Identifier: GPL-3.0-or-later
part of 'schematic_canvas.dart';

typedef CanvasMenuAction = ({String title, String? group, VoidCallback run});

extension CanvasSelectionMenu on SchematicViewportController {
  Iterable<CanvasMenuAction> selectionMenu() sync* {
    final canvas = _canvas;
    if (canvas == null || !canvas._canInteract) return;
    final selection = canvas.widget.selectedIds;
    final scene = canvas._scene;
    if (selection.length > 1) {
      final id =
          selection
              .where((id) => scene.wires[id]?.isAutomatic != true)
              .firstOrNull;
      if (id != null && canvas.widget.onRestack != null) {
        yield (
          title: l10n.bringToFront,
          group: null,
          run: () => canvas.widget.onRestack!(true),
        );
        yield (
          title: l10n.sendToBack,
          group: null,
          run: () => canvas.widget.onRestack!(false),
        );
      }
      return;
    }
    final id = selection.singleOrNull;
    if (id == null) return;
    yield* canvas._canvasActions(id, scene.wires[id], null);
    final layout = scene.layout;
    if (layout == null) return;
    final device = scene.devices[id];
    for (final label in layout.editableLabels(id)) {
      final name = switch (label.part) {
        LabelPart.pin => scene.portAddress(device!, label.portId!),
        LabelPart.caption => l10n.designation,
        LabelPart.number => l10n.terminalNumber,
        LabelPart.contactImage => l10n.contactImage,
        LabelPart.name => l10n.name,
        LabelPart.reference => l10n.referenceSettings,
        _ => null,
      };
      yield* canvas._labelActions(label, name);
    }
    if (layout.wireNumbers[id] case final line?) {
      for (final label in layout.labels.query(line.bounds)) {
        if (label.owner == id && label.part == LabelPart.wireNumber) {
          yield* canvas._labelActions(label, l10n.wireNumberSearch);
        }
      }
    }
    if (canvas.widget.sheet.graphicById(id)?.cableId != null) {
      for (final entry in layout.cableLabels.entries) {
        if (entry.key.$1 != id) continue;
        final label = SchematicLabel(
          id,
          LabelPart.cable,
          entry.value.bounds,
          portId: entry.key.$2,
        );
        yield* canvas._labelActions(label, entry.value.text);
      }
    }
  }
}

extension _CanvasMenu on _SchematicCanvasState {
  CanvasMenuAction _command(String title, VoidCallback run, {String? group}) {
    final scene = _scene;
    final mode = widget.mode;
    final selection = widget.selectedIds;
    return (
      title: title,
      group: group,
      run: () {
        if (mounted &&
            scene == _scene &&
            !widget.readOnly &&
            mode == widget.mode &&
            setEquals(selection, widget.selectedIds)) {
          run();
        }
      },
    );
  }

  List<CanvasMenuAction> _canvasActions(
    String? id,
    Wire? wire,
    SchematicLabel? label,
  ) {
    final source = widget.project;
    final device = _scene.devices[id];
    final cable = widget.sheet.graphicById(id ?? '');
    void selectTarget() {
      if (id != null && !widget.selectedIds.contains(id)) {
        widget.onSelectionChanged({id});
      }
    }

    void restack(bool front) {
      selectTarget();
      widget.onRestack!(front);
    }

    void cableLabels(DrawingElement line, {required bool reset}) {
      try {
        final next =
            reset
                ? line.copyWith(cableAnchors: const {})
                : PrintedDocument(
                  source!,
                ).sheet(widget.sheet).alignCableLabels(line.id);
        widget.onEditLabel!(UpdateGraphic(widget.sheet.id, next));
      } on EcadException catch (e) {
        widget.onPlacementError?.call(() => e.message);
      }
    }

    return [
      if (wire != null && source != null) ...[
        if (wire.isAutomatic && widget.onMakeWireManual != null)
          _command(
            l10n.makeWireManual,
            () => widget.onMakeWireManual!(source, wire),
          ),
        if (widget.onEditWire != null)
          if (WireEdit.straighten(widget.sheet, wire) case final edit?)
            _command(l10n.straightenWire, () {
              selectTarget();
              widget.onEditWire!(source, edit);
            }),
      ],
      if (label == null &&
          id != null &&
          widget.onRestack != null &&
          _scene.wires[id]?.isAutomatic != true) ...[
        _command(l10n.bringToFront, () => restack(true)),
        _command(l10n.sendToBack, () => restack(false)),
      ],
      if (widget.onMirror != null &&
          (widget.mode == CanvasMode.place || device != null))
        _command(l10n.mirrorSymbols, () {
          selectTarget();
          widget.onMirror!();
        }),
      if (widget.onEditLabel != null &&
          device != null &&
          device.labels.pins.values.any((p) => p.hidden))
        _command(
          l10n.showPinLabels,
          () => widget.onEditLabel!(
            UpdateDevice(
              widget.sheet.id,
              device.copyWith(
                labels: device.labels.copyWith(
                  pins: device.labels.pins.map(
                    (id, pin) => MapEntry(id, pin.copyWith(hidden: false)),
                  ),
                ),
              ),
            ),
          ),
        ),
      if (source != null &&
          widget.onEditLabel != null &&
          cable?.cableId != null &&
          !widget.sheet.protectedGraphics.contains(id)) ...[
        _command(
          l10n.alignCableLabels,
          () => cableLabels(cable!, reset: false),
        ),
        if (cable!.cableAnchors.isNotEmpty)
          _command(
            l10n.resetCableLabels,
            () => cableLabels(cable, reset: true),
          ),
      ],
      if (label != null) ..._labelActions(label, null),
    ];
  }

  Iterable<CanvasMenuAction> _labelActions(
    SchematicLabel label,
    String? name,
  ) sync* {
    final edit = widget.onEditLabel;
    if (edit == null) return;
    if (label.hasAnchor(widget.sheet)) {
      yield _command(
        l10n.resetLabel,
        () => edit(label.move(widget.sheet, null)),
        group: name,
      );
    }
    if (label.part != LabelPart.pin) return;
    final device = _scene.devices[label.owner]!;
    yield _command(
      l10n.hidePinLabel,
      () => edit(
        label.editPin(widget.sheet, (pin) => pin.copyWith(hidden: true)),
      ),
      group: name,
    );
    for (final side in [null, ...PortSide.values]) {
      final title = switch (side) {
        null => l10n.autoLabelSide,
        PortSide.left => l10n.left,
        PortSide.right => l10n.right,
        PortSide.top => l10n.top,
        PortSide.bottom => l10n.bottom,
      };
      yield _command(title, () {
        final local = side == null ? null : device.transform.localSide(side);
        final previous = device.labels.pins[label.portId];
        if (previous?.side == local && previous?.anchor == null) return;
        edit(
          label.editPin(
            widget.sheet,
            (pin) => pin.copyWith(side: local, anchor: null),
          ),
        );
      }, group: [if (name != null) name, l10n.pinLabelSide].join(' → '));
    }
  }
}
