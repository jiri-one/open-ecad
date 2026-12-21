import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../editor/schematic_canvas.dart';
import '../services/ecad_services.dart';
import '../services/keyboard_shortcuts.dart';
import '../widgets/components.dart';
import '../widgets/export_dialog.dart';
import '../widgets/sheet_types.dart';
import '../widgets/terminal_editor.dart';
import 'controller.dart';
import 'theme.dart';

Future<ConnectionCorner?> showCornerEditor(
  BuildContext context,
  ConnectionCorner corner,
) {
  var orientation = corner.orientation;
  return showDialog<ConnectionCorner>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, setState) => AlertDialog(
                title: Text(
                  corner.kind == JunctionKind.corner
                      ? l10n.editConnectionCorner
                      : l10n.editJunction,
                ),
                content: SizedBox(
                  width: 320,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.xYDragInTheDrawingTo(
                          localDecimal(corner.position.x.toString()),
                          localDecimal(corner.position.y.toString()),
                        ),
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<CornerOrientation>(
                        itemHeight: null,
                        initialValue: orientation,
                        decoration: InputDecoration(
                          labelText: l10n.cornerOrientation,
                        ),
                        items: [
                          for (final value in CornerOrientation.values)
                            DropdownMenuItem(
                              value: value,
                              child: Text(corner.kind.glyph(value)),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => orientation = value);
                          }
                        },
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.cancel),
                  ),
                  FilledButton(
                    onPressed:
                        () => Navigator.pop(
                          context,
                          corner.copyWith(orientation: orientation),
                        ),
                    child: Text(l10n.save),
                  ),
                ],
              ),
        ),
  );
}

Future<Sheet?> showCrossingStyle(BuildContext context, Sheet sheet) {
  var style = sheet.jumpStyle;
  var wire = sheet.jumpWire;
  var dot = sheet.teeDot;
  return showDialog<Sheet>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, setState) {
            Widget choice<T extends Enum>(
              String label,
              T current,
              Map<T, String> values,
              ValueChanged<T> change,
            ) => DropdownButtonFormField<T>(
              decoration: InputDecoration(labelText: label),
              initialValue: current,
              isExpanded: true,
              items: [
                for (final entry in values.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => change(value));
              },
            );
            return AlertDialog(
              title: Text(l10n.crossingStyle),
              scrollable: true,
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    choice(l10n.jumpStyle, style, {
                      JumpStyle.none: l10n.jumpNone,
                      JumpStyle.gap: l10n.jumpGap,
                      JumpStyle.arc: l10n.jumpArc,
                      JumpStyle.bridge: l10n.jumpBridge,
                    }, (value) => style = value),
                    if (style != JumpStyle.none) ...[
                      const SizedBox(height: 12),
                      choice(l10n.jumpWire, wire, {
                        JumpWire.horizontal: l10n.horizontalWire,
                        JumpWire.vertical: l10n.verticalWire,
                      }, (value) => wire = value),
                    ],
                    const SizedBox(height: 12),
                    choice(l10n.teeDot, dot, {
                      TeeDot.none: l10n.dotNone,
                      TeeDot.normal: l10n.dotNormal,
                      TeeDot.large: l10n.dotLarge,
                    }, (value) => dot = value),
                    const SizedBox(height: 12),
                    Text(l10n.crossingAppearanceOnly),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed:
                      () => Navigator.pop(
                        context,
                        style == sheet.jumpStyle &&
                                wire == sheet.jumpWire &&
                                dot == sheet.teeDot
                            ? null
                            : sheet.copyWith(
                              jumpStyle: style,
                              jumpWire: wire,
                              teeDot: dot,
                            ),
                      ),
                  child: Text(l10n.apply),
                ),
              ],
            );
          },
        ),
  );
}

Future<String?> editNameDialog(
  BuildContext context, {
  required String title,
  required String value,
}) async {
  final input = TextEditingController(text: value);
  final result = await showDialog<String>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 360,
            child: TextField(
              controller: input,
              autofocus: true,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(labelText: l10n.name),
              onSubmitted: (value) {
                if (value.trim().isNotEmpty) {
                  Navigator.pop(context, value.trim());
                }
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (input.text.trim().isNotEmpty) {
                  Navigator.pop(context, input.text.trim());
                }
              },
              child: Text(l10n.saveName),
            ),
          ],
        ),
  );
  // Text fields may stay mounted until the dialog route transition completes.
  Future<void>.delayed(const Duration(milliseconds: 400), input.dispose);
  return result;
}

class NewSheetRequest {
  const NewSheetRequest(this.type, this.name, {this.formStarter = false});
  final SheetType type;
  final String? name;
  final bool formStarter;
}

Future<NewSheetRequest?> showNewSheetDialog(
  BuildContext context, {
  String? documentLanguage,
  SheetType initialType = SheetType.multiLine,
}) => showDialog<NewSheetRequest>(
  context: context,
  builder: (context) => _NewSheetDialog(initialType, documentLanguage),
);

class _NewSheetDialog extends StatefulWidget {
  const _NewSheetDialog(this.initialType, this.documentLanguage);
  final String? documentLanguage;
  final SheetType initialType;
  @override
  State<_NewSheetDialog> createState() => _NewSheetDialogState();
}

class _NewSheetDialogState extends State<_NewSheetDialog> {
  late SheetType type =
      widget.initialType == SheetType.nailboard
          ? SheetType.multiLine
          : widget.initialType;
  late final name = TextEditingController(
      text: defaultSheetName(type, widget.documentLanguage),
    )
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: defaultSheetName(type, widget.documentLanguage).length,
    );
  bool formStarter = true;
  bool customName = false;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void selectType(SheetType value) {
    setState(() {
      if (!customName || name.text.trim().isEmpty) {
        customName = false;
        name.value = TextEditingValue(
          text: defaultSheetName(value, widget.documentLanguage),
          selection: TextSelection(
            baseOffset: 0,
            extentOffset:
                defaultSheetName(value, widget.documentLanguage).length,
          ),
        );
      }
      type = value;
    });
  }

  void submit() {
    if (name.text.trim().isEmpty) return;
    Navigator.pop(
      context,
      NewSheetRequest(
        type,
        customName ? name.text.trim() : null,
        formStarter: type == SheetType.form && formStarter,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.newSheet),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.sheetTypeLabel,
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 1.1,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            SheetTypeSelector(value: type, onChanged: selectType),
            const SizedBox(height: 14),
            TextField(
              controller: name,
              onChanged: (_) => customName = true,
              autofocus: true,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(labelText: l10n.sheetName),
              onSubmitted: (_) => submit(),
            ),
            if (type == SheetType.form)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: formStarter,
                onChanged:
                    (value) => setState(() => formStarter = value ?? false),
                title: Text(
                  l10n.insertBlankTable,
                  style: TextStyle(fontSize: 14),
                ),
                subtitle: Text(
                  l10n.genericHeaderAndRowsForManualEntry,
                  style: TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.cancel),
      ),
      FilledButton(onPressed: submit, child: Text(l10n.createSheet)),
    ],
  );
}

Future<bool> confirmDiscardAfterSaveError(
  BuildContext context,
  EditorController controller, {
  required Future<bool> Function() exportCopy,
}) async {
  final generation = controller.documentGeneration;
  final snapshot = controller.project;
  final choice = await showDialog<String>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text(l10n.couldNotSaveProject),
          content: SingleChildScrollView(
            child: Text(
              l10n.autosaveFailedForContinueEditingOrCreate(snapshot.name),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.continueEditing),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: Text(l10n.closeAnyway),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'copy'),
              child: Text(l10n.createACopyAndClose),
            ),
          ],
        ),
  );
  bool current() =>
      controller.isDocumentCurrent(generation) &&
      identical(controller.project, snapshot);
  if (!current()) return false;
  if (choice == 'copy') return await exportCopy() && current();
  return choice == 'discard';
}

Future<void> showAiSettings(
  BuildContext context,
  EditorController controller,
) async {
  await showDialog<void>(
    context: context,
    builder: (context) => _AiSettingsDialog(controller),
  );
}

class _AiSettingsDialog extends StatefulWidget {
  const _AiSettingsDialog(this.controller);
  final EditorController controller;
  @override
  State<_AiSettingsDialog> createState() => _AiSettingsDialogState();
}

class _AiSettingsDialogState extends State<_AiSettingsDialog> {
  late final url = TextEditingController(
    text: widget.controller.aiSettings.baseUrl,
  );
  late final model = TextEditingController(
    text: widget.controller.aiSettings.model,
  );
  late bool enabled = widget.controller.useOllama;
  String? error;
  @override
  void dispose() {
    url.dispose();
    model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.assistantConnection),
    content: SizedBox(
      width: 450,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.localCommandsWorkWithoutAModelConnect,
              style: TextStyle(fontSize: 14, height: 1.35),
            ),
            const SizedBox(height: 18),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                l10n.useAnOllamaModel,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                l10n.theConnectionStartsWhenYouSendA,
                style: TextStyle(fontSize: 13),
              ),
              value: enabled,
              onChanged: (value) => setState(() => enabled = value),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: url,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(
                labelText: l10n.serverAddress,
                hintText: 'http://localhost:11434',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: model,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(labelText: l10n.installedModelName),
            ),
            const SizedBox(height: 18),
            Text(
              l10n.theServerReceivesYourRequestSelectionAnd,
              style: TextStyle(fontSize: 13, height: 1.35),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  error!,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.cancel),
      ),
      FilledButton(
        onPressed: () {
          final settings = AiProviderSettings(
            baseUrl: url.text.trim(),
            model: model.text.trim(),
          );
          try {
            settings.validate();
          } on FormatException catch (exception) {
            setState(() => error = exception.message);
            return;
          }
          widget.controller.configureAi(settings, enabled: enabled);
          Navigator.pop(context);
        },
        child: Text(l10n.applySettings),
      ),
    ],
  );
}

class PaletteCommand {
  const PaletteCommand(this.title, this.icon, this.run, {this.shortcut = ''});
  final String title, shortcut;
  final IconData icon;
  final VoidCallback run;
}

typedef CopyOptions = ({int count, Vec2 step});

Future<CopyOptions?> showMultipleCopies(BuildContext context) {
  var count = '2', horizontal = '160', vertical = '0';
  String? error;
  return showDialog<CopyOptions>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, setState) {
            void submit() {
              final copies = int.tryParse(count);
              final x = double.tryParse(horizontal.replaceAll(',', '.'));
              final y = double.tryParse(vertical.replaceAll(',', '.'));
              if (copies == null || copies < 1 || copies > 20) {
                setState(() => error = l10n.choose1To20Copies);
              } else if (x == null ||
                  y == null ||
                  !x.isFinite ||
                  !y.isFinite ||
                  x == 0 && y == 0) {
                setState(() => error = l10n.invalidCopyStep);
              } else {
                Navigator.pop(context, (count: copies, step: Vec2(x, y)));
              }
            }

            Widget number(
              String name,
              String initial,
              ValueChanged<String> change, {
              bool focus = false,
            }) => TextFormField(
              initialValue: initial,
              autofocus: focus,
              decoration: InputDecoration(labelText: name),
              keyboardType: TextInputType.numberWithOptions(
                decimal: !focus,
                signed: !focus,
              ),
              onChanged: change,
              onFieldSubmitted: (_) => submit(),
            );
            return AlertDialog(
              scrollable: true,
              title: Text(l10n.multipleCopies),
              content: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    number(
                      l10n.numberOfCopies,
                      count,
                      (value) => count = value,
                      focus: true,
                    ),
                    const SizedBox(height: 12),
                    number(
                      l10n.copyStepX,
                      horizontal,
                      (value) => horizontal = value,
                    ),
                    const SizedBox(height: 12),
                    number(
                      l10n.copyStepY,
                      vertical,
                      (value) => vertical = value,
                    ),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                FilledButton(onPressed: submit, child: Text(l10n.apply)),
              ],
            );
          },
        ),
  );
}

Future<void> showCommandPalette(
  BuildContext context,
  EditorController app, {
  required VoidCallback openProject,
  required VoidCallback exportProjectCopy,
  required VoidCallback focusAssistant,
  required ValueChanged<SheetType> addSheet,
  required VoidCallback addContinuation,
  required VoidCallback followContinuation,
  required VoidCallback editSelection,
  required VoidCallback editHistory,
  required VoidCallback undoEdit,
  required VoidCallback redoEdit,
  required VoidCallback cutSelection,
  required VoidCallback pasteInPlace,
  required VoidCallback pasteIndependentBlock,
  required VoidCallback multipleCopies,
  required VoidCallback copySelection,
  required VoidCallback pasteSelection,
  KeyboardShortcuts shortcuts = const KeyboardShortcuts.defaults(),
}) async {
  final commands = <PaletteCommand>[
    PaletteCommand(l10n.editHistory, Icons.history, editHistory),
    PaletteCommand(
      l10n.cutSelection,
      Icons.content_cut,
      cutSelection,
      shortcut: shortcuts.labelFor(EditorCommand.cut),
    ),
    PaletteCommand(
      l10n.pasteInPlace,
      Icons.content_paste_go,
      pasteInPlace,
      shortcut: shortcuts.labelFor(EditorCommand.pasteInPlace),
    ),
    PaletteCommand(
      l10n.pasteIndependentBlock,
      Icons.content_paste,
      pasteIndependentBlock,
    ),
    PaletteCommand(
      l10n.multipleCopies,
      Icons.copy_all_outlined,
      multipleCopies,
      shortcut: shortcuts.labelFor(EditorCommand.multipleCopies),
    ),
    PaletteCommand(
      l10n.copySelection,
      Icons.content_copy,
      copySelection,
      shortcut: shortcuts.labelFor(EditorCommand.copy),
    ),
    PaletteCommand(
      l10n.pasteFromClipboardLabel,
      Icons.content_paste,
      pasteSelection,
      shortcut: shortcuts.labelFor(EditorCommand.paste),
    ),
    PaletteCommand(
      l10n.createProjectCopy,
      Icons.copy_outlined,
      exportProjectCopy,
      shortcut: shortcuts.labelFor(EditorCommand.exportProjectCopy),
    ),
    PaletteCommand(
      l10n.openProject,
      Icons.folder_open_outlined,
      openProject,
      shortcut: shortcuts.labelFor(EditorCommand.openProject),
    ),
    PaletteCommand(
      l10n.enterAssistantCommand,
      Icons.terminal_outlined,
      focusAssistant,
      shortcut: shortcuts.labelFor(EditorCommand.focusAssistant),
    ),
    PaletteCommand(
      l10n.selectDevices,
      Icons.near_me_outlined,
      () => app.setMode(CanvasMode.select),
      shortcut: shortcuts.labelFor(EditorCommand.selectTool),
    ),
    PaletteCommand(
      l10n.connectDevicesWithAWire,
      Icons.polyline_outlined,
      () => app.setMode(CanvasMode.wire),
      shortcut: shortcuts.labelFor(EditorCommand.wireTool),
    ),
    PaletteCommand(
      l10n.fitSheetToWindow,
      Icons.fit_screen,
      app.viewport.fit,
      shortcut: shortcuts.labelFor(EditorCommand.fitSheet),
    ),
    PaletteCommand(
      l10n.insertContinuation,
      Icons.arrow_forward,
      addContinuation,
    ),
    PaletteCommand(
      l10n.goToMatchingContinuation,
      Icons.subdirectory_arrow_right,
      followContinuation,
      shortcut: shortcuts.labelFor(EditorCommand.followContinuation),
    ),
    PaletteCommand(
      l10n.selectionProperties,
      Icons.edit_outlined,
      editSelection,
      shortcut: shortcuts.labelFor(EditorCommand.editProperties),
    ),
    PaletteCommand(
      l10n.undoLastChange(app.undoLabel == null ? '' : ' · ${app.undoLabel}'),
      Icons.undo,
      undoEdit,
      shortcut: shortcuts.labelFor(EditorCommand.undo),
    ),
    PaletteCommand(
      l10n.redoChange(app.redoLabel == null ? '' : ' · ${app.redoLabel}'),
      Icons.redo,
      redoEdit,
      shortcut: shortcuts.labelFor(EditorCommand.redo),
    ),
    PaletteCommand(
      l10n.addSheet,
      Icons.note_add_outlined,
      () => addSheet(app.sheet.type),
    ),
    for (final type in SheetType.values.where(
      (t) => t != SheetType.nailboard,
    )) ...[
      PaletteCommand(
        l10n.newSheetWithDetails(type.label),
        sheetTypeIcon(type),
        () => addSheet(type),
      ),
      if (app.sheet.harnessId == null)
        PaletteCommand(
          l10n.currentSheetType(type.label),
          sheetTypeIcon(type),
          () => app.setSheetType(type),
        ),
    ],
    PaletteCommand(
      l10n.validateProject,
      Icons.fact_check_outlined,
      app.validate,
    ),
    PaletteCommand(
      l10n.exportPdf,
      Icons.picture_as_pdf_outlined,
      () => showExportDialog(context, app, pdf: true),
    ),
    PaletteCommand(
      l10n.exportSvg,
      Icons.image_outlined,
      () => showExportDialog(context, app, pdf: false),
    ),
    if (app.canExportReport)
      PaletteCommand(
        l10n.exportReportCsv,
        Icons.table_chart_outlined,
        app.exportReportCsv,
      ),
    for (final kind in DeviceKind.values)
      if (kind == DeviceKind.terminal)
        PaletteCommand(
          l10n.insertTerminal,
          Icons.add_box_outlined,
          () => chooseTerminalTool(context, app),
        )
      else
        PaletteCommand(
          l10n.insert(SymbolCatalog.definitionFor(kind).label.toLowerCase()),
          Icons.add_box_outlined,
          () => app.setMode(CanvasMode.place, kind: kind),
        ),
    for (final theme in EcadAppearance.values)
      PaletteCommand(
        l10n.theme(theme.label),
        Icons.contrast,
        () => app.setAppearance(theme),
      ),
  ];
  await showDialog<void>(
    context: context,
    builder: (context) => _CommandPalette(commands),
  );
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette(this.commands);
  final List<PaletteCommand> commands;
  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  String query = '';

  void run(PaletteCommand command) {
    Navigator.pop(context);
    command.run();
  }

  @override
  Widget build(BuildContext context) {
    final needle = foldForSearch(query);
    final results =
        widget.commands
            .where((c) => foldForSearch(c.title).contains(needle))
            .toList();
    final c = EcadColors.of(context);
    return Dialog(
      child: SizedBox(
        width: 550,
        height: 460,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: TextField(
                autofocus: true,
                cursorOpacityAnimates: false,
                onChanged: (value) => setState(() => query = value),
                onSubmitted: (_) {
                  if (results.isNotEmpty) run(results.first);
                },
                decoration: InputDecoration(
                  hintText: l10n.searchCommands,
                  prefixIcon: Icon(Icons.search, size: 20),
                ),
              ),
            ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(8),
                itemCount: results.length,
                itemBuilder: (context, index) {
                  final command = results[index];
                  return ListTile(
                    dense: true,
                    leading: Icon(command.icon, size: 18),
                    title: Text(
                      command.title,
                      style: const TextStyle(fontSize: 14),
                    ),
                    trailing:
                        command.shortcut.isEmpty
                            ? null
                            : Keycap(command.shortcut),
                    onTap: () => run(command),
                  );
                },
              ),
            ),
            Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              child: Text(
                l10n.enterRunsTheFirstResultEscCloses,
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showHelpDialog(
  BuildContext context, {
  KeyboardShortcuts shortcuts = const KeyboardShortcuts.defaults(),
}) => showDialog<void>(
  context: context,
  builder:
      (context) => AlertDialog(
        title: Text(l10n.openEcadControls),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.drawing,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 10),
                Text(
                  l10n.doubleClickObjectOrLinkPropertiesScroll,
                  style: TextStyle(fontSize: 14, height: 1.35),
                ),
                SizedBox(height: 20),
                Text(
                  l10n.currentKeyboardShortcuts,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 10),
                Text(
                  [
                    for (final command in EditorCommand.values)
                      '${shortcuts.labelFor(command).isEmpty ? l10n.noShortcut : shortcuts.labelFor(command)} — ${command.label}',
                  ].join('\n'),
                  style: TextStyle(fontSize: 14, height: 1.35),
                ),
                SizedBox(height: 20),
                Text(
                  l10n.localCommands,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 10),
                Text(
                  l10n.addAMotorBranchInsertBreakerQf2,
                  style: TextStyle(fontSize: 14, height: 1.35),
                ),
                SizedBox(height: 20),
                Text(
                  l10n.prototype01OpenProjectFormatGpl,
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.gotIt),
          ),
        ],
      ),
);
