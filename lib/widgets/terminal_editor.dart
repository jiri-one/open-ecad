import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import 'inventory.dart';
import 'frame_settings_draft.dart';
import 'structure_fields.dart';
import 'terminal_symbol_dialog.dart';

Future<void> chooseTerminalTool(
  BuildContext context,
  EditorController owner,
) async {
  final generation = owner.documentGeneration;
  final resolver = owner.resolver;
  final project = resolver.project;
  final sheetId = owner.activeSheetId;
  final newDesignation = owner.nextStripDesignation;
  var strip = owner.insertionStrip;
  final sides = await showTerminalSymbolDialog(
    context,
    initialSides: owner.terminalSides,
    title: l10n.insertFeedThroughTerminal,
    stripSelector: StatefulBuilder(
      builder:
          (context, refresh) => DropdownButtonFormField<String>(
            initialValue: strip?.id ?? '',
            itemHeight: null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: l10n.terminalStripLabel,
              helperText:
                  strip == null
                      ? l10n.createdWhenTheFirstTerminalIsInserted
                      : l10n.nextTerminalNumber(
                        nextTerminalNumber(project, strip!),
                      ),
            ),
            items: [
              for (final existing in project.terminalStrips)
                DropdownMenuItem(
                  value: existing.id,
                  child: Text(resolver.addresses.stripLabel(existing)),
                ),
              DropdownMenuItem(
                value: '',
                child: Text(l10n.newTerminalStripWithDetails(newDesignation)),
              ),
            ],
            onChanged:
                (id) => refresh(() => strip = project.terminalStripById(id!)),
          ),
    ),
  );
  if (sides == null || !owner.isDocumentCurrent(generation)) return;
  if (owner.activeSheetId != sheetId || owner.project != project) {
    owner.reportLocalized(() => l10n.projectOrSheetChangedSelectTheTerminal);
    return;
  }
  owner.setTerminalTool(sides, strip: strip);
}

Future<bool?> editTerminalDirections(
  BuildContext context,
  EditorController owner,
  Device device,
  String sheetId,
) async {
  final generation = owner.documentGeneration;
  final spec = device.symbol as TerminalSymbolSpec;
  final sides = await showTerminalSymbolDialog(
    context,
    initialSides: spec.sides,
    quarterTurns: device.rotation ~/ 90,
    mirrored: device.mirrored,
  );
  if (sides == null || !owner.isDocumentCurrent(generation)) return null;
  final sheet = owner.project.sheetById(sheetId);
  if (sheet?.deviceById(device.id) != device) return false;
  final removed = spec.sides.difference(sides).map((s) => s.name).toSet();
  if (owner.resolver
      .wires(sheet!)
      .any(
        (w) => [w.from, w.to].any(
          (p) =>
              p is TerminalRef &&
              p.deviceId == device.id &&
              removed.contains(p.portId),
        ),
      )) {
    owner.statusText = () => l10n.cannotRemoveAConnectedDirectionDisconnectIts;
    return false;
  }
  return owner.updateDevice(
    device.copyWith(symbol: spec.copyWith(sides: sides)),
    sheetId: sheetId,
  );
}

Future<String?> editTerminalStrip(
  BuildContext context,
  EditorController owner, {
  TerminalStrip? strip,
}) async {
  final guard = FrameEditGuard(owner);
  final id = strip?.id ?? newId('strip');
  final structure = StructureFieldsController(
    strip?.reference.context ?? owner.sheet.structure,
  );
  final local = TextEditingController(
    text:
        strip?.reference.localDesignation ??
        nextLocalDesignation(owner.project, owner.sheet.structure, 'X'),
  );
  String? error;
  final result = await showDialog<String>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, refresh) => editorDialog(
                context,
                title: l10n.terminalStripLabel,
                error: error,
                children: [
                  StructureFields(controller: structure),
                  formField(l10n.productDesignationLabel, local),
                  ListenableBuilder(
                    listenable: Listenable.merge([structure, local]),
                    builder:
                        (_, _) => Text(
                          ComponentReference(
                            context: structure.value,
                            localDesignation: local.text,
                          ).full,
                        ),
                  ),
                  Text(l10n.logicalTerminalGroupAddsNoExtraItem),
                ],
                save: () {
                  if (!guard.current) {
                    refresh(() => error = FrameEditGuard.staleMessage);
                    return;
                  }
                  final next = TerminalStrip(
                    id: id,
                    reference: ComponentReference(
                      context: structure.value,
                      localDesignation: local.text,
                    ),
                  );
                  if (owner.executeEdit([
                    strip == null
                        ? AddTerminalStrip(next)
                        : UpdateTerminalStrip(next),
                  ], () => l10n.terminalStripSaved)) {
                    Navigator.pop(context, id);
                  } else {
                    refresh(() => error = owner.status);
                  }
                },
              ),
        ),
  );
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    structure.dispose();
    local.dispose();
  });
  return result;
}
