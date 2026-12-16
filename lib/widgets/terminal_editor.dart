import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../app/controller.dart';
import 'inventory.dart';
import 'structure_fields.dart';
import 'terminal_symbol_dialog.dart';

Future<void> chooseTerminalTool(
  BuildContext context,
  EditorController owner,
) async {
  final generation = owner.documentGeneration;
  final project = owner.project;
  final sheetId = owner.activeSheetId;
  final newDesignation = owner.nextStripDesignation;
  var strip = owner.insertionStrip;
  final sides = await showTerminalSymbolDialog(
    context,
    initialSides: owner.terminalSides,
    title: 'Vložit průchozí svorku',
    stripSelector: StatefulBuilder(
      builder:
          (context, refresh) => DropdownButtonFormField<String>(
            initialValue: strip?.id ?? '',
            itemHeight: null,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: 'Svorkovnice',
              helperText:
                  strip == null
                      ? 'Vznikne vložením první svorky.'
                      : 'Číslo další svorky: ${nextTerminalNumber(project, strip!)}',
            ),
            items: [
              for (final existing in project.terminalStrips)
                DropdownMenuItem(
                  value: existing.id,
                  child: Text(existing.reference.full),
                ),
              DropdownMenuItem(
                value: '',
                child: Text('Nová svorkovnice $newDesignation'),
              ),
            ],
            onChanged:
                (id) => refresh(() => strip = project.terminalStripById(id!)),
          ),
    ),
  );
  if (sides == null || !owner.isDocumentCurrent(generation)) return;
  if (owner.activeSheetId != sheetId || owner.project != project) {
    owner.reportStatus(
      'Projekt nebo list se změnil. Zvolte svorkovnici znovu.',
    );
    return;
  }
  owner.setTerminalTool(sides, stripId: strip?.id, newStrip: strip == null);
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
    owner.status =
        'Připojený směr nelze odstranit. Nejprve odpojte jeho vodič.';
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
  final generation = owner.documentGeneration;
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
                title: 'Svorkovnice',
                error: error,
                children: [
                  StructureFields(controller: structure),
                  formField('Produktové označení (-)', local),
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
                  const Text(
                    'Logická skupina svorek. Do kusovníku nepřidává další kus.',
                  ),
                ],
                save: () {
                  if (!owner.isDocumentCurrent(generation)) {
                    refresh(() => error = 'Původní projekt již není otevřen.');
                    return;
                  }
                  final next = TerminalStrip(
                    id: id,
                    reference: ComponentReference(
                      context: structure.value,
                      localDesignation: local.text,
                    ),
                  );
                  if (owner.execute([
                    strip == null
                        ? AddTerminalStrip(next)
                        : UpdateTerminalStrip(next),
                  ], 'Svorkovnice uložena')) {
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
